import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

/// A value that the stand-ins, which run on other threads, can read and change.
final class Shared<Value: Sendable>: Sendable {
    private let value: Mutex<Value>
    init(_ value: Value) { self.value = Mutex(value) }
    func get() -> Value { value.withLock { $0 } }
    func set(_ new: Value) { value.withLock { $0 = new } }
    func update(_ change: (inout Value) -> Void) { value.withLock { change(&$0) } }
}

/// A record of settings that is in memory alone, for a check that hands one in: `LooseDefaults(suiteName: nil)`. A suite of
/// a name of its own leaves an empty file in ~/Library/Preferences at every run, also once its domain is removed.
final class LooseDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func object(forKey name: String) -> Any? { values[name] }
    override func dictionary(forKey name: String) -> [String: Any]? { values[name] as? [String: Any] }
    override func string(forKey name: String) -> String? { values[name] as? String }
    override func set(_ value: Any?, forKey name: String) { values[name] = value }
    override func bool(forKey name: String) -> Bool { values[name] as? Bool ?? false }
    override func set(_ value: Bool, forKey name: String) { values[name] = value }
    override func removeObject(forKey name: String) { values[name] = nil }
}

/// A stand-in for oMLX on a loopback port of its own. It records what it is asked and answers from a script.
final class StubServer: Sendable {
    let asked = Mutex<[String]>([])
    /// What each request carried after its head, in order.
    let bodies = Mutex<[String]>([])
    let answers = Mutex<[String: (Int, String)]>([:])
    /// Answers given once each, in order, before `answers`: a server whose answer changes between two requests.
    let queued = Mutex<[String: [(Int, String)]]>([:])
    /// Seconds an answer is held back, by request.
    let delays = Mutex<[String: Double]>([:])
    private let listener: NWListener
    var port: Int { Int(listener.port?.rawValue ?? 0) }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [unowned self] connection in
            connection.start(queue: .global())
            self.read(connection, Data())
        }
        listener.start(queue: .global())
        ready.wait()
    }
    /// A request's head, then as much of its body as it says it has.
    private func read(_ connection: NWConnection, _ had: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { more, _, done, _ in
            let data = had + (more ?? Data())
            let text = String(decoding: data, as: UTF8.self)
            if let cut = text.range(of: "\r\n\r\n") {
                let head = text[..<cut.lowerBound].lowercased()
                let length = head.components(separatedBy: "\r\n").first { $0.hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
                let body = String(text[cut.upperBound...])
                if body.utf8.count < length && !done && more != nil { return self.read(connection, data) }
                if !body.isEmpty { self.bodies.withLock { $0.append(body) } }
            } else if !done && more != nil { return self.read(connection, data) }
            self.answer(connection, data)
        }
    }
    private func answer(_ connection: NWConnection, _ data: Data?) {
            do {
                let lines = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
                let request = lines[0].split(separator: " ").prefix(2).joined(separator: " ")
                let key = lines.first { $0.lowercased().hasPrefix("authorization:") } ?? ""
                self.asked.withLock { $0.append(request + (key.isEmpty ? "" : " | " + key)) }
                let next = self.queued.withLock { queue -> (Int, String)? in
                    guard let first = queue[request]?.first else { return nil }
                    queue[request]?.removeFirst()
                    return first
                }
                let (code, body) = next ?? self.answers.withLock { $0[request] } ?? (404, #"{"detail":"Not Found"}"#)
                let elsewhere = code == 307 ? "Location: http://127.0.0.1:\(self.port)/elsewhere\r\n" : ""
                let head = "HTTP/1.1 \(code) Stub\r\nContent-Type: application/json\r\n\(elsewhere)"
                    + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
                DispatchQueue.global().asyncAfter(deadline: .now() + (self.delays.withLock { $0[request] } ?? 0)) {
                    connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
    }
    func stop() { listener.cancel() }
}

/// What a window under test takes for oMLX: a model list that changes as models are loaded and unloaded.
final class FakeServer: Sendable {
    let catalog: Mutex<Catalog>
    let calls = Mutex<[String]>([])
    /// What the next loads and unloads answer. When it is empty they work.
    let script = Mutex<[Outcome]>([])
    let active = Mutex<Int?>(0)
    /// The question about requests waits while this is true, as oMLX's answer can for seconds.
    let asking = Mutex(false)
    /// A load waits while this is true, as a real one does for minutes.
    let held = Mutex(false)
    /// A model that was asked to go behind a 202, and how many more answers still list it as loaded.
    let leaving = Mutex<(id: String, answers: Int)?>(nil)
    init(_ catalog: Catalog) { self.catalog = Mutex(catalog) }

    func fetch() -> Catalog {
        if let gone = leaving.withLock({ state -> String? in
            guard let now = state else { return nil }
            state = now.answers > 0 ? (now.id, now.answers - 1) : nil
            return now.answers > 0 ? nil : now.id
        }) { catalog.withLock { $0.mark(gone, loaded: false) } }
        return catalog.withLock { $0 }
    }
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome {
        calls.withLock { $0.append("\(change.rawValue) \(id)") }
        while held.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
        let outcome = script.withLock { $0.isEmpty ? .done : $0.removeFirst() }
        if outcome == .done {
            catalog.withLock { list in
                list.mark(id, loaded: change == .load)
                guard change == .load, let index = list.models.firstIndex(where: { $0.id == id }) else { return }
                list.models[index].estimated = false
                list.models[index].footprint = list.models[index].size
            }
        }
        return outcome
    }
    func services(_ base: Services) -> Services {
        var services = base
        services.load = { await self.change(.load, $1) }
        services.unload = { await self.change(.unload, $1) }
        services.activity = { _ in
            while self.asking.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) }
            return self.active.withLock { $0 }
        }
        return services
    }
}

/// The application object of the checks. It cannot quit, answer a quit, show in the Dock or come to the front, where it
/// would take the keyboard from whoever works on this Mac: it writes down what it was asked instead, so that the app
/// delegate can be tried as it runs in the app.
final class TestApp: NSApplication {
    var quits = 0, fronts = 0
    override func activate() { fronts += 1 }
    override func activate(ignoringOtherApps flag: Bool) { fronts += 1 }
    var replies: [Bool] = []
    override func terminate(_ sender: Any?) { quits += 1 }
    override func reply(toApplicationShouldTerminate shouldTerminate: Bool) { replies.append(shouldTerminate) }
    override func setActivationPolicy(_ activationPolicy: NSApplication.ActivationPolicy) -> Bool { true }
}

/// A window that hangs on another one, as a question does.
final class Attached: NSWindow {
    var owner: NSWindow?
    override var sheetParent: NSWindow? { owner }
}

@main
@MainActor
struct Tests {
    /// The folders the checks made. A failed check removes them, as the end of a good run does.
    static var scratch: [URL] = []
    /// Whether a check may have macOS make, change or read a keychain, one of its own in a HOME of its own too: only with SHELLSTAR_TEST_KEYCHAINS=1,
    /// and only in a virtual machine. All keychains of a Mac are in the hands of one program of macOS's, `securityd`. If it falls, the login
    /// keychain is locked, and programs that need it sign their person out.
    static func keychains(_ what: String) -> Bool {
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_KEYCHAINS"] == "1" { return true }
        print("SKIP  Keychains, for a virtual machine with SHELLSTAR_TEST_KEYCHAINS=1: \(what) was not checked")
        return false
    }
    static func check(_ result: Bool, _ label: String) {
        if !result, getenv("SHELLSTAR_TEST_ON") != nil { print("FAIL  \(label)"); return }
        guard result else { halt(label) }
        print("PASS  \(label)")
        ScreenGuard.passed(label)
    }
    /// A failed check stops the program where it stands, and nothing that was set up to run at the end runs. What the
    /// checks started must not stay behind: every process below this one, and the folders.
    static func halt(_ label: String) -> Never {
        let own = getpid(), table = ProcessTree.table()
        var below: Set<pid_t> = [own], grew = true
        while grew {
            grew = false
            for entry in table where below.contains(entry.parent) && below.insert(entry.pid).inserted { grew = true }
        }
        for pid in below where pid != own { kill(pid, SIGKILL) }
        for folder in scratch { try? FileManager.default.removeItem(at: folder) }
        // What passed before it is still on its way to the log.
        fflush(stdout)
        fatalError("FAILED: \(label)")
    }
    /// The folder a process is in.
    static func place(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    nonisolated static let gigabyte = 1073741824
    nonisolated static let large = "Qwen4-35B-A3B-oQ6e-mtp", medium = "Qwen3.8-27B-oQ4e-mtp"
    nonisolated static let list = Data(#"""
    {"final_ceiling":51539607552,"current_model_memory":44023414784,"load_seconds_per_gb_estimate":2.5,"models":[
      {"id":"Qwen4-35B-A3B-oQ6e-mtp","model_type":"llm","loaded":true,"max_context_window":1048576,"estimated_size":24696061952,"actual_size":25769803776},
      {"id":"Qwen3.8-27B-oQ4e-mtp","model_alias":"smaller","model_type":"vlm","loaded":true,"max_context_window":262144,"estimated_size":17179869184,"actual_size":18253611008},
      {"id":"Qwen4-35B-A3B-Dflash2","model_type":"llm","max_context_window":1048576,"estimated_size":16106127360},
      {"id":"mini","model_type":"llm","max_context_window":16384,"estimated_size":2147483648},
      {"id":"embedding","model_type":"embedding"},
      {"id":"helper","is_helper":true},
      {"id":"hidden","is_hidden":true}
    ]}
    """#.utf8)
    /// The same route with the memory figures of oMLX 0.8.6: a limit of 48 GB, 22 GB of it in use.
    nonisolated static let memory = Data(#"""
    {"final_ceiling":51539607552,"current_model_memory":23622320128,"load_seconds_per_gb_estimate":2.5,"models":[
      {"id":"big","model_type":"llm","loaded":true,"max_context_window":262144,"estimated_size":21474836480,"actual_size":23622320128,"pinned":false},
      {"id":"idle","model_type":"llm","loaded":false,"max_context_window":262144,"estimated_size":19756849561,"resident_estimated_size":16106127360,"actual_size":null,"loading_started_at":null},
      {"id":"huge","model_type":"llm","loaded":false,"max_context_window":262144,"estimated_size":64424509440},
      {"id":"warming","model_type":"llm","loaded":false,"is_loading":true,"loading_started_at":1000.5,"max_context_window":262144,"estimated_size":8589934592},
      {"id":"odd","model_type":"llm","max_context_window":262144,"estimated_size":"large","actual_size":-4},
      {"id":"tiny","model_type":"llm","loaded":true,"max_context_window":16384,"estimated_size":1073741824,"actual_size":1073741824},
      {"id":"small","model_type":"llm","max_context_window":16384,"estimated_size":1073741824}
    ]}
    """#.utf8)
    /// Stand-ins for everything outside the process. A check that needs one of them replaces it,
    /// so no check can load a model, run git on a project or open an editor on this Mac.
    nonisolated static let inert = Services(
        load: { _, _ in fatalError("Unexpected load") }, unload: { _, _ in fatalError("Unexpected unload") },
        activity: { _ in fatalError("Unexpected status request") }, repository: { _ in nil },
        worktree: { _ in fatalError("Unexpected git worktree") }, plan: { try Git.plan(for: $0, branch: $1) },
        history: { _, _ in [] }, changes: { _ in nil }, trees: { _ in [] }, branches: { _ in [] }, change: { _, _, _ in fatalError("Unexpected git switch") },
        editor: { _ in nil }, open: { _, _ in fatalError("Unexpected editor") }, speeds: { _ in [:] }, recent: { _ in [:] },
        pace: { _ in nil }, session: { _ in nil }, identify: { _, _, _ in nil }, figures: { _, _ in nil }, context: { _, _, _, _ in nil },
        present: { _ in true }, version: { _, _ in nil },
        newest: { _ in fatalError("Unexpected request to a registry") }, harnesses: { _, _ in nil },
        // A Mac that says nothing of its load. The checks that need some hand it in.
        sample: { LoadSample() },
        // Nor does anybody measure a server.
        server: { _, _ in nil },
        // No transcript and no settings file of Claude Code's is read unless a check hands in its own.
        turnEnd: { _, _, _ in .replied }, claudeSettings: { _ in [] },
        // The watch over running chats finds oMLX answering and the Mac's memory fine, and does not listen to macOS.
        health: { _ in .ready }, pressure: { .normal }, listens: false,
        // Ollama is not there, so a project's details look as they do with oMLX alone, unless a check says otherwise.
        ollama: { _ in false },
        // Nor does oMLX say of the replies its models write, unless a check says otherwise.
        writing: { _ in nil },
        // Nor does any harness's gateway.
        gateway: { _ in .none },
        keptGateway: { _ in false },
        stopGateway: { _, _ in false },
        // No settings of a harness's are read for the names of its MCP servers.
        toolServers: { _, _ in [] },
        // Every conversation was written down.
        recorded: { _, _, _ in true })
    nonisolated static let now = Date()
    /// What the stand-in for oMLX answers next. Empty means it does not answer in time.
    nonisolated static let replies = Mutex<[Catalog]>([])
    /// What the window asked its stand-in for oMLX's list of harnesses, and what that stand-in answers.
    nonisolated static let surveys = Mutex<[(command: [String], environment: [String: String])]>([])
    nonisolated static let found = Mutex<[Harness]?>(nil)
    /// The same for the app's helper, which lists on oMLX the harnesses that oMLX has no integration for.
    nonisolated static let ownSurveys = Mutex<[[String]]>([])
    nonisolated static let ownFound = Mutex<[Harness]?>(nil)
    /// The rows of Show All with `sample`: one per chat, and a heading for each day, week or month.
    static var chatRows: Int { sample.count + Set(sample.map { ChatShelf.day($0.time, now: Date()) }).count }
    /// The earlier chats for the pictures of a project's page, instead of `sample`.
    nonisolated static let pageRecords = Shared<[Chat]?>(nil)
    nonisolated static let sample = [
        Chat(id: "11111111-1111-4111-8111-111111111111", title: "Fix the login redirect loop",
             time: now.addingTimeInterval(-900), model: large, branch: "main", tokens: 300100, said: "The guard ran before the session was there. It waits for it now."),
        Chat(id: "22222222-2222-4222-8222-222222222222", title: "Add dark mode to the settings page",
             time: now.addingTimeInterval(-10800), model: medium, branch: "dark-mode", tokens: 86000, said: "Every colour of the page has a dark one now."),
        Chat(id: "33333333-3333-4333-8333-333333333333", title: "Explain the build script",
             time: now.addingTimeInterval(-90000), model: large, branch: "main", tokens: 21500),
        Chat(id: "44444444-4444-4444-8444-444444444444", title: "Write tests for the model catalog",
             time: now.addingTimeInterval(-270000), model: large, branch: "tests", tokens: 143000),
    ]

    static func main() throws {
        // A stand-in for another program: a check starts a copy of this one under another name, with that program's
        // words, to see how the app tells processes apart by what they run (see `hermesGateway`). It only waits.
        if getenv("SHELLSTAR_TEST_STANDIN").map({ String(cString: $0) }) == "wait" {
            sleep(120)
            exit(0)
        }
        // A stand-in for a model server, which holds memory and listens (see `modelServer`).
        if getenv("SHELLSTAR_TEST_STANDIN").map({ String(cString: $0) }) == "server" { modelServer(getenv("SHELLSTAR_TEST_THEN").map { String(cString: $0) } ?? "0 - - 0") }
        // A stand-in for a harness's gateway: it runs the shell words of SHELLSTAR_TEST_THEN as a program of its own.
        if getenv("SHELLSTAR_TEST_STANDIN").map({ String(cString: $0) }) == "run" {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", ProcessInfo.processInfo.environment["SHELLSTAR_TEST_THEN"] ?? "exit 1"]
            try? process.run()
            process.waitUntilExit()
            exit(process.terminationStatus)
        }
        // A stand-in for the app's helper as it starts an engine, `--run ollama start`: it starts the program of
        // SHELLSTAR_TEST_ENGINE as the helper does, writes its number down, and waits as the helper waits for its answer.
        if getenv("SHELLSTAR_TEST_STANDIN").map({ String(cString: $0) }) == "engine" {
            var values = ProcessInfo.processInfo.environment
            values["SHELLSTAR_TEST_STANDIN"] = "run"
            guard let folder = values["KIN"], let name = values["NAME"], let program = values["SHELLSTAR_TEST_ENGINE"],
                  let pid = EngineRun.detach(program, ["serve"], environment: values, log: "/dev/null") else { exit(1) }
            try? Data("\(pid)\n".utf8).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name), options: .atomic)
            sleep(values["SHELLSTAR_TEST_WAIT"].flatMap(UInt32.init) ?? 60)
            exit(0)
        }
        // A stand-in for the app's helper as it becomes a harness (`EngineRun.perform`, from a task): it becomes the
        // program its words name, with SHELLSTAR_TEST_THEN as this variable. See `acpSignals`.
        if getenv("SHELLSTAR_TEST_STANDIN").map({ String(cString: $0) }) == "become" {
            FileMask.begin()
            var values = ProcessInfo.processInfo.environment
            values["SHELLSTAR_TEST_STANDIN"] = values.removeValue(forKey: "SHELLSTAR_TEST_THEN")
            let words = Array(CommandLine.arguments.dropFirst())
            Task.detached { EngineRun.perform(.become(words[0], Array(words.dropFirst()), values)) }
            dispatchMain()
        }
        // The signals this program was started with blocked, by number.
        if getenv("SHELLSTAR_TEST_STANDIN").map({ String(cString: $0) }) == "mask" {
            var blocked = sigset_t()
            pthread_sigmask(SIG_BLOCK, nil, &blocked)
            print((1 ..< 32).filter { sigismember(&blocked, $0) == 1 }.map(String.init).joined(separator: ","))
            exit(0)
        }
        // Tests/live/bar.sh, in a virtual machine: no check, but the bar on the screen, which says itself how it stands.
        if let folder = BarLive.folder { BarLive.start(folder) }
        // Before any check: none of them comes to the screen.
        ScreenGuard.set()
        // Tests/BrowserHarness/run.sh, in a virtual machine: a real harness with the browser. Before the checks' own
        // variables: the harness reads the throwaway home that the script made.
        if getenv("SHELLSTAR_TEST_ONLY").map({ String(cString: $0) }) == "browser-wire" {
            EndpointKeys.current = MemoryKeys()
            Task { exit(await BrowserWireCheck(ProcessInfo.processInfo.environment).run() ? 0 : 1) }
            RunLoop.main.run()
        }
        if getenv("SHELLSTAR_TEST_ONLY").map({ String(cString: $0) }) == "browser-live" {
            EndpointKeys.current = MemoryKeys()
            _ = TestApp.shared
            Task { do { try await browserLive() } catch { fatalError("FAILED: \(error)") } }
            RunLoop.main.run()
        }
        // Before anything is set up, as this one is to end where it stands. See `networkAllowNever`.
        if let place = ProcessInfo.processInfo.environment["SHELLSTAR_REACH"], ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "keychainreach" { keychainReach(place); return }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("shellstar-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        scratch.append(temp)
        // Before anything reads the environment: should a check ever fall through to the real requests,
        // they find settings without a key that point at a port nothing listens on, not at the oMLX on this Mac.
        let nowhere = temp.appendingPathComponent("no-omlx.json")
        try Data(#"{"server":{"host":"127.0.0.1","port":1}}"#.utf8).write(to: nowhere)
        setenv("SHELLSTAR_OMLX_SETTINGS", nowhere.path, 1)
        // The custom endpoint's key: a Keychain in memory, so that no check reads or writes the login keychain.
        EndpointKeys.current = MemoryKeys()
        // "Start oMLX" runs this. A check puts a stand-in there.
        setenv("SHELLSTAR_OMLX_CLI", temp.appendingPathComponent("omlx-cli").path, 1)
        // Nobody's Splash is looked for, nor what it keeps in their home folder.
        setenv("SHELLSTAR_SPLASH", temp.appendingPathComponent("no-splash").path, 1)
        setenv("SHELLSTAR_SPLASH_HOME", temp.appendingPathComponent("no-splash-home").path, 1)
        // Claude Code's folder, with its transcripts and settings, and an administrator's settings: a check that falls
        // through to the real readers finds empty folders of its own, never this Mac's, which can hold tokens.
        setenv("CLAUDE_CONFIG_DIR", temp.appendingPathComponent("claude-config").path, 1)
        setenv("SHELLSTAR_CLAUDE_MANAGED_SETTINGS", temp.appendingPathComponent("managed-settings.json").path, 1)
        // As in an app started from a shell that has git's variables set.
        setenv("GIT_AUTHOR_NAME", "Leftover", 1)
        // Should a check ever fall through to the app's own update check, it asks a port nothing listens on, not GitHub.
        setenv("SHELLSTAR_UPDATE_FEED", "http://127.0.0.1:1/releases", 1)
        // The benchmark's run folders: a benchmark window of the checks measures and deletes its own, never this Mac's.
        setenv("SHELLSTAR_BENCH_DIR", temp.appendingPathComponent("bench-runs").path, 1)
        // The folder of the chats without a project: every page and row asks for it, and finds one of the checks' own.
        setenv(LooseChats.variable, temp.appendingPathComponent("loose-chats").path, 1)
        // The copies kept for Undo. The chats of the other checks take none: the checks of Undo have a keeper of their own.
        setenv("SHELLSTAR_UNDO_DIR", temp.appendingPathComponent("undo-copies").path, 1)
        // The folder of the chats without a project, which the sidebar and the project page ask about: never this Mac's.
        setenv("SHELLSTAR_CHATS_DIR", temp.appendingPathComponent("loose/Chats").path, 1)
        // Hermes Agent's home, where Settings puts the browser's skill: a check that falls through to the real one finds
        // an empty folder of its own, never this Mac's, which holds the person's skills and keys.
        // The live check of a chat's way to its model has a whole home of its own, with Hermes Agent's in it.
        if getenv("SHELLSTAR_LIVE_STEPS").map({ String(cString: $0) }) != "door" { setenv("HERMES_HOME", temp.appendingPathComponent("hermes-home").path, 1) }
        // Most checks were written for chats in their terminals: a new one begins there unless a check chooses otherwise.
        setenv("SHELLSTAR_NEW_CHATS", "terminal", 1)
        // Whether a program outside the app has a conversation open is asked of the checks' own stand-ins only.
        setenv("SHELLSTAR_OTHER_WRITERS", "none", 1)
        // Only now: the environment is read once, by the first who asks.
        UndoKeeper.shared.keeps = false
        if CommandLine.arguments.contains("--render") {
            defer { try? fm.removeItem(at: temp) }
            try render(Store(temp))
            return
        }
        // The first to ask decides what the application object is. No check runs the real one. The run against real harnesses
        // needs none, and goes on in a VM whose window server doesn't answer.
        if getenv("SHELLSTAR_TEST_ONLY").map({ String(cString: $0) }) != "acp-models-live" { _ = TestApp.shared }
        // Standard input that stays open and never ends, like a terminal's. Whatever the checks or the app
        // start must not read it: a program that did would wait for ever.
        var ends: [Int32] = [0, 0]
        precondition(pipe(&ends) == 0 && dup2(ends[0], 0) == 0)
        // The checks wait for saves and launches, which finish on the main actor. Keep its run loop turning.
        Task {
            do { try await run(temp) } catch { fatalError("FAILED: \(error)") }
            try? fm.removeItem(at: temp)
            exit(0)
        }
        RunLoop.main.run()
    }

    /// Draws the views off screen. Kept out of a task so that the short run-loop turns below also deliver main-queue work.
    static func render(_ store: Store) throws {
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        _ = NSApplication.shared
        var services = inert
        // The first project is in a repository with three changes. The others are plain folders.
        let pagesOnly = ["page", "tray"].contains(ProcessInfo.processInfo.environment["SHELLSTAR_RENDER_ONLY"])
        services.repository = { $0.hasSuffix("/shellstar") || pagesOnly && $0.hasSuffix("/coffee-store") ? Repository(branch: "main") : nil }
        services.changes = { _ in 3 }
        // Where a worktree of the first project would go. Nothing of it is on the disk.
        services.plan = { path, branch in
            let name = branch.trimmingCharacters(in: .whitespaces)
            guard name != "main" else { throw WorktreePlan.Fault(text: "A branch named main is there already.") }
            let folder = path + "-worktrees/" + URL(fileURLWithPath: path).lastPathComponent + "-" + Git.slug(name)
            return WorktreePlan(source: path, folder: folder, project: folder, branch: name)
        }
        services.harnesses = { _, _ in found.withLock { $0 } }
        // Whether the engine is on the Mac, for the pictures of a first start without one.
        let engineThere = Shared(true)
        services.present = { _ in engineThere.get() }
        // The harness says its version only for the picture of a project that could be updated.
        let installed = Shared<String?>(nil)
        services.version = { _, _ in installed.get() }
        services.newest = { _ in "2.1.346" }
        // Claude Code's settings files that send its chats elsewhere, for the pictures that show the warning.
        let overrides = Shared<[ClaudeOverride]>([])
        services.claudeSettings = { _ in overrides.get() }
        // The earlier chats of the harnesses other than Claude Code, for the pictures of a project with chats of several.
        let histories = Shared<[String: [Chat]]>([:])
        services.history = { tool, _ in histories.get()[tool] ?? [] }
        /// SHELLSTAR_RENDER_ONLY=browser draws only the pictures of the browser pane, =chats draws only the pictures of chats in several harnesses, =header only those of the
        /// window's header, =sidebar only those of the sidebar with many chats, =stuck only those of chats that may be
        /// going in circles, =chatview only those of the Chat view, =reading those of its conversation in every state,
        /// =network only those of the chats' connections, and =checksetup only Check Setup's, which is quicker. =context draws only those of the context's item in the status
        /// bar and of its popover, =attachments only those of what goes with a message in the Chat view, =bench only the
        /// Harness Benchmark's, =instructions those of a project's instructions on its page and in their sheet, =projects
        /// those of the window with its projects, its sheets and Settings, and =welcome only those of a first start and of a
        /// project with no model.
        /// =projectcheck draws only those of a project's own check after a turn.
        /// =gitwork draws only those of that group.
        /// =firstmodel draws only the pages of a Mac that has no model yet.
        /// =loosechats draws only those of that group, =page only a project's page in its states, and =tray the tray under its field.
        /// =modelpanel draws only the model's and the effort's buttons and panels.
        /// =benchown draws only those of that group, and =settings every page of Settings whole.
        let only = ProcessInfo.processInfo.environment["SHELLSTAR_RENDER_ONLY"]
        // The folder of the chats without a project, for as long as the pictures are drawn: what the ones of those chats
        // leave behind still asks for it in the next appearance.
        setenv(LooseChats.variable, store.dir.appendingPathComponent("Chats").path, 1)
        if only == "network" { try renderNetwork(Store(store.dir.appendingPathComponent("network-pictures"))); return }
        if only == "browser" { try renderBrowser(Store(store.dir.appendingPathComponent("browser-pictures"))); return }
        if only == "checksetup" { try renderCheckSetup(Store(store.dir.appendingPathComponent("check-pictures"))); return }
        // SHELLSTAR_RENDER_ONLY=undo draws the states of Undo a Turn, into build/undo.
        if only == "undo" { try renderUndo(); return }
        // SHELLSTAR_RENDER_ONLY=update draws the Software Update window as it offers a new version, into build/update.
        if only == "update" { try renderUpdateWindow(store); return }
        // SHELLSTAR_RENDER_ONLY=splash draws Splash in the model's panel, its models to get and Settings › Engine, into build/splash.
        if only == "splash" { try renderSplash(store.dir.appendingPathComponent("splash-pictures")); return }
        // SHELLSTAR_RENDER_ONLY=aster draws the star over the composer in every act, into build/aster.
        if only == "aster" { try renderAster(); try renderAsterPlace(store); return }
        if only == "commands" { try renderCommands(); return }
        // SHELLSTAR_RENDER_ONLY=runs draws several steps as one line, and a long turn whole, into build/runs.
        // SHELLSTAR_RENDER_ONLY=crew draws the frame of the agents at work, and once they are through, into build/crew.
        if only == "crew" { try renderCrew(Store(store.dir.appendingPathComponent("crew-pictures"))); return }
        // SHELLSTAR_RENDER_ONLY=tables draws Markdown tables in the column, into build/tables.
        if only == "tables" { try renderTables(); return }
        // SHELLSTAR_RENDER_ONLY=styles draws the model's words in every style of Settings › Appearance › Reading, into build/styles.
        if only == "styles" { try renderStyles(Store(store.dir.appendingPathComponent("styles-pictures"))); return }
        // SHELLSTAR_RENDER_ONLY=appearance draws the page Appearance of Settings, into build/appearance.
        if only == "appearance" { try renderAppearance(Store(store.dir.appendingPathComponent("appearance-pictures"))); return }
        // SHELLSTAR_RENDER_ONLY=agents draws the page of a chat's agents beside it, into build/agents.
        if only == "agents" { try renderAgents(Store(store.dir.appendingPathComponent("agents-pictures"))); return }
        // SHELLSTAR_RENDER_ONLY=whyslow draws the row under a reply with what its time went to, into build/whyslow.
        if only == "whyslow" { try renderLoss(Store(store.dir.appendingPathComponent("whyslow-pictures"))); return }
        if only == "runs" { try renderRuns(Store(store.dir.appendingPathComponent("runs-pictures"))); return }
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                chats: { _ in pageRecords.get() ?? sample }, fetch: { _, _ in fatalError("Unexpected request during render") },
                                services: services)
        state.catalog = result
        state.speeds = [large: Speed(generation: 42.4, prompt: 510), medium: Speed(generation: 61)]
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = ["shellstar", "design-system", "coffee-store", "studio-site"].enumerated().map {
            Project(path: home + "/Sites/" + $0.element, time: stamp - [120,2040,7200,172800][$0.offset], pinned: $0.offset < 1)
        }
        state.path = state.projects[0].path
        state.saved = [state.path:large]
        state.chats = sample
        // SHELLSTAR_RENDER_ONLY=words draws a question answered from the composer, into build/words.
        if only == "words" { try renderWords(state); return }
        func children(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { children($0) }
        }
        /// Turns black and dark grey into white and light grey, and leaves coloured and light pixels alone: those were
        /// drawn for a dark window already, such as the white symbols on Settings' tiles. The bitmap holds colour that
        /// is already multiplied by its alpha, so the opposite of a value is the alpha less the value.
        func relight(_ rep: NSBitmapImageRep) {
            guard rep.bitsPerSample == 8, rep.samplesPerPixel == 4, !rep.isPlanar, let data = rep.bitmapData else { return }
            let alpha = rep.bitmapFormat.contains(.alphaFirst) ? 0 : 3, first = alpha == 0 ? 1 : 0
            for y in 0 ..< rep.pixelsHigh {
                for x in 0 ..< rep.pixelsWide {
                    let pixel = data + y * rep.bytesPerRow + x * 4
                    let colour = [pixel[first], pixel[first + 1], pixel[first + 2]]
                    guard colour.max()! - colour.min()! < 24, Int(colour.max()!) * 4 < Int(pixel[alpha]) else { continue }
                    for i in 0 ..< 3 { pixel[first + i] = pixel[alpha] - min(pixel[alpha], colour[i]) }
                }
            }
        }
        /// The sidebar's search field and the bar at its bottom (Open Folder…) are vibrant on the sidebar's glass: what
        /// they draw is a mask, and where it covers, the window server shows what is behind it through a colour matrix
        /// (`vibrantColorMatrix`) that the appearance picks, a little darker in a light window and lighter in a dark one.
        /// Off screen nothing does that, and the field's fill comes out as the white it is drawn in and Open Folder… as its
        /// black, in a dark window too. Here each such layer of the sidebar is drawn on its own for its mask and filled with
        /// what its matrix makes of the sidebar's own colour, in a layer in its place, until the returned closure puts the
        /// window back. The list's rows are left to the pictures' own way with them, below.
        func vibrancy(_ window: NSWindow, in controls: [NSView], _ appearance: NSAppearance?) -> () -> Void {
            let bounds = window.contentView?.superview?.bounds ?? .zero
            guard let glass = controls.first(where: {
                $0 is NSGlassEffectView && $0.superview?.className.contains("SplitViewItem") == true
                    && $0.convert($0.bounds, to: nil).minX == 0 && $0.bounds.width < bounds.width / 2
            }), let root = glass.layer else { return {} }
            let lists = Set(children(glass).filter { $0 is NSScrollView }.compactMap { $0.layer.map(ObjectIdentifier.init) })
            func matrix(_ layer: CALayer) -> [CGFloat]? {
                for case let filter as NSObject in layer.filters ?? [] where (filter.value(forKey: "name") as? String) == "vibrantColorMatrix" {
                    guard let value = filter.value(forKey: "inputColorMatrix") as? NSValue else { return nil }
                    var numbers = [Float](repeating: 0, count: 20)
                    numbers.withUnsafeMutableBytes { value.getValue($0.baseAddress!, size: $0.count) }
                    return numbers.map { CGFloat($0) }
                }
                return nil
            }
            var vibrant: [(layer: CALayer, matrix: [CGFloat])] = []
            func walk(_ layer: CALayer) {
                guard !lists.contains(ObjectIdentifier(layer)), !layer.isHidden, layer.opacity > 0 else { return }
                if let m = matrix(layer) { vibrant.append((layer, m)) } else { (layer.sublayers ?? []).forEach(walk) }
            }
            walk(root)
            vibrant.forEach { $0.layer.isHidden = true }
            // The sidebar's colour, from the window as drawn without them, halfway down its left edge, where nothing else is.
            var behind: [CGFloat] = [0, 0, 0, 1]
            (appearance ?? window.effectiveAppearance).performAsCurrentDrawingAppearance {
                if let colour = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) {
                    behind = [colour.redComponent, colour.greenComponent, colour.blueComponent, 1]
                }
            }
            if let frame = window.contentView?.superview?.layer, let context = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
               let data = context.data?.assumingMemoryBound(to: UInt8.self) {
                context.translateBy(x: -4, y: -bounds.midY)
                frame.render(in: context)
                if data[3] == 255 { behind = (0 ..< 4).map { CGFloat(data[$0]) / 255 } }
            }
            let scale = window.backingScaleFactor
            var undo: [() -> Void] = vibrant.map { item in { item.layer.isHidden = false } }
            for (layer, m) in vibrant {
                // What the matrix makes of that colour, and how much of it shows where the mask covers.
                let row = { (r: Int) in (0 ..< 4).reduce(m[r * 5 + 4]) { $0 + m[r * 5 + $1] * behind[$1] } }
                let shown = (0 ..< 3).map { min(1, max(0, row($0))) }
                let cover = min(1, max(0, row(3)))
                let width = Int((layer.bounds.width * scale).rounded(.up)), height = Int((layer.bounds.height * scale).rounded(.up))
                guard cover > 0, width > 0, height > 0, let parent = layer.superlayer,
                      let mask = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let data = mask.data?.assumingMemoryBound(to: UInt8.self) else { continue }
                // The layer's own drawing comes out upside down in a bitmap's coordinates.
                mask.translateBy(x: 0, y: CGFloat(height))
                mask.scaleBy(x: scale, y: -scale)
                layer.isHidden = false
                layer.render(in: mask)
                layer.isHidden = true
                for y in 0 ..< height {
                    for x in 0 ..< width {
                        let pixel = data + y * mask.bytesPerRow + x * 4
                        let alpha = CGFloat(pixel[3]) / 255 * cover
                        for i in 0 ..< 3 { pixel[i] = UInt8((shown[i] * alpha * 255).rounded()) }
                        pixel[3] = UInt8((alpha * 255).rounded())
                    }
                }
                let stand = CALayer()
                stand.frame = layer.frame
                stand.contents = mask.makeImage()
                stand.contentsScale = scale
                stand.contentsGravity = .resize
                parent.insertSublayer(stand, above: layer)
                undo.append { stand.removeFromSuperlayer() }
            }
            return { undo.forEach { $0() } }
        }
        /// Gives the main thread's tasks and layouts their turns: for a moment, and then on until what is meant is there. On
        /// a busy Mac that can take longer than any moment; 5 seconds are the most.
        func settle(_ moment: TimeInterval, _ done: () -> Bool) {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: moment))
            let end = Date(timeIntervalSinceNow: 5)
            while !done() && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
        }
        /// `ready`: what the window has to say before it is drawn and closed, waited for as `settle` does.
        func render<Content: View>(_ root: Content, _ name: String, _ size: CGSize, _ appearance: NSAppearance?, ready: () -> Bool = { true }) throws {
            let window: NSWindow
            if name.hasPrefix("Projects") || name.hasPrefix("Open") || name.hasPrefix("Header") || name.hasPrefix("Welcome") || name.hasPrefix("Settings")
                || name.hasPrefix("Benchmark") || name.hasPrefix("Sidebar") || name.hasPrefix("Stuck") || name.hasPrefix("ChatView") || name.hasPrefix("Page-") {
                // Settings is narrower than the main window can be.
                window = LauncherWindow.make(root: root, size: size, appearance: appearance, minimum: name.contains("Settings-") ? LauncherLayout.settingsMinimum : LauncherLayout.minimum)
            } else if name.hasPrefix("Steps-") {
                window = FirstStepsWindow.make(root: root, frame: CGRect(origin: .zero, size: size))
                window.appearance = appearance
            } else {
                window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
                window.appearance = appearance
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: root)
            }
            defer { window.contentViewController = nil; window.close() }
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.18))
            // The bar's items take their places a few turns after the window's first layout, later on a busy Mac.
            let late = Date(timeIntervalSinceNow: 5)
            while name.hasPrefix("ChatView"), !barInView(window), Date() < late { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
            // The benchmark's sidebar makes its list a turn after the window's first layout, and the toolbar's capsule
            // takes the room it has a turn after it.
            // So do the words under a page's field.
            if name.hasPrefix("Benchmark") || name.hasPrefix("Header") || name.hasPrefix("ChatView") || name.hasPrefix("Page-") {
                window.displayIfNeeded()
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            }
            // A project's branch and the count of its changes, and its earlier chats, are read away from the main thread.
            func looked() -> Bool {
                if name.hasPrefix("Projects") { return state.chosen == nil || state.repository?.changes != nil }
                if name.hasPrefix("Chats") { return children(view).compactMap { $0 as? NSTableView }.first?.numberOfRows == chatRows }
                return true
            }
            settle(0) { looked() && ready() }
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let output = view.superview ?? view
            let bounds = output.bounds
            let controls = children(output)
            if name.hasPrefix("Projects") {
                let toolbar = window.toolbar?.items ?? []
                if let list = controls.compactMap({ $0 as? NSOutlineView }).first {
                    check(list.selectedRow == 1 && list.numberOfRows == 5, "One list, Chats first and then the projects, the pinned one before the others, without headings · " + name)
                }
                // The title is the selected project, not the app's name.
                check(!toolbar.isEmpty && window.title == "shellstar", "Window titled with its project, and a native toolbar · " + name)
                check(controls.contains { $0 is NSSplitView } && controls.contains { $0 is NSOutlineView },
                      "Split view and sidebar list · " + name)
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 100 },
                      "Sidebar search field · " + name)
            }
            if name.hasPrefix("Models") {
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 200 }, "Model search field · " + name)
            }
            if name.hasPrefix("Projects"), let model = state.chosen {
                // The row's button gives way to a spinner while the model is on its way in, and only then.
                check(controls.contains { $0 is NSProgressIndicator } == state.loading(model),
                      "Model Status shows a spinner only while the model loads · " + name)
                check(state.repository?.summary == "main · 3 changes", "The branch and its changes are in the header · " + name)
            }
            if name.hasPrefix("Open"), let list = controls.compactMap({ $0 as? NSOutlineView }).first {
                // A row for each project and one for each open chat, under its project. Chats has its own always.
                let row = state.projects.contains { LooseChats.is($0.path) } ? 0 : 1
                check(list.numberOfRows == state.projects.count + row + state.terminals.chats.count && window.title == state.terminals.shown.map(SidebarWords.title)
                      && window.subtitle == state.terminals.shown.map { state.headerLine($0).words },
                      "Open chats are listed under their projects, and the window is named after the shown chat and where it works · " + name)
            }
            if name.hasPrefix("Chats") {
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 200 }
                      && controls.compactMap({ $0 as? NSTableView }).first?.numberOfRows == chatRows,
                      "Chat search field, one row per chat and a heading for each day · " + name)
            }
            if name.hasPrefix("ChatView") {
                // The whole window's pictures have widths where the facts are signs.
                check(barInView(window) && surfaceItem(window) != nil, "The bar has the chat's name, Chat | Terminal and the side pane's button in view · " + name)
            }
            guard let rep = output.bitmapImageRepForCachingDisplay(in: bounds) else { fatalError() }
            // In a window the rows that scroll under the toolbar, the search field and the bar at the bottom are faded
            // away by the scroll edge effect. Off screen they are drawn sharp, over the search field: the sidebar's own
            // pictures leave the list out here and draw only the rows in view, below.
            let sidebarList = name.hasPrefix("Sidebar") || name.hasPrefix("Welcome")
                ? controls.compactMap({ $0 as? NSOutlineView }).min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
                : nil
            sidebarList?.isHidden = true
            let vibrant = vibrancy(window, in: controls, appearance)
            defer { vibrant() }
            appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: bounds, to: rep) }
            sidebarList?.isHidden = false
            // The Chat view's conversation scrolls under the toolbar, where a window fades it out with the scroll edge
            // effect. Off screen it is drawn sharp, through the toolbar: the band over the conversation is drawn again
            // without it, as the faded edge looks.
            if name.hasPrefix("ChatView"), let window = output.window,
               let scroll = controls.compactMap({ $0 as? NSScrollView }).filter({ !($0.documentView is NSOutlineView) })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) {
                let frame = scroll.convert(scroll.bounds, to: nil), top = window.contentLayoutRect.maxY
                let band = output.convert(NSRect(x: frame.minX, y: top, width: frame.width, height: max(0, frame.maxY - top)), from: nil)
                if band.height > 0, let over = output.bitmapImageRepForCachingDisplay(in: band), let graphics = NSGraphicsContext(bitmapImageRep: rep) {
                    scroll.isHidden = true
                    appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: band, to: over) }
                    scroll.isHidden = false
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = graphics
                    over.draw(in: band, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            // Off-screen windows do not have a desktop behind their translucent sidebar.
            if let graphics = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                // The pictures of open chats, Settings and the benchmark are about the sidebar's rows too, so they take
                // this path with a display as well: there the glass layer leaves the list out of an off-screen picture.
                let rowsMatter = name.hasPrefix("Open") || name.hasPrefix("Settings") || name.hasPrefix("Benchmark") || name.hasPrefix("Sidebar")
                    || name.hasPrefix("Stuck") || name.hasPrefix("ChatView") || name.hasPrefix("Page-") || name.hasPrefix("Welcome")
                // The sidebar's list is the leftmost: a SwiftUI table, as the benchmark's results have, is an outline too.
                let lists = controls.compactMap { $0 as? NSOutlineView }
                if NSScreen.screens.isEmpty || rowsMatter,
                   let list = lists.min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }) {
                    // Cache the source list directly because the glass compositing layer
                    // is transparent when there is no display.
                    let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds)!
                    // Off screen the selection comes out as a black block that hides its row. For the pictures of
                    // open chats and Settings the row is drawn unselected, over the grey that a selection has in a window.
                    // The main window's sidebar draws the ground of its row itself.
                    let own = list.selectionHighlightStyle == .none
                    let selected = rowsMatter && list.selectedRow >= 0 && !own
                        ? list.rowView(atRow: list.selectedRow, makeIfNecessary: false) : nil
                    selected?.isSelected = false
                    appearance?.performAsCurrentDrawingAppearance {
                        list.cacheDisplay(in: list.bounds, to: rows)
                        if own, rowsMatter, name.hasSuffix("Dark") { relight(rows) }
                        if let selected, let under = NSGraphicsContext(bitmapImageRep: rows) {
                            // In a dark window the list's text is lit by the material behind it. Off screen there is
                            // none and the text comes out black on black, so what has no colour is turned around.
                            if name.hasSuffix("Dark") { relight(rows) }
                            var row = selected.convert(selected.bounds, to: list).insetBy(dx: 10, dy: 0)
                            if list.isFlipped { row.origin.y = list.bounds.height - row.maxY }
                            NSGraphicsContext.current = under
                            under.compositingOperation = .destinationOver
                            NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                            NSBezierPath(roundedRect: row, xRadius: 8, yRadius: 8).fill()
                            NSGraphicsContext.current = graphics
                        }
                        if name.hasPrefix("Sidebar") || name.hasPrefix("Welcome"), let scroll = list.enclosingScrollView {
                            // The sidebar's own pictures draw only the rows in view, under what floats over them: the
                            // search field, the bar at the bottom and the capsule.
                            let insets = scroll.contentInsets
                            var seen = scroll.convert(scroll.bounds, to: output)
                            seen.origin.y += output.isFlipped ? insets.top : insets.bottom
                            seen.size.height -= insets.top + insets.bottom
                            NSGraphicsContext.saveGraphicsState()
                            NSBezierPath(rect: seen).setClip()
                            rows.draw(in: list.convert(list.bounds, to: output), from: .zero, operation: .destinationOver,
                                      fraction: 1, respectFlipped: true, hints: nil)
                            NSGraphicsContext.restoreGraphicsState()
                        } else {
                            rows.draw(in: list.convert(list.bounds, to: output))
                        }
                    }
                    selected?.isSelected = true
                }
                appearance?.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    bounds.fill(using: .destinationOver)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
            let data = rep.representation(using: .png, properties: [:])!
            if data.count <= 9000 { check(false, "The picture " + name + " is not blank: \(data.count) bytes") }
            try data.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
            if name.hasPrefix("Projects") {
                func visibleRows() -> Int? { children(output).compactMap { $0 as? NSOutlineView }.first?.numberOfRows }
                let searchField = children(output).first { $0 is NSSearchField }
                state.search = "coffee-store"
                settle(0.1) { visibleRows() == 1 && window.title == "coffee-store" }
                check(visibleRows() == 1 && state.selected?.name == "coffee-store" && window.title == "coffee-store",
                      "Native sidebar and window title follow project search · " + name)
                check(children(output).first { $0 is NSSearchField } === searchField, "Sidebar search stays mounted · " + name)
                state.search = ""
                settle(0.1) { visibleRows() == 5 }
                check(visibleRows() == 5, "Clearing search lists every project again · " + name)
                state.path = state.projects[0].path
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            }
        }
        /// The size a sheet takes when nothing holds it to another.
        func fitted<Content: View>(_ root: Content) -> CGSize {
            let size = NSHostingView(rootView: root).fittingSize
            check(size.width == 540 && size.height > 150 && size.height < 420, "A sheet is as tall as what it says")
            return size
        }
        let unloaded = "Qwen4-35B-A3B-Dflash2"
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let suffix = scheme == .light ? "Light" : "Dark"
            let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            NSApp.appearance = appearance
            state.show(.projects)
            /// A first start: no project yet. Once with all a chat needs, and then with one thing after another missing.
            func firstStart() throws {
                let kept = (state.projects, state.path, state.catalog), keptSpeeds = state.speeds
                /// What oMLX lists is the window's to ask for, so the pictures ask through the stand-in.
                func list(_ harnesses: [Harness]?) {
                    found.withLock { $0 = harnesses }
                    Task { await state.survey() }
                    settle(0.15) { state.listed == harnesses }
                }
                /// The field has the harness and the model that a first chat takes before it is drawn.
                func draw(_ name: String, _ size: CGSize) throws {
                    state.standAtStart()
                    settle(0.05) { !state.looseUnsettled }
                    state.settleDraft()
                    try render(PickerView(state: state), name, size, appearance)
                    check(state.starts && state.projects.isEmpty && !fm.fileExists(atPath: LooseChats.folder), "The picture made no project and no folder: \(name)")
                }
                let keptLeave = state.notificationLeave
                state.projects = []
                state.path = ""
                state.notificationLeave = .notAsked
                list(Harness.parse("  claude  Claude Code (installed)\n  codex  Codex (installed)\n  opencode  OpenCode (not installed)"))
                check(state.selected == nil && state.requirements.allSatisfy(\.met) && state.requirements[1].text == "Claude Code and 1 more"
                      && state.updates.held,
                      "A first start with all a chat needs, which asks GitHub nothing before the first project · " + suffix)
                for (name, size) in [("", LauncherLayout.standard), ("-Small", LauncherLayout.minimum), ("-Wide", CGSize(width: 1300, height: 760))] { try draw("Welcome-" + suffix + name, size) }
                state.draft?.conversation?.draft = "Which beans suit a tasting for eight people?"
                try draw("Welcome-" + suffix + "-Written", LauncherLayout.standard)
                state.draft?.conversation?.draft = ""
                // The person's own settings send every Claude Code chat elsewhere: the page says so of each file.
                let ownSettings = ClaudeOverride(file: home + "/.claude/settings.json", place: .user, keys: ["ANTHROPIC_BASE_URL"], local: false)
                overrides.set([ownSettings])
                state.readClaudeSettings()
                settle(0.15) { state.claudeOverrides == [ownSettings] }
                state.notificationLeave = .allowed
                check(state.requirements.map(\.kind) == [.server, .harness, .models, .settings] && !state.requirements[3].met,
                      "A first start whose Claude Code settings send chats elsewhere · " + suffix)
                try draw("Welcome-" + suffix + "-ClaudeSettings", LauncherLayout.standard)
                overrides.set([])
                state.readClaudeSettings()
                settle(0.15) { state.claudeOverrides.isEmpty }
                state.catalog = Catalog(state: .offline)
                try draw("Welcome-" + suffix + "-Stopped", LauncherLayout.standard)
                state.notificationLeave = .denied
                list(Harness.known.map { item -> Harness in var item = item; item.installed = false; return item })
                check(state.requirements.map(\.remedy) == [.start, .install, .none] && !state.requirements.contains(where: \.met),
                      "A first start with oMLX stopped and no harness · " + suffix)
                try draw("Welcome-" + suffix + "-Missing", LauncherLayout.minimum)
                state.catalog = kept.2
                try draw("Welcome-" + suffix + "-NoHarness", LauncherLayout.standard)
                try draw("Welcome-" + suffix + "-NoHarness-Small", LauncherLayout.minimum)
                state.catalog = Catalog(state: .offline)
                // No engine at all, and Ollama alone while oMLX is the one chosen: where to get one, and the one that is there.
                engineThere.set(false)
                list(nil)
                settle(0.1) { state.absent }
                check(state.absent && state.requirements[0].remedy == .download && !state.lacksOnlyOMLX, "A first start with no engine · " + suffix)
                try draw("Welcome-" + suffix + "-NoEngine", LauncherLayout.standard)
                try draw("Welcome-" + suffix + "-NoEngine-Small", LauncherLayout.minimum)
                engineThere.set(true)
                // The engine and a harness are there, and no model yet; then only models that are too small.
                state.catalog = Catalog(state: .empty)
                list(Harness.parse("  claude  Claude Code (installed)"))
                check(state.requirements.last == Requirement(kind: .models, text: "None yet", met: false, remedy: .model), "A first start with no model · " + suffix)
                try draw("Welcome-" + suffix + "-NoModel", LauncherLayout.standard)
                state.catalog = Catalog(state: .ready, models: [Model(id: "Qwen4-4B-oQ4", alias: "", loaded: false, loading: false, favorite: false, limit: 32768,
                                                                      reason: "Requires 48K", blocked: true, estimated: false)])
                try render(PickerView(state: state), "Welcome-" + suffix + "-SmallModels", LauncherLayout.standard, appearance)
                // A custom endpoint at a wrong address, and what Settings says of one that answers and tells little.
                try store.setEngine(.endpoint)
                try store.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:8080", preset: .generic, wires: ["chat"]))
                state.readEngines()
                (state.path, state.path) = ("", LooseChats.folder)
                // The window looks at another engine anew. What it finds there is set here.
                settle(0.4) { state.catalog.state == .checking }
                var astray = Catalog(state: .invalid)
                astray.engine = EngineKind.endpoint.name
                state.catalog = astray
                check(state.requirements[0].text == "Check the endpoint's address in Settings" && state.requirements[0].remedy == .configure,
                      "A first start whose endpoint is at a wrong address · " + suffix)
                check(ProjectWord.of(state).act == .settings, "Its line goes to Settings: \(state.engine.kind) \(ProjectWord.of(state)) · " + suffix)
                try draw("Welcome-" + suffix + "-Endpoint", LauncherLayout.standard)
                try draw("Welcome-" + suffix + "-Endpoint-Small", LauncherLayout.minimum)
                state.endpointFinding = EndpointEngine.finding(EndpointExamination(state: .ready, preset: .generic, unsure: [.chat], models: ["qwen", "gemma", "phi"]))
                for pane in [SettingsPane.engine, .harnesses] {
                    state.settingsNavigation.show(pane)
                    try render(SettingsView(state: state), "Welcome-Settings-" + pane.rawValue + "-" + suffix, LauncherLayout.settings, appearance)
                }
                state.settingsNavigation.show(.general)
                state.endpointFinding = ""
                try store.saveEndpoint(nil)
                try store.setEngine(.standard)
                state.readEngines()
                list(nil)
                // A project with no model to choose, and a wide window too short for its page, whose buttons are at its foot.
                (state.projects, state.path) = (kept.0, kept.1)
                state.catalog = Catalog(state: .empty)
                try render(PickerView(state: state), "Projects-" + suffix + "-NoModel", LauncherLayout.standard, appearance)
                state.catalog = kept.2
                try render(PickerView(state: state), "Projects-" + suffix + "-Wide", CGSize(width: 1300, height: 600), appearance)
                // Beside projects Chats is first, quiet while nobody has used it, and its page is as any other.
                try render(PickerView(state: state), "Sidebar-Unused-" + suffix, LauncherLayout.standard, appearance)
                state.path = LooseChats.folder
                state.settleDraft()
                try render(PickerView(state: state), "Sidebar-Unused-Page-" + suffix, LauncherLayout.standard, appearance)
                check(state.unmade && !state.starts && !fm.fileExists(atPath: LooseChats.folder), "The page of the chats that nobody has begun yet, beside projects · " + suffix)
                state.path = kept.1
                state.notificationLeave = keptLeave
                // The engine was another one meanwhile, and what the window knew of this one went with that.
                state.speeds = keptSpeeds
                check(state.updates.held == state.projects.isEmpty, "With a project again, the daily look is no longer held · " + suffix)
            }
            if only == "welcome" { try firstStart(); continue }
            if only == "chats" {
                try renderHarnesses(state, histories, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "header" {
                try renderHeader(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "sidebar" {
                try renderSidebar(store.dir.appendingPathComponent("sidebar-" + suffix), suffix) { try render($0, $1, $2, appearance, ready: $3) }
                continue
            }
            if only == "stuck" {
                try renderStuck(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "chatview" {
                try renderChatView(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "reading" {
                try renderReading(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "attachments" {
                try renderChatAttachments(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "composer" {
                try renderComposer(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "syntax" {
                try renderChatSyntax(suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "context" {
                try renderContext(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "server" {
                try renderServer(suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "chatwindow" {
                try renderChatWindow(Store(store.dir.appendingPathComponent("window-pictures-" + suffix)), suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "writing" {
                try renderWriting(Store(store.dir.appendingPathComponent("writing-pictures-" + suffix)), suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "slash" {
                try renderSlash(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "bench" {
                try renderBenchmark(state, suffix) { try render($0, $1, $2, appearance) }
                try renderBenchMatrix(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            // SHELLSTAR_RENDER_ONLY=benchsee draws what one sees of a benchmark's tasks.
            if only == "benchsee" {
                try renderBenchSee(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "harnessupdates" {
                try renderHarnessUpdates(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "approval" {
                try renderApproval(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "keeping" {
                try renderKeeping(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "prompts" {
                try renderPrompts(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "fence" {
                try renderFence(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "away" {
                try renderAway(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "runlater" {
                try renderRunLater(suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "projectcheck" {
                try renderProjectCheck(suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "gitwork" {
                try renderGitWork(suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "benchown" {
                try renderBenchOwn(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "instructions" {
                try renderInstructions(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "modelpanel" {
                try renderModelPanel(store.dir, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "page" {
                try renderProjectPage(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "tray" {
                try renderProjectTray(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "firstmodel" {
                try renderFirstModel(Store(store.dir.appendingPathComponent("first-model-pictures")), suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "firststeps" {
                try renderFirstSteps(suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "loosechats" {
                try renderLooseChats(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "settings" {
                try renderSettings(Store(store.dir.appendingPathComponent("settings-pictures-" + suffix)), suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            for size in [LauncherLayout.standard, LauncherLayout.minimum] {
                let compact = size == LauncherLayout.minimum
                try render(PickerView(state: state), "Projects-" + suffix + (compact ? "-Small" : ""), size, appearance)
            }
            // The states of the Model Status row: on disk with a Load button, loading with an estimate,
            // and too large for the limit, which is the longest line and so is drawn in the small window.
            state.saved[state.path] = unloaded
            try render(PickerView(state: state), "Projects-" + suffix + "-OnDisk", LauncherLayout.standard, appearance)
            let index = state.catalog.models.firstIndex { $0.id == unloaded }!
            state.catalog.models[index].size = 60 * gigabyte
            try render(PickerView(state: state), "Projects-" + suffix + "-TooLarge-Small", LauncherLayout.minimum, appearance)
            state.catalog.models[index].size = 15 * gigabyte
            state.catalog.models[index].loading = true
            state.apply(state.catalog)
            try render(PickerView(state: state), "Projects-" + suffix + "-Loading-Small", LauncherLayout.minimum, appearance)
            state.show(.models)
            try render(ModelBrowser(state: state), "Models-" + suffix, CGSize(width: 520, height: 384), appearance)
            state.catalog.models[index].loading = false
            state.saved[state.path] = large
            state.show(.chats)
            try render(ChatBrowser(state: state), "Chats-" + suffix, CGSize(width: 560, height: 420), appearance)
            // The two sheets of a project: its launch options with the command line they lead to, and a
            // new branch with the place its worktree goes to.
            state.show(.options)
            state.optionsDraft = "--cross-session --permission-mode plan --add-dir ~/Sites/design-system"
            check(state.optionsFault == nil && state.optionsPreview?.hasPrefix("omlx launch claude --model \(large) --cross-session -- --permission-mode plan") == true,
                  "A line of options and its command line · " + suffix)
            try render(LaunchOptionsSheet(state: state), "Options-" + suffix, fitted(LaunchOptionsSheet(state: state)), appearance)
            state.optionsDraft = "--model other"
            check(state.optionsFault != nil && state.optionsPreview == nil, "A line that cannot be taken · " + suffix)
            try render(LaunchOptionsSheet(state: state), "Options-" + suffix + "-Fault", fitted(LaunchOptionsSheet(state: state)), appearance)
            state.show(.worktree)
            state.worktreeDraft = "fix/login-redirect"
            check(state.worktreePlan?.folder == home + "/Sites/shellstar-worktrees/shellstar-fix-login-redirect" && state.worktreeProblem.isEmpty,
                  "A new branch and where its worktree goes · " + suffix)
            try render(WorktreeSheet(state: state), "Worktree-" + suffix, fitted(WorktreeSheet(state: state)), appearance)
            state.worktreeDraft = "main"
            check(state.worktreePlan == nil && state.worktreeProblem == "A branch named main is there already.", "A branch that is there already · " + suffix)
            try render(WorktreeSheet(state: state), "Worktree-" + suffix + "-Taken", fitted(WorktreeSheet(state: state)), appearance)
            state.show(.projects)
            // A project whose harness has a newer version, in the small window, where the line is the tightest.
            func read(_ version: String?) {
                installed.set(version)
                Task { await state.checkVersion(fresh: true) }
                settle(0.15) { state.upgrade?.installed == version }
            }
            read("2.1.332")
            check(state.upgrade == Upgrade(harness: state.harness, installed: "2.1.332", newest: "2.1.346"), "A project with a newer harness · " + suffix)
            try render(PickerView(state: state), "Projects-" + suffix + "-Update-Small", LauncherLayout.minimum, appearance)
            read(nil)
            check(state.upgrade == nil, "And without one · " + suffix)
            // Claude Code's settings send this project's chats elsewhere: the details say which files, what each sets, and offer them.
            func settings(_ found: [ClaudeOverride]) {
                overrides.set(found)
                state.readClaudeSettings()
                settle(0.15) { state.claudeOverrides == found }
            }
            let userSettings = ClaudeOverride(file: home + "/.claude/settings.json", place: .user,
                                              keys: ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"], local: false)
            let projectSettings = ClaudeOverride(file: state.path + "/.claude/settings.local.json", place: .local, keys: ["ANTHROPIC_MODEL"])
            settings([projectSettings, userSettings])
            check(state.claudeOverrides == [projectSettings, userSettings], "A project whose chats Claude Code's settings send elsewhere · " + suffix)
            try render(PickerView(state: state), "Projects-" + suffix + "-ClaudeSettings", LauncherLayout.standard, appearance)
            settings([])
            // Settings is a window of its own, drawn here at the size it opens at: each pane, and what a search finds.
            // About says when the app last looked for a new version of itself.
            state.updates.phase = .current
            state.updates.checked = Calendar.current.date(bySettingHour: 14, minute: 5, second: 0, of: Date())
            for pane in SettingsPane.allCases {
                state.settingsNavigation.show(pane)
                let name = pane.title.split(separator: " ").first.map(String.init) ?? pane.rawValue
                try render(SettingsView(state: state), "Settings-" + (pane == .statusBar ? "StatusBar" : name) + "-" + suffix,
                           LauncherLayout.settings, appearance)
            }
            state.settingsNavigation.search = "dock"
            try render(SettingsView(state: state), "Settings-Search-" + suffix, LauncherLayout.settings, appearance)
            // With a custom endpoint saved: its row in Settings › Engine, the sheet its address and key are typed in, and
            // the Engine row a project then has.
            try store.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:8080", preset: .llama, wires: ["messages", "chat"]))
            state.readEngines()
            state.settingsNavigation.show(.engine)
            try render(SettingsView(state: state), "Settings-Engine-Endpoint-" + suffix, LauncherLayout.settings, appearance)
            try render(EndpointSheet(state: state, done: {}), "Endpoint-" + suffix, fitted(EndpointSheet(state: state, done: {})), appearance)
            state.show(.projects)
            try render(PickerView(state: state), "Projects-" + suffix + "-Engine", LauncherLayout.standard, appearance)
            try store.saveEndpoint(nil)
            state.readEngines()
            state.settingsNavigation.show(.general)
            if only == "projects" { continue }
            try renderOpenChats(state, suffix) { try render($0, $1, LauncherLayout.chat, appearance) }
            try renderStuck(state, suffix) { try render($0, $1, $2, appearance) }
            try renderChatView(state, suffix) { try render($0, $1, $2, appearance) }
            try renderSidebar(store.dir.appendingPathComponent("sidebar-" + suffix), suffix) { try render($0, $1, $2, appearance, ready: $3) }
            try renderHeader(state, suffix) { try render($0, $1, $2, appearance) }
            try render(statusBars(result), "StatusBar-" + suffix, CGSize(width: 1100, height: 530), appearance)
            try renderContext(state, suffix) { try render($0, $1, $2, appearance) }
            try renderUpdates(state, suffix) { try render($0, $1, $2, appearance) }
            try renderBenchmark(state, suffix) { try render($0, $1, $2, appearance) }
            try renderBenchMatrix(state, suffix) { try render($0, $1, $2, appearance) }
            try renderBenchSee(state, suffix) { try render($0, $1, $2, appearance) }
            try renderLooseChats(state, suffix) { try render($0, $1, $2, appearance) }
            try renderFirstModel(Store(store.dir.appendingPathComponent("first-model-pictures")), suffix) { try render($0, $1, $2, appearance) }

            try firstStart()
        }
        if only != nil { return }
        try renderMenuBar()
        try renderBrowser(Store(store.dir.appendingPathComponent("browser-pictures")))
        try renderNetwork(Store(store.dir.appendingPathComponent("network-pictures")))
        try renderCheckSetup(Store(store.dir.appendingPathComponent("check-pictures")))
        try renderUndo()
        try renderCommands()
    }

    /// The item in the menu bar in each of its states, on a light and a dark bar, at six times its size.
    static func renderMenuBar() throws {
        let states = [(ChatTally(), 0), (ChatTally(running: 1, working: 1), 2), (ChatTally(running: 1, working: 1), 5),
                      (ChatTally(running: 2, waiting: 2), 0), (ChatTally(running: 3, working: 1, waiting: 12), 7)]
        let zoom: CGFloat = 6, pad: CGFloat = 12, bar: CGFloat = 24
        func bitmap(_ size: CGSize) -> NSBitmapImageRep {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((size.width * zoom).rounded(.up)), pixelsHigh: Int((size.height * zoom).rounded(.up)),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = size
            return rep
        }
        func drawing(in rep: NSBitmapImageRep, _ body: () -> Void) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            body()
            NSGraphicsContext.restoreGraphicsState()
        }
        let width = states.reduce(pad) { $0 + MenuBarMark.size($1.0).width + pad * 2 } - pad
        let picture = bitmap(CGSize(width: width, height: bar * 2))
        drawing(in: picture) {
            for (row, dark) in [false, true].enumerated() {
                let band = NSRect(x: 0, y: row == 0 ? bar : 0, width: width, height: bar)
                NSColor(white: dark ? 0.14 : 0.92, alpha: 1).setFill()
                band.fill()
                var x = pad
                for (tally, frame) in states {
                    // macOS tints the item for the bar it is on. Here the same is done by hand.
                    let image = MenuBarMark.image(tally, frame: frame), tinted = bitmap(image.size)
                    let area = NSRect(origin: .zero, size: image.size)
                    drawing(in: tinted) {
                        image.draw(in: area)
                        (dark ? NSColor.white : NSColor.black).setFill()
                        area.fill(using: .sourceAtop)
                    }
                    // A bitmap draws itself as a copy, which would cut a hole into the bar where the item is clear.
                    tinted.draw(in: NSRect(x: x, y: band.minY + (bar - image.size.height) / 2, width: image.size.width, height: image.size.height),
                                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                    x += image.size.width + pad * 2
                }
            }
        }
        try picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/Preview-MenuBar.png"))
    }

    static func run(_ temp: URL) async throws {
        // Tests/browser.sh runs the browser's checks alone, and SHELLSTAR_TEST_ONLY=updater the app's own updates.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "security" { try await security(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "browser" { try await browser(temp); return }
        // SHELLSTAR_TEST_ONLY=browserscroll runs those of a scroll that reads alone, which "browser" has too.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "browserscroll" { try await answersScroll(temp); return }
        // SHELLSTAR_TEST_ONLY=browserwaits runs the checks of what the browser waits for alone, which "browser" has too.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "browserwaits" { try await browserWaits(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "browserparts" { try await browserParts(temp); return }
        // SHELLSTAR_TEST_ONLY=browserspeed times the browser's steps, and checks nothing: Tests/browser-speed.sh.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "browserspeed" { try await browserSpeed(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "updater" { try await updater(temp); return }
        // SHELLSTAR_TEST_ONLY=updatewindow runs the checks of the Software Update window alone, which "updater" has too.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "updatewindow" { try await updateWindow(temp); return }
        // Tests/hooks.sh runs the hooks' checks alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "hooks" { try await hooks(temp); return }
        // SHELLSTAR_TEST_ONLY=stuck runs the checks of Notice Stuck Chats alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "stuck" { try await stuck(temp); return }
        // SHELLSTAR_TEST_ONLY=chatmodel runs the checks of the Chat view's model, its reducer and its pipes alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatmodel" { try await chatModel(temp); return }
        // SHELLSTAR_TEST_ONLY=whyslow runs of these the figures of a turn and why it was slow alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "whyslow" { chatLocal(); try await chatTurnLoss(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "engines" { try await engines(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "endpointyes" { try await endpointYes(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chathome" { try await chatHome(temp); return }
        // SHELLSTAR_TEST_ONLY=keychain runs the checks of a Keychain that asks the person, or refuses, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "keychain" { try await keychain(temp); return }
        // SHELLSTAR_TEST_ONLY=chatclaude runs the checks of Claude Code's stream for the Chat view alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatclaude" { try await chatClaude(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "ownwords" { try await chatOwnWords(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "commandways" { try await chatCommandWays(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatearly" { try await chatEarly(temp); return }
        // SHELLSTAR_TEST_ONLY=settings runs the Settings window's checks alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "settings" { try await settingsWindow(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "header" { try await header(temp); return }
        // SHELLSTAR_TEST_ONLY=headerrest runs those of the bar at rest alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "headerrest" { try await headerRest(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "sidebar" { try await sidebarList(temp); return }
        // SHELLSTAR_TEST_ONLY=statusbar runs the checks of the bar under a chat, and of the inks, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "statusbar" { try await statusBarChecks(temp); return }
        // SHELLSTAR_TEST_ONLY=writing runs the checks of how fast a model writes, as the app counts it, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "writing" { try await writingPace(); return }
        // SHELLSTAR_TEST_ONLY=composer runs the checks of the composer and of what stands over it alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "composer" { try await composerChecks(temp); return }
        // SHELLSTAR_TEST_ONLY=scrolling scrolls the Chat view's column through conversations of every shape alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "scrolling" { try await chatScrolling(temp); return }
        // SHELLSTAR_TEST_ONLY=runs runs the checks of several steps as one line, and of the words of a command, alone.
        // SHELLSTAR_TEST_ONLY=crew runs the checks of the list of agents and of what their frame makes of it, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "crew" { try await chatAgents(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "runs" { await chatRuns(); try await chatScrollRuns(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "menubar" { try await menuBarMark(temp); return }
        // SHELLSTAR_TEST_ONLY=aster runs the checks of the star over the composer alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "aster" { try await aster(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "diffs" { try await chatDiffs(temp); return }
        // SHELLSTAR_TEST_ONLY=turns runs the checks of chats that take turns on an engine alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "turns" { try await chatTurns(temp); return }
        // SHELLSTAR_TEST_ONLY=network runs the checks of what the chats send and get over the network alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "network" { try await network(temp); return }
        // Parts of it alone, and the browser's wall.
        // SHELLSTAR_TEST_ONLY=keychainrecord is the check of the app's record against another program's, which starts itself with a HOME of its own.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "keychainrecord" { try await keychainRecord(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "localnames" { try await localNames(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "networkwatch" { try await networkWatch(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "networkplaces" { try await networkPlaces(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "networkpage" { try await networkViews(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "enginedoor" { try await engineDoor(temp); return }
        // Splash as an engine of its own, on a stand-in for its program.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "splash" { try await splash(temp); return }
        // A door to an engine that runs, for measuring by hand: SHELLSTAR_DOOR_ENGINE=<port> and SHELLSTAR_DOOR_KEY. Until its input ends.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "doorstands" { try engineDoorStands(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "networksites" { try await networkSites(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "browserwall" { try await browserWall(temp); return }
        // SHELLSTAR_TEST_ONLY=checksetup runs Check Setup's checks alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "checksetup" { try await checkSetup(temp); return }
        // SHELLSTAR_TEST_ONLY=context runs the checks of what fills a chat's context alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "context" { try await contextReports(temp); return }
        // SHELLSTAR_TEST_ONLY=instructions runs the checks of the projects' instructions alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "instructions" { try await instructions(temp); return }
        // SHELLSTAR_TEST_ONLY=kin runs the checks of whose a program is once its parent has gone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "kin" { try await processKin(temp); return }
        // SHELLSTAR_TEST_ONLY=keeping runs the checks of when Claude Code deletes a chat, and of the line that keeps them.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "keeping" { try await claudeKeeping(temp); return }
        // SHELLSTAR_TEST_ONLY=prompts runs the checks of the prompts the person keeps alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "prompts" { try await keptPrompts(temp); return }
        // SHELLSTAR_TEST_ONLY=filemask runs the checks of who may read what the app and its programs make.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "filemask" { try await fileMask(temp); return }
        // SHELLSTAR_TEST_ONLY=loosechats runs the checks of the chats without a project, and of the shortcut's small window, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "loosechats" { try await looseChats(temp); return }
        // SHELLSTAR_TEST_ONLY=startpage runs the checks of the window without a project alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "startpage" { try await startPage(temp); return }
        // SHELLSTAR_TEST_ONLY=firstmodel runs the checks of the model suggested on a Mac that has none, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "firstmodel" { try await firstModel(temp); return }
        // SHELLSTAR_TEST_ONLY=firststeps runs the checks of what somebody new goes through first, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "firststeps" { try await firstSteps(temp); return }
        // SHELLSTAR_TEST_ONLY=modelpanel runs the checks of the model's and the effort's buttons and panels alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "modelpanel" { try await modelPanel(temp); return }
        // SHELLSTAR_TEST_ONLY=page runs the checks of a project's page, and of the chat written there, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "page" { try await projectPage(temp); return }
        // SHELLSTAR_TEST_ONLY=keyboard runs the checks of who has the keyboard in the main window alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "keyboard" { try await windowKeyboard(temp); return }
        // SHELLSTAR_TEST_ONLY=escape runs the checks of what Escape closes, and what it never does, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "escape" { try await escapeCloses(temp); return }
        // SHELLSTAR_TEST_ONLY=tables walks every harness through every table that names harnesses, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "tables" { try harnessTables(temp); return }
        // SHELLSTAR_TEST_ONLY=fence runs Keep to This Folder's checks alone: the profile is tried on this Mac.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "fence" { try await fence(temp); return }
        // SHELLSTAR_TEST_ONLY=underway runs the checks of a message between Return and the harness's word of it alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "underway" { try await chatUnderway(); try await chatWays(temp); try await chatSeconds(temp); return }
        // SHELLSTAR_TEST_ONLY=seconds runs those of a second message or a command beside it alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "seconds" { try await chatSeconds(temp); return }
        // SHELLSTAR_TEST_ONLY=names runs those of them alone that look for a chat again in folders of every kind of name.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "names" { try await keptNames(temp); return }
        // SHELLSTAR_TEST_ONLY=projectcheck runs the checks of a project's own check after a turn alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "projectcheck" { try await projectCheck(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "sheetroom" { try await sheetRooms(); return }
        // SHELLSTAR_TEST_ONLY=gitwork runs the checks of committing, merging back and removing worktrees alone, and
        // =gitsheets those of their sheets, their question and the draft of a message.
        // =gitcrashes those of a merge that the app is stopped in. =gitcrash is only for them: a merge in a program of its own, which they end by force.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "gitcrash" { try await gitCrash(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "gitcrashes" { try await gitCrashes(temp); return }
        // =gitstops stops a merge again and again, each time at another moment. It takes long, so it runs only by name.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "gitstops" { try await gitStops(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "gitwork" { try await gitWork(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "gitsheets" { try await gitSheets(temp); return }
        // SHELLSTAR_TEST_ONLY=screen runs the checks of what keeps the checks from the screen alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "screen" {
            if ProcessInfo.processInfo.environment["SHELLSTAR_SCREEN_PROBE"] != nil { return screenProbe() }
            try await screenGuard()
            return
        }
        // SHELLSTAR_TEST_ONLY=undo runs the checks of Undo a Turn alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "undo" { try await turnUndo(temp); return }
        // SHELLSTAR_TEST_ONLY=outside runs the checks of what commands change outside the project alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "outside" { try await outsideChanges(temp); return }
        // SHELLSTAR_TEST_ONLY=benchown runs the checks of the benchmark of the person's own tasks alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "benchown" { try await benchOwn(temp); return }
        // SHELLSTAR_TEST_ONLY=runlater runs the checks of the list that runs while nobody is there alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "runlater" { try await runLater(temp); return }
        // SHELLSTAR_TEST_ONLY=away runs the checks of a chat that goes on without the person alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "away" { try await away(temp); return }
        // SHELLSTAR_TEST_ONLY=chatcodex runs the checks of the Chat view's wire to Codex alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatcodex" { try await chatCodex(); return }
        // SHELLSTAR_TEST_ONLY=acp runs the checks of the Chat view's ACP engine alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "acp" { try await acp(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "acp-live" { try await acpLive(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "acp-models-live" { try await acpLiveModels(); return }
        // SHELLSTAR_TEST_ONLY=trust-live is the folder question's check in the VM, against a real harness.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "trust-live" { try await trustLive(); return }
        // SHELLSTAR_TEST_ONLY=pi runs the checks of the Chat view's Pi engine alone; pi-live is its check in the VM.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "pi" { try await chatPi(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "pi-live" { try await piLive(); return }
        // SHELLSTAR_TEST_ONLY=chatcommands runs the checks of the composer's / menu alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatcommands" { try await chatCommands(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "midway" { try await chatMidway(); return }
        // SHELLSTAR_TEST_ONLY=notes runs the checks of notes on lines in Review alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "notes" { try await chatNotes(temp); return }
        // SHELLSTAR_TEST_ONLY=attach runs the checks of what goes with a message in the Chat view alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "attach" { try await chatAttachments(temp); return }
        // SHELLSTAR_TEST_ONLY=chatonce runs the checks of what a chat does once, with everything it was given, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatonce" { try await chatOnce(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "live" { try await harnessLive(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "harnessupdates" { try await harnessUpdates(temp); try await harnessLosses(temp); return }
        // SHELLSTAR_TEST_ONLY=reading runs the checks of the model's Markdown, of its two styles and of the setting for them.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "reading" { try await chatMarkdown(temp); return }
        // SHELLSTAR_TEST_ONLY=themes runs those of a theme of one's own alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "themes" { try await themes(temp); return }
        // SHELLSTAR_TEST_ONLY=chattables runs the checks of Markdown tables in the Chat view alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chattables" { try await chatTables(); return }
        // SHELLSTAR_TEST_ONLY=stepends runs the checks of when a step begins and how one ends that never ran or was stopped alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "stepends" { chatStepEnds(); return }
        // SHELLSTAR_TEST_ONLY=syntax runs the checks of code in colour alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "syntax" { chatSyntax(); return }
        // SHELLSTAR_TEST_ONLY=search runs the checks of Search Inside Chats alone. search-speed says how long it takes with
        // 100,000 turns, and search-pictures draws it in every state.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "search" { try await chatIndex(temp); return }
        // SHELLSTAR_TEST_ONLY=labels runs the checks of names, pins and hiding of chats alone, and =goto those of Go To… and of the
        // list of all chats. goto-speed says how long that list and a letter take with five thousand chats.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "labels" { try await chatLabels(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "goto" { try await goTo(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "goto-speed" { try await goToSpeed(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "goto-pictures" { try await goToPictures(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "search-speed" { try await chatIndexSpeed(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "search-pictures" { try await chatIndexPictures(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "bench" { try await benchmark(temp); try await benchMatrix(temp); return }
        // SHELLSTAR_TEST_ONLY=revival runs the checks of Block Internet on every way a chat begins again, and of the gateways.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "revival" { try await networkRevival(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "rules" { try await networkAllow(temp); try await networkRules(temp); return }
        // SHELLSTAR_TEST_ONLY=benchsee runs the checks of what one sees of a benchmark's runs alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "benchsee" { try await benchSee(temp); return }
        // SHELLSTAR_TEST_ONLY=benchtrust runs the checks of what a benchmark's result may be trusted for alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "benchtrust" { try await benchTrust(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "benchfit" { try await benchFit(temp); return }
        // A real benchmark through the proxy, in the macOS 26 VM only: it starts harnesses on a real engine.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "bench-live" { try await benchLive(); return }
        let store = Store(temp)
        // The checks below are about the hand-off to Terminal. A chat opens in the window unless
        // this setting says Terminal. `terminal(_:)` at the end has the checks for chats in the window.
        try store.setChatPlace(.terminal)
        let one = "/Volumes/Test/My 'app' $1", two = "/Sites/Črna mapa"
        let settings = LocalSettings()
        let result = try Catalog.parse(list, tool: "claude", settings: settings, defaultID: large)
        // SHELLSTAR_TEST_ONLY=chats runs the checks of the harnesses and of their earlier chats alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chats" {
            try await harnesses(temp)
            try await histories(temp, catalog: result)
            try otherHistories(temp)
            return
        }
        // Tests/run.sh runs the whole run's groups side by side, each in a process of its own. These are the groups that
        // have no name above; main is the checks that come before them. A name that is none of these must not fall
        // through to the whole run, which would run every check a second time.
        switch ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] {
        case nil, "", "main": break
        case "models": try await models(temp); return
        case "server": try await server(temp); return
        case "repositories": try await repositories(temp); return
        case "usage": try await usage(temp, catalog: result); return
        case "late": try await late(temp, catalog: result); return
        case "updates": try await updates(temp, catalog: result); return
        case "additions": try await additions(temp, catalog: result); return
        case "application": try await application(temp, catalog: result); return
        case "stops": try await stops(temp); return
        case "claudesettings": try await claudeSettings(temp); return
        case "watching": try await watching(temp); return
        case "terminal": try await terminal(temp); return
        case "terminaluse": try await terminalUse(temp); return
        case let other?: fatalError("FAILED: SHELLSTAR_TEST_ONLY=\(other) names no group of checks")
        }
        check(Catalog.healthState(code:503, data:Data(#"{"status":"loading"}"#.utf8)).state == .loading, "503 is loading, not ready")
        check(Catalog.healthState(code:200, data:Data(#"{"status":"error"}"#.utf8)).state == .invalid, "Invalid health")
        check(Catalog.healthState(code:401, data:Data()).state == .auth, "Auth is distinct from an empty list")
        check(Catalog.healthState(code:200, data:Data(#"{"status": "healthy", "default_model": "ok"}"#.utf8)).defaultID == "ok", "Health JSON whitespace")
        check(result.models.count == 4 && result.models.first?.id == large, "Only visible chat models; loaded first")
        check(result.model(large)?.context == "1M" && result.model("smaller")?.context == "256K", "Native limits and aliases")
        check(result.model("mini")?.blocked == true, "Claude Code minimum")
        check(result.model("Qwen4-35B-A3B-Dflash2")?.estimated == true, "Unloaded model estimate")
        var tiers = settings
        tiers.roles = [("Haiku","smaller")]
        let bounded = try Catalog.parse(list, tool:"claude", settings:tiers, defaultID:"")
        check(bounded.model(large)?.limit == 262144 && bounded.model(large)?.reason == "Haiku limit", "Tier minimum")
        check(try Catalog.parse(list, tool:"codex", settings:tiers, defaultID:"").model(large)?.limit == 1048576, "Other tools ignore Claude tiers")
        // One tier model under the minimum blocks every model. The catalog has to say which one and where to change it.
        var small = settings
        small.roles = [("Sonnet",large), ("Haiku","mini")]
        let stuck = try Catalog.parse(list, tool:"claude", settings:small, defaultID:"")
        check(stuck.models.allSatisfy(\.blocked) && ["Haiku", "mini", "16K", "48K", "oMLX settings"].allSatisfy(stuck.issue.contains),
              "A tier model under 48K is named, with its size and where to change it")
        check(try result.issue.isEmpty && bounded.issue.isEmpty
              && Catalog.parse(list, tool:"codex", settings:small, defaultID:"").issue.isEmpty,
              "No tier issue when the tiers are large enough or the tool is not Claude Code")

        // A port that takes connections and never answers stands in for a server that is busy with a long prompt.
        let silent = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                precondition(bind(silent, $0, length) == 0 && listen(silent, 4) == 0 && getsockname(silent, $0, &length) == 0)
            }
        }
        var local = settings
        local.port = Int(UInt16(bigEndian: address.sin_port))
        check(Catalog.failure(URLError(.timedOut)) == .timeout && Catalog.failure(URLError(.cannotConnectToHost)) == .offline,
              "A timeout and a refused connection are different failures")
        let busy = await Catalog.fetch("claude", settings: local)
        check(busy.state == .timeout && busy.message == "oMLX is not responding", "A server that accepts and does not answer is not offline")
        close(silent)
        check(await Catalog.fetch("claude", settings: local).state == .offline, "A refused connection is offline")
        let quiet = PickerState(store: Store(temp.appendingPathComponent("quiet")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in replies.withLock { $0.isEmpty ? Catalog(state: .timeout) : $0.removeFirst() } },
                                services: inert)
        await quiet.refresh()
        check(quiet.catalog.state == .timeout && quiet.status == "oMLX is not responding", "A first check that times out says so")
        replies.withLock { $0 = [result] }
        await quiet.refresh()
        await quiet.refresh()
        await quiet.refresh()
        check(quiet.catalog.state == .ready && !quiet.unresponsive && quiet.status == "Online", "A late answer keeps the last known state")
        await quiet.refresh()
        check(quiet.catalog.models.count == 4 && quiet.unresponsive && quiet.status == "Not responding",
              "Repeated misses are shown without dropping the models")
        replies.withLock { $0 = [Catalog(state: .offline)] }
        await quiet.refresh()
        check(quiet.catalog.state == .offline && !quiet.unresponsive && quiet.status == "Not running", "A refused connection replaces the last known state")
        quiet.starting = true
        quiet.apply(result)
        check(!quiet.starting && quiet.status == "Online", "A healthy answer ends Starting")

        try store.assign(one, model:large)
        try store.assign(two, model:"smaller")
        try store.assign(two, model:"mini")
        check(store.assignments() == [one:large, two:"mini"], "Two independent project models")
        try store.setTerminal(true)
        check(store.terminal, "Terminal preference")
        try store.setTerminal(false)
        check(!store.terminal, "Window preference")
        try store.record(one, time:123, limit:10)
        try store.edit(one, operation:"toggle")
        try store.record(two, time:200, limit:1)
        check(try store.projects().map(\.path) == [one,two], "Pin survives recents limit")
        try store.edit(one, operation:"remove")
        check(try store.projects().map(\.path) == [two], "Remove affects history only")
        try store.edit(one, operation:"restore", restore:(123,0))
        check(try store.projects().first?.pinned == true, "Restore pin")
        try store.record(two, time:150, limit:2)
        check(try store.projects().last?.time == 200, "Out-of-order completion preserves latest launch")
        do { try store.assign("/bad\npath", model: "test"); fatalError() } catch LauncherError.invalid {}
        // What `--snapshot` hands the Terminal menu.
        var told = TerminalApp.snapshot(result, store)
        check(told.first == "status\tready\tOnline"
              && told.contains("model\t\(large)\t1M · Loaded · default\t1\t\(result.model(large)?.limit ?? 0)\t")
              && told.contains("model\tmini\t16K · On disk · Requires 48K\t0\t16384\t") && told.contains("saved\t\(one)\t\(large)")
              && told.filter { !$0.hasPrefix("tool\t") && !$0.hasPrefix("own\t") }.count == 8 && told[1] == "engine\tomlx\toMLX\tomlx"
              && told.filter { $0.hasPrefix("own\t") } == Harness.known.filter { !$0.integrated }.map { "own\t" + $0.id }
              && !told.contains { $0.hasPrefix("notice") || $0.hasPrefix("issue") },
              "The snapshot lists the status, the models and the saved choices, one tab-separated line each")
        // The menu reads a line with a shell that takes two tabs in a row for one, so no field is empty.
        check(told.contains("tool\tclaude\tClaude Code\t--continue\t--resume\tnpm install -g @anthropic-ai/claude-code\t--resume")
              && told.contains("tool\tcodex\tCodex\tresume --last\tresume\tnpm install -g @openai/codex\tresume")
              && told.contains("tool\topencode\tOpenCode\t--continue\t-\tcurl -fsSL https://opencode.ai/install | bash\t--session")
              && told.contains("tool\topenclaw\tOpenClaw\t-\t-\tnpm install -g openclaw\t-")
              && told.filter { $0.hasPrefix("tool\t") }.count == Harness.known.count
              && told.allSatisfy { !$0.contains("\t\t") || $0.hasPrefix("model\t") } && !told.contains { $0.hasPrefix("uses") },
              "The snapshot says of each harness what it is called, how it goes on and lists, how it is installed, and how one chat is opened by its id")

        // A model file that cannot be parsed, and one that cannot be read at all.
        let broken = Store(temp.appendingPathComponent("broken"))
        try fm.createDirectory(at: broken.dir, withIntermediateDirectories: false)
        let garbage = Data(#"{"/a": "model", oops"#.utf8)
        try garbage.write(to: broken.file(Store.models))
        try "5\t\(one)\n".write(to: broken.file("recent-folders"), atomically: true, encoding: .utf8)
        check(broken.assignments().isEmpty && broken.savedModels() == nil, "A damaged model file counts as empty")
        let recovering = PickerState(store: broken, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        recovering.reload()
        check(recovering.projects.map(\.path) == [one] && recovering.path == one && recovering.saved.isEmpty
              && recovering.notice.contains("saved models"), "The project list still loads, and says the models could not be read")
        told = TerminalApp.snapshot(result, broken)
        check(told.filter { $0.hasPrefix("notice") } == ["notice\t" + recovering.notice] && !told.contains { $0.hasPrefix("saved") }
              && told.first == "status\tready\tOnline" && !recovering.notice.contains { $0 == "\t" || $0.isNewline },
              "The snapshot says the same in one notice line, and still lists the models")
        func setAside() throws -> [String] {
            try fm.contentsOfDirectory(atPath: broken.dir.path).filter { $0.hasPrefix("project-models.damaged-") }.sorted()
        }
        try broken.assign(one, model: large)
        check(try setAside().count == 1 && Data(contentsOf: broken.file(setAside()[0])) == garbage
              && broken.assignments() == [one:large], "A damaged file is set aside before a new one is written")
        check(!TerminalApp.snapshot(result, broken).contains { $0.hasPrefix("notice") }
              && TerminalApp.snapshot(result, broken).contains("saved\t\(one)\t\(large)"), "Once a model is saved again the notice is gone")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: broken.file(Store.models).path)
        check(broken.assignments().isEmpty && broken.savedModels() == nil
              && TerminalApp.snapshot(result, broken).contains("notice\t" + Store.unreadable), "An unreadable model file counts as empty")
        try broken.assign(two, model: "smaller")
        for name in try setAside() { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: broken.file(name).path) }
        check(try setAside().count == 2 && setAside().contains { (try? JSONDecoder().decode([String:String].self,
              from: Data(contentsOf: broken.file($0)))) == [one:large] } && broken.assignments() == [two:"smaller"],
              "An unreadable file is moved aside whole, not overwritten")

        let wrapper = temp.appendingPathComponent("command")
        try TerminalApp.command(script:"/usr/bin/printf", args:["%s",one]).write(to:wrapper, atomically:true, encoding:.utf8)
        let shell = Process(), pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath:"/bin/bash")
        shell.arguments = [wrapper.path]
        shell.standardInput = FileHandle.nullDevice
        shell.standardOutput = pipe
        try shell.run(); shell.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding:.utf8)
        check(output == one && !fm.fileExists(atPath:wrapper.path), "Quoted, single-use Terminal request")
        let folder = temp.appendingPathComponent("it's a config").path
        try TerminalApp.command(script:"/bin/bash", args:["-c", "printf %s \"$SHELLSTAR_CONFIG_DIR\""], config: folder)
            .write(to:wrapper, atomically:true, encoding:.utf8)
        let handed = Process(), handedPipe = Pipe()
        handed.executableURL = URL(fileURLWithPath:"/bin/bash")
        handed.arguments = [wrapper.path]
        handed.environment = ["PATH": "/usr/bin:/bin"]
        handed.standardInput = FileHandle.nullDevice
        handed.standardOutput = handedPipe
        try handed.run(); handed.waitUntilExit()
        check(String(data: handedPipe.fileHandleForReading.readDataToEndOfFile(), encoding:.utf8) == folder
              && !fm.fileExists(atPath:wrapper.path), "A Terminal request hands on the window's config folder")
        check(!TerminalApp.command(script:"/bin/true", args:[]).contains("SHELLSTAR_CONFIG_DIR"),
              "Without a config folder of its own, the Terminal menu finds the usual one")
        check(Appearance.system.style == nil && Appearance.light.style?.name == .aqua
              && Appearance.dark.style?.name == .darkAqua, "System, light and dark appearances")
        // Transcripts in the layout Claude Code writes: one compact JSON record per line.
        let claude = temp.appendingPathComponent("claude/projects")
        let work = temp.appendingPathComponent("Črna mapa v1.2")
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        let actual = String(cString: realpath(work.path, nil))
        check(Sessions.folderName("/Users/a/My App_v1.2/\u{10C}rna") == "-Users-a-My-App-v1-2--rna",
              "Project folder name replaces everything but ASCII letters and digits")
        let folderURL = claude.appendingPathComponent(Sessions.folderName(actual))
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        func transcript(_ name: String, age: TimeInterval, _ lines: [String]) throws {
            let url = folderURL.appendingPathComponent(name)
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        let typed = #"{"type":"user","entrypoint":"cli","promptSource":"typed","isSidechain":false,"gitBranch":"main","message":{"role":"user","content":"Fix the   login\nredirect"}}"#
        try transcript(sample[0].id + ".jsonl", age: 60, [
            #"{"type":"mode","mode":"default"}"#,
            #"{"type":"user","isMeta":true,"entrypoint":"cli","isSidechain":false,"message":{"role":"user","content":"<local-command-caveat>skip</local-command-caveat>"}}"#,
            typed,
            #"{"type":"api-request-blob","message":{"type":"assistant","model":"decoy"},"note":{"type":"ai-title","aiTitle":"decoy"}}"#,
            #"{"type":"ai-title","aiTitle":"First title"}"#,
            #"{"type":"assistant","isSidechain":false,"gitBranch":"main","message":{"model":"Qwen4-35B-A3B-oQ6e-mtp","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":300000,"output_tokens":70}}}"#,
            #"{"type":"ai-title","aiTitle":"Fix login redirect"}"#,
            #"{"type":"assistant","isSidechain":false,"message":{"model":"<synthetic>","usage":{"input_tokens":1}}}"#,
            #"{"type":"api-request-blob","message":{"type":"assistant","model":"decoy"},"note":{"type":"ai-title","aiTitle":"decoy"}}"#,
        ])
        try transcript(sample[1].id + ".jsonl", age: 600, [
            #"{"type":"user","entrypoint":"cli","toolUseResult":{},"message":{"role":"user","content":[{"type":"tool_result","content":"x"}]}}"#,
            #"{"type":"user","entrypoint":"cli","message":{"role":"user","content":[{"type":"text","text":"Add dark mode"}]}}"#,
        ])
        try transcript(sample[2].id + ".jsonl", age: 30, [
            typed, #"{"type":"ai-title","aiTitle":"Generated"}"#, #"{"type":"custom-title","customTitle":"Named by me"}"#,
            #"{"type":"ai-title","aiTitle":"Generated again"}"#,
        ])
        try transcript(sample[3].id + ".jsonl", age: 10, [
            #"{"type":"user","entrypoint":"claude-desktop","promptSource":"sdk","message":{"role":"user","content":"From the desktop app"}}"#,
            #"{"type":"ai-title","aiTitle":"Desktop session"}"#,
        ])
        try transcript("55555555-5555-4555-8555-555555555555.jsonl", age: 5, [#"{"type":"mode","mode":"default"}"#])
        try transcript("agent-abc123.jsonl", age: 5, [typed])
        try transcript(sample[0].id + ".orphaned-1.jsonl", age: 5, [typed])
        try transcript(sample[0].id + ".desktop-released.json", age: 5, ["{}"])
        try fm.createDirectory(at: folderURL.appendingPathComponent(sample[0].id + "/subagents"), withIntermediateDirectories: true)
        let found = Sessions.list(for: work.path, in: claude)
        check(found.map(\.id) == [sample[2].id, sample[0].id, sample[1].id],
              "Only terminal chats with a turn are listed, newest first")
        check(found.map(\.title) == ["Named by me", "Fix login redirect", "Add dark mode"],
              "Your title, then the generated title, then the first prompt")
        check(found[1].model == large && found[1].tokens == 300100 && found[1].branch == "main" && found[1].size == "293K",
              "Model, branch and size come from the last real reply")
        check(found[2].model.isEmpty && found[2].tokens == 0, "A chat without a reply still resumes")
        try transcript(sample[1].id + ".jsonl", age: 0, [typed, #"{"type":"custom-title","customTitle":"Renamed"}"#])
        check(Sessions.list(for: work.path, in: claude).first?.title == "Renamed", "A changed transcript is read again")
        check(Sessions.list(for: temp.appendingPathComponent("Nowhere").path, in: claude).isEmpty, "A folder without chats is empty")

        var commands: [[String]] = []
        // The catalog is handed in, so no check here can reach the real oMLX or its settings.
        // Zed stands for the one editor that is installed, and opening it only writes down what was asked.
        let opened = Shared<[[String]]>([]), editorWorks = Shared(true)
        var around = inert
        around.editor = { Editor.choose($0, installed: { $0 == "Zed" }) }
        around.open = { path, editor in
            opened.update { $0.append([path, editor]) }
            return editorWorks.get()
        }
        let picker = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: around)
        let project = temp.appendingPathComponent("Demo")
        try fm.createDirectory(at: project, withIntermediateDirectories:false)
        picker.catalog = result
        picker.choose(project.path)
        var quits = 0
        picker.quit = { quits += 1 }
        @discardableResult
        func send(_ letter: String, _ code: UInt16 = 0, focus: KeyFocus = .window, voiceOver: Bool = false,
                  repeated: Bool = false, to other: PickerState? = nil) async -> Bool {
            let event = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:[], timestamp:0,
                                        windowNumber:0, context:nil, characters:letter, charactersIgnoringModifiers:letter,
                                        isARepeat:repeated, keyCode:code)!
            let state = other ?? picker
            let handled = state.key(event, focus: focus, voiceOver: voiceOver)
            await state.settled()
            return handled
        }
        await send("\r", 36)
        check(picker.drafts.focus == project.path && !picker.pendingLaunch && picker.screen == .projects && commands.isEmpty,
              "Return in the list starts nothing: the project's field gets the keyboard")
        picker.launch("new")
        await picker.settled()
        check(picker.pendingLaunch && picker.screen == .models && commands.isEmpty && quits == 0, "First launch waits for model choice")
        await send("\r",36)
        check(commands.last == ["--native","new",project.path,large, "claude"] && quits == 1,
              "Quick window Enter launches new chat, and the app is done once Terminal has it")
        /// A command of the menu bar's.
        func menu(_ command: Command) async {
            picker.perform(command)
            await picker.settled()
        }
        await menu(.changeModel)
        await send("",125)
        await send("\r",36)
        check(commands.count == 1 && picker.chosen?.context == "256K", "Change Model changes only the model")
        await menu(.continueChat)
        check(commands.last == ["--native","continue",project.path,medium, "claude"], "Quick window Continue continues the last chat")
        picker.chats = sample
        await menu(.resume)
        check(picker.screen == .chats && picker.highlightedChat == sample[0].key && commands.count == 2,
              "Resume lists earlier chats without launching")
        check(picker.oversized(sample[0]) && !picker.oversized(sample[1]), "A chat larger than the model's window is flagged")
        await send("1")
        check(picker.screen == .chats && commands.count == 2, "Digits do not resume a chat")
        await send("/")
        await send("c")
        picker.chatSearch = "dark"
        check(picker.chatSearching && picker.chatOptions.map(\.id) == [sample[1].id]
              && picker.highlightedChat == sample[1].key && commands.count == 2, "Chat search filters by title, model or branch")
        await send("", 53)
        check(picker.screen == .chats && picker.chatSearch.isEmpty && !picker.chatSearching, "Escape clears only chat search")
        await send("", 126)
        check(picker.highlightedChat == sample[3].key, "Arrow keys wrap around the chat list")
        await send("", 125)
        await send("", 125)
        await send("\r", 36)
        check(commands.last == ["--native","resume",project.path,medium, "claude",sample[1].id]
              && picker.screen == .projects, "Return resumes the highlighted chat by its session id")
        await menu(.resume)
        await send("", 53)
        check(picker.screen == .projects && commands.count == 3, "Escape closes the chat list")
        picker.searching = true
        await send("c")
        check(commands.count == 3, "Typing a search does not run commands")
        picker.searching = false
        picker.setMode(true)
        await picker.settled()
        check(store.terminal && picker.terminal, "Quick window preference is shared")
        picker.choose(project.path)
        check(picker.modelID == medium, "Reload restores selection")
        // Settings used to be a sheet over the window. The sheets that remain behave the same way.
        picker.show(.chats)
        picker.select(Project(path: project.path))
        check(picker.screen == .projects && commands.count == 3, "Choosing a project behind a sheet closes the sheet without launching")
        picker.saved[project.path] = "removed-model"
        picker.launch("new")
        check(picker.screen == .models && commands.count == 3, "Removed model reopens picker")
        await send("", 53)
        check(!picker.pendingLaunch && picker.screen == .projects && commands.count == 3, "Cancel stops a pending launch")
        picker.search = "Demo"
        picker.pickModel(large)
        await picker.settled()
        check(picker.modelID == large && picker.screen == .projects && commands.count == 3,
              "Menu changes a model in place without launching")
        check(store.assignments()[project.path] == large && picker.search == "Demo",
              "Menu persists the model and preserves the project search")
        picker.notice = ""
        picker.pickModel("mini")
        let why = picker.notice
        picker.notice = ""
        picker.pickModel("removed-model")
        await picker.settled()
        let mini = picker.catalog.models.first { $0.id == "mini" }
        check(picker.modelID == large && why == "Requires 48K" && picker.notice.isEmpty,
              "Menu keeps the model for a blocked one, and says why, and passes over a removed one")
        var unserved = Harness.named("codex")
        unserved.unavailable = "Codex needs the Responses API."
        check(mini?.menuTitle == "mini (Requires 48K)" && picker.catalog.models.first { $0.id == large }?.menuTitle == large
              && unserved.menuTitle == "Codex (not available)" && Harness.named("codex").menuTitle == "Codex",
              "A menu names a model with why it cannot be chosen, and a harness the engine cannot set up as not available")
        await menu(.changeModel)
        await send("/")
        await send("1")
        check(picker.screen == .models && picker.modelSearching && picker.modelID == large,
              "Model search protects number shortcuts")
        picker.modelSearch = "smaller"
        check(picker.options.count == 1 && picker.highlightedModel == medium
              && picker.matches.count == 1 && picker.search == "Demo", "Independent project and model filters")
        await send("", 53)
        check(picker.screen == .models && picker.modelSearch.isEmpty && !picker.modelSearching,
              "Escape clears only model search")
        picker.modelSearch = "mini"
        await send("\r", 36)
        check(picker.screen == .models && picker.highlightedModel.isEmpty && commands.count == 3,
              "A blocked result cannot launch via Return")
        picker.show(.projects)
        check(picker.search == "Demo" && picker.modelSearch.isEmpty, "Dismissal restores the filtered sidebar")
        picker.saved[project.path] = "removed-model"
        picker.resume(sample[2])
        check(picker.screen == .models && picker.pendingLaunch && commands.count == 3, "Resume waits for a model when the saved one is gone")
        picker.pickModel(large)
        await picker.settled()
        check(commands.last == ["--native","resume",project.path,large, "claude",sample[2].id], "The chosen chat resumes after the model is picked")
        picker.resume(Chat(id: sample[0].id, title: "Stale", time: now))
        await picker.settled()
        check(commands.count == 4, "A chat that is no longer listed cannot be resumed")

        // Keys that belong to something else: an input method, a focused control, VoiceOver.
        picker.search = ""
        // A search field's text: its editor is inside it while it is being typed in.
        let field = NSTextView(), searchBox = NSSearchField()
        searchBox.addSubview(field)
        check(KeyFocus(field) == .text && KeyFocus(NSTextView()) == .field && KeyFocus(NSPopUpButton()) == .control
              && KeyFocus(NSOutlineView()) == .window && KeyFocus(nil) == .window, "Search fields, other text fields, controls and lists are told apart")
        field.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        check(KeyFocus(field) == .composing, "Marked text means an input method is composing")
        picker.search = "De"
        let composing = [await send("\r", 36, focus: .composing), await send("", 125, focus: .composing),
                         await send("", 53, focus: .composing), await send("c", focus: .composing)]
        check(composing == [false, false, false, false] && commands.count == 4 && picker.search == "De" && picker.path == project.path,
              "Return, arrows, Escape and letters go to an input method that is composing")
        picker.search = ""
        let focused = [await send("\r", 36, focus: .control), await send("", 125, focus: .control), await send("c", focus: .control)]
        check(focused == [false, false, false] && commands.count == 4 && picker.path == project.path,
              "A focused control keeps Return, the arrows and letters")
        let spoken = [await send("c", voiceOver: true), await send("m", voiceOver: true), await send("2", voiceOver: true)]
        check(spoken == [false, false, false] && commands.count == 4 && picker.screen == .projects && picker.path == project.path,
              "With VoiceOver on, letters and digits are not commands")
        let repeats = [await send("\r", 36, repeated: true), await send("c", repeated: true), await send("2", repeated: true),
                       await send("/", repeated: true)]
        check(repeats == [true, false, true, true] && commands.count == 4 && picker.path == project.path && !picker.searching,
              "A held key does not start a second chat, and its repeats are not passed on either")
        var letters: [Bool] = []
        let pins = picker.projects.map(\.pinned)
        for letter in "mlcroenfu," { letters.append(await send(String(letter))) }
        check(!letters.contains(true) && commands.count == 4 && picker.screen == .projects && picker.path == project.path && picker.projects.map(\.pinned) == pins,
              "One writes on a project's page: no letter there is a command of the window's")
        // Page Down, Page Up, Home, End, Tab, Space, Left and Right belong to the list, held or not.
        var passed: [Bool] = []
        for (code, text) in [(121, "\u{F72D}"), (116, "\u{F72C}"), (115, "\u{F729}"), (119, "\u{F72B}"), (48, "\t"), (49, " "),
                             (123, "\u{F702}"), (124, "\u{F703}")] {
            passed += [await send(text, UInt16(code)), await send(text, UInt16(code), repeated: true)]
        }
        check(!passed.contains(true) && commands.count == 4 && picker.path == project.path && picker.screen == .projects,
              "A held key that is not a command here is passed on, like its first press")
        picker.search = "De"
        quits = 0
        let escapes = [await send("", 53), await send("", 53, repeated: true), await send("", 53, repeated: true)]
        check(escapes == [true, true, true] && picker.search.isEmpty && quits == 0, "A held Escape clears the search and goes no further")
        check(await send("", 53) && quits == 0 && picker.screen == .projects && picker.path == project.path, "Escape with nothing left to close leaves the window as it is")
        picker.drafts.focus = nil
        await send("\r", 36, voiceOver: true)
        check(picker.drafts.focus == project.path && commands.count == 4, "Return is the list's with VoiceOver on too")
        picker.launch("new")
        await picker.settled()
        check(commands.last == ["--native","new",project.path,large, "claude"] && commands.count == 5, "and New Chat starts one")
        picker.launch("new")
        picker.launch("new")
        await picker.settled()
        check(commands.count == 6, "A second request while Terminal is being opened is ignored")

        // Dropped and opened items.
        let drops = temp.appendingPathComponent("Drops"), inner = drops.appendingPathComponent("Folder")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        let note = inner.appendingPathComponent("note.txt")
        try "x".write(to: note, atomically: true, encoding: .utf8)
        let link = drops.appendingPathComponent("Link"), noteLink = drops.appendingPathComponent("Note link")
        try fm.createSymbolicLink(at: link, withDestinationURL: inner)
        try fm.createSymbolicLink(at: noteLink, withDestinationURL: note)
        let alias = drops.appendingPathComponent("Folder alias"), noteAlias = drops.appendingPathComponent("Note alias")
        try URL.writeBookmarkData(inner.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        try URL.writeBookmarkData(note.bookmarkData(options: .suitableForBookmarkFile), to: noteAlias)
        let package = drops.appendingPathComponent("Tool.app")
        try fm.createDirectory(at: package.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        func real(_ path: String?) -> String? { path.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } }
        check(projectFolder(inner) == inner.path && projectFolder(note) == inner.path, "A folder is itself and a file stands for the folder around it")
        check(projectFolder(link) == link.path && projectFolder(noteLink) == drops.path, "A symlink keeps its own path")
        check(real(projectFolder(alias)) == real(inner.path) && real(projectFolder(noteAlias)) == real(inner.path),
              "A Finder alias is followed to its target")
        check(projectFolder(package) == drops.path, "A package such as an app counts as a file")
        let dangling = drops.appendingPathComponent("Dangling")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: drops.appendingPathComponent("gone").path)
        check(projectFolder(URL(string: "https://example.com/project")!) == nil && projectFolder(dangling) == nil
              && projectFolder(drops.appendingPathComponent("gone")) == nil, "Web links and missing items are not projects")
        check(!picker.open([URL(string: "https://example.com/project")!]) && picker.path == project.path && picker.notice.isEmpty,
              "A dropped web link is refused and changes nothing")
        check(!picker.open([dangling]) && picker.notice == LauncherError.missing.rawValue, "A dropped item that is gone says so")
        // A name with a tab or a line break cannot go into the lists, which have one line for each folder.
        let tabbed = drops.appendingPathComponent("Tab\tbed"), lined = drops.appendingPathComponent("Line\nbreak")
        for odd in [tabbed, lined] { try fm.createDirectory(at: odd, withIntermediateDirectories: false) }
        try "x".write(to: lined.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        picker.notice = ""
        var refusals = [picker.open([tabbed]) ? "" : picker.notice]
        picker.choose(lined.path)
        refusals += [picker.notice, picker.open([lined.appendingPathComponent("note.txt")]) ? "" : picker.notice]
        check(refusals == Array(repeating: LauncherError.unlistable.rawValue, count: 3) && projectFolder(tabbed) == nil
              && itemFolder(tabbed) == tabbed.path && picker.path == project.path,
              "A folder whose name has a tab or a line break is refused for that reason, not as missing")
        picker.choose(drops.appendingPathComponent("gone").path)
        check(picker.notice == LauncherError.missing.rawValue && picker.path == project.path, "A chosen folder that is gone still says so")
        check(picker.open([note, inner, package, link], launch: true) && picker.path == inner.path
              && picker.projects.prefix(3).map(\.path) == [inner.path, drops.path, link.path] && commands.count == 6
              && picker.screen == .projects && !picker.pendingLaunch,
              "Several dropped items are all listed, the first is selected, and none is started")
        picker.drafts.focus = nil
        check(picker.open([package], launch: true) && picker.path == drops.path && picker.screen == .projects && !picker.pendingLaunch && picker.drafts.focus == drops.path,
              "One item dropped on the icon is there to begin a chat in: its page, with the cursor in the field")
        picker.launch("new")
        check(picker.screen == .models && picker.pendingLaunch, "where a first chat asks for a model")
        picker.show(.projects)

        // A digit selects.
        let other = temp.appendingPathComponent("Other")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        picker.open([project, other])
        check(picker.matches.prefix(2).map(\.path) == [project.path, other.path] && picker.path == project.path, "Two folders are listed in the order given")
        // The digit is the project's place in the sidebar, where a folder that is new to it goes to the top.
        let listed = picker.ownSidebar.filter { !$0.unlisted }
        let place = (listed.firstIndex { $0.project.path == other.path } ?? 9) + 1
        await send(String(place))
        // The first of the two was opened before, and is listed since: it stays where it is.
        check(listed.filter { !$0.project.pinned }.first?.project.path == other.path && listed.contains { $0.project.path == project.path } && place > 1
              && picker.path == other.path && commands.count == 6 && picker.screen == .projects,
              "A digit selects that project of the sidebar and starts nothing")
        picker.launch("new")
        await picker.settled()
        await send("2")
        check(picker.screen == .models && picker.highlightedModel == medium && picker.modelID.isEmpty && commands.count == 6,
              "A digit highlights that model and picks nothing")
        await send("4")
        check(picker.highlightedModel == medium, "A digit skips a blocked model")
        await send("\r", 36)
        check(commands.last == ["--native","new",other.path,medium, "claude"] && commands.count == 7, "Return picks the model and launches")

        // A folder that goes away while the window is open: an unplugged drive, or a folder moved to the Trash.
        var started = 0, left = 0
        let fading = PickerState(store: Store(temp.appendingPathComponent("fading")), handoff: { _ in started += 1 }, chats: { _ in sample },
                                 fetch: { _, _ in result }, services: inert)
        fading.quit = { left += 1 }
        fading.catalog = result
        let fleeting = [temp.appendingPathComponent("Fleeting"), temp.appendingPathComponent("Fleeting too")]
        for item in fleeting { try fm.createDirectory(at: item, withIntermediateDirectories: false) }
        fading.open(fleeting)
        for item in fleeting {
            fading.select(Project(path: item.path))
            fading.pickModel(large)
            await fading.settled()
        }
        // The look at the folders that the reload began is over by now.
        try await Task.sleep(for: .milliseconds(100))
        for item in fleeting { try fm.removeItem(at: item) }
        check(fading.path == fleeting[1].path && fading.available(fading.path) && fading.enabled(.newChat) && fading.enabled(.showInFinder),
              "A folder that has just gone is not known to be missing yet")
        fading.perform(.showInFinder)
        await fading.settled()
        check(fading.notice == LauncherError.missing.rawValue && !fading.available(fading.path) && !fading.enabled(.showInFinder),
              "Show in Finder for a folder that has vanished says so and marks the folder")
        fading.select(Project(path: fleeting[0].path))
        fading.launch("new")
        await fading.settled()
        check(started == 0 && left == 0 && fading.notice == LauncherError.missing.rawValue && !fading.available(fading.path)
              && !fading.enabled(.newChat), "A launch for a folder that has vanished starts nothing, says so and marks the folder")
        fading.notice = ""
        for command in [Command.continueChat, .showInFinder] { fading.perform(command); await fading.settled() }
        check(started == 0 && left == 0 && fading.notice.isEmpty,
              "Continue and Show in Finder are not tried on a folder that is marked as missing")

        // The Terminal menu changes the shared files through its own helper process.
        let outside = Store(temp)
        try outside.record(other.path, time: 999, limit: 10)
        try outside.edit(other.path, operation: "toggle")
        try outside.assign(project.path, model: medium)
        try outside.setTerminal(false)
        check(picker.selected?.pinned == false && picker.saved[project.path] == large && picker.terminal, "Nothing changes until the files are read again")
        await picker.sync()
        check(picker.projects.first { $0.path == other.path }?.pinned == true && picker.saved[project.path] == medium && !picker.terminal,
              "Pins, recents, models and the interface changed elsewhere are picked up")
        picker.saved["/marker"] = "kept"
        await picker.sync()
        check(picker.saved["/marker"] == "kept", "Unchanged files are not read again")
        let third = temp.appendingPathComponent("Third")
        try fm.createDirectory(at: third, withIntermediateDirectories: false)
        try outside.record(third.path, time: 1000, limit: 10)
        await picker.sync()
        picker.select(Project(path: third.path))
        picker.show(.models)
        try outside.edit(third.path, operation: "remove")
        await picker.sync()
        check(picker.screen == .projects && picker.selected != nil && picker.path != third.path,
              "A sheet closes when its project is removed elsewhere, instead of acting on the next one")

        // A lock held by another process: the wait is bounded and happens off the main thread.
        let impatient = Store(temp, patience: .milliseconds(300))
        let holder = open(store.file("state.lock").path, O_CREAT | O_RDWR, 0o600)
        precondition(holder >= 0 && flock(holder, LOCK_EX) == 0)
        let clock = ContinuousClock()
        var refused = false
        let waited = clock.measure {
            do { try impatient.setTerminal(true) } catch LauncherError.locked { refused = true } catch {}
        }
        check(refused && waited >= .milliseconds(300) && waited < .seconds(2) && !store.terminal, "A lock held elsewhere is given up on after a bounded wait")
        let blocked = PickerState(store: impatient, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                  services: inert)
        blocked.catalog = result
        blocked.choose(project.path)
        let returned = clock.measure { blocked.pickModel(large); blocked.setMode(true); blocked.edit(Project(path: project.path), remove: false) }
        // Each of the three waits its turn and then 300 ms for the lock. Were that wait on the main thread,
        // this pause could not end before the first of them had failed and said so.
        try await Task.sleep(for: .milliseconds(50))
        check(returned < .milliseconds(100) && blocked.busy && blocked.notice.isEmpty && blocked.settingsNotice.isEmpty,
              "Saving never waits for the lock on the main thread")
        await blocked.settled()
        check(blocked.notice == LauncherError.locked.rawValue && blocked.settingsNotice == LauncherError.locked.rawValue
              && blocked.modelID == medium && !blocked.terminal && blocked.selected?.pinned == false && !blocked.busy,
              "A save that cannot get the lock is reported and changes nothing")
        // To Terminal and back to Window before the first of the two has failed.
        blocked.setMode(true)
        let shown = blocked.terminal
        blocked.setMode(false)
        await blocked.settled()
        check(shown && !blocked.terminal && !store.terminal && blocked.settingsNotice == LauncherError.locked.rawValue,
              "A change of mode shows at once, and two that are refused leave Settings showing what the file says")
        precondition(flock(holder, LOCK_UN) == 0)
        close(holder)
        blocked.pickModel(large)
        await blocked.settled()
        check(blocked.modelID == large && store.assignments()[project.path] == large, "The same save works once the lock is free")
        if let item = blocked.projects.first(where: { $0.path == other.path }) { blocked.edit(item, remove: true) }
        await blocked.settled()
        let again = open(store.file("state.lock").path, O_RDWR)
        precondition(again >= 0 && flock(again, LOCK_EX) == 0 && blocked.undoManager.canUndo)
        blocked.undoManager.undo()
        await blocked.settled()
        check(blocked.undoManager.canUndo && blocked.notice == LauncherError.locked.rawValue
              && !blocked.projects.contains { $0.path == other.path }, "An undo that cannot get the lock is still on offer")
        close(again)
        blocked.undoManager.undo()
        await blocked.settled()
        check(blocked.projects.first { $0.path == other.path }?.pinned == true && !blocked.undoManager.canUndo,
              "The same undo works once the lock is free")

        // One window per settings folder.
        var first = WindowClaim.take(store)
        check(first != nil && WindowClaim.take(store) == nil && WindowClaim.owner(store) == getpid(),
              "A second window for the same settings is refused and told who has the first")
        check(WindowClaim.take(Store(temp.appendingPathComponent("demo"))) != nil, "Other settings, such as the demo's, get a window of their own")
        first = nil
        check(WindowClaim.take(store) != nil, "The claim ends with the window that held it")

        // The menu bar.
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let menus = MainMenu.make(target: target, action: #selector(Target.run(_:)))
        func leaves(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { $0.submenu.map(leaves) ?? ($0.isSeparatorItem ? [] : [$0]) }
        }
        let items = leaves(menus.bar), ours = items.filter { $0.action == #selector(Target.run(_:)) }
        func shortcut(_ title: String) -> String? {
            items.first { $0.title == title }.map { item in
                let flags = item.keyEquivalentModifierMask
                return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
                    + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
            }
        }
        check(menus.bar.items.map(\.title) == ["Shellstar", "File", "Edit", "View", "Project", "Chat", "Window", "Help"],
              "Menus in the standard order")
        check(menus.help.items.first?.title == "First Steps…" && menus.help.items.first?.action == #selector(AppDelegate.showFirstSteps(_:)), "Help opens the First Steps again")
        let helpItems = menus.help.items.filter { !$0.isSeparatorItem }.dropFirst(), repository = "https://github.com/Scorpio3310/shellstar"
        check(helpItems.map(\.title) == ["Shellstar Guide", "Release Notes", "Report an Issue…"]
              && helpItems.allSatisfy { $0.action == #selector(AppDelegate.openHelp(_:)) && $0.target == nil && HelpLink(rawValue: $0.tag) != nil }
              && HelpLink.guide.url(version: "1.0.0").absoluteString == repository + "/blob/main/docs/guide.md"
              && HelpLink.releaseNotes.url(version: "1.0.0").absoluteString == repository + "/releases/tag/v1.0.0"
              && HelpLink.releaseNotes.url(version: "dev") == UpdateFeed.page
              && HelpLink.issue.url(version: "1.0.0").absoluteString == repository + "/issues/new",
              "Help has the guide, the notes of the version that runs and a new issue, on GitHub")
        check(ours.map(\.tag).sorted() == Command.allCases.map(\.rawValue).sorted() && ours.allSatisfy { $0.target === target },
              "Every command is in the menu bar exactly once")
        let keyed = items.filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        check(Set(keyed).count == keyed.count, "No two menu items share a shortcut")
        check(shortcut("Settings…") == "⌘," && shortcut("New Chat") == "⌘N" && shortcut("Open Folder…") == "⌘O"
              && shortcut("Close Window") == "⌘W" && shortcut("Find") == "⌘F" && shortcut("Quit Shellstar") == "⌘Q"
              && shortcut("Minimize") == "⌘M" && shortcut("Hide Sidebar") == "⌃⌘S" && shortcut("Undo") == "⌘Z",
              "Standard commands have their standard shortcuts")
        check(["About Shellstar", "Continue Last Chat", "Resume…", "Open Terminal Menu", "Manage Models…", "Load Model", "Pin",
               "Show in Finder", "Open in Editor", "Remove from History", "Reload", "Hide Others", "Zoom", "Bring All to Front",
               "Enter Full Screen"]
            .allSatisfy { title in items.contains { $0.title == title } }, "Window commands have menu items")
        let projectMenu = menus.bar.items.first { $0.title == "Project" }?.submenu?.items.map(\.title) ?? []
        check(projectMenu.prefix(5) == ["Harness…", "Model and Engine…", "Effort…", "Manage Models…", "Load Model"] && shortcut("Effort…") == "⌥⌘E" && shortcut("Load Model") == "⌘L"
              && shortcut("Harness…") == "⌃⌘K" && shortcut("Model and Engine…") == "⌥⌘K" && shortcut("Open in Editor") == "", "The field's three panels come first, then Load Model follows Manage Models, with Command-L: \(projectMenu.prefix(5))")
        let chatMenu = menus.bar.items.first { $0.title == "Chat" }?.submenu?.items.map(\.title) ?? []
        check(chatMenu == ["Run Later", "Go On Without Me…", "", "Commit…", "Merge Back…", "Remove Worktree…", "", "Run Check", "Keep as Benchmark Task…", "Keep Last Message as a Prompt…", "", "Go On in a Project…"], "The Chat menu has what comes of a chat: a new one onto the list for the night, its changes home, a check of them, or the chat into a project: \(chatMenu)")
        let fileMenu = menus.bar.items.first { $0.title == "File" }?.submenu?.items.map(\.title) ?? []
        check(fileMenu.prefix(2) == ["New Chat", "New Chat in a New Worktree"] && shortcut("New Chat in a New Worktree") == "⌥⌘N"
              && projectMenu.prefix(6).last == "Launch Options…" && shortcut("Launch Options…") == "",
              "A chat in a worktree follows New Chat, and a project's launch options follow its model")

        picker.select(Project(path: project.path))
        // Three commands move between open chats, five are about the chat that is shown, two go on finding in it and four
        // are about its browser's tabs, and none is open here. A worktree is of a repository, and this folder is in none. No harness has said
        // its version yet, so none is offered an update, nor any level of effort.
        let needChat: [Command] = [.nextChat, .previousChat, .nextNeeding, .keepAwake, .goOn, .chatView, .findNext, .findPrevious, .newTab, .reopenTab, .previousTab, .nextTab, .commit, .mergeBack, .removeWorktree, .runCheck, .keepTask, .keepPrompt, .sendLater, .goOnAlone]
        check(Command.allCases.filter { !(needChat + [.worktreeChat, .updateHarness, .changeEffort]).contains($0) }.allSatisfy(picker.enabled)
              && !needChat.contains(where: picker.enabled) && !picker.checked(.keepAwake) && !picker.enabled(.worktreeChat)
              && !picker.enabled(.updateHarness) && !picker.enabled(.changeEffort),
              "With a project, a model and oMLX, every command is enabled except the twenty that need an open chat, the one that needs a repository, the harness update before its version is known and the effort before its levels are")
        picker.show(.models)
        check(Command.allCases.filter(picker.enabled) == [.find, .reload, .settings], "A sheet leaves only Find, Reload and Settings enabled")
        picker.perform(.newChat)
        picker.perform(.find)
        await picker.settled()
        check(picker.modelSearching && commands.count == 7, "Find goes to the sheet's search, and a disabled command does nothing")
        picker.show(.projects)
        picker.apply(Catalog(state: .offline))
        check(!([.continueChat, .resume] as [Command]).contains(where: picker.enabled) && picker.enabled(.newChat) && picker.enabled(.changeModel)
              && picker.enabled(.openFolder), "Without oMLX no chat can start")
        picker.notice = ""
        for command in [Command.resume, .continueChat] { await menu(command) }
        check(picker.screen == .projects && commands.count == 7 && picker.catalog.state == .offline
              && picker.notice.isEmpty, "Resume and Continue do nothing without oMLX")
        picker.apply(result)
        picker.fallbackTool = "openclaw"
        check(picker.enabled(.newChat) && !picker.enabled(.continueChat) && picker.enabled(.resume) && !picker.chats.isEmpty
              && picker.title(.newChat) == "New Chat", "Continue is for a harness that has it. Resume lists the folder's chats of the other harnesses")
        picker.chats = []
        check(!picker.enabled(.resume), "and without any, Resume is for a harness that has a list of its own")
        picker.chats = sample
        picker.fallbackTool = "codex"
        check(picker.enabled(.newChat) && picker.enabled(.continueChat) && picker.enabled(.resume), "Codex has both")
        picker.fallbackTool = "claude"
        picker.search = "no such project"
        check(picker.selected == nil
              && !([.newChat, .changeModel, .load, .pin, .showInFinder, .editor, .remove] as [Command]).contains(where: picker.enabled)
              && picker.enabled(.openFolder), "Without a project only Open Folder and the window commands remain")
        picker.search = ""
        picker.select(Project(path: project.path))
        check(picker.title(.pin) == "Pin" && picker.title(.sidebar) == "Hide Sidebar" && picker.title(.newChat) == "New Chat",
              "Menu titles describe what the command will do")
        picker.perform(.pin)
        await picker.settled()
        check(try picker.selected?.pinned == true && picker.title(.pin) == "Unpin"
              && store.projects().contains { $0.path == project.path && $0.pinned }, "Pin from the menu pins and becomes Unpin")
        picker.perform(.pin)
        picker.perform(.sidebar)
        await picker.settled()
        check(picker.selected?.pinned == false && picker.columns == .detailOnly && picker.title(.sidebar) == "Show Sidebar",
              "Hide Sidebar hides it and becomes Show Sidebar")
        picker.perform(.find)
        check(picker.columns == .all && picker.searching, "Find shows the sidebar again and focuses its search")
        picker.searching = false
        var settingsOpened = 0
        picker.openSettings = { settingsOpened += 1 }
        picker.perform(.settings)
        check(settingsOpened == 1, "Settings opens from the menu")
        picker.drafts.focus = nil
        picker.perform(.newChat)
        await picker.settled()
        check(picker.drafts.focus == project.path && commands.count == 7 && !picker.launching, "New Chat from the menu goes to the project's page, with the cursor in its field, and starts nothing")
        picker.launch("new")
        picker.perform(.continueChat)
        await picker.settled()
        check(commands.last == ["--native","new",project.path,large, "claude"] && commands.count == 8, "While a chat is on its way another command starts none")
        picker.perform(.resume)
        check(picker.screen == .chats, "Resume from the menu lists the chats")
        picker.show(.projects)

        // Removing a project can be undone from Edit > Undo and the Undo link.
        picker.select(Project(path: other.path))
        picker.perform(.remove)
        await picker.settled()
        check(!picker.projects.contains { $0.path == other.path } && picker.undoManager.canUndo
              && picker.undoManager.undoMenuItemTitle == "Undo Remove from History", "Remove from History can be undone from the Edit menu")
        picker.undoManager.undo()
        await picker.settled()
        check(picker.projects.first { $0.path == other.path }?.pinned == true && picker.path == other.path
              && !picker.undoManager.canUndo, "Edit > Undo restores the project and its pin")
        picker.perform(.remove)
        await picker.settled()
        picker.undo()
        await picker.settled()
        check(picker.projects.contains { $0.path == other.path } && !picker.undoManager.canUndo && picker.notice.isEmpty,
              "The Undo link restores it too, and leaves nothing to undo twice")

        // Open in an editor: the one named in the config, else the first that is installed.
        check(Editor.choose("Nova", installed: { _ in false }) == "Nova" && Editor.choose("/Apps/My Editor.app", installed: { _ in true })
              == "/Apps/My Editor.app", "EDITOR_APP from the config wins, installed or not, as it does in the Terminal menu")
        check(Editor.choose("", installed: { ["Sublime Text", "Zed"].contains($0) }) == "Zed"
              && Editor.choose(nil, installed: { $0 != "Cursor" }) == "Visual Studio Code"
              && Editor.choose(nil, installed: { _ in true }) == "Cursor", "Without one, the first installed of the usual editors")
        check(Editor.choose(nil, installed: { _ in false }) == nil && Editor.choose("-x", installed: { _ in false }) == nil
              && Editor.choose("bad\u{7}name", installed: { _ in false }) == nil, "No editor, or a name that is not one, is no editor")
        check(Editor.name("Zed") == "Zed" && Editor.name("/Applications/Visual Studio Code.app") == "Visual Studio Code"
              && Editor.name(".app") == ".app", "The command is titled with the editor's name, not its path")
        picker.select(Project(path: project.path))
        check(picker.editor == "Zed" && picker.title(.editor) == "Open in Zed" && picker.enabled(.editor), "The one installed editor is offered")
        await menu(.editor)
        check(opened.get() == [[project.path, "Zed"]] && picker.notice.isEmpty && commands.count == 8,
              "The menu opens the project in the editor, and starts no chat")
        try "TOOL=\"claude\"\nEDITOR_APP=\"Visual Studio Code\"\n".write(to: store.file("config"), atomically: true, encoding: .utf8)
        await picker.sync()
        editorWorks.set(false)
        await menu(.editor)
        check(picker.title(.editor) == "Open in Visual Studio Code" && opened.get().last == [project.path, "Visual Studio Code"]
              && picker.notice.contains("Visual Studio Code") && picker.notice.contains("EDITOR_APP"),
              "EDITOR_APP is read from the config, and an editor that does not open is named")
        // The Terminal menu runs the config as shell, where a plain value may be quoted either way or not at all.
        let quoted = Store(temp.appendingPathComponent("quoted"))
        try fm.createDirectory(at: quoted.dir, withIntermediateDirectories: false)
        try "TOOL='codex'\nMODEL=plain\nEDITOR_APP='My $HOME/Editor'\nOMLX_CLI=\"$HOME/bin/omlx-cli\"\nOTHER='x'\n"
            .write(to: quoted.file("config"), atomically: true, encoding: .utf8)
        check(quoted.config == ["TOOL": "codex", "MODEL": "plain", "EDITOR_APP": "My $HOME/Editor", "OMLX_CLI": home + "/bin/omlx-cli"],
              "A value in single quotes is read as the shell reads it: without the quotes, and with $HOME left as written")
        await send("e")
        check(opened.get().count == 2, "An E that is typed opens nothing")
        let bare = PickerState(store: Store(temp.appendingPathComponent("bare")), handoff: { _ in }, chats: { _ in [] },
                               fetch: { _, _ in result }, services: inert)
        bare.catalog = result
        bare.choose(project.path)
        bare.perform(.editor)
        await bare.settled()
        check(bare.editor == nil && bare.title(.editor) == "Open in Editor" && !bare.enabled(.editor) && bare.enabled(.showInFinder),
              "Without an editor the command stays in the menu, disabled")
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "main" { return }

        try await models(temp)
        try await server(temp)
        try await repositories(temp)
        try await usage(temp, catalog: result)
        try await late(temp, catalog: result)
        try await harnesses(temp)
        try await updates(temp, catalog: result)
        try await additions(temp, catalog: result)
        try await histories(temp, catalog: result)
        try otherHistories(temp)
        try await application(temp, catalog: result)
        try await stops(temp)
        try await claudeSettings(temp)
        try await watching(temp)
        try await updater(temp)
        try await engines(temp)
        try await keychain(temp)
        try await terminal(temp)
        try await terminalUse(temp)
        try await sidebarList(temp)
        try await statusBarChecks(temp)
        try await writingPace()
        try await composerChecks(temp)
        try await chatTurns(temp)
        try await header(temp)
        try await settingsWindow(temp)
        try await benchmark(temp)
        try await benchMatrix(temp)
        try await benchTrust(temp)
        try await benchSee(temp)
        try await benchFit(temp)
        try await browser(temp)
        try await hooks(temp)
        try await chatClaude()
        try await network(temp)
        try await checkSetup(temp)
        try await contextReports(temp)
        try await chatModel(temp)
        try await chatDiffs(temp)
        try await chatNotes(temp)
        try await chatCodex()
        try await chatCommands(temp)
        try await acp()
        try await chatPi(temp)
        try await chatAttachments(temp)
        chatSyntax()
        try await chatOnce(temp)
        try await harnessUpdates(temp)
        try await harnessLosses(temp)
        try await instructions(temp)
        try await fileMask(temp)
        try await processKin(temp)
        try await security(temp)
        try harnessTables(temp)
        try await fence(temp)
        try await projectCheck(temp)
        try await sheetRooms()
        try await gitWork(temp)
        try await gitSheets(temp)
        try await looseChats(temp)
        try await firstModel(temp)
        try await firstSteps(temp)
        try await screenGuard()
        try await projectPage(temp)
        try await escapeCloses(temp)
        try await claudeKeeping(temp)
        try await keptPrompts(temp)
        try await windowKeyboard(temp)
        try await startPage(temp)
        try await aster(temp)
        try await turnUndo(temp)
        try await outsideChanges(temp)
        try await benchOwn(temp)
        try await gitCrashes(temp)
        try await chatIndex(temp)
        try await chatLabels(temp)
        try await goTo(temp)
        try await runLater(temp)
        try await away(temp)
    }

    // MARK: Which version a harness is, and its update
}
