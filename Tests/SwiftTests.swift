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
        setenv("HERMES_HOME", temp.appendingPathComponent("hermes-home").path, 1)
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
        let pagesOnly = ProcessInfo.processInfo.environment["SHELLSTAR_RENDER_ONLY"] == "page"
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
        /// =loosechats draws only those of that group, and =page only a project's page in its states.
        /// =benchown draws only those of that group.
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
        // SHELLSTAR_RENDER_ONLY=aster draws the star over the composer in every act, into build/aster.
        if only == "aster" { try renderAster(); try renderAsterPlace(store); return }
        if only == "commands" { try renderCommands(); return }
        // SHELLSTAR_RENDER_ONLY=runs draws several steps as one line, and a long turn whole, into build/runs.
        // SHELLSTAR_RENDER_ONLY=crew draws the frame of the agents at work, and once they are through, into build/crew.
        if only == "crew" { try renderCrew(Store(store.dir.appendingPathComponent("crew-pictures"))); return }
        // SHELLSTAR_RENDER_ONLY=tables draws Markdown tables in the column, into build/tables.
        if only == "tables" { try renderTables(); return }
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
                window = LauncherWindow.make(root: root, size: size, appearance: appearance)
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
                if name.hasPrefix("Chats") { return children(view).compactMap { $0 as? NSTableView }.first?.numberOfRows == sample.count }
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
                    check(list.selectedRow == 0 && list.numberOfRows == 4, "One list of the projects, the pinned one first, without headings · " + name)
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
                // A row for each project and one for each open chat, under its project.
                check(list.numberOfRows == state.projects.count + state.terminals.chats.count && window.title == state.terminals.shown.map(SidebarWords.title)
                      && window.subtitle == state.terminals.shown.map { state.headerLine($0).words },
                      "Open chats are listed under their projects, and the window is named after the shown chat and where it works · " + name)
            }
            if name.hasPrefix("Chats") {
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 200 }
                      && controls.compactMap({ $0 as? NSTableView }).first?.numberOfRows == sample.count,
                      "Chat search field and one row per chat · " + name)
            }
            if name.hasPrefix("ChatView") {
                // The whole window's pictures have widths where the facts are signs.
                check(barInView(window) && surfaceItem(window) != nil, "The bar has the chat's name, Chat | Terminal and the side pane's button in view · " + name)
            }
            guard let rep = output.bitmapImageRepForCachingDisplay(in: bounds) else { fatalError() }
            // In a window the rows that scroll under the toolbar, the search field and the bar at the bottom are faded
            // away by the scroll edge effect. Off screen they are drawn sharp, over the search field: the sidebar's own
            // pictures leave the list out here and draw only the rows in view, below.
            let sidebarList = name.hasPrefix("Sidebar")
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
                    || name.hasPrefix("Stuck") || name.hasPrefix("ChatView") || name.hasPrefix("Page-")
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
                        if name.hasPrefix("Sidebar"), let scroll = list.enclosingScrollView {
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
                settle(0.1) { visibleRows() == 4 }
                check(visibleRows() == 4, "Clearing search lists every project again · " + name)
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
                let kept = (state.projects, state.path, state.catalog)
                /// What oMLX lists is the window's to ask for, so the pictures ask through the stand-in.
                func list(_ harnesses: [Harness]?) {
                    found.withLock { $0 = harnesses }
                    Task { await state.survey() }
                    settle(0.15) { state.listed == harnesses }
                }
                let keptLeave = state.notificationLeave
                state.projects = []
                state.path = ""
                state.notificationLeave = .notAsked
                list(Harness.parse("  claude  Claude Code (installed)\n  codex  Codex (installed)\n  opencode  OpenCode (not installed)\n  pi  Pi (installed)"))
                check(state.selected == nil && state.requirements.allSatisfy(\.met) && state.requirements[1].text == "Claude Code and 2 more"
                      && state.updates.held,
                      "A first start with all a chat needs, which asks GitHub nothing before the first project · " + suffix)
                try render(PickerView(state: state), "Welcome-" + suffix, LauncherLayout.standard, appearance)
                // The person's own settings send every Claude Code chat elsewhere: Get Started says so among its checks.
                let ownSettings = ClaudeOverride(file: home + "/.claude/settings.json", place: .user, keys: ["ANTHROPIC_BASE_URL"], local: false)
                overrides.set([ownSettings])
                state.readClaudeSettings()
                settle(0.15) { state.claudeOverrides == [ownSettings] }
                state.notificationLeave = .allowed
                check(state.requirements.map(\.kind) == [.server, .harness, .models, .settings] && !state.requirements[3].met,
                      "A first start whose Claude Code settings send chats elsewhere · " + suffix)
                try render(PickerView(state: state), "Welcome-" + suffix + "-ClaudeSettings", LauncherLayout.standard, appearance)
                overrides.set([])
                state.readClaudeSettings()
                settle(0.15) { state.claudeOverrides.isEmpty }
                state.catalog = Catalog(state: .offline)
                state.notificationLeave = .denied
                list(Harness.known.map { item -> Harness in var item = item; item.installed = false; return item })
                check(state.requirements.map(\.remedy) == [.start, .install, .none] && !state.requirements.contains(where: \.met),
                      "A first start with oMLX stopped and no harness · " + suffix)
                try render(PickerView(state: state), "Welcome-" + suffix + "-Missing", LauncherLayout.minimum, appearance)
                // No engine at all, and Ollama alone while oMLX is the one chosen: where to get one, and the one that is there.
                engineThere.set(false)
                list(nil)
                settle(0.1) { state.absent }
                check(state.absent && state.requirements[0].remedy == .download && !state.lacksOnlyOMLX, "A first start with no engine · " + suffix)
                try render(PickerView(state: state), "Welcome-" + suffix + "-NoEngine", LauncherLayout.standard, appearance)
                engineThere.set(true)
                // The engine and a harness are there, and no model yet; then only models that are too small.
                state.catalog = Catalog(state: .empty)
                list(Harness.parse("  claude  Claude Code (installed)"))
                check(state.requirements.last == Requirement(kind: .models, text: "None yet", met: false, remedy: .model), "A first start with no model · " + suffix)
                try render(PickerView(state: state), "Welcome-" + suffix + "-NoModel", LauncherLayout.standard, appearance)
                state.catalog = Catalog(state: .ready, models: [Model(id: "Qwen4-4B-oQ4", alias: "", loaded: false, loading: false, favorite: false, limit: 32768,
                                                                      reason: "Requires 48K", blocked: true, estimated: false)])
                try render(PickerView(state: state), "Welcome-" + suffix + "-SmallModels", LauncherLayout.standard, appearance)
                // A custom endpoint at a wrong address, and what Settings says of one that answers and tells little.
                try store.setEngine(.endpoint)
                try store.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:8080", preset: .generic, wires: ["chat"]))
                state.readEngines()
                // The window looks at another engine anew. What it finds there is set here.
                settle(0.4) { state.catalog.state == .checking }
                var astray = Catalog(state: .invalid)
                astray.engine = EngineKind.endpoint.name
                state.catalog = astray
                check(state.requirements[0].text == "Check the endpoint's address in Settings" && state.requirements[0].remedy == .configure,
                      "A first start whose endpoint is at a wrong address · " + suffix)
                try render(PickerView(state: state), "Welcome-" + suffix + "-Endpoint", LauncherLayout.standard, appearance)
                try render(PickerView(state: state), "Welcome-" + suffix + "-Endpoint-Small", LauncherLayout.minimum, appearance)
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
                state.notificationLeave = keptLeave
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
            if only == "fence" {
                try renderFence(state, suffix) { try render($0, $1, $2, appearance) }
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
            if only == "page" {
                try renderProjectPage(state, suffix) { try render($0, $1, $2, appearance) }
                continue
            }
            if only == "loosechats" {
                try renderLooseChats(state, suffix) { try render($0, $1, $2, appearance) }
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
        // SHELLSTAR_TEST_ONLY=filemask runs the checks of who may read what the app and its programs make.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "filemask" { try await fileMask(temp); return }
        // SHELLSTAR_TEST_ONLY=loosechats runs the checks of the chats without a project, and of the shortcut's small window, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "loosechats" { try await looseChats(temp); return }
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
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "underway" { try await chatUnderway(); return }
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
        // SHELLSTAR_TEST_ONLY=benchown runs the checks of the benchmark of the person's own tasks alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "benchown" { try await benchOwn(temp); return }
        // SHELLSTAR_TEST_ONLY=runlater runs the checks of the list that runs while nobody is there alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "runlater" { try await runLater(temp); return }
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
        // SHELLSTAR_TEST_ONLY=attach runs the checks of what goes with a message in the Chat view alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "attach" { try await chatAttachments(temp); return }
        // SHELLSTAR_TEST_ONLY=chatonce runs the checks of what a chat does once, with everything it was given, alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chatonce" { try await chatOnce(temp); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "live" { try await harnessLive(); return }
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "harnessupdates" { try await harnessUpdates(temp); try await harnessLosses(temp); return }
        // SHELLSTAR_TEST_ONLY=chattables runs the checks of Markdown tables in the Chat view alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "chattables" { try await chatTables(); return }
        // SHELLSTAR_TEST_ONLY=syntax runs the checks of code in colour alone.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "syntax" { chatSyntax(); return }
        // SHELLSTAR_TEST_ONLY=search runs the checks of Search Inside Chats alone. search-speed says how long it takes with
        // 100,000 turns, and search-pictures draws it in every state.
        if ProcessInfo.processInfo.environment["SHELLSTAR_TEST_ONLY"] == "search" { try await chatIndex(temp); return }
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
        // The digit is the project's place in the sidebar, where the folders opened went to the top in the order given.
        let listed = picker.sidebar.filter { !$0.unlisted }
        let place = (listed.firstIndex { $0.project.path == other.path } ?? 9) + 1
        await send(String(place))
        check(listed.filter { !$0.project.pinned }.prefix(2).map(\.project.path) == [project.path, other.path] && place > 1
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
        let helpItems = menus.help.items.filter { !$0.isSeparatorItem }, repository = "https://github.com/Scorpio3310/shellstar"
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
        check(["About Shellstar", "Continue Last Chat", "Resume…", "Open Terminal Menu", "Change Model…", "Load Model", "Pin",
               "Show in Finder", "Open in Editor", "Remove from History", "Reload", "Hide Others", "Zoom", "Bring All to Front",
               "Enter Full Screen"]
            .allSatisfy { title in items.contains { $0.title == title } }, "Window commands have menu items")
        let projectMenu = menus.bar.items.first { $0.title == "Project" }?.submenu?.items.map(\.title) ?? []
        check(projectMenu.prefix(4) == ["Harness…", "Model and Engine…", "Change Model…", "Load Model"] && shortcut("Load Model") == "⌘L"
              && shortcut("Harness…") == "⌃⌘K" && shortcut("Model and Engine…") == "⌥⌘K" && shortcut("Open in Editor") == "", "The field's two panels come first, then Load Model follows Change Model, with Command-L: \(projectMenu.prefix(4))")
        let chatMenu = menus.bar.items.first { $0.title == "Chat" }?.submenu?.items.map(\.title) ?? []
        check(chatMenu == ["Run Later", "", "Commit…", "Merge Back…", "Remove Worktree…", "", "Run Check", "Keep as Benchmark Task…", "", "Go On in a Project…"], "The Chat menu has what comes of a chat: a new one onto the list for the night, its changes home, a check of them, or the chat into a project: \(chatMenu)")
        let fileMenu = menus.bar.items.first { $0.title == "File" }?.submenu?.items.map(\.title) ?? []
        check(fileMenu.prefix(2) == ["New Chat", "New Chat in a New Worktree"] && shortcut("New Chat in a New Worktree") == "⌥⌘N"
              && projectMenu.prefix(5).last == "Launch Options…" && shortcut("Launch Options…") == "",
              "A chat in a worktree follows New Chat, and a project's launch options follow its model")

        picker.select(Project(path: project.path))
        // Three commands move between open chats, five are about the chat that is shown, two go on finding in it and four
        // are about its browser's tabs, and none is open here. A worktree is of a repository, and this folder is in none. No harness has said
        // its version yet, so none is offered an update.
        let needChat: [Command] = [.nextChat, .previousChat, .nextNeeding, .keepAwake, .goOn, .chatView, .findNext, .findPrevious, .newTab, .reopenTab, .previousTab, .nextTab, .commit, .mergeBack, .removeWorktree, .runCheck, .keepTask, .sendLater]
        check(Command.allCases.filter { !(needChat + [.worktreeChat, .updateHarness]).contains($0) }.allSatisfy(picker.enabled)
              && !needChat.contains(where: picker.enabled) && !picker.checked(.keepAwake) && !picker.enabled(.worktreeChat)
              && !picker.enabled(.updateHarness),
              "With a project, a model and oMLX, every command is enabled except the eighteen that need an open chat, the one that needs a repository and the harness update before its version is known")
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
        try await screenGuard()
        try await projectPage(temp)
        try await escapeCloses(temp)
        try await claudeKeeping(temp)
        try await windowKeyboard(temp)
        try await aster(temp)
        try await turnUndo(temp)
        try await benchOwn(temp)
        try await gitCrashes(temp)
        try await chatIndex(temp)
        try await runLater(temp)
    }

    // MARK: Which version a harness is, and its update

    static func updates(_ temp: URL, catalog result: Catalog) async throws {
        check(HarnessVersion.read("2.1.346 (Claude Code)") == "2.1.346" && HarnessVersion.read("codex-cli 0.177.4") == "0.177.4"
              && HarnessVersion.read("OpenClaw 2026.12.10 (0f68edc)") == "2026.12.10"
              && HarnessVersion.read("Hermes Agent v1.0.3 (2026.9.24) · stable · local 0d1146454c1f") == "1.0.3"
              && HarnessVersion.read("GitHub Copilot CLI 1.0.125.") == "1.0.125" && HarnessVersion.read("vibe 3.2.3") == "3.2.3"
              && HarnessVersion.read("1.19.6") == "1.19.6" && HarnessVersion.read("2.1.347-beta.1") == "2.1.347",
              "The version is read from what each harness prints for --version")
        check(HarnessVersion.read("") == nil && HarnessVersion.read("command not found: claude") == nil && HarnessVersion.read("node18 abc1.2.3") == nil
              && HarnessVersion.read("1.2.3rc1") == nil && HarnessVersion.read("1.2.3.4.5") == nil && HarnessVersion.read("7") == nil
              && HarnessVersion.read(String(repeating: "x", count: 500) + " 1.2.3") == nil,
              "Text without a version, a number inside a word, and a number that is not a plain version are not one")
        check(HarnessVersion.newer("2.1.346", than: "2.1.332") && HarnessVersion.newer("2.2", than: "2.1.999") && HarnessVersion.newer("2026.12.10", than: "2026.9.24")
              && HarnessVersion.newer("1.0.0.1", than: "1.0") && !HarnessVersion.newer("2.1.346", than: "2.1.346") && !HarnessVersion.newer("2.1", than: "2.1.0")
              && !HarnessVersion.newer("2.1.9", than: "2.1.10") && !HarnessVersion.newer("latest", than: "1.0") && !HarnessVersion.newer("1.0.1", than: "beta")
              && !HarnessVersion.newer("1.0.1-rc", than: "1.0.0"),
              "Versions are compared number by number, and what is not a plain version is never the newer one")
        check(HarnessVersion.latest(in: Data(#"{"stable":"2.1.332","latest":"2.1.346","next":"2.1.346"}"#.utf8)) == "2.1.346"
              && HarnessVersion.latest(in: Data(#"{"latest":"1.0.126-4"}"#.utf8)) == nil && HarnessVersion.latest(in: Data(#"{"stable":"1.0.0"}"#.utf8)) == nil
              && HarnessVersion.latest(in: Data(#"{"latest":7}"#.utf8)) == nil && HarnessVersion.latest(in: Data("<html>".utf8)) == nil
              && HarnessVersion.latest(in: Data(#"["2.0.0"]"#.utf8)) == nil,
              "The registry's newest version is the one tagged latest, when that is a plain version")
        check(Harness.known.filter { !$0.package.isEmpty }.allSatisfy { HarnessVersion.package($0.package) } && HarnessVersion.package("opencode-ai")
              && !["", "@scope", "@/x", "a/b", "../x", "@a/b/c", "A", "a b", "@a/b?c", "a%2Fb", "-/x", ".hidden"].contains(where: HarnessVersion.package),
              "A package is asked for by a name npm could take, and by nothing that could lead elsewhere")
        let codes = Harness.named("opencode")
        check([nil, "1.19.6", "2.0.0", "2.6.6", "10.1", "next"].map { codes.package(for: $0) } == ["opencode-ai", "opencode-ai", "@opencode/cli", "@opencode/cli", "@opencode/cli", "opencode-ai"]
              && HarnessVersion.package("@opencode/cli") && Harness.known.filter { $0.id != "opencode" }.allSatisfy { $0.package(for: "2.6.6") == $0.package }
              && HarnessVersion.read("opencode v2.6.6") == "2.6.6",
              "OpenCode 2 is looked up where it is published, which is another package than version 1's")
        let table = Harness.known.map {
            [$0.id, $0.continues.joined(separator: " "), $0.resumes.joined(separator: " "), $0.update.joined(separator: " "), $0.package].joined(separator: "|")
        }
        check(table == ["claude|--continue|--resume|claude update|@anthropic-ai/claude-code",
                        "codex|resume --last|resume|codex update|@openai/codex",
                        "opencode|--continue||opencode upgrade|opencode-ai",
                        "openclaw|||openclaw update|openclaw",
                        "hermes|--continue||hermes update|",
                        "pi|--continue|--resume|pi update|@earendil-works/pi-coding-agent",
                        "vibe|--continue|--resume|vibe update|",
                        "copilot|--continue|--resume|copilot update|@github/copilot",
                        "qwen|--continue|--resume|qwen update|@qwen-code/qwen-code",
                        "omp|--continue|--resume|omp update|@oh-my-pi/pi-coding-agent",
                        "goose|||goose update|"]
              && Harness.known.allSatisfy { $0.update.first == $0.id } && Harness.named("newcomer").update.isEmpty,
              "What each harness is asked for is what its own help says: how it goes on, lists, and updates itself")

        check(HarnessRegistry.source([:]) == "https://registry.npmjs.org" && HarnessRegistry.source(["SHELLSTAR_HARNESS_REGISTRY": "http://127.0.0.1:8123"]) == "http://127.0.0.1:8123"
              && HarnessRegistry.source(["SHELLSTAR_HARNESS_REGISTRY": "http://localhost:9/"]) == "http://localhost:9"
              && ["off", "", "https://127.0.0.1:1", "http://example.com:80", "http://127.0.0.1", "http://127.0.0.1:80/x", "http://u@127.0.0.1:80",
                  "http://127.0.0.1:80?x=1", "http://127.0.0.1.example.com:80"].allSatisfy { HarnessRegistry.source(["SHELLSTAR_HARNESS_REGISTRY": $0]) == nil },
              "The registry is npm's. Only a stand-in on this Mac can be named in its place, and any other word there asks nowhere")
        check(HarnessRegistry.address(of: "@anthropic-ai/claude-code", at: "https://registry.npmjs.org")?.absoluteString
                == "https://registry.npmjs.org/-/package/@anthropic-ai/claude-code/dist-tags"
              && HarnessRegistry.address(of: "../etc", at: "https://registry.npmjs.org") == nil, "It is asked for a package's tags and for nothing else")
        let registry = try StubServer()
        let at = "http://127.0.0.1:\(registry.port)"
        registry.answers.withLock {
            $0 = ["GET /-/package/@anthropic-ai/claude-code/dist-tags": (200, #"{"stable":"2.1.332","latest":"2.1.346"}"#),
                  "GET /-/package/preview/dist-tags": (200, #"{"latest":"3.0.0-rc.1"}"#),
                  "GET /-/package/moved/dist-tags": (307, "{}"),
                  "GET /-/package/refused/dist-tags": (403, #"{"latest":"9.9.9"}"#),
                  "GET /-/package/large/dist-tags": (200, #"{"latest":"1.0.0","pad":""# + String(repeating: "x", count: HarnessRegistry.most) + "\"}")]
        }
        let said = [await HarnessRegistry.newest(of: "@anthropic-ai/claude-code", at: at), await HarnessRegistry.newest(of: "preview", at: at),
                    await HarnessRegistry.newest(of: "moved", at: at), await HarnessRegistry.newest(of: "refused", at: at),
                    await HarnessRegistry.newest(of: "large", at: at), await HarnessRegistry.newest(of: "absent", at: at),
                    await HarnessRegistry.newest(of: "../x", at: at), await HarnessRegistry.newest(of: "preview", at: nil)]
        check(said == ["2.1.346", nil, nil, nil, nil, nil, nil, nil], "Over HTTP: the latest version, and none from a preview, a redirect, a refusal, an answer too long or no answer")
        check(registry.asked.withLock { $0 } == ["@anthropic-ai/claude-code", "preview", "moved", "refused", "large", "absent"].map { "GET /-/package/\($0)/dist-tags" },
              "Each question names one package, carries no key, follows no redirect, and a name that is none is not sent")
        registry.stop()

        // A stand-in for a harness's own program. It knows which version it is and how to update, and keeps both in a file.
        let root = temp.appendingPathComponent("updates"), bin = root.appendingPathComponent("bin"), home = root.appendingPathComponent("home")
        let folder = root.appendingPathComponent("Project")
        for url in [bin, home, folder] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        try #"""
            #!/bin/sh
            state="$HOME/claude-version"
            [ -f "$state" ] || echo 2.1.332 > "$state"
            case "$1" in
              --version) echo "$(cat "$state") (Claude Code)" ;;
              update) echo "Checking for updates"; echo 2.1.346 > "$state"; echo "${SHELLSTAR_EMBEDDED:-unset}|$TERM_PROGRAM|$PWD" > "$HOME/update-ran"; echo "UPDATED to 2.1.346" ;;
              *) exit 64 ;;
            esac

            """#.write(to: bin.appendingPathComponent("claude"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho 'warning: something 9.9.9 is old' >&2\necho 'codex-cli 0.177.4'\n".write(to: bin.appendingPathComponent("codex"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho ready\nexit 3\n".write(to: bin.appendingPathComponent("hermes"), atomically: true, encoding: .utf8)
        for name in ["claude", "codex", "hermes"] { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent(name).path) }
        var setup = ChatSetup()
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin", "SHELLSTAR_EMBEDDED": "1", "TERM": "dumb", "TERM_PROGRAM": "Apple_Terminal"]
        let surroundings = ChatEnvironment.make(setup.environment, version: "1.0.0")
        func asking(_ program: String) -> [String] { [setup.shell.path] + setup.shell.arguments([program, "--version"]) }
        let read = [await Harness.version(asking("claude"), environment: surroundings), await Harness.version(asking("codex"), environment: surroundings),
                    await Harness.version(asking("hermes"), environment: surroundings), await Harness.version(asking("nosuchprogram"), environment: surroundings),
                    await Harness.version(["relative", "--version"], environment: surroundings)]
        check(read == ["2.1.332", "0.177.4", nil, nil, nil],
              "The program itself says its version, through the shell a chat starts in. What it complains about is not read, and a program that is not there says nothing")

        let launch = try ChatLaunch.update(Harness.named("claude"), path: folder.path, setup: setup)
        check(launch.executable == "/bin/sh" && launch.arguments == ["-c", "exec \"$@\"", "sh", "claude", "update"] && launch.directory == folder.path
              && launch.start == home.path && !launch.environment.contains { $0.hasPrefix("SHELLSTAR_EMBEDDED=") } && launch.environment.contains("TERM_PROGRAM=Shellstar"),
              "An update is the harness's own command in the shell a chat starts in, run in the home folder and listed under the project")
        func refused(_ harness: Harness, _ path: String = folder.path) -> LauncherError? {
            do { _ = try ChatLaunch.update(harness, path: path, setup: setup); return nil } catch { return error as? LauncherError }
        }
        var odd = Harness.named("claude")
        odd.update = ["/bin/rm", "-rf"]
        var blank = Harness.named("claude")
        blank.update = ["claude", ""]
        check(refused(Harness.named("newcomer")) == .invalid && refused(odd) == .invalid && refused(blank) == .invalid
              && refused(Harness.named("claude"), "relative") == .invalid && refused(Harness.named("claude"), root.appendingPathComponent("gone").path) == .missing,
              "A harness without an update command, a command that is a path or has an empty word, and a folder that is not there start nothing")
        let asChat: LauncherError?
        do { _ = try ChatLaunch.make(mode: .update, path: folder.path, model: large, setup: setup); asChat = nil } catch { asChat = error as? LauncherError }
        check(asChat != nil && Harness.known.allSatisfy { $0.arguments(.update) == nil } && ChatMode.update.label == "Update", "No chat starts in the mode of an update")

        let store = Store(root.appendingPathComponent("settings"))
        try store.record(folder.path, time: 100, limit: 10)
        try store.assign(folder.path, model: large)
        check(store.harnessUpdates && store.newestVersions().isEmpty, "Until it is switched off, the registry may be asked, and nothing is known yet")
        try store.note(newest: "2.1.340", of: "claude", at: 1_700_000_000)
        try store.note(newest: "0.177.4", of: "codex", at: 1_700_000_500)
        let kept = store.newestVersions()
        check(kept.count == 2 && kept["claude"]?.version == "2.1.340" && kept["claude"]?.asked == 1_700_000_000 && kept["codex"]?.version == "0.177.4"
              && (try? store.note(newest: "latest", of: "claude", at: 5)) == nil && (try? store.note(newest: "1.0.0", of: "Not A Name", at: 5)) == nil
              && (try? store.note(newest: "1.0.0", of: "claude", at: 0)) == nil && store.newestVersions().count == 2,
              "What the registry said is kept with its time, and nothing that is not a version of a harness is")
        try #"{"claude":"2.1.340 1700000000","codex":"junk","pi":"1.0.0 soon","Bad Name":"1.0.0 5","vibe":"1.0 -4"}"#
            .write(to: store.file(Store.versions), atomically: true, encoding: .utf8)
        check(store.newestVersions().keys.sorted() == ["claude"], "A kept line that is no version and time is passed over")

        // The window. It reads the version through its stand-in for the shell, and asks its stand-in for the registry.
        let versions = Shared<[String: String]>(["claude": "2.1.332", "codex": "0.177.4"]), latest = Shared<[String: String]>(["@anthropic-ai/claude-code": "2.1.346"])
        let questions = Shared<[String]>([]), readings = Shared<[[String]]>([])
        var services = inert
        services.version = { command, environment in
            readings.update { $0.append(Array(command.suffix(2)) + [environment["SHELLSTAR_EMBEDDED"] ?? "unset", environment["TERM_PROGRAM"] ?? ""]) }
            return versions.get()[command.dropLast().last ?? ""]
        }
        services.newest = { package in
            questions.update { $0.append(package) }
            return latest.get()[package]
        }
        let window = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result },
                                 services: services, setup: setup)
        window.catalog = result
        window.reload()
        let day = Date(timeIntervalSince1970: 1_700_000_000 + 25 * 3600)
        check(window.selected?.path == folder.path && window.updateChecks && window.upgrade == nil && window.newestVersions == ["claude": "2.1.340"]
              && readings.get().isEmpty && questions.get().isEmpty && window.title(.updateHarness) == "Update Claude Code…",
              "A window that has not begun asks nothing by itself, and knows what the registry said the last time")
        // QA round 7: before oMLX said what is installed, every harness counted as installed, and one that was not
        // there was offered its update. Until its program says which version it is, none is offered.
        window.requestUpdate()
        check(!window.can(.updateHarness) && !window.updatable(window.harness) && window.updateRequest == nil,
              "A harness whose program has said no version is offered no update, and asking for one does nothing")
        await window.checkVersion(now: day)
        check(readings.get() == [["claude", "--version", "unset", "Shellstar"]] && questions.get() == ["@anthropic-ai/claude-code"]
              && window.can(.updateHarness) && window.updatable(window.harness)
              && window.installedVersions == ["claude": "2.1.332"] && window.newestVersions["claude"] == "2.1.346"
              && window.upgrade == Upgrade(harness: window.harness, installed: "2.1.332", newest: "2.1.346")
              && store.newestVersions()["claude"]?.version == "2.1.346" && store.newestVersions()["claude"]?.asked == Int(day.timeIntervalSince1970),
              "After a day the harness is asked for its version and the registry for the newest, and a newer one is offered and remembered")
        await window.checkVersion(now: day.addingTimeInterval(3 * 3600))
        check(readings.get().count == 1 && questions.get().count == 1, "Neither is asked again within hours")
        await window.checkVersion(now: day.addingTimeInterval(7 * 3600))
        check(readings.get().count == 2 && questions.get().count == 1, "The version is read again after six hours, the registry only after a day")
        latest.set([:])
        await window.checkVersion(now: day.addingTimeInterval(25 * 3600))
        await window.checkVersion(now: day.addingTimeInterval(25 * 3600 + 600))
        check(questions.get().count == 2 && readings.get().count == 3 && window.upgrade?.newest == "2.1.346", "A registry that does not answer is not asked again at once, and what it said before stands")
        await window.checkVersion(now: day.addingTimeInterval(25 * 3600 + 1900))
        check(questions.get().count == 3, "It is asked again half an hour later")

        window.setUpdateChecks(false)
        await window.settled()
        await window.checkVersion(now: day.addingTimeInterval(80 * 3600))
        check(!window.updateChecks && !store.harnessUpdates && window.upgrade == nil && questions.get().count == 3 && readings.get().count == 4
              && window.installedVersions["claude"] == "2.1.332",
              "With the checks switched off the registry is not asked and nothing is offered. The version is still read: it is shown in the menu")
        window.setUpdateChecks(true)
        await window.settled()
        check(window.updateChecks && store.harnessUpdates && window.upgrade?.newest == "2.1.346", "Switched on again, what is known is offered again")

        window.pickHarness("codex")
        await window.settled()
        latest.set(["@openai/codex": "0.177.4"])
        await window.checkVersion(now: day.addingTimeInterval(81 * 3600))
        check(window.tool == "codex" && window.installedVersions["codex"] == "0.177.4" && questions.get().last == "@openai/codex" && window.upgrade == nil
              && window.title(.updateHarness) == "Update Codex…", "A harness that is the newest is not offered an update, and can still be asked to look for one")
        window.pickHarness("hermes")
        await window.settled()
        let before = questions.get().count
        versions.update { $0["hermes"] = "1.0.3" }
        await window.checkVersion(now: day.addingTimeInterval(82 * 3600))
        check(window.installedVersions["hermes"] == "1.0.3" && questions.get().count == before && window.upgrade == nil && window.can(.updateHarness),
              "A harness that is not in the registry is asked for its version only, and keeps its update command")
        window.pickHarness("claude")
        await window.settled()

        // The run itself, in the window.
        let terminals = window.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        window.requestUpdate()
        check(window.updateRequest?.id == "claude" && terminals.chats.isEmpty, "Asked to update, the window asks first and runs nothing")
        window.cancelUpdate()
        window.confirmUpdate()
        check(window.updateRequest == nil && terminals.chats.isEmpty, "Cancel runs nothing, and there is nothing to confirm afterwards")
        window.perform(.updateHarness)
        window.confirmUpdate()
        guard let run = terminals.chats.first else { fatalError("FAILED: An update runs in the window") }
        check(terminals.chats.count == 1 && terminals.shown === run && run.mode == .update && run.tool == "claude" && run.folder == folder.path
              && run.subtitle == "Updating Claude Code" && window.status(of: run).isEmpty && !window.can(.updateHarness),
              "Confirmed, the update is listed under its project, says what it is, and shows no line of chat facts")
        let ended = await until { run.over }
        let wrote = (try? String(contentsOf: home.appendingPathComponent("update-ran"), encoding: .utf8)) ?? ""
        check(ended && run.phase == .ended(0) && screen(run).contains("UPDATED to 2.1.346") && run.outcome == "Claude Code update finished"
              && run.subtitle == "Claude Code update" && wrote == "unset|Shellstar|\(String(cString: realpath(home.path, nil)))\n",
              "The harness's own command ran in the home folder, in a chat's environment without the launcher's own word, and its end is said in plain words")
        versions.update { $0["claude"] = "2.1.346" }
        let surveyed = readings.get().count
        await window.settleUpdates()
        await window.settleUpdates()
        check(readings.get().count == surveyed + 1 && window.installedVersions["claude"] == "2.1.346" && window.upgrade == nil,
              "When the run has ended the version is read again, once, and the offer goes")
        window.requestClose(run)
        window.confirmClose()
        _ = await until { !terminals.busy }

        versions.update { $0["hermes"] = "1.0.3" }
        window.pickHarness("hermes")
        await window.settled()
        window.requestUpdate()
        window.confirmUpdate()
        guard let failing = terminals.chats.last, failing.mode == .update else { fatalError("FAILED: Another update runs") }
        let failed = await until { failing.over }
        check(failed && failing.phase == .ended(3) && failing.outcome == "The update ended with an error (code 3)", "An update that fails says so, with its code")
        window.requestClose(failing)
        window.confirmClose()
        var gone = Harness.named("vibe")
        gone.installed = true
        let missing = try ChatLaunch.update(gone, path: folder.path, setup: setup)
        let absent = terminals.open(missing, mode: .update, model: "", tool: "vibe")
        let unfound = await until { absent.over }
        check(unfound && absent.outcome == "The update could not be started (code 127)", "A program that is not there could not be started, and that is said")
        window.requestClose(absent)
        window.confirmClose()
        _ = await until { !terminals.busy }
        check(terminals.chats.isEmpty, "The update runs leave nothing behind")
    }

    // MARK: Launch options, chats from the last run, and worktrees

    static func additions(_ temp: URL, catalog result: Catalog) async throws {
        let root = temp.appendingPathComponent("additions")
        let throwaway = root.appendingPathComponent("home")
        try fm.createDirectory(at: throwaway, withIntermediateDirectories: true)

        // MARK: A line of launch options

        func split(_ text: String) -> [String]? { try? LaunchOptions.words(text, home: "/Users/me") }
        func fault(_ text: String, for tool: String = "claude") -> String? {
            do { _ = try LaunchOptions.read(text, for: tool); return nil } catch { return (error as? LaunchOptions.Fault)?.text ?? "?" }
        }
        check(split("--permission-mode plan") == ["--permission-mode", "plan"] && split("  a   b  ") == ["a", "b"] && split("") == []
              && split(#"-p "fix the tests" 'it''s' a\ b "q\"x\\y" ''"#) == ["-p", "fix the tests", "its", "a b", "q\"x\\y", ""],
              "A line of options is split into words by blanks, with quotes and backslashes as a shell reads them")
        check(split(#"--add-dir ~/notes ~ '~/kept' x~/y "~" \~/z"#) == ["--add-dir", "/Users/me/notes", "/Users/me", "~/kept", "x~/y", "~", "~/z"]
              && split("$HOME `id` *.txt $(date) a;b |c") == ["$HOME", "`id`", "*.txt", "$(date)", "a;b", "|c"],
              "A leading ~ that is not quoted is the home folder, and nothing else is filled in, matched or run")
        check(fault("'open") == "A quote is opened and not closed." && fault("ends\\") != nil && fault("a\u{7}b") != nil
              && fault(String(repeating: "x", count: LaunchOptions.longest + 1)) != nil
              && fault(Array(repeating: "w", count: LaunchOptions.most + 1).joined(separator: " ")) != nil
              && fault(Array(repeating: "w", count: LaunchOptions.most).joined(separator: " ")) == nil,
              "A quote left open, a backslash at the end, a character that cannot be shown and a line too long are said, not guessed at")
        let mixed = try LaunchOptions.read("--cross-session --permission-mode plan --opus big --haiku=small -- --model x --cross-session", for: "claude")
        check(mixed.launcher == ["--cross-session", "--opus", "big", "--haiku", "small"]
              && mixed.harness == ["--permission-mode", "plan", "--model", "x", "--cross-session"],
              "With Claude Code, oMLX's own options go to oMLX and every other word to Claude Code. After a -- of one's own, all of them do")
        let codex = try LaunchOptions.read("--cross-session --tools-profile x --opus big", for: "codex")
        let claw = try LaunchOptions.read("--tools-profile minimal --cross-session", for: "openclaw")
        check(codex.launcher.isEmpty && codex.harness == ["--cross-session", "--tools-profile", "x", "--opus", "big"]
              && claw.launcher == ["--tools-profile", "minimal"] && claw.harness == ["--cross-session"],
              "An option oMLX has for one harness is just a word for another")
        check(fault("--model x") == "--model cannot be set here. The model is chosen on the project's page." && fault("--model=x") != nil
              && fault("--api-key secret", for: "codex")?.hasPrefix("--api-key cannot be set here.") == true && fault("-- --model x") == nil
              && fault("--cross-session=1") == "--cross-session takes no value." && fault("--opus") == "--opus needs a value after it."
              && fault("--opus --sonnet") != nil && fault("--sonnet=") != nil
              && fault("--tools-profile wide", for: "openclaw") == "--tools-profile is one of minimal, coding, messaging and full."
              && fault("--tools-profile=full", for: "openclaw") == nil,
              "The model and oMLX's key are not set here, and an option of oMLX's that lacks its value or has a wrong one is refused with the reason")
        check(mixed.command(tool: "claude", model: "m", words: ["--continue"])
                == ["launch", "claude", "--model", "m", "--cross-session", "--opus", "big", "--haiku", "small", "--", "--continue",
                    "--permission-mode", "plan", "--model", "x", "--cross-session"]
              && LaunchOptions().command(tool: "pi", model: "m") == ["launch", "pi", "--model", "m"]
              && LaunchOptions(launcher: ["--cross-session"]).command(tool: "claude", model: "m") == ["launch", "claude", "--model", "m", "--cross-session"]
              && LaunchOptions().command(tool: "codex", model: "m", words: ["resume", "--last"]) == ["launch", "codex", "--model", "m", "--", "resume", "--last"],
              "oMLX's options stand before the --, the launcher's own words for going on right after it, then the project's")
        check(mixed.advice?.contains("telemetry and feature-flag requests to Anthropic") == true && mixed.advice?.contains("tier model") == true
              && claw.advice == nil && codex.advice == nil && LaunchOptions(harness: ["--cross-session", "--opus"]).advice == nil
              && LaunchOptions(launcher: ["--sonnet", "x"]).advice == "A tier model set here is not counted in the context window the project shows.",
              "What an option of oMLX's changes beyond its words is said: traffic to Anthropic, and tier models the window does not count")
        check(LaunchOptionsSheet.note(Harness.named("claude")) == "Every word goes to Claude Code as it is, except oMLX's own --cross-session, --haiku, --opus and --sonnet."
              && LaunchOptionsSheet.note(Harness.named("openclaw")) == "Every word goes to OpenClaw as it is, except oMLX's own --tools-profile."
              && LaunchOptionsSheet.note(Harness.named("codex")) == "Every word goes to Codex as it is."
              && LaunchOptionsSheet.whole("own --cross-session, --haiku") == "own -\u{2060}-\u{2060}cross-\u{2060}session, -\u{2060}-\u{2060}haiku"
              && LaunchOptionsSheet.whole("plain words") == "plain words",
              "The sheet names oMLX's own options for the harness, and keeps each name whole where the sentence wraps")
        check(["plain-1.0/x", "two words", "it's", "", "a=b"].map(LaunchOptions.quoted) == ["plain-1.0/x", "'two words'", "'it'\\''s'", "''", "a=b"]
              && LaunchOptions.tidy("  --a\n--b\t c  ") == "--a --b  c" && LaunchOptions.plain("x") && !LaunchOptions.plain("")
              && !LaunchOptions.plain("a\u{1B}b"), "A command line is shown as it could be typed, and a kept line is one line")

        // MARK: Kept per folder and harness, and told to the Terminal menu

        let store = Store(root.appendingPathComponent("settings"))
        func project(_ name: String, plan: String = #"echo "RAN:$2:$6"; IFS= read -r line; exit 0"#) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try plan.write(to: url.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            return url
        }
        let one = try project("one"), two = try project("two")
        for (index, item) in [two, one].enumerated() {
            try store.record(item.path, time: 100 + index, limit: 10)
            try store.assign(item.path, model: large)
        }
        check(store.launchOptions().isEmpty, "A project has no options until someone gives it some")
        try store.assign(one.path, options: "--cross-session --permission-mode plan -p 'two words' ''", harness: "claude")
        try store.assign(one.path, options: "--full-auto", harness: "codex")
        try store.assign(two.path, options: "'never closed", harness: "claude")
        check(store.launchOptions() == ["claude:" + one.path: "--cross-session --permission-mode plan -p 'two words' ''", "codex:" + one.path: "--full-auto",
                                        "claude:" + two.path: "'never closed"]
              && (try? store.assign("relative", options: "x", harness: "claude")) == nil && (try? store.assign(one.path, options: "x", harness: "Not A Name")) == nil
              && (try? store.assign(one.path, options: "a\nb", harness: "claude")) == nil && (try? store.assign(one.path, options: "", harness: "claude")) == nil
              && store.launchOptions().count == 3,
              "Options are kept as typed, for one harness in one folder, and nothing that is not a line for a harness in a folder is kept")
        let told = TerminalApp.snapshot(result, store).filter { $0.hasPrefix("opt\t") }
        check(told == ["opt\t\(one.path)\tclaude\to\t--cross-session", "opt\t\(one.path)\tclaude\th\t--permission-mode", "opt\t\(one.path)\tclaude\th\tplan",
                       "opt\t\(one.path)\tclaude\th\t-p", "opt\t\(one.path)\tclaude\th\ttwo words", "opt\t\(one.path)\tclaude\th\t",
                       "opt\t\(one.path)\tcodex\th\t--full-auto"],
              "The Terminal menu is told each word and where it goes, in order, and nothing of a line that cannot be read")
        try store.assign(two.path, options: nil, harness: "claude")
        try store.assign(one.path, options: nil, harness: "codex")
        try store.assign(one.path, options: nil, harness: "claude")
        check(store.launchOptions().isEmpty, "Taken away, they are gone from the file")

        // MARK: The sheet

        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let running = Shared<String?>(nil), made = Shared<[WorktreePlan]>([]), answer = Shared<String?>(nil), gate = Shared<Bool>(true)
        var services = inert
        services.identify = { _, _, _ in running.get() }
        services.repository = { $0.hasSuffix("/shop") || $0.contains("/shop-worktrees/") ? Repository(branch: "main") : nil }
        services.worktree = { plan in
            made.update { $0.append(plan) }
            while !gate.get() { try? await Task.sleep(for: .milliseconds(10)) }
            if let said = answer.get() { return said }
            try? fm.createDirectory(atPath: plan.project, withIntermediateDirectories: true)
            try? #"echo "RAN:$2:$6"; IFS= read -r line; exit 0"#.write(toFile: plan.project + "/plan", atomically: true, encoding: .utf8)
            return nil
        }
        func window() -> PickerState {
            let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in sample }, fetch: { _, _ in result },
                                    services: services, setup: setup)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            state.catalog = result
            state.reload()
            return state
        }
        func pressed(_ code: UInt16, _ text: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        }
        let first = window()
        check(first.selected?.path == one.path && first.optionsText.isEmpty && first.can(.launchOptions) && first.extras.isEmpty,
              "A project starts as oMLX starts it, and its options can be asked for")
        first.perform(.launchOptions)
        check(first.screen == .options && first.optionsDraft.isEmpty && first.optionsFault == nil
              && first.optionsPreview == "omlx launch claude --model \(large)", "The sheet opens with what the project has, and shows the command line that leads to")
        first.optionsDraft = "--cross-session --permission-mode plan -p 'two words'"
        check(first.optionsAdvice?.hasPrefix("--cross-session lets other Claude Code sessions reach this one.") == true, "and what that line lets out of the Mac")
        check(first.optionsFault == nil && first.optionsPreview == "omlx launch claude --model \(large) --cross-session -- --permission-mode plan -p 'two words'"
              && !first.key(pressed(36, "\r"), focus: .text) && !first.key(pressed(125, "\u{F701}")) && first.terminals.chats.isEmpty && first.screen == .options,
              "What is typed is read at once, and Return and the arrows are the sheet's own: no chat starts behind it")
        first.optionsDraft = "--model other"
        first.saveOptions()
        await first.settled()
        check(first.optionsFault?.hasPrefix("--model cannot be set here.") == true && first.optionsPreview == nil && first.screen == .options
              && store.launchOptions().isEmpty, "A line that cannot be taken is not saved, and the sheet stays to say why")
        first.optionsDraft = "  --cross-session --permission-mode plan\n"
        first.saveOptions()
        await first.settled()
        check(first.screen == .projects && first.optionsText == "--cross-session --permission-mode plan"
              && store.launchOptions() == ["claude:" + one.path: "--cross-session --permission-mode plan"],
              "Saved, the line is the project's for its harness, tidied to one line, and the sheet closes")
        first.pickHarness("codex")
        await first.settled()
        check(first.optionsText.isEmpty, "Another harness for the project has options of its own, and none yet")
        first.pickHarness("claude")
        await first.settled()
        first.select(Project(path: two.path))
        check(first.optionsText.isEmpty, "And another project has none of this one's")
        first.select(Project(path: one.path))
        first.show(.options)
        check(first.optionsDraft == "--cross-session --permission-mode plan", "Opened again, the sheet has the line to change")
        check(first.key(pressed(53, "\u{1B}")) && first.screen == .projects && first.optionsText == "--cross-session --permission-mode plan",
              "Escape closes the sheet and keeps what was saved")
        first.show(.options)
        first.optionsDraft = ""
        first.saveOptions()
        await first.settled()
        check(first.optionsText.isEmpty && store.launchOptions().isEmpty && first.screen == .projects, "An empty line takes the options away")

        // MARK: The chats that were open

        check(KeptChat.named(sample[0].id) && KeptChat.named("ses_4f8a9c_b") && !KeptChat.named("") && !KeptChat.named("--help")
              && !KeptChat.named("a b") && !KeptChat.named("a/b") && !KeptChat.named(String(repeating: "a", count: 101)),
              "A conversation's name is one that can be handed to a harness: letters, digits, hyphens and underscores")
        check(store.restoresChats && store.openChats().isEmpty, "Chats are offered again unless that is switched off, and none is kept yet")
        let many = (0 ..< Store.mostChats + 5).map { KeptChat(folder: one.path, harness: "claude", model: large, session: $0 == 0 ? sample[0].id : nil) }
        try store.keep(chats: many)
        check(store.openChats() == Array(many.prefix(Store.mostChats))
              && (try? store.keep(chats: [KeptChat(folder: "relative", harness: "claude", model: large)])) == nil
              && (try? store.keep(chats: [KeptChat(folder: one.path, harness: "claude", model: large, session: "--resume")])) == nil
              && (try? store.keep(chats: [KeptChat(folder: one.path, harness: "Not A Name", model: large)])) == nil
              && store.openChats().count == Store.mostChats, "Open chats are kept in order, up to a limit, and nothing the launcher could not have written is")
        try #"[{"folder":"relative","harness":"claude","model":"m"},{"folder":"\#(one.path)","harness":"claude","model":"-x"},"#
            .appending(#"{"folder":"\#(one.path)","harness":"claude","model":"m","session":"a b"},{"folder":"\#(two.path)","harness":"pi","model":""}]"#)
            .write(to: store.file(Store.chats), atomically: true, encoding: .utf8)
        check(store.openChats() == [KeptChat(folder: two.path, harness: "pi", model: "")], "An entry that is not sound is passed over")
        try "not json".write(to: store.file(Store.chats), atomically: true, encoding: .utf8)
        check(store.openChats().isEmpty, "A file that cannot be read counts as no chats")
        try store.keep(chats: [])
        check(!fm.fileExists(atPath: store.file(Store.chats).path), "With no chat open there is no file")

        first.restoreChats()
        check(await until { first.chatsRestored } && first.terminals.chats.isEmpty, "A start after which nothing was open lists nothing")
        first.launch("new")
        await first.settled()
        guard let chat = first.terminals.chats.first else { fatalError("FAILED: A chat opens in the window") }
        check(await until { screen(chat).contains("RAN:new:") } && chat.session == nil && !chat.dormant, "A new chat runs, and which conversation it is is not known yet")
        await first.remember()
        await first.settled()
        check(store.openChats() == [KeptChat(folder: one.path, harness: "claude", model: large)], "An open chat is noted in the settings folder as soon as it runs")
        running.set(sample[0].id)
        for _ in 0 ..< 5 { await first.remember() }
        await first.settled()
        check(chat.session == sample[0].id && store.openChats() == [KeptChat(folder: one.path, harness: "claude", model: large, session: sample[0].id)]
              && first.resumes(chat), "Once its harness says which conversation it is, that is noted with it")
        // The conversation changes inside the same process, as after /clear, and the app quits before the next look.
        running.set(sample[1].id)
        first.freeze()
        first.terminals.endAll()
        _ = await until { !first.terminals.busy }
        await first.remember()
        await first.settled()
        check(first.terminals.chats.isEmpty && store.openChats() == [KeptChat(folder: one.path, harness: "claude", model: large, session: sample[1].id)],
              "Quitting notes each chat once more as it is at that moment, and the chats that end with the app stay noted")
        first.thaw()
        check(first.terminals.chats.count == 1 && first.terminals.chats[0].dormant && first.terminals.shown == nil,
              "An app that stays after all lists the chats it ended on its way out")
        first.terminals.endAll()

        let second = window()
        second.restoreChats()
        check(await until { second.terminals.chats.first?.title == sample[1].title }, "At the next start the chat is listed again, under the title its harness keeps for it")
        guard let kept = second.terminals.chats.first else { fatalError("FAILED: A kept chat is listed") }
        check(second.terminals.chats.count == 1 && kept.dormant && kept.over && kept.phase == .ended(nil) && kept.subtitle == sample[1].title
              && kept.outcome == "Open when Shellstar last quit" && kept.status == "Not running" && kept.session == sample[1].id && kept.tool == "claude"
              && kept.model == large && second.terminals.shown == nil && second.terminals.quitQuestion == nil && second.resumes(kept)
              && screen(kept).contains("This chat was open when Shellstar last quit") && kept.process == nil,
              "It is a row with nothing running in it: not shown, not asked about when quitting, and it says what it is")
        await second.remember()
        await second.settled()
        check(store.openChats().count == 1, "A chat from last time that nobody has touched is offered at the start after that as well")
        running.set(nil)
        second.resume(in: kept)
        await second.settled()
        check(second.terminals.chats.count == 1 && second.terminals.chats[0] === kept && !kept.dormant && kept.mode == .resume && kept.session == sample[1].id,
              "Continue starts it in the same row")
        let resumed = await until { screen(kept).contains("RAN:resume:" + sample[1].id) }
        let handed = (try? Data(contentsOf: one.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self).split(separator: "\0").map(String.init) }
        check(resumed && handed == ["--native", "resume", one.path, large, "claude", sample[1].id],
              "and what goes on is the very conversation that was open, not the folder's newest")
        second.requestClose(kept)
        second.confirmClose()
        _ = await until { !second.terminals.busy }
        await second.remember()
        await second.settled()
        check(store.openChats().isEmpty && !fm.fileExists(atPath: store.file(Store.chats).path), "A chat that someone closes is not offered again")

        second.launch("new")
        await second.settled()
        await second.remember()
        await second.settled()
        check(store.openChats().count == 1 && second.restoresChats, "Another chat is noted in its turn")
        second.setRestoresChats(false)
        await second.settled()
        await second.remember()
        await second.settled()
        check(!second.restoresChats && !store.restoresChats && store.openChats().isEmpty && !fm.fileExists(atPath: store.file(Store.chats).path),
              "Switched off, nothing is noted and what was noted is gone")
        second.setRestoresChats(true)
        await second.settled()
        await second.remember()
        await second.settled()
        check(store.restoresChats && store.openChats().count == 1, "Switched on again, what is open now is noted")
        second.terminals.endAll()
        _ = await until { !second.terminals.busy }

        let gone = root.appendingPathComponent("gone").path
        try store.keep(chats: [KeptChat(folder: gone, harness: "claude", model: large, session: sample[0].id),
                               KeptChat(folder: two.path, harness: "claude", model: large),
                               KeptChat(folder: two.path, harness: "codex", model: large, session: sample[2].id)])
        let third = window()
        third.restoreChats()
        check(await until { third.chatsRestored } && third.terminals.chats.map(\.folder) == [two.path, two.path],
              "A kept chat whose folder is gone is not listed")
        let plain = third.terminals.chats[0], other = third.terminals.chats[1]
        check(plain.subtitle == "Claude Code chat" && !third.resumes(plain) && other.tool == "codex" && third.resumes(other) && third.goesOn(plain),
              "Without a known conversation it is only a chat from last time. One of another harness than the project has now goes on in its own")
        third.resume(in: plain)
        await third.settled()
        check(await until { screen(plain).contains("RAN:continue:") } && plain.mode == .continue && !plain.dormant,
              "Continue then goes on with the folder's newest conversation")
        third.terminals.endAll()
        _ = await until { !third.terminals.busy }
        try store.keep(chats: [])

        // MARK: A worktree of its own

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        check(Git.suggestion(Date(timeIntervalSince1970: 1_797_239_700), calendar: calendar) == "chat-1214-0915",
              "A new branch is offered a name from the day and the minute")
        check(["fix-login", "feature/login", "v1.2", "čiščenje", "a_b"].allSatisfy(Git.names)
              && !["", "-x", "a b", "a..b", "a~b", "a^b", "a:b", "a?b", "a*b", "a[b", "a\\b", "/a", "a/", "a//b", ".a", "a/.b", "a.lock", "a.lock/b", "a.", "@",
                   "a@{b", "HEAD", "a\tb", String(repeating: "a", count: 101)].contains(where: Git.names),
              "A branch's name is checked by git's own rules before git is asked")
        check(Git.slug("feature/login") == "feature-login" && Git.slug("fix: a  b") == "fix-a-b" && Git.slug("čiščenje") == "čiščenje"
              && Git.slug("///") == "" && Git.slug(".hidden.") == "hidden" && Git.slug("v1.2_x") == "v1.2_x",
              "The branch's name becomes part of the folder's, with what a folder should not have turned into hyphens")
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func planned(_ path: String, _ branch: String) -> (plan: WorktreePlan?, fault: String) {
            do { return (try Git.plan(for: root.appendingPathComponent(path).path, branch: branch), "") }
            catch { return (nil, (error as? WorktreePlan.Fault)?.text ?? "?") }
        }
        let shop = try project("shop")
        try write("ref: refs/heads/main\n", "shop/.git/HEAD")
        try write("abc\n", "shop/.git/refs/heads/main")
        try write("# pack-refs with: peeled fully-peeled sorted\n0123 refs/heads/packed/one\n4567 refs/tags/v1\n", "shop/.git/packed-refs")
        try fm.createDirectory(at: shop.appendingPathComponent("packages/app"), withIntermediateDirectories: true)
        let base = root.path + "/shop-worktrees/"
        check(planned("shop", "fix-login").plan == WorktreePlan(source: shop.path, folder: base + "shop-fix-login", project: base + "shop-fix-login", branch: "fix-login")
              && planned("shop", "  feature/login ").plan?.folder == base + "shop-feature-login" && planned("shop", "feature/login").plan?.branch == "feature/login",
              "A worktree goes beside the repository, in a folder named after the project and the branch")
        check(planned("shop/packages/app", "x").plan == WorktreePlan(source: shop.path + "/packages/app", folder: base + "shop-x",
                                                                    project: base + "shop-x/packages/app", branch: "x"),
              "A project that is a folder inside its repository is the same folder inside the worktree")
        check(planned("shop", "").fault == "Give the new branch a name." && planned("shop", "a b").fault == "git does not take this as a branch name."
              && planned("shop", "main").fault == "A branch named main is there already." && planned("shop", "packed/one").fault == "A branch named packed/one is there already."
              && planned("shop", "v1").plan != nil && planned("one", "x").fault == "This folder is not in a git repository.",
              "A name git would not take, a branch that is there already and a folder outside a repository are said before anything is made")
        try write("ref: refs/heads/topic\n", "shop/.git/worktrees/tree/HEAD")
        try write("../..\n", "shop/.git/worktrees/tree/commondir")
        try write("abc\n", "shop/.git/refs/heads/topic")
        try write("gitdir: \(shop.path)/.git/worktrees/tree\n", "shop-worktrees/shop-topic/.git")
        try fm.createDirectory(at: root.appendingPathComponent("shop-worktrees/shop-left"), withIntermediateDirectories: true)
        check(planned("shop-worktrees/shop-topic", "next").plan?.folder == base + "shop-next"
              && planned("shop-worktrees/shop-topic", "main").fault == "A branch named main is there already."
              && planned("shop", "topic").fault == "A branch named topic is there already."
              && planned("shop", "left").fault == "\(shortened(base + "shop-left")) is there already.",
              "A project that is a worktree itself gets its sibling beside it, not a nest of its own, and a folder that is there is not written over")
        try write("ref: refs/heads/main\n", "fresh/.git/HEAD")
        try fm.createDirectory(at: root.appendingPathComponent("fresh/.git/refs/heads"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("fresh/.git/objects"), withIntermediateDirectories: true)
        check(planned("fresh", "x").fault == "This repository has no commit yet, and a worktree starts from one." && planned("fresh", "").fault == planned("fresh", "x").fault,
              "A repository that has no commit yet says so, whatever the branch would be called")
        try store.record(shop.path, time: 300, limit: 10)
        try store.assign(shop.path, model: large)
        try store.assign(shop.path, harness: "claude")
        try store.assign(shop.path, options: "--permission-mode plan", harness: "claude")
        let fourth = window()
        fourth.select(Project(path: one.path))
        await fourth.settled()
        check(!fourth.can(.worktreeChat) && fourth.repository == nil, "A project outside a repository is offered no worktree")
        fourth.select(Project(path: shop.path))
        await fourth.settled()
        check(fourth.repository == Repository(branch: "main") && fourth.can(.worktreeChat), "One in a repository is")
        fourth.perform(.worktreeChat)
        check(fourth.place.isNew && fourth.screen == .projects && fourth.branchToCome?.hasPrefix("chat-") == true && fourth.drafts.focus == shop.path
              && !fourth.worktreeBusy && made.get().isEmpty, "New Chat in a New Worktree is the project's page with one to be made, and nothing is made yet")
        fourth.show(.worktree)
        check(fourth.worktreeDraft == fourth.branchToCome && fourth.worktreePlan?.folder == base + "shop-" + fourth.worktreeDraft && fourth.worktreeProblem.isEmpty,
              "The sheet has the branch's name and says where the worktree goes")
        fourth.worktreeDraft = "a b"
        fourth.nameWorktree()
        check(fourth.worktreePlan == nil && fourth.worktreeProblem == "git does not take this as a branch name." && fourth.screen == .worktree,
              "A name that cannot be used is not taken")
        fourth.worktreeDraft = "fix-login"
        fourth.nameWorktree()
        check(fourth.screen == .projects && fourth.branchToCome == "fix-login" && made.get().isEmpty, "One that can holds for the worktree to come")
        fourth.settleDraft()
        answer.set("git: fatal: nope")
        gate.set(false)
        fourth.begin(fourth.draft!)
        check(fourth.worktreeBusy && !fourth.can(.worktreeChat), "While git works no second worktree is asked for")
        fourth.begin(fourth.draft!)
        gate.set(true)
        check(await until { !fourth.worktreeBusy } && made.get().count == 1 && fourth.worktreeFault == "git: fatal: nope"
              && fourth.terminals.chats.isEmpty && fourth.path == shop.path, "What git says when it fails is said on the page, and nothing starts")
        answer.set(nil)
        fourth.begin(fourth.draft!)
        check(await until { fourth.terminals.chats.count == 1 } && fourth.worktreeFault.isEmpty, "When git has made the worktree, a chat opens")
        await fourth.settled()
        let tree = base + "shop-fix-login"
        guard let branched = fourth.terminals.chats.first else { fatalError("FAILED: A chat starts in the worktree") }
        check(made.get().last == WorktreePlan(source: shop.path, folder: tree, project: tree, branch: "fix-login") && branched.folder == tree
              && fourth.path == tree && fourth.screen == .projects && fourth.projects.first?.path == tree
              && store.assignments()[tree] == large && store.harnesses()[tree] == "claude"
              && store.launchOptions()["claude:" + tree] == "--permission-mode plan" && fourth.optionsText == "--permission-mode plan",
              "It runs in the new folder, which is a project of its own from then on with the model, harness and options of the one it came from")
        check(await until { screen(branched).contains("RAN:new:") }, "and it is a new chat")
        // Someone moves on while git is still at work.
        fourth.select(Project(path: shop.path))
        await fourth.settled()
        fourth.perform(.worktreeChat)
        fourth.show(.worktree)
        fourth.worktreeDraft = "later"
        fourth.nameWorktree()
        fourth.settleDraft()
        gate.set(false)
        fourth.begin(fourth.draft!)
        fourth.select(Project(path: one.path))
        gate.set(true)
        check(await until { !fourth.worktreeBusy && fourth.notice == "The worktree shop-later is ready." } && fourth.terminals.chats.count == 1
              && fourth.projects.contains { $0.path == base + "shop-later" } && fourth.path == one.path,
              "A worktree that is ready after its page was left joins the list, and no chat starts behind anyone's back")
        fourth.terminals.endAll()
        _ = await until { !fourth.terminals.busy }

        guard let real = Git.tool() else { return }
        // The real thing, with a git that knows none of the owner's settings.
        let quiet = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                     "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_NAME": "Test",
                     "GIT_COMMITTER_EMAIL": "test@example.invalid"]
        func git(_ folder: URL, _ arguments: String...) -> Bool {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: real)
            task.arguments = ["-C", folder.path, "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=trunk"] + arguments
            task.environment = quiet
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return false }
            task.waitUntilExit()
            return task.terminationStatus == 0
        }
        let depot = root.appendingPathComponent("depot")
        try fm.createDirectory(at: depot.appendingPathComponent("docs"), withIntermediateDirectories: true)
        for name in ["a.txt", "docs/c.txt"] { try "x".write(to: depot.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        guard git(depot, "init", "-q"), git(depot, "add", "."), git(depot, "commit", "-q", "-m", "one") else { fatalError("FAILED: git depot") }
        try "changed".write(to: depot.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let shell = ChatShell(path: "/bin/sh", flags: [])
        let asked = try Git.plan(for: depot.appendingPathComponent("docs").path, branch: "side/quest")
        let said = await Git.addWorktree(asked, tool: real, shell: shell, environment: quiet)
        let side = root.path + "/depot-worktrees/depot-side-quest"
        check(said == nil && asked.folder == side && asked.project == side + "/docs" && Git.repository(asked.project) == Repository(branch: "side/quest")
              && (try? String(contentsOfFile: side + "/a.txt", encoding: .utf8)) == "x" && fm.fileExists(atPath: side + "/docs/c.txt")
              && (try? String(contentsOf: depot.appendingPathComponent("a.txt"), encoding: .utf8)) == "changed" && Git.repository(depot.path) == Repository(branch: "trunk"),
              "git makes the branch and checks the last commit out in the new folder. The project stays on its branch with its uncommitted change")
        let sibling = try? Git.plan(for: asked.project, branch: "next")
        check(sibling?.folder == root.path + "/depot-worktrees/depot-next" && sibling?.project == root.path + "/depot-worktrees/depot-next/docs"
              && (try? Git.plan(for: depot.path, branch: "side/quest")) == nil,
              "From the real worktree the next one goes beside it, and the branch that was just made is known to be there")
        // The worktrees and the branches as the project's page has them, and a branch that the folder changes to.
        let there = await Git.trees(depot.appendingPathComponent("docs").path), real1 = SidebarWorktree.realPath(side)
        check(there.map(\.branch) == ["side/quest"] && there.first?.path == real1 + "/docs", "The project's folder in each of the repository's other worktrees: \(there)")
        let back = await Git.trees(asked.project), outside = await Git.trees(root.path)
        check(back.map(\.branch) == ["trunk"] && outside.isEmpty, "and from a worktree the repository's own folder")
        guard git(depot, "branch", "topic"), git(depot, "branch", "other") else { fatalError("FAILED: git branch") }
        let free = await Git.branches(depot.path)
        check(Set(free) == ["topic", "other"], "The branches it can change to are not its own and not one that a worktree has: \(free)")
        let work = GitWork(tool: real, shell: shell, environment: quiet)
        check(await Git.change(depot.path, to: "topic", work: work) == nil && Git.repository(depot.path)?.branch == "topic"
              && (try? String(contentsOf: depot.appendingPathComponent("a.txt"), encoding: .utf8)) == "changed", "The folder changes its branch, and what is not committed goes along")
        guard git(depot, "commit", "-q", "-am", "two") else { fatalError("FAILED: git commit") }
        try "mine".write(to: depot.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let lost = await Git.change(depot.path, to: "trunk", work: work)
        check(lost == "Changes that are not committed are in the way of trunk. Commit them first." && Git.repository(depot.path)?.branch == "topic"
              && (try? String(contentsOf: depot.appendingPathComponent("a.txt"), encoding: .utf8)) == "mine", "and stays where a change would be lost: \(lost ?? "-")")
        let taken = await Git.change(depot.path, to: "side/quest", work: work), none = await Git.change(depot.path, to: "nowhere", work: work)
        check(taken?.hasPrefix("git: fatal:") == true && none?.hasPrefix("git: fatal:") == true && Git.repository(depot.path)?.branch == "topic", "A branch that a worktree has, or that is not there, is refused in git's words: \(taken ?? "-") \(none ?? "-")")
        guard git(depot, "checkout", "-q", "-f", "trunk") else { fatalError("FAILED: git checkout") }
        try "changed".write(to: depot.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        // Programs that a repository names for git to run. Nobody has said yet that the folder is to be trusted.
        let hooks = depot.appendingPathComponent(".git/hooks"), ran = root.appendingPathComponent("hook-ran")
        try fm.createDirectory(at: hooks, withIntermediateDirectories: true)
        let hook = hooks.appendingPathComponent("post-checkout"), watcher = depot.appendingPathComponent(".git/watcher")
        for file in [hook, watcher] {
            try "#!/bin/sh\necho \"$0\" >> '\(ran.path)'\n".write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        guard git(depot, "config", "core.fsmonitor", watcher.path),
              git(depot, "worktree", "add", "-q", "-b", "plain", root.path + "/depot-worktrees/plain"), fm.fileExists(atPath: ran.path) else {
            fatalError("FAILED: git runs the repository's post-checkout hook when it is asked plainly")
        }
        try fm.removeItem(at: ran)
        let calm = await Git.addWorktree(try Git.plan(for: depot.path, branch: "calm"), tool: real, shell: shell, environment: quiet)
        check(calm == nil && fm.fileExists(atPath: root.path + "/depot-worktrees/depot-calm/a.txt") && !fm.fileExists(atPath: ran.path),
              "A new worktree runs none of the repository's hooks, nor its file watcher: \((try? String(contentsOf: ran, encoding: .utf8)) ?? "none")")
        guard git(depot, "config", "--unset", "core.fsmonitor") else { fatalError("FAILED: git config") }
        try fm.removeItem(at: hook)
        let twice = await Git.addWorktree(WorktreePlan(source: depot.path, folder: root.path + "/depot-worktrees/depot-again", project: "", branch: "trunk"),
                                          tool: real, shell: shell, environment: quiet)
        check(twice?.hasPrefix("git: fatal:") == true && !fm.fileExists(atPath: root.path + "/depot-worktrees/depot-again"),
              "What git refuses is said in git's words, and nothing is left behind")
        let refused = [await Git.addWorktree(asked, tool: real, shell: shell, environment: quiet),
                       await Git.addWorktree(WorktreePlan(source: depot.path, folder: "relative", project: "", branch: "x"), tool: real, shell: shell, environment: quiet),
                       await Git.addWorktree(WorktreePlan(source: depot.path, folder: root.path + "/depot-worktrees/y", project: "", branch: "-x"), tool: real, shell: shell, environment: quiet)]
        let without = await Git.addWorktree(asked, tool: nil, shell: shell, environment: quiet)
        check(refused.allSatisfy { $0 == LauncherError.invalid.rawValue } && without == "git was not found on this Mac.",
              "A folder that is there already, a path that is not whole and a name that reads as an option never reach git, and a Mac without git says so")
    }

    // MARK: The conversations Codex and OpenCode keep

    /// A database as another program would leave it. The connection stays open for as long as the
    /// caller keeps it, as that program's would while it runs.
    static func database(_ url: URL, wal: Bool = false, _ statements: [String]) -> OpaquePointer? {
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { fatalError("FAILED: A database for the checks opens") }
        for statement in (wal ? ["PRAGMA journal_mode=WAL", "PRAGMA wal_autocheckpoint=0"] : []) + statements {
            guard sqlite3_exec(handle, statement, nil, nil, nil) == SQLITE_OK else {
                fatalError("FAILED: \(statement.prefix(80)): \(String(cString: sqlite3_errmsg(handle)))")
            }
        }
        return handle
    }

    static func histories(_ temp: URL, catalog result: Catalog) async throws {
        let root = temp.appendingPathComponent("histories")
        let shop = root.appendingPathComponent("Projects/shop"), notes = root.appendingPathComponent("Projects/notes")
        for folder in [shop, notes] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        guard let real = realpath(shop.path, nil).map({ pointer -> String in defer { free(pointer) }; return String(cString: pointer) }) else {
            fatalError("FAILED: The checks' folder has a real path")
        }
        check(Histories.spellings(shop.path).first == shop.path && Histories.spellings(shop.path).contains(real)
              && Histories.spellings("/nowhere/\u{10D}aj").map { Array($0.unicodeScalars).count } == [12, 13] && Histories.marks(3) == "?1, ?2, ?3",
              "A folder is looked for as it was opened, as the system resolves it, and with its accents composed either way")

        // MARK: Codex

        let codex = root.appendingPathComponent("codex-home"), day = codex.appendingPathComponent("sessions/2026/12/13")
        try fm.createDirectory(at: day, withIntermediateDirectories: true)
        let named = "01a27362-2101-7e63-8f91-e4d91ada16ce", plain = "01a27361-1902-70e1-bcf4-377ac3e8b553"
        let helper = "01a2735e-d4a6-76b3-b987-8b131ea4b2d7", outside = "01a27356-baf4-7b53-93e7-7730e58b69e4"
        let batch = "01a27354-3960-7680-9eab-15bb88378fd1", shelved = "01a27355-660d-78c2-991f-15d9f4b16728"
        let elsewhere = "01a27300-0000-7000-8000-000000000001"
        func rollout(_ id: String, _ lines: [String]) throws -> String {
            let file = day.appendingPathComponent("rollout-2026-12-13T23-09-00-\(id).jsonl")
            try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
            return file.path
        }
        let count = #"{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":4200,"output_tokens":264,"total_tokens":4464},"last_token_usage":{"input_tokens":1444,"cached_input_tokens":544,"output_tokens":44,"total_tokens":1488},"model_context_window":31129}}}"#
        let namedFile = try rollout(named, [
            #"{"timestamp":"2026-12-14T07:09:00.566Z","ordinal":0,"type":"session_meta","payload":{"id":"\#(named)","cwd":"\#(shop.path)","source":"cli"}}"#,
            #"{"type":"turn_context","payload":{"cwd":"\#(shop.path)","model":"old-model","effort":"low"}}"#,
            #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":900}}}}"#,
            #"{"type":"turn_context","payload":{"cwd":"\#(shop.path)","model":"demo-model","effort":"high"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"say \"type\":\"token_count\" please"}]}}"#,
            count,
            // Neither of these is Codex's own count: one is not an event, the other is a record of another kind inside one.
            #"{"type":"token_count","payload":{"info":{"last_token_usage":{"total_tokens":7}}}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete","note":{"type":"token_count"}}}"#,
        ])
        let plainFile = try rollout(plain, [#"{"type":"turn_context","payload":{"model":"other-model"}}"#])
        let helperFile = try rollout(helper, [#"{"type":"turn_context","payload":{"model":"demo-model"}}"#, count])
        let strayFile = root.appendingPathComponent("rollout-2026-12-13T23-09-00-\(outside).jsonl")
        try (count + "\n").write(to: strayFile, atomically: true, encoding: .utf8)
        check(CodexStore.facts(in: URL(fileURLWithPath: namedFile)) == ChatFacts(model: "demo-model", effort: "high", tokens: 1488)
              && CodexStore.facts(in: URL(fileURLWithPath: plainFile)) == ChatFacts(model: "other-model")
              && CodexStore.facts(in: root.appendingPathComponent("gone.jsonl")) == nil,
              "A conversation's file says the model and effort of its newest turn, and what the conversation took of the context window with its newest reply")
        check(CodexStore.id(of: URL(fileURLWithPath: namedFile)) == named && CodexStore.id(of: URL(fileURLWithPath: "/x/rollout-\(named)x.jsonl")) == nil
              && CodexStore.id(of: URL(fileURLWithPath: "/x/\(named).jsonl")) == nil
              && CodexStore.rollout(namedFile, in: codex)?.path == namedFile && CodexStore.rollout(strayFile.path, in: codex) == nil
              && CodexStore.rollout(codex.path + "/sessions/../../x.jsonl", in: codex) == nil && CodexStore.rollout("sessions/x.jsonl", in: codex) == nil
              && CodexStore.rollout(codex.path + "/sessions/a/b.txt", in: codex) == nil,
              "A file is a conversation's when it lies in Codex's own folder and ends with the conversation's id")

        let layout = """
            CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
              source TEXT NOT NULL, cwd TEXT NOT NULL, title TEXT NOT NULL, tokens_used INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0,
              git_branch TEXT, first_user_message TEXT NOT NULL DEFAULT '', model TEXT, updated_at_ms INTEGER, preview TEXT NOT NULL DEFAULT '',
              name TEXT, attached_thread_parent_id TEXT)
            """
        func thread(_ id: String, _ file: String, made: Int, changed: Int, source: String = "cli", folder: URL = shop, title: String,
                    name: String? = nil, model: String? = "demo-model", branch: String? = nil, archived: Int = 0, parent: String? = nil) -> String {
            func quoted(_ text: String?) -> String { text.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" } ?? "NULL" }
            return """
                INSERT INTO threads (id, rollout_path, created_at, updated_at, source, cwd, title, tokens_used, archived, git_branch, first_user_message,
                  model, updated_at_ms, preview, name, attached_thread_parent_id)
                VALUES (\(quoted(id)), \(quoted(file)), \(made), \(changed / 1000), \(quoted(source)), \(quoted(folder.path)), \(quoted(title)), 4464, \(archived),
                  \(quoted(branch)), \(quoted(title)), \(quoted(model)), \(changed), \(quoted(title)), \(quoted(name)), \(quoted(parent)))
                """
        }
        // An older list beside the one in use, and names that only look like one.
        sqlite3_close(database(codex.appendingPathComponent("state_4.sqlite"),
                               [layout, thread(elsewhere, namedFile, made: 1, changed: 1_797_000_000_000, title: "From the older list")]))
        for name in ["state_x.sqlite", "state_12.txt", "state_.sqlite", "thread_history_1.sqlite"] {
            try "".write(to: codex.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        // Codex leaves what it wrote in the write-ahead log, so the list is read through that log.
        let writer = database(codex.appendingPathComponent("state_5.sqlite"), wal: true, [
            layout,
            thread(named, namedFile, made: 1_797_232_140, changed: 1_797_232_165_599, title: "SLOWTURN say hi from the TUI", name: "Greet from fake title", branch: "main"),
            thread(plain, plainFile, made: 1_797_232_072, changed: 1_797_232_073_046, title: "Say   hello\nfrom the TUI", model: nil),
            thread(outside, strayFile.path, made: 1_797_232_090, changed: 1_797_232_100_000, title: "It's kept elsewhere", name: "", model: "two words"),
            thread(helper, helperFile, made: 1_797_232_150, changed: 1_797_232_170_000, title: "A helper's own thread", parent: named),
            thread(batch, namedFile, made: 1_797_231_229, changed: 1_797_232_180_000, source: "exec", title: "Say hello"),
            thread(shelved, namedFile, made: 1_797_231_306, changed: 1_797_232_190_000, title: "Put away", archived: 1),
            thread(elsewhere, namedFile, made: 1_797_231_300, changed: 1_797_232_200_000, folder: notes, title: "In another folder"),
            thread("not-an-id", namedFile, made: 1_797_231_300, changed: 1_797_232_210_000, title: "No id of Codex's"),
        ])
        check(CodexStore.database(in: codex)?.lastPathComponent == "state_5.sqlite" && CodexStore.database(in: root) == nil
              && fm.fileExists(atPath: codex.path + "/state_5.sqlite-wal") && fm.fileExists(atPath: codex.path + "/state_5.sqlite-shm"),
              "Codex's list is the state file with the highest number")
        let found = CodexStore.list(for: shop.path, in: codex)
        check(found.map(\.id) == [named, outside, plain] && found.map(\.title) == ["Greet from fake title", "It's kept elsewhere", "Say hello from the TUI"],
              "Codex's chats in a folder, newest first, under the name Codex gave each or else its first prompt. Not the archived ones, a helper's, `codex exec` runs or another folder's")
        check(found.map(\.model) == ["demo-model", "", "other-model"] && found.map(\.branch) == ["main", "", ""] && found.map(\.tokens) == [1488, 0, 0]
              && found[0].time == Date(timeIntervalSince1970: 1_797_232_165.599),
              "Each with its model, branch and time, and with the size its own file says. A file outside Codex's folder is not read")
        check(CodexStore.list(for: notes.path, in: codex).map(\.title) == ["In another folder"] && CodexStore.list(for: root.path, in: codex).isEmpty
              && CodexStore.list(for: shop.path, in: root).isEmpty, "Another folder has its own, and a folder Codex never ran in has none")
        check(CodexStore.facts(of: named, in: codex) == ChatFacts(model: "demo-model", effort: "high", tokens: 1488)
              && CodexStore.facts(of: outside, in: codex) == nil && CodexStore.facts(of: "x' OR '1'='1", in: codex) == nil
              && CodexStore.facts(of: "01a27300-0000-7000-8000-00000000ffff", in: codex) == nil,
              "One conversation's figures are found by its id, and by nothing that is not one")

        // The process that writes a conversation holds its file open.
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/bin/sh")
        holder.arguments = ["-c", "exec /bin/sleep 60 3>>\"$0\"", namedFile]
        holder.standardInput = FileHandle.nullDevice
        holder.standardOutput = FileHandle.nullDevice
        holder.standardError = FileHandle.nullDevice
        try holder.run()
        defer { if holder.isRunning { holder.terminate() } }
        let name = URL(fileURLWithPath: namedFile).lastPathComponent
        check(await until { ProcessTree.files(of: holder.processIdentifier).contains { $0.hasSuffix("/" + name) } }
              && ProcessTree.files(of: 0).isEmpty && ProcessTree.files(of: 1).isEmpty && ProcessTree.files(of: 99_999_999).isEmpty,
              "The system says which files a process of one's own has open, by name")
        guard let leader = ProcessTree.entry(holder.processIdentifier) else { fatalError("FAILED: The process that holds the file runs") }
        check(CodexStore.session(of: leader, in: codex) == named && CodexStore.session(of: leader, in: root) == nil,
              "So the conversation of a running Codex is the one whose file its process holds open")
        check(CodexStore.session(of: leader, in: codex, files: { _ in ["/etc/hosts", strayFile.path, helperFile, namedFile, plainFile, namedFile] }) == named
              && CodexStore.session(of: leader, in: codex, files: { _ in [plainFile, "/dev/null"] }) == plain
              && CodexStore.session(of: leader, in: codex, files: { _ in [] }) == nil
              && CodexStore.session(of: leader, in: codex, files: { _ in [helperFile, try! rollout(batch, ["{}"])] }) == nil,
              "With several files open it is the newest that someone began in the terminal, and with none of those it is not known")
        holder.terminate()
        holder.waitUntilExit()
        check(CodexStore.session(of: leader, in: codex, files: { _ in [namedFile] }) == nil, "A process that has gone has no conversation")
        // Codex has gone. What it left beside its list is read through all the same.
        sqlite3_close(writer)
        check(CodexStore.list(for: shop.path, in: codex).map(\.id) == [named, outside, plain], "Once Codex has closed its list it reads the same")
        // A list that was tidied up has no log beside it, and is read as it stands.
        var tidy: OpaquePointer?
        guard sqlite3_open(codex.path + "/state_5.sqlite", &tidy) == SQLITE_OK,
              sqlite3_exec(tidy, "PRAGMA wal_checkpoint(TRUNCATE)", nil, nil, nil) == SQLITE_OK else { fatalError("FAILED: The list is tidied up") }
        sqlite3_close(tidy)
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: codex.path + "/state_5.sqlite" + suffix) }
        check(CodexStore.list(for: shop.path, in: codex).map(\.id) == [named, outside, plain] && CodexStore.facts(of: named, in: codex)?.tokens == 1488
              && !fm.fileExists(atPath: codex.path + "/state_5.sqlite-wal") && !fm.fileExists(atPath: codex.path + "/state_5.sqlite-shm"),
              "A list without a log beside it is read as it stands, and nothing is made beside it")

        // An earlier layout has fewer columns, and a later one may lack the ones this needs.
        let early = root.appendingPathComponent("codex-early"), odd = root.appendingPathComponent("codex-odd")
        for folder in [early, odd] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        sqlite3_close(database(early.appendingPathComponent("state_2.sqlite"), [
            "CREATE TABLE threads (id TEXT PRIMARY KEY, cwd TEXT, updated_at INTEGER, title TEXT)",
            "INSERT INTO threads VALUES ('\(named)', '\(shop.path)', 1797232165, 'An early chat'), ('\(plain)', '\(shop.path)', 0, 'Without a time'), ('\(batch)', '\(shop.path)', 5, '')",
        ]))
        sqlite3_close(database(odd.appendingPathComponent("state_9.sqlite"), ["CREATE TABLE threads (id TEXT PRIMARY KEY, folder TEXT, updated_at INTEGER)",
                                                                              "CREATE TABLE other (id TEXT)"]))
        try "not a database".write(to: odd.appendingPathComponent("state_10.sqlite"), atomically: true, encoding: .utf8)
        let earlier = CodexStore.list(for: shop.path, in: early)
        check(earlier == [Chat(id: named, title: "An early chat", time: Date(timeIntervalSince1970: 1_797_232_165))]
              && CodexStore.list(for: shop.path, in: odd).isEmpty && CodexStore.facts(of: named, in: early) == nil && CodexStore.session(of: leader, in: odd) == nil,
              "A list with fewer columns shows less, and one that cannot be read, or is kept another way, shows nothing")

        // MARK: OpenCode

        let data = root.appendingPathComponent("data/opencode")
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        let spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9", child = "ses_d8ca14d09ffeJHlRrKa0Tf3j1x", fresh = "ses_d8ca0710bffejH1pzpShBV58A1"
        let put = "ses_d8ca1a0cdffe2pc3eEG92MUUOE", other = "ses_d8ca4463cffedp0R53MYgTvLNT"
        func reply(_ total: Int, done: Bool = true) -> String {
            let tokens = done ? #"{"total":\#(total),"input":\#(total - 603),"output":37,"reasoning":15,"cache":{"write":15,"read":536}}"#
                              : #"{"input":0,"output":0,"reasoning":0,"cache":{"write":0,"read":0}}"#
            return #"{"role":"assistant","agent":"build","tokens":\#(tokens),"modelID":"demo-model","providerID":"omlx"\#(done ? #","finish":"stop""# : "")}"#
        }
        let asked = #"{"role":"user","agent":"build","model":{"providerID":"omlx","modelID":"demo-model"}}"#
        let book = data.appendingPathComponent("opencode.db")
        let keeper = database(book, wal: true, [
            """
            CREATE TABLE session (id text PRIMARY KEY, project_id text NOT NULL, parent_id text, directory text NOT NULL, title text NOT NULL,
              tokens_input integer DEFAULT 0 NOT NULL, model text, time_created integer NOT NULL, time_updated integer NOT NULL, time_archived integer)
            """,
            "CREATE TABLE message (id text PRIMARY KEY, session_id text NOT NULL, time_created integer NOT NULL, time_updated integer NOT NULL, data text NOT NULL)",
            "CREATE TABLE credential (id text PRIMARY KEY, value text NOT NULL)",
            """
            INSERT INTO session VALUES
              ('\(spoken)', 'global', NULL, '\(shop.path)', 'Greeting  smoke test', 469243800, '{"id":"demo-model","providerID":"omlx","variant":"default"}', 1797231885926, 1797231895477, NULL),
              ('\(child)', 'global', '\(spoken)', '\(shop.path)', 'A helper''s session', 0, NULL, 1797231890000, 1797231899999, NULL),
              ('\(fresh)', 'global', NULL, '\(shop.path)', 'New session - 2026-12-14T07:05:07.562Z', 0, NULL, 1797231800000, 1797231800500, NULL),
              ('\(put)', 'global', NULL, '\(shop.path)', 'Put away', 0, NULL, 1797231700000, 1797231899000, 1797231899500),
              ('\(other)', 'global', NULL, '\(notes.path)', 'In another folder', 0, 'not a record', 1797231720899, 1797231721438, NULL),
              ('ses bad id', 'global', NULL, '\(shop.path)', 'No id of OpenCode''s', 0, NULL, 1797231600000, 1797231898000, NULL)
            """,
            """
            INSERT INTO message VALUES
              ('msg_1', '\(spoken)', 1, 1, '\(asked)'), ('msg_2', '\(spoken)', 2, 2, '\(reply(1056))'), ('msg_3', '\(spoken)', 3, 3, '\(asked)'),
              ('msg_4', '\(spoken)', 4, 4, '\(reply(1136))'), ('msg_5', '\(spoken)', 5, 5, '\(asked)'), ('msg_6', '\(spoken)', 6, 6, '\(reply(0, done: false))'),
              ('msg_7', '\(spoken)', 7, 7, 'not a record'), ('msg_8', '\(other)', 8, 8, '\(reply(4000))')
            """,
        ])
        let kept = OpenCodeStore.list(for: shop.path, at: book)
        check(kept.map(\.id) == [spoken, fresh] && kept.map(\.title) == ["Greeting smoke test", "New session - 2026-12-14T07:05:07.562Z"]
              && kept.map(\.model) == ["demo-model", ""] && kept.map(\.tokens) == [1136, 0] && kept[0].time == Date(timeIntervalSince1970: 1_797_231_895.477)
              && kept[0].branch.isEmpty,
              "OpenCode's chats in a folder, newest first, with the model and the size of the newest reply that was finished. Not the archived ones, a helper's or another folder's")
        check(OpenCodeStore.list(for: notes.path, at: book).map(\.tokens) == [4000] && OpenCodeStore.list(for: root.path, at: book).isEmpty
              && OpenCodeStore.facts(of: spoken, at: book) == ChatFacts(model: "demo-model", tokens: 1136) && OpenCodeStore.facts(of: fresh, at: book) == nil
              && OpenCodeStore.facts(of: "ses_x' OR '1'='1", at: book) == nil,
              "One conversation's figures are found by its id: what its newest reply read and wrote, not what the session has used in all")
        let began: Int64 = 1_797_231_890_000_000
        check(OpenCodeStore.session(in: shop.path, since: began, at: book) == spoken
              && OpenCodeStore.session(in: shop.path, since: began + 7_477_000, at: book) == spoken
              && OpenCodeStore.session(in: shop.path, since: began + 7_500_000, at: book) == nil
              && OpenCodeStore.session(in: notes.path, since: began, at: book) == nil && OpenCodeStore.session(in: shop.path, since: 0, at: book) == nil
              && OpenCodeStore.session(in: shop.path, since: 1_797_231_000_000_000, at: book) == spoken,
              "The conversation of a running OpenCode is the one that changed last in its folder since the chat began. A helper's does not count, nor one put away")
        sqlite3_close(keeper)
        let bare = root.appendingPathComponent("bare.db"), junk = root.appendingPathComponent("junk.db")
        sqlite3_close(database(bare, ["CREATE TABLE session (id text PRIMARY KEY, title text)", "CREATE TABLE message (id text, session_id text)"]))
        try "not a database".write(to: junk, atomically: true, encoding: .utf8)
        check(OpenCodeStore.list(for: shop.path, at: book).map(\.id) == [spoken, fresh]
              && [bare, junk, root.appendingPathComponent("gone.db")].allSatisfy {
                  OpenCodeStore.list(for: shop.path, at: $0).isEmpty && OpenCodeStore.facts(of: spoken, at: $0) == nil
                      && OpenCodeStore.session(in: shop.path, since: began, at: $0) == nil
              } && !fm.fileExists(atPath: root.path + "/gone.db"),
              "A store that is missing, cannot be read or is kept another way shows nothing, and nothing is made in its place")

        // MARK: In the window

        // A third folder, whose project uses Hermes Agent, and Hermes's own record of a chat there.
        let blog = root.appendingPathComponent("Projects/blog"), told = "20261216_101500_a1b2c3"
        try fm.createDirectory(at: blog, withIntermediateDirectories: true)
        let hermesBook = root.appendingPathComponent("hermes.db")
        sqlite3_close(database(hermesBook, [
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT, cwd TEXT, started_at REAL, title TEXT, message_count INTEGER)",
            "INSERT INTO sessions VALUES ('\(told)', 'cli', '\(blog.path)', 1797232300, 'Hello, and does the search work?', 4)",
        ]))
        let store = Store(root.appendingPathComponent("settings"))
        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        for (index, folder) in [blog, notes, shop].enumerated() {
            try #"echo "RAN:$2:$5:$6"; IFS= read -r line; exit 0"#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            try store.record(folder.path, time: 99 + index, limit: 10)
            try store.assign(folder.path, model: large)
        }
        try store.assign(shop.path, harness: "codex")
        try store.assign(notes.path, harness: "opencode")
        try store.assign(blog.path, harness: "hermes")
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let asks = Shared<[String]>([]), places = Shared<[String?]>([])
        var services = inert
        services.history = { tool, path in
            asks.update { $0.append(tool + ":" + URL(fileURLWithPath: path).lastPathComponent) }
            switch tool {
            case "codex": return CodexStore.list(for: path, in: codex)
            case "opencode": return OpenCodeStore.list(for: path, at: book)
            case "hermes": return HermesStore.list(for: path, at: hermesBook)
            default: return []
            }
        }
        services.identify = { _, tool, folder in
            places.update { $0.append(folder.map { URL(fileURLWithPath: $0).lastPathComponent }) }
            return tool == "codex" ? plain : folder == nil ? nil : spoken
        }
        services.figures = { tool, id in tool == "codex" ? CodexStore.facts(of: id, in: codex) : OpenCodeStore.facts(of: id, at: book) }
        let shared = services
        func opened() -> PickerState {
            let made = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") },
                                   chats: { path in asks.update { $0.append("claude:" + URL(fileURLWithPath: path).lastPathComponent) }; return [] },
                                   fetch: { _, _ in result }, services: shared, setup: setup)
            made.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            made.catalog = result
            made.reload()
            made.restoreChats()
            return made
        }
        let window = opened()
        check(await until { window.chatsRestored } && window.selected?.path == shop.path && window.tool == "codex", "A project that uses Codex")
        let listed = await until { window.chats.map(\.key) == ["codex/" + named, "codex/" + outside, "codex/" + plain, "opencode/" + spoken, "opencode/" + fresh] }
        check(listed && Set(asks.get()) == Set(Histories.readable.map { $0 + ":shop" }) && window.enabled(.resume),
              "Its recent chats are those of every harness whose records are read: Codex's from Codex's list, and OpenCode's from OpenCode's, newest first")
        window.perform(.resume)
        check(window.screen == .chats && window.chatOptions.count == 5 && window.highlightedChat == "codex/" + named, "Resume lists them in the window")
        window.chatSearch = "opencode"
        check(window.chatOptions.map(\.id) == [spoken, fresh], "The list's search finds a harness's chats by its name")
        window.chatSearch = ""
        window.resume(window.chats[0])
        await window.settled()
        guard let first = window.terminals.chats.first else { fatalError("FAILED: A Codex chat opens") }
        let handed = await until { screen(first).contains("RAN:resume:codex:" + named) }
        check(handed && first.session == named && first.mode == .resume && window.screen == .projects,
              "A click goes on with that very conversation, which Codex is asked for by its id")
        window.show(first)
        await window.observe()
        check(window.chatFacts[first.id] == ChatFacts(model: "other-model") && places.get().last == "shop"
              && window.status(of: first).first?.text == "other-model",
              "The line under a running Codex chat follows the conversation its process writes, which may be another by now")
        for _ in 0 ..< 5 { await window.remember() }
        await window.settled()
        // Its name is kept with it, as it was given to the chat when it was chosen from the list.
        check(first.session == plain && store.openChats().map { KeptChat(folder: $0.folder, harness: $0.harness, model: $0.model, session: $0.session) }
              == [KeptChat(folder: shop.path, harness: "codex", model: large, session: plain)],
              "and that is the conversation the next start would go on with")
        window.select(Project(path: notes.path))
        check(await until { window.chats.map(\.id) == [elsewhere, other] } && window.tool == "opencode" && asks.get().contains("opencode:notes")
              && window.enabled(.resume) && window.harness.resumes.isEmpty,
              "A project that uses OpenCode lists its chats, so Resume is there though OpenCode has no list to open")
        window.resume(window.chats[1])
        await window.settled()
        guard let second = window.terminals.chats.last, second !== first else { fatalError("FAILED: An OpenCode chat opens") }
        let spokenTo = await until { screen(second).contains("RAN:resume:opencode:" + other) }
        check(spokenTo && second.session == other, "and a click opens that conversation by OpenCode's own id")
        window.show(second)
        await window.observe()
        check(window.chatFacts[second.id] == ChatFacts(model: "demo-model", tokens: 1136) && places.get().last == "notes",
              "The line under the only OpenCode chat in a folder shows the conversation that changes there")
        window.launch("new")
        await window.settled()
        guard let third = window.terminals.chats.last, third !== second else { fatalError("FAILED: A second OpenCode chat opens") }
        _ = await until { screen(third).contains("RAN:new:opencode:") }
        window.show(third)
        await window.observe()
        check(window.chatFacts[third.id] == nil && places.get().last == .some(nil),
              "With two OpenCode chats in one folder nobody can say which conversation is whose, and the line shows only what oMLX measures")
        window.launch("resume", chat: named)
        await window.settled()
        check(window.notice.hasPrefix("OpenCode cannot resume a chat") && window.terminals.chats.count == 3, "An id that is not one of OpenCode's starts nothing")
        window.freeze()
        await window.settled()
        window.terminals.endAll()
        _ = await until { !window.terminals.busy }
        check(store.openChats().map(\.session) == [plain, other, nil] && store.openChats().map(\.harness) == ["codex", "opencode", "opencode"],
              "What was open is kept with the conversation each chat was last known to be")

        // The next start.
        try store.keep(chats: [KeptChat(folder: shop.path, harness: "codex", model: large, session: named),
                               KeptChat(folder: notes.path, harness: "opencode", model: large, session: other)])
        let later = opened()
        let titled = await until { later.terminals.chats.map(\.title) == ["Greet from fake title", "In another folder"] }
        check(titled && later.terminals.chats.allSatisfy { $0.dormant && later.resumes($0) },
              "At the next start each is listed under the title its own harness keeps for it")
        guard let again = later.terminals.chats.first else { fatalError("FAILED: A kept Codex chat is listed") }
        later.resume(in: again)
        await later.settled()
        let went = await until { screen(again).contains("RAN:resume:codex:" + named) }
        check(went && !again.dormant && again.session == named, "and Continue goes on with that very conversation")

        // A chat of another harness than the project's goes on in the harness it ran in, and the project keeps its own.
        let listedThere = await until { later.chats.contains { $0.id == spoken } }
        guard listedThere, let theirs = later.chats.first(where: { $0.id == spoken }) else {
            fatalError("FAILED: OpenCode's chats are listed in a project that uses Codex")
        }
        later.resume(theirs)
        await later.settled()
        guard let crossed = later.terminals.chats.last, crossed !== again else { fatalError("FAILED: An OpenCode chat opens in a project that uses Codex") }
        check(await until { screen(crossed).contains("RAN:resume:opencode:" + spoken) } && crossed.tool == "opencode" && crossed.session == spoken
              && later.tool == "codex" && crossed.subtitle == "Greeting smoke test",
              "An OpenCode chat in a project that uses Codex goes on in OpenCode, by its id, and its row is called what OpenCode calls it")
        // Codex's own Continue takes the folder's newest, so Continue asks it for that.
        check(later.lastChat == nil && later.newestOwnChat?.id == named, "Continue in a project that uses Codex is Codex's own")
        // Hermes Agent's own Continue takes the repository's newest, which may be another folder's. So Continue opens the
        // folder's newest by its id, read from the folder as Continue is pressed: before the list is read too.
        check(Harness.named("hermes").continuesByID && Harness.named("copilot").continuesByID && Harness.named("goose").continuesByID
              && !Harness.named("claude").continuesByID && Harness.named("claude").continuesItself && !Harness.named("hermes").continuesItself
              && !Harness.named("openclaw").continuesByID && !Harness.named("openclaw").continuesItself,
              "Hermes Agent, Copilot CLI and Goose go on with the folder's newest chat by its id. Claude Code with its own Continue")
        let looked = asks.get().filter { $0 == "hermes:blog" }.count
        later.select(Project(path: blog.path))
        check(later.tool == "hermes" && later.lastChat == nil && later.enabled(.continueChat),
              "While the list of a project that uses Hermes Agent is read, Continue is there")
        let open = later.terminals.chats.count
        later.perform(.continueChat)
        check(await until { later.terminals.chats.count == open + 1 }, "A Hermes chat opens")
        guard let continued = later.terminals.chats.last, continued !== crossed else { fatalError("FAILED: A Hermes chat opens") }
        check(await until { screen(continued).contains("RAN:resume:hermes:" + told) } && continued.mode == .resume
              && !screen(continued).contains("RAN:continue") && continued.subtitle == "Hello, and does the search work?"
              && asks.get().filter { $0 == "hermes:blog" }.count > looked,
              "Continue reads the folder's newest Hermes chat then, and asks Hermes for it by its own id, never with Hermes's own --continue")
        check(await until { later.lastChat?.id == told } && later.enabled(.continueChat), "Once the list is read, Continue names that chat")
        later.terminals.endAll()
        _ = await until { !later.terminals.busy }

        // An ended Hermes or Copilot chat whose conversation is not known: Resume goes on with the folder's newest of its
        // harness by its id, and with none it starts nothing. Neither harness's own --continue runs.
        try store.keep(chats: [KeptChat(folder: blog.path, harness: "hermes", model: large), KeptChat(folder: blog.path, harness: "copilot", model: large)])
        let last = opened()
        check(await until { last.chatsRestored && last.terminals.chats.count == 2 }, "The kept chats are listed")
        let hermesRow = last.terminals.chats[0], copilotRow = last.terminals.chats[1]
        check(!last.resumes(hermesRow) && last.goesOn(hermesRow) && !last.resumes(copilotRow) && last.goesOn(copilotRow),
              "Without a known conversation, Resume is still offered under them")
        last.resume(in: hermesRow)
        check(await until { screen(hermesRow).contains("RAN:resume:hermes:" + told) } && !screen(hermesRow).contains("RAN:continue")
              && hermesRow.mode == .resume && hermesRow.session == told,
              "Resume under the ended Hermes chat goes on with the folder's newest Hermes chat by its id")
        last.resume(in: copilotRow)
        check(await until { last.notice == "There is no earlier Copilot CLI chat in this folder to continue." }
              && copilotRow.dormant && !screen(copilotRow).contains("RAN:"),
              "Under the ended Copilot chat, with no Copilot chat in the folder, nothing starts and the window says why")
        last.terminals.endAll()
        _ = await until { !last.terminals.busy }
        try store.keep(chats: [])

        // A list read again for another folder stops between two harnesses: what is left of the one before is not read.
        let gate = DispatchSemaphore(value: 0), slow = Shared<[String]>([]), once = Shared(true)
        var held = inert
        held.history = { tool, path in
            let place = URL(fileURLWithPath: path).lastPathComponent
            slow.update { $0.append(tool + ":" + place) }
            // The first of them waits until the checks let it go.
            if tool == "codex" && place == "shop" && once.get() { once.set(false); gate.wait() }
            return []
        }
        let blocked = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] },
                                  fetch: { _, _ in result }, services: held, setup: setup)
        blocked.catalog = result
        blocked.reload()
        blocked.select(Project(path: shop.path))
        check(await until { slow.get().contains("codex:shop") }, "The list's readers start")
        blocked.select(Project(path: notes.path))
        gate.signal()
        let all = Set(Histories.readable.subtracting(["claude"]).map { $0 + ":notes" })
        let done = await until { all.isSubset(of: Set(slow.get())) }
        try? await Task.sleep(for: .milliseconds(200))
        check(done && !slow.get().contains { $0.hasSuffix(":shop") && $0 != "codex:shop" },
              "The readers that had not begun for the folder before do not run, and every one runs for the folder chosen since")
    }

    // MARK: The other harnesses' records

    /// The records of the harnesses other than Claude Code, Codex and OpenCode, all made up here: each reader finds a
    /// folder's chats, calls them what the harness calls them, and passes over what the harness's own list leaves out.
    static func otherHistories(_ temp: URL) throws {
        let root = temp.appendingPathComponent("other-histories")
        let shop = root.appendingPathComponent("Projects/shop"), notes = root.appendingPathComponent("Projects/notes")
        for folder in [shop, notes] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func write(_ url: URL, _ lines: [String], time: TimeInterval) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: url.path)
        }
        // One record a line, as the harnesses write them: no blanks between a key and its value.
        func json(_ object: [String: Any]) -> String {
            guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
                fatalError("FAILED: A made-up record is written")
            }
            return String(decoding: data, as: UTF8.self)
        }
        let first = "019b2c4e-7a10-7c3e-9a41-5d2f0c8e6b11", second = "019b2a1d-3f22-7b90-8c13-2e7d9a4f0c22"
        let third = "019b2a00-0000-7000-8000-000000000003", fourth = "019b2a00-0000-7000-8000-000000000004"
        let fifth = "019b2a00-0000-7000-8000-000000000005", sixth = "019b2a00-0000-7000-8000-000000000006"

        // MARK: Pi and Oh My Pi

        check(PiStore.pi.folderName("/Users/someone/Sites/x") == "--Users-someone-Sites-x--"
              && PiStore.omp.folderName("/Users/someone/Sites/x", home: "/Users/someone") == "-Sites-x"
              && PiStore.omp.folderName("/Users/someone", home: "/Users/someone") == "-"
              && PiStore.omp.folderName("/opt/x:y", home: "/Users/someone") == "--opt-x-y--"
              && PiStore.omp.folderName("/Users/someoneelse/x", home: "/Users/someone") == "--Users-someoneelse-x--",
              "Pi names a folder's own folder after its whole path, and Oh My Pi after its place in the home folder")
        func header(_ id: String, _ folder: URL, _ extra: [String: Any] = [:]) -> String {
            json(["type": "session", "version": 3, "id": id, "timestamp": "2026-12-16T10:00:00.000Z", "cwd": folder.path].merging(extra) { $1 })
        }
        func said(_ role: String, _ text: String, model: String? = nil, usage: [String: Any]? = nil) -> String {
            var message: [String: Any] = ["role": role, "content": [["type": "text", "text": text]]]
            if let model { message["model"] = model }
            if let usage { message["usage"] = usage }
            return json(["type": "message", "id": "m", "message": message])
        }
        let pi = root.appendingPathComponent("pi/sessions"), piShop = pi.appendingPathComponent(PiStore.pi.folderName(shop.path))
        try write(piShop.appendingPathComponent("2026-12-16T10-00-00-000Z_\(first).jsonl"), [
            header(first, shop),
            said("user", "Can someone look at the   search page?"),
            said("assistant", "Yes.", model: "demo-model", usage: ["input": 1000, "output": 200, "cacheRead": 300, "cacheWrite": 0]),
            json(["type": "session_info", "name": "Plan the hotel search page"]),
        ], time: 1_797_400_000)
        try write(piShop.appendingPathComponent("2026-12-15T10-00-00-000Z_\(second).jsonl"), [
            header(second, shop),
            json(["type": "session_info", "name": "An old name"]),
            said("user", "Rename the booking fields"),
            // An empty name takes the name away again.
            json(["type": "session_info", "name": ""]),
        ], time: 1_797_300_000)
        try write(piShop.appendingPathComponent("2026-12-14T10-00-00-000Z_\(third).jsonl"), [header(third, shop)], time: 1_797_350_000)
        try write(piShop.appendingPathComponent("2026-12-14T11-00-00-000Z_\(fourth).jsonl"), [header(fourth, notes), said("user", "Elsewhere")],
                  time: 1_797_360_000)
        try write(piShop.appendingPathComponent("2026-12-14T12-00-00-000Z_\(first)/\(fifth).jsonl"), [header(fifth, shop), said("user", "A helper")],
                  time: 1_797_370_000)
        try write(piShop.appendingPathComponent("not-an-id.jsonl"), [header("not-an-id", shop), said("user", "No id")], time: 1_797_380_000)
        let pis = PiStore.pi.list(for: shop.path, in: pi)
        check(pis.map(\.id) == [first, second] && pis.map(\.title) == ["Plan the hotel search page", "Rename the booking fields"]
              && pis[0].model == "demo-model" && pis[0].tokens == 1500 && pis[0].time == Date(timeIntervalSince1970: 1_797_400_000)
              && pis[1].model.isEmpty && pis[1].tokens == 0,
              "Pi's chats in a folder, newest first, under the name each was given or else its first prompt, with the newest reply's model and size")
        check(PiStore.pi.list(for: notes.path, in: pi).isEmpty && PiStore.pi.list(for: shop.path, in: root).isEmpty
              && PiStore.pi.list(for: shop.path, in: pi).map(\.id) == [first, second],
              "Not an empty one, a helper's, one begun in another folder or one without an id. A folder Pi never ran in has none, and a second look reads the same")

        // A long conversation: its name is looked for in the last 4 MiB of its file, then in the first 2 MiB, never in all
        // of it, as a file without one would be searched whole for every list.
        let big = root.appendingPathComponent("Projects/big")
        try fm.createDirectory(at: big, withIntermediateDirectories: true)
        let piBig = pi.appendingPathComponent(PiStore.pi.folderName(big.path))
        let pad = json(["type": "custom", "pad": String(repeating: "x", count: 1 << 20)])
        func padding(_ megabytes: Int) -> [String] { Array(repeating: pad, count: megabytes) }
        let late = "019b2a00-0000-7000-8000-000000000011", early = "019b2a00-0000-7000-8000-000000000012"
        let middle = "019b2a00-0000-7000-8000-000000000013"
        try write(piBig.appendingPathComponent("2026-12-16T10-00-00-000Z_\(late).jsonl"),
                  [header(late, big), said("user", "First words")] + padding(7) + [json(["type": "session_info", "name": "Named at the end"])],
                  time: 1_797_400_000)
        try write(piBig.appendingPathComponent("2026-12-16T09-00-00-000Z_\(early).jsonl"),
                  [header(early, big), said("user", "First words"), json(["type": "session_info", "name": "Named at the start"])] + padding(7),
                  time: 1_797_390_000)
        try write(piBig.appendingPathComponent("2026-12-16T08-00-00-000Z_\(middle).jsonl"),
                  [header(middle, big), said("user", "Only its first words")] + padding(3)
                  + [json(["type": "session_info", "name": "Named in the middle"])] + padding(5), time: 1_797_380_000)
        check(PiStore.pi.list(for: big.path, in: pi).map(\.title) == ["Named at the end", "Named at the start", "Only its first words"],
              "In a long Pi conversation the name is found near its end or its start. One only in the middle is not looked for")
        check(Histories.before(10 ..< 20, within: 0 ..< 5) == 0 ..< 5 && Histories.before(3 ..< 20, within: 0 ..< 5) == 0 ..< 3
              && Histories.before(0 ..< 20, within: 0 ..< 5).isEmpty,
              "The start is read only as far as the end part has not read it already")

        // Where Pi and Oh My Pi keep them.
        let user = "/Users/someone"
        check(PiStore.pi.root(environment: [:], home: user).path == user + "/.pi/agent/sessions"
              && PiStore.omp.root(environment: [:], home: user).path == user + "/.omp/agent/sessions"
              && PiStore.pi.root(environment: ["PI_CODING_AGENT_DIR": "/elsewhere/agent"], home: user).path == "/elsewhere/agent/sessions"
              && PiStore.pi.root(environment: ["PI_CODING_AGENT_DIR": ""], home: user).path == user + "/.pi/agent/sessions",
              "Pi's sessions are in ~/.pi/agent, or in the folder PI_CODING_AGENT_DIR names")
        check(PiStore.omp.root(environment: ["PI_CONFIG_DIR": ".omp-work"], home: user).path == user + "/.omp-work/agent/sessions"
              && PiStore.pi.root(environment: ["PI_CONFIG_DIR": ".omp-work"], home: user).path == user + "/.pi/agent/sessions"
              && PiStore.omp.root(environment: ["PI_CODING_AGENT_DIR": "/elsewhere/agent", "PI_CONFIG_DIR": ".omp-work"], home: user).path
                  == "/elsewhere/agent/sessions",
              "Oh My Pi's are in ~/.omp/agent, in the folder of the home folder PI_CONFIG_DIR names, or where PI_CODING_AGENT_DIR says, as Oh My Pi reads both. Pi reads only its own")

        let omp = root.appendingPathComponent("omp/sessions"), ompShop = omp.appendingPathComponent(PiStore.omp.folderName(shop.path, home: root.path))
        try write(ompShop.appendingPathComponent("2026-12-16T09-00-00-000Z_\(first).jsonl"), [
            json(["type": "title", "v": 1, "title": "Draft the release notes", "pad": String(repeating: " ", count: 40)]),
            header(first, shop, ["title": "An older title"]), said("user", "Write the notes"),
        ], time: 1_797_390_000)
        try write(ompShop.appendingPathComponent("2026-12-16T08-00-00-000Z_\(second).jsonl"), [
            header(second, shop, ["origin": "chrome"]), said("user", "From the browser"),
        ], time: 1_797_395_000)
        try write(ompShop.appendingPathComponent("2026-12-16T07-00-00-000Z_\(third).jsonl"), [header(third, shop), said("user", "A plain prompt")],
                  time: 1_797_380_000)
        let omps = PiStore.omp.list(for: shop.path, in: omp, home: root.path)
        check(ompShop.lastPathComponent == "-Projects-shop" && omps.map(\.id) == [first, third] && omps.map(\.title) == ["Draft the release notes", "A plain prompt"],
              "Oh My Pi's, under the title at the head of each file. Not one that another program began")

        // MARK: Qwen Code

        let qwen = root.appendingPathComponent("qwen"), chats = qwen.appendingPathComponent("projects/\(Sessions.folderName(shop.path))/chats")
        func record(_ type: String, _ fields: [String: Any], folder: URL = shop) -> String {
            json(["type": type, "cwd": folder.path, "timestamp": "2026-12-16T10:00:00.000Z", "uuid": "u"].merging(fields) { $1 })
        }
        func prompt(_ text: String, folder: URL = shop) -> String {
            record("user", ["message": ["role": "user", "parts": [["text": text]]]], folder: folder)
        }
        try write(chats.appendingPathComponent(first + ".jsonl"), [
            prompt("Speed up the image pipeline"),
            record("assistant", ["model": "demo-model", "message": ["role": "model", "parts": [["text": "Sure."]]]]),
        ], time: 1_797_400_000)
        try write(chats.appendingPathComponent(second + ".jsonl"), [
            prompt("Make the checks quicker"),
            record("system", ["subtype": "custom_title", "systemPayload": ["customTitle": "An old title"]]),
            record("system", ["subtype": "custom_title", "systemPayload": ["customTitle": "Quicker checks"]]),
        ], time: 1_797_390_000)
        try write(chats.appendingPathComponent(third + ".jsonl"), [
            record("system", ["subtype": "session_source", "systemPayload": ["sourceType": "agent-host"]]), prompt("From a host"),
        ], time: 1_797_395_000)
        try write(chats.appendingPathComponent(fourth + ".jsonl"), [prompt("A plain prompt")], time: 1_797_380_000)
        try write(chats.appendingPathComponent(fourth + ".title.json"), [json(["version": 1, "displayName": "Named beside it"])], time: 1_797_380_000)
        try write(chats.appendingPathComponent(first + "-agent-tester.jsonl"), [prompt("A helper")], time: 1_797_410_000)
        try write(chats.appendingPathComponent("archive/" + fifth + ".jsonl"), [prompt("Put away")], time: 1_797_410_000)
        try write(chats.appendingPathComponent(sixth + ".jsonl"), [prompt("Elsewhere", folder: notes)], time: 1_797_410_000)
        let qwenBig = qwen.appendingPathComponent("projects/\(Sessions.folderName(big.path))/chats")
        func titled(_ title: String) -> String {
            record("system", ["subtype": "custom_title", "systemPayload": ["customTitle": title]], folder: big)
        }
        try write(qwenBig.appendingPathComponent(late + ".jsonl"), [prompt("First words", folder: big)] + padding(7) + [titled("Titled at the end")],
                  time: 1_797_400_000)
        try write(qwenBig.appendingPathComponent(early + ".jsonl"), [prompt("First words", folder: big), titled("Titled at the start")] + padding(7),
                  time: 1_797_390_000)
        try write(qwenBig.appendingPathComponent(middle + ".jsonl"),
                  [prompt("Only its first words", folder: big)] + padding(3) + [titled("Titled in the middle")] + padding(5), time: 1_797_380_000)
        check(QwenStore.list(for: big.path, in: qwen).map(\.title) == ["Titled at the end", "Titled at the start", "Only its first words"],
              "In a long Qwen Code conversation the title is found near its end or its start, and not looked for in all of it")
        let qwens = QwenStore.list(for: shop.path, in: qwen)
        check(qwens.map(\.id) == [first, second, fourth] && qwens.map(\.title) == ["Speed up the image pipeline", "Quicker checks", "Named beside it"]
              && qwens[0].model == "demo-model" && QwenStore.list(for: notes.path, in: qwen).isEmpty,
              "Qwen Code's chats in a folder, under the newest title each was given. Not an agent host's, a helper's, a put-away one or another folder's")

        // MARK: Copilot CLI

        let copilot = root.appendingPathComponent("copilot/session-state")
        func workspace(_ id: String, _ lines: [String], events: [String], time: TimeInterval, detached: Bool = false) throws {
            let folder = copilot.appendingPathComponent(id)
            try write(folder.appendingPathComponent("workspace.yaml"), lines, time: time)
            if !events.isEmpty { try write(folder.appendingPathComponent("events.jsonl"), events, time: time) }
            if detached { try write(folder.appendingPathComponent(".detached"), [""], time: time) }
        }
        let start = json(["type": "session.start", "data": ["sessionId": "s", "context": ["cwd": shop.path]]])
        func asked(_ text: String) -> String { json(["type": "user.message", "data": ["content": text]]) }
        try workspace(first, ["id: \(first)", "cwd: \(shop.path)", "branch: main", "name: \"Fix the login redirect loop\"", "user_named: true",
                              "created_at: 2026-12-16T10:00:00.000Z"], events: [start, asked("Please fix it")], time: 1_797_400_000)
        try workspace(second, ["id: \(second)", "cwd: '\(shop.path)'", "summary_count: 0"],
                      events: [start, asked("Why does someone's cart empty?<reminder>Be brief</reminder>")], time: 1_797_390_000)
        try workspace(third, ["id: \(third)", "cwd: \(shop.path)", "name: Detached"], events: [start, asked("A background job")],
                      time: 1_797_395_000, detached: true)
        try workspace(fourth, ["id: \(fourth)", "cwd: \(notes.path)", "name: Elsewhere"], events: [], time: 1_797_396_000)
        try workspace(fifth, ["id: \(fifth)", "cwd: \(shop.path)"], events: [start], time: 1_797_397_000)
        try workspace(sixth, ["id: \(sixth)", "name: |", "  Two lines", "  of a name"], events: [start, asked("Something")], time: 1_797_380_000)
        try workspace("not-an-id", ["cwd: \(shop.path)", "name: No id"], events: [start], time: 1_797_398_000)
        let copilots = CopilotStore.list(for: shop.path, in: copilot)
        check(copilots.map(\.id) == [first, second, sixth] && copilots.map(\.title) == ["Fix the login redirect loop", "Why does someone's cart empty?", "Two lines of a name"]
              && copilots[0].branch == "main" && CopilotStore.list(for: notes.path, in: copilot).map(\.id) == [fourth],
              "Copilot CLI's chats in a folder, under their name or else the first prompt without what Copilot added to it. Not a background agent's or an empty one")
        check(CopilotStore.yaml("a: 'It''s'\nb: \"say \\\"hi\\\"\"\nc: ~\n  d: nested\n# e: a note\nf: null\ng: plain text\n")
              == ["a": "It's", "b": "say \"hi\"", "g": "plain text"], "Copilot's workspace file is read as the plain map it is")

        // MARK: Mistral Vibe

        let vibe = root.appendingPathComponent("vibe/logs/session")
        func meta(_ id: String, _ fields: [String: Any], current: Bool = true, time: TimeInterval = 1_797_000_000) throws {
            let folder = vibe.appendingPathComponent("unified/" + id)
            try write(folder.appendingPathComponent("meta.json"), [json(["session_id": id].merging(fields) { $1 })], time: time)
            if current { try write(folder.appendingPathComponent("CURRENT"), ["journal/0001"], time: time) }
        }
        try meta(first, ["title": "Hello, and does the search work?", "start_time": "2026-12-16T10:00:00.123456+00:00",
                         "end_time": "2026-12-16T10:30:00.123456+00:00", "environment": ["working_directory": shop.path], "origin_directory": shop.path])
        // Moved to another folder since it began: Vibe offers it in both.
        try meta(second, ["title": NSNull(), "first_prompt_preview": "Draft the release notes", "end_time": "2026-12-15T09:00:00+00:00",
                          "environment": ["working_directory": notes.path], "origin_directory": shop.path])
        try meta(third, ["title": "Put away", "archived_at": "2026-12-16T11:00:00+00:00", "environment": ["working_directory": shop.path]])
        try meta(fourth, ["title": "Never saved", "environment": ["working_directory": shop.path]], current: false)
        try meta("child-0123456789abcdef01234567", ["title": "A helper", "environment": ["working_directory": shop.path]])
        try meta(fifth, ["title": "Without a time", "environment": ["working_directory": shop.path]], time: 1_797_000_000)
        let vibes = VibeStore.list(for: shop.path, in: vibe)
        check(vibes.map(\.id) == [first, second, fifth] && vibes.map(\.title) == ["Hello, and does the search work?", "Draft the release notes", "Without a time"]
              && abs(vibes[0].time.timeIntervalSince1970 - 1_797_417_000.123) < 0.01 && vibes[1].time == Date(timeIntervalSince1970: 1_797_325_200)
              && vibes[2].time == Date(timeIntervalSince1970: 1_797_000_000) && VibeStore.list(for: notes.path, in: vibe).map(\.id) == [second],
              "Mistral Vibe's chats in a folder, by the time each was last at work. Not a put-away one, one never saved or a helper's")

        // MARK: Hermes Agent

        let hermes = root.appendingPathComponent("hermes/state.db")
        try fm.createDirectory(at: hermes.deletingLastPathComponent(), withIntermediateDirectories: true)
        sqlite3_close(database(hermes, [
            """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT NOT NULL, model TEXT, parent_session_id TEXT, started_at REAL NOT NULL,
              ended_at REAL, end_reason TEXT, message_count INTEGER DEFAULT 0, cwd TEXT, git_branch TEXT, title TEXT, last_activity_at REAL,
              archived INTEGER DEFAULT 0, hidden INTEGER DEFAULT 0)
            """,
            "CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT NOT NULL, content TEXT, timestamp REAL NOT NULL)",
            """
            INSERT INTO sessions VALUES
              ('20261216_101500_a1b2c3', 'cli', 'demo-model', NULL, 1797400000, 1797401000, 'compression', 12, '\(shop.path)', 'main',
               'Hello, and does the search work?', 1797401000, 0, 0),
              ('20261216_111500_d4e5f6', 'cli', 'demo-model', '20261216_101500_a1b2c3', 1797401000, NULL, NULL, 4, '\(shop.path)', 'main', NULL, 1797405000, 0, 0),
              ('20261214_183000_abcdef', 'tui', NULL, NULL, 1797300000, 1797301000, 'user_exit', 2, '\(shop.path)', NULL, NULL, NULL, 0, 0),
              ('20261214_190000_aaaaaa', 'telegram', NULL, NULL, 1797302000, NULL, NULL, 2, '\(shop.path)', NULL, 'From a chat app', 1797302000, 0, 0),
              ('20261214_191000_bbbbbb', 'cli', NULL, NULL, 1797303000, NULL, NULL, 2, '\(shop.path)', NULL, 'Put away', 1797303000, 1, 0),
              ('20261214_192000_cccccc', 'cli', NULL, NULL, 1797304000, NULL, NULL, 0, '\(shop.path)', NULL, 'Nothing said', 1797304000, 0, 0),
              ('20261214_193000_dddddd', 'cli', NULL, NULL, 1797305000, NULL, NULL, 2, '\(notes.path)', NULL, 'In another folder', 1797305000, 0, 0),
              ('20261214_194000_eeeeee', 'cli', NULL, '20261214_183000_abcdef', 1797306000, NULL, NULL, 2, '\(shop.path)', NULL, 'A branch', 1797306000, 0, 0),
              ('cron_0123456789ab_20261214_195000', 'cli', NULL, NULL, 1797307000, NULL, NULL, 2, '\(shop.path)', NULL, 'Not a terminal one', 1797307000, 0, 0)
            """,
            """
            INSERT INTO messages (session_id, role, content, timestamp) VALUES
              ('20261214_183000_abcdef', 'user', 'Draft   the release notes', 1797300001), ('20261214_183000_abcdef', 'assistant', 'Done.', 1797300002)
            """,
        ]))
        let told = HermesStore.list(for: shop.path, at: hermes)
        check(told.map(\.id) == ["20261216_101500_a1b2c3", "20261214_183000_abcdef"] && told.map(\.title) == ["Hello, and does the search work?", "Draft the release notes"]
              && told[0].time == Date(timeIntervalSince1970: 1_797_405_000) && told[0].model == "demo-model" && told[0].branch == "main"
              && told[1].time == Date(timeIntervalSince1970: 1_797_301_000) && HermesStore.list(for: notes.path, at: hermes).map(\.title) == ["In another folder"],
              "Hermes Agent's chats begun in a terminal in a folder. One that went on after it was compacted is listed once, with the time of its newest part")
        check(HermesStore.list(for: shop.path, at: root.appendingPathComponent("gone.db")).isEmpty && !fm.fileExists(atPath: root.path + "/gone.db"),
              "Not a chat app's, a put-away one, an empty one, a branch or a scheduled job's. Without the database there are none, and none is made")
        // What a compacted conversation's subagent, branch, reset and tool wrote is not its own: not its time, and not a
        // reason to list one in which nothing was said.
        let forked = root.appendingPathComponent("hermes/forked.db")
        func session(_ digit: Int) -> String { "20261216_10150\(digit)_a1b2c3" }
        sqlite3_close(database(forked, [
            """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, source TEXT NOT NULL, parent_session_id TEXT, started_at REAL NOT NULL, end_reason TEXT,
              message_count INTEGER DEFAULT 0, cwd TEXT, title TEXT, last_activity_at REAL, model_config TEXT)
            """,
            """
            INSERT INTO sessions VALUES
              ('\(session(1))', 'cli', NULL, 1797400000, 'compression', 12, '\(shop.path)', 'Compacted', 1797401000, NULL),
              ('\(session(2))', 'cli', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797402000, '{"model":"demo-model"}'),
              ('\(session(3))', 'subagent', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797403000, '{"_delegate_from":"\(session(1))"}'),
              ('\(session(4))', 'cli', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797404000, '{"_branched_from":"\(session(1))"}'),
              ('\(session(5))', 'cli', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797405000, '{"_reset_from":"\(session(1))"}'),
              ('\(session(6))', 'tool', '\(session(1))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797406000, 'not json'),
              ('\(session(7))', 'cli', NULL, 1797400000, 'compression', 0, '\(shop.path)', 'Nothing said', 1797400000, NULL),
              ('\(session(8))', 'cli', '\(session(7))', 1797401000, NULL, 4, '\(shop.path)', NULL, 1797407000, '{"_branched_from":"\(session(7))"}')
            """,
        ]))
        let whole = HermesStore.list(for: shop.path, at: forked)
        check(whole.map(\.title) == ["Compacted"] && whole.first?.time == Date(timeIntervalSince1970: 1_797_402_000),
              "A compacted Hermes chat's time is its own newest part's, not a subagent's, a branch's, a reset's or a tool's: \(whole.map { "\($0.title) \($0.time.timeIntervalSince1970)" })")
        // The list reads the database of the home the browser's skill goes to: HERMES_HOME, else ~/.hermes, or there the
        // profile active_profile names.
        let person = root.appendingPathComponent("person"), standard = person.appendingPathComponent(".hermes")
        try fm.createDirectory(at: standard.appendingPathComponent("profiles/work"), withIntermediateDirectories: true)
        func stateDB(_ environment: [String: String]) -> String {
            HermesStore.database(home: HermesBrowser.home(environment: environment, user: person.path)).path
        }
        check(stateDB([:]) == standard.path + "/state.db" && stateDB(["HERMES_HOME": hermes.deletingLastPathComponent().path]) == hermes.path,
              "Hermes's chats are read from ~/.hermes/state.db, or from the home HERMES_HOME names")
        try Data("work\n".utf8).write(to: standard.appendingPathComponent("active_profile"))
        let active = HermesBrowser.home(environment: [:], user: person.path)
        check(active == standard.path + "/profiles/work" && stateDB([:]) == active + "/state.db"
              && HermesBrowser.skillFolder(home: active).hasPrefix(active + "/skills/"),
              "With a profile made the active one, from that profile's own database, the home the skill goes to")
        check(HermesStore.database == HermesStore.database(home: HermesBrowser.current)
              && HermesBrowser.current == HermesBrowser.home(environment: ProcessInfo.processInfo.environment, user: NSHomeDirectory()),
              "The app reads both from one place")

        // MARK: Goose

        let goose = root.appendingPathComponent("goose/sessions.db")
        try fm.createDirectory(at: goose.deletingLastPathComponent(), withIntermediateDirectories: true)
        sqlite3_close(database(goose, [
            """
            CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', user_set_name BOOLEAN DEFAULT FALSE,
              session_type TEXT NOT NULL DEFAULT 'user', working_dir TEXT NOT NULL, created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
              updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP, archived_at TIMESTAMP)
            """,
            """
            CREATE TABLE messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, role TEXT NOT NULL, content_json TEXT NOT NULL,
              created_timestamp INTEGER NOT NULL)
            """,
            """
            INSERT INTO sessions (id, name, user_set_name, session_type, working_dir, updated_at, archived_at) VALUES
              ('20261216_1', 'CLI Session', 0, 'user', '\(shop.path)', '2026-12-16 10:00:00', NULL),
              ('20261216_2', 'Release checklist', 0, 'user', '\(shop.path)', '2026-12-16 09:00:00', NULL),
              ('20261216_3', 'A helper', 0, 'sub_agent', '\(shop.path)', '2026-12-16 11:00:00', NULL),
              ('20261216_4', 'Put away', 1, 'user', '\(shop.path)', '2026-12-16 11:00:00', '2026-12-16 12:00:00'),
              ('20261216_5', 'Nothing said', 1, 'user', '\(shop.path)', '2026-12-16 11:00:00', NULL),
              ('20261216_6', 'Elsewhere', 1, 'user', '\(notes.path)', '2026-12-16 11:00:00', NULL),
              ('my-own-name', 'Named by someone', 1, 'user', '\(shop.path)', '2026-12-16 11:00:00', NULL),
              ('20261215_1', 'CLI Session', 1, 'user', '\(shop.path)', '2026-12-15 08:00:00', NULL)
            """,
            """
            INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES
              ('20261216_1', 'user', '[{"type":"text","text":"Speed up the build"}]', 1797400000),
              ('20261216_1', 'assistant', '[{"type":"text","text":"Done."}]', 1797400100),
              ('20261216_2', 'user', '[{"type":"text","text":"What is left?"}]', 1797390000000),
              ('20261216_3', 'user', '[]', 1797410000), ('20261216_4', 'user', '[]', 1797410000),
              ('20261216_6', 'user', '[]', 1797410000), ('my-own-name', 'user', '[]', 1797410000),
              ('20261215_1', 'user', '[{"type":"text","text":"Kept its first name"}]', 1797310000)
            """,
        ]))
        let geese = GooseStore.list(for: shop.path, at: goose)
        check(geese.map(\.id) == ["20261216_1", "20261216_2", "20261215_1"] && geese.map(\.title) == ["Speed up the build", "Release checklist", "CLI Session"]
              && geese[0].time == Date(timeIntervalSince1970: 1_797_400_100) && geese[1].time == Date(timeIntervalSince1970: 1_797_390_000),
              "Goose's chats in a folder, by their newest message, under the name Goose or someone gave them, or else the first prompt")
        check(GooseStore.list(for: notes.path, at: goose).map(\.id) == ["20261216_6"] && GooseStore.list(for: shop.path, at: hermes).isEmpty,
              "Not a helper's, a put-away one, one where nothing was said, or one whose id Goose would not take. A database of another kind shows nothing")
        // Goose keeps the extensions a conversation began with (as 1.63 writes them), and does not start with another of the same name.
        let keeping = root.appendingPathComponent("goose/keeping.db"), socket = "/S/browser.sock"
        func kept(_ program: String) -> String {
            #"{"enabled_extensions.v0":{"extensions":[{"type":"platform","name":"developer"},{"type":"stdio","name":"shellstar-browser","cmd":""# + program
                + #"","args":["--mcp","--socket","/S/browser.sock"],"envs":{},"timeout":300}]}}"#
        }
        sqlite3_close(database(keeping, [
            "CREATE TABLE sessions (id TEXT PRIMARY KEY, extension_data TEXT DEFAULT '{}')",
            "INSERT INTO sessions VALUES ('20261222_1', '\(kept("/A/shellstar-browser"))'), ('20261222_2', '\(kept("/Old/shellstar-browser"))'), ('20261222_3', '{}'), ('20261222_4', 'x')",
        ]))
        let ours = ["--with-extension", "shellstar-browser:'/A/shellstar-browser' '--mcp' '--socket' '/S/browser.sock'"]
        func words(_ words: [String], at url: URL = keeping) -> [String] {
            Recipe.gooseWords(words, environment: [BrowserWire.helperVariable: "/A/shellstar-browser", BrowserWire.socketVariable: socket], sessions: url)
        }
        let again = ["--resume", "--session-id"]
        check(words(again + ["20261222_1"] + ours + ["--debug"]) == again + ["20261222_1", "--debug"],
              "A Goose conversation that has the chat's browser already is not given it again")
        check(words(again + ["20261222_2"] + ours) == again + ["20261222_2", "--with-extension", "shellstar_browser" + ours[1].dropFirst(17)],
              "One that keeps it from another place gets this chat's by the browser's other name")
        check(["20261222_3", "20261222_4", "20261222_9"].allSatisfy { words(again + [$0] + ours) == again + [$0] + ours } && words(ours) == ours
              && words(again + ["20261222_1"]) == again + ["20261222_1"] && words(again + ["20261222_1"] + ours, at: goose) == again + ["20261222_1"] + ours
              && words(again + ["20261222_1", "--with-extension", "theirs:npx x"]) == again + ["20261222_1", "--with-extension", "theirs:npx x"],
              "A new one, one without it, and another extension keep their words")
        check(Histories.moment("2026-12-16 10:00:00") == Date(timeIntervalSince1970: 1_797_415_200) && Histories.moment("2026-12-16T10:00:00Z") == Histories.moment("2026-12-16 10:00:00")
              && Histories.moment("2026-12-16T10:00:00.500+00:00")?.timeIntervalSince1970 == 1_797_415_200.5 && Histories.moment("soon") == nil && Histories.moment(nil) == nil,
              "Times written as text are read in the ways the harnesses write them")
    }

    // MARK: Saves that land late

    /// A save lands a moment after it was asked for: within a millisecond as a rule, up to two seconds while
    /// the Terminal menu's helper holds the lock. Whatever was pressed in between has to stand.
    /// Harnesses: what is known of each, which ones oMLX finds, and the one a project uses.
    static func harnesses(_ temp: URL) async throws {
        // MARK: What is known of each

        let session = sample[0].id
        let claude = Harness.named("claude"), codex = Harness.named("codex"), claw = Harness.named("openclaw")
        check(claude.arguments(.new) == [] && claude.arguments(.continue) == ["--continue"] && claude.arguments(.resume) == ["--resume"]
              && claude.arguments(.resume, session: session) == ["--resume", session],
              "Claude Code: a new chat, the last one, its list, and one chat by its id")
        let open = Harness.named("opencode"), spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9"
        check(codex.arguments(.continue) == ["resume", "--last"] && codex.arguments(.resume) == ["resume"]
              && codex.arguments(.resume, session: session) == ["resume", session] && codex.arguments(.new, session: session) == nil
              && claude.arguments(.resume, session: "not-a-session") == nil && claude.arguments(.continue, session: session) == nil,
              "Codex goes on in its own words, and is handed one chat by its id in those words too")
        check(open.arguments(.resume) == nil && open.arguments(.continue) == ["--continue"] && open.arguments(.resume, session: spoken) == ["--session", spoken]
              && open.arguments(.resume, session: session) == nil && codex.arguments(.resume, session: spoken) == nil
              && open.lists && codex.lists && claude.lists && !claw.lists && Harness.named("hermes").lists && Harness.named("goose").lists && Harness.named("pi").lists,
              "OpenCode has no list of its own to open, but opens one chat by its id, which is not a UUID. So the window can offer a list for it")
        check(open.names(session: spoken) && !["", "ses_", "ses_abc", "ses-d8ca1c199ffem3B4urW3MF7Vn9", "xes_d8ca1c199ffem3B4urW3MF7Vn9", "ses_d8ca 1c199ffe",
                                             "ses_d8ca1c199ffe;id", "--help", "ses_" + String(repeating: "a", count: 61)].contains(where: OpenCodeStore.names)
              && codex.names(session: session) && !codex.names(session: "--last") && !claude.names(session: spoken),
              "What is handed to a harness as a conversation's id has the form that harness gives its ids")
        check(claw.arguments(.new) == [] && claw.arguments(.continue) == nil && claw.arguments(.resume) == nil
              && claw.arguments(.resume, session: session) == nil,
              "A harness without a way to go on, or without a list, has none, and one whose records are not read is handed no id")
        let hermes = Harness.named("hermes"), goose = Harness.named("goose"), copilot = Harness.named("copilot"), stamped = "20261216_101500_a1b2c3"
        check(Harness.named("pi").arguments(.resume, session: session) == ["--session", session] && hermes.arguments(.resume, session: stamped) == ["--resume", stamped]
              && copilot.arguments(.resume, session: session) == ["--resume=" + session] && copilot.arguments(.resume) == ["--resume"]
              && goose.arguments(.resume, session: "20261216_3") == ["--resume", "--session-id", "20261216_3"]
              && ["qwen", "omp", "vibe"].allSatisfy { Harness.named($0).arguments(.resume, session: session) == ["--resume", session] },
              "The others open one chat by its id in their own words. Copilot CLI's are one word, as its documentation writes them")
        check(hermes.arguments(.resume, session: session) == nil && goose.arguments(.resume, session: stamped) == nil && Harness.named("pi").arguments(.resume, session: stamped) == nil
              && goose.arguments(.resume) == nil && goose.arguments(.continue) == nil && hermes.arguments(.resume) == nil
              && HermesStore.names(stamped) && !HermesStore.names("20261216_101500_A1B2C3") && !HermesStore.names("cron_0123456789ab_20261216_101500")
              && !HermesStore.names(stamped + ";id") && !HermesStore.names("--resume") && !HermesStore.names("2026121_101500_a1b2c3")
              && GooseStore.names("20261216_3") && !GooseStore.names("20261216_") && !GooseStore.names("2026121_3") && !GooseStore.names("20261216_3 x")
              && !GooseStore.names("my-own-name"),
              "Hermes Agent's ids are the date and time and a few hex digits, and Goose's the day and a count. Nothing else is handed to them as one")
        check(!hermes.continuesHere && !copilot.continuesHere && claude.continuesHere && Harness.named("pi").continuesHere
              && Harness.known.map(\.short) == ["Claude", "Codex", "OpenCode", "OpenClaw", "Hermes", "Pi", "Vibe", "Copilot", "Qwen", "Oh My Pi", "Goose"],
              "Whose own Continue may take another folder's chat, and the short names the sidebar shows")
        let unknown = Harness.named("newcomer")
        check(unknown.name == "newcomer" && unknown.arguments(.new) == [] && unknown.arguments(.continue) == nil && unknown.minimum == nil
              && !unknown.tiered && !unknown.keepsTranscripts && unknown.installed,
              "One the launcher has not heard of can begin a new chat and nothing else")
        check(["claude", "codex", "a", "x_1", String(repeating: "a", count: 40)].allSatisfy(Harness.valid)
              && !["", "Codex", "1x", "_x", "co dex", "co-dex", "../claude", "--help", "claude\n", "codex;id", "čaj",
                   String(repeating: "a", count: 41), "claude_desktop", "codex_app", "dsh"].contains(where: Harness.valid),
              "A harness name is lower-case letters, digits and underscores, and not a desktop app")
        check(Harness.known.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
              && Harness.known.allSatisfy { Harness.valid($0.id) && !$0.install.isEmpty && $0.installed }
              && Harness.known.filter(\.tiered).map(\.id) == ["claude"]
              && Harness.known.filter(\.keepsTranscripts).map(\.id) == ["claude", "codex", "opencode", "hermes", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
              && Harness.known.filter(\.reportsSession).map(\.id) == ["claude", "codex", "opencode"]
              && Harness.known.filter { !$0.opens.isEmpty } == Harness.known.filter(\.keepsTranscripts)
              && Harness.named("hermes").minimum == 65536 && claude.minimum == 49152 && codex.minimum == nil,
              "The known harnesses, each with how it is installed and what it needs of a model")

        // MARK: What oMLX lists

        let printed = [
            "Last login: Mon Dec 14 10:00:00 on ttys001",
            "Available integrations:",
            "  claude       Claude Code (installed)",
            "  claude_desktop Claude Desktop (installed)",
            "  codex        Codex CLI (not installed)",
            "  codex_app    Codex App (installed)",
            "  dsh          DeepSeek Harness (not installed)",
            "  newcomer     Brand New (v2) (installed)",
            "  codex        Codex Again (installed)",
            "  Bad-Name     Nope (installed)",
            "  lonely (installed)",
            "claude       No indent (installed)",
            "  hermes       Hermes Agent (installed) and more",
            "  pi           \u{1B}[31mPi (installed)",
            "  opencode     " + String(repeating: "x", count: 61) + " (installed)",
            "  vibe         Mistral Vibe (not installed)",
        ].joined(separator: "\r\n")
        let read = Harness.parse(printed)
        check(read.map(\.id) == ["claude", "codex", "newcomer", "vibe"] && read.map(\.installed) == [true, false, true, false]
              && read.map(\.name) == ["Claude Code", "Codex CLI", "Brand New (v2)", "Mistral Vibe"],
              "oMLX's list is read line by line: the desktop apps, a repeated name and a line that is not of the list are passed over")
        check(read[1].continues == ["resume", "--last"] && read[2].continues.isEmpty && read[3].install == "uv tool install mistral-vibe"
              && Harness.parse("").isEmpty && Harness.parse("zsh: command not found: omlx-cli\n").isEmpty,
              "What a listed harness can be asked for is the launcher's own knowledge, and its name is oMLX's")

        let tools = temp.appendingPathComponent("harness-tools")
        try fm.createDirectory(at: tools, withIntermediateDirectories: false)
        func tool(_ name: String, _ body: String) throws -> String {
            let url = tools.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return url.path
        }
        let lister = try tool("lister", #"""
        [ "$1 $2" = "launch list" ] || exit 9
        echo "  pi           Pi (installed)" >&2
        printf 'Available integrations:\n  claude       Claude Code (installed)\n  codex        Codex CLI (%s)\n' "${CODEX:-not installed}"
        [ -t 0 ] && echo "  vibe         Mistral Vibe (installed)"
        pwd
        exit 3
        """#)
        func leftovers() -> Set<String> {
            Set(((try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("Shellstar-harnesses-") })
        }
        let before = leftovers()
        let plain = ["PATH": "/usr/bin:/bin", "HOME": tools.path]
        let first = await Harness.list([lister, "launch", "list"], environment: plain)
        check(first?.map(\.id) == ["claude", "codex"] && first?[1].installed == false && first?[1].name == "Codex CLI",
              "Asking oMLX: what it prints is the list, whatever it says beside it and however it ends")
        var told = plain
        told["CODEX"] = "installed"
        let second = await Harness.list(["/bin/sh", "-c", "exec \"$@\"", "sh", lister, "launch", "list"], environment: told)
        check(second?.map(\.installed) == [true, true], "It is asked through a shell, with the environment a chat would get")
        let none = [await Harness.list([lister, "launch"], environment: plain), await Harness.list(["lister", "launch", "list"], environment: plain),
                    await Harness.list([], environment: plain), await Harness.list([tools.path + "/absent", "launch", "list"], environment: plain),
                    await Harness.list([tools.path, "launch", "list"], environment: plain)]
        check(none.allSatisfy { $0 == nil }, "No list, a relative or a missing program, or a folder in its place: nothing is known")
        let slow = try tool("slow", "printf '  claude       Claude Code (installed)\\n'\nexec sleep 30")
        let behind = try tool("behind", "printf '  claude       Claude Code (installed)\\n'\nsleep 3 &\nexit 0")
        let clock = ContinuousClock()
        var began = clock.now
        let late = await Harness.list([slow], environment: plain, patience: .milliseconds(400))
        let waited = clock.now - began
        began = clock.now
        let left = await Harness.list([behind], environment: plain)
        check(late?.map(\.id) == ["claude"] && waited >= .milliseconds(300) && waited < .seconds(8),
              "A program that does not end is ended, and what it had printed counts")
        check(left?.map(\.id) == ["claude"] && clock.now - began < .seconds(2), "A program it leaves behind does not hold up the answer")
        // The temporary folder is the whole account's, and other programs ask the same at the same time: the checks'
        // other processes do when Tests/run.sh runs them side by side. Theirs go when their answers come, within the
        // 10 seconds a program is given; what these questions left would stay.
        let fresh = leftovers().subtracting(before), deadline = Date(timeIntervalSinceNow: 12)
        while !fresh.isDisjoint(with: leftovers()) && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        check(fresh.isDisjoint(with: leftovers()), "Nothing of the question is left in the temporary folder")

        // MARK: A project's own

        let store = Store(temp.appendingPathComponent("harness-settings"))
        try store.setChatPlace(.terminal)
        var paths: [String] = []
        for (index, name) in ["One", "Two", "Three"].enumerated() {
            let url = temp.appendingPathComponent("Harnesses/" + name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try store.record(url.path, time: 300 - index, limit: 10)
            try store.assign(url.path, model: large)
            paths.append(url.path)
        }
        let one = paths[0], two = paths[1], three = paths[2]
        check(store.harnesses().isEmpty && store.tool == "claude", "Until one is chosen, a project's harness is Claude Code")
        try store.assign(one, harness: "codex")
        try store.assign(two, harness: "hermes")
        check(store.harnesses() == [one: "codex", two: "hermes"] && store.assignments() == [one: large, two: large, three: large]
              && fm.fileExists(atPath: store.file(Store.harnesses).path), "The harness is saved per project, in a file of its own")
        try store.assign(one, harness: nil)
        check(store.harnesses() == [two: "hermes"], "Without a name the project's choice is taken out")
        var turned = 0
        for wrong in ["Codex", "codex_app", "claude_desktop", "dsh", "../x", "--help", "", "a b"] {
            do { try store.assign(one, harness: wrong) } catch LauncherError.invalid { turned += 1 }
        }
        do { try store.assign("relative", harness: "codex") } catch LauncherError.invalid { turned += 1 }
        check(turned == 9 && store.harnesses() == [two: "hermes"], "A name oMLX could not take, a desktop app and a relative folder are not saved")
        try Data(#"{"/a":"codex","/b":"Codex","/c":"claude_desktop","/d":"--help"}"#.utf8).write(to: store.file(Store.harnesses))
        check(store.harnesses() == ["/a": "codex"], "A name in the file that oMLX could not take counts as no choice")
        try Data("{oops".utf8).write(to: store.file(Store.harnesses))
        check(store.harnesses().isEmpty, "A damaged harness file counts as empty")
        try store.assign(two, harness: "hermes")
        let aside = try fm.contentsOfDirectory(atPath: store.dir.path).filter { $0.hasPrefix("project-harnesses.damaged-") }
        check(aside.count == 1 && (try? Data(contentsOf: store.dir.appendingPathComponent(aside.first ?? "-"))) == Data("{oops".utf8)
              && store.harnesses() == [two: "hermes"], "It is set aside before a new one takes its place")
        try store.assign(two, harness: nil)
        for (written, read) in [("codex", "codex"), ("Codex App", "claude"), ("codex_app", "claude"), ("--help", "claude"), ("pi", "pi")] {
            try "TOOL=\"\(written)\"\n".write(to: store.file("config"), atomically: true, encoding: .utf8)
            check(store.tool == read, "TOOL in the config: \(written) is \(read)")
        }
        try fm.removeItem(at: store.file("config"))

        // MARK: The models each one takes

        let sizes = Data(#"""
        {"final_ceiling":0,"models":[
          {"id":"wide","model_type":"llm","loaded":true,"max_context_window":65536},
          {"id":"middle","model_type":"llm","max_context_window":57344},
          {"id":"narrow","model_type":"llm","max_context_window":32768}
        ]}
        """#.utf8)
        var tiers = LocalSettings()
        tiers.roles = [("Haiku", "middle")]
        func notes(_ catalog: Catalog) -> [String] {
            ["wide", "middle", "narrow"].map { id in
                catalog.model(id).map { "\($0.limit ?? 0)" + ($0.blocked ? " " + $0.reason : "") } ?? "-"
            }
        }
        let forClaude = try Catalog.parse(sizes, tool: "claude", settings: tiers, defaultID: "wide")
        let forHermes = try Catalog.parse(sizes, tool: "hermes", settings: tiers, defaultID: "wide")
        let forCodex = try Catalog.parse(sizes, tool: "codex", settings: tiers, defaultID: "wide")
        check(notes(forClaude) == ["57344", "57344", "32768 Requires 48K"] && forClaude.model("wide")?.reason == "Haiku limit" && forClaude.tool == "claude",
              "Claude Code: every model fits beside the tier models, and needs 48K")
        check(notes(forHermes) == ["65536", "57344 Requires 64K", "32768 Requires 64K"] && forHermes.tool == "hermes" && forHermes.issue.isEmpty,
              "Hermes takes no model under 64K, and knows no tier models")
        check(notes(forCodex) == ["65536", "57344", "32768"] && forCodex.tool == "codex", "A harness without a minimum takes them all")
        var changed = forClaude
        if let index = changed.models.firstIndex(where: { $0.id == "middle" }) { changed.models[index].loaded = true }
        let turnedOver = changed.adapted(to: "hermes")
        check(notes(turnedOver) == notes(forHermes) && turnedOver.tool == "hermes" && turnedOver.model("middle")?.loaded == true
              && notes(turnedOver.adapted(to: "claude")) == notes(forClaude) && turnedOver.adapted(to: "claude").model("middle")?.loaded == true,
              "The same answer is read again for another harness, with what was loaded since")
        check(Catalog(state: .offline).adapted(to: "hermes").tool == "claude" && notes(forClaude.adapted(to: "claude")) == notes(forClaude),
              "Without an answer to read again, or for the same harness, the list stays as it is")

        // MARK: In the window

        try store.assign(one, harness: nil)
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var services = inert
        let there = Shared(true)
        services.present = { _ in there.get() }
        services.harnesses = { command, environment in
            // On oMLX the app's helper lists the harnesses oMLX has no integration for. Those questions are kept apart.
            if command.contains("--run") {
                ownSurveys.withLock { $0.append(command) }
                return ownFound.withLock { $0 }
            }
            surveys.withLock { $0.append((command, environment)) }
            return found.withLock { $0 }
        }
        var setup = ChatSetup()
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": temp.path, "PATH": "/usr/bin:/bin", "SHELLSTAR_EMBEDDED": "1", "TERM_PROGRAM": "Apple_Terminal", "SHELLSTAR_KEEP": "kept"]
        var commands: [[String]] = []
        let window = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: services, setup: setup)
        window.catalog = result
        window.reload()
        func project(_ path: String) -> Project { window.projects.first { $0.path == path } ?? Project(path: path) }
        window.select(project(one))
        check(window.tool == "claude" && window.harness.name == "Claude Code" && window.harnesses.map(\.id) == Harness.known.map(\.id)
              && window.harnesses.allSatisfy(\.installed), "Until oMLX has been asked, every known harness can be chosen")
        await window.survey()
        let question = surveys.withLock { $0.last }
        check(question?.command == ["/bin/sh", "-c", "exec \"$@\"", "sh", temp.appendingPathComponent("omlx-cli").path, "launch", "list"]
              && question?.environment["SHELLSTAR_EMBEDDED"] == nil && question?.environment["TERM_PROGRAM"] == "Shellstar"
              && question?.environment["SHELLSTAR_KEEP"] == "kept" && question?.environment["PATH"] == "/usr/bin:/bin"
              && question?.environment["PYTHONSAFEPATH"] == "1",
              "oMLX is asked through the shell a chat starts in, with a chat's environment, and takes no module from the folder")
        check(window.harnesses.map(\.id) == Harness.known.map(\.id), "When oMLX cannot be asked, the known ones stay")
        let listing = ["  claude  Claude Code (installed)", "  codex  Codex CLI (installed)", "  opencode  OpenCode (not installed)",
                       "  openclaw  OpenClaw (installed)", "  hermes  Hermes Agent (installed)", "  vibe  Mistral Vibe (not installed)"]
        found.withLock { $0 = Harness.parse(listing.joined(separator: "\n")) }
        await window.survey()
        check(window.harnesses.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "vibe"]
              && window.harness("codex").name == "Codex CLI" && !window.harness("opencode").installed && window.harness("hermes").installed,
              "Then the choice is what oMLX lists, with what it found")
        check(ownSurveys.withLock { $0.last } == ["/bin/sh", "-c", "exec \"$@\"", "sh", Engines.helper, "--run", "omlx", "launch", "list"],
              "Once oMLX has answered, the app's helper is asked which of the harnesses that oMLX has no integration for are there")
        ownFound.withLock { $0 = Harness.parse("  codex  Codex (installed)\n  newcomer  Newcomer (not installed)") }
        await window.survey()
        check(window.harnesses.map(\.id) == ["claude", "codex", "opencode", "openclaw", "hermes", "vibe", "newcomer"]
              && window.harness("codex").name == "Codex CLI" && !window.harness("newcomer").installed,
              "What the helper lists comes after oMLX's own, which keeps its word for a harness both list")
        ownFound.withLock { $0 = nil }
        await window.survey()

        window.pickHarness("opencode")
        await window.settled()
        check(window.installRequest?.id == "opencode" && window.installRequest?.install == "curl -fsSL https://opencode.ai/install | bash"
              && store.harnesses().isEmpty && window.tool == "claude", "One that is not installed is not chosen: the window says how to install it")
        let asked = surveys.withLock { $0.count }
        window.dismissInstall()
        let again = await until { surveys.withLock { $0.count } == asked + 1 }
        check(again && window.installRequest == nil, "Putting that away asks oMLX again, in case it was installed meanwhile")

        window.pickHarness("codex")
        await window.settled()
        check(store.harnesses() == [one: "codex"] && window.tool == "codex" && window.catalog.tool == "codex"
              && window.enabled(.newChat) && window.enabled(.continueChat) && window.enabled(.resume), "A choice is saved for the selected project")
        window.perform(.continueChat)
        await window.settled()
        window.launch("new")
        await window.settled()
        check(commands == [["--native", "continue", one, large, "codex"], ["--native", "new", one, large, "codex"]] && window.screen == .projects,
              "Its chats start with that harness")
        window.perform(.resume)
        await window.settled()
        check(window.screen == .chats && commands.count == 2, "Codex keeps a list the launcher reads, so Resume lists its chats in the window")
        window.show(.projects)
        window.launch("resume")
        await window.settled()
        check(commands.last == ["--native", "resume", one, large, "codex"] && commands.count == 3, "and Codex's own list is a chat away")

        window.select(project(two))
        check(window.tool == "claude" && window.catalog.tool == "claude" && window.harness(in: one).id == "codex"
              && window.catalog.model("mini")?.reason == "Requires 48K", "Another project keeps its own")
        window.perform(.resume)
        await window.settled()
        check(window.screen == .chats && commands.count == 3, "For Claude Code, Resume lists the chats in the window")
        window.show(.projects)
        window.pickHarness("hermes")
        await window.settled()
        check(window.catalog.tool == "hermes" && window.catalog.model("mini")?.reason == "Requires 64K" && window.catalog.model(large)?.blocked == false
              && store.harnesses() == [one: "codex", two: "hermes"], "The model list says what the chosen harness takes")
        window.select(project(one))
        check(window.catalog.tool == "codex" && window.catalog.model("mini")?.blocked == false,
              "and follows the selection from one project's harness to another's")

        window.select(project(three))
        window.pickHarness("openclaw")
        await window.settled()
        let others = await until { window.chats.map(\.key) == sample.map { "claude/" + $0.id } }
        check(others && window.enabled(.newChat) && !window.enabled(.continueChat) && window.enabled(.resume),
              "A harness without a way to go on offers only a new chat, and the folder's chats of other harnesses to go on with")
        window.launch("continue")
        await window.settled()
        check(window.notice == "OpenClaw cannot continue a chat from the launcher." && commands.count == 3, "Asked for it anyway, it says so and starts nothing")
        window.pickHarness("claude")
        await window.settled()
        check(window.notice.isEmpty && store.harnesses()[three] == "claude" && window.enabled(.continueChat), "Another harness takes that note away")

        try store.assign(three, harness: "vibe")
        window.reload()
        window.select(project(three))
        window.launch("new")
        await window.settled()
        check(window.tool == "vibe" && window.installRequest?.id == "vibe" && commands.count == 3,
              "A project whose harness is not installed starts nothing, and says how to install it")
        found.withLock { $0 = Harness.parse(listing.joined(separator: "\n").replacingOccurrences(of: "Vibe (not installed)", with: "Vibe (installed)")) }
        await window.survey()
        check(window.installRequest == nil && window.harness.installed, "Once oMLX finds it, the note goes by itself")

        try store.assign(three, harness: "newcomer")
        window.reload()
        window.select(project(three))
        check(window.harnesses.first?.id == "newcomer" && window.harnesses.count == 7 && window.enabled(.newChat) && !window.enabled(.continueChat),
              "A project's harness that oMLX does not list is still its choice")
        window.launch("new")
        await window.settled()
        check(commands.last == ["--native", "new", three, large, "newcomer"], "and is started as oMLX starts it")

        // Block Internet is a sandbox only the window's chats start in, and these go to Terminal.
        let handed = commands.count
        window.setNetworkPolicy(NetworkPolicy(quietNewChats: true, blockNewChats: true))
        window.launch("new")
        await window.settled()
        check(commands.count == handed && window.notice == PickerState.unblocked && window.notice.contains("Choose This Window for chats"),
              "A chat that is to be kept off the internet is not handed to Terminal, and the window says why")
        window.setNetworkPolicy(NetworkPolicy(quietNewChats: true))
        window.launch("new")
        await window.settled()
        check(commands.count == handed + 1, "With Quiet, which protects nothing, it goes")
        window.setNetworkPolicy(NetworkPolicy())

        try store.assign(three, harness: nil)
        try "TOOL=\"codex\"\n".write(to: store.file("config"), atomically: true, encoding: .utf8)
        window.reload()
        window.select(project(three))
        check(window.tool == "codex" && window.harness(in: two).id == "hermes" && window.catalog.tool == "codex",
              "A project without a choice uses the harness named in the config")
        let lines = TerminalApp.snapshot(result, store)
        check(lines.contains("uses\t\(one)\tcodex") && lines.contains("uses\t\(two)\thermes") && lines.filter { $0.hasPrefix("uses\t") }.count == 2,
              "The snapshot tells the Terminal menu each project's harness")

        // MARK: The harness for new projects, and what a first start shows

        /// Asks oMLX until the window has what `done` looks for. A question that is already on its way is waited for.
        func surveyed(_ list: [Harness]?, _ done: () -> Bool) async -> Bool {
            found.withLock { $0 = list }
            return await until {
                if done() { return true }
                Task { await window.survey() }
                return false
            }
        }
        let some = Harness.parse(listing.joined(separator: "\n"))
        check(await surveyed(some) { window.harness("hermes").installed && !window.harness("vibe").installed }, "oMLX lists them again")
        window.setDefaultHarness("hermes")
        await window.settled()
        check(window.fallbackTool == "hermes" && store.tool == "hermes" && window.tool == "hermes" && window.catalog.tool == "hermes"
              && window.harness(in: one).id == "codex" && (try? String(contentsOf: store.file("config"), encoding: .utf8)) == "TOOL=\"codex\"\n"
              && (try? String(contentsOf: store.file("harness"), encoding: .utf8)) == "hermes\n",
              "A harness chosen for new projects is saved in a file of its own, goes before the config's, and leaves a project's own choice alone")
        window.setDefaultHarness("vibe")
        await window.settled()
        check(window.fallbackTool == "hermes" && store.tool == "hermes" && window.installRequest?.id == "vibe",
              "One that is not installed is not taken for new projects either: the window says how to install it")
        window.dismissInstall()
        window.showInstall(window.harness("hermes"))
        check(window.installRequest == nil, "There is nothing to say about installing one that is installed")
        window.showInstall(window.harness("opencode"))
        check(window.installRequest?.id == "opencode", "Any harness that is missing can be asked about")
        window.dismissInstall()
        for bad in ["claude_desktop\n", "Not A Name\n", "../x\n", ""] {
            try bad.write(to: store.file("harness"), atomically: true, encoding: .utf8)
            check(store.tool == "codex", "A saved name that oMLX could not take is passed over for the config's · \(bad.debugDescription)")
        }
        check((try? store.setTool("Not A Name")) == nil && (try? store.setTool("codex_app")) == nil && store.tool == "codex",
              "And no such name is saved")
        try fm.removeItem(at: store.file("harness"))
        window.reload()

        func needs(_ catalog: Catalog, starting: Bool = false, absent: Bool = false, _ listed: [Harness]?, standard: String = "claude") -> [String] {
            Requirement.list(catalog: catalog, starting: starting, absent: absent, listed: listed, standard: Harness.named(standard))
                .map { "\($0.text)|\($0.met)|\($0.remedy)" }
        }
        let usable = result.models.filter { !$0.blocked }, inMemory = usable.filter(\.loaded).count
        let missing = Harness.known.map { item -> Harness in var item = item; item.installed = false; return item }
        precondition(!usable.isEmpty && inMemory > 0)
        check(needs(result, some) == ["Running|true|none", "Claude Code and 3 more|true|none", "\(usable.count) available · \(inMemory) loaded|true|none"]
              && Requirement.list(catalog: result, listed: some, standard: Harness.named("claude")).map(\.title) == ["oMLX", "Harness", "Models"],
              "With oMLX running, a harness and a model, a first start has nothing to ask for")
        check(needs(Catalog(state: .offline), missing) == ["Not running|false|start", "None installed|false|install", "Waiting for oMLX|false|none"],
              "Without a harness the window says so and offers how to install one, and oMLX that does not run can be started")
        check(needs(Catalog(state: .offline), absent: true, nil) == ["Not installed|false|download", "Needs oMLX|false|none", "Waiting for oMLX|false|none"],
              "Without oMLX itself the window says where to get it, and claims no harness")
        check(needs(Catalog(state: .invalid), absent: true, nil)[0] == "Not installed|false|download"
              && needs(Catalog(state: .invalid), nil)[0] == "Check oMLX settings and server response|false|none",
              "Another program that answers at oMLX's port is not taken for an oMLX that needs its settings looked at")
        // Whatever keeps every model from being chosen is said with what to do about it, on each engine.
        func model(_ limit: Int, blocked: Bool = true) -> Model {
            Model(id: "small", alias: "", loaded: false, loading: false, favorite: false, limit: limit, reason: "Requires 48K", blocked: blocked, estimated: false)
        }
        func lacking(_ kind: EngineKind, _ state: Catalog.State, _ models: [Model] = [], tool: String = "claude") -> Catalog {
            Catalog(state: state, models: models, tool: tool, engine: kind.name)
        }
        check(lacking(.omlx, .empty).need == "oMLX lists no chat model. Download one in oMLX. Claude Code needs one with a context window of 48K or more."
              && lacking(.omlx, .empty, tool: "codex").need == "oMLX lists no chat model. Download one in oMLX."
              && lacking(.ollama, .empty).need.contains("ollama pull") && lacking(.endpoint, .empty).need.contains("server")
              && EngineKind.allCases.allSatisfy { lacking($0, .empty).lacksModel && lacking($0, .empty).message == $0.name + " lists no chat model" },
              "An engine without a model says where one comes from, and what the harness asks of it")
        check(lacking(.omlx, .ready, [model(32768), model(16384)]).need == "Claude Code needs a context window of 48K, and the longest here is 32K. "
                + "Download a model with more, raise the window in oMLX's settings, or choose another harness."
              && needs(lacking(.omlx, .ready, [model(32768)]), nil)[2] == "None that fit|false|model"
              && lacking(.omlx, .ready, [model(32768), model(65536, blocked: false)]).need.isEmpty && result.need.isEmpty
              && !lacking(.omlx, .offline).lacksModel && lacking(.omlx, .offline).need.isEmpty,
              "Models that are all too small for the harness say by how much, and the ways out; nothing is said while one can be used")
        check(needs(Catalog(state: .offline), starting: true, missing)[0] == "Starting…|false|none"
              && needs(Catalog(state: .checking), nil)[0] == "Checking…|false|none"
              && needs(Catalog(state: .auth), nil)[0] == "Check the oMLX API key|false|none"
              && needs(Catalog(state: .empty), nil) == ["Running|true|none", "Claude Code|true|none", "None yet|false|model"],
              "What oMLX is doing is said in the window's own words, and a server without models needs one")
        check(NotificationStatus.of(.unknown, appOn: true) == nil
              && NotificationStatus.of(.notAsked, appOn: true) == NotificationStatus(text: "", on: false, remedy: .allow)
              && NotificationStatus.of(.allowed, appOn: true) == NotificationStatus(text: "On", on: true, remedy: .none)
              && NotificationStatus.of(.denied, appOn: true) == NotificationStatus(text: "Off in System Settings", on: false, remedy: .systemSettings)
              && NotificationStatus.of(.allowed, appOn: false)?.remedy == .turnOn && NotificationStatus.of(.denied, appOn: false)?.remedy == .turnOn,
              "A first start says whether chats can notify: Allow… before macOS has asked, System Settings where leave was refused, Turn On where the app's own switch is off")
        check(needs(result, some, standard: "vibe")[1] == "Mistral Vibe is not installed|false|install"
              && needs(result, Harness.parse("  claude  Claude Code (installed)\n  codex  Codex (not installed)"))[1] == "Claude Code|true|none",
              "The harness that new projects start with has to be one of those installed")

        check(window.fallbackTool == "codex" && window.requirements[1] == Requirement(kind: .harness, text: "Codex CLI and 3 more", met: true),
              "The window's list is read from what it knows, with the harness that new projects start with")
        there.set(false)
        check(await surveyed(nil) { window.absent } && window.requirements[1] == Requirement(kind: .harness, text: "Needs oMLX", met: false)
              && window.requirements[0].met, "When oMLX's tool is not where it is looked for, the window knows that it cannot ask")
        let listings = surveys.withLock { $0.count }
        await window.noticeInstall()
        check(window.absent && surveys.withLock { $0.count } == listings, "While the tool is not there, the window does not keep asking for the list")
        there.set(true)
        found.withLock { $0 = missing }
        await window.noticeInstall()
        await window.noticeInstall()
        check(!window.absent && surveys.withLock { $0.count } == listings + 1 && window.requirements[1].text == "None installed",
              "Once oMLX is installed, the window asks it by itself, once")
        check(await surveyed(missing) { !window.absent && window.requirements[1].remedy == .install }
              && window.requirements[1].text == "None installed" && !window.harness.installed,
              "And when oMLX finds no harness at all, the window says that none is installed")
        surveys.withLock { $0 = [] }
        found.withLock { $0 = nil }
    }

    static func late(_ temp: URL, catalog: Catalog) async throws {
        let store = Store(temp.appendingPathComponent("late-settings"))
        // These checks follow a launch to the hand-off, so chats go to Terminal here. See `run`.
        try store.setChatPlace(.terminal)
        var paths: [String] = []
        for (index, name) in ["A", "B", "C"].enumerated() {
            let url = temp.appendingPathComponent("Late/" + name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try store.record(url.path, time: 300 - index, limit: 10)
            paths.append(url.path)
        }
        let a = paths[0], b = paths[1], c = paths[2]
        var commands: [[String]] = []
        let window = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in catalog },
                                 services: inert)
        window.catalog = catalog
        window.reload()
        // A key, without waiting for what it started.
        func press(_ letter: String, _ code: UInt16 = 0) {
            _ = window.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                            characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!)
        }
        func project(_ path: String) -> Project { window.projects.first { $0.path == path } ?? Project(path: path) }
        func listed() -> [String] { window.projects.map(\.path) }

        // Pin on A, Down to B and Change Model, all before the pin is saved.
        window.select(project(a))
        window.perform(.pin)
        press("", 125)
        window.perform(.changeModel)
        await window.settled()
        check(window.path == b && window.screen == .models && listed().first == a && window.projects[0].pinned,
              "A pin that lands after the selection moved on leaves it, and the sheet opened since, where they are")
        press("\r", 36)
        await window.settled()
        check(store.assignments() == [b: large] && window.screen == .projects && commands.isEmpty,
              "Return in that sheet saves the model for the project the sheet is for")
        window.edit(project(c), remove: false)
        await window.settled()
        check(window.path == c && project(c).pinned, "With nothing pressed in between, pinning a row still selects it")

        // The chats of a folder take as long to read as its transcripts are large.
        let held = Shared(true)
        let slow = PickerState(store: store, handoff: { _ in }, chats: { folder in
            while held.get() { Thread.sleep(forTimeInterval: 0.005) }
            return folder == a ? sample : []
        }, fetch: { _, _ in catalog }, services: inert)
        slow.catalog = catalog
        slow.reload()
        slow.select(project(a))
        check(slow.readingChats && slow.chatOptions.isEmpty, "While a folder's chats are read, an empty list does not say that it has none")
        held.set(false)
        check(await until { !slow.readingChats } && slow.chatOptions.count == sample.count, "Then its chats are there")
        slow.select(project(b))
        check(await until { !slow.readingChats } && slow.chatOptions.isEmpty, "Of a folder without any it is said once they were looked for")

        // A model picked in place, then Resume before it is saved.
        window.select(project(a))
        window.pickModel(medium)
        window.perform(.resume)
        await window.settled()
        check(window.screen == .chats && window.saved[a] == medium && store.assignments()[a] == medium,
              "A model that is saved after the chat list opened does not close it")
        window.show(.projects)

        // Another model for A, then C and New Chat before it is saved. C has no model, so its sheet opens with a launch pending.
        window.pickModel(large)
        window.select(project(c))
        window.launch("new")
        await window.settled()
        check(window.screen == .models && window.pendingLaunch && window.path == c && store.assignments()[a] == large && commands.isEmpty,
              "Nor does it close the model sheet of another project, or drop the launch that sheet is for")
        press("\r", 36)
        await window.settled()
        check(commands == [["--native", "new", c, large, "claude"]] && window.screen == .projects && store.assignments()[c] == large,
              "That launch then goes on with the model picked in the sheet")
        window.saved[c] = "removed-model"
        window.launch("new")
        press("", 125)
        press("\r", 36)
        press("", 53)
        await window.settled()
        check(commands.count == 1 && window.screen == .projects && !window.pendingLaunch && store.assignments()[c] == medium,
              "Escape before the model is saved stops the launch, and the model is saved all the same")

        // Remove C. When that is done, remove B and take it back before B's removal has landed.
        window.edit(project(c), remove: true)
        await window.settled()
        window.select(project(b))
        window.edit(project(b), remove: true)
        window.undo()
        await window.settled()
        check(try listed() == [a, b] && store.projects().map(\.path) == [a, b] && window.path == b && !window.undoManager.canUndo
              && window.notice.isEmpty, "Undo before a removal has landed undoes that removal, not the one before it")
        window.edit(project(b), remove: true)
        await window.settled()
        // Only A is left, so Down stays on it. It is a choice all the same.
        window.undo()
        press("", 125)
        await window.settled()
        check(listed() == [a, b] && window.path == a, "A project that comes back does not take the selection from one chosen meanwhile")
        // A removal that lands after a sheet has opened shows its notice, and the Undo link, in that sheet.
        window.edit(project(b), remove: true)
        window.show(.models)
        await window.settled()
        let offered = window.offersUndo && window.screen == .models && listed() == [a]
        window.undo()
        await window.settled()
        check(offered && listed() == [a, b] && window.path == a && window.screen == .models && window.notice.isEmpty
              && !window.undoManager.canUndo,
              "Undo from a sheet restores the project, takes its notice away and leaves the sheet with the project it is for")
        window.show(.projects)
    }

    // MARK: The app delegate

    /// The delegate as it runs in the app, with the checks' application object. Its windows are made and never
    /// shown: what would put one on screen is replaced and only written down.
    static func application(_ temp: URL, catalog: Catalog) async throws {
        guard let app = NSApp as? TestApp else { fatalError("FAILED: The checks must not use the real application object") }
        let dir = temp.appendingPathComponent("desk-settings"), store = Store(dir)
        var paths: [String] = []
        for (index, name) in ["One", "Two", "Three", "Four"].enumerated() {
            let url = temp.appendingPathComponent("Desk/" + name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            if index < 2 { try store.record(url.path, time: 200 - index, limit: 10) }
            paths.append(url.path)
        }
        let asked = Shared(0)
        func state(_ store: Store) -> PickerState {
            PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in asked.update { $0 += 1 }; return catalog },
                        services: inert)
        }
        func wait(until done: () -> Bool) async throws {
            for _ in 0 ..< 500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        }
        // This copy keeps no item in the menu bar, so the app is its window. The other way is checked with the chats.
        try store.setMenuBar(false)
        let desk = state(store), delegate = AppDelegate(forceWindow: true, state: desk)
        var fronted: [NSWindow] = [], launches: [Bool] = []
        delegate.front = { fronted.append($0); launches.append($1) }
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        guard let window = fronted.first else { fatalError("FAILED: The app delegate makes a window") }
        check(fronted.count == 1 && !window.isVisible && window.delegate === delegate && desk.projects.map(\.path) == [paths[0], paths[1]],
              "The app delegate makes one window and lists the projects in it")

        // Edit > Undo and Command-Z, found the way AppKit finds them: from the first responder up the chain.
        let undo = Selector(("undo:"))
        guard let item = app.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first(where: { $0.action == undo })
            else { fatalError("FAILED: The Edit menu has Undo") }
        func responder() -> NSResponder? {
            var next: NSResponder? = window.firstResponder
            while let candidate = next, !candidate.responds(to: undo) { next = candidate.nextResponder }
            return next
        }
        func offered() -> Bool { (responder() as? NSMenuItemValidation)?.validateMenuItem(item) == true }
        check(!offered() && item.title == "Undo", "With nothing removed, Edit > Undo is disabled")
        desk.select(Project(path: paths[1]))
        desk.perform(.remove)
        await desk.settled()
        check(desk.projects.map(\.path) == [paths[0]] && offered() && item.title == "Undo Remove from History",
              "After a removal, Edit > Undo in the window is enabled and says what it undoes")
        let sent = responder()?.tryToPerform(undo, with: item) == true
        await desk.settled()
        check(sent && desk.projects.map(\.path) == [paths[0], paths[1]] && desk.path == paths[1] && !offered() && item.title == "Undo",
              "Edit > Undo, sent as Command-Z sends it, brings the project back")

        // The Terminal menu opens the app again when a session ends. A copy that is still running hears only "reopen".
        try store.record(paths[2], time: 300, limit: 10)
        let before = asked.get()
        check(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false) && fronted.count == 2 && fronted[1] === window
              && desk.projects.first?.path == paths[2], "Reopening brings the window forward and reads the lists again at once")
        try await wait { asked.get() > before }
        check(asked.get() > before, "It asks oMLX again as well")
        // In Terminal mode a copy has no window while it hands over to Terminal. The reopen asks for one all the same.
        let quiet = Store(temp.appendingPathComponent("idle-settings"))
        try quiet.setTerminal(true)
        let idle = AppDelegate(forceWindow: false, state: state(quiet))
        idle.front = { fronted.append($0); launches.append($1) }
        check(idle.applicationShouldHandleReopen(app, hasVisibleWindows: false) && fronted.count == 3 && fronted[2] !== window
              && !fronted[2].isVisible, "Reopening a copy that has no window yet makes one")
        check(launches == [true, false, false], "Only the window of a launch comes forward whatever is in front. A window that is called back asks")

        // Another copy that reaches the same settings folder through a symlink.
        let link = temp.appendingPathComponent("desk-link")
        try fm.createSymbolicLink(at: link, withDestinationURL: dir)
        let aliased = Store(link)
        check(aliased.dir.path != store.dir.path && WindowClaim.take(aliased) == nil && WindowClaim.key(aliased) == WindowClaim.key(store),
              "A copy that comes through a symlink is refused the window, and names the settings folder as the first copy does")
        let second = AppDelegate(forceWindow: true, state: state(aliased))
        second.front = { _, _ in fatalError("FAILED: A second copy must not put up a window") }
        // The first copy is this program here, which must not come to the front.
        var yielded: [pid_t] = []
        second.yield = { yielded.append($0.processIdentifier) }
        let shown = fronted.count, quits = app.quits
        second.application(app, open: [URL(fileURLWithPath: paths[3])])
        try await wait { fronted.count > shown && app.quits > quits }
        check(fronted.count == shown + 1 && fronted.last === window && app.quits == quits + 1 && desk.path == paths[3] && yielded == [getpid()],
              "It summons the first copy, hands it the folder it was asked to open, and quits")

        // Quitting while a change is still being saved.
        func pinned() -> Bool { (try? store.projects().contains { $0.path == paths[0] && $0.pinned }) == true }
        func hold() -> Int32 {
            let lock = open(store.file("state.lock").path, O_CREAT | O_RDWR, 0o600)
            precondition(lock >= 0 && flock(lock, LOCK_EX) == 0)
            return lock
        }
        func release(_ lock: Int32) { precondition(flock(lock, LOCK_UN) == 0 && close(lock) == 0) }
        desk.select(Project(path: paths[0]))
        check(delegate.applicationShouldTerminate(app) == .terminateNow && !desk.busy, "With nothing being saved, Quit does not wait")
        var lock = hold()
        desk.perform(.pin)
        let put = delegate.applicationShouldTerminate(app)
        try await Task.sleep(for: .milliseconds(100))
        check(put == .terminateLater && app.replies.isEmpty && desk.busy && !pinned(),
              "Quit with a save in flight is put off, and not answered while the save waits for the lock")
        release(lock)
        try await wait { !app.replies.isEmpty }
        check(app.replies == [true] && pinned() && !desk.busy, "Once the save has landed the quit goes on, with the change on disk")
        lock = hold()
        delegate.grace = .milliseconds(200)
        desk.perform(.pin)
        let clock = ContinuousClock(), began = clock.now
        let again = delegate.applicationShouldTerminate(app)
        try await wait { app.replies.count > 1 }
        check(again == .terminateLater && app.replies == [true, true] && clock.now - began < .seconds(1) && desk.busy && pinned(),
              "A lock that stays held cannot keep the app from quitting: the wait has an end")
        release(lock)
        await desk.settled()
        delegate.grace = .seconds(3)
        // A turn that the quit cut short has the picture after it still being taken.
        let picture = DispatchSemaphore(value: 0), said = app.replies.count
        UndoKeeper.shared.end(in: TurnUndo(folder: temp.path, place: temp.appendingPathComponent("no-copies"))) { _ in picture.wait() }
        let cut = delegate.applicationShouldTerminate(app)
        try await Task.sleep(for: .milliseconds(100))
        check(cut == .terminateLater && app.replies.count == said, "Quit waits for the picture after a turn it cut short")
        picture.signal()
        try await wait { app.replies.count > said }
        check(app.replies.last == true && !UndoKeeper.shared.isEnding, "And goes on once it is taken")

        // A finished launch and a closed window end the app from its own code. They wait for the same saves.
        func launched() { desk.quit() }
        lock = hold()
        desk.perform(.pin)
        let ends = app.quits, answers = app.replies.count
        launched()
        try await Task.sleep(for: .milliseconds(100))
        check(app.quits == ends && desk.busy && !pinned(), "A finished launch with a save in flight does not end the app yet")
        release(lock)
        try await wait { app.quits > ends }
        check(app.quits == ends + 1 && pinned() && app.replies.count == answers, "It ends once the change is on disk")
        // That quit comes from a task. Put off, it would wait for an answer that only the main thread it blocks could give.
        lock = hold()
        desk.perform(.pin)
        check(delegate.applicationShouldTerminate(app) == .terminateNow && desk.busy, "The quit that follows that wait is never put off again")
        release(lock)
        await desk.settled()
        // Asked for again during that wait, as when a session ends just then: the window is back and the app stays.
        lock = hold()
        desk.perform(.pin)
        launched()
        let back = fronted.count
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
        release(lock)
        await desk.settled()
        try await Task.sleep(for: .milliseconds(150))
        check(fronted.count == back + 1 && fronted.last === window && app.quits == ends + 1 && !desk.busy,
              "A reopen during that wait keeps the app and brings its window back")
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        try await wait { app.quits > ends + 1 }
        check(app.quits == ends + 2, "Closing the window ends the app")
    }

    // MARK: Loading and unloading

    static func models(_ temp: URL) async throws {
        let gb = gigabyte
        let parsed = try Catalog.parse(memory, tool: "claude", settings: LocalSettings(), defaultID: "", uptime: 1010.5, now: now)
        func model(_ id: String) -> Model { parsed.model(id)! }
        check(parsed.ceiling == 48 * gb && parsed.used == 22 * gb && parsed.loadRate == 2.5,
              "The memory limit, what is in use and oMLX's own load speed are read")
        check(model("big").footprint == 22 * gb && model("big").memory == 22 * gb && model("idle").size == 15 * gb
              && model("idle").footprint == nil && model("idle").memory == 15 * gb,
              "A loaded model has its live footprint, one on disk what loading it would take")
        check(parsed.memory(model("big")) == "22 of 48 GB" && parsed.memory(model("idle")) == "needs 15 of 48 GB",
              "Memory is set against the limit")
        check(parsed.fits(model("idle")) && !parsed.fits(model("huge")) && parsed.memory(model("huge")) == "needs 60 GB, limit 48 GB",
              "A model larger than the limit says so before anyone tries to load it")
        check(model("odd").size == nil && model("odd").footprint == nil && parsed.memory(model("odd")).isEmpty && parsed.fits(model("odd")),
              "A size that is not a number costs that one figure, not the model list")
        check(model("warming").loading && model("warming").since == now.addingTimeInterval(-10) && model("idle").since == nil,
              "A load in progress is dated by oMLX's clock, which counts from the start of this Mac")
        check(Catalog.started(1000.5, uptime: 900, now: now) == nil && Catalog.started(1.78e9, uptime: 1010, now: now) == nil
              && Catalog.started(nil, uptime: 1010, now: now) == nil && Catalog.started(10, uptime: 9000, now: now) == nil,
              "A stamp that cannot be from that clock is not used")
        check(parsed.loadTime(model("idle")) == 37.5 && parsed.loadTime(model("odd")) == nil, "A usual load time needs a size and a measured speed")
        var open = parsed
        open.ceiling = nil
        open.loadRate = nil
        check(open.memory(model("idle")) == "needs 15 GB" && open.memory(model("big")) == "22 GB" && open.fits(model("huge"))
              && open.loadTime(model("idle")) == nil, "Without a limit or a measured speed nothing is made up")
        let plain = try Catalog.parse(Data(#"{"final_ceiling":0,"models":[{"id":"a","loaded":true,"max_context_window":262144}]}"#.utf8),
                                      tool: "claude", settings: LocalSettings(), defaultID: "")
        check(plain.ceiling == nil && plain.used == 0 && plain.loadRate == nil && plain.models[0].memory == nil && plain.models[0].loaded,
              "An oMLX that reports no memory still lists its models")
        let helped = try Catalog.parse(Data(#"""
            {"models":[{"id":"a","loaded":true},{"id":"e","model_type":"embedding","loaded":true},{"id":"h","is_helper":true,"loaded":true},
                       {"id":"x","is_hidden":true},{"id":"r","model_type":"reranker","loaded":false}]}
            """#.utf8), tool: "claude", settings: LocalSettings(), defaultID: "")
        check(helped.models.map(\.id) == ["a"] && helped.unlisted == 2 && plain.unlisted == 0 && parsed.unlisted == 0,
              "Loaded models that the list leaves out are counted: they answer requests too")
        check(Catalog.bytes(512 << 20) == "512 MB" && Catalog.bytes(19756849561) == "18.4 GB" && Catalog.bytes(48 * gb) == "48 GB"
              && Catalog.bytes(0) == "0 MB" && Catalog.share(512 << 20, of: 48 * gb) == "512 MB of 48 GB"
              && Catalog.share(19756849561, of: 48 * gb) == "18.4 of 48 GB", "Memory is written in the units oMLX uses")

        // What oMLX answers to a load or an unload, status by status.
        func said(_ text: String) -> Data { try! JSONSerialization.data(withJSONObject: ["detail": text]) }
        check(Catalog.outcome(.load, code: 200, data: Data(#"{"status":"ok","message":"Already loaded: idle"}"#.utf8)) == .done
              && Catalog.outcome(.unload, code: 200, data: Data(#"{"status":"ok"}"#.utf8)) == .done, "200 means the model is loaded, or gone")
        check(Catalog.outcome(.unload, code: 202, data: Data(#"{"status":"unloading"}"#.utf8)) == .pending,
              "202 means oMLX is still stopping replies before the model goes")
        check(Catalog.outcome(.unload, code: 400, data: said("Model not loaded: idle")) == .done, "400: a model that was not loaded needs no unloading")
        let refusals = [(404, "Model not found: idle"),
                        (507, "Model 'huge' (60.00GB) does not fit under the memory ceiling (48.00GB). Free system memory."),
                        (409, "Model 'idle' is already being loaded"), (500, "Metal ran out of memory")]
        check(refusals.allSatisfy { Catalog.outcome(.load, code: $0.0, data: said($0.1)) == .failed($0.1) },
              "A load that is refused is reported in oMLX's own words: 404, 507, 409 and 500")
        check(Catalog.outcome(.unload, code: 404, data: said("Model not found: idle")) == .failed("Model not found: idle")
              && Catalog.outcome(.unload, code: 409, data: said("Model still loading: idle")) == .failed("Model still loading: idle"),
              "So is an unload: 404 and 409")
        func plainWords(_ change: Catalog.Change, _ code: Int) -> String {
            if case .failed(let text) = Catalog.outcome(change, code: code, data: Data("<html>oops</html>".utf8)) { return text }
            return ""
        }
        check([404, 409, 500, 503, 507].allSatisfy { !plainWords(.load, $0).isEmpty && !plainWords(.load, $0).contains("oops") }
              && plainWords(.load, 507).contains("memory") && plainWords(.unload, 500).contains("unload") && plainWords(.load, 202).contains("202"),
              "An answer without a detail still gets a plain sentence")
        check(Catalog.outcome(.load, code: 401, data: said("Invalid API key")) == .failed("Check the oMLX API key")
              && Catalog.outcome(.unload, code: 403, data: Data()) == .failed("Check the oMLX API key"), "A refused key is named as that")
        check(Catalog.detail(said("  two\n\tlines \u{7} here ")) == "two lines here"
              && Catalog.detail(said(String(repeating: "x", count: 900)))?.count == 280
              && Catalog.detail(Data(#"{"detail":[{"msg":"field required"}]}"#.utf8)) == nil && Catalog.detail(said(" ")) == nil,
              "The detail is shown as one tidy line of bounded length")
        check(Catalog.activity(Data(#"{"active_requests":1,"waiting_requests":2}"#.utf8)) == 3
              && Catalog.activity(Data(#"{"active_requests":0,"waiting_requests":0}"#.utf8)) == 0
              && Catalog.activity(Data(#"{"status":"ok"}"#.utf8)) == nil && Catalog.activity(Data("nope".utf8)) == nil,
              "Requests being answered and requests in the queue both count, and no answer is not zero")
        // What oMLX keeps for its live displays: a row for each request a model reads or writes.
        let busyNow = Data(#"""
            {"active_models":{"total_active_requests":3,"models":[
              {"id":"big","active_requests":3,"is_loading":false,
               "prefilling":[{"request_id":"a","processed":900,"total":24000,"speed":3154.4,"phase":"prefill"}],
               "generating":[{"request_id":"b","generated_tokens":50,"tokens_per_second":436.5},
                             {"request_id":"c","generated_tokens":9,"tokens_per_second":435.1},
                             {"request_id":"d","tokens_per_second":null},{"request_id":"e","tokens_per_second":-4},"junk"]},
              {"id":"idle","active_requests":0,"prefilling":[],"generating":[]},
              {"id":"reading","prefilling":[{"speed":12}],"generating":[]},
              {"id":"","generating":[{"tokens_per_second":9}]},
              {"generating":[{"tokens_per_second":9}]}, 7]}}
            """#.utf8)
        let paces = Catalog.pace(busyNow) ?? [:]
        check(paces.count == 2 && abs((paces["big"]?.generation ?? 0) - 871.6) < 0.001 && paces["big"]?.prompt == 3154.4
              && paces["reading"] == Pace(generation: 0, prompt: 12),
              "The speed of this moment is each model's replies added up and its prompts added up, and a model at rest is left out")
        check(Catalog.pace(Data(#"{"active_models":{"models":[]}}"#.utf8)) == [:] && Catalog.pace(Data(#"{"active_models":{}}"#.utf8)) == nil
              && Catalog.pace(Data(#"{"detail":"Not Found"}"#.utf8)) == nil && Catalog.pace(Data("nope".utf8)) == nil
              && Catalog.pace(Data(#"{"active_models":{"models":[{"id":"x","generating":[{"tokens_per_second":1e400}]}]}}"#.utf8)) != ["x": Pace(generation: .infinity)],
              "Nothing at work is an empty answer, and an answer that is not the list is none at all")

        // The same over HTTP, against a stand-in on a loopback port of its own.
        let stub = try StubServer()
        var local = LocalSettings()
        local.port = stub.port
        local.token = "test-key"
        stub.answers.withLock {
            $0 = ["GET /health": (200, #"{"status":"healthy","default_model":"big"}"#),
                  "GET /v1/models/status": (200, String(decoding: memory, as: UTF8.self)),
                  "GET /api/status": (200, #"{"status":"ok","active_requests":2,"waiting_requests":1,"models_loading":0}"#),
                  "POST /v1/models/idle/load": (200, #"{"status":"ok","model_id":"idle","message":"Loaded idle"}"#),
                  "POST /v1/models/huge/load": (507, #"{"detail":"Model 'huge' (60.00GB) does not fit under the memory ceiling (48.00GB)."}"#),
                  "POST /v1/models/big/unload": (202, #"{"status":"unloading","model_id":"big"}"#),
                  "POST /v1/models/idle/unload": (400, #"{"detail":"Model not loaded: idle"}"#),
                  "POST /v1/models/a%2Fb%3Fc%20d%23e/load": (409, #"{"detail":"Model 'a/b?c d#e' is already being loaded"}"#),
                  "POST /v1/models/moved/load": (307, "{}")]
        }
        let fetched = await Catalog.fetch("claude", settings: local)
        check(fetched.state == .ready && fetched.ceiling == 48 * gb && fetched.model("idle")?.size == 15 * gb
              && fetched.model("warming")?.loading == true, "The model list arrives with its memory figures")
        // A load answers only when the model is in memory. Three seconds is longer than any other request may take.
        stub.delays.withLock { $0 = ["POST /v1/models/idle/load": 3] }
        check(await Catalog.change(.load, "idle", settings: local) == .done, "A load is waited for, past the time other requests get")
        check(await Catalog.change(.load, "huge", settings: local)
              == .failed("Model 'huge' (60.00GB) does not fit under the memory ceiling (48.00GB)."), "507 arrives with oMLX's reason")
        var answers = [await Catalog.change(.unload, "big", settings: local), await Catalog.change(.unload, "idle", settings: local),
                       await Catalog.change(.unload, "gone", settings: local)]
        check(answers == [.pending, .done, .failed("Not Found")], "Unload: 202, 400 and 404 over HTTP")
        check(await Catalog.change(.load, "a/b?c d#e", settings: local) == .failed("Model 'a/b?c d#e' is already being loaded"),
              "The model id travels as one percent-encoded path segment")
        check(await Catalog.activity(settings: local) == 3, "Requests in flight are read from /api/status")
        // An error page can have the same fields. Read as an answer it would say nothing is in flight, and unload without asking.
        stub.answers.withLock { $0["GET /api/status"] = (503, #"{"active_requests":0,"waiting_requests":0}"#) }
        check(await Catalog.activity(settings: local) == nil, "An answer that is not 200 says nothing about requests")
        var asked = stub.asked.withLock { $0 }
        check(asked.filter { !$0.hasPrefix("GET /health") }.allSatisfy { $0.hasSuffix("| Authorization: Bearer test-key") }
              && asked.contains("GET /health") && asked.count == 10, "The key goes with every request except the health check")
        if case .failed(let text) = await Catalog.change(.load, "moved", settings: local) {
            check(text.contains("307") && !stub.asked.withLock { $0.contains { $0.contains("/elsewhere") } }, "A redirect is not followed")
        } else { fatalError("FAILED: A redirect is not followed") }
        stub.answers.withLock { $0["GET /admin/api/activity"] = (200, String(decoding: busyNow, as: UTF8.self)) }
        let paced = await Catalog.pace(settings: local)
        check(paced?["big"]?.prompt == 3154.4 && stub.asked.withLock { $0.last } == "GET /admin/api/activity | Authorization: Bearer test-key",
              "The speeds of this moment are read from /admin/api/activity, with the key")
        stub.answers.withLock { $0["GET /admin/api/activity"] = (401, String(decoding: busyNow, as: UTF8.self)) }
        let refused = await Catalog.pace(settings: local)
        stub.answers.withLock { $0["GET /admin/api/activity"] = nil }
        let absent = await Catalog.pace(settings: local)
        check(refused == nil && absent == nil, "An oMLX that refuses, or has no such list yet, says nothing about speed")
        asked = stub.asked.withLock { $0 }
        var remote = local
        remote.host = "192.168.1.20"
        answers = [await Catalog.change(.load, "idle", settings: remote), await Catalog.change(.unload, "idle", settings: remote)]
        var active = await Catalog.activity(settings: remote)
        let afar = await Catalog.pace(settings: remote)
        check(answers == [.failed("Use a local oMLX server"), .failed("Use a local oMLX server")] && active == nil && afar == nil
              && stub.asked.withLock { $0 } == asked, "Nothing is sent to a server that is not on this Mac")
        var gone = local
        gone.port = 1
        answers = [await Catalog.change(.load, "idle", settings: gone), await Catalog.change(.load, "idle", settings: nil)]
        active = await Catalog.activity(settings: gone)
        check(answers == [.failed("oMLX is not running"), .failed("Check oMLX settings and server response")] && active == nil,
              "A server that is not there, or settings that cannot be read, are said in the window's own words")
        stub.stop()

        // The window: what it shows and allows while a model is on its way in or out.
        let fake = FakeServer(parsed)
        let folder = temp.appendingPathComponent("Memory")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let window = PickerState(store: Store(temp.appendingPathComponent("memory-settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in fake.fetch() }, services: fake.services(inert))
        await window.refresh()
        window.choose(folder.path)
        window.pickModel("idle")
        await window.settled()
        func current(_ id: String) -> Model { window.catalog.model(id)! }
        func calls() -> [String] { fake.calls.withLock { $0 } }
        func press(_ letter: String) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)!
            _ = window.key(event)
        }
        check(window.facts(current("idle")) == ["On disk", "needs 15 of 48 GB"] && window.facts(current("big")) == ["Loaded", "22 of 48 GB"]
              && window.facts(current("huge")) == ["Too large", "needs 60 GB, limit 48 GB"] && window.facts(current("odd")) == ["On disk"]
              && window.facts(current("tiny")).first == "Unavailable", "The status row says where the model is and what it takes")
        var crowded = window.catalog
        crowded.used = 40 * gb
        window.apply(crowded)
        check(window.explanation(current("idle")).contains("Needs about 15 GB") && window.explanation(current("idle")).contains("40 GB in use")
              && window.explanation(current("idle")).contains("unload another model") && window.explanation(current("big")).contains("Uses 22 GB"),
              "Its tooltip adds what is in use, and that a load may push another model out")
        await window.refresh()
        check(window.enabled(.load) && window.title(.load) == "Load Model" && window.canChange(current("idle"))
              && !window.canChange(current("warming")) && !window.canChange(current("small"))
              && !window.explanation(current("idle")).contains("unload another"),
              "Load applies to a model on disk. One that is loading is left alone, and so is one too small for Claude Code")
        // oMLX does one thing at a time. An unload asked for while "warming" loads would wait behind that load,
        // longer than the app waits for an answer, and be reported as failed although oMLX still does it.
        let free = "Free the memory this model uses", wait = "oMLX is loading a model. Unload this one when that has finished."
        window.toggleLoaded("big")
        window.show(.models)
        window.highlightedModel = "big"
        press("l")
        window.show(.projects)
        check(!window.canChange(current("big")) && !window.canChange(current("tiny")) && window.hint(current("big")) == wait
              && window.hint(current("idle")) == "Load the model now" && window.hint(current("idle"), load: "Sooner") == "Sooner"
              && window.transitions.isEmpty && calls().isEmpty,
              "While oMLX loads a model, no other can be unloaded: not by the button, not by L, and the tooltip says why")
        // The rest is tried without that load, until the checks that are about it.
        func set(_ model: Model) { fake.catalog.withLock { list in list.models[list.models.firstIndex { $0.id == model.id }!] = model } }
        fake.catalog.withLock { $0.mark("warming", loaded: false) }
        await window.refresh()
        check(window.canChange(current("big")) && window.canChange(current("tiny")) && window.hint(current("big")) == free,
              "When the load has finished they can, also one too small for Claude Code, which can only be unloaded")

        // A load that takes a while.
        fake.held.withLock { $0 = true }
        window.perform(.load)
        check(window.transitions["idle"] == .loading && window.loading(current("idle")) && !window.canChange(current("idle"))
              && !window.enabled(.load) && window.progress(current("idle")) == "Loading… about 40 s left",
              "While it loads the row says so, with an estimate from oMLX's own measurements, and offers nothing")
        window.perform(.load)
        window.toggleLoaded("idle")
        window.perform(.load)
        window.toggleLoaded("big")
        try await Task.sleep(for: .milliseconds(60))
        check(calls() == ["load idle"] && window.enabled(.newChat) && window.transitions["idle"] == .loading
              && !window.canChange(current("big")) && window.hint(current("big")) == wait && window.canChange(current("huge")),
              "A second request for the same model is ignored, and so is an unload of another. A chat can still be started")
        fake.held.withLock { $0 = false }
        await window.settled()
        check(window.chosen?.loaded == true && window.chosen?.estimated == false && window.transitions.isEmpty
              && window.title(.load) == "Unload Model" && window.facts(current("idle")) == ["Loaded", "15 of 48 GB"] && window.notice.isEmpty,
              "Once it is loaded the row offers Unload, and the context window is no longer an estimate")
        for (code, words) in refusals {
            fake.script.withLock { $0 = [Catalog.outcome(.load, code: code, data: said(words))] }
            window.toggleLoaded("huge")
            await window.settled()
            check(window.notice == words && window.transitions.isEmpty && !current("huge").loaded && window.canChange(current("huge")),
                  "A load refused with \(code) shows oMLX's reason and leaves the model as it was")
        }

        // Unloading stops replies in flight, so it asks first when there are any.
        window.perform(.load)
        await window.settled()
        check(calls().last == "unload idle" && window.unloadRequest == nil && window.chosen?.loaded == false
              && window.title(.load) == "Load Model" && window.notice.isEmpty, "With nothing in flight, Unload unloads without asking")
        window.perform(.load)
        await window.settled()
        fake.active.withLock { $0 = 2 }
        window.perform(.load)
        await window.settled()
        // "big" and "tiny" are loaded too, and oMLX counts the requests for all of them together.
        check(window.unloadRequest == UnloadRequest(id: "idle", active: 2, shared: true) && window.transitions["idle"] == .checking
              && window.unloadRequest?.message == "oMLX is answering 2 requests right now. If any is for this model, unloading stops that reply, "
                  + "which can cut off a reply another app is waiting for."
              && !window.canChange(current("idle")) && calls().last == "load idle",
              "With requests in flight it asks in plain words, without saying they are this model's, and has sent nothing yet")
        window.cancelUnload()
        check(window.unloadRequest == nil && window.transitions.isEmpty && window.chosen?.loaded == true && calls().last == "load idle",
              "Cancel leaves the model loaded")
        window.perform(.load)
        await window.settled()
        window.confirmUnload()
        await window.settled()
        check(calls().last == "unload idle" && window.chosen?.loaded == false && window.unloadRequest == nil && window.transitions.isEmpty,
              "Unload in the question unloads")
        window.perform(.load)
        await window.settled()
        window.perform(.load)
        await window.settled()
        let question = window.unloadRequest
        let enter = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                     characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
        check(question != nil && !window.key(enter) && !window.key(escape) && window.unloadRequest == question && calls().last == "load idle",
              "While the question is up, Return and Escape are its own")
        window.cancelUnload()
        window.confirmUnload(question)
        window.confirmUnload(question)
        await window.settled()
        check(calls().suffix(2) == ["load idle", "unload idle"] && window.chosen?.loaded == false && window.transitions.isEmpty,
              "An answer counts even when the question was taken down a moment before it, and counts once when it comes twice")
        // The only loaded model: a request can only be its own.
        let others = [current("big"), current("tiny")]
        fake.catalog.withLock { $0.mark("big", loaded: false); $0.mark("tiny", loaded: false) }
        window.perform(.load)
        await window.settled()
        window.perform(.load)
        await window.settled()
        check(window.unloadRequest == UnloadRequest(id: "idle", active: 2)
              && window.unloadRequest?.message == "oMLX is answering 2 requests right now. Unloading the model stops any reply in progress, "
                  + "which can cut off a reply another app is waiting for.", "With one model loaded the question says what unloading stops")
        window.cancelUnload()
        fake.catalog.withLock { $0.unlisted = 1 }
        await window.refresh()
        window.perform(.load)
        await window.settled()
        check(window.unloadRequest == UnloadRequest(id: "idle", active: 2, shared: true), "A loaded helper or embedding model is another model")
        // A load that begins while the question is up: in oMLX's own window, or with the first prompt of a chat.
        let raised = window.unloadRequest
        var busy = window.catalog
        busy.models[busy.models.firstIndex { $0.id == "huge" }!].loading = true
        window.apply(busy)
        window.confirmUnload(raised)
        await window.settled()
        check(calls().last == "load idle" && window.chosen?.loaded == true && window.transitions.isEmpty && window.unloadRequest == nil
              && window.notice == "idle is still loaded: oMLX began to load a model. Unload when that has finished.",
              "An answer that arrives after oMLX began a load is not sent, and the window says so")
        // The same while oMLX is still being asked about its requests.
        fake.catalog.withLock { $0.unlisted = 0 }
        others.forEach(set)
        await window.refresh()
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        window.apply(busy)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(calls().last == "load idle" && window.transitions.isEmpty && window.unloadRequest == nil
              && window.notice.hasPrefix("idle is still loaded: oMLX began to load"), "Nor is an unload sent when the load began just before it")
        await window.refresh()

        // oMLX can take seconds to say what it is answering, and the window is not held meanwhile.
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        check(window.transitions["idle"] == .checking && window.unloadRequest == nil, "While oMLX is asked, the model is marked and nothing is shown")
        window.perform(.resume)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(window.screen == .chats && window.unloadRequest == nil && window.transitions.isEmpty && calls().last == "load idle"
              && window.notice == "idle is still loaded: oMLX may be answering a request. Choose Unload again to decide.",
              "A question whose screen has gone is not raised over another: the model stays, and a line says why")
        _ = window.key(escape)
        check(window.screen == .projects, "And the keys of that screen still work")
        let second = temp.appendingPathComponent("Memory two")
        try fm.createDirectory(at: second, withIntermediateDirectories: false)
        window.open([folder, second])
        await window.settled()
        let here = window.projects.first { $0.path == folder.path }!, there = window.projects.first { $0.path.hasSuffix("Memory two") }!
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        window.select(there)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(window.path == there.path && window.unloadRequest == nil && window.transitions.isEmpty && calls().last == "load idle"
              && window.notice.hasPrefix("idle is still loaded"), "The same when another project was selected meanwhile")
        window.select(here)
        fake.active.withLock { $0 = 0 }
        fake.asking.withLock { $0 = true }
        window.perform(.load)
        window.show(.models)
        fake.asking.withLock { $0 = false }
        await window.settled()
        check(calls().last == "unload idle" && window.chosen?.loaded == false && window.screen == .models && window.notice.isEmpty,
              "With nothing in flight there is no question, and the unload goes ahead wherever the window is by then")
        window.show(.projects)
        fake.active.withLock { $0 = 2 }
        window.perform(.load)
        await window.settled()
        fake.active.withLock { $0 = nil }
        window.perform(.load)
        await window.settled()
        check(window.unloadRequest?.id == "idle" && window.unloadRequest?.active == nil
              && window.unloadRequest?.message.contains("did not say") == true, "No answer about requests is not taken for none")
        check(UnloadRequest(id: "x", active: 1).message.contains("a request right now")
              && UnloadRequest(id: "x", active: 1, shared: true).message
                  == "oMLX is answering a request right now. If it is for this model, unloading stops that reply, which can cut off a reply another app is waiting for."
              && UnloadRequest(id: "x", active: nil, shared: true).message.contains("did not say whether it is answering a request. If one is for this model"),
              "One request is called one request, and with several models loaded it may be another's")
        check(UnloadRequest(id: "x", active: 1, chats: ["Codex"]).message.hasSuffix("stops any reply in progress, which can cut off a reply in your Codex chat.")
              && UnloadRequest(id: "x", active: 1, chats: ["Codex", "OpenCode", "Codex"]).message.hasSuffix("a reply in your Codex and OpenCode chats.")
              && UnloadRequest(id: "x", active: 1, chats: ["Pi", "Pi"]).message.hasSuffix("a reply in your Pi chats."),
              "The question names the harnesses of the running chats on that model, or else another app")
        window.show(.models)
        check(window.unloadRequest == nil && window.transitions.isEmpty && window.chosen?.loaded == true && calls().last == "load idle",
              "A question that loses its window is withdrawn")
        window.show(.projects)

        // 202: oMLX stops the replies first. The row says Unloading until the model has gone.
        fake.active.withLock { $0 = 0 }
        fake.script.withLock { $0 = [.pending] }
        fake.leaving.withLock { $0 = ("idle", 1) }
        window.perform(.load)
        try await Task.sleep(for: .milliseconds(250))
        check(window.unloading(current("idle")) && current("idle").loaded && !window.canChange(current("idle")),
              "After a 202 the model is still there and on its way out")
        await window.settled()
        check(!current("idle").loaded && window.transitions.isEmpty && window.notice.isEmpty, "It is shown as gone when oMLX reports it gone")
        window.perform(.load)
        await window.settled()
        fake.script.withLock { $0 = [.failed("Model still loading: idle")] }
        window.perform(.load)
        await window.settled()
        check(window.notice == "Model still loading: idle" && window.chosen?.loaded == true && window.transitions.isEmpty,
              "An unload that is refused says why and leaves the model loaded")

        // A load that began elsewhere: in oMLX's own window, or with the first prompt of a chat.
        set(model("warming"))
        await window.refresh()
        check(window.loading(current("warming")) && window.progress(current("warming"), at: now) == "Loading… about 10 s left"
              && window.progress(current("warming"), at: now.addingTimeInterval(25)) == "Loading… longer than usual",
              "A load started elsewhere shows the same line, counted from when oMLX began it")
        var unseen = window.catalog
        let index = unseen.models.firstIndex { $0.id == "huge" }!
        unseen.models[index].loading = true
        window.apply(unseen)
        check(window.loading(current("huge")) && window.progress(current("huge"), at: Date().addingTimeInterval(100)) == "Loading… about 50 s left",
              "Without a start time from oMLX, a load counts from when the window first saw it")
        check(PickerState.progress(elapsed: 0, usual: nil) == "Loading…" && PickerState.progress(elapsed: 5, usual: 0.4) == "Loading…"
              && PickerState.progress(elapsed: 0, usual: 37.5) == "Loading… about 40 s left"
              && PickerState.progress(elapsed: 3, usual: 60) == "Loading… about 1 min left"
              && PickerState.progress(elapsed: 0, usual: 200) == "Loading… about 3 min left"
              && PickerState.progress(elapsed: 36, usual: 37.5) == "Loading… about 5 s left"
              && PickerState.progress(elapsed: 90, usual: 37.5) == "Loading… longer than usual",
              "The estimate is a time, rounded, and admits when it has run out. It is never a percentage")
        fake.catalog.withLock { $0.mark("warming", loaded: false) }
        await window.refresh()

        // Load Model in the menu, and L in the model list.
        window.perform(.load)
        await window.settled()
        check(calls().last == "unload idle" && window.chosen?.loaded == false, "Load Model loads or unloads the selected project's model")
        window.show(.models)
        window.highlightedModel = "big"
        press("l")
        await window.settled()
        check(calls().last == "unload big" && window.screen == .models && !current("big").loaded, "In the model list, L acts on the highlighted model")
        let sent = calls().count
        window.modelSearching = true
        press("l")
        await window.settled()
        window.modelSearching = false
        check(calls().last == "unload big" && calls().count == sent, "L typed into the search loads nothing")
        window.show(.projects)
        window.apply(Catalog(state: .offline))
        check(!window.enabled(.load), "Without oMLX there is nothing to load")
        await window.refresh()
        window.saved[folder.path] = nil
        check(window.chosen == nil && !window.enabled(.load) && window.title(.load) == "Load Model", "Without a model the command is there, disabled")
    }

    /// "Start oMLX" runs oMLX's command-line tool. Here a stand-in is at the place the environment names.
    static func server(_ temp: URL) async throws {
        let note = temp.appendingPathComponent("omlx-cli-ran").path
        try "#!/bin/sh\n{ echo \"$@\"; /bin/pwd; test /dev/stdin -ef /dev/null && echo end; } > '\(note)'\n"
            .write(to: URL(fileURLWithPath: env["SHELLSTAR_OMLX_CLI"]!), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: env["SHELLSTAR_OMLX_CLI"]!)
        let window = PickerState(store: Store(temp.appendingPathComponent("server-settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        window.startServer()
        window.startServer()
        check(window.starting, "Start oMLX says that it is starting")
        for _ in 0 ..< 400 where window.starting { try await Task.sleep(for: .milliseconds(10)) }
        check((try? String(contentsOfFile: note, encoding: .utf8)) == "start\n/\nend\n" && !window.starting,
              "It runs oMLX's own tool once, in no project's folder, with nothing for it to read from the app's input")
    }

    // MARK: Git

    static func repositories(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("Git")
        func write(_ text: String, _ path: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func at(_ path: String) -> Repository? { Git.repository(root.appendingPathComponent(path).path) }
        try fm.createDirectory(at: root.appendingPathComponent("plain/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("repo/src/deep"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("empty/.git"), withIntermediateDirectories: true)
        try write("ref: refs/heads/main\n", "repo/.git/HEAD")
        try write("ref: refs/heads/feature/login\n", "slash/.git/HEAD")
        try write("8f3b2a91c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9\n", "detached/.git/HEAD")
        try write("ref: refs/heads/topic\n", "repo/.git/worktrees/tree/HEAD")
        try write("gitdir: \(root.path)/repo/.git/worktrees/tree\n", "tree/.git")
        try write("ref: refs/heads/vendored\n", "repo/.git/modules/lib/HEAD")
        try write("gitdir: ../.git/modules/lib\n", "repo/lib/.git")
        try write("not a head\n", "garbage/.git/HEAD")
        try write("nothing useful\n", "stray/.git")
        try write("ref: refs/heads/.invalid\n", "reftable/.git/HEAD")
        check(at("plain") == nil && at("plain/deep") == nil && at("missing") == nil, "A folder that is not in a repository shows nothing")
        check(at("repo") == Repository(branch: "main") && at("repo/src/deep") == Repository(branch: "main"),
              "The branch is read from .git/HEAD, also for a folder inside the repository")
        check(at("slash")?.branch == "feature/login", "A branch name keeps its slashes")
        check(at("detached") == Repository(branch: "8f3b2a9", detached: true), "A detached HEAD is shown as a short hash")
        check(at("tree")?.branch == "topic", "A worktree's .git file leads to its own HEAD")
        check(at("repo/lib")?.branch == "vendored", "So does a submodule's, by a relative path")
        check(at("garbage") == nil && at("stray") == nil && at("reftable") == nil && at("empty") == nil,
              "What cannot be read as a branch shows nothing")
        check(Git.head("ref: refs/heads/main") == Repository(branch: "main") && Git.head("ref:refs/tags/v1")?.branch == "refs/tags/v1"
              && Git.head(String(repeating: "a", count: 64))?.detached == true && Git.head("abc123") == nil && Git.head("") == nil,
              "HEAD is a branch, another ref, or a full hash, and anything else is not trusted")
        check(Repository(branch: "main").summary == "main" && Repository(branch: "main", changes: 0).summary == "main · no changes"
              && Repository(branch: "main", changes: 1).summary == "main · 1 change"
              && Repository(branch: "main", changes: 12).summary == "main · 12 changes",
              "The line names the branch and counts the changes, which are not all files: a new folder is one")

        // Finding git without running the stand-in that offers to install the developer tools.
        func script(_ name: String, _ body: String) throws -> String {
            try write("#!/bin/sh\n" + body + "\n", "bin/" + name)
            let path = root.appendingPathComponent("bin/" + name).path
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            return path
        }
        try write("notes", "bin/notes")
        let notes = root.appendingPathComponent("bin/notes").path, link = root.appendingPathComponent("bin/link").path
        try fm.createSymbolicLink(atPath: link, withDestinationPath: "/usr/bin/git")
        let record = root.appendingPathComponent("bin/arguments").path
        let three = try script("three", "{ printf '%s\\n' \"$@\"; env | grep '^GIT_' | sort; test /dev/stdin -ef /dev/null && echo end; }"
                               + " > '\(record)'\nprintf ' M a.swift\\n?? b.swift\\nR  c -> d\\n'")
        check(!Git.candidates.contains("/usr/bin/git") && Git.candidates.allSatisfy { $0.hasPrefix("/") && $0.hasSuffix("/bin/git") }
              && Git.candidates.contains("/Library/Developer/CommandLineTools/usr/bin/git") && Git.candidates.contains("/opt/homebrew/bin/git"),
              "/usr/bin/git is never asked: the Command Line Tools, Xcode and Homebrew are looked in directly")
        check(Git.tool(among: [root.path + "/bin/absent", notes, link, three, "/bin/sh"]) == three
              && Git.tool(among: [notes, link]) == nil && Git.tool(among: []) == nil,
              "The first real executable is taken, and a link back to /usr/bin/git is not one")
        let repo = root.appendingPathComponent("repo").path
        func recorded() -> [String] {
            defer { try? fm.removeItem(atPath: record) }
            return (try? String(contentsOfFile: record, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        }
        let question = ["--git-dir=\(repo)/.git", "--work-tree=\(repo)", "-c", "core.fsmonitor=false", "-c", "core.attributesFile=/dev/null",
                        "--no-optional-locks", "--attr-source=4b825dc642cb6eb9a060e54bf8d69288fbee4904",
                        "status", "--porcelain", "--untracked-files=all", "--ignore-submodules=dirty", "--", "."]
        var counted = await Git.changes(repo + "/src/deep", tool: three)
        check(counted == 3 && Array(recorded().prefix(question.count + 2)) == ["-C", repo + "/src/deep"] + question,
              "Changes are the lines of git status, asked for this folder, with the repository's own helper programs switched off")
        counted = await Git.changes(repo, tool: three)
        check(counted == 3 && Array(recorded().dropFirst(question.count + 2)) == ["GIT_NO_LAZY_FETCH=1", "GIT_TERMINAL_PROMPT=0", "end"]
              && env["GIT_AUTHOR_NAME"] == "Leftover",
              "git gets none of the app's own GIT_ variables, no fetching, no prompt, and nothing to read")
        let tree = root.appendingPathComponent("tree").path
        check(Git.question(tree)?.prefix(4) == ["-C", tree, "--git-dir=\(repo)/.git/worktrees/tree", "--work-tree=\(tree)"]
              && Git.question(root.path + "/plain") == nil && Git.question(root.path + "/stray") == nil,
              "git is told which repository to read, and is not asked where there is none")
        // A repository that belongs to someone else. git refuses those when it finds them itself.
        counted = await Git.changes(repo, tool: three, user: geteuid() + 1)
        check(counted == nil && recorded().isEmpty && Git.question(repo, user: geteuid() + 1) == nil,
              "A repository owned by another user is not handed to git")
        // Attributes that make git store other bytes than the file holds. Without them such a file reads as changed.
        check(["*.psd filter=lfs diff=lfs merge=lfs -text", "*.bat text eol=crlf", "*.c ident", "*.txt working-tree-encoding=UTF-16",
               "# note\n\n[attr]big filter=lfs\n*.bin big", "a\tfilter=crypt"].allSatisfy(Git.converts)
              && !["", "* text=auto", "*.sh text eol=lf", "*.png binary", "# *.psd filter=lfs", "filter=lfs", "ident -text",
                   "*.md diff=markdown merge=union", "*.x -filter !ident"].contains(where: Git.converts),
              "Attributes that convert a file are told from those that only describe it")
        let lfs = root.appendingPathComponent("lfs")
        try write("ref: refs/heads/main\n", "lfs/.git/HEAD")
        try write("* text=auto\n", "lfs/.gitattributes")
        counted = await Git.changes(lfs.path + "/src", tool: three)
        check(counted == 3 && !recorded().isEmpty, "A repository that only marks its text files is counted")
        try write("* text=auto\n*.psd filter=lfs diff=lfs merge=lfs -text\n", "lfs/.gitattributes")
        counted = await Git.changes(lfs.path + "/src", tool: three)
        check(counted == nil && recorded().isEmpty && Git.repository(lfs.path + "/src") == Repository(branch: "main"),
              "One that converts files shows its branch without a count, because the count would be wrong")
        let clean = try script("clean", "exit 0"), failing = try script("failing", "echo ' M a.swift'; exit 128")
        let many = try script("many", "yes ' M Sources/a-file-with-a-rather-long-name.swift' | head -n 40000")
        let slow = try script("slow", "exec sleep 30")
        var counts = [await Git.changes(repo, tool: clean), await Git.changes(repo, tool: failing), await Git.changes(repo, tool: many)]
        check(counts == [0, nil, 40000], "No lines is no changes, a refusal is no answer, and a long list is counted whole")
        counts = [await Git.changes(repo, tool: nil), await Git.changes(repo, tool: root.path + "/bin/absent")]
        check(counts == [nil, nil], "Without git there is no count")
        let clock = ContinuousClock()
        var start = clock.now
        let late = await Git.changes(repo, tool: slow, patience: .milliseconds(300))
        check(late == nil && clock.now - start < .seconds(3), "A git that takes too long is stopped")
        let abandoned = Task { await Git.changes(repo, tool: slow, patience: .seconds(20)) }
        try await Task.sleep(for: .milliseconds(150))
        start = clock.now
        abandoned.cancel()
        check(await abandoned.value == nil && clock.now - start < .seconds(3), "So is one whose project is no longer on show")
        if let real = Git.tool() {
            // git as the person would run it, without the app's switches, and with settings of its own
            // so that the owner's stay out of it.
            func git(_ folder: URL, lazy: Bool = false, _ arguments: String...) -> Bool {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: real)
                task.arguments = ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                                  "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=trunk", "-c", "protocol.file.allow=always"] + arguments
                task.environment = ["HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin",
                                    "GIT_NO_LAZY_FETCH": lazy ? "0" : "1"]
                task.standardInput = FileHandle.nullDevice
                task.standardOutput = FileHandle.nullDevice
                task.standardError = FileHandle.nullDevice
                do { try task.run() } catch { return false }
                task.waitUntilExit()
                return task.terminationStatus == 0
            }
            /// A repository with three committed files.
            func repository(_ name: String) throws -> URL {
                let made = root.appendingPathComponent(name)
                try fm.createDirectory(at: made.appendingPathComponent("docs"), withIntermediateDirectories: true)
                for name in ["a.txt", "b.txt", "docs/c.txt"] { try "x".write(to: made.appendingPathComponent(name), atomically: true, encoding: .utf8) }
                guard git(made, "init", "-q"), git(made, "add", "."), git(made, "commit", "-q", "-m", "one") else { fatalError("FAILED: git \(name)") }
                return made
            }
            let made = root.appendingPathComponent("made")
            try fm.createDirectory(at: made.appendingPathComponent("docs"), withIntermediateDirectories: true)
            for name in ["a.txt", "b.txt", "docs/c.txt"] { try "x".write(to: made.appendingPathComponent(name), atomically: true, encoding: .utf8) }
            check(git(made, "init", "-q") && Git.repository(made.path) == Repository(branch: "trunk")
                  && Git.repository(made.path + "/docs") == Repository(branch: "trunk"), "A repository made by the git on this Mac is read the same way")
            counts = [await Git.changes(made.path), await Git.changes(made.path + "/docs")]
            check(counts == [3, 1], "That git counts two new files and a new folder, and inside the folder only what is there")

            // A repository can name programs for git to run. Counting the changes of a folder that was just
            // dropped on the window must run none of them. Each case first shows that a plain `git status` does.
            let marker = root.appendingPathComponent("bin/ran").path
            // A filter copies what it is given. The other programs are only noted.
            let probe = "'" + (try script("probe", "echo ran >> '\(marker)'\ncat")) + "'"
            let once = "'" + (try script("once", "echo ran >> '\(marker)'")) + "'"
            func runs(_ action: () async -> Void) async -> Bool {
                try? fm.removeItem(atPath: marker)
                await action()
                return fm.fileExists(atPath: marker)
            }
            /// What the app counts there, whether that ran the program, and whether a plain `git status` runs it.
            func tried(_ folder: URL, lazy: Bool = false) async -> [String] {
                let plain = await runs { _ = git(folder, lazy: lazy, "status", "--porcelain") }
                var count: Int?
                let ours = await runs { count = await Git.changes(folder.path) }
                return [plain ? "plain git runs it" : "plain git does not run it", ours ? "the app runs it" : "the app does not",
                        count.map { "\($0) counted" } ?? "no count"]
            }
            func safe(_ count: String) -> [String] { ["plain git runs it", "the app does not", count] }
            /// The same size as before, so that only the contents can tell git the file has changed.
            func change(_ file: URL) throws { try "y".write(to: file, atomically: true, encoding: .utf8) }

            // A file watcher in the config, and a filter chosen by attributes in a folder below the top.
            var case1 = try repository("watched")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent("docs/.gitattributes"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "core.fsmonitor", probe)
            check(await tried(case1) == safe("1 counted"), "A file watcher named in the repository's config is not run")
            _ = git(case1, "config", "--unset", "core.fsmonitor")
            try "[core]\n\tfsmonitor = \(probe)\n".write(to: case1.appendingPathComponent(".git/more"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "include.path", "more")
            check(await tried(case1) == safe("1 counted"), "Nor one named in a file that the config includes")
            _ = git(case1, "config", "--unset", "include.path")
            _ = git(case1, "config", "filter.probe.clean", probe)
            try change(case1.appendingPathComponent("docs/c.txt"))
            check(await tried(case1) == safe("2 counted"), "Nor is a filter that a .gitattributes inside the folder chooses")
            // The same filter, chosen where git has no switch for it.
            case1 = try repository("private")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "filter.probe.clean", probe)
            try change(case1.appendingPathComponent("a.txt"))
            check(await tried(case1) == safe("no count") && Git.question(case1.path) == nil && Git.repository(case1.path)?.branch == "trunk",
                  "With attributes in the repository's own info folder git is not started at all, and the branch is still shown")
            try "".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            counts = [await Git.changes(case1.path)]
            check(counts == [1], "An empty file there is no reason to hold back")
            // A linked worktree shares that file with the repository it comes from.
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            let linked = root.appendingPathComponent("linked")
            _ = git(case1, "worktree", "add", "-q", linked.path, "-b", "side")
            try change(linked.appendingPathComponent("a.txt"))
            check(await tried(linked) == safe("no count") && Git.repository(linked.path)?.branch == "side",
                  "The same in a linked worktree, whose attributes are in the repository it shares")
            // The file that names the shared repository, read as git reads it: all of it but the line ends is the name.
            // Here the name ends in a Unicode line separator, and a folder without one has no attributes to find.
            let shared = root.appendingPathComponent("shared\u{2028}"), decoy = root.appendingPathComponent("shared")
            try fm.copyItem(at: case1.appendingPathComponent(".git"), to: shared)
            try fm.copyItem(at: shared, to: decoy)
            try fm.removeItem(at: decoy.appendingPathComponent("info/attributes"))
            let pointer = case1.appendingPathComponent(".git/worktrees/linked/commondir")
            try (shared.path + "\r\n").write(to: pointer, atomically: true, encoding: .utf8)
            check(await tried(linked) == safe("no count"), "The shared repository is the one git would take, to the letter")
            try (decoy.path + "\r\n").write(to: pointer, atomically: true, encoding: .utf8)
            counts = [await Git.changes(linked.path)]
            // Bytes that are not text are read as this mark. A folder that has the mark in its name is not where git would go.
            let marked = root.appendingPathComponent("shared\u{FFFD}")
            try fm.copyItem(at: decoy, to: marked)
            try (marked.path + "\n").write(to: pointer, atomically: true, encoding: .utf8)
            check(counts == [1] && Git.question(linked.path) == nil, "A name that may not be the one git reads is not followed")
            try "../..\n".write(to: pointer, atomically: true, encoding: .utf8)
            // The file that holds a person's own attributes, moved by the repository's config.
            case1 = try repository("moved")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/chosen"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "core.attributesFile", case1.path + "/.git/chosen")
            _ = git(case1, "config", "filter.probe.clean", probe)
            try change(case1.appendingPathComponent("a.txt"))
            check(await tried(case1) == safe("1 counted"), "An attributes file that the repository's config names is not read")
            // A submodule has a repository of its own, with its own attributes and filters.
            let outer = try repository("outer"), library = try repository("library")
            _ = git(outer, "submodule", "--quiet", "add", library.path, "lib")
            _ = git(outer, "commit", "-q", "-m", "two")
            let inner = outer.appendingPathComponent(".git/modules/lib")
            try "*.txt filter=probe\n".write(to: inner.appendingPathComponent("info/attributes"), atomically: true, encoding: .utf8)
            _ = git(outer.appendingPathComponent("lib"), "config", "filter.probe.clean", probe)
            try change(outer.appendingPathComponent("lib/a.txt"))
            check(await tried(outer) == safe("0 counted"), "git is not sent into a submodule, where that repository's settings would apply")
            check(await tried(outer.appendingPathComponent("lib")) == safe("no count"), "Asked for the submodule itself, its attributes hold git back")
            _ = git(outer.appendingPathComponent("lib"), "commit", "-q", "--allow-empty", "-m", "three")
            counts = [await Git.changes(outer.path)]
            check(counts == [1], "A submodule that is at another commit still counts as one change")

            // A hook runs when git writes down what it found. Nothing is written here.
            case1 = try repository("hooked")
            try "#!/bin/sh\necho ran >> '\(marker)'\n".write(to: case1.appendingPathComponent(".git/hooks/post-index-change"), atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: case1.path + "/.git/hooks/post-index-change")
            // A new date and the old contents: git reads the file, finds it unchanged and wants to note the date.
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86400)], ofItemAtPath: case1.path + "/a.txt")
            // The app first. It leaves the note unwritten, so the plain git after it still has it to write.
            var hooked: Int?
            let quiet = await runs { hooked = await Git.changes(case1.path) }
            let plain = await runs { _ = git(case1, "status", "--porcelain") }
            check(!quiet && hooked == 0 && plain, "A hook that a plain git status sets off is not run by the count")

            // A clone that left the files' contents behind fetches them when it needs them, through the
            // program its config names. Comparing a renamed file needs them.
            let source = root.appendingPathComponent("source"), partial = root.appendingPathComponent("partial")
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            let lines = (1 ... 200).map { "line \($0)" }.joined(separator: "\n")
            try lines.write(to: source.appendingPathComponent("long.txt"), atomically: true, encoding: .utf8)
            var prepared = git(source, "init", "-q") && git(source, "add", ".") && git(source, "commit", "-q", "-m", "one")
                && git(source, "config", "uploadpack.allowFilter", "true")
                && git(root, lazy: true, "clone", "-q", "--no-checkout", "--filter=blob:none", "file://" + source.path, partial.path)
                && git(partial, "read-tree", "HEAD") && git(partial, "rm", "-q", "--cached", "long.txt")
            try (lines + "\nand one more").write(to: partial.appendingPathComponent("renamed.txt"), atomically: true, encoding: .utf8)
            prepared = prepared && git(partial, "add", "renamed.txt") && git(partial, "config", "remote.origin.uploadpack", once)
            let fetching = await tried(partial, lazy: true)
            check(prepared && fetching == safe("no count"),
                  "A clone without its files' contents does not fetch them through the program its config names")

            // git is told which repository to read. Left to search, it can find another one than the app looked at.
            case1 = try repository("around")
            try "*.txt filter=probe\n".write(to: case1.appendingPathComponent(".git/info/attributes"), atomically: true, encoding: .utf8)
            _ = git(case1, "config", "filter.probe.clean", probe)
            // A folder inside with a `.git` that has a HEAD and nothing else. The app reads a branch there, git walks on up.
            try write("ref: refs/heads/decoy\n", "around/docs/.git/HEAD")
            try change(case1.appendingPathComponent("docs/c.txt"))
            check(await tried(case1.appendingPathComponent("docs")) == safe("no count") && Git.repository(case1.path + "/docs")?.branch == "decoy",
                  "A .git that git itself would pass over does not send it to the repository above")
            // A link inside a harmless repository that leads to a folder of that one. git goes by where the link leads.
            let host = try repository("host")
            try fm.createDirectory(at: case1.appendingPathComponent("deep"), withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: host.appendingPathComponent("way"), withDestinationURL: case1.appendingPathComponent("deep"))
            check(await tried(host.appendingPathComponent("way")) == safe("1 counted") && Git.repository(host.path + "/way")?.branch == "trunk",
                  "Nor does a link in the path: the count is of the repository the folder is in")
            // A config that says the files are somewhere else.
            let other = root.appendingPathComponent("elsewhere")
            try fm.createDirectory(at: other, withIntermediateDirectories: false)
            for name in ["one", "two", "three"] { try "x".write(to: other.appendingPathComponent(name), atomically: true, encoding: .utf8) }
            _ = git(host, "config", "core.worktree", other.path)
            counts = [await Git.changes(host.path)]
            check(counts == [1], "A config that points at another folder does not get that folder counted")
        } else {
            print("SKIP  No git on this Mac: the count against a real repository was not checked")
        }

        // The window: the branch at once, the count when git has answered.
        let known = Shared<[String: (Repository?, Int?)]>([:])
        /// git that takes its time over one folder, and whether it has been asked.
        let held = Shared(""), waiting = Shared(false)
        var services = inert
        services.repository = { known.get()[$0]?.0 }
        services.changes = { path in
            while held.get() == path {
                waiting.set(true)
                try? await Task.sleep(for: .milliseconds(5))
            }
            return known.get()[path]?.1
        }
        let a = repo, b = root.appendingPathComponent("plain").path, c = root.appendingPathComponent("detached").path
        known.set([a: (Repository(branch: "main"), 3), c: (Repository(branch: "8f3b2a9", detached: true), nil)])
        let window = PickerState(store: Store(temp.appendingPathComponent("git-settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in Catalog(state: .offline) }, services: services)
        window.open([a, b, c].map { URL(fileURLWithPath: $0) })
        await window.settled()
        check(window.path == a && window.repository == Repository(branch: "main", changes: 3)
              && window.repository?.summary == "main · 3 changes", "The selected project shows its branch and its changes")
        window.select(Project(path: b))
        await window.settled()
        check(window.repository == nil, "A plain folder shows neither")
        window.select(Project(path: c))
        await window.settled()
        check(window.repository == Repository(branch: "8f3b2a9", detached: true) && window.repository?.summary == "8f3b2a9",
              "Without git, or when git does not answer, only the branch is shown")
        known.update { $0[a] = (Repository(branch: "main"), 5) }
        window.select(Project(path: a))
        check(window.repository == Repository(branch: "main", changes: 3), "Coming back to a project shows at once what was last known")
        await window.settled()
        check(window.repository?.changes == 5, "Then it shows what git says now")
        known.update { $0[a] = (Repository(branch: "release"), 0) }
        window.reload()
        await window.settled()
        check(window.repository?.summary == "release · no changes", "Reload reads the branch again")
        // git can take seconds over a large repository, and the selection does not wait for it.
        held.set(a)
        known.update { $0[a] = (Repository(branch: "release"), 9) }
        window.reload()
        for _ in 0 ..< 400 where !waiting.get() { try await Task.sleep(for: .milliseconds(5)) }
        window.select(Project(path: c))
        await window.settled()
        held.set("")
        try await Task.sleep(for: .milliseconds(80))
        check(waiting.get() && window.path == c && window.repository == Repository(branch: "8f3b2a9", detached: true),
              "A count that arrives after another project was selected is not shown for that one")
        window.select(Project(path: a))
        await window.settled()
        check(window.repository == Repository(branch: "release", changes: 9), "It is counted again when its project is selected")
        // A chat in the project changed a file while its details were shown. Selecting it again counts again.
        known.update { $0[a] = (Repository(branch: "release"), 10) }
        window.select(Project(path: a))
        await window.settled()
        check(window.repository?.changes == 10, "Selecting the project that is shown counts its changes again")
        known.update { $0[a] = nil }
        window.reload()
        await window.settled()
        check(window.repository == nil, "A repository that is gone is no longer shown")
    }

    // MARK: Typical speed

    static func usage(_ temp: URL, catalog: Catalog) async throws {
        let dir = temp.appendingPathComponent("usage")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        func sql(_ url: URL, _ statements: String) {
            var database: OpaquePointer?
            precondition(sqlite3_open(url.path, &database) == SQLITE_OK
                         && sqlite3_exec(database, statements, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(database)))
            sqlite3_close(database)
        }
        // The table as oMLX 0.8.6 creates it.
        let layout = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE model_usage_hourly (timestamp_hour INTEGER NOT NULL, model_id TEXT NOT NULL, requests INTEGER NOT NULL,
                prompt_tokens INTEGER NOT NULL, completion_tokens INTEGER NOT NULL, cached_tokens INTEGER NOT NULL,
                prefill_seconds REAL NOT NULL, generation_seconds REAL NOT NULL, request_seconds REAL NOT NULL,
                timed_requests INTEGER NOT NULL, PRIMARY KEY (timestamp_hour, model_id)) WITHOUT ROWID;
            """
        let hour = Int(now.timeIntervalSince1970) / 3600 * 3600
        func row(_ hoursAgo: Int, _ model: String, prompt: Int, completion: Int, cached: Int, prefill: Double, generation: Double) -> String {
            "INSERT INTO model_usage_hourly VALUES (\(hour - hoursAgo * 3600), '\(model)', 4, \(prompt), \(completion), \(cached), "
                + "\(prefill), \(generation), \(prefill + generation), 4);"
        }
        let history = dir.appendingPathComponent("usage.sqlite3")
        sql(history, layout + [
            row(2, large, prompt: 50000, completion: 3000, cached: 40000, prefill: 20, generation: 60),
            row(30, large, prompt: 8000, completion: 1200, cached: 2000, prefill: 12, generation: 40),
            row(24 * 30, large, prompt: 1, completion: 100000, cached: 0, prefill: 1, generation: 100),
            row(1, "brief", prompt: 900, completion: 150, cached: 0, prefill: 1, generation: 3),
            row(24 * 9, "last-month", prompt: 90000, completion: 9000, cached: 0, prefill: 90, generation: 90),
            row(5, "smaller", prompt: 400, completion: 800, cached: 300, prefill: 0.5, generation: 20),
        ].joined() + "PRAGMA wal_checkpoint(TRUNCATE);")
        let week = now.addingTimeInterval(-7 * 86400)
        let expected = [large: Speed(generation: 42, prompt: 500), "smaller": Speed(generation: 40)]
        check(Usage.rate(tokens: 4200, seconds: 100) == 42 && Usage.rate(tokens: 4200, seconds: 9) == nil
              && Usage.rate(tokens: 150, seconds: 100) == nil && Usage.rate(tokens: 0, seconds: 0) == nil,
              "Speed is tokens over seconds, and too little timed work is no speed")
        check(Usage.speeds(at: history, since: week) == expected,
              "A week of generation per model: old hours and thin data are left out, and prompt speed leaves out cached tokens")
        // oMLX removes the write-ahead log each time it closes the file. That is the state the app usually finds.
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: history.path + suffix) }
        let before = try Data(contentsOf: history)
        check(Usage.speeds(at: history, since: week) == expected, "The history is read the same without its write-ahead log")
        check(try Data(contentsOf: history) == before && fm.contentsOfDirectory(atPath: dir.path) == ["usage.sqlite3"],
              "Reading changes nothing in the history and leaves nothing beside it")
        // oMLX writing in the moment the file is read as it stands: the answer could be half old and half new.
        let caught = Usage.speeds(at: history, since: week) {
            try? fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: history.path)
        }
        check(caught.isEmpty && Usage.speeds(at: history, since: week) == expected,
              "A history that changed while it was read gives no answer that time, and the next reading has it")
        // While oMLX has the file open, its log and the log's index lie beside it, and the last hour is only in the log.
        let live = dir.appendingPathComponent("live/usage.sqlite3"), left = dir.appendingPathComponent("left/usage.sqlite3")
        for url in [live, left] { try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: false) }
        try fm.copyItem(at: history, to: live)
        var writer: OpaquePointer?
        precondition(sqlite3_open(live.path, &writer) == SQLITE_OK && sqlite3_exec(writer, "PRAGMA wal_autocheckpoint=0;"
            + row(1, "fresh", prompt: 9000, completion: 3000, cached: 0, prefill: 30, generation: 60), nil, nil, nil) == SQLITE_OK)
        func beside(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []).sorted() }
        check(beside(live) == ["usage.sqlite3", "usage.sqlite3-shm", "usage.sqlite3-wal"]
              && Usage.speeds(at: live, since: week)["fresh"] == Speed(generation: 50, prompt: 300),
              "While oMLX has the history open, what it has only logged so far is read too")
        // A log without its index, as a crash or a copy leaves it. A connection that finds one makes the index.
        for suffix in ["", "-wal"] { try fm.copyItem(atPath: live.path + suffix, toPath: left.path + suffix) }
        check(Usage.speeds(at: left, since: week) == expected && beside(left) == ["usage.sqlite3", "usage.sqlite3-wal"],
              "A log left behind without its index is not opened: the file is read as it stands, and nothing is created beside it")
        sqlite3_close(writer)
        check(Speed(generation: 42.4).text == "42 tok/s" && Speed(generation: 8.46).text == "8.5 tok/s"
              && Speed(generation: 99.6).text == "100 tok/s", "Speeds are rounded to what the eye can use")
        let absent = dir.appendingPathComponent("absent.sqlite3"), other = dir.appendingPathComponent("other.sqlite3")
        let narrow = dir.appendingPathComponent("narrow.sqlite3"), junk = dir.appendingPathComponent("junk.sqlite3")
        sql(other, "CREATE TABLE something_else (a);")
        sql(narrow, "CREATE TABLE model_usage_hourly (timestamp_hour INTEGER, model_id TEXT, completion_tokens INTEGER);"
            + "INSERT INTO model_usage_hourly VALUES (\(hour), 'x', 5000);")
        try Data(String(repeating: "not a database ", count: 400).utf8).write(to: junk)
        check(Usage.speeds(at: absent, since: week).isEmpty && !fm.fileExists(atPath: absent.path), "No history shows nothing and creates nothing")
        check([other, narrow, junk].allSatisfy { Usage.speeds(at: $0, since: week).isEmpty },
              "A history without the table, without a column, or that is not a database shows nothing")
        check(Usage.database.lastPathComponent == "usage.sqlite3" && Usage.database.deletingLastPathComponent().path == temp.path,
              "The history is looked for beside oMLX's settings, wherever those were said to be")

        // The line under a chat asks how fast a model is right now. Ten past noon, so that "today" is the same on every run.
        let lately = dir.appendingPathComponent("lately.sqlite3")
        let noon = Calendar.current.startOfDay(for: now).addingTimeInterval(12 * 3600 + 600)
        let noonHour = Int(noon.timeIntervalSince1970) / 3600 * 3600
        func at(_ hoursAgo: Int, _ model: String, prompt: Int, completion: Int, cached: Int, prefill: Double, generation: Double) -> String {
            "INSERT INTO model_usage_hourly VALUES (\(noonHour - hoursAgo * 3600), '\(model)', 4, \(prompt), \(completion), \(cached), "
                + "\(prefill), \(generation), \(prefill + generation), 4);"
        }
        sql(lately, layout + [
            at(0, "now", prompt: 5000, completion: 300, cached: 1000, prefill: 2, generation: 4),
            at(1, "now", prompt: 100, completion: 1000, cached: 0, prefill: 1, generation: 100),
            at(1, "before", prompt: 100, completion: 100, cached: 100, prefill: 1, generation: 5),
            at(0, "thin", prompt: 10, completion: 10, cached: 0, prefill: 0, generation: 1),
            at(1, "thin", prompt: 10, completion: 90, cached: 0, prefill: 0, generation: 3),
            at(6, "morning", prompt: 4000, completion: 600, cached: 0, prefill: 4, generation: 30),
            at(20, "yesterday", prompt: 4000, completion: 600, cached: 0, prefill: 4, generation: 30),
            at(0, "silent", prompt: 4000, completion: 0, cached: 0, prefill: 4, generation: 5),
        ].joined() + "PRAGMA wal_checkpoint(TRUNCATE);")
        check(Usage.recent(at: lately, now: noon) == ["now": Speed(generation: 75, prompt: 2000), "before": Speed(generation: 20),
                                                       "thin": Speed(generation: 25), "morning": Speed(generation: 20, prompt: 1000)],
              "Right now is the hour that runs, else since the hour before, else today: a few seconds of generation are enough, and yesterday is not now")
        check(Usage.recent(at: history, now: now)["brief"] == Speed(generation: 50, prompt: 900) && Usage.speeds(at: history, since: week)["brief"] == nil,
              "Three seconds of work an hour ago are a speed for right now and too little for a typical one")
        check(Usage.recent(at: absent).isEmpty && !fm.fileExists(atPath: absent.path) && [other, narrow, junk].allSatisfy { Usage.recent(at: $0).isEmpty },
              "And without a history that can be read there is no speed for right now either")

        var services = inert
        services.speeds = { _ in Usage.speeds(at: history, since: week) }
        let window = PickerState(store: Store(dir.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in catalog }, services: services)
        window.catalog = catalog
        window.reload()
        await window.settled()
        let first = catalog.model(large)!, second = catalog.model(medium)!
        check(window.speed(first)?.text == "42 tok/s" && window.speed(second)?.text == "40 tok/s" && window.speed(catalog.model("mini")!) == nil,
              "A model's speed is found by its id or its alias")
        check(window.facts(first) == ["Loaded", "24 of 48 GB", "42 tok/s"] && window.explanation(first).contains("generates 42 tokens a second")
              && window.explanation(first).contains("reads 500"), "The selected model's row ends with its typical speed")
    }
}

// MARK: - Built-in terminal
//
// The checks for chats that run in the window. The real launcher script, Claude Code and oMLX are never
// run: a stand-in script does what a file in the project folder tells it, the shell is /bin/sh, which
// reads no one's files, the home folder is a throwaway, and the terminal views sit in a window that is
// never put on screen. A terminal that is not on screen draws nothing, so everything is checked as text.

extension Tests {
    /// The stand-in for Shellstar.command. It notes what it was started with, then does what the folder's plan says.
    nonisolated static let stub = #"""
    #!/bin/sh
    printf '%s\0' "$@" > "$3/args"
    env > "$3/env"
    pwd -P > "$3/cwd"
    echo $$ > "$3/pid"
    . "$3/plan"
    """#
    /// Does what it is told on its input, one word a line.
    nonisolated static let console = #"""
    echo READY
    while IFS= read -r cmd; do
      case "$cmd" in
        bell) printf '\a' ;;
        n9) printf '\033]9;Build finished\007' ;;
        n99) printf '\033]99;i=1;Build finished\033\\' ;;
        n777) printf '\033]777;notify;Claude;Done\007' ;;
        s-idle) printf '\033]7501;state=idle:app=claude-code\007' ;;
        s-work) printf '\033]7501;state=working:app=claude-code\007' ;;
        s-done) printf '\033]7501;state=done:app=claude-code\007' ;;
        s-error) printf '\033]7501;state=error:app=claude-code\007' ;;
        s-ask) printf '\033]7501;state=blocked:app=claude-code:kind=question:msg=YW5zd2VyOiBXaGljaCBjb2xvdXI/\007' ;;
        s-permit) printf '\033]7501;state=blocked:app=claude-code:kind=permission:msg=YXBwcm92ZSBCYXNoOiBlY2hvIGhp\007' ;;
        title) printf '\033]2;evil\342\200\256exe.txt\302\205next   line\007' ;;
        long) printf '\033]2;'; printf 'A%.0s' $(seq 1 10000); printf '\007' ;;
        quit) exit 0 ;;
        x-*) exit "${cmd#x-}" ;;
      esac
      echo "did:$cmd"
    done
    """#

    static func until(_ limit: Duration = .seconds(15), _ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), deadline = clock.now + limit
        while !done() {
            if clock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }
    /// Everything the terminal holds, scrollback included, as text.
    static func screen(_ chat: OpenChat) -> String {
        String(decoding: chat.view.getBufferAsData(), as: UTF8.self).replacingOccurrences(of: "\0", with: " ")
    }
    static func number(_ folder: URL, _ file: String) -> pid_t? {
        (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8))
            .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    /// No longer running. A process that has exited and waits to be collected counts as gone.
    static func gone(_ pid: pid_t?) -> Bool {
        guard let pid else { return false }
        return ProcessTree.entry(pid).map(\.zombie) ?? true
    }
    /// Puts a terminal where the window would: in a container, in a window that is never shown.
    static func host(_ chat: OpenChat, in terminals: OpenChats) -> (NSWindow, TerminalContainer) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let container = TerminalContainer(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView = container
        container.show(chat, view: chat.view, theme: terminals.theme)
        return (window, container)
    }
    /// How many pseudo-terminals this process holds open, counted by their controlling ends.
    static func masters() -> Int {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return (0 ..< min(getdtablesize(), 4096)).count { fcntl($0, F_GETPATH, &path) == 0 && strcmp(path, "/dev/ptmx") == 0 }
    }
    static func resident() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.resident_size) : 0
    }

    static func terminal(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("terminal")
        let throwaway = root.appendingPathComponent("home")
        try fm.createDirectory(at: throwaway, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        func project(_ name: String, _ plan: String) throws -> URL {
            let url = root.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            try plan.write(to: url.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
            return url
        }
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "0.4.0"
        // What an app that was started from another terminal would have, and must not pass on.
        setup.environment = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "SHELLSTAR_KEEP": "kept", "TERM": "dumb",
                             "TERM_PROGRAM": "Apple_Terminal", "TERM_PROGRAM_VERSION": "455", "TERM_SESSION_ID": "w0t0p0:1",
                             "ITERM_SESSION_ID": "w0t1p0", "KITTY_WINDOW_ID": "3", "COLUMNS": "80", "SHELLSTAR_EMBEDDED": "0"]

        // MARK: What is decided without a process

        let zsh = ChatShell.named("/bin/zsh"), bash = ChatShell.named("/bin/bash")
        let command = ["/a b/Shellstar.command", "--native", "new", "/p", "m", "claude"]
        check(zsh.arguments(command) == ["-l", "-i", "-c", "exec \"$@\"", "zsh"] + command
              && bash.path == "/bin/bash" && bash.arguments(command) == ["-l", "-i", "-c", "exec \"$@\"", "bash"] + command,
              "zsh and bash run the script as an interactive login shell, with the command as positional parameters")
        check(ChatShell(path: "/opt/homebrew/bin/fish").arguments(command) == ["-l", "-i", "-c", "exec $argv", "--"] + command,
              "fish takes the same command through $argv")
        check(ChatShell.named("/bin/tcsh") == zsh && ChatShell.named(nil) == zsh && ChatShell.named("/nowhere/zsh") == zsh
              && ChatShell.named("bash") == zsh && ChatShell.named("/bin/sh") == zsh && ChatShell.account.flags == ["-l", "-i"],
              "Any other shell, and one that is not there, gives way to /bin/zsh")

        let made = ChatEnvironment.make(setup.environment, version: "0.4.0", language: "sl_SI.UTF-8")
        check(made["TERM"] == "xterm-256color" && made["COLORTERM"] == "truecolor" && made["TERM_PROGRAM"] == "Shellstar"
              && made["TERM_PROGRAM_VERSION"] == "0.4.0" && made["SHELLSTAR_EMBEDDED"] == "1" && made["LANG"] == "sl_SI.UTF-8",
              "A chat is told which terminal it runs in, and that the app shows the end itself")
        let foreign = ["TERMINFO", "TERMINFO_DIRS", "TERMCAP", "ITERM_PROFILE", "LC_TERMINAL", "LC_TERMINAL_VERSION", "VTE_VERSION", "WINDOWID",
                       "TMUX", "TMUX_PANE", "STY", "LINES", "KITTY_PID", "WEZTERM_PANE", "GHOSTTY_BIN_DIR", "ALACRITTY_SOCKET", "WARP_IS_LOCAL_SHELL_SESSION",
                       "KONSOLE_VERSION"]
        let dressed = ChatEnvironment.make(Dictionary(uniqueKeysWithValues: foreign.map { ($0, "x") }).merging(["KEEP": "1", "TERMINAL_EMULATOR": "kept"]) { $1 },
                                           version: "0.4.0", language: "x")
        check(foreign.allSatisfy { dressed[$0] == nil } && dressed["KEEP"] == "1" && dressed["TERMINAL_EMULATOR"] == "kept",
              "tmux, screen, iTerm, kitty, WezTerm, Ghostty, Alacritty, Warp and Konsole leave no trace in a chat's environment")
        check(made["TERM_SESSION_ID"] == nil && made["ITERM_SESSION_ID"] == nil && made["KITTY_WINDOW_ID"] == nil && made["COLUMNS"] == nil
              && made["SHELLSTAR_KEEP"] == "kept" && made["HOME"] == throwaway.path && made["PATH"] == "/usr/bin:/bin",
              "Another terminal's identity is not passed on, and everything else is")
        check(ChatEnvironment.make(["LANG": "de_DE.UTF-8"], version: "0.4.0", language: "x")["LANG"] == "de_DE.UTF-8"
              && ChatEnvironment.make(["LC_ALL": "C"], version: "0.4.0", language: "x")["LANG"] == nil
              && ChatEnvironment.make(["LANG": ""], version: "0.4.0", language: "x")["LANG"] == "x"
              && ChatEnvironment.language(Locale(identifier: "sl_SI")) == "sl_SI.UTF-8"
              && ChatEnvironment.language(Locale(identifier: "xx_QQ")) == "en_US.UTF-8",
              "A UTF-8 locale is set only when the app has none")
        check(ChatEnvironment.list(["B": "2", "A": "1=1"]) == ["A=1=1", "B=2"], "The environment is handed over as KEY=VALUE in a fixed order")

        let plain = try project("Plain", "exit 0")
        func refused(_ mode: ChatMode, _ path: String, _ model: String, _ session: String? = nil, with other: ChatSetup? = nil) -> LauncherError? {
            do { _ = try ChatLaunch.make(mode: mode, path: path, model: model, session: session, setup: other ?? setup); return nil }
            catch { return error as? LauncherError }
        }
        let session = sample[0].id
        var absent = setup, locked = setup, directory = setup
        absent.script = { nil }
        let dull = root.appendingPathComponent("dull.command")
        try stub.write(to: dull, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dull.path)
        locked.script = { dull.path }
        directory.script = { root.path }
        check(refused(.new, plain.path, large, with: absent) == .script && refused(.new, plain.path, large, with: locked) == .script
              && refused(.new, plain.path, large, with: directory) == .script,
              "A script that is missing, not executable or a folder starts nothing")
        check(refused(.new, plain.path, "-rf") == .invalid && refused(.new, plain.path, "") == .invalid
              && refused(.new, plain.path, "a\nb") == .invalid && refused(.new, "relative", large) == .invalid
              && refused(.new, plain.path + "\u{7}", large) == .invalid && refused(.resume, plain.path, large, "not-a-uuid") == .invalid
              && refused(.new, plain.path, large, session) == .invalid && refused(.continue, plain.path, large, session) == .invalid,
              "A model that reads as an option, a control character, a relative folder and a stray session are refused")
        check(refused(.new, root.appendingPathComponent("Gone").path, large) == .missing && refused(.new, script.path, large) == .missing,
              "A folder that is gone, or a file in its place, starts nothing")
        let resumed = try ChatLaunch.make(mode: .resume, path: plain.path, model: large, session: session, setup: setup)
        check(resumed.executable == "/bin/sh" && resumed.directory == plain.path && resumed.start == throwaway.path
              && (try? ChatLaunch.make(mode: .new, path: plain.path, model: large, setup: { var bare = setup; bare.environment["HOME"] = "relative"; return bare }()))?.start == "/"
              && resumed.arguments == ["-c", "exec \"$@\"", "sh", script.path, "--native", "resume", plain.path, large, "claude", session]
              && resumed.environment.contains("SHELLSTAR_EMBEDDED=1") && resumed.environment == resumed.environment.sorted(),
              "A launch is the shell, the script and its arguments one by one, the folder and the environment")
        func unfit(_ mode: ChatMode, _ tool: String, _ session: String? = nil) -> LauncherError? {
            do { _ = try ChatLaunch.make(mode: mode, path: plain.path, model: large, tool: tool, session: session, setup: setup); return nil }
            catch { return error as? LauncherError }
        }
        let goingOn = try ChatLaunch.make(mode: .continue, path: plain.path, model: large, tool: "codex", setup: setup)
        check(Array(goingOn.arguments.suffix(5)) == ["--native", "continue", plain.path, large, "codex"]
              && unfit(.new, "codex") == nil && unfit(.resume, "codex") == nil && unfit(.new, "newcomer") == nil,
              "Another harness is handed over by its name, after the model")
        let byID = try ChatLaunch.make(mode: .resume, path: plain.path, model: large, tool: "codex", session: session, setup: setup)
        let spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9"
        let bySes = try ChatLaunch.make(mode: .resume, path: plain.path, model: large, tool: "opencode", session: spoken, setup: setup)
        check(Array(byID.arguments.suffix(6)) == ["--native", "resume", plain.path, large, "codex", session]
              && Array(bySes.arguments.suffix(6)) == ["--native", "resume", plain.path, large, "opencode", spoken],
              "Codex and OpenCode are handed one chat by its id as well, each by an id of its own kind")
        check(unfit(.resume, "codex", spoken) == .invalid && unfit(.resume, "opencode", session) == .invalid && unfit(.resume, "hermes", session) == .invalid
              && unfit(.new, "codex", session) == .invalid && unfit(.continue, "openclaw") == .invalid
              && unfit(.resume, "opencode") == .invalid && unfit(.continue, "newcomer") == .invalid
              && ["Codex", "codex_app", "claude_desktop", "dsh", "", "--help", "../claude", "co dex", "claude\n"].allSatisfy { unfit(.new, $0) == .invalid },
              "A harness without such a way to start, a desktop app and a name oMLX could not take start nothing")
        check(ChatCall().said(of: "Codex") == ChatCall(headline: "Codex is waiting for you") && ChatCall().said(of: "Codex").plain
              && ChatCall.done.said(of: "Pi").headline == "Pi is done" && ChatCall().said(of: "Claude Code") == ChatCall()
              && ChatActivity.call(kind: "permission", message: "approve Bash: ls").said(of: "Hermes Agent")
                  == ChatCall(headline: "Hermes Agent asks for permission", text: "approve Bash: ls")
              && ChatCall(headline: "Something else", text: "x").said(of: "Codex").headline == "Something else",
              "What a waiting chat says names the harness that runs in it")
        let ringing = OpenChat.still(folder: plain.path, model: large, tool: "codex", phase: .running, attention: true)
        check(ringing.subtitle == "Codex is waiting for you" && ringing.harness.id == "codex"
              && OpenChat.still(folder: plain.path, model: large, tool: "hermes", phase: .ended(1)).outcome == "Hermes Agent stopped (exit code 1)"
              && OpenChat.still(folder: plain.path, model: large, phase: .ended(1)).outcome == "Claude Code stopped (exit code 1)"
              && OpenChat.still(folder: plain.path, model: large, tool: "pi", phase: .ended(128 + SIGKILL)).outcome == "Pi stopped (SIGKILL)"
              && OpenChat.still(folder: plain.path, model: large, phase: .ended(130)).outcome == "Chat ended",
              "A chat knows its harness: the sidebar and the bar under an ended chat call it by its name")
        check(ChatMode(rawValue: "continue") == .continue && ChatMode(rawValue: "new")?.label == "New chat"
              && ChatMode.continue.label == "Continued chat" && ChatMode.resume.label == "Resumed chat" && ChatMode(rawValue: "menu") == nil,
              "The three ways to start a chat, and what each is called until it has a title")

        check(TerminalText.plain("  Fix\tthe \n\n build\u{7}  ") == "Fix the build" && TerminalText.plain("\u{1B}[31mred\u{1B}[0m") == "[31mred [0m"
              && TerminalText.plain("evil\u{202E}txt.exe\u{200B}\u{2066}!") == "eviltxt.exe!" && TerminalText.plain("a\u{2028}b\u{85}c") == "a b c"
              && TerminalText.plain("👨‍👩‍👧 Družina š") == "👨‍👩‍👧 Družina š" && TerminalText.plain("") == "" && TerminalText.plain("\u{0}\u{1}") == "",
              "A title becomes one line of plain text: no control characters, no hidden direction marks, emoji intact")
        let tower = TerminalText.plain("a" + String(repeating: "\u{301}", count: 500) + "e\u{301}\u{308}nd")
        check(Array(tower.unicodeScalars) == Array(("a" + String(repeating: "\u{301}", count: 4) + "e\u{301}\u{308}nd").unicodeScalars),
              "A letter keeps four combining marks and no more, so a title cannot be drawn over the rows around it")
        let endless = TerminalText.plain(String(repeating: "A", count: 10_000)), huge = TerminalText.plain(String(repeating: "\u{7}", count: 5_000_000) + "x")
        check(endless.count == 80 && endless.hasSuffix("…") && TerminalText.plain(String(repeating: "é", count: 80)).count == 80
              && TerminalText.plain("abcdef", limit: 4) == "abc…" && huge.isEmpty,
              "A title of any length is cut to 80 characters, and cleaning it costs a bounded amount of work")

        let awkward = "/Users/me/My Files (1)/it's \"$HOME\" `id` & more;*?[x]{y}<z>|~#!\\end/š đ č 名前.txt"
        check(DroppedPaths.quoted(awkward)
              == ##"/Users/me/My\ Files\ \(1\)/it\'s\ \"\$HOME\"\ \`id\`\ \&\ more\;\*\?\[x\]\{y\}\<z\>\|\~\#\!\\end/š\ đ\ č\ 名前.txt"##
              && DroppedPaths.quoted("/plain/path-1.2_3+4@5%6=7:8,9") == "/plain/path-1.2_3+4@5%6=7:8,9",
              "A dropped path gets a backslash before every character a shell would read as something else, as in Terminal")
        check(DroppedPaths.text([URL(fileURLWithPath: "/a b"), URL(string: "https://example.com/x")!, URL(fileURLWithPath: "/c\nd"), URL(fileURLWithPath: "/e")])
              == "/a\\ b /e " && DroppedPaths.text([]) == "",
              "Dropped files are typed with a space after each. A link, and a name with a line break in it, are left out")
        check(DroppedPaths.text(["/t/👩‍💻 notes.txt", "/t/🏳️‍🌈", "/t/soft\u{AD}hyphen"].map { URL(fileURLWithPath: $0) })
              == "/t/👩‍💻\\ notes.txt /t/🏳️‍🌈 /t/soft\u{AD}hyphen "
              && ["/t/gnp\u{202E}exe.txt", "/t/a\u{200E}b", "/t/a\u{2066}b", "/t/a\u{1B}[201~b", "/t/a\rb", "/t/a\tb", "/t/a\u{7F}b", "/t/a\u{85}b", "/t/a\u{2028}b", ""]
                .allSatisfy { !DroppedPaths.typable($0) } && DroppedPaths.typable("/t/ž 名前 (1).txt"),
              "A name with an emoji that is made of several is typed like any other. One with a control character or a mark that turns the text around is left out")
        let unquoted = Process(), words = Pipe()
        unquoted.executableURL = URL(fileURLWithPath: "/bin/sh")
        unquoted.arguments = ["-c", "printf '%s' " + DroppedPaths.quoted(awkward)]
        unquoted.standardOutput = words
        unquoted.standardInput = FileHandle.nullDevice
        try unquoted.run()
        let read = String(decoding: words.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unquoted.waitUntilExit()
        check(read == awkward, "A shell reads the quoted path back as the very same name")

        let shift = NSEvent.ModifierFlags.shift
        check(TerminalKeys.lineFeed(keyCode: 36, modifiers: shift, enhanced: false, composing: false)
              && TerminalKeys.lineFeed(keyCode: 76, modifiers: [.shift, .capsLock, .numericPad], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: shift, enhanced: true, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: shift, enhanced: false, composing: true)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: [], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: [.shift, .command], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 36, modifiers: [.shift, .option], enhanced: false, composing: false)
              && !TerminalKeys.lineFeed(keyCode: 49, modifiers: shift, enhanced: false, composing: false),
              "Shift+Return becomes a line feed only for a program that has not asked for the kitty keyboard protocol")

        check(TerminalFont.clamped(3) == 10 && TerminalFont.clamped(99) == 24 && TerminalFont.clamped(13) == 13 && TerminalFont.standard == 13
              && TerminalFont.font(16).pointSize == 16 && TerminalFont.font(16).isFixedPitch && TerminalFont.font(300).pointSize == 24,
              "Terminal text is the system's monospaced font, between 10 and 24 points")
        let standardFont = TerminalFont.font(16).fontName, menlo = TerminalFont.font(16, family: "Menlo")
        check(menlo.fontName == "Menlo-Regular" && menlo.pointSize == 16 && TerminalFont.font(99, family: "menlo").pointSize == 24
              && TerminalFont.font(16, family: "No Such Font 4711").fontName == standardFont
              && TerminalFont.font(16, family: "Helvetica").fontName == standardFont && TerminalFont.font(16, family: ".AppleSystemUIFont").fontName == standardFont
              && TerminalFont.font(16, family: TerminalFont.system).fontName == standardFont,
              "A terminal font is asked for by its family. One that is missing, or whose letters differ in width, gives way to the system's")
        let offered = TerminalFont.families()
        check(offered.contains("Menlo") && offered.contains("Courier New") && !offered.contains("Helvetica") && !offered.contains { $0.hasPrefix(".") }
              && offered == offered.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
              && TerminalFont.usable("Menlo") && TerminalFont.usable(TerminalFont.system) && !TerminalFont.usable("Helvetica")
              && !TerminalFont.usable("No Such Font 4711"),
              "The fonts on offer are the installed families whose letters are all one width, by name")
        for theme in [TerminalTheme.light, .dark] {
            check(theme.palette.count == 16 && TerminalTheme.contrast(theme.text, theme.background) >= 12
                  && theme.palette.dropFirst().allSatisfy { TerminalTheme.contrast($0, theme.background) >= 4.5 }
                  && TerminalTheme.contrast(theme.palette[0], theme.background) >= (theme.dark ? 1.5 : 4.5)
                  && TerminalTheme.contrast(theme.text, theme.selection) >= 4.5,
                  "Every ANSI colour reads on the \(theme.dark ? "dark" : "light") background, and black can be told from the dark one")
        }
        check(TerminalTheme.contrast(0x000000, 0xFFFFFF) > 20.9 && TerminalTheme.contrast(0x777777, 0x777777) == 1
              && TerminalTheme.of(dark: true) == .dark && TerminalTheme.isDark(NSAppearance(named: .darkAqua)!)
              && !TerminalTheme.isDark(NSAppearance(named: .aqua)!), "Contrast is counted as WCAG does, and the theme follows the appearance")

        let display = CGRect(x: 0, y: 0, width: 1440, height: 875)
        check(LauncherLayout.roomy(CGRect(x: 300, y: 200, width: 836, height: 660), within: display) == CGRect(x: 300, y: 180, width: 1000, height: 680)
              && LauncherLayout.roomy(CGRect(x: 100, y: 100, width: 1200, height: 800), within: display) == CGRect(x: 100, y: 100, width: 1200, height: 800)
              && LauncherLayout.roomy(CGRect(x: 900, y: 10, width: 742, height: 482), within: display) == CGRect(x: 440, y: 0, width: 1000, height: 680)
              && LauncherLayout.roomy(CGRect(x: 0, y: 0, width: 742, height: 482), within: CGRect(x: 0, y: 25, width: 900, height: 600)) == CGRect(x: 0, y: 25, width: 900, height: 600),
              "The window grows to about 1000 × 680 from its top left corner, stays on the screen, and a larger one is left alone")

        let listed = [ProcessEntry(pid: 100, parent: 50, group: 100), ProcessEntry(pid: 101, parent: 100, group: 100),
                      ProcessEntry(pid: 102, parent: 101, group: 102), ProcessEntry(pid: 103, parent: 1, group: 103),
                      ProcessEntry(pid: 104, parent: 103, group: 104), ProcessEntry(pid: 105, parent: 1, group: 105),
                      ProcessEntry(pid: 106, parent: 102, group: 106), ProcessEntry(pid: 107, parent: 100, group: 100, zombie: true),
                      ProcessEntry(pid: 1, parent: 0, group: 1), ProcessEntry(pid: 200, parent: 50, group: 200)]
        // 103 is a background job whose parent has gone: it kept the session. 106 left the session, and its parent is still there.
        let sessions: [pid_t: pid_t] = [100: 100, 101: 100, 102: 100, 103: 100, 104: 100, 105: 105, 106: 106, 200: 200, 1: 1]
        check(ProcessTree.members(of: 100, in: listed, session: { sessions[$0] ?? -1 }).map(\.pid) == [100, 101, 102, 103, 104, 106]
              && ProcessTree.members(of: 1, in: listed, session: { _ in 1 }).isEmpty && ProcessTree.members(of: 0, in: listed, session: { _ in 0 }).isEmpty
              && ProcessTree.survivors(of: [ProcessEntry(pid: 103, parent: 1, group: 103), ProcessEntry(pid: 105, parent: 1, group: 105, started: 9)], in: listed).map(\.pid) == [103, 104],
              "A chat's processes are its group, its session and what those started. A reused number is not taken for the old process")
        let reused = ProcessEntry(pid: 100, parent: 50, group: 100, started: 5)
        check(ProcessTree.left(by: ProcessEntry(pid: 100, parent: 50, group: 100), in: listed, session: { sessions[$0] ?? -1 }).map(\.pid) == [100, 101, 102, 103, 104, 106]
              && ProcessTree.left(by: reused, in: listed, session: { sessions[$0] ?? -1 }).isEmpty
              && ProcessTree.left(by: ProcessEntry(pid: 300, parent: 50, group: 300, started: 5),
                                  in: listed + [ProcessEntry(pid: 301, parent: 1, group: 300)], session: { _ in -1 }).map(\.pid) == [301],
              "What a shell left behind is found by its number only while no later process has that number")
        check(reused != ProcessEntry(pid: 100, parent: 50, group: 100, started: 6) && reused == ProcessEntry(pid: 100, parent: 1, group: 7, started: 5, zombie: true)
              && Set([reused]).contains(ProcessEntry(pid: 100, parent: 1, group: 7, started: 5)) && ![reused].contains(ProcessEntry(pid: 100, parent: 50, group: 100, started: 6)),
              "Two entries are the same process when number and start time agree, whatever else has changed")
        let own = ProcessTree.entry(getpid())
        check(own?.pid == getpid() && own?.parent == getppid() && own?.zombie == false && (own?.started ?? 0) > 0 && own.map(ProcessTree.alive) == true
              && ProcessTree.table().contains { $0.pid == getpid() } && ProcessTree.entry(1) == nil && ProcessTree.entry(-5) == nil
              && !ProcessTree.alive(ProcessEntry(pid: getpid(), parent: 1, group: 1, started: 1)),
              "The process table is read from the kernel, and a process is known by its number and its start time")
        check(await ProcessTree.end(ProcessTree.Targets()).isEmpty, "Ending nothing takes no time")

        let config = Store(root.appendingPathComponent("config"))
        check(config.chatPlace == .window && config.fontSize == 13 && !config.terminal, "Without a settings file chats open in the window, at 13 points")
        try config.setChatPlace(.terminal)
        try config.setFontSize(40)
        check(config.chatPlace == .terminal && config.fontSize == 24 && Store(config.dir).chatPlace == .terminal
              && (try? String(contentsOf: config.file("chats"), encoding: .utf8)) == "terminal\n"
              && (try? String(contentsOf: config.file("font-size"), encoding: .utf8)) == "24\n" && !config.terminal,
              "Where chats open and the text size are kept in the launcher's settings folder, apart from the launcher's own interface")
        try "nonsense\n".write(to: config.file("chats"), atomically: true, encoding: .utf8)
        try "huge\n".write(to: config.file("font-size"), atomically: true, encoding: .utf8)
        check(config.chatPlace == .window && config.fontSize == 13, "A settings file that says nothing useful counts as the default")
        try config.setChatPlace(.window)
        try config.setFontSize(13)
        check(ChatPlace.allCases.map(\.name) == ["This Window", "Terminal"], "The setting offers This Window and Terminal")
        let unset = config.signature
        check(config.fontFamily == TerminalFont.system && config.statusBar, "Without a settings file the terminal has the system's font and the status bar shows")
        try config.setFontFamily("Menlo")
        try config.setStatusBar(false)
        check(config.fontFamily == "Menlo" && !config.statusBar && Store(config.dir).fontFamily == "Menlo" && !Store(config.dir).statusBar
              && (try? String(contentsOf: config.file("font-family"), encoding: .utf8)) == "Menlo\n"
              && (try? String(contentsOf: config.file("status-bar"), encoding: .utf8)) == "off\n" && config.signature != unset,
              "The terminal's font and the status bar are kept in the settings folder, where a change is noticed")
        try "Men\u{1B}[31mlo\n".write(to: config.file("font-family"), atomically: true, encoding: .utf8)
        try "perhaps\n".write(to: config.file("status-bar"), atomically: true, encoding: .utf8)
        check(config.fontFamily == TerminalFont.system && config.statusBar, "A font name with control characters and a word that is not off count as the default")
        try config.setFontFamily("Bad\u{07}Name")
        check((try? String(contentsOf: config.file("font-family"), encoding: .utf8)) == "\n", "And no such name is written")
        try config.setFontFamily(TerminalFont.system)
        try config.setStatusBar(true)
        let untouched = config.signature
        check(config.menuBar, "Without a settings file the app has its item in the menu bar")
        try config.setMenuBar(false)
        check(!config.menuBar && !Store(config.dir).menuBar && config.signature != untouched
              && (try? String(contentsOf: config.file("menu-bar"), encoding: .utf8)) == "off\n", "The item can be switched off, and that is kept where a change is noticed")
        try config.setMenuBar(true)
        check(config.menuBar && (try? String(contentsOf: config.file("menu-bar"), encoding: .utf8)) == "on\n", "And on again")

        // What the status bar shows: one name a line, in its order.
        let everything: [StatusItem.Kind] = [.model, .effort, .context, .speed, .prefill, .modelMemory, .cpu, .gpu, .memory]
        check(StatusItem.Kind.allCases == everything && StatusItem.Kind.standard == everything
              && everything.map(\.rawValue) == ["model", "effort", "context", "speed", "prefill", "model-memory", "cpu", "gpu", "memory"]
              && everything.filter(\.load) == [.cpu, .gpu, .memory],
              "The status bar's facts have plain names for the settings file: the chat's first, then the Mac's")
        let beforeItems = config.signature
        check(!fm.fileExists(atPath: config.file("status-bar-items").path) && config.statusItems == everything,
              "Without the file the status bar shows everything, the Mac's load included")
        try config.setStatusItems([.gpu, .model, .context])
        check(config.statusItems == [.gpu, .model, .context] && Store(config.dir).statusItems == [.gpu, .model, .context]
              && (try? String(contentsOf: config.file("status-bar-items"), encoding: .utf8)) == "gpu\nmodel\ncontext\n"
              && config.signature != beforeItems,
              "The choice is kept as names, one a line and in their order, where a change is noticed")
        try "  cpu \r\nwarp-drive\nmodel\n\n# a note\ncpu\nMODEL\nmodel-memory\n".write(to: config.file("status-bar-items"), atomically: true, encoding: .utf8)
        check(config.statusItems == [.cpu, .model, .modelMemory],
              "A name the app does not know is passed over, and so is one that came before, blanks and all")
        try "".write(to: config.file("status-bar-items"), atomically: true, encoding: .utf8)
        check(config.statusItems.isEmpty && StatusItem.Kind.read("") == [] && StatusItem.Kind.written([]) == "",
              "An empty file shows nothing")
        try fm.removeItem(at: config.file("status-bar-items"))
        try fm.createDirectory(at: config.file("status-bar-items"), withIntermediateDirectories: false)
        check(config.statusItems == everything, "A file that cannot be read counts as none")
        try fm.removeItem(at: config.file("status-bar-items"))
        check(StatusItem.Kind.read(StatusItem.Kind.written(everything)) == everything
              && StatusItem.Kind.read(StatusItem.Kind.written([.memory, .cpu])) == [.memory, .cpu],
              "What is written reads back the same")
        typealias Kinds = [StatusItem.Kind]
        check(StatusItem.Kind.toggled(everything, .prefill, on: false) == everything.filter { $0 != .prefill }
              && StatusItem.Kind.toggled([.model, .speed, .gpu], .context, on: true) == [.model, .context, .speed, .gpu]
              && StatusItem.Kind.toggled([.speed, .gpu], .model, on: true) == [.model, .speed, .gpu]
              && StatusItem.Kind.toggled([.model, .context], .memory, on: true) == [.model, .context, .memory]
              && StatusItem.Kind.toggled([], .cpu, on: true) == [.cpu]
              && StatusItem.Kind.toggled([.model], .model, on: true) == [.model] && StatusItem.Kind.toggled([.model], .gpu, on: false) == [.model],
              "A fact that is turned on goes where it belongs in the bar's order, and the others keep theirs")
        check(StatusItem.Kind.toggled([.gpu, .model, .context], .cpu, on: true) == Kinds([.gpu, .model, .context, .cpu])
              && StatusItem.Kind.toggled([.gpu, .model, .context], .effort, on: true) == Kinds([.gpu, .model, .effort, .context]),
              "Also in an order of the owner's own, written into the file by hand")
        check(config.notifications && Store(config.dir).notifications, "Without a settings file a chat that waits shows a notification")
        try config.setNotifications(false)
        check(!config.notifications && !Store(config.dir).notifications
              && (try? String(contentsOf: config.file("notifications"), encoding: .utf8)) == "off\n", "Notifications can be switched off, and that is kept")
        try config.setNotifications(true)
        check(config.notifications && (try? String(contentsOf: config.file("notifications"), encoding: .utf8)) == "on\n", "And on again")

        // MARK: What a chat that waits says

        check(TerminalNote.text(title: "Claude", body: "Done") == "Done" && TerminalNote.text(title: "Claude\u{202E}", body: " \n") == "Claude"
              && TerminalNote.text(title: "", body: "") == "" && TerminalNote.text(title: "", body: String(repeating: "a", count: 500)).count == 160,
              "A notification's body is what it says, its title stands in for an empty body, and neither is longer than a line or two")
        check(TerminalNote.kitty(Array("i=1:p=body;Needs you\u{7}now\u{202E}".utf8)) == "Needs you now" && TerminalNote.kitty(Array("i=1;Title only".utf8)) == "Title only"
              && TerminalNote.kitty(Array("i=1:d=1:a=focus;".utf8)) == nil && TerminalNote.kitty(Array("i=1:e=1:p=body;aGk=".utf8)) == ""
              && TerminalNote.kitty(Array("i=1:p=close;gone".utf8)) == nil && TerminalNote.kitty(Array("no separator".utf8)) == nil
              && TerminalNote.kitty(Array("i=opentui-notifications:p=?;".utf8)) == nil,
              "Of a kitty notification the title and the body are text. Encoded parts and other parts are not shown")
        typealias Report = ChatActivity.Report
        check(ChatActivity.of([]) == nil && ChatActivity.of([Report(state: "idle")]) == .idle && ChatActivity.of([Report(state: "working")]) == .working
              && ChatActivity.of([Report(state: "done")]) == .done && ChatActivity.of([Report(state: "error")]) == .failed
              && ChatActivity.of([Report(state: "a-new-word")]) == nil, "A status report says idle, working, done or error, and an unknown word says nothing")
        check(ChatActivity.of([Report(state: "blocked", kind: "permission", message: "approve Bash: ls")])
                == .waiting(ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: ls"))
              && ChatActivity.call(kind: "question", message: "answer: Which?") == ChatCall(headline: "Claude Code has a question", text: "answer: Which?")
              && ChatActivity.call(kind: "auth", message: nil) == ChatCall(headline: "Claude Code needs you to sign in")
              && ChatActivity.call(kind: nil, message: "dialog open") == ChatCall(headline: "Claude Code is waiting for you", text: "dialog open")
              && ChatActivity.call(kind: "unheard-of", message: nil) == ChatCall(),
              "A blocked report names what Claude Code waits for, in its own words: a permission, a question, a sign-in, or just the person")
        check(ChatActivity.of([Report(state: "done"), Report(id: "agent/1", state: "working")]) == .working
              && ChatActivity.of([Report(state: "working"), Report(id: "agent/1", state: "blocked", kind: "question", message: "q")])
                == .waiting(ChatCall(headline: "Claude Code has a question", text: "q"))
              && ChatActivity.of([Report(id: "agent/1", state: "blocked", message: "inner"), Report(state: "blocked", kind: "auth")])
                == .waiting(ChatCall(headline: "Claude Code needs you to sign in"))
              && ChatActivity.of([Report(id: "agent/1", state: "done"), Report(state: "idle")]) == .idle,
              "With several reports a chat waits when any part waits, works when any part works, and is otherwise what the program itself says")
        check(ChatActivity.call(kind: "permission", message: "evil\u{202E}txt\nnext\u{7}") == ChatCall(headline: "Claude Code asks for permission", text: "eviltxt next")
              && ChatActivity.call(kind: "question", message: String(repeating: "é", count: 3000)).text.count == 160,
              "What a report says is untrusted: one plain line of limited length")
        check(ChatCall().plain && ChatCall().line == "Claude Code is waiting for you" && !ChatCall.done.plain && ChatCall.done.line == "Claude Code is done"
              && ChatCall(headline: "Heading", text: "Words").line == "Words" && !ChatCall(text: "Words").plain, "A call's one line is the program's words when it gave any")
        let wordy = ChatNotice(id: UUID(), project: "site", call: ChatCall(headline: "Claude Code has a question", text: "answer: Which?"), sound: true)
        let bare = ChatNotice(id: UUID(), project: "site", call: .done, sound: false)
        check(wordy.subtitle == "Claude Code has a question" && wordy.body == "answer: Which?" && bare.subtitle.isEmpty && bare.body == "Claude Code is done",
              "A notification is titled with the project. The program's words are its body under what happened, and without words what happened is the body")

        // MARK: A chat from New Chat to its end

        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var commands: [[String]] = [], quits = 0, bounces = 0, badges: [Int] = [], beeps = 0
        var notices: [ChatNotice] = [], withdrawn: [OpenChat.ID] = [], prepared = 0
        let active = Shared(true)
        // Where the checks keep what Claude Code would keep about a running chat, and the speeds oMLX would report.
        // Nothing is there until a check writes it.
        let records = root.appendingPathComponent("claude"), registry = records.appendingPathComponent("sessions")
        let transcripts = records.appendingPathComponent("projects")
        let pace = Shared<[String: Speed]>([:]), looks = Shared(0)
        let live = Shared<[String: Pace]?>(nil), inquiries = Shared(0)
        var watching = inert
        watching.pace = { _ in inquiries.update { $0 += 1 }; return live.get() }
        watching.session = { looks.update { $0 += 1 }; return LiveSession.facts(of: $0, registry: registry, root: transcripts) }
        watching.recent = { _ in pace.get() }
        // Claude Code's settings files that send a chat elsewhere, as the window would read them. None until a check says.
        let overrides = Shared<[ClaudeOverride]>([])
        watching.claudeSettings = { _ in overrides.get() }
        let picker = PickerState(store: config, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: watching, setup: setup)
        picker.quit = { quits += 1 }
        let terminals = picker.terminals
        terminals.effects = ChatEffects(active: { active.get() }, bounce: { bounces += 1 }, badge: { badges.append($0) }, bell: { _ in beeps += 1 },
                                        prepare: { prepared += 1 }, notify: { notices.append($0) }, withdraw: { withdrawn.append($0) })
        var rooms = 0
        terminals.makeRoom = { rooms += 1 }
        // What the chats ask about keeping the Mac awake, and whether macOS would agree.
        var holds: [Bool] = [], granted = true
        terminals.effects.awake = { holds.append($0); return $0 && granted }
        picker.catalog = result
        let first = try project("We'ird \"$HOME\" `id` š 名前", #"""
        printf '\033]0;Fixing the build\007'
        echo READY
        IFS= read -r line
        echo "GOT:$line"
        exit 7
        """#)
        picker.choose(first.path)
        picker.pickModel(large)
        await picker.settled()
        check(picker.chatPlace == .window && picker.can(.newChat) && !picker.can(.nextChat) && terminals.chats.isEmpty && terminals.quitQuestion == nil,
              "Before the first chat there is nothing to move between and nothing to ask about")
        // Looked at as soon as it is there: its program is started 0.4 seconds later, however long the rest of the launch takes.
        let firstLaunch = ContinuousClock.now
        picker.launch("new")
        _ = await until { !terminals.chats.isEmpty }
        guard let chat = terminals.chats.first else { fatalError("FAILED: no chat opened") }
        check(terminals.chats.count == 1 && terminals.shown === chat && chat.phase == .starting && chat.folder == first.path && chat.model == large
              && chat.name == first.lastPathComponent && chat.subtitle == "New chat" && chat.status == "Starting" && commands.isEmpty && quits == 0 && rooms == 1
              && picker.notice.isEmpty, "New Chat opens a chat in the window and shows it. Nothing goes to Terminal and the app stays")
        check(prepared == 1 && picker.notifications && terminals.notifies, "Opening a chat is when macOS is asked whether the app may notify")
        check(chat.view.suspendsRenderingWhenNotVisible && !chat.view.optionAsMetaKey && chat.view.optionAsMetaKeyForFunctionalKeys
              && chat.view.font.pointSize == 13 && chat.view.nativeBackgroundColor == TerminalTheme.color(terminals.theme.background),
              "The terminal draws only while it is visible, Option types characters, and Option with an arrow stays Meta")
        check(chat.view.minimumContrastRatio == 4.5, "Text in a colour that was picked for the other background is drawn so that it can be read")
        let gate = chat.view.terminalDelegate as? TerminalGate, clipboard = NSPasteboard.general.changeCount
        gate?.clipboardCopy(source: chat.view, content: Data("from a program in a chat".utf8))
        check(gate != nil && gate?.clipboardRead(source: chat.view) == nil && NSPasteboard.general.changeCount == clipboard,
              "What is printed in a chat can neither read the clipboard nor replace it")
        check(terminals.takeFocusRequest() && !terminals.takeFocusRequest(), "Starting a chat asks once for the keyboard to go to its terminal")
        let (window, container) = host(chat, in: terminals)
        let margin = TerminalContainer.margin
        check(chat.phase == .running && chat.view.superview === container && chat.status == "Running"
              && chat.view.frame == NSRect(x: margin.left, y: margin.bottom, width: 900 - margin.left - margin.right, height: 600 - margin.top - margin.bottom)
              && container.registeredDraggedTypes.contains(.fileURL),
              "The program starts once the terminal has its place and size in the window, inside a small margin")
        await picker.settled()
        let view = chat.view
        check(await until { screen(chat).contains("READY") && chat.title == "Fixing the build" } && chat.subtitle == "Fixing the build",
              "What the program prints is in the terminal, and the title it sets names the chat")
        let started = number(first, "pid")
        check(started != nil && started == view.process.shellPid, "The shell gives its place to the script, so the script is the terminal's own process")
        let given = (try? Data(contentsOf: first.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self) }
        check(given == ["--native", "new", first.path, large, "claude"].map { $0 + "\0" }.joined(),
              "The script gets its arguments byte for byte: spaces, quotes, a dollar, backticks and accents in the folder name")
        let received = Set(((try? String(contentsOf: first.appendingPathComponent("env"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        check(received.isSuperset(of: ["TERM=xterm-256color", "COLORTERM=truecolor", "TERM_PROGRAM=Shellstar", "TERM_PROGRAM_VERSION=0.4.0",
                                        "SHELLSTAR_EMBEDDED=1", "SHELLSTAR_KEEP=kept", "HOME=" + throwaway.path])
              && !received.contains { $0.hasPrefix("TERM_SESSION_ID=") || $0.hasPrefix("ITERM_SESSION_ID=") || $0.hasPrefix("KITTY_") || $0.hasPrefix("COLUMNS=") }
              && received.contains { $0.hasPrefix("LANG=") && $0.hasSuffix(".UTF-8") },
              "The program really has this terminal's environment and the throwaway home, and nothing of another terminal")
        check((try? String(contentsOf: first.appendingPathComponent("cwd"), encoding: .utf8))?.trimmingCharacters(in: .newlines)
              == (try? throwaway.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath),
              "The shell and the script start in the home folder, as in Terminal. Nothing of a project runs before the tool is there")

        // The window shows a project and then the chat again. SwiftUI would build a new container for it.
        picker.select(Project(path: first.path))
        container.release()
        check(terminals.shown == nil && terminals.chats.count == 1 && chat.view === view && view.superview == nil && chat.running,
              "Showing the project takes the terminal out of the window and leaves the chat running")
        picker.show(chat)
        // As SwiftUI builds it: a container without a size takes the terminal in, and gets its room afterwards.
        // The terminal's size in characters follows from its frame, and every change of it is a signal to the program.
        let placed = view.frame
        let again = TerminalContainer()
        again.show(chat, view: view, theme: terminals.theme)
        again.setFrameSize(NSSize(width: 900, height: 600))
        check(view.frame == placed && placed.width > 800 && view.superview === again,
              "A terminal that comes back keeps its size while its place grows around it: its program is not told of a size it never has")
        let second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: true)
        second.isReleasedWhenClosed = false
        second.contentView = again
        check(view.frame == placed, "In a window of the same size it is where it was, as large as it was")
        again.setFrameSize(NSSize(width: 700, height: 500))
        check(view.frame == NSRect(x: margin.left, y: margin.bottom, width: 700 - margin.left - margin.right, height: 500 - margin.top - margin.bottom),
              "A window that changes its size changes the terminal's")
        again.setFrameSize(NSSize(width: 900, height: 600))
        check(view.frame == placed, "And back")
        check(terminals.shown === chat && chat.view === view && view.superview === again && number(first, "pid") == started
              && screen(chat).contains("READY") && view.process.shellPid == started,
              "Shown again, it is the same terminal with the same text and the same process")
        check(!terminals.awake && holds.isEmpty && !chat.wakeful && picker.enabled(.keepAwake) && !picker.checked(.keepAwake),
              "No chat keeps the Mac awake until it is told to")
        picker.perform(.keepAwake)
        check(chat.keepsAwake && chat.wakeful && terminals.awake && holds == [true] && picker.checked(.keepAwake),
              "Keep Mac Awake holds the Mac awake for the chat that is shown, and the menu marks it")
        view.send(txt: "hello š @[]{}\n")
        check(await until { screen(chat).contains("GOT:hello š @[]{}") }, "What is typed reaches the program, accents and brackets included")
        check(await until { chat.over } && chat.phase == .ended(7) && chat.outcome == "Claude Code stopped (exit code 7)"
              && chat.status == "Stopped" && !chat.attention && screen(chat).contains("GOT:hello") && terminals.chats.count == 1
              && terminals.quitQuestion == nil,
              "When the program ends the chat stays with its text, and says with which status it ended. Shown, it needs no mark")
        check(holds == [true, false] && !terminals.awake && chat.keepsAwake && !chat.wakeful && !picker.enabled(.keepAwake) && !picker.checked(.keepAwake),
              "When its program ends the Mac may sleep again, and the chat remembers what it was told")

        // MARK: Resume and New Chat under an ended chat

        try #"echo "AGAIN:$2"; IFS= read -r line; exit 0"#.write(to: first.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let resumeAsked = ContinuousClock.now
        picker.resume(in: chat)
        let resumeCame = await until { chat.view !== view }, resumeTook = ContinuousClock.now - resumeAsked
        // It keeps the name its program gave it until the program names it again (QA round 3, M5: it said "Continued chat").
        check(terminals.chats.count == 1 && terminals.chats[0] === chat && chat.view !== view && chat.phase == .starting && chat.mode == .continue
              && chat.subtitle == "Fixing the build" && chat.topic == "Fixing the build" && chat.title.isEmpty && view.superview == nil,
              "Resume starts the folder's last chat in the same row, with a fresh terminal, under its name: \(chat.subtitle), \(chat.topic), \(chat.title), \(chat.phase), \(chat.mode), renewed \(resumeCame) after \(resumeTook), \(resumeAsked - firstLaunch) after the first start, "
              + "\(terminals.chats.count) chats, old view \(view.superview == nil ? "out" : "in"), \(picker.notice), pending \(picker.launchPending)")
        check(holds == [true, false, true] && chat.wakeful && terminals.awake, "Run again in the same row, it keeps the Mac awake again")
        await picker.settled()
        again.show(chat, view: chat.view, theme: terminals.theme)
        check(await until { screen(chat).contains("AGAIN:continue") } && chat.running && number(first, "pid") != started,
              "The resumed chat runs the script again with `continue`")
        chat.view.send(txt: "\n")
        check(await until { chat.phase == .ended(0) } && chat.outcome == "Chat ended", "A chat that ends with status 0 just says that it ended")
        let lastRun = chat.reports
        picker.restart(chat)
        await picker.settled()
        check(holds == [true, false, true, false, true] && chat.wakeful, "New Chat under it does the same")
        again.show(chat, view: chat.view, theme: terminals.theme)
        check(await until { screen(chat).contains("AGAIN:new") } && chat.mode == .new && terminals.chats.count == 1, "New Chat under an ended chat takes its place too")
        chat.conclude(ChatCall.turn(failed: true, reason: "late"), after: lastRun)
        check(chat.reports != lastRun && chat.trouble == nil && chat.call == nil,
              "How the last run's turn ended, read a moment late, is not said of the new run")

        // MARK: Closing

        picker.requestClose(chat)
        check(picker.closeRequest == chat.id && terminals.chats.count == 1 && chat.running, "Closing a running chat asks first")
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                      characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!
        check(!picker.key(escape) && picker.closeRequest == chat.id, "The question answers to Return and Escape itself")
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                    characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125)!
        let chosenBefore = picker.path
        check(!picker.key(down) && picker.path == chosenBefore && Command.allCases.allSatisfy { !picker.enabled($0) },
              "While the question is open, the arrow keys and every command of the menu wait for the answer")
        picker.cancelClose()
        check(picker.closeRequest == nil && chat.running && terminals.chats.count == 1 && picker.enabled(.settings) && picker.enabled(.close),
              "Cancel leaves the chat running, and the commands are back")
        let leaderOfFirst = number(first, "pid")
        picker.requestClose(chat)
        picker.confirmClose()
        check(terminals.chats.isEmpty && terminals.shown == nil && picker.closeRequest == nil && chat.view.superview == nil && picker.path == first.path,
              "After a yes the chat is gone from the window, and its project is shown")
        check(holds.last == false && holds.count == 6 && !terminals.awake, "A closed chat keeps the Mac awake no longer")
        await terminals.closeAll()
        check(gone(leaderOfFirst) && !terminals.busy, "The closed chat's program has ended")
        second.close()
        window.close()

        // MARK: No process outlives its chat

        let stubborn = try project("Stubborn", #"""
        trap '' HUP TERM
        ( trap '' HUP TERM; exec sleep 300 ) &
        echo $! > "$3/grandchild"
        echo STUBBORN
        # For ever, as far as a check can tell. Should a run be killed, it still ends by itself.
        while [ $SECONDS -lt 900 ]; do sleep 1; done
        """#)
        let detached = try project("Detached", #"""
        /usr/bin/python3 -c 'import os,sys,time; os.setsid(); open(sys.argv[1],"w").write(str(os.getpid())); time.sleep(300)' "$3/detached" &
        while [ ! -s "$3/detached" ]; do sleep 0.1; done
        echo WRITTEN
        sleep 300
        """#)
        // What it leaves ignores the hang-up from its first moment: macOS sends one to the group as the shell exits, which
        // on a busy Mac can be before a subshell has had its turn to say so.
        let leaving = try project("Leaving", #"""
        trap '' HUP
        sleep 300 &
        echo $! > "$3/left"
        echo LEAVING
        exit 0
        """#)
        func open(_ folder: URL, _ model: String = large, _ mode: ChatMode = .new) throws -> OpenChat {
            let chat = terminals.open(try ChatLaunch.make(mode: mode, path: folder.path, model: model, setup: setup), mode: mode, model: model)
            // As the window does with one it launches.
            picker.network.set(chat.id, NetSwitches())
            chat.begin()
            return chat
        }
        let hard = try open(stubborn), free = try open(detached), left = try open(leaving)
        check(await until { screen(hard).contains("STUBBORN") && screen(free).contains("WRITTEN") && left.phase == .ended(0) }
              && terminals.chats.count == 3 && terminals.live.count == 2 && terminals.quitQuestion == "Quit and end 2 running chats?",
              "Three chats at once, two of them running, and quitting would ask about those two")
        // On a busy Mac a process can still be on its way out, or to its file.
        _ = await until { number(stubborn, "grandchild") != nil && number(leaving, "left") != nil && gone(number(leaving, "pid")) }
        let doomed = [number(stubborn, "pid"), number(stubborn, "grandchild"), number(detached, "pid"), number(detached, "detached"), number(leaving, "left")]
        check(doomed.allSatisfy { $0 != nil && !gone($0) } && gone(number(leaving, "pid")),
              "A shell that ignores SIGHUP and SIGTERM, its grandchild, a process in a session of its own and one left behind by an ended chat are all running")
        picker.requestClose(left)
        check(terminals.chats.count == 2 && picker.closeRequest == nil, "An ended chat closes without a question")
        check(await until(.seconds(5)) { gone(number(leaving, "left")) }, "Closing an ended chat ends what it left running")
        let clock = ContinuousClock(), before = clock.now
        await terminals.closeAll()
        let took = clock.now - before
        check(doomed.allSatisfy(gone) && terminals.chats.isEmpty && !terminals.busy && took >= .seconds(1.9) && took < .seconds(4),
              "Quitting ends every process of every chat: it asks for two seconds, then no longer asks")
        check(terminals.quitQuestion == nil, "With no chat left there is nothing to ask before quitting")

        // Neither run is in a window, so each starts by itself after its 0.4 seconds.
        let hasty = try project("Hasty", "exit 0")
        func hastyRun() throws -> ChatLaunch { try ChatLaunch.make(mode: .new, path: hasty.path, model: large, setup: setup) }
        let twice = terminals.open(try hastyRun(), mode: .new, model: large)
        picker.network.set(twice.id, NetSwitches())
        try? await Task.sleep(for: .milliseconds(200))
        let rerun = Date()
        terminals.restart(twice, try hastyRun(), mode: .new, model: large)
        _ = await until { twice.over }
        let waitedOut = twice.began.map { $0.timeIntervalSince(rerun) } ?? 0
        check(waitedOut > 0.35, "A run that takes the row of one just begun has its own time to be shown, and is not started by the other's: \(waitedOut) s")
        picker.requestClose(twice)

        // A process that takes no word for it starts another one while its chat is being closed, after the shell
        // has gone. The new one is in a session of its own, so neither the shell's group nor its session names it.
        let spawning = try project("Spawning", #"""
        ( trap '' HUP TERM
          echo ready > "$3/ready"
          while kill -0 $$ 2>/dev/null; do sleep 0.05; done
          sleep 0.3
          /usr/bin/python3 -c 'import os,sys,time; os.setsid(); open(sys.argv[1],"w").write(str(os.getpid())); time.sleep(300)' "$3/late" &
          exec sleep 300 ) &
        echo $! > "$3/worker"
        # Not before it ignores the hang-up that the closing chat sends: on a busy Mac it has its first turn late.
        while [ ! -s "$3/ready" ]; do sleep 0.05; done
        echo SPAWNING
        exec sleep 300
        """#)
        let spawner = try open(spawning)
        check(await until { screen(spawner).contains("SPAWNING") } && !gone(number(spawning, "worker")) && number(spawning, "late") == nil,
              "A chat whose helper waits for the shell to go before it starts one more process")
        let closedFrom = clock.now
        await terminals.closeAll()
        let helped = number(spawning, "late")
        check(helped != nil, "The helper started one more process while its chat was being closed, which took \(clock.now - closedFrom)")
        check(gone(helped) && gone(number(spawning, "worker")) && terminals.chats.isEmpty,
              "What is started while a chat is closing is ended with it, also after the shell that named the chat's processes has gone")

        // A program that goes on printing while it is told to end, and takes no word for it. macOS holds a
        // process that exits with output unread for as long as the other end of its terminal is open, where
        // no signal reaches it. Nothing here keeps the chat or its terminal view once the chat is closed.
        let flooding = try project("Flooding", #"""
        trap '' HUP TERM
        while [ $SECONDS -lt 900 ]; do echo 'a line that nobody is going to read any more ...............................'; done
        """#)
        let pouring = try project("Pouring", #"""
        trap '' HUP TERM
        yes 'the tool prints, and the script only waits for it ...............................' &
        echo $! > "$3/tool"
        wait
        """#)
        let ptys = masters()
        func flood(_ folder: URL, _ word: String) async throws -> Bool {
            let chat = try open(folder)
            let printed = await until { screen(chat).contains(word) }
            let held = masters()
            terminals.close(chat)
            return printed && held > ptys
        }
        let alone = try await flood(flooding, "nobody"), waited = try await flood(pouring, "the tool prints")
        let writers = [number(flooding, "pid"), number(pouring, "pid"), number(pouring, "tool")]
        check(alone && waited && writers.allSatisfy { $0 != nil && !gone($0) } && terminals.chats.isEmpty,
              "Two chats print without end, ignore SIGHUP and SIGTERM, and are closed while they print")
        let flooded = ContinuousClock().now
        check(await until(.seconds(6)) { writers.allSatisfy(gone) } && ContinuousClock().now - flooded < .seconds(3.5),
              "Both are gone soon after the two seconds, with what they printed last still unread")
        check(await until(.seconds(4)) { masters() == ptys && !terminals.busy }, "Their pseudo-terminals are closed, and nothing is still being ended")

        // A chat can be closed in the moment after its shell has ended and been collected, before the word of that
        // has come. The shell then no longer stands for its group and its session, and what they hold is ended as
        // what it left behind. Here a process in a session of its own plays that shell, and ends when it is told.
        let orphanage = root.appendingPathComponent("orphanage")
        try fm.createDirectory(at: orphanage, withIntermediateDirectories: true)
        let keeper = Process()
        keeper.executableURL = URL(fileURLWithPath: "/bin/sh")
        keeper.arguments = ["-c", #"""
        /usr/bin/python3 -c 'import os, subprocess, sys, time
        os.setsid()
        child = subprocess.Popen(["/bin/sleep", "300"])
        open(sys.argv[1] + "/pids", "w").write("%d %d" % (os.getpid(), child.pid))
        limit = time.time() + 20
        while not os.path.exists(sys.argv[1] + "/go") and time.time() < limit: time.sleep(0.02)' "$1" &
        wait
        """#, "sh", orphanage.path]
        keeper.standardInput = FileHandle.nullDevice
        keeper.standardOutput = FileHandle.nullDevice
        keeper.standardError = FileHandle.nullDevice
        try keeper.run()
        func pair() -> [pid_t] {
            ((try? String(contentsOf: orphanage.appendingPathComponent("pids"), encoding: .utf8)) ?? "").split(separator: " ").compactMap { pid_t($0) }
        }
        check(await until { pair().count == 2 }, "A process in a session of its own has started another")
        guard let head = ProcessTree.entry(pair()[0]) else { fatalError("FAILED: The head of the session is listed") }
        let whole = ProcessTree.targets(for: head)
        check(whole.leaders == [head] && whole.leftovers.isEmpty && !gone(pair()[1]), "While the head of a session runs, the head is what gets ended")
        fm.createFile(atPath: orphanage.appendingPathComponent("go").path, contents: nil)
        check(await until { !keeper.isRunning } && ProcessTree.entry(head.pid) == nil && !gone(pair()[1]),
              "The head ends and is collected, and what it started is still running")
        let orphaned = ProcessTree.targets(for: head)
        check(orphaned.leaders.isEmpty && orphaned.leftovers.map(\.pid) == [pair()[1]], "Then what its session still holds is taken instead")
        check(await ProcessTree.end(orphaned).isEmpty && gone(pair()[1]), "And that is ended")

        // MARK: A program that is killed puts nothing back

        let csi = "\u{1B}["
        check(TerminalReset.sequence(alternate: false) == csi + "?2026l" + csi + "<99u" + TerminalReset.modes.map { csi + "?\($0)l" }.joined() + csi + "?25h"
              && TerminalReset.sequence(alternate: true).hasPrefix(csi + "?2026l" + csi + "<99u" + csi + "?1049l" + csi + "<99u" + csi + "?9l")
              && TerminalReset.modes.contains(1000) && TerminalReset.modes.contains(1006) && TerminalReset.modes.contains(2004),
              "Putting a terminal back closes a held display, leaves the other screen, clears the keyboard protocol on both, and ends mouse reports and bracketed paste")
        // What the sequence does to a terminal is asked of the terminal itself, by a program that still runs.
        // SwiftTerm reports the other screen as mode 47, and knows no answer for 1049.
        let asking = try project("Asking", #"""
        echo READY
        while IFS= read -r cmd; do
          case "$cmd" in
            on) printf '\033[?1049h\033[2J\033[H\033[>1u\033[?2004h\033[?1000h\033[?1006h\033[?25l\033[?2026h' ;;
            ask)
              stty -icanon -echo min 0 time 20
              for mode in 25 2026 47 2004 1000; do
                printf '\033[?%s$p' "$mode"
                printf 'mode%s\n' "$(dd bs=64 count=1 2>/dev/null | tr -d '\033')"
              done
              printf '\033[?u'
              printf 'keys%s\n' "$(dd bs=64 count=1 2>/dev/null | tr -d '\033')"
              stty icanon echo
              echo ASKED ;;
          esac
        done
        """#)
        let asked = try open(asking)
        check(await until { screen(asked).contains("READY") }, "One more chat is running")
        asked.view.send(txt: "on\nask\n")
        check(await until { screen(asked).contains("ASKED") }
              && ["mode[?25;2$y", "mode[?2026;1$y", "mode[?47;1$y", "mode[?2004;1$y", "mode[?1000;1$y", "keys[?1u"].allSatisfy(screen(asked).contains),
              "A program takes the other screen, the mouse and the keyboard protocol, hides the cursor and holds the display, and the terminal says so")
        asked.view.feed(text: TerminalReset.sequence(alternate: true))
        asked.view.send(txt: "ask\n")
        check(await until { screen(asked).contains("ASKED") }
              && ["READY", "mode[?25;1$y", "mode[?2026;2$y", "mode[?47;2$y", "mode[?2004;2$y", "mode[?1000;2$y", "keys[?0u"].allSatisfy(screen(asked).contains),
              "After the sequence the terminal answers that all of it is off, from its first screen")
        picker.requestClose(asked)
        picker.confirmClose()

        let untidy = try project("Untidy", #"""
        seq 1 300
        echo BEFORE-THE-SCREEN
        IFS= read -r go
        printf '\033[?1049h\033[2J\033[HINSIDE-THE-SCREEN\033[>1u\033[?2004h\033[?1004h\033[?1000h\033[?1006h\033[?25l\033[?2026h'
        IFS= read -r never
        """#)
        let mess = try open(untidy)
        /// A letter for each thing that is on: the other screen, mouse reports, the keyboard protocol, bracketed paste, focus reports.
        func taken() -> String {
            guard let state = mess.view.terminalInputStateSnapshot() else { return "?" }
            let mouse = state.mouseMode != .off, keys = !state.keyboardEnhancementFlags.isEmpty
            return (state.isAlternateBuffer ? "A" : "") + (mouse ? "M" : "") + (keys ? "K" : "") + (state.bracketedPasteMode ? "P" : "")
                + (state.focusReportingEnabled ? "F" : "")
        }
        check(await until { screen(mess).contains("BEFORE-THE-SCREEN") } && taken().isEmpty,
              "A terminal starts on its first screen, with nothing asked of the mouse or the keyboard")
        mess.view.send(txt: "go\n")
        check(await until { taken() == "AMKPF" && screen(mess).contains("INSIDE-THE-SCREEN") } && !screen(mess).contains("BEFORE-THE-SCREEN"),
              "This program takes the other screen as well, and all the rest")
        if let pid = number(untidy, "pid"), pid > 1 { kill(pid, SIGKILL) }
        check(await until { mess.over } && mess.phase == .ended(nil) && mess.outcome == "Claude Code stopped (ended by a signal)", "It is killed, and the chat says so")
        check(taken().isEmpty && screen(mess).contains("BEFORE-THE-SCREEN") && screen(mess).contains("\n150") && !screen(mess).contains("INSIDE-THE-SCREEN"),
              "The terminal is put back for reading: the first screen with all that was printed, and a mouse that selects text")
        picker.requestClose(mess)

        // MARK: Attention

        let quiet = try project("Quiet", console), loud = try project("Loud", console)
        let shownChat = try open(quiet), other = try open(loud)
        check(await until { screen(shownChat).contains("READY") && screen(other).contains("READY") }, "Two more chats are running")
        picker.show(shownChat)
        bounces = 0; badges = []; beeps = 0; notices = []; withdrawn = []
        shownChat.view.send(txt: "bell\n")
        check(await until { screen(shownChat).contains("did:bell") && beeps == 1 } && !shownChat.attention && bounces == 0 && terminals.attention == 0
              && notices.isEmpty, "A bell in the chat that is shown, in the active app, only sounds")
        // A program that only rings the bell never says that it stopped waiting.
        picker.show(other)
        check(shownChat.attention && shownChat.call == ChatCall() && shownChat.status == "Needs attention" && terminals.attention == 1 && badges.last == 1
              && bounces == 0 && beeps == 1 && notices.isEmpty,
              "Left for another chat with nothing typed in it since, it is marked and counted on the badge, without a sound, a bounce or a notification")
        picker.show(shownChat)
        picker.show(other)
        check(!shownChat.attention && badges.last == 0, "Seen and left again, it is not marked twice for one bell")
        picker.show(shownChat)
        shownChat.view.send(txt: "n9\n")
        check(await until { shownChat.waiting == ChatCall(text: "Build finished") } && !shownChat.attention && notices.isEmpty,
              "A notification in the chat that is shown is heard as a bell is")
        let returnKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        check(!terminals.intercept(returnKey, responder: shownChat.view) && shownChat.waiting == nil, "Return in its terminal answers it, and stays the program's")
        picker.show(other)
        check(!shownChat.attention && badges.last == 0 && bounces == 0 && notices.isEmpty, "Answered before it is left, it gets no mark")
        picker.show(shownChat)
        withdrawn = []
        other.view.send(txt: "bell\n")
        check(await until { other.attention } && other.status == "Needs attention" && bounces == 1 && badges.last == 1 && terminals.attention == 1 && beeps == 2,
              "A bell in a chat that is not shown marks it, bounces the Dock icon once and counts on the badge")
        check(notices == [ChatNotice(id: other.id, project: other.name, call: ChatCall(), sound: false)] && notices[0].body == "Claude Code is waiting for you"
              && other.subtitle == "Claude Code is waiting for you", "It is notified about, silently because the bell rang, and its row says that it waits")
        other.view.send(txt: "bell\nn9\n")
        check(await until { screen(other).contains("did:n9") && notices.count == 2 } && bounces == 1 && badges.last == 1, "More of the same from a marked chat does not bounce again")
        check(notices.last == ChatNotice(id: other.id, project: other.name, call: ChatCall(text: "Build finished"), sound: false)
              && other.subtitle == "Build finished" && withdrawn.isEmpty,
              "Words that come after the bell take the notification's place without a second sound, and a second bell changes nothing")
        picker.show(other)
        check(!other.attention && terminals.attention == 0 && badges.last == 0 && other.status == "Running", "Showing the chat clears the mark and the badge")
        check(withdrawn == [other.id] && other.call == nil && other.subtitle == "New chat", "Its notification is taken back, and its row says again what the chat is")
        for (word, escape) in [("n9", "OSC 9"), ("n99", "OSC 99"), ("n777", "OSC 777")] {
            picker.show(other)
            shownChat.view.send(txt: word + "\n")
            check(await until { shownChat.attention } && badges.last == 1, "A notification escape (\(escape)) marks a chat that is not shown")
            picker.show(shownChat)
        }
        active.update { $0 = false }
        bounces = 0
        // SwiftTerm passes on one bell in a tenth of a second, and this chat rang a moment ago.
        try await Task.sleep(for: .milliseconds(150))
        shownChat.view.send(txt: "bell\n")
        check(await until { shownChat.attention } && bounces == 1 && badges.last == 1, "With the app in the background, the shown chat is marked as well")
        active.update { $0 = true }
        terminals.seen()
        check(!shownChat.attention && badges.last == 0, "Coming back to the app clears the mark of the chat that is shown")

        // MARK: What Claude Code says it is doing

        bounces = 0; notices = []; withdrawn = []
        check(shownChat.activity == nil && shownChat.status == "Running", "A program that reports nothing about itself is simply running")
        shownChat.view.send(txt: "s-work\n")
        check(await until { shownChat.activity == .working } && shownChat.status == "Working" && !shownChat.attention && notices.isEmpty,
              "A chat whose program says that it works is shown as working")
        shownChat.view.send(txt: "s-ask\n")
        check(await until { shownChat.activity == .waiting(ChatCall(headline: "Claude Code has a question", text: "answer: Which colour?")) }
              && !shownChat.attention && notices.isEmpty && bounces == 0,
              "A question in the chat that is shown, in the active app, needs no mark: the person is looking at it")
        let colourQuestion = ChatCall(headline: "Claude Code has a question", text: "answer: Which colour?")
        check(shownChat.waiting == colourQuestion && shownChat.status == "Waiting" && MenuBarItem.detail(shownChat) == "Waiting · New chat"
              && MenuBarItem.symbol(shownChat) == "circle.fill", "Its row and the menu bar say that it waits")
        picker.show(other)
        check(shownChat.attention && shownChat.call == colourQuestion && shownChat.subtitle == "answer: Which colour?" && shownChat.status == "Needs attention"
              && MenuBarItem.detail(shownChat) == "Needs attention · answer: Which colour?" && MenuBarItem.symbol(shownChat) == "bell.badge.fill"
              && terminals.attention == 1 && badges.last == 1 && bounces == 0 && notices.isEmpty,
              "Left for another chat while it still asks, it is marked with the question and counted on the badge, without a sound, a bounce or a notification")
        picker.show(shownChat)
        picker.show(other)
        check(shownChat.attention && badges.last == 1 && bounces == 0 && notices.isEmpty,
              "Seen and left again, it is marked again: its program says that it still waits")
        picker.show(shownChat)
        active.update { $0 = false }
        terminals.away()
        check(shownChat.attention && badges.last == 1 && bounces == 0 && notices.isEmpty,
              "So it is when the app goes to the background or the window closes with the chat shown: the Dock icon counts it")
        active.update { $0 = true }
        terminals.seen()
        check(!shownChat.attention && badges.last == 0, "Back in the app, the mark goes")
        shownChat.view.send(txt: "s-work\n")
        check(await until { shownChat.activity == .working } && shownChat.waiting == nil, "The question is answered, and the program works")
        picker.show(other)
        check(!shownChat.attention && badges.last == 0, "Answered before it is left, it gets no mark")
        picker.show(shownChat)
        shownChat.view.send(txt: "s-idle\n")
        check(await until { shownChat.activity == .idle }, "It is idle again")
        withdrawn = []
        other.view.send(txt: "s-work\ns-permit\n")
        let permission = ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: echo hi")
        check(await until { other.attention } && other.call == permission && other.subtitle == "approve Bash: echo hi" && other.status == "Needs attention"
              && bounces == 1 && badges.last == 1, "A chat that is not shown and asks for permission is marked at once, and its row says for what")
        check(notices == [ChatNotice(id: other.id, project: other.name, call: permission, sound: true)]
              && notices[0].subtitle == "Claude Code asks for permission" && notices[0].body == "approve Bash: echo hi",
              "The notification is titled with the project and says what Claude Code asks, in its own words")
        other.view.send(txt: "s-work\n")
        check(await until { !other.attention } && other.call == nil && withdrawn == [other.id] && badges.last == 0 && other.status == "Working",
              "When Claude Code goes back to work by itself, nothing waits any more: the mark and the notification go")
        other.view.send(txt: "s-done\n")
        check(await until { other.attention } && other.call == .done && other.activity == .done && bounces == 2
              && notices.last == ChatNotice(id: other.id, project: other.name, call: .done, sound: true) && notices.last?.body == "Claude Code is done",
              "Finishing while nobody looks is told as well")
        check(SidebarMood.of(other) == .done && SidebarMood.of(shownChat) == .running,
              "Its mark in the sidebar is the blue check of a turn that finished while another chat was shown")
        picker.show(other)
        check(!other.attention && withdrawn == [other.id, other.id], "Looking at the chat takes that back")
        let told = notices.count
        shownChat.view.send(txt: "s-idle\ns-done\n")
        check(await until { screen(shownChat).contains("did:s-done") && shownChat.activity == .done } && !shownChat.attention && notices.count == told,
              "Done without work before it is nothing new")
        picker.setNotifications(false)
        await picker.settled()
        shownChat.view.send(txt: "s-work\ns-ask\n")
        check(await until { shownChat.attention } && notices.count == told && badges.last == 1 && !picker.notifications && !config.notifications
              && shownChat.subtitle == "answer: Which colour?",
              "With notifications switched off a chat that waits is still marked and counted, and no notification is shown")
        picker.setNotifications(true)
        await picker.settled()
        shownChat.view.send(txt: "s-permit\n")
        check(await until { notices.count == told + 1 } && notices.last == ChatNotice(id: shownChat.id, project: shownChat.name, call: permission, sound: false)
              && picker.notifications && config.notifications, "Switched on again, the next thing it says is notified, quietly because it was waiting already")
        picker.setNotifications(false)
        check(withdrawn.last == shownChat.id && shownChat.attention, "Switching notifications off takes back the ones that are showing, and leaves the marks")
        picker.setNotifications(true)
        await picker.settled()
        picker.show(shownChat)
        check(!shownChat.attention && badges.last == 0, "Shown again, it is clear")
        shownChat.view.send(txt: "s-idle\n")
        other.view.send(txt: "s-idle\n")
        check(await until { shownChat.activity == .idle && other.activity == .idle }, "Both chats are idle again")

        // MARK: A chat that stops by itself

        bounces = 0; notices = []; withdrawn = []
        let turn = Shared<TurnEnd>(.failed("The prompt is too long for this Mac's memory")), turnReads = Shared(0)
        let mine = other.folder
        terminals.turnEnd = { _, folder, _ in turnReads.update { $0 += 1 }; return folder == mine ? turn.get() : .unknown }
        // One report at a time: SwiftTerm may pass on only the last of several that arrive together.
        func report(_ chat: OpenChat, _ word: String, _ state: ChatActivity) async -> Bool {
            chat.view.send(txt: word + "\n")
            return await until { chat.activity == state }
        }
        check(await report(other, "s-work", .working), "It works")
        other.view.send(txt: "s-done\n")
        let refused = ChatCall.stopped("The prompt is too long for this Mac's memory")
        check(await until { other.attention } && other.call == refused && other.stopped && other.status == "Stopped"
              && other.subtitle == "The prompt is too long for this Mac's memory" && bounces == 1 && badges.last == 1,
              "A turn that oMLX refused is not done: the chat is marked as stopped, counted on the badge, and its row says why")
        check(notices == [ChatNotice(id: other.id, project: other.name, call: refused, sound: true)]
              && notices[0].subtitle == "Claude Code stopped" && notices[0].body == "The prompt is too long for this Mac's memory",
              "Its notification says that it stopped and why, with a sound, as a chat that waits gets")
        check(MenuBarItem.symbol(other) == "exclamationmark.circle.fill" && MenuBarItem.detail(other) == "Stopped · The prompt is too long for this Mac's memory",
              "The menu bar marks it as the row does")
        picker.show(other)
        check(!other.attention && other.stopped && other.status == "Stopped" && withdrawn == [other.id]
              && other.subtitle == "The prompt is too long for this Mac's memory"
              && MenuBarItem.symbol(other) == "exclamationmark.circle" && MenuBarItem.detail(other) == "Stopped · The prompt is too long for this Mac's memory",
              "Looking at it clears the mark, the badge and the notification, as for a wait. While the bar over it says why, its row and the menu bar still do, hollow")
        other.dismissTrouble()
        check(!other.stopped && other.status == "Running" && MenuBarItem.symbol(other) == "circle.fill", "Once the bar is put away the chat simply runs")
        picker.show(shownChat)
        turn.set(.unknown)
        let reads = turnReads.get()
        check(await report(other, "s-work", .working), "It works again")
        other.view.send(txt: "s-error\n")
        check(await until { other.attention } && other.call == .failed && other.subtitle == "Claude Code stopped with an error"
              && turnReads.get() == reads + 2 && notices.last?.body == "Claude Code stopped with an error" && notices.last?.sound == true,
              "Claude Code's own word that a turn failed is a stop as well. With nothing in the transcript yet it is looked for once more")
        other.view.send(txt: "s-work\n")
        check(await until { !other.attention }, "Back at work, it is clear again")
        turn.set(.failed("Internal server error (500)"))
        let heard = notices.count
        let finished = await report(other, "s-done", .done), working = await report(other, "s-work", .working)
        check(finished && working, "Done, and at once at work again")
        try await Task.sleep(for: .milliseconds(900))
        check(!other.attention && notices.count == heard && other.activity == .working,
              "A turn's end followed at once by more work is not told: the program has said something since")
        turn.set(.replied)
        other.view.send(txt: "s-done\n")
        check(await until { other.attention } && other.call == .done && !other.stopped && other.status == "Needs attention",
              "A turn whose newest record is a reply is done, as before")
        picker.show(other)
        picker.show(shownChat)
        other.view.send(txt: "s-idle\n")
        check(await until { other.activity == .idle } && !other.attention, "It is idle and clear again")
        terminals.turnEnd = watching.turnEnd

        // MARK: What helps a chat whose turn stopped

        let recovering = try project("Recovering", console)
        let sick = try open(recovering)
        check(await until { screen(sick).contains("READY") }, "A chat whose turns will stop")
        picker.show(shownChat)
        terminals.turnEnd = { _, folder, _ in folder == recovering.path ? .failed(TurnError.memoryExceeded) : .unknown }
        /// A turn that oMLX's memory guard refuses.
        func stall() async -> Bool {
            guard await report(sick, "s-work", .working) else { return false }
            sick.view.send(txt: "s-done\n")
            return await until { sick.trouble != nil }
        }
        check(sick.trouble == nil && !sick.compacts && !picker.resumesElsewhere(sick), "A chat that runs well offers nothing of the sort")
        check(await stall() && sick.trouble == ChatCall.stopped(TurnError.memoryExceeded) && sick.running && sick.compacts && sick.attention
              && picker.resumesElsewhere(sick),
              "A turn that oMLX's memory guard refused leaves the program running, and the bar over its terminal offers Compact and another model")
        picker.show(sick)
        check(!sick.attention && sick.trouble != nil, "Looking at the chat clears its mark. The bar stays until it has helped")
        _ = terminals.takeFocusRequest()
        picker.compact(sick)
        check(sick.trouble == nil && !sick.compacts && terminals.takeFocusRequest() && !sick.compact(),
              "Compact puts the bar away and gives the chat the keyboard. A second one types nothing")
        sick.view.send(txt: "\n")
        check(await until { screen(sick).contains("did:/compact") }, "It typed /compact into the program's input, for Return to send")
        check(await stall(), "The next turn stops as well")
        check(await report(sick, "s-work", .working) && sick.trouble == nil, "A program that is at work again by itself has got past the stop, and the bar goes")
        check(await stall(), "And another")
        sick.dismissTrouble()
        check(sick.trouble == nil && sick.running && !sick.compacts, "Put away, the bar goes and the chat runs on")
        check(await stall(), "Once more")
        let sickLeader = number(recovering, "pid")
        picker.resumeElsewhere(sick)
        check(picker.screen == .models && picker.pendingLaunch && picker.path == recovering.path && sick.running && sick.trouble != nil,
              "Resume with Another Model opens the model sheet for the chat's project, and the chat runs on meanwhile")
        picker.pickModel(medium)
        await picker.settled()
        check(terminals.chats.count(where: { $0 === sick }) == 1 && sick.model == medium && sick.mode == .continue && sick.trouble == nil
              && terminals.shown === sick && picker.saved[recovering.path] == medium,
              "The model chosen there is saved for the project, and the conversation goes on with it in the chat's own row")
        check(await until { sick.running && screen(sick).contains("READY") && number(recovering, "pid") != sickLeader } && gone(sickLeader),
              "The program that ran in it has ended, and a new one runs")
        let goneOn = (try? Data(contentsOf: recovering.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self) }
        check(goneOn == ["--native", "continue", recovering.path, medium, "claude"].map { $0 + "\0" }.joined(),
              "It goes on with the folder's newest conversation, as Resume does when the chat's own is not known")
        picker.requestClose(sick)
        picker.confirmClose()
        terminals.turnEnd = watching.turnEnd
        picker.choose(first.path)
        await picker.settled()
        picker.show(shownChat)

        // A program that quits with an error, or that something kills, while nobody looks.
        let failing = try project("Failing", console), struck = try project("Struck", console)
        let stopping = try open(failing), striking = try open(struck)
        check(await until { screen(stopping).contains("READY") && screen(striking).contains("READY") }, "Two chats that will stop")
        picker.show(shownChat)
        bounces = 0; notices = []; withdrawn = []
        let quit3 = ChatCall(headline: "Claude Code stopped (exit code 3)", stopped: true)
        stopping.view.send(txt: "x-3\n")
        check(await until { stopping.over } && stopping.phase == .ended(3) && stopping.attention && stopping.stopped && stopping.status == "Stopped"
              && stopping.subtitle == "Claude Code stopped (exit code 3)" && bounces == 1 && badges.last == 1
              && notices == [ChatNotice(id: stopping.id, project: stopping.name, call: quit3, sound: true)]
              && notices[0].subtitle.isEmpty && notices[0].body == "Claude Code stopped (exit code 3)",
              "A program that quits with an error is told as a waiting chat is: mark, badge, Dock, sound and notification")
        check(MenuBarItem.symbol(stopping) == "exclamationmark.circle.fill" && stopping.outcome == "Claude Code stopped (exit code 3)",
              "The menu bar marks it, and the bar under it says what happened")
        picker.show(stopping)
        check(!stopping.attention && stopping.status == "Stopped" && MenuBarItem.symbol(stopping) == "exclamationmark.circle" && badges.last == 0,
              "Once looked at it is no longer counted, and its row still says that it stopped")
        picker.show(shownChat)
        if let pid = number(struck, "pid"), pid > 1 { kill(pid, SIGKILL) }
        check(await until { striking.over } && striking.phase == .ended(nil) && striking.attention && striking.subtitle == "Claude Code stopped (ended by a signal)"
              && notices.last?.body == "Claude Code stopped (ended by a signal)" && badges.last == 1,
              "A program that something else killed is told about too")
        picker.show(striking)

        // The person's own ends tell nobody: Ctrl+C in the chat, Close, and the app on its way out.
        let typing = try project("Typing", console), shutting = try project("Shutting", console), going = try project("Going", console)
        let interrupted = try open(typing), shut = try open(shutting), departing = try open(going)
        check(await until { [interrupted, shut, departing].allSatisfy { screen($0).contains("READY") } }, "Three chats that the person ends")
        picker.show(shownChat)
        let quietly = notices.count, counted = badges.count
        interrupted.view.send(txt: "x-130\n")
        check(await until { interrupted.over } && interrupted.phase == .ended(130) && !interrupted.attention && interrupted.status == "Ended",
              "Ctrl+C that ends the harness is the person's, and nothing is told")
        picker.requestClose(shut)
        picker.confirmClose()
        check(!terminals.chats.contains { $0 === shut } && !shut.attention, "Closing a running chat ends it without a word")
        terminals.leaving = true
        if let pid = number(going, "pid"), pid > 1 { kill(pid, SIGTERM) }
        check(await until { departing.over } && !departing.attention, "A chat that ends while the app quits is not told about")
        terminals.leaving = false
        check(notices.count == quietly && badges.count == counted && terminals.attention == 0, "None of them notified, bounced or counted")
        for chat in [stopping, striking, interrupted, departing] { picker.requestClose(chat) }

        // A Claude Code chat that starts while Claude Code's settings send it elsewhere says so over its terminal, and runs.
        let elsewhere = try project("Elsewhere", console)
        let sent = ClaudeOverride(file: elsewhere.appendingPathComponent(".claude/settings.json").path, place: .project,
                                  keys: ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"], local: false)
        overrides.set([sent])
        picker.choose(elsewhere.path)
        picker.pickModel(large)
        await picker.settled()
        picker.launch("new")
        await picker.settled()
        guard let warned = terminals.shown, warned.folder == elsewhere.path else { fatalError("FAILED: no chat opened in Elsewhere") }
        check(picker.startWarnings[warned.id] == [sent] && picker.claudeOverrides == [sent] && warned.phase != .ended(nil),
              "The chat starts, and the warning about the settings file goes with it")
        picker.dismissStartWarning(warned.id)
        check(picker.startWarnings[warned.id] == nil, "Put away, it is gone for that chat")
        overrides.set([])
        picker.requestClose(warned)
        picker.confirmClose()
        // The list is the one the checks below expect: the first project, as it was.
        picker.choose(first.path)
        await picker.settled()
        picker.show(shownChat)

        // MARK: Keeping the Mac awake

        holds = []
        picker.perform(.keepAwake)
        terminals.keepAwake(other, true)
        check(shownChat.wakeful && other.wakeful && terminals.awake && holds == [true], "Two chats that keep the Mac awake are one hold")
        picker.perform(.keepAwake)
        check(!shownChat.keepsAwake && other.wakeful && terminals.awake && holds == [true] && !picker.checked(.keepAwake),
              "Switched off for one of them, the Mac stays awake for the other")
        terminals.keepAwake(other, false)
        check(!terminals.awake && holds == [true, false], "Switched off for the last one, the Mac may sleep again")
        granted = false
        picker.perform(.keepAwake)
        check(!shownChat.keepsAwake && !shownChat.wakeful && !terminals.awake && holds == [true, false, true] && !picker.checked(.keepAwake),
              "When macOS refuses the hold, no chat claims to keep the Mac awake")
        granted = true
        terminals.keepAwake(OpenChat.still(folder: quiet.path, model: large, phase: .running), true)
        check(!terminals.awake && holds.count == 3, "A chat that is not in the window holds nothing")

        /// The holds of this very process, as macOS lists them.
        func holdsListed() -> Int {
            var all: Unmanaged<CFDictionary>?
            guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess,
                  let byProcess = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return -1 }
            return (byProcess[NSNumber(value: getpid())] ?? []).count {
                $0[kIOPMAssertionTypeKey] as? String == kIOPMAssertionTypePreventUserIdleSystemSleep
                    && $0[kIOPMAssertionNameKey] as? String == KeepAwake.reason
            }
        }
        let wakeKeeper = KeepAwake()
        check(holdsListed() == 0 && !wakeKeeper.holding, "Before anyone asks, macOS lists no hold of this process")
        check(wakeKeeper.hold(true) && wakeKeeper.hold(true) && holdsListed() == 1,
              "The hold is one that keeps the Mac from idle sleep, listed once under the app's reason however often it is asked for")
        check(!wakeKeeper.hold(false) && !wakeKeeper.hold(false) && holdsListed() == 0, "Let go, it is gone from the list")

        // MARK: Untrusted titles

        shownChat.view.send(txt: "title\n")
        check(await until { shownChat.title == "evilexe.txt next line" }, "A title with a direction override and control characters is shown as plain text")
        shownChat.view.send(txt: "long\n")
        check(await until { screen(shownChat).contains("did:long") } && shownChat.title.count <= 80 && !shownChat.title.isEmpty,
              "A title of 10,000 characters does no harm and is shown cut, if at all")

        // MARK: Commands and keys while a chat is shown

        picker.show(shownChat)
        check(picker.title(.close) == "Close Chat" && picker.enabled(.close) && picker.enabled(.newChat) && picker.enabled(.continueChat) && picker.enabled(.resume)
              && picker.enabled(.showInFinder) && picker.enabled(.find) && picker.enabled(.nextChat) && picker.enabled(.previousChat)
              && !picker.enabled(.changeModel) && !picker.enabled(.load) && !picker.enabled(.pin) && !picker.enabled(.remove),
              "While a chat is shown, chats start in its project, and the commands that change a project wait for the project")
        picker.perform(.nextChat)
        check(terminals.shown === other && terminals.takeFocusRequest(), "Show Next Chat shows the next chat and gives it the keyboard")
        picker.perform(.nextChat)
        check(terminals.shown === shownChat, "After the last chat comes the first")
        picker.perform(.previousChat)
        check(terminals.shown === other, "Show Previous Chat goes back")
        picker.select(Project(path: first.path))
        check(terminals.shown == nil && picker.title(.close) == "Close Window" && picker.enabled(.changeModel) && picker.enabled(.nextChat),
              "With a project shown, the project's commands are back and Close closes the window")
        picker.perform(.previousChat)
        check(terminals.shown === picker.chatsInOrder.last, "From a project, Show Previous Chat shows the last chat of the sidebar")
        picker.show(other)
        var closed = 0
        picker.closeWindow = { closed += 1 }
        picker.perform(.close)
        check(picker.closeRequest == other.id && closed == 0, "Command-W with a chat shown asks to close the chat, not the window")
        picker.cancelClose()
        picker.select(Project(path: first.path))
        picker.perform(.close)
        check(closed == 1 && picker.closeRequest == nil, "Command-W with a project shown closes the window")

        picker.show(other)
        _ = terminals.takeFocusRequest()
        check(KeyFocus(other.view) == .terminal && KeyFocus(NSOutlineView()) == .window && KeyFocus(NSTextView()) == .field, "The terminal is a keyboard focus of its own")
        let inner = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 20))
        other.view.addSubview(inner)
        check(KeyFocus(inner) == .terminal, "A field inside the terminal, such as its find bar, belongs to the terminal")
        inner.removeFromSuperview()
        func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let everyKey = [key("\u{1B}", 53), key("\t", 48), key("\r", 36), key("\r", 76), key("\u{F700}", 126), key("\u{F701}", 125), key("\u{F702}", 123),
                        key("\u{F703}", 124), key("c", 8, .control), key("d", 2, .control), key("r", 15, .control), key(" ", 49), key("/", 44), key(",", 43),
                        key("w", 13, .command)]
            + "mlecrnfuo123456789".map { key(String($0), 0) }
        let chatsBefore = terminals.chats.count, pathBefore = picker.path
        check(everyKey.allSatisfy { !picker.key($0, focus: .terminal) }, "With the keyboard in the terminal the launcher takes no key: Escape, Tab, Return, arrows, Control combinations, letters or digits")
        await picker.settled()
        check(terminals.shown === other && terminals.chats.count == chatsBefore && picker.path == pathBefore && picker.screen == .projects
              && commands.isEmpty && quits == 0 && picker.closeRequest == nil && !picker.searching && picker.notice.isEmpty,
              "None of those keys started, closed, selected or searched anything")
        check("mlecrnfuo123,".allSatisfy { !picker.key(key(String($0), 0), focus: .window) } && !picker.key(key("\u{1B}", 53), focus: .window)
              && terminals.shown === other && picker.screen == .projects && terminals.chats.count == chatsBefore && quits == 0,
              "With the keyboard in the sidebar and a chat shown, the single-letter shortcuts are off, and Escape does not quit")
        // The sidebar lists each chat under its project. These two are in folders that are not in the list of projects.
        check(picker.key(key("\u{F701}", 125), focus: .window) && terminals.shown === shownChat && !terminals.takeFocusRequest(),
              "The arrow keys move through the open chats under their projects, and the keyboard stays in the sidebar")
        check(picker.key(key("\r", 36), focus: .window) && terminals.takeFocusRequest() && terminals.chats.count == chatsBefore,
              "Return on a chat in the sidebar puts the keyboard into its terminal and starts nothing")
        check(picker.key(key("\u{F701}", 125), focus: .window) && terminals.shown == nil && picker.selected != nil,
              "Past the last open chat the arrow key reaches the projects")
        check(picker.key(key("\u{F700}", 126), focus: .window) && terminals.shown === shownChat, "And back up from the project to the open chat above it")
        picker.search = "We"
        check(terminals.shown == nil && picker.selected?.path == first.path, "Searching for a project shows projects again")
        picker.search = ""

        // MARK: The line under a chat

        func lines(_ records: [[String: Any]]) -> Data {
            records.map { try! JSONSerialization.data(withJSONObject: $0) + Data("\n".utf8) }.reduce(Data(), +)
        }
        /// What Claude Code writes when a session starts: a file named after its process.
        func enlist(_ process: ProcessEntry, _ id: String, in folder: URL, began: Double = Date().timeIntervalSince1970) throws {
            try fm.createDirectory(at: registry, withIntermediateDirectories: true)
            try lines([["pid": Int(process.pid), "sessionId": id, "cwd": folder.path, "kind": "interactive", "startedAt": Int(began * 1000)]])
                .write(to: registry.appendingPathComponent("\(process.pid).json"))
        }
        func reply(_ model: String, _ more: [String: Any] = [:], usage: [String: Int] = [:], side: Bool = false) -> [String: Any] {
            (["type": "assistant", "isSidechain": side, "message": ["model": model, "usage": usage]] as [String: Any]).merging(more) { $1 }
        }
        /// Looks until the line says what it should. A look that is already on its way is waited for.
        func observed(_ done: () -> Bool) async -> Bool {
            await until(.seconds(10)) {
                if done() { return true }
                Task { await picker.observe() }
                return false
            }
        }
        func texts(_ chat: OpenChat) -> [String] { picker.status(of: chat).map(\.text) }
        picker.show(other)
        guard let shell = other.process else { fatalError("FAILED: a running chat has a shell") }
        check(await observed { looks.get() > 0 } && picker.chatFacts[other.id] == nil && texts(other) == [large, "24 of 48 GB"]
              && picker.status(of: other).map(\.kind) == [.model, .modelMemory] && picker.status(of: other)[0].help == "The model this chat was started with",
              "Until Claude Code lists a session for the chat, the line names the model the chat was started with and its memory")
        let sessionID = "0f6d3c1e-5a1b-4c7e-9d2a-3b4c5d6e7f80"
        try enlist(shell, sessionID, in: loud)
        check(await observed { picker.chatFacts[other.id] == ChatFacts() } && texts(other) == [large, "24 of 48 GB"],
              "A session that has no reply yet adds nothing to the line")
        let log = transcripts.appendingPathComponent(Sessions.folderName(loud.path)).appendingPathComponent(sessionID + ".jsonl")
        try fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        var written = lines([
            ["type": "user", "entrypoint": "cli", "message": ["role": "user", "content": "words that are nobody's business"]],
            reply(medium.lowercased(), ["effort": "xhigh"],
                  usage: ["input_tokens": 1000, "cache_creation_input_tokens": 744, "cache_read_input_tokens": 30000, "output_tokens": 1024]),
            reply("helper-model", ["effort": "low"], usage: ["input_tokens": 5], side: true),
            reply("<synthetic>"),
        ])
        try written.write(to: log)
        pace.set(["smaller": Speed(generation: 61.2, prompt: 1234)])
        check(await observed { picker.chatFacts[other.id] == ChatFacts(model: medium.lowercased(), effort: "xhigh", tokens: 32768) },
              "The newest reply of the conversation itself is read: not a helper's, and not a note Claude Code wrote on its own")
        check(!other.crowded && other.subtitle == "New chat", "A context with room left says nothing in the row")
        check(await observed { !picker.recent.isEmpty } && texts(other) == [medium, "xhigh", "32K of 256K", "61 tok/s", "1234 tok/s", "17 of 48 GB"]
              && picker.status(of: other).map(\.kind) == StatusItem.Kind.allCases.filter { !$0.load } && picker.status(of: other)[0].help == "The model that gave the newest reply"
              && picker.status(of: other)[3].help.contains("last hours"),
              "The line then says who answered, with what effort, how full the context is, how fast oMLX is right now, and the model's memory")
        func add(_ record: [String: Any]) throws {
            written += lines([record])
            try written.write(to: log)
        }
        try add(reply(medium.lowercased(), usage: ["input_tokens": 230_000]))
        check(await observed { other.crowded } && other.subtitle == "Context almost full"
              && picker.status(of: other).first { $0.kind == .context }.map { $0.pressure == .warning && $0.text == "225K of 256K" } == true,
              "A conversation that takes most of the model's context window turns the figure in the bar into a warning, and the row says so")
        try add(reply("Some-Other-Model", ["perTurnEffort": "max"], usage: ["input_tokens": 49152]))
        check(await observed { picker.chatFacts[other.id]?.model == "Some-Other-Model" } && texts(other) == ["Some-Other-Model", "max", "48K tokens"],
              "After /model the line follows. A model that oMLX does not list is named as Claude Code names it, with what is known of it")
        check(!other.crowded && other.subtitle == "New chat", "Of a model whose context window is not known nothing is said to be full")
        try add(reply(large, ["effort": "very high\u{1B}[31m"]))
        check(await observed { picker.chatFacts[other.id] == ChatFacts(model: large) } && texts(other) == [large, "24 of 48 GB"],
              "An effort that is not one plain word is not shown")
        try enlist(shell, sessionID, in: loud, began: Double(shell.started) / 1_000_000 - 3600)
        check(await observed { picker.chatFacts[other.id] == nil },
              "A listing that an earlier process with the same number left behind is not this chat's session")
        try enlist(shell, sessionID, in: loud)
        check(await observed { picker.chatFacts[other.id] == ChatFacts(model: large) }, "And the chat's own listing is")

        // The speeds of this moment, which oMLX is asked for while a running chat shows the line.
        check(inquiries.get() == 0 && picker.followEvery == .seconds(2), "Nothing asks oMLX for its speed before the window follows a chat")
        live.set([large: Pace(generation: 871.6), "another": Pace(generation: 5, prompt: 5)])
        await picker.follow()
        check(texts(other) == [large, "872 tok/s", "24 of 48 GB"] && picker.status(of: other).map(\.live) == [false, true, false]
              && picker.status(of: other)[1].help.contains("right now") && picker.followEvery == .seconds(1) && inquiries.get() == 1,
              "While the model writes, the line shows the speed oMLX measures at this moment, and oMLX is asked again a second later")
        live.set([large: Pace(prompt: 3154.4)])
        await picker.follow()
        check(texts(other) == [large, "3154 tok/s", "24 of 48 GB"] && picker.status(of: other)[1].live
              && picker.status(of: other)[1].kind == .prefill, "While it reads a prompt, the line shows how fast it reads")
        live.set([:])
        await picker.follow()
        check(texts(other) == [large, "24 of 48 GB"] && picker.followEvery == .seconds(2) && picker.pace.isEmpty,
              "Once the model rests, the line is back to what it usually shows, and oMLX is asked less often")
        live.set(nil)
        for _ in 0 ..< 5 { await picker.follow() }
        check(inquiries.get() == 8 && picker.followEvery == .seconds(10), "An oMLX that keeps saying nothing is asked rarely")
        live.set([large: Pace(generation: 40)])
        await picker.follow()
        check(texts(other).contains("40 tok/s") && picker.followEvery == .seconds(1), "And it is believed as soon as it answers again")
        let redrawn = Shared(0)
        withObservationTracking { _ = picker.pace } onChange: { redrawn.update { $0 += 1 } }
        live.set([large: Pace(generation: 40.4)])
        await picker.follow()
        check(inquiries.get() == 10 && redrawn.get() == 0 && picker.pace[large]?.generation == 40 && texts(other).contains("40 tok/s"),
              "A speed that reads the same as before is not handed on, so the line is not drawn again for it")
        live.set([large: Pace(generation: 41.2)])
        await picker.follow()
        check(redrawn.get() == 1 && texts(other).contains("41 tok/s"), "One that reads differently is")
        check(Pace.shown([large: Pace(generation: 8.26, prompt: 1234.4)]) == Pace.shown([large: Pace(generation: 8.31, prompt: 1233.6)])
              && Pace.shown([large: Pace(generation: 8.26)]) != Pace.shown([large: Pace(generation: 8.36)])
              && Pace.shown([large: Pace(generation: 5)]) != Pace.shown([large: Pace(generation: 5, prompt: 1)])
              && Pace.shown(["a": Pace(generation: 5)]) != Pace.shown(["b": Pace(generation: 5)]),
              "What counts is the text: a tenth below ten tokens a second, whole ones above, and which figure of which model")
        live.set([large: Pace(generation: 40)])
        await picker.follow()
        picker.attended = false
        await picker.follow()
        check(inquiries.get() == 12 && picker.pace.isEmpty && !texts(other).contains("40 tok/s"),
              "With the window away oMLX is not asked, and the speed of a moment ago is not kept")
        picker.attended = true
        await picker.follow()
        check(inquiries.get() == 13 && texts(other).contains("40 tok/s"), "Back on screen, the line follows again")
        picker.onScreen = false
        await picker.follow()
        check(inquiries.get() == 13 && picker.pace.isEmpty, "Nor is it asked while the window is hidden behind others or in the Dock")
        picker.onScreen = true
        await picker.follow()
        check(inquiries.get() == 14 && texts(other).contains("40 tok/s"), "And it is once the window can be seen again")

        // The listing itself, with processes that never ran.
        let listing = root.appendingPathComponent("listing"), moment = 1_800_000_000.0
        try fm.createDirectory(at: listing, withIntermediateDirectories: true)
        func register(_ pid: Int, _ record: [String: Any]) throws { try lines([record]).write(to: listing.appendingPathComponent("\(pid).json")) }
        func process(_ pid: Int32, after seconds: Double = 0) -> ProcessEntry {
            ProcessEntry(pid: pid, parent: 1, group: pid, started: Int64((moment + seconds) * 1_000_000))
        }
        let ids = (1 ... 7).map { "0000000\($0)-0000-4000-8000-000000000000" }
        try register(4001, ["pid": 4001, "sessionId": ids[0], "cwd": "/a", "startedAt": Int((moment + 1) * 1000)])
        try register(4002, ["pid": 4002, "sessionId": ids[1], "cwd": "/b", "startedAt": Int((moment + 6) * 1000)])
        try register(4003, ["pid": 4444, "sessionId": ids[2], "cwd": "/c"])
        try register(4004, ["pid": 4004, "sessionId": "../../elsewhere", "cwd": "/d"])
        try register(4005, ["pid": 4005, "sessionId": ids[4], "cwd": "relative"])
        try register(4006, ["pid": 4006, "sessionId": ids[5], "cwd": "/f", "startedAt": Int((moment - 60) * 1000)])
        try register(4007, ["pid": 4007, "sessionId": ids[6], "cwd": "/g"])
        try Data("not a listing".utf8).write(to: listing.appendingPathComponent("4008.json"))
        check(LiveSession.entry(for: [process(4002, after: 5), process(4001)], in: listing) == LiveSession.Entry(id: ids[0], folder: "/a")
              && LiveSession.entry(for: [process(4002, after: 5)], in: listing) == LiveSession.Entry(id: ids[1], folder: "/b")
              && LiveSession.entry(for: [process(4007)], in: listing)?.id == ids[6] && LiveSession.entry(for: [], in: listing) == nil,
              "A chat's session is the one its oldest process lists, and a listing that does not say when it began is believed")
        check((4003 ... 4009).filter { $0 != 4007 }.allSatisfy { LiveSession.entry(for: [process(Int32($0))], in: listing) == nil },
              "A listing for another process, with a name that is no session's, a folder that is no path, a start before its process, or no sense at all is passed over")
        check(LiveSession.transcript(LiveSession.Entry(id: sessionID, folder: loud.path), in: transcripts) == log
              && LiveSession.transcript(LiveSession.Entry(id: ids[0], folder: loud.path), in: transcripts) == nil
              && LiveSession.facts(in: log) == ChatFacts(model: large) && LiveSession.facts(in: listing.appendingPathComponent("absent.jsonl")) == nil,
              "The transcript is found in the project's folder under the session's name")

        try? await Task.sleep(for: .milliseconds(100))
        let lookedAt = looks.get()
        picker.perform(.statusBar)
        await picker.settled()
        await picker.observe()
        let askedFor = inquiries.get()
        await picker.follow()
        check(!picker.statusBar && !config.statusBar && texts(other).isEmpty && picker.title(.statusBar) == "Show Status Bar" && looks.get() == lookedAt
              && inquiries.get() == askedFor && picker.pace.isEmpty,
              "Hide Status Bar takes the line away and is saved, and nothing is read or asked for a line that does not show")
        live.set([:])
        picker.perform(.statusBar)
        await picker.settled()
        check(picker.statusBar && config.statusBar && texts(other) == [large, "24 of 48 GB"] && picker.title(.statusBar) == "Hide Status Bar",
              "Show Status Bar brings it back")
        try config.setStatusBar(false)
        picker.reload()
        let hidden = picker.statusBar
        try config.setStatusBar(true)
        picker.reload()
        check(!hidden && picker.statusBar, "A status bar that was switched off elsewhere is taken up when the settings are read again")
        check(texts(OpenChat.still(folder: loud.path, model: "mini", phase: .running)) == ["mini"]
              && texts(OpenChat.still(folder: loud.path, model: "gone", phase: .running)) == ["gone"]
              && texts(OpenChat.still(folder: loud.path, model: large, phase: .ended(0))).isEmpty,
              "A model that is not loaded shows no memory, and a chat that has ended shows no line")
        let typical = StatusItem.line(launched: large, facts: nil, catalog: result, typical: [large: Speed(generation: 42.4, prompt: 510)])
        check(typical.map(\.text) == [large, "42 tok/s", "510 tok/s", "24 of 48 GB"] && typical[1].help.contains("7 days")
              && StatusItem.line(launched: "", facts: nil, catalog: Catalog(state: .offline)).isEmpty
              && Set(StatusItem.Kind.allCases.map { StatusItem(kind: $0, text: "", help: "").symbol }).count == StatusItem.Kind.allCases.count,
              "Without a speed from the last hours the line falls back on the week's, and says which it is")
        let usual = [large: Speed(generation: 166.2, prompt: 3000)]
        func now(_ pace: [String: Pace]) -> [StatusItem] { StatusItem.line(launched: large, facts: nil, catalog: result, live: pace, recent: usual) }
        check(now([large: Pace(generation: 8.26)]).map(\.text) == [large, "8.3 tok/s", "3000 tok/s", "24 of 48 GB"]
              && now([large: Pace(generation: 8.26)]).map(\.live) == [false, true, false, false]
              && now([large: Pace(prompt: 512)]).map(\.text) == [large, "166 tok/s", "512 tok/s", "24 of 48 GB"]
              && now([large: Pace(prompt: 512)]).map(\.live) == [false, false, true, false]
              && now([large: Pace(prompt: 512)])[1].help.contains("last hours")
              && now(["other": Pace(generation: 9, prompt: 9)]).map(\.text) == [large, "166 tok/s", "3000 tok/s", "24 of 48 GB"]
              && now([:]).allSatisfy { !$0.live },
              "A speed that is not being measured this moment keeps its usual figure, so the line holds its shape, and another model's work is not this chat's")
        let brief = try open(try project("Brief", console))
        check(await until { screen(brief).contains("READY") } && terminals.shown === brief, "One more chat runs and is shown")
        guard let briefShell = brief.process else { fatalError("FAILED: a running chat has a shell") }
        try enlist(briefShell, ids[2], in: loud)
        check(await observed { picker.chatFacts[brief.id] == ChatFacts() }, "Its session is found as well")
        picker.requestClose(brief)
        picker.confirmClose()
        let cleared = await until { !terminals.busy }
        check(cleared && picker.chatFacts[brief.id] == nil && picker.chatFacts[other.id] != nil, "Closing a chat forgets what was read about it")
        try await statusLoad(root.appendingPathComponent("status-load"), result)

        // MARK: Shift+Return, dropped files, text size, colours

        let raw = try open(try project("Raw", #"""
        stty raw -echo
        printf 'RAW\r\n'
        b=$(dd bs=1 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
        printf 'BYTE:%s\r\n' "$b"
        printf '\033[>1u'
        printf 'KITTY\r\n'
        dd bs=1 count=1 >/dev/null 2>&1
        stty sane
        """#))
        check(await until { screen(raw).contains("RAW") }, "A program can put the terminal into raw mode")
        let shiftReturn = key("\r", 36, .shift), plainReturn = key("\r", 36)
        check(!terminals.intercept(plainReturn, responder: raw.view) && !terminals.intercept(shiftReturn, responder: NSOutlineView())
              && !terminals.intercept(shiftReturn, responder: other.view) && terminals.intercept(shiftReturn, responder: raw.view),
              "Shift+Return in the shown chat's terminal is answered by the app. Return, and keys elsewhere, are not")
        check(await until { screen(raw).contains("BYTE:0a") }, "The program gets a line feed for Shift+Return")
        check(await until { screen(raw).contains("KITTY") && !raw.view.keyboardEnhancementFlags.isEmpty } && !terminals.intercept(shiftReturn, responder: raw.view),
              "Once the program has switched on the kitty keyboard protocol, Shift+Return is the terminal's to report")
        raw.view.send(txt: "x")
        check(await until { raw.phase == .ended(0) }, "The raw-mode program ends")
        picker.requestClose(raw)

        let dropped = [URL(fileURLWithPath: "/tmp/My File (1).png"), URL(fileURLWithPath: "/tmp/it's.txt")]
        check(!raw.drop(dropped) && !other.drop([]) && !other.drop([URL(string: "https://example.com")!]), "Nothing is typed into an ended chat, and a link is not a file")
        check(other.drop(dropped), "Files dropped on a running chat are taken")
        // A paste goes through SwiftTerm's own queue, so the line is ended only once it has arrived.
        check(await until { screen(other).contains("it\\'s.txt") }, "The dropped paths arrive in the terminal")
        other.view.send(txt: "\n")
        check(await until { screen(other).contains(#"did:/tmp/My\ File\ \(1\).png /tmp/it\'s.txt"#) }, "They are typed as quoted paths with a space after each")
        // One that is kept to its folder can't read the person's file: it gets a copy, and the window says so.
        let desktop = root.appendingPathComponent("desktop"), aside = root.appendingPathComponent("aside").path, mode = other.chatMode
        try FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        try Data("beans".utf8).write(to: desktop.appendingPathComponent("beans.txt"))
        other.chatMode.keptTo = { KeptFiles(readable: [$0.folder], into: aside, tells: false, aside: true) }
        check(other.drop([desktop.appendingPathComponent("beans.txt")]) && !FileManager.default.fileExists(atPath: other.folder + "/beans.txt"), "A file from elsewhere is taken in a chat that is kept to its folder")
        check(await until { picker.notice == "beans.txt goes as a copy: the chat can't change your file." } && FileManager.default.fileExists(atPath: aside + "/beans.txt"),
              "It goes as a copy that the chat can read: \(picker.notice)")
        check(await until { screen(other).contains("beans.txt") }, "whose path is typed")
        other.chatMode = mode
        picker.notice = ""

        picker.show(other)
        picker.perform(.biggerText)
        picker.perform(.biggerText)
        await picker.settled()
        check(terminals.fontSize == 15 && other.view.font.pointSize == 15 && shownChat.view.font.pointSize == 15 && config.fontSize == 15,
              "Bigger changes the text of every open chat and is saved")
        picker.reload()
        check(terminals.fontSize == 15, "Reading the settings again keeps the size")
        for _ in 0 ..< 20 { picker.perform(.biggerText) }
        await picker.settled()
        check(terminals.fontSize == 24 && !picker.enabled(.biggerText) && picker.enabled(.smallerText) && config.fontSize == 24, "Text stops growing at 24 points")
        for _ in 0 ..< 20 { picker.perform(.smallerText) }
        await picker.settled()
        check(terminals.fontSize == 10 && !picker.enabled(.smallerText) && config.fontSize == 10, "And stops shrinking at 10")
        picker.perform(.defaultText)
        await picker.settled()
        check(terminals.fontSize == 13 && other.view.font.pointSize == 13 && config.fontSize == 13, "Default Text Size is 13 points")
        let fresh = try open(plain)
        check(await until { fresh.phase == .ended(0) } && fresh.view.font.pointSize == 13, "A new chat starts at the size that is set")
        picker.requestClose(fresh)

        let system = TerminalFont.font(13).fontName
        check(terminals.fontFamily == TerminalFont.system && other.view.font.fontName == system, "Until a font is chosen the terminal has the system's")
        picker.setFontFamily("Menlo")
        await picker.settled()
        check(terminals.fontFamily == "Menlo" && other.view.font.fontName == "Menlo-Regular" && shownChat.view.font.fontName == "Menlo-Regular"
              && other.view.font.pointSize == 13 && config.fontFamily == "Menlo" && picker.settingsNotice.isEmpty,
              "A font chosen in Settings changes the text of every open chat and is saved")
        picker.perform(.biggerText)
        await picker.settled()
        check(other.view.font.fontName == "Menlo-Regular" && other.view.font.pointSize == 14, "Bigger keeps the font")
        picker.perform(.defaultText)
        await picker.settled()
        let inMenlo = try open(plain)
        check(await until { inMenlo.phase == .ended(0) } && inMenlo.view.font.fontName == "Menlo-Regular" && inMenlo.view.font.pointSize == 13,
              "A new chat starts in the font that is set")
        picker.requestClose(inMenlo)
        picker.reload()
        check(terminals.fontFamily == "Menlo" && other.view.font.fontName == "Menlo-Regular", "Reading the settings again keeps the font")
        // What another window of the app, or a hand, wrote into the settings.
        try config.setFontFamily("Courier New")
        picker.reload()
        check(terminals.fontFamily == "Courier New" && other.view.font.familyName == "Courier New",
              "A font that was set elsewhere is taken up when the settings are read again")
        try config.setFontFamily("No Such Font 4711")
        picker.reload()
        check(terminals.fontFamily == "No Such Font 4711" && other.view.font.fontName == system,
              "A font that is not installed leaves the system's font in the terminal, and the choice stands for when it is back")
        picker.setFontFamily(TerminalFont.system)
        await picker.settled()
        check(terminals.fontFamily.isEmpty && config.fontFamily.isEmpty && other.view.font.fontName == system
              && (try? String(contentsOf: config.file("font-family"), encoding: .utf8)) == "\n", "System Monospaced is the font macOS brings")
        picker.listFonts()
        check(await until { picker.fontFamilies.contains("Menlo") } && !picker.fontFamilies.contains("Helvetica"),
              "The Settings window lists the fonts when it opens")

        let colours = try project("Colours", #"""
        ask() { stty raw -echo; printf '\033]11;?\007'; r=$(dd bs=1 count=23 2>/dev/null | od -An -c | tr -d ' \n'); stty sane; echo "BG$1:$r"; }
        ask 1
        IFS= read -r rest
        ask 2
        IFS= read -r rest
        """#)
        check(terminals.theme == .light, "Chats start light until the app says otherwise")
        let painted = try open(colours)
        check(await until { screen(painted).contains("BG1:033]11;rgb:ffff/ffff/ffff") }, "A program that asks for the background colour is told the light one")
        terminals.setTheme(.dark)
        check(painted.view.nativeBackgroundColor == TerminalTheme.color(0x1E1E1E) && other.view.nativeBackgroundColor == TerminalTheme.color(0x1E1E1E)
              && painted.view.nativeForegroundColor == TerminalTheme.color(TerminalTheme.dark.text),
              "When the appearance changes, every open chat changes with it")
        painted.view.send(txt: "\n")
        check(await until { screen(painted).contains("BG2:033]11;rgb:1e1e/1e1e/1e1e") }, "And the same program is then told the dark colour")
        let night = try open(plain)
        check(night.view.nativeBackgroundColor == TerminalTheme.color(0x1E1E1E), "A chat opened in dark mode starts dark")
        terminals.setTheme(.light)
        picker.requestClose(night)
        painted.view.send(txt: "\n")
        check(await until { painted.over }, "The program that asked for the colours ends")
        picker.requestClose(painted)

        // MARK: What can go wrong

        var lost = setup
        lost.shell = ChatShell(path: root.appendingPathComponent("no-such-shell").path, flags: [])
        let shellless = terminals.open(try ChatLaunch.make(mode: .new, path: plain.path, model: large, setup: lost), mode: .new, model: large)
        shellless.begin()
        check(await until { shellless.over } && shellless.phase == .ended(127) && shellless.outcome == "The chat could not be started (code 127)",
              "A shell that cannot be run ends the chat at once, with a word about it")
        picker.requestClose(shellless)
        let quick = try open(try project("Quick", #"echo "oMLX is not running."; exit 3"#))
        check(await until { quick.phase == .ended(3) } && screen(quick).contains("oMLX is not running.") && quick.outcome == "Claude Code stopped (exit code 3)",
              "A program that gives up within a second leaves its reason in the terminal")
        picker.requestClose(quick)

        let big = try open(try project("Big", #"""
        yes "$(printf 'x%.0s' $(seq 1 119))" | head -c 200000000
        echo
        echo BIG-DONE
        """#))
        let memoryBefore = resident(), bigStart = clock.now
        // Its text is looked at once it is over: taking 10,000 lines out again and again would hold up what is still to come.
        check(await until(.seconds(120)) { big.over && screen(big).contains("BIG-DONE") }, "200 MB of output goes through the terminal")
        check(await until { big.over }, "And the program that printed it ends")
        let grown = resident() - memoryBefore
        print("      (200 MB of output took \(clock.now - bigStart), memory grew by \(grown / 1_048_576) MB)")
        check(grown < 400 * 1_048_576 && screen(big).split(separator: "\n").count <= 10_200,
              "After 200 MB of output the terminal holds 10,000 lines of scrollback and no more")
        picker.requestClose(big)

        var scriptless = setup
        scriptless.script = { nil }
        let orphan = PickerState(store: config, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _, _ in result },
                                 services: inert, setup: scriptless)
        orphan.catalog = result
        orphan.choose(first.path)
        orphan.launch("new")
        await orphan.settled()
        check(orphan.terminals.chats.isEmpty && orphan.notice == LauncherError.script.rawValue && commands.isEmpty,
              "Without the launcher script nothing opens, and the window says to rebuild the app")
        let vanishing = try project("Vanishing", "exit 0")
        picker.choose(vanishing.path)
        picker.pickModel(large)
        await picker.settled()
        try fm.removeItem(at: vanishing)
        let countBefore = terminals.chats.count
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == countBefore && picker.notice == LauncherError.missing.rawValue, "A folder that disappears before the start opens no chat")

        // The shells the app really starts, as it starts them: a login shell that is interactive and hands over
        // to the script. Their own files come from the throwaway home, so nothing of the owner's is read.
        try "".write(to: throwaway.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        for path in ["/bin/zsh", "/bin/bash"] {
            var real = setup
            real.shell = ChatShell.named(path)
            let odd = try project("-e \"$(id)\" 'x' `id` \\ š 名 " + real.shell.name, "echo SHELL-DONE; exit 4")
            let model = "odd $HOME `id` 'm' \"q\" -x"
            let chat = terminals.open(try ChatLaunch.make(mode: .new, path: odd.path, model: model, setup: real), mode: .new, model: model)
            chat.begin()
            check(await until { chat.over } && chat.phase == .ended(4) && screen(chat).contains("SHELL-DONE") && real.shell.flags == ["-l", "-i"],
                  "\(real.shell.name) -l -i runs the script and passes its exit status on")
            let passed = (try? Data(contentsOf: odd.appendingPathComponent("args"))).map { String(decoding: $0, as: UTF8.self) }
            let handed = ((try? String(contentsOf: odd.appendingPathComponent("env"), encoding: .utf8)) ?? "").split(separator: "\n")
            check(passed == ["--native", "new", odd.path, model, "claude"].map { $0 + "\0" }.joined() && handed.contains("HOME=\(throwaway.path)")
                  && handed.contains("SHELLSTAR_EMBEDDED=1") && handed.contains("TERM=xterm-256color"),
                  "\(real.shell.name) hands a folder that starts with a dash, quotes, a dollar, backticks and a backslash over byte for byte")
            picker.requestClose(chat)
        }

        // A chat that is closed before its program was started, while another one starts.
        let unborn = try project("Unborn", "echo BORN; sleep 300")
        let early = terminals.open(try ChatLaunch.make(mode: .new, path: unborn.path, model: large, setup: setup), mode: .new, model: large)
        let beside = terminals.open(try ChatLaunch.make(mode: .new, path: quiet.path, model: large, setup: setup), mode: .new, model: large)
        check(early.phase == .starting && beside.phase == .starting && terminals.quitQuestion?.contains("running chats") == true,
              "A chat that is about to start counts as running when the app asks before quitting")
        picker.requestClose(early)
        check(picker.closeRequest == early.id, "Closing a chat that is still starting asks, as for a running one")
        picker.confirmClose()
        // The start that was put off for a moment, in case the window never places the terminal, comes due now.
        try await Task.sleep(for: .milliseconds(700))
        check(early.over && !fm.fileExists(atPath: unborn.appendingPathComponent("pid").path) && beside.running
              && !terminals.chats.contains { $0 === early }, "Closed before its start, a chat never runs its program, and the chat beside it starts")
        check(await until { screen(beside).contains("READY") }, "The other chat is not disturbed")
        picker.requestClose(beside)
        picker.confirmClose()

        // The folder of an ended chat goes away, and then Resume and New Chat are pressed under it.
        let fleeting = try open(try project("Fleeting", "exit 0"))
        check(await until { fleeting.phase == .ended(0) }, "A chat ends")
        try fm.removeItem(atPath: fleeting.folder)
        picker.resume(in: fleeting)
        await picker.settled()
        check(fleeting.phase == .ended(0) && picker.notice == LauncherError.missing.rawValue && terminals.chats.contains { $0 === fleeting },
              "Resume under a chat whose folder is gone says so and leaves the chat and its text")
        picker.restart(fleeting)
        await picker.settled()
        check(fleeting.over && picker.notice == LauncherError.missing.rawValue, "So does New Chat")
        picker.requestClose(fleeting)
        picker.notice = ""

        // The same project twice, and a project that leaves the list while its chat runs.
        picker.choose(quiet.path)
        picker.pickModel(medium)
        await picker.settled()
        picker.launch("new")
        await picker.settled()
        guard let twin = terminals.shown, twin !== shownChat else { fatalError("FAILED: no second chat for the project") }
        twin.begin()
        check(await until { screen(twin).contains("READY") } && twin.folder == shownChat.folder && twin.model == medium && shownChat.running
              && twin.view !== shownChat.view, "The same project can have two chats open, each with its own terminal")
        picker.edit(Project(path: quiet.path), remove: true)
        await picker.settled()
        check(!picker.projects.contains { $0.path == quiet.path } && twin.running && shownChat.running && terminals.chats.contains { $0 === twin },
              "Removing a project from the list leaves its open chats running")
        picker.show(twin)
        check(terminals.shown === twin && picker.enabled(.newChat), "The chat of a removed project can still be shown, and New Chat still applies")
        let beforeNew = terminals.chats.count
        picker.perform(.newChat)
        await picker.settled()
        check(terminals.chats.count == beforeNew && terminals.shown == nil && picker.projects.contains { $0.path == quiet.path }
              && picker.selected?.path == quiet.path && picker.drafts.focus == quiet.path, "Command-N in a shown chat goes to that chat's project, and lists it again")
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == beforeNew + 1 && terminals.shown?.folder == quiet.path, "where another chat begins")
        terminals.shown?.begin()

        // A folder dropped on the window, or handed over by another copy of the app, while a chat is shown.
        picker.show(twin)
        check(picker.open([first]) && terminals.shown == nil && picker.selected?.path == first.path && twin.running,
              "A folder dropped on the window while a chat is shown selects the project and leaves the chat running")
        picker.show(twin)
        let opened = terminals.chats.count
        picker.open([first], launch: true)
        await picker.settled()
        check(terminals.chats.count == opened && terminals.shown == nil && picker.path == first.path && picker.drafts.focus == first.path && twin.running && commands.isEmpty,
              "A folder opened with the app while chats run shows its page, to write in, and leaves them running")
        picker.launch("new")
        await picker.settled()
        check(terminals.chats.count == opened + 1 && terminals.shown?.folder == first.path && commands.isEmpty, "where one more chat begins in the window")
        terminals.shown?.begin()

        // MARK: The launcher script itself, with a pretend chat
        //
        // Up to here a stand-in played the script. This is the real Shellstar.command, as the app starts it. It is
        // copied into a bundle of its own, whose helper knows one model and asks no server. Its omlx-cli is the demo
        // program, which opens a pretend chat. `open` and `osascript` are stand-ins that only write down that they ran.
        let demo = fm.currentDirectoryPath + "/build/Demo"
        guard fm.isExecutableFile(atPath: demo) else { fatalError("FAILED: build/Demo is there. Tests/run.sh builds it") }
        let bundle = root.appendingPathComponent("Real.app/Contents"), tools = root.appendingPathComponent("bin")
        let settings = root.appendingPathComponent("real-config")
        for folder in [bundle.appendingPathComponent("Resources"), bundle.appendingPathComponent("MacOS"), tools, settings] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let genuineScript = bundle.appendingPathComponent("Resources/Shellstar.command")
        try fm.copyItem(atPath: "Shellstar.command", toPath: genuineScript.path)
        func tool(_ url: URL, _ text: String) throws {
            try ("#!/bin/sh\n" + text + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try tool(bundle.appendingPathComponent("MacOS/Launcher"),
                 #"if [ "$1" = --snapshot ]; then printf 'status\tready\tOnline\nmodel\tQwen4\t1M · Loaded\t1\n'; fi"#)
        for name in ["open", "osascript"] { try tool(tools.appendingPathComponent(name), #"echo "$0 $*" >> "$HOME/windows""#) }
        // How long the script means to wait is read from what it asks of `sleep`: on a busy Mac each turn takes longer.
        try tool(tools.appendingPathComponent("sleep"), #"echo "$1" >> "$HOME/waits"; exec /bin/sleep "$1""#)
        try "MODEL=\"\"\nWINDOW_SIZE=\"\"\nANIMATE=0\nMOUSE=0\nMIN_SESSION=2\n".write(to: settings.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        var genuine = ChatSetup()
        genuine.script = { genuineScript.path }
        genuine.shell = ChatShell(path: "/bin/sh", flags: [])
        genuine.release = "0.4.0"
        genuine.environment = ["HOME": throwaway.path, "PATH": tools.path + ":/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "en_US.UTF-8",
                               "SHELLSTAR_CONFIG_DIR": settings.path, "SHELLSTAR_OMLX_CLI": demo, "CLAUDE_CONFIG_DIR": root.appendingPathComponent("claude").path]
        let tea = try project("Pretend Čaj", "")
        func pretend(_ mode: ChatMode, model: String = "Qwen4", in chat: OpenChat? = nil) throws -> OpenChat {
            let launch = try ChatLaunch.make(mode: mode, path: tea.path, model: model, setup: genuine)
            let chat = chat.map { terminals.restart($0, launch, mode: mode, model: model); return $0 } ?? terminals.open(launch, mode: mode, model: model)
            chat.begin()
            return chat
        }
        let acted = try pretend(.new)
        check(await until { screen(acted).contains("╰") && screen(acted).contains("Pretend chat") && acted.title == "✳ Pretend chat"
                            && !acted.view.keyboardEnhancementFlags.isEmpty }
              && screen(acted).contains("Pretend Čaj") && screen(acted).contains("new chat") && screen(acted).contains("Qwen4") && acted.running,
              "The script prints its card for the folder and the model, and starts the tool, which names the chat and asks for the keyboard protocol")
        let cast = ProcessTree.members(of: acted.view.process.shellPid, in: ProcessTree.table())
        check(cast.count >= 2 && cast.contains { $0.pid == acted.view.process.shellPid }, "The script and the tool are both the chat's processes")
        let places = cast.compactMap { place(of: $0.pid) }
        check(place(of: acted.view.process.shellPid) == "/"
              && places.contains((try? tea.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? "-"),
              "The real script stays out of the project, where no file of it can pass for a program of the script's own, and the tool is in it")
        terminals.show(nil)
        acted.view.send(txt: "hello\r")
        check(await until { acted.attention && acted.title == "✳ Pretend: hello" } && screen(acted).contains("Pretend answer 1."),
              "A message is answered, and the answer's bell and notification mark the chat while another thing is shown")
        acted.view.send(txt: "/exit\r")
        check(await until { acted.over } && acted.phase == .ended(0) && acted.outcome == "Chat ended" && acted.view.keyboardEnhancementFlags.isEmpty
              && screen(acted).contains("Pretend answer 1.") && !screen(acted).contains("session ended") && cast.allSatisfy { !ProcessTree.alive($0) },
              "/exit ends the script with the tool's status 0: the chat has ended, its text stays, and no menu of the script follows")
        _ = try pretend(.continue, in: acted)
        check(await until { screen(acted).contains("╰") && screen(acted).contains("Continuing the last pretend chat.") } && screen(acted).contains("continuing the last chat"),
              "Resume under it starts the script again with continue, and the tool gets --continue")
        acted.view.send(txt: "/fail\r")
        check(await until { acted.over } && acted.phase == .ended(3) && acted.outcome == "Claude Code stopped (exit code 3)",
              "A tool that quits with status 3 gives the chat that status")
        _ = try pretend(.new, model: "Qwen9", in: acted)
        check(await until { acted.over } && acted.phase == .ended(78) && acted.title == "Could not start" && acted.subtitle == "Could not start"
              && screen(acted).contains("Qwen9 is unavailable") && acted.outcome == "The chat could not be started",
              "A model that is gone starts nothing: the script says why, calls the chat Could not start and ends with status 78, without waiting for a key")
        _ = try pretend(.new, in: acted)
        check(await until { screen(acted).contains("╰") }, "The chat starts once more")
        acted.view.send(txt: "/hang\r")
        check(await until { screen(acted).contains("A pretend hang") }, "Its tool stops answering and ignores SIGHUP and SIGTERM")
        // First the hang-up alone, which a closing terminal sends: the app, which kills what is left after 2 seconds, has no part in this.
        let deaf = ProcessTree.members(of: acted.view.process.shellPid, in: ProcessTree.table()), waits = throwaway.appendingPathComponent("waits")
        let openings = throwaway.appendingPathComponent("windows"), hangup = ContinuousClock().now
        try? fm.removeItem(at: waits)
        kill(acted.view.process.shellPid, SIGHUP)
        check(await until(.seconds(20)) { acted.over } && acted.phase == .ended(129) && deaf.count >= 2 && !deaf.contains(where: ProcessTree.alive),
              "A hang-up ends the script, and the script ends the tool that hangs")
        let secondsGiven = ((try? String(contentsOf: waits, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { Double($0) }.reduce(0, +)
        check(secondsGiven > 1.4 && secondsGiven < 2 && ContinuousClock().now - hangup > .seconds(1.4) && !fm.fileExists(atPath: openings.path),
              "The script gives the tool its second and a half, for both of the app's signals, and then kills it, sooner than the app would have. Nothing was opened")
        _ = try pretend(.new, in: acted)
        check(await until { screen(acted).contains("╰") }, "The chat starts after that as well")
        acted.view.send(txt: "/hang\r")
        check(await until { screen(acted).contains("A pretend hang") }, "Its tool hangs again")
        let hung = ProcessTree.members(of: acted.view.process.shellPid, in: ProcessTree.table()), holding = masters()
        terminals.close(acted)
        check(await until(.seconds(6)) { !hung.contains(where: ProcessTree.alive) } && hung.count >= 2 && holding > ptys && !fm.fileExists(atPath: openings.path),
              "Closing the chat ends the script and the tool that hangs")

        // MARK: Terminal as the place for chats

        picker.setChatPlace(.terminal)
        await picker.settled()
        check(config.chatPlace == .terminal && picker.chatPlace == .terminal, "Open Chats In is saved")
        let inWindow = terminals.chats.count
        picker.select(Project(path: first.path))
        picker.launch("new")
        await picker.settled()
        check(commands == [["--native", "new", first.path, large, "claude"]] && terminals.chats.count == inWindow && quits == 0,
              "With Terminal as the setting a chat goes to Terminal, and the app stays while chats are open in the window")
        picker.openTerminal()
        await picker.settled()
        check(commands.last == [] && quits == 0, "Open Terminal Menu does not quit the app either while chats are open")
        await terminals.closeAll()
        check(terminals.chats.isEmpty && !terminals.busy, "Every chat of these checks is closed")
        picker.launch("continue")
        await picker.settled()
        check(commands.last == ["--native", "continue", first.path, large, "claude"] && quits == 1 && terminals.chats.isEmpty,
              "With no chat open, handing a chat to Terminal quits the app as before")
        picker.openTerminal()
        await picker.settled()
        check(quits == 2, "And so does Open Terminal Menu")
        picker.setChatPlace(.window)
        await picker.settled()
        check(config.chatPlace == .window, "This Window can be chosen again")

        // MARK: Quitting and closing the window with chats open

        guard let app = NSApp as? TestApp else { fatalError("FAILED: The checks must not use the real application object") }
        // Without the item in the menu bar the app is its window: closing it ends the chats, and asks first.
        let deskStore = Store(root.appendingPathComponent("desk"))
        try deskStore.setMenuBar(false)
        let desk = PickerState(store: deskStore, handoff: { commands.append($0) }, chats: { _ in sample },
                               fetch: { _, _ in result }, services: inert, setup: setup)
        let delegate = AppDelegate(forceWindow: true, state: desk)
        var windows: [NSWindow] = [], questions: [String] = [], answer = false
        delegate.front = { window, _ in windows.append(window) }
        delegate.confirm = { questions.append($0); return answer }
        typedSwitches(true)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        check(typedChanges.isEmpty, "The app turns off what macOS changes in typed text, for all its fields: \(typedChanges)")
        // The window of the checks is never on a screen, so it has no room to make.
        desk.terminals.makeRoom = {}
        desk.terminals.effects = terminals.effects
        guard let main = windows.first else { fatalError("FAILED: The app delegate makes a window") }
        func start(_ folder: URL) throws -> OpenChat {
            let chat = desk.terminals.open(try ChatLaunch.make(mode: .new, path: folder.path, model: large, setup: setup), mode: .new, model: large)
            chat.begin()
            return chat
        }
        check(delegate.applicationShouldTerminate(app) == .terminateNow && delegate.windowShouldClose(main) && questions.isEmpty,
              "With no chat open, quitting and closing the window ask nothing")
        let kept = try start(quiet)
        check(await until { screen(kept).contains("READY") }, "A chat runs in the app delegate's window")
        let asks = app.replies.count, ends = app.quits
        check(delegate.applicationShouldTerminate(app) == .terminateCancel && questions == ["Quit and end 1 running chat?"] && kept.running
              && desk.terminals.chats.count == 1, "Quit with a chat running asks first, and Cancel keeps the chat and the app")
        check(!delegate.windowShouldClose(main) && questions.count == 2 && kept.running, "Closing the window asks the same, and Cancel keeps the window")
        // Another copy of the app that was asked to open a folder hands it over. Any process can post that.
        desk.show(kept)
        let fronts = windows.count
        DistributedNotificationCenter.default().postNotificationName(AppDelegate.show, object: WindowClaim.key(desk.store),
                                                                     userInfo: ["folders": [stubborn.path]], deliverImmediately: true)
        check(await until { desk.path == stubborn.path && windows.count > fronts } && desk.terminals.shown === kept && kept.running,
              "A folder that is handed over is listed and selected, and the running chat that is shown keeps the window and the keyboard")
        check(desk.open([detached]) && desk.terminals.shown == nil && desk.path == detached.path,
              "A folder that is dropped on the window is shown at once")
        desk.show(kept)
        let spare = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        let fixed = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let question = Attached(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        question.owner = main
        for made in [spare, fixed, question] { made.isReleasedWhenClosed = false }
        check(AppDelegate.aside(key: spare, main: main) === spare && AppDelegate.aside(key: main, main: main) == nil
              && AppDelegate.aside(key: nil, main: main) == nil && AppDelegate.aside(key: fixed, main: main) == nil
              && AppDelegate.aside(key: question, main: main) == nil,
              "Command-W closes Settings or About when that window has the keyboard. The launcher's window and a question on it are the launcher's own")
        check(delegate.windowShouldClose(NSWindow()) && questions.count == 2, "Another window, such as Settings, closes without a question")
        answer = true
        let keptPid = number(quiet, "pid")
        check(delegate.applicationShouldTerminate(app) == .terminateLater && questions.count == 3, "After a yes the quit waits for the chats to end")
        check(await until { app.replies.count == asks + 1 } && app.replies.last == true && desk.terminals.chats.isEmpty && gone(keptPid) && app.quits == ends,
              "Then every chat's program has ended, and the app is told to go on quitting")
        // A launch that is on its way when the app is told to quit: its chat opens while the app waits.
        desk.catalog = result
        desk.choose(quiet.path)
        desk.pickModel(large)
        await desk.settled()
        desk.launch("new")
        let answered = app.replies.count
        check(desk.busy && desk.terminals.chats.isEmpty && delegate.applicationShouldTerminate(app) == .terminateLater && questions.count == 3,
              "A chat is being launched when the app is told to quit. Nothing runs yet, so nothing is asked")
        check(await until { app.replies.count == answered + 1 } && app.replies.last == true && desk.terminals.chats.isEmpty && !desk.terminals.busy && !desk.busy,
              "The chat of that launch is ended before the app goes: no chat outlives the quit that it raced")
        let last = try start(stubborn)
        check(await until { screen(last).contains("STUBBORN") } && desk.terminals.quitQuestion == "Quit and end 1 running chat?", "One more chat, which ignores what it is told")
        let lastPids = [number(stubborn, "pid"), number(stubborn, "grandchild")]
        check(delegate.windowShouldClose(main) && questions.count == 4 && last.running, "A yes lets the window close")
        delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: main))
        // AppKit quits an app whose last window has closed. That quit comes before the chats' programs are gone.
        let replies = app.replies.count
        check(desk.terminals.chats.isEmpty && desk.terminals.busy && delegate.applicationShouldTerminate(app) == .terminateLater && questions.count == 4,
              "The quit that AppKit sends after the window has closed asks nothing more, and waits for the programs to end")
        check(await until { app.quits == ends + 1 && app.replies.count == replies + 1 } && lastPids.allSatisfy(gone) && !desk.terminals.busy && questions.count == 4,
              "Closing the window ends the chats first, by force where it must, and then the app, with no second question")
        check(delegate.applicationShouldTerminate(app) == .terminateNow && questions.count == 4, "The quit that follows asks nothing and waits for nothing")

        // MARK: The item in the menu bar, and a window that closes while chats run

        try await menuBarMark(temp)
        check(ChatTally().summary == "No chat is running" && ChatTally(running: 1).summary == "1 chat running"
              && ChatTally(running: 3, working: 1, waiting: 2).summary == "3 chats running, 1 working, 2 waiting for you"
              && ChatTally(running: 0, waiting: 1).summary == "0 chats running, 1 waiting for you",
              "What the item says about the chats, for the tooltip and VoiceOver")
        check(MenuBarMark.label(0) == "" && MenuBarMark.label(3) == "3" && MenuBarMark.label(12) == "9+"
              && MenuBarMark.size(ChatTally()) == CGSize(width: 16, height: 16)
              && MenuBarMark.size(ChatTally(running: 1, working: 1)) == CGSize(width: 16, height: 16)
              && MenuBarMark.size(ChatTally(running: 1, waiting: 1)) == CGSize(width: 33, height: 16)
              && MenuBarMark.size(ChatTally(running: 2, working: 1, waiting: 1)) == CGSize(width: 33, height: 16)
              && MenuBarMark.size(ChatTally(waiting: 12)).width > MenuBarMark.size(ChatTally(waiting: 1)).width,
              "The item is the mark alone, as wide whether or not a chat works, and grows by a badge for the chats that wait")
        /// The item as a Retina display draws it, two pixels to a point. Row 0 is the top.
        func barPixels(_ tally: ChatTally, frame: Int = 0, still: Bool = false) -> (Int, Int) -> Int {
            let image = MenuBarMark.image(tally, frame: frame, still: still)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 2), pixelsHigh: Int(image.size.height * 2),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(origin: .zero, size: image.size))
            NSGraphicsContext.restoreGraphicsState()
            return { x, y in Int(((rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) * 255).rounded()) }
        }
        let barPlain = barPixels(ChatTally())
        check(MenuBarMark.image(ChatTally()).isTemplate && abs(MenuBarMark.star.x - 12.01) < 0.01 && MenuBarMark.star.y == 8
              && barPlain(0, 0) == 0 && barPlain(0, 2) == 0 && barPlain(12, 16) == 255 && barPlain(15, 16) == 0 && barPlain(18, 16) == 0
              && barPlain(24, 16) == 255 && barPlain(24, 9) == 255 && barPlain(24, 7) == 0 && barPlain(28, 13) == 255
              && barPlain(26, 11) == 0 && barPlain(30, 16) == 0,
              "The mark is one colour for macOS to tint: a prompt's chevron, a gap, and an upright asterisk of six arms beside its point")
        let barTurned = barPixels(ChatTally(running: 1, working: 1), frame: 5)
        // A sixth of a turn brings every arm to where the next one was: the turn has no seam.
        let starUpright = ShellstarMark.asterisk(height: 11.5, center: .zero), starTurned = ShellstarMark.asterisk(height: 11.5, center: .zero, turn: .pi / 3)
        let starSeamless = starUpright.count == 18 && starUpright.indices.allSatisfy { index in
            let other = starUpright[(index + starUpright.count - 3) % starUpright.count]
            return abs(starTurned[index].x - other.x) < 1e-9 && abs(starTurned[index].y - other.y) < 1e-9
        }
        let barWork = barPixels(ChatTally(running: 1, working: 1))
        let barCalm = barPixels(ChatTally(running: 1, working: 1), frame: 5, still: true)
        check(barWork(24, 9) == 255 && barWork(30, 16) == 0 && barTurned(24, 9) == 0 && barTurned(28, 13) == 0 && barTurned(30, 16) == 255
              && barTurned(18, 16) == 255 && barTurned(15, 16) == 0 && barTurned(12, 16) == 255 && barTurned(24, 16) == 255
              && (1 ... 254).contains(barPixels(ChatTally(running: 1, working: 1), frame: 2)(26, 11)) && starSeamless
              && barPixels(ChatTally(running: 1), frame: 5)(30, 16) == 0 && barPixels(ChatTally(running: 1), frame: 5)(24, 9) == 255
              && barCalm(24, 16) == 0 && barCalm(24, 9) == 255 && barCalm(28, 13) == 255 && barCalm(30, 16) == 0 && barCalm(12, 16) == 255
              && MenuBarMark.frames == 10 && MenuBarMark.pace == 0.1,
              "While a chat works the asterisk turns, a sixth of a turn a second, clear of the chevron, and after ten steps it looks as it did. For whoever wants less motion it stays upright, with a hole in its middle")
        let barBadge = barPixels(ChatTally(running: 1, waiting: 1))
        let barNumber = (45 ..< 61).flatMap { x in (8 ..< 24).map { barBadge(x, $0) } }
        check(barBadge(41, 16) == 255 && barBadge(64, 16) == 255 && barBadge(38, 16) == 0 && barBadge(67, 16) == 0
              && barNumber.contains(0) && barNumber.contains(255) && barBadge(53, 1) == 0 && barBadge(24, 16) == 255 && barBadge(36, 16) == 0,
              "The badge is a filled pill, and the number in it is a hole")
        let iconPicture = try? String(contentsOfFile: "AppIcon.icon/Assets/Shellstar Mark.svg", encoding: .utf8)
        let iconJSON = (try? Data(contentsOf: URL(fileURLWithPath: "AppIcon.icon/icon.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let iconLayer = ((iconJSON?["groups"] as? [[String: Any]])?.first?["layers"] as? [[String: Any]])?.first
        check(iconPicture == ShellstarMark.svg() && iconLayer?["image-name"] as? String == "Shellstar Mark.svg",
              "The icon's picture is the mark the menu bar draws, from the same numbers")

        let barStore = Store(root.appendingPathComponent("tray"))
        let barState = PickerState(store: barStore, handoff: { commands.append($0) }, chats: { _ in sample },
                                   fetch: { _, _ in result }, services: inert, setup: setup)
        let barDelegate = AppDelegate(forceWindow: true, state: barState)
        var barWindows: [NSWindow] = [], barForward: [Bool] = [], barQuestions: [String] = []
        barDelegate.front = { barWindows.append($0); barForward.append($1) }
        barDelegate.confirm = { barQuestions.append($0); return false }
        barDelegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        barState.terminals.makeRoom = {}
        barState.terminals.effects = terminals.effects
        guard let barWindow = barWindows.first, let barItem = barDelegate.menuBar else {
            fatalError("FAILED: The app delegate makes a window and its menu bar item")
        }
        // A chat's row leads its name with the chat's mark, and a menu item's title is all of that.
        func barName(_ entry: NSMenuItem) -> String { entry.title.replacingOccurrences(of: "\u{FFFC}\t", with: "") }
        func barTitles() -> [String] { barItem.entries().map { $0.isSeparatorItem ? "-" : barName($0) } }
        func barChoose(_ title: String) {
            guard let entry = barItem.entries().first(where: { barName($0) == title }), let action = entry.action else {
                fatalError("FAILED: The menu bar item's menu has " + title)
            }
            _ = (entry.target as? NSObject)?.perform(action, with: entry)
        }
        check(barState.menuBar && barItem.shown && barItem.tally == ChatTally() && barForward == [true]
              && barTitles() == ["No Open Chats", "-", "Show Shellstar", "New Chat", "Open Folder…", "-", "Settings…", "Quit Shellstar"]
              && barItem.entries().first?.isEnabled == false,
              "The app has an item in the menu bar from the start. With no chat open its menu says so and offers the window, a chat, a folder, Settings and Quit")
        let barChat = barState.terminals.open(try ChatLaunch.make(mode: .new, path: quiet.path, model: large, setup: setup), mode: .new, model: large)
        barChat.begin()
        check(await until { screen(barChat).contains("READY") && barItem.tally == ChatTally(running: 1) }, "The item counts a chat that runs")
        let barQuits = app.quits
        check(barDelegate.windowShouldClose(barWindow) && barQuestions.isEmpty && !barDelegate.applicationShouldTerminateAfterLastWindowClosed(app),
              "With the item in the menu bar the window closes without a question, and the app is not its window")
        barDelegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: barWindow))
        try await Task.sleep(for: .milliseconds(200))
        check(app.quits == barQuits && barChat.running && barState.terminals.chats.count == 1 && !barState.attended && !barState.terminals.busy,
              "Closing the window ends neither the app nor the chat, and the window is no longer kept up to date")
        let barWorking = OpenChat.still(folder: stubborn.path, model: large, phase: .running, title: "Refactor the parser", activity: .working)
        let barWaiting = OpenChat.still(folder: detached.path, model: large, phase: .running, attention: true,
                                        call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test"))
        barState.terminals.add(barWorking)
        barState.terminals.add(barWaiting)
        check(await until { barItem.tally == ChatTally(running: 3, working: 1, waiting: 1) },
              "A chat that works and one that waits are counted while the window is closed")
        let barRows = barItem.entries()
        check(barTitles() == ["Open Chats", barChat.name, barWorking.name, barWaiting.name, "-", "Show Shellstar", "New Chat", "Open Folder…", "-", "Settings…", "Quit Shellstar"]
              && barRows[1].subtitle?.hasPrefix("Running · ") == true && barRows[2].subtitle == "Working · Refactor the parser"
              && barRows[3].subtitle == "Needs attention · approve Bash: npm test"
              && barRows[1 ... 3].allSatisfy { $0.attributedTitle?.containsAttachments == true && $0.title == "\u{FFFC}\t" + barName($0) && $0.image == nil }
              && [barChat, barWorking, barWaiting].map(MenuBarItem.symbol) == ["circle.fill", "circle.fill", "bell.badge.fill"]
              && MenuBarItem.symbol(OpenChat.still(folder: quiet.path, model: large, phase: .ended(0))) == "checkmark.circle"
              && MenuBarItem.symbol(OpenChat.still(folder: quiet.path, model: large, phase: .ended(1))) == "exclamationmark.circle"
              && MenuBarItem.symbol(OpenChat.still(folder: quiet.path, model: large, phase: .starting)) == "circle.dotted",
              "The menu lists the open chats as the sidebar does, each with its mark and what it is doing")
        check(MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2810} Tidy the tokens", activity: .working)) == "Working · Tidy the tokens"
              && MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} 3 files to rename")) == "Running · 3 files to rename"
              && MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} ")).hasPrefix("Running")
              && MenuBarItem.detail(OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} [think] Say hi")) == "Running · [think] Say hi",
              "What a chat is doing is said without the turning mark Claude Code leads its title with")
        let barAsking = OpenChat.still(folder: quiet.path, model: large, phase: .running, title: "\u{2733} Fix the login redirect loop",
                                       activity: .waiting(ChatCall(headline: "Claude Code asks for permission", text: "Run npm test -- login?")))
        check(MenuBarItem.detail(barAsking) == "Waiting · Fix the login redirect loop" && MenuBarItem.symbol(barAsking) == "circle.fill",
              "A chat whose program waits, shown in the window, says so in the menu bar rather than that it runs")
        barState.terminals.show(nil)
        let barShows = barForward.count
        barChoose(barWaiting.name)
        check(barForward.count == barShows + 1 && barForward.last == true && barWindows.last === barWindow && barState.attended
              && barState.terminals.shown === barWaiting,
              "Choosing a chat in the menu brings the window back, whatever app is in front, and shows that chat")
        check(barDelegate.applicationShouldTerminate(app) == .terminateCancel && barQuestions == ["Quit and end 3 running chats?"] && barChat.running,
              "Quit still asks about the chats that run")
        let barFronts = app.fronts
        barChoose("Quit Shellstar")
        check(app.quits == barQuits + 1 && app.fronts == barFronts + 1, "Quit in the menu is the app's Quit, which comes forward first: its question would not be seen behind")
        for chat in [barWorking, barWaiting, barChat] { barState.terminals.close(chat) }
        check(await until { !barState.terminals.busy && barItem.tally == ChatTally() } && barTitles().first == "No Open Chats",
              "Closed chats leave the item and its menu")
        // Escape closes nothing here, and a launch that went to Terminal only the window, as the item stays.
        _ = barState.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
        try await Task.sleep(for: .milliseconds(200))
        check(app.quits == barQuits + 1 && barState.attended, "Escape leaves the window open, with no chat in it too")
        barState.quit()
        try await Task.sleep(for: .milliseconds(200))
        check(app.quits == barQuits + 1 && !barState.attended, "A finished launch closes the window and leaves the app in the menu bar")
        let barCalls = barForward.count
        barChoose("Show Shellstar")
        check(barForward.count == barCalls + 1 && barState.attended, "Show brings the window back")
        barDelegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: barWindow))
        let barReturns = barForward.count
        barState.setMenuBar(false)
        await barState.settled()
        check(await until { !barItem.shown && barForward.count == barReturns + 1 } && !barState.menuBar && !barStore.menuBar && barState.attended,
              "Switching the item off while the window is closed brings the window back: the app is its window again")
        check(!barDelegate.applicationShouldTerminateAfterLastWindowClosed(app), "The small window that closes while this one is hidden doesn't end the app, with the item or without")
        try barStore.setMenuBar(true)
        barState.reload()
        check(await until { barItem.shown } && barState.menuBar, "An item that was switched on elsewhere is taken up when the settings are read again")
        barState.setMenuBar(false)
        await barState.settled()
        barDelegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: barWindow))
        check(await until { app.quits == barQuits + 2 } && barDelegate.applicationShouldTerminateAfterLastWindowClosed(app), "Without the item, closing the window ends the app as before")

        // MARK: What the app says about itself

        // Programs that run in a chat ask macOS for the camera, a folder or another app in this app's name.
        // Without a sentence for it in Info.plist, macOS refuses or ends the program instead of asking.
        guard let plist = NSDictionary(contentsOfFile: "Info.plist") as? [String: Any] else { fatalError("FAILED: Info.plist is read from the repository") }
        let reasons = plist.filter { $0.key.hasSuffix("UsageDescription") }.compactMapValues { $0 as? String }
        let needed = ["NSAppleEvents", "NSCamera", "NSMicrophone", "NSDesktopFolder", "NSDocumentsFolder", "NSDownloadsFolder",
                      "NSRemovableVolumes", "NSNetworkVolumes", "NSLocalNetwork", "NSContacts", "NSCalendarsFullAccess",
                      "NSRemindersFullAccess", "NSPhotoLibrary", "NSBluetoothAlways", "NSLocation"]
        // The local network is the app's own as well: it reaches a model server on another Mac there.
        let local = reasons["NSLocalNetworkUsageDescription"] ?? ""
        check(needed.allSatisfy { reasons[$0 + "UsageDescription"] != nil }
              && reasons.filter { $0.key != "NSLocalNetworkUsageDescription" }.values
                  .allSatisfy { $0.hasPrefix("A program running in Shellstar wants to ") && $0.hasSuffix(".") }
              && local.hasPrefix("Shellstar connects to a model server") && local.contains("programs running in its chats") && local.hasSuffix("."),
              "Info.plist says for each protected thing that a program in a chat asks, not the app itself, and for the local network both")
        // 1.0.3 or a prerelease of it, such as 1.0.3-beta.1, as the updater reads a version. Shellstar.command repeats it.
        let short = plist["CFBundleShortVersionString"] as? String ?? ""
        let menuScript = (try? String(contentsOfFile: "Shellstar.command", encoding: .utf8)) ?? ""
        check(AppVersion(short).map { "\($0.major).\($0.minor).\($0.patch)" } == "1.0.3"
              && (plist["CFBundleVersion"] as? String).flatMap { Int($0) }.map { $0 > 0 } == true
              && menuScript.components(separatedBy: "\n").contains("VERSION=\"\(short)\""),
              "This is version 1.0.3, or a prerelease of it, its build a whole number, and the Terminal menu says the same version")
        check(plist["CFBundleName"] as? String == "Shellstar" && plist["CFBundleDisplayName"] as? String == "Shellstar"
              && plist["CFBundleIdentifier"] as? String == "io.github.scorpio3310.shellstar",
              "The app is Shellstar")

        // MARK: Menus

        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let menus = MainMenu.make(target: target, action: #selector(Target.run(_:)))
        func items(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { [$0] + ($0.submenu.map(items) ?? []) } }
        let all = items(menus.bar)
        func item(_ command: Command) -> NSMenuItem? { all.first { $0.tag == command.rawValue && $0.target === target } }
        func parent(_ command: Command) -> String { menus.bar.items.first { $0.submenu?.items.contains { $0.tag == command.rawValue } == true }?.title ?? "" }
        check(item(.close)?.keyEquivalent == "w" && item(.close)?.keyEquivalentModifierMask == .command && parent(.close) == "File"
              && !all.contains { $0.action == #selector(NSWindow.performClose(_:)) },
              "Command-W is one File command, which closes the chat or the window")
        check(item(.biggerText)?.keyEquivalent == "+" && item(.smallerText)?.keyEquivalent == "-" && item(.defaultText)?.keyEquivalent == "0"
              && [Command.biggerText, .smallerText, .defaultText].allSatisfy { item($0)?.keyEquivalentModifierMask == .command && parent($0) == "View" },
              "Bigger, Smaller and Default Text Size are in the View menu with Command-Plus, Command-Minus and Command-0")
        check(parent(.statusBar) == "View" && item(.statusBar)?.title == "Hide Status Bar" && item(.statusBar)?.keyEquivalent == "/"
              && item(.statusBar)?.keyEquivalentModifierMask == .command, "Hide Status Bar is a View command with Command-Slash, as in Finder")
        check(parent(.keepAwake) == "File" && item(.keepAwake)?.title == "Keep Mac Awake" && item(.keepAwake)?.keyEquivalent == "",
              "Keep Mac Awake is a File command")
        check(parent(.nextChat) == "Window" && parent(.previousChat) == "Window"
              && item(.nextChat)?.keyEquivalentModifierMask == [.command, .option] && item(.previousChat)?.keyEquivalentModifierMask == [.command, .option]
              && item(.nextChat)?.keyEquivalent == "\u{F701}" && item(.previousChat)?.keyEquivalent == "\u{F700}",
              "Show Next Chat and Show Previous Chat are in the Window menu")
        check(all.contains { $0.action == #selector(NSText.copy(_:)) && $0.keyEquivalent == "c" } && all.contains { $0.action == #selector(NSText.paste(_:)) }
              && all.contains { $0.action == #selector(NSText.selectAll(_:)) } && other.view.responds(to: #selector(NSText.copy(_:)))
              && other.view.responds(to: #selector(NSText.paste(_:))) && other.view.responds(to: #selector(NSText.selectAll(_:))),
              "Copy, Paste and Select All go to whoever has the keyboard, and the terminal answers to all three")
    }

    /// Where the terminal would be. A terminal that is not on a screen draws nothing, so the pictures
    /// show this instead. It is not what the app looks like there.
    struct TerminalPlaceholder: View {
        var body: some View {
            ZStack {
                Rectangle().fill(.background)
                Text("Placeholder: the terminal is not drawn off screen").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
    }

    /// What the status bar shows of the Mac's load, how it is worked out, and when it is read. The readings
    /// are handed in, so that nothing depends on how busy the Mac that runs the checks is.
    static func statusLoad(_ dir: URL, _ result: Catalog) async throws {
        // The processors: ticks by state, user, system, idle and nice, for each of them.
        check(SystemLoad.busy(from: [[100, 50, 850, 0], [0, 0, 1000, 0]], to: [[160, 70, 910, 10], [0, 0, 1100, 0]]) == 0.36
              && SystemLoad.busy(from: [[UInt32.max - 49, 7, UInt32.max, 0]], to: [[50, 7, 99, 0]]) == 0.5
              && SystemLoad.busy(from: [[1, 1, 1, 1]], to: [[1, 1, 1, 1], [2, 2, 2, 2]]) == nil
              && SystemLoad.busy(from: [], to: []) == nil && SystemLoad.busy(from: [[5, 5, 5, 5]], to: [[5, 5, 5, 5]]) == nil,
              "The processors' share is their busy ticks over all ticks since the last reading, across a counter's wrap, and nothing when they cannot be compared")
        let gigabyte = UInt64(Tests.gigabyte)
        check(LoadSample.used(active: 1_000_000, wired: 900_000, compressed: 131_616, page: 16384) == 31 * gigabyte
              && SystemLoad.gigabytes(31 * gigabyte + gigabyte / 2 - 1) == 31 && SystemLoad.gigabytes(31 * gigabyte + gigabyte / 2) == 32
              && SystemLoad.percent(0.004) == 0 && SystemLoad.percent(0.996) == 100 && SystemLoad.percent(1.7) == 100,
              "Memory in use is active, wired and compressed pages, shown in whole gigabytes, and shares in whole percents")
        check(MemoryPressure(level: 1) == .normal && MemoryPressure(level: 2) == .warning && MemoryPressure(level: 4) == .critical
              && MemoryPressure(level: 0) == .normal && MemoryPressure(level: 3) == .normal, "The kernel's levels of memory pressure, and a level it does not use")
        let first = LoadSample(processors: [[100, 50, 850, 0], [0, 0, 1000, 0]], gpu: 87, used: 31 * gigabyte + gigabyte / 4, total: 64 * gigabyte)
        var second = LoadSample(processors: [[160, 70, 910, 10], [0, 0, 1100, 0]], gpu: 140, used: 90 * gigabyte, total: 64 * gigabyte)
        second.pressure = .critical
        check(SystemLoad.reading(first, after: nil) == SystemLoad(gpu: 87, used: 31, total: 64)
              && SystemLoad.reading(second, after: first) == SystemLoad(cpu: 36, gpu: 100, used: 64, total: 64, pressure: .critical)
              && SystemLoad.reading(LoadSample(), after: nil) == SystemLoad(),
              "A reading becomes what the bar shows: the processors only from a second reading, and nothing beyond what the Mac has")

        // The words, as oMLX's menu bar has them.
        let shown = StatusItem.load(SystemLoad(cpu: 12, gpu: 87, used: 31, total: 64))
        check(shown.map(\.text) == ["CPU 12%", "GPU 87%", "31 of 64 GB"] && shown.map(\.kind) == [.cpu, .gpu, .memory]
              && shown.map(\.symbol) == ["cpu", "rectangle.split.3x3", "memorychip.fill"] && shown.allSatisfy { !$0.live && $0.pressure == .normal }
              && shown[2].help.contains("of all it has") && StatusItem.load(SystemLoad()).isEmpty
              && StatusItem.load(SystemLoad(cpu: 5, used: 8, total: 16)).map(\.text) == ["CPU 5%", "8 of 16 GB"],
              "The Mac's processors, graphics processor and memory, and a figure the Mac does not give is left out")
        let pressed = StatusItem.load(SystemLoad(cpu: 0, gpu: 100, used: 90, total: 96, pressure: .warning)).last
        let critical = StatusItem.load(SystemLoad(used: 95, total: 96, pressure: .critical)).last
        check(pressed?.text == "90 of 96 GB" && pressed?.symbol == "exclamationmark.triangle.fill" && pressed?.pressure == .warning
              && pressed?.help.contains("pressure is high") == true && critical?.symbol == "exclamationmark.octagon.fill"
              && critical?.help.contains("pressure is critical") == true,
              "Memory that macOS runs short of has a mark of its own for each level, and says so")
        check(StatusItem(kind: .model, text: "", help: "").symbol == "cube" && StatusItem(kind: .modelMemory, text: "", help: "").symbol == "memorychip",
              "The model's mark is no chip any more, now that the processors have one")

        // In the bar, in the order chosen, and what a narrow one keeps.
        let facts = ChatFacts(model: large, effort: "high", tokens: 18 * 1024)
        let all = StatusItem.arranged(StatusItem.line(launched: large, facts: facts, catalog: result, recent: [large: Speed(generation: 44, prompt: 750)])
                                      + shown, as: StatusItem.Kind.standard)
        check(all.map(\.text) == [large, "high", "18K of 1M", "44 tok/s", "750 tok/s", "24 of 48 GB", "CPU 12%", "GPU 87%", "31 of 64 GB"],
              "Everything at once: the chat's facts, then the Mac's")
        check(StatusItem.arranged(all, as: [.memory, .model, .cpu]).map(\.text) == ["31 of 64 GB", large, "CPU 12%"]
              && StatusItem.arranged(all, as: []).isEmpty && StatusItem.arranged(Array(all.prefix(2)), as: [.gpu, .effort]).map(\.kind) == [.effort],
              "The bar shows the chosen facts in the chosen order, and leaves out one that has nothing to say")
        func kept(_ count: Int, _ items: [StatusItem] = all) -> [StatusItem.Kind] { StatusItem.fitting(items, count: count).map(\.kind) }
        check(kept(9) == StatusItem.Kind.standard && kept(20) == StatusItem.Kind.standard
              && kept(8) == [.model, .effort, .context, .speed, .modelMemory, .cpu, .gpu, .memory]
              && kept(6) == [.model, .effort, .context, .speed, .gpu, .memory] && kept(3) == [.model, .context, .speed] && kept(1) == [.model]
              && kept(2, StatusItem.arranged(all, as: [.prefill, .memory, .model])) == [.memory, .model],
              "A bar without room for everything leaves out the least telling first, prefill and the model's memory, and keeps the rest in their places")
        check(Set(StatusItem.Kind.allCases.map(\.rank)).count == StatusItem.Kind.allCases.count
              && Set(StatusItem.Kind.allCases.map(\.title)).count == StatusItem.Kind.allCases.count,
              "Each fact has a place of its own in that order, and a name of its own")

        // One reading after another: the bar is told only of what it would show differently.
        let next = Shared(first)
        let monitor = LoadMonitor(sample: { next.get() })
        func publishes(_ step: () -> Void) -> Bool {
            let changed = Shared(false)
            withObservationTracking { _ = monitor.load } onChange: { changed.set(true) }
            step()
            return changed.get()
        }
        /// The counters a moment later: each processor's busy and idle ticks moved on by so much.
        var latest = first
        func later(busy: UInt32, idle: UInt32, _ change: (inout LoadSample) -> Void = { _ in }) -> LoadSample {
            latest.processors = latest.processors.map { [$0[0] + busy, $0[1], $0[2] + idle, $0[3]] }
            change(&latest)
            return latest
        }
        check(publishes { monitor.take(first) } && monitor.load == SystemLoad(gpu: 87, used: 31, total: 64) && !monitor.running,
              "The first reading gives memory and the graphics processor at once")
        check(publishes { monitor.take(later(busy: 36, idle: 64)) } && monitor.load.cpu == 36, "The second gives the processors' share too")
        check(!publishes { monitor.take(later(busy: 36, idle: 64) { $0.used = 31 * gigabyte - gigabyte / 4 }) }
              && monitor.load == SystemLoad(cpu: 36, gpu: 87, used: 31, total: 64) && monitor.readings == 3,
              "A reading whose figures read the same, though the counters moved on, is not handed on, and the bar is not drawn again")
        check(publishes { monitor.take(later(busy: 36, idle: 64) { $0.gpu = 88 }) } && monitor.load.gpu == 88, "One that reads differently is")
        next.set(later(busy: 90, idle: 10))
        monitor.run(true)
        let afterStart = monitor.readings
        monitor.run(true)
        check(monitor.running && afterStart == 5 && monitor.readings == 5 && monitor.load.cpu == 90,
              "Started, it reads at once, and starting it again changes nothing")
        monitor.run(false)
        check(!monitor.running, "Stopped, it no longer reads")
        check(!publishes { monitor.take(later(busy: 99, idle: 1)) } && monitor.load.cpu == 90,
              "After a pause the processors' figure of before stands until a second reading, rather than an average over the pause")
        check(LoadMonitor.interval == 1 && LoadMonitor.tolerance == 0.2, "It reads every second, with a fifth of a second of leeway")

        // The Mac this runs on gives its figures without any privilege.
        let real = LoadReader.sample()
        check(!real.processors.isEmpty && real.processors.allSatisfy { $0.count == 4 } && real.total == ProcessInfo.processInfo.physicalMemory
              && (real.used ?? 0) > 0 && (real.used ?? .max) <= real.total && (real.gpu.map { (0 ... 100).contains($0) } ?? true),
              "This Mac's processors, memory and, where it reports itself, graphics processor can be read")

        // When the window reads it: only while a running chat's bar shows some of it, on screen.
        var services = inert
        let reading = Shared(first), asked = Shared(0), mute = Shared(false)
        services.sample = { reading.get() }
        services.pace = { _ in asked.update { $0 += 1 }; return mute.get() ? nil : [:] }
        let store = Store(dir)
        let picker = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch") }, chats: { _ in [] },
                                 fetch: { _, _ in result }, services: services)
        picker.catalog = result
        let terminals = picker.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        check(!picker.loadWanted, "Nothing is read while no chat is shown")
        let chat = OpenChat.still(folder: dir.path, model: large, phase: .running)
        let ended = OpenChat.still(folder: dir.path, model: large, phase: .ended(0))
        let working = OpenChat.still(folder: dir.path, model: large, phase: .running, activity: .working)
        for item in [chat, ended, working] { terminals.add(item) }
        picker.show(chat)
        picker.watchLoad()
        check(picker.loadWanted && picker.load.running && picker.load.load == SystemLoad(gpu: 87, used: 31, total: 64)
              && picker.status(of: chat).map(\.text) == [large, "24 of 48 GB", "GPU 87%", "31 of 64 GB"],
              "With a running chat shown, the Mac's load is read, and its figures end the line")
        func reads(_ wanted: Bool) async -> Bool {
            await until(.seconds(5)) { picker.load.running == wanted && picker.loadWanted == wanted }
        }
        for kind in [StatusItem.Kind.cpu, .gpu, .memory] { picker.setStatusItem(kind, false) }
        check(await reads(false) && picker.status(of: chat).map(\.text) == [large, "24 of 48 GB"],
              "With none of the Mac's figures chosen, nothing of the Mac is read")
        await picker.settled()
        check(store.statusItems == StatusItem.Kind.standard.filter { !$0.load } && picker.statusItems == store.statusItems,
              "And the choice is saved")
        picker.setStatusItem(.memory, true)
        check(await reads(true) && picker.statusItems.last == .memory && picker.status(of: chat).map(\.text).last == "31 of 64 GB",
              "One of them chosen again is read again")
        picker.setStatusBar(false)
        check(await reads(false) && picker.status(of: chat).isEmpty, "A hidden status bar reads nothing")
        picker.setStatusBar(true)
        check(await reads(true), "Shown again, it reads")
        picker.onScreen = false
        check(await reads(false), "A window that cannot be seen, behind others or in the Dock, reads nothing")
        picker.onScreen = true
        picker.attended = false
        check(await reads(false), "Nor does a closed one")
        picker.attended = true
        picker.show(ended)
        check(await reads(false), "Nor one that shows a chat that has ended")
        picker.show(chat)
        check(await reads(true), "And a running chat brings it back")

        // Only what a chosen fact needs is asked of oMLX.
        await picker.follow()
        check(asked.get() == 1, "With the speeds chosen, oMLX is asked how fast its models are")
        picker.setStatusItem(.speed, false)
        picker.setStatusItem(.prefill, false)
        await picker.follow()
        check(asked.get() == 1, "With neither speed chosen, it is not")
        picker.setStatusItem(.speed, true)
        await picker.settled()
        check(picker.statusItems == [.model, .effort, .context, .speed, .modelMemory, .memory], "A fact turned on again takes its place")
        check(picker.followEvery == .seconds(2), "While the chat rests and no model works, oMLX is asked every two seconds")
        picker.show(working)
        check(picker.pace.isEmpty && picker.followEvery == .seconds(1),
              "As soon as the shown chat says it is at work, every second, so that the speed of its reply shows soon")
        mute.set(true)
        for _ in 0 ..< 5 { await picker.follow() }
        check(asked.get() == 6 && picker.followEvery == .seconds(10), "An oMLX that keeps saying nothing is asked rarely all the same")
        mute.set(false)
        await picker.follow()
        check(picker.followEvery == .seconds(1), "And every second again once it answers")
        for item in [chat, ended, working] { terminals.close(item) }
        check(await reads(false), "With no chat left, nothing is read")
        try? fm.removeItem(at: dir)
    }

    /// The status bar alone, at the widths a window gives it, and with the Mac short of memory.
    static func statusBars(_ catalog: Catalog) -> AnyView {
        let facts = ChatFacts(model: large, effort: "high", tokens: 18 * 1024)
        // The model writes: its speed is live and drawn in the stronger colour.
        let chat = StatusItem.line(launched: large, facts: facts, catalog: catalog, live: [large: Pace(generation: 44.2)],
                                   recent: [large: Speed(generation: 41, prompt: 750)])
        func bar(_ load: SystemLoad, _ kinds: [StatusItem.Kind] = StatusItem.Kind.standard) -> [StatusItem] {
            StatusItem.arranged(chat + StatusItem.load(load), as: kinds)
        }
        let calm = SystemLoad(cpu: 12, gpu: 87, used: 31, total: 64)
        let rows: [(String, CGFloat, [StatusItem])] = [
            ("Everything, in a wide window", 1068, bar(calm)),
            ("A window of the size a chat starts with", 757, bar(calm)),
            ("Beside the browser", 430, bar(calm)),
            ("Narrower still: the model's name is shortened", 150, bar(calm)),
            ("Memory pressure is high", 757, bar(SystemLoad(cpu: 64, gpu: 100, used: 58, total: 64, pressure: .warning))),
            ("Memory pressure is critical", 757, bar(SystemLoad(cpu: 97, gpu: 100, used: 63, total: 64, pressure: .critical))),
            ("The context is almost full", 757, StatusItem.arranged(StatusItem.line(launched: large, facts: ChatFacts(model: large, effort: "high", tokens: 900 * 1024),
                                                                                    catalog: catalog, recent: [large: Speed(generation: 41, prompt: 750)])
                                                                    + StatusItem.load(calm), as: StatusItem.Kind.standard)),
            ("The Mac alone, chosen in another order", 757, bar(calm, [.memory, .gpu, .cpu])),
        ]
        check(rows[0].2.count == 9 && rows[4].2.last?.pressure == .warning && rows[7].2.map(\.kind) == [.memory, .gpu, .cpu]
              && rows[6].2.first { $0.kind == .context }?.pressure == .warning,
              "The pictures of the bar have every fact, both levels of pressure, a full context and an order of the owner's own")
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            ForEach(rows.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    Text(rows[index].0).font(.caption).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        Divider()
                        ChatStatusBar(items: rows[index].2)
                    }
                    .frame(width: rows[index].1).background(.background)
                    .overlay(Rectangle().strokeBorder(.quaternary))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }

    /// The sidebar with a chat in each state, and the bar under an ended chat.
    static func renderOpenChats(_ state: PickerState, _ suffix: String, render: (AnyView, String) throws -> Void) throws {
        let folders = state.projects.map(\.path), terminals = state.terminals
        let running = OpenChat.still(folder: folders[0], model: large, phase: .running, title: "Fix the login redirect loop")
        // The pictures show the mark of a chat that keeps the Mac awake.
        running.keepsAwake = true
        let waiting = OpenChat.still(folder: folders[1], model: medium, mode: .continue, phase: .running, attention: true,
                                     call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test"))
        // A turn that oMLX refused, while nobody looked.
        let stopped = OpenChat.still(folder: folders[1], model: medium, phase: .running, title: "Summarise the logs", attention: true,
                                     call: .stopped("The prompt is too long for this Mac's memory"),
                                     trouble: .stopped("The prompt is too long for this Mac's memory"), session: "2b1c0d9e-3f4a-4b5c-8d6e-7f8091a2b3c4")
        let failed = OpenChat.still(folder: folders[2], model: large, mode: .resume, phase: .ended(1))
        let done = OpenChat.still(folder: folders[0], model: large, phase: .ended(0), title: "Explain the build script")
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        for chat in [running, waiting, stopped, failed, done] { terminals.add(chat) }
        // One that was open when the app last quit, and has not been started again.
        terminals.restore([KeptChat(folder: folders[3], harness: "claude", model: medium, session: sample[3].id)])
        guard let kept = terminals.chats.last, kept.dormant else { fatalError("FAILED: A chat from the last run is listed") }
        kept.retitle(sample[3].title)
        // What the app would have read about the running chat and from oMLX's history.
        state.chatFacts[running.id] = ChatFacts(model: large, effort: "high", tokens: 38 * 1024)
        state.recent = [large: Speed(generation: 129, prompt: 1040)]
        // And what the Mac would have said of its load: two readings, a second apart.
        let gigabyte = UInt64(Tests.gigabyte)
        state.load.run(false)
        state.load.take(LoadSample(processors: [[0, 0, 0, 0]], gpu: 87, used: 31 * gigabyte, total: 64 * gigabyte))
        state.load.take(LoadSample(processors: [[12, 0, 88, 0]], gpu: 87, used: 31 * gigabyte, total: 64 * gigabyte))
        let mac = ["CPU 12%", "GPU 87%", "31 of 64 GB"]
        check(state.status(of: running).map(\.text) == [large, "high", "38K of 1M", "129 tok/s", "1040 tok/s", "24 of 48 GB"] + mac
              && state.status(of: waiting).map(\.text) == [medium, "61 tok/s", "17 of 48 GB"] + mac && state.status(of: failed).isEmpty,
              "The line under a chat: all of it for the running one, less for one without a session, none for one that ended · " + suffix)
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        state.show(running)
        check(terminals.chats.map(\.status) == ["Running", "Needs attention", "Stopped", "Stopped", "Ended", "Not running"] && terminals.chats.map(\.subtitle)
              == ["Fix the login redirect loop", "approve Bash: npm test", "The prompt is too long for this Mac's memory", "Resumed chat",
                  "Explain the build script", sample[3].title] && terminals.attention == 2,
              "The sidebar's chats: one running, one that needs attention, one whose turn stopped, one that quit with an error, one that ended, "
              + "one from the last run · " + suffix)
        try render(window, "OpenChats-" + suffix)
        // A Claude Code chat that started while its settings send it elsewhere: the bar over its terminal says which file.
        state.startWarnings[running.id] = [ClaudeOverride(file: home + "/.claude/settings.json", place: .user,
                                                          keys: ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"], local: false)]
        try render(window, "OpenChat-Warning-" + suffix)
        state.startWarnings = [:]
        // The same chat with its conversation almost as long as its model can take: the row and the bar say so.
        state.chatFacts[running.id] = ChatFacts(model: large, effort: "high", tokens: 920 * 1024)
        running.crowded = true
        check(running.subtitle == "Context almost full" && state.status(of: running)[2].pressure == .warning
              && state.status(of: running)[2].help.hasSuffix("which is almost full"), "A context that is almost full, in the row and the bar · " + suffix)
        try render(window, "OpenChat-Full-" + suffix)
        state.chatFacts[running.id] = ChatFacts(model: large, effort: "high", tokens: 38 * 1024)
        running.crowded = false
        // The chat whose turn oMLX refused, looked at: the bar over its terminal offers what can help.
        state.show(stopped)
        check(stopped.trouble != nil && stopped.compacts && state.resumesElsewhere(stopped) && state.others(of: stopped) == [large]
              && !stopped.attention && stopped.stopped && stopped.status == "Stopped" && MenuBarItem.symbol(stopped) == "exclamationmark.circle",
              "Over a chat whose turn stopped for want of memory: Compact, Unload Other Models and Resume with Another Model · " + suffix)
        try render(window, "OpenChat-Stopped-" + suffix)
        state.show(failed)
        check(failed.outcome == "Claude Code stopped (exit code 1)" && done.outcome == "Chat ended" && state.resumesElsewhere(failed)
              && !state.resumesElsewhere(done), "What the bar under an ended chat says, and that one which stopped by itself can go on with another model · " + suffix)
        try render(window, "OpenChat-Ended-" + suffix)
        state.show(kept)
        check(kept.outcome == "Open when Shellstar last quit" && state.resumes(kept), "What the bar under a chat from the last run says · " + suffix)
        try render(window, "OpenChat-Kept-" + suffix)
        state.show(done)
        state.notice = "oMLX is not running. Start it, then try again."
        try render(window, "OpenChat-Notice-" + suffix)
        state.notice = ""
        for chat in terminals.chats { terminals.close(chat) }
        (state.chatFacts, state.recent) = ([:], [:])
        state.select(state.projects[0])
        check(terminals.chats.isEmpty && !terminals.busy, "The pictures leave no chat behind · " + suffix)
    }
}

// MARK: - Chats of several harnesses in one project

extension Tests {
    /// Made-up earlier chats of the harnesses other than Claude Code, newest first in each.
    nonisolated static let others: [String: [Chat]] = [
        "pi": [Chat(id: "019b2c4e-7a10-7c3e-9a41-5d2f0c8e6b11", title: "Plan the hotel search page", time: now.addingTimeInterval(-300), model: large),
               Chat(id: "019b2a1d-3f22-7b90-8c13-2e7d9a4f0c22", title: "Rename the booking fields", time: now.addingTimeInterval(-7200), model: medium)],
        "hermes": [Chat(id: "20261216_101500_a1b2c3", title: "Hello, and does the search work?", time: now.addingTimeInterval(-2400), model: large),
                   Chat(id: "20261214_183000_d4e5f6", title: "Draft the release notes", time: now.addingTimeInterval(-180000), model: large)],
        "codex": [Chat(id: "01a27362-2101-7e63-8f91-e4d91ada16ce", title: "Speed up the image pipeline", time: now.addingTimeInterval(-40000), model: medium)],
    ]

    /// The sidebar with three open chats of one project, each in another harness, and the project's page with its recent
    /// chats of every harness.
    static func renderHarnesses(_ state: PickerState, _ histories: Shared<[String: [Chat]]>, _ suffix: String,
                                render: (AnyView, String, CGSize) throws -> Void) throws {
        let folders = state.projects.map(\.path), terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let claude = OpenChat.still(folder: folders[0], model: large, phase: .running, title: "Fix the login redirect loop")
        let pi = OpenChat.still(folder: folders[0], model: medium, tool: "pi", phase: .running, title: "π - shellstar", activity: .working)
        let hermes = OpenChat.still(folder: folders[0], model: large, tool: "hermes", mode: .resume, phase: .running,
                                    title: "Hello, and does the search work?")
        let codex = OpenChat.still(folder: folders[1], model: medium, tool: "codex", phase: .ended(0), title: "Speed up the image pipeline")
        for chat in [claude, pi, hermes, codex] { terminals.add(chat) }
        terminals.restore([KeptChat(folder: folders[0], harness: "pi", model: medium, session: others["pi"]![1].id)])
        terminals.chats.last?.retitle(others["pi"]![1].title)
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        state.show(hermes)
        try render(window, "OpenChats-Harnesses-" + suffix, LauncherLayout.chat)
        for chat in terminals.chats { terminals.close(chat) }
        state.select(state.projects[0])
        // The project's page, with Hermes Agent chosen for it, and chats of four harnesses in its folder.
        histories.set(others)
        state.uses[folders[0]] = "hermes"
        state.loadChats()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        try render(AnyView(PickerView(state: state)), "Projects-Harnesses-" + suffix, LauncherLayout.standard)
        try render(AnyView(PickerView(state: state)), "Projects-Harnesses-" + suffix + "-Small", LauncherLayout.minimum)
        state.show(.chats)
        try render(AnyView(ChatBrowser(state: state)), "Sheet-Harnesses-" + suffix, CGSize(width: 560, height: 420))
        state.show(.projects)
        state.uses[folders[0]] = nil
        histories.set([:])
        state.loadChats()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        check(terminals.chats.isEmpty, "The pictures of several harnesses leave no chat behind · " + suffix)
    }
}

// MARK: - Chats that stop by themselves, and Claude Code's settings
//
// How a run's end and a turn's end are told, from exit codes and from fixture transcripts written here, and which
// of Claude Code's settings files send a chat elsewhere, from fixture settings with tokens in them. No real
// transcript or settings file is read: every file is in the checks' own folders.

extension Tests {
    static func stops(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("stops")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        // MARK: A run that ends by itself

        func headline(_ code: Int32?, _ harness: String = "Codex", update: Bool = false) -> String? {
            ChatStop.call(code: code, harness: harness, update: update)?.headline
        }
        check(headline(1) == "Codex stopped (exit code 1)" && headline(1, "Claude Code") == "Claude Code stopped (exit code 1)"
              && ChatStop.call(code: 1, harness: "Codex")?.stopped == true && ChatStop.call(code: 1, harness: "Codex")?.text == "",
              "A program that quits with an error is a stop, said with its exit code")
        check(headline(0) == nil && headline(130) == nil && headline(131) == nil,
              "Ending well, and Ctrl+C or Ctrl+\\ typed in the chat, are the person's own ends and nobody is told")
        check(headline(128 + SIGKILL) == "Codex stopped (SIGKILL)" && headline(128 + SIGTERM) == "Codex stopped (SIGTERM)"
              && headline(128 + SIGSEGV) == "Codex crashed (SIGSEGV)" && headline(128 + SIGABRT) == "Codex crashed (SIGABRT)"
              && headline(nil) == "Codex stopped (ended by a signal)",
              "A program that a signal ended says which, and a crash is called one")
        check(headline(OpenChat.unstarted) == "Codex could not be started" && headline(127) == "Codex could not be started (code 127)"
              && headline(1, update: true) == "The Codex update stopped (exit code 1)" && headline(0, update: true) == nil
              && ChatStop.call(code: nil, failure: "The shell could not be started", harness: "Codex")?.headline == "The shell could not be started",
              "Nothing to start, an update that failed and a shell that never started are stops as well")
        let ended = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .ended(1))
        let fine = OpenChat.still(folder: root.path, model: large, phase: .ended(0))
        let typed = OpenChat.still(folder: root.path, model: large, phase: .ended(130))
        let live = OpenChat.still(folder: root.path, model: large, phase: .running)
        check(ended.stop?.headline == "Codex stopped (exit code 1)" && ended.stopped && ended.status == "Stopped"
              && fine.stop == nil && fine.status == "Ended" && typed.stop == nil && !typed.stopped && live.stop == nil && live.status == "Running",
              "An ended chat knows whether it stopped by itself, and says so in its status")
        let marked = OpenChat.still(folder: root.path, model: large, phase: .running, attention: true, call: .stopped("The prompt is too long for this Mac's memory"))
        check(marked.stopped && marked.status == "Stopped" && marked.subtitle == "The prompt is too long for this Mac's memory"
              && MenuBarItem.symbol(marked) == "exclamationmark.circle.fill" && MenuBarItem.symbol(ended) == "exclamationmark.circle"
              && MenuBarItem.detail(marked) == "Stopped · The prompt is too long for this Mac's memory",
              "A running chat whose turn stopped is marked, and the row and the menu bar say why")
        let reasoned = ChatNotice(id: UUID(), project: "site", call: ChatCall.stopped("The model server had an error (500)").said(of: "Codex"), sound: true)
        let bare = ChatNotice(id: UUID(), project: "site", call: ChatCall(headline: "Codex stopped (exit code 1)", stopped: true), sound: true)
        check(reasoned.subtitle == "Codex stopped" && reasoned.body == "The model server had an error (500)" && reasoned.call.stopped
              && bare.subtitle.isEmpty && bare.body == "Codex stopped (exit code 1)",
              "A stop's notification says that the chat stopped, and why under it, without saying it twice")
        check(ChatCall.turn(failed: false, reason: nil) == .done && ChatCall.turn(failed: true, reason: nil) == .failed
              && ChatCall.turn(failed: false, reason: "Why") == .stopped("Why") && ChatCall.failed.line == "Claude Code stopped with an error"
              && ChatCall.done.line == "Claude Code is done" && !ChatCall.done.stopped,
              "A turn is done, stopped with an error, or stopped with the error's own words")

        // MARK: Why a turn stopped, from Claude Code's transcript

        /// A record as Claude Code writes it in place of a reply when the request failed.
        func failure(_ text: String, status: Int? = nil, sidechain: Bool = false) -> String {
            var record: [String: Any] = ["type": "assistant", "uuid": UUID().uuidString, "isSidechain": sidechain, "isApiErrorMessage": true,
                                         "message": ["model": "<synthetic>", "role": "assistant", "content": [["type": "text", "text": text]]]]
            if let status { record["apiErrorStatus"] = status }
            return String(decoding: try! JSONSerialization.data(withJSONObject: record), as: UTF8.self)
        }
        let prompt = #"{"type":"user","isSidechain":false,"message":{"role":"user","content":"Use the key sk-ant-api03-PROMPTSECRET to call it"}}"#
        let reply = #"{"type":"assistant","isSidechain":false,"message":{"model":"Qwen","role":"assistant","content":[{"type":"text","text":"The token is sk-ant-api03-REPLYSECRET"}]}}"#
        let tail = [#"{"type":"system","subtype":"turn_duration","durationMs":12}"#, #"{"type":"last-prompt","lastPrompt":"sk-ant-api03-PROMPTSECRET"}"#,
                    #"{"type":"file-history-snapshot","snapshot":{}}"#]
        func transcript(_ name: String, _ lines: [String], end: String = "\n") throws -> URL {
            let url = root.appendingPathComponent(name + ".jsonl")
            try (lines.joined(separator: "\n") + end).write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        // oMLX's memory guard, as its server answers on the Anthropic route, inside Claude Code's record of it.
        let guardBody = #"{"type":"error","error":{"message":"oMLX prefill memory guard rejected this prompt: estimated 61.2 GB exceeds the 48.0 GB ceiling. To continue, set Memory Guard to aggressive, raise the custom memory guard ceiling, free system memory, or compact/reduce context.","type":"invalid_request_error","param":null,"code":"prefill_memory_exceeded","omlx_code":"prefill_memory_exceeded","estimated_bytes":65712999219,"limit_bytes":51539607552}}"#
        let memory = "The prompt is too long for this Mac's memory"
        let guarded = try transcript("guard", [prompt, reply, prompt, failure("API Error: 400 " + guardBody, status: 400)] + tail)
        check(TurnError.end(in: guarded) == .failed(memory),
              "A turn that oMLX's memory guard refused is told in plain words, past the records Claude Code adds after it")
        let aborted = #"{"type":"error","error":{"message":"oMLX memory guard aborted this request mid-prefill: 50.1 GB in use.","type":"invalid_request_error","code":"prefill_memory_aborted"}}"#
        check(try TurnError.end(in: transcript("aborted", [prompt, failure("API Error: 400 " + aborted)])) == .failed("The Mac ran short of memory while the model read the prompt")
              && TurnError.describe("API Error: 400 " + String(guardBody.prefix(90))) == memory,
              "One that the guard stopped half way is told apart, and the guard is known by its words even when the body was cut short")
        let server = #"API Error: 500 {"type":"error","error":{"type":"api_error","message":"Internal server error"}}"#
        check(try TurnError.end(in: transcript("server", [prompt, failure(server, status: 500)])) == .failed("Internal server error (500)")
              && TurnError.describe(#"API Error: 503 {"type":"error","error":{"type":"api_error","message":"Metal compiler crashed\nTraceback (most recent call last):"}}"#)
                  == "Metal compiler crashed (503)"
              && TurnError.describe("API Error: 502 ") == "The model server had an error (502)",
              "A server error is the server's own first line with its status, or the status alone when it said nothing")
        check(TurnError.describe(#"API Error: 400 {"type":"error","error":{"type":"invalid_request_error","message":"Prompt is too long: 140000 tokens > 131072 maximum context length"}}"#)
                  == "Prompt is too long: 140000 tokens > 131072 maximum context length"
              && TurnError.describe("API Error: Connection error.") == "The connection to the model server failed"
              && TurnError.describe("API Error: Request timed out.") == "The model server did not answer in time",
              "A refusal keeps its own words, and a request that got no answer at all, as when the Mac slept, says so")
        let noisy = TurnError.describe("API Error: 400 \u{1B}]2;evil\u{7}\u{1B}[31m" + String(repeating: "Long words ", count: 40) + "\u{202E}txt")
        check(noisy.map { !$0.contains("\u{1B}") && !$0.contains("\u{202E}") && $0.count <= TurnError.limit } == true,
              "What a server says is cleaned of escapes and cut short before it reaches a notification")
        check(try TurnError.end(in: transcript("replied", [prompt, failure(server), prompt, reply] + tail)) == .replied
              && TurnError.end(in: transcript("again", [prompt, failure(server), prompt])) == .unknown
              && TurnError.end(in: transcript("helper", [prompt, reply, failure(server, sidechain: true)])) == .replied,
              "Only the conversation's newest record counts: an earlier error, a prompt sent since, and a helper's error are not this turn's")
        let olderRecord = #"{"type":"assistant","isSidechain":false,"message":{"model":"<synthetic>","role":"assistant","content":[{"type":"text","text":"API Error: Request timed out."}]}}"#
        check(try TurnError.end(in: transcript("older", [prompt, olderRecord])) == .failed("The model server did not answer in time"),
              "A record from before Claude Code marked them is known by its model and its words")
        check(try TurnError.end(in: transcript("partial", [prompt, failure(server), #"{"type":"assistant","message":{"con"#], end: "")) == .failed("Internal server error (500)")
              && TurnError.end(in: transcript("empty", [], end: "")) == .unknown
              && TurnError.end(in: root.appendingPathComponent("missing.jsonl")) == .unknown,
              "A line still being written is passed over, and an empty or missing transcript says nothing")
        let fifo = root.appendingPathComponent("fifo.jsonl")
        check(mkfifo(fifo.path, 0o600) == 0 && TurnError.end(in: fifo) == .unknown, "A pipe in a transcript's place is not read, so nothing waits on it")
        // The transcript of a chat that has ended is found by its conversation, in Claude Code's folder for the project.
        let records = root.appendingPathComponent("claude/projects"), folder = root.appendingPathComponent("My project")
        let session = "0f9e8d7c-6b5a-4f3e-8d2c-1b0a9f8e7d6c"
        try fm.createDirectory(at: records.appendingPathComponent(Sessions.folderName(folder.path)), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: guarded, to: records.appendingPathComponent(Sessions.folderName(folder.path)).appendingPathComponent(session + ".jsonl"))
        let registry = root.appendingPathComponent("claude/sessions")
        check(TurnError.end(of: nil, folder: folder.path, session: session, registry: registry, root: records) == .failed(memory)
              && TurnError.end(of: nil, folder: folder.path, session: "not-a-session", registry: registry, root: records) == .unknown
              && TurnError.end(of: nil, folder: folder.path, session: nil, registry: registry, root: records) == .unknown,
              "A chat's conversation is found by its name in the project's folder of transcripts, and only a real name is looked up")
        // Whatever the transcripts held, the words that come out are the app's or the server's error, never the conversation.
        let said = ["guard", "aborted", "server", "replied", "again", "helper", "older", "partial"]
            .map { String(describing: TurnError.end(in: root.appendingPathComponent($0 + ".jsonl"))) }
        check(!said.joined().contains("SECRET"), "Nothing that was said in the conversation comes out of a transcript")
    }

    /// Claude Code's settings files that send a chat elsewhere than oMLX, from fixture files with tokens in them.
    static func claudeSettings(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("claude-settings")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let home = root.appendingPathComponent("home"), project = root.appendingPathComponent("site")
        let user = home.appendingPathComponent(".claude/settings.json"), managed = root.appendingPathComponent("managed-settings.json")
        for folder in [user.deletingLastPathComponent(), project.appendingPathComponent(".claude")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let local = project.appendingPathComponent(".claude/settings.local.json"), shared = project.appendingPathComponent(".claude/settings.json")
        try #"{"model":"opus","env":{"ANTHROPIC_DEFAULT_SONNET_MODEL":"claude-sonnet","ANTHROPIC_AUTH_TOKEN":"sk-ant-oat01-USERSECRET","DISABLE_TELEMETRY":"1","ANTHROPIC_BASE_URL":"https://gateway.example.com/USERSECRETPATH"}}"#
            .write(to: user, atomically: true, encoding: .utf8)
        try #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8000"},"permissions":{"allow":["Bash(ls)"]}}"#.write(to: shared, atomically: true, encoding: .utf8)
        try #"{"env":{"ANTHROPIC_API_KEY":"sk-ant-api03-LOCALSECRET","CLAUDE_CODE_MAX_CONTEXT_TOKENS":"200000"}}"#.write(to: local, atomically: true, encoding: .utf8)
        try #"{"env":{"CLAUDE_CODE_USE_BEDROCK":"1","AWS_BEARER_TOKEN_BEDROCK":"MANAGEDSECRET"}}"#.write(to: managed, atomically: true, encoding: .utf8)
        let found = ClaudeSettings.scan(project: project.path, user: user, managed: managed)
        check(found.map(\.place) == [.managed, .local, .project, .user] && found.map(\.file) == [managed.path, local.path, shared.path, user.path],
              "The files that set any of the variables are found, in the order Claude Code lets them win")
        check(found[3].keys == ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_DEFAULT_SONNET_MODEL"] && found[3].local == false
              && found[2].keys == ["ANTHROPIC_BASE_URL"] && found[2].local == true
              && found[1].keys == ["ANTHROPIC_API_KEY", "CLAUDE_CODE_MAX_CONTEXT_TOKENS"] && found[1].local == nil
              && found[0].keys == ["AWS_BEARER_TOKEN_BEDROCK", "CLAUDE_CODE_USE_BEDROCK"],
              "Of each file only the names that matter are kept, where to first, and of a base URL only whether it is this Mac")
        check(found[3].line == shortened(user.path) + " sets ANTHROPIC_BASE_URL (not this Mac), ANTHROPIC_AUTH_TOKEN and ANTHROPIC_DEFAULT_SONNET_MODEL"
              && found[2].line == ".claude/settings.json in this project sets ANTHROPIC_BASE_URL (this Mac)"
              && found[1].name == ".claude/settings.local.json in this project",
              "Each says which file and what it sets")
        check(found[3].effect("oMLX") == "Claude Code sends its requests there instead of to oMLX."
              && found[2].effect("oMLX") == "Claude Code sends its requests to that address, which may not be oMLX's."
              && found[1].effect("Ollama") == "Claude Code sends another key, which Ollama may refuse."
              && found[0].effect("Ollama") == "Claude Code sends its requests there instead of to Ollama."
              && ClaudeOverride.why("Ollama").hasSuffix("Remove these from the file's env block to use Ollama."),
              "And what that does to a chat, the weightiest first")
        var shown = ""
        dump(found, to: &shown)
        let everything = shown + found.map { "\($0) \($0.line) \($0.names) \($0.effect("oMLX")) \($0.name) \(String(reflecting: $0))" }.joined()
            + Requirement.list(catalog: Catalog(state: .ready), listed: nil, standard: Harness.named("claude"), overrides: found).map { "\($0)" }.joined()
        check(!everything.contains("SECRET") && !everything.contains("gateway.example.com") && !everything.contains("127.0.0.1")
              && !everything.contains("claude-sonnet"),
              "No value of any variable is kept or comes out: not the tokens, the address, nor the model")
        check(ClaudeSettings.scan(project: nil, user: user, managed: managed).map(\.place) == [.managed, .user]
              && ClaudeSettings.scan(project: project.path, user: root.appendingPathComponent("none.json"), managed: root.appendingPathComponent("none2.json")).map(\.place) == [.local, .project],
              "Without a project only the person's and the administrator's files count, and missing files are none")
        // A change is read again, and only a change.
        try #"{"env":{"DISABLE_TELEMETRY":"1"}}"#.write(to: shared, atomically: true, encoding: .utf8)
        check(ClaudeSettings.read(shared, place: .project) == nil, "A file that no longer sets any of them is no longer listed")
        try #"{"env":{"ANTHROPIC_MODEL":"some-model"}}"#.write(to: shared, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: shared.path)
        check(ClaudeSettings.read(shared, place: .project)?.keys == ["ANTHROPIC_MODEL"]
              && ClaudeSettings.read(shared, place: .project)?.effect("oMLX") == "Claude Code asks for another model than the one chosen here.",
              "A file that changed is read again")
        for (name, text) in [("broken", #"{"env":{"ANTHROPIC_BASE_URL":"#), ("list", #"{"env":["ANTHROPIC_BASE_URL"]}"#), ("plain", #"{"model":"opus"}"#),
                             ("other", #"{"env":{"PATH":"/bin","ANTHROPIC_LOG":"debug"}}"#), ("array", "[1,2]")] {
            let url = root.appendingPathComponent(name + ".json")
            try text.write(to: url, atomically: true, encoding: .utf8)
            check(ClaudeSettings.read(url, place: .user) == nil, "A file that is not Claude Code's settings, or sets nothing of this, is none · " + name)
        }
        let huge = root.appendingPathComponent("huge.json"), pipe = root.appendingPathComponent("pipe.json")
        try Data(#"{"env":{"ANTHROPIC_BASE_URL":"x"},"pad":""#.utf8 + Data(repeating: 0x61, count: 1 << 20) + Data(#""}"#.utf8)).write(to: huge)
        check(ClaudeSettings.read(huge, place: .user) == nil && mkfifo(pipe.path, 0o600) == 0 && ClaudeSettings.read(pipe, place: .project) == nil,
              "A file far larger than settings, and a pipe in a settings file's place, are not read")
        check(["http://localhost:8000", "http://127.0.0.1:8000/v1", "http://[::1]:8000", "http://0.0.0.0:8000", "http://omlx.localhost:1", "HTTP://LOCALHOST"]
                .allSatisfy(ClaudeSettings.loopback)
              && !["https://api.anthropic.com", "http://127.0.0.1.example.com", "http://localhost.example.com", "localhost:8000", "", "http://10.0.0.2:8000"]
                .contains(where: ClaudeSettings.loopback),
              "An address on this Mac is told by its host, not by its look")
        check(ClaudeSettings.matters("ANTHROPIC_DEFAULT_HAIKU_MODEL") && ClaudeSettings.matters("CLAUDE_CODE_USE_VERTEX")
              && !ClaudeSettings.matters("ANTHROPIC_DEFAULT_HAIKU") && !ClaudeSettings.matters("CLAUDE_CODE_ENABLE_TELEMETRY"),
              "The model variables are known by their shape, and others are left alone")
        check(ClaudeSettings.managed.path == env["SHELLSTAR_CLAUDE_MANAGED_SETTINGS"] && ClaudeSettings.user.path.hasPrefix(temp.path),
              "The checks read an administrator's settings and the person's own from their own folder, never this Mac's")

        // MARK: Where the warning shows

        let overrides = Shared<[ClaudeOverride]>([]), asked = Shared<[String?]>([])
        var services = inert
        services.claudeSettings = { path in asked.update { $0.append(path) }; return overrides.get() }
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        // A project that has had another harness from the start.
        let store = Store(root.appendingPathComponent("config")), other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try store.assign(other.path, harness: "codex")
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: services)
        window.catalog = result
        overrides.set(Array(found.suffix(1)))
        window.reload()
        check(await until { !window.claudeOverrides.isEmpty } && asked.get().last == .some(nil) && window.selected == nil
              && window.requirements.map(\.kind) == [.server, .harness, .models, .settings]
              && window.requirements[3].remedy == .reveal(Array(found.suffix(1))) && !window.requirements[3].met,
              "Get Started lists the person's own settings file among what a chat needs, when it sends Claude Code elsewhere")
        overrides.set(found)
        window.choose(project.path)
        await window.settled()
        check(await until { window.claudeOverrides.count == 4 } && asked.get().last == project.path,
              "The project's details list each file, read again when another project is chosen")
        window.pickHarness("codex")
        await window.settled()
        check(await until { window.claudeOverrides.isEmpty } && window.tool == "codex", "A project that uses another harness has nothing to warn about")
        // Asked of the other project: a read for the first one may still be on its way from before its harness changed.
        window.choose(other.path)
        await window.settled()
        window.reload()
        try await Task.sleep(for: .milliseconds(100))
        check(window.path == other.path && window.tool == "codex" && !asked.get().contains(other.path), "And its folder's settings are not read")
    }
}

// MARK: - The watch over running chats, and what helps a chat that stopped
//
// A stand-in for oMLX answers or does not, and the words of macOS about memory are handed in. No request reaches a
// real server, and the watch does not listen to this Mac's memory.

extension Tests {
    static func watching(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("watch"), site = root.appendingPathComponent("site")
        try fm.createDirectory(at: site, withIntermediateDirectories: true)
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let server = FakeServer(result)
        let health = Shared(Catalog.State.ready), asked = Shared(0), level = Shared(MemoryPressure.normal), fetched = Shared(0)
        var services = server.services(inert)
        services.health = { _ in asked.update { $0 += 1 }; return health.get() }
        services.pressure = { level.get() }
        let window = PickerState(store: Store(root.appendingPathComponent("config")), handoff: { _ in }, chats: { _ in [] },
                                 fetch: { _, _ in fetched.update { $0 += 1 }; return server.fetch() }, services: services)
        window.catalog = result
        var notices: [ChatNotice] = [], withdrawn: [UUID] = []
        let looking = Shared(false)
        window.terminals.effects = ChatEffects(active: { looking.get() }, bounce: {}, badge: { _ in }, bell: { _ in },
                                               notify: { notices.append($0) }, withdraw: { withdrawn.append($0) })
        let omlx = window.engine, engine = omlx.identity
        let watch = window.watch, offline = ChatWatch.Trouble.server(engine).id, memory = ChatWatch.Trouble.memory.id

        // MARK: While chats run, and only then

        window.watchChats()
        check(!watch.running && !window.watchWanted, "With no chat open nothing is watched")
        let ended = OpenChat.still(folder: site.path, model: large, phase: .ended(0), engine: omlx)
        let updating = OpenChat.still(folder: site.path, model: "", mode: .update, phase: .running)
        window.terminals.add(ended)
        window.terminals.add(updating)
        try await Task.sleep(for: .milliseconds(50))
        check(!watch.running && !window.watchWanted, "Nor while the only chats have ended or run a harness's update, which need no model")
        let chat = OpenChat.still(folder: site.path, model: large, phase: .running, engine: omlx)
        window.terminals.add(chat)
        check(await until { watch.running } && asked.get() == 0 && notices.isEmpty, "A chat that runs starts the watch, which asks nothing at once")
        check(window.watchedEngines.map(\.identity) == [engine] && ChatWatch.Trouble.server(engine).id == offline
              && ChatWatch.Trouble.server("ollama http://127.0.0.1:11434").id != offline && offline != memory,
              "It watches the engine the chat started on, under a notification of that engine's own")

        // MARK: oMLX that stops answering

        await watch.round()
        check(asked.get() == 1 && watch.requests == 1 && watch.misses[engine] == 0 && watch.found[engine] == .ready && notices.isEmpty,
              "A round asks oMLX once whether it answers")
        health.set(.offline)
        await watch.round()
        check(asked.get() == 2 && watch.misses[engine] == 1 && notices.isEmpty, "One round without an answer tells nobody: a server can be busy for a moment")
        await watch.round()
        check(notices.count == 1 && notices[0].id == offline && notices[0].project == "oMLX stopped responding"
              && notices[0].body == "The chat in site gets no reply until it answers again." && notices[0].subtitle.isEmpty
              && notices[0].sound && notices[0].action == .startOMLX && notices[0].action?.title == "Start oMLX",
              "The second in a row tells the person, with a sound, and offers to start oMLX, whose tool is there")
        await watch.round()
        await watch.round()
        check(notices.count == 1 && watch.misses[engine] == 4, "Once told, more rounds without an answer say nothing new")
        health.set(.ready)
        await watch.round()
        check(notices.count == 1 && withdrawn == [offline] && watch.misses[engine] == 0, "Once oMLX answers again its notification goes, and nothing is said about that")
        health.set(.timeout)
        await watch.round()
        await watch.round()
        check(notices.count == 2 && notices[1].id == offline && notices[1].action == nil,
              "A server that is there and does not answer in time is told as well. Starting it is offered only when nothing listens")
        health.set(.ready)
        await watch.round()
        check(withdrawn == [offline, offline], "And taken back once it answers")

        // The window's own answers, while it asks oMLX itself.
        let before = asked.get()
        window.apply(result)
        await watch.round()
        check(asked.get() == before && watch.found[engine] == .ready, "While the window has an answer of the round, the watch takes it and asks nothing")
        window.apply(Catalog(state: .timeout))
        await watch.round()
        check(asked.get() == before && watch.misses[engine] == 0 && window.catalog.state == .ready,
              "A timeout that the window takes for a busy server is an answer for the watch too")
        window.apply(Catalog(state: .offline))
        await watch.round()
        window.apply(Catalog(state: .offline))
        await watch.round()
        check(asked.get() == before && notices.count == 3 && notices[2].id == offline, "Two rounds in which the window heard nothing tell the person, without a request of the watch's own")
        window.apply(result)
        await watch.round(now: Date().addingTimeInterval(ChatWatch.every + 1))
        check(asked.get() == before + 1 && withdrawn.count == 3, "An answer older than a round is not taken: the watch asks for itself")

        // Nobody to tell: the person looks at the window, or has switched notifications off. The window's answers are
        // left out of it: as if it asked nothing meanwhile.
        watch.heard = [:]
        health.set(.offline)
        looking.set(true)
        await watch.round()
        await watch.round()
        check(notices.count == 3 && watch.misses[engine] == 2 && watch.told.isEmpty, "Nothing is notified while the person looks at the window, which says so itself")
        looking.set(false)
        await watch.round()
        check(notices.count == 4 && watch.told == [.server(engine)], "Once they look away the next round tells them")
        health.set(.ready)
        await watch.round()
        window.setNotifications(false)
        await window.settled()
        health.set(.offline)
        for _ in 0 ..< 3 { await watch.round() }
        check(notices.count == 4 && watch.told.isEmpty, "With notifications switched off nothing is notified")
        window.setNotifications(true)
        await window.settled()
        health.set(.ready)
        await watch.round()

        // MARK: Memory

        let stillAsked = fetched.get()
        await watch.felt(.warning)
        check(notices.count == 4 && watch.pressure == .warning, "High memory pressure is the Mac's own business: macOS still makes room")
        // As if the window had been closed a while: its list of models is old.
        watch.heard = [:]
        await watch.felt(.critical)
        check(notices.count == 5 && notices[4].id == memory && notices[4].project == "Memory is critical"
              && notices[4].body == "\(large) is loaded for your chat in site. Unloading \(medium) frees memory." && fetched.get() == stillAsked + 1,
              "Critical pressure tells the person which model is loaded for the chat, and which other one to unload, as oMLX lists them now")
        await watch.felt(.critical)
        await watch.round()
        check(notices.count == 5, "It is told once for as long as it lasts")
        await watch.felt(.normal)
        check(withdrawn.last == memory && watch.told.isEmpty, "Back to normal, the notification goes")
        looking.set(true)
        await watch.felt(.critical)
        check(notices.count == 5, "Critical while the person looks at the window is not notified")
        looking.set(false)
        await watch.round()
        check(notices.count == 6 && notices[5].id == memory, "If it lasts, the next round tells them once they look away")
        let other = OpenChat.still(folder: root.path, model: medium, tool: "codex", phase: .running, engine: omlx)
        window.terminals.add(other)
        check(window.memoryWords() == "\(large) and \(medium) are loaded for your 2 chats. No other model is loaded: quitting apps you do not need frees memory."
              && window.serverWords(engine) == "2 chats get no reply until it answers again.",
              "With two chats on the two loaded models, there is nothing to unload: what else frees memory is said")


        // MARK: When the last chat goes

        window.terminals.close(other)
        window.terminals.close(chat)
        check(await until { !watch.running } && withdrawn.last == memory && watch.told.isEmpty && watch.misses.isEmpty,
              "With no chat running the watch stops, and what it said goes with it")
        let quiet = asked.get()
        await watch.round()
        await watch.felt(.critical)
        check(asked.get() == quiet && notices.count == 6, "A watch that has stopped asks and tells nothing")
        level.set(.critical)
        let again = OpenChat.still(folder: site.path, model: large, phase: .running, engine: omlx)
        window.terminals.add(again)
        check(await until { notices.count == 7 } && notices[6].id == memory, "A Mac that is short of memory already when a chat starts is told at once")
        window.terminals.close(again)
        level.set(.normal)
        check(await until { !watch.running }, "And the watch stops again")

        // MARK: Chats on other engines

        // Each engine is watched for its own chats, whichever project the window shows. An engine the app can start
        // offers it; a custom endpoint, which it cannot, does not.
        let answers = Shared([String: Catalog.State]())
        services.health = { engine in asked.update { $0 += 1 }; return answers.get()[engine.identity] ?? health.get() }
        let split = PickerState(store: Store(root.appendingPathComponent("split")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in server.fetch() }, services: services)
        split.terminals.effects = window.terminals.effects
        split.watchChats()
        let ollama = FakeEngine(kind: .ollama, capabilities: [.details, .loadUnload, .start], answer: { _ in result })
        let endpoint = FakeEngine(kind: .endpoint, capabilities: [.details], answer: { _ in result })
        let onOMLX = OpenChat.still(folder: site.path, model: large, phase: .running, engine: split.engine)
        let onOllama = [OpenChat.still(folder: root.path, model: "qwen3:8b", tool: "codex", phase: .running, engine: ollama),
                        OpenChat.still(folder: other.folder, model: "qwen3:8b", tool: "pi", phase: .running, engine: ollama)]
        let onEndpoint = OpenChat.still(folder: site.path, model: "remote", tool: "opencode", phase: .running, engine: endpoint)
        for chat in [onOMLX, onEndpoint] + onOllama { split.terminals.add(chat) }
        let splitWatch = split.watch
        check(await until { splitWatch.running } && split.watchedEngines.map(\.identity) == [engine, endpoint.identity, ollama.identity],
              "Every engine that a running chat is on is watched, once")
        health.set(.ready)
        answers.set([ollama.identity: .offline, endpoint.identity: .offline])
        let seen = notices.count, asking = asked.get()
        await splitWatch.round()
        await splitWatch.round()
        let told = notices[seen...]
        check(asked.get() == asking + 6 && told.count == 2 && splitWatch.misses[engine] == 0 && splitWatch.found[engine] == .ready
              && !told.contains { $0.id == ChatWatch.Trouble.server(engine).id },
              "Each engine is asked in each round, and the one that answers says nothing")
        let ollamaWord = told.first { $0.id == ChatWatch.Trouble.server(ollama.identity).id }
        let endpointWord = told.first { $0.id == ChatWatch.Trouble.server(endpoint.identity).id }
        check(ollamaWord?.project == "Ollama stopped responding" && ollamaWord?.body == "2 chats get no reply until it answers again."
              && ollamaWord?.action == .startOllama && ollamaWord?.action?.title == "Start Ollama" && ollamaWord?.action?.engine == .ollama,
              "An engine that stopped is told with its own name and its own chats, and Start where the app can start it")
        check(endpointWord?.project == "\(EngineKind.endpoint.name) stopped responding" && endpointWord?.body == "The chat in site gets no reply until it answers again."
              && endpointWord?.action == nil, "An engine that the app cannot start offers no Start")
        split.terminals.close(onEndpoint)
        check(await until { !splitWatch.told.contains(.server(endpoint.identity)) } && splitWatch.misses[endpoint.identity] == nil
              && withdrawn.last == ChatWatch.Trouble.server(endpoint.identity).id,
              "When the last chat on an engine ends, what was said of it is taken back and its count goes")
        for chat in onOllama { split.terminals.close(chat) }
        split.terminals.close(onOMLX)
        check(await until { !splitWatch.running } && splitWatch.told.isEmpty, "And with no chat left the watch stops")
        check(NoticeAction.start(.omlx) == .startOMLX && NoticeAction.start(.ollama) == .startOllama && NoticeAction.start(.endpoint) == nil
              && NoticeAction.allCases.allSatisfy { NoticeAction.start($0.engine) == $0 },
              "A notification can start oMLX or Ollama, the engines the app knows how to start")
        // macOS's own word about memory, listened for while a watch runs and let go of after. No event is sent.
        let listening = ChatWatch(ask: { _ in .ready }, level: { .normal }, listens: true)
        listening.run(true)
        check(listening.running, "A watch that listens to macOS starts")
        listening.run(false)
        check(!listening.running, "And stops")
        check(ChatWatch.every >= 30 && ChatWatch.every <= 60 && ChatWatch.leeway > 0 && ChatWatch.patience == 2
              && Catalog.answered(.ready) && Catalog.answered(.auth) && Catalog.answered(.loading) && !Catalog.answered(.offline) && !Catalog.answered(.timeout),
              "A round is half a minute to a minute, macOS may move it, and only silence counts against oMLX")
        check(await Catalog.health() == .offline, "The watch's own request goes where the settings say: in the checks, a port nothing listens on")

        // MARK: What helps a chat that stopped

        let stopped = ChatCall.stopped(TurnError.memoryExceeded)
        func still(_ tool: String, _ phase: OpenChat.Phase = .running, _ trouble: ChatCall? = stopped) -> OpenChat {
            OpenChat.still(folder: site.path, model: large, tool: tool, phase: phase, trouble: trouble)
        }
        check(Harness.known.filter { !$0.compact.isEmpty }.map(\.id) == ["claude", "codex", "opencode", "pi", "qwen", "omp", "goose"]
              && ["claude", "codex", "opencode", "pi", "omp", "goose"].allSatisfy { Harness.named($0).compact == "/compact" } && Harness.named("qwen").compact == "/compress",
              "Claude Code, Codex, OpenCode, Pi, Oh My Pi and Goose compact with /compact, and Qwen Code with /compress, as their own sources say")
        check(["claude", "codex", "opencode", "pi", "qwen", "omp", "goose"].allSatisfy { still($0).compacts }
              && !["openclaw", "hermes", "vibe", "copilot", "newcomer"].contains { still($0).compacts },
              "Compact is offered for those. A harness whose command is not known for certain is left out")
        check(!still("claude", .ended(1)).compacts && !still("claude", .running, nil).compacts && !still("claude", .ended(1)).compact(),
              "Only while the program runs after a turn that stopped: not after it quit, and not while nothing has stopped")
        check(TurnError.cause(of: TurnError.memoryExceeded) == .memory && TurnError.cause(of: TurnError.memoryAborted) == .memory
              && TurnError.cause(of: TurnError.connection) == .connection && TurnError.cause(of: TurnError.timedOut) == .server
              && TurnError.cause(of: "Internal server error (500)") == .server && TurnError.cause(of: "") == .server,
              "What a stop's reason says went wrong: memory, the connection, or the server")
        check(ChatStopBar.advice(.memory, compacting: true, freeing: true) == "Unload other models to free memory, compact the conversation, or go on with a smaller model."
              && ChatStopBar.advice(.memory, compacting: true, freeing: false) == "Compact the conversation, or go on with a model that needs less memory."
              && ChatStopBar.advice(.server, compacting: false, freeing: false) == "Send the prompt again, or go on with another model."
              && ChatStopBar.advice(.connection, engine: "Ollama", compacting: true, freeing: false) == "Send the prompt again once it runs.",
              "The line under the reason says what the buttons beside it do")
        // Chats whose harness said which conversation they are, as it does soon after it starts.
        func known(_ phase: OpenChat.Phase, _ trouble: ChatCall? = nil) -> OpenChat {
            OpenChat.still(folder: site.path, model: large, phase: phase, trouble: trouble, session: "2b1c0d9e-3f4a-4b5c-8d6e-7f8091a2b3c4")
        }
        check(window.resumesElsewhere(known(.running, stopped)) && window.resumesElsewhere(known(.ended(1))) && !window.resumesElsewhere(known(.ended(0)))
              && !window.resumesElsewhere(known(.running))
              && !window.resumesElsewhere(OpenChat.still(folder: site.path, model: "", mode: .update, phase: .ended(1))),
              "Resume with Another Model is offered over a turn that stopped and under a run that ended by itself, and not after a good end or an update")
        let unnamed = still("claude")
        check(!window.terminals.beside(unnamed).isEmpty && !window.resumesElsewhere(unnamed),
              "One that has not said which conversation it is, beside another of its harness, could go on with that one's: it is not offered there")

        // MARK: Unload Other Models

        var three = result
        three.mark("Qwen4-35B-A3B-Dflash2", loaded: true)
        server.catalog.withLock { $0 = three }
        window.catalog = three
        let mine = OpenChat.still(folder: site.path, model: large, phase: .running, trouble: stopped)
        let theirs = OpenChat.still(folder: root.path, model: medium, tool: "codex", phase: .running)
        window.terminals.add(mine)
        window.terminals.add(theirs)
        check(window.own(mine) == [large] && window.own(theirs) == [medium] && window.others(of: mine) == [medium, "Qwen4-35B-A3B-Dflash2"],
              "The others are the loaded models a chat does not run on, in oMLX's order")
        window.requestUnloadOthers(mine)
        guard let request = window.unloadOthersRequest else { fatalError("FAILED: Unload Other Models asks first") }
        check(request.models == [medium, "Qwen4-35B-A3B-Dflash2"] && request.kept == [large] && request.shared == [medium]
              && request.title == "Unload 2 other models?"
              && request.message == "\(medium) and Qwen4-35B-A3B-Dflash2 leave oMLX's memory, and a reply one of them is giving stops. "
                + "\(large) stays loaded for this chat. Another open chat uses \(medium).",
              "It asks first, naming what goes, what stays for the chat and what another chat uses")
        window.cancelUnloadOthers()
        await window.settled()
        check(window.unloadOthersRequest == nil && server.calls.withLock { $0 }.isEmpty, "Cancel unloads nothing")
        window.requestUnloadOthers(mine)
        window.confirmUnloadOthers(request)
        check(window.unloading(window.catalog.model(medium)!) && window.unloading(window.catalog.model("Qwen4-35B-A3B-Dflash2")!),
              "Both are taken at once, so that their buttons wait")
        await window.settled()
        check(server.calls.withLock { $0 } == ["unload \(medium)", "unload Qwen4-35B-A3B-Dflash2"] && window.unloadOthersRequest == nil
              && window.catalog.models.filter(\.loaded).map(\.id) == [large] && window.transitions.isEmpty,
              "Unload unloads each of them through oMLX, one after the other, and the chat's own model stays")
        window.requestUnloadOthers(mine)
        check(window.unloadOthersRequest == nil && window.others(of: mine).isEmpty, "With nothing else loaded there is nothing to ask")
        // Claude Code's tier models are its own as well: they answer its small requests.
        var tiers = LocalSettings()
        tiers.roles = [("Haiku", "Qwen4-35B-A3B-Dflash2")]
        var tiered = try Catalog.parse(list, tool: "claude", settings: tiers, defaultID: large)
        tiered.mark("Qwen4-35B-A3B-Dflash2", loaded: true)
        window.catalog = tiered
        check(window.own(mine) == [large, "Qwen4-35B-A3B-Dflash2"] && window.others(of: mine) == [medium] && window.own(theirs) == [medium],
              "A Claude Code chat's tier models stay with it. Another harness has none")
        for item in [mine, theirs, ended, updating] { window.terminals.close(item) }
        check(await until { !watch.running } && window.terminals.chats.isEmpty, "The checks leave no chat and no watch behind")
    }
}

// MARK: - The sidebar

extension Tests {
    /// A folder that git takes for a linked worktree of `origin` on `branch`: what `git worktree add` writes for it, without git.
    static func fakeWorktree(_ folder: URL, of origin: URL, branch: String) throws {
        let data = origin.appendingPathComponent(".git/worktrees/" + folder.lastPathComponent)
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(to: origin.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: data.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/\(branch)\n".write(to: data.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        try "gitdir: \(data.path)\n".write(to: folder.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
    }

    /// The chats of the sidebar's pictures, as the mocks have them: what each is called, its harness and how it is doing.
    enum Pretend { case run, work, done, wait(String), stopped }
    @MainActor static func pretend(_ folder: String, _ title: String, _ tool: String, _ kind: Pretend) -> OpenChat {
        let name = Harness.named(tool).name
        switch kind {
        case .run: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: title)
        case .work: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: "✳ " + title, activity: .working)
        case .done: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: title, attention: true,
                                          call: ChatCall.done.said(of: name))
        case .wait(let words): return OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: "· " + title, attention: true,
                                                      call: ChatCall(headline: name + " asks for permission", text: words))
        case .stopped: return OpenChat.still(folder: folder, model: large, tool: tool, phase: .ended(1), title: title, attention: true,
                                             call: ChatStop.call(code: 1, harness: name))
        }
    }

    /// Held by a picture's views alone, so that it is gone when they are.
    @MainActor final class PictureViews {
        struct Holder: ViewModifier {
            let views: PictureViews
            func body(content: Content) -> some View { content }
        }
        var holder: Holder { Holder(views: self) }
    }

    /// The sidebar as the owner chose it ("A, the tree put right", 22 December 2026), with the data of that picture: eight
    /// projects and nineteen chats, three at work, four that need the person. Open, folded with the pointer over a
    /// project, a project chosen, at its narrowest and widest with long names, before there is a project, and scrolled.
    static func renderSidebar(_ dir: URL, _ suffix: String, render: (AnyView, String, CGSize, () -> Bool) throws -> Void) throws {
        let sites = dir.appendingPathComponent("Sites")
        let names = ["shellstar", "coffee-store", "api-gateway", "docs-site", "mobile-app", "design-system", "studio-site", "brand-assets"]
        for name in names { try fm.createDirectory(at: sites.appendingPathComponent(name), withIntermediateDirectories: true) }
        let worktree = sites.appendingPathComponent("coffee-store-worktrees/cart-tests")
        try fakeWorktree(worktree, of: sites.appendingPathComponent("coffee-store"), branch: "cart-tests")
        func fresh(_ name: String, _ projects: [Project]) throws -> PickerState {
            let state = PickerState(store: Store(dir.appendingPathComponent(name)), handoff: { _ in fatalError("Unexpected launch during render") },
                                    chats: { _ in sample }, fetch: { _, _ in fatalError("Unexpected request during render") }, services: inert)
            state.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
            state.projects = projects
            state.arranged = true
            state.placed = projects.map(\.path)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            return state
        }
        /// A chat has waited for this many minutes, once the chats have been looked at.
        func waited(_ state: PickerState, _ minutes: [(OpenChat, Int)]) {
            let end = Date(timeIntervalSinceNow: 5)
            while state.terminals.waits.since.count < state.calling.count && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
            for (chat, time) in minutes { state.terminals.waits.since[chat.id] = Date(timeIntervalSinceNow: -Double(time) * 60 - 20) }
        }
        // Two pinned, then by the last chat started; the worktree's own folder is remembered too, and not listed.
        let state = try fresh("settings", names.enumerated().map { Project(path: sites.appendingPathComponent($0.element).path, time: 1000 - $0.offset, pinned: $0.offset < 2) }
            + [Project(path: worktree.path, time: 10)])
        state.uses[sites.appendingPathComponent("mobile-app").path] = "codex"
        func at(_ name: String) -> String { sites.appendingPathComponent(name).path }
        let terminals = state.terminals
        let toolbar = pretend(at("shellstar"), "Fix the toolbar on resize", "claude", .work)
        toolbar.keepsAwake = true
        let folding = pretend(at("shellstar"), "Add sidebar folding", "claude", .wait("approve Bash: swift test --filter Sidebar"))
        let expired = pretend(at("coffee-store"), "An expired code still takes money off", "claude", .wait("approve Bash: npm install"))
        let cart = pretend(worktree.path, "Write tests for the cart", "pi", .work)
        let dark = pretend(at("coffee-store"), "Add dark mode to the settings page", "codex", .stopped)
        let contrast = pretend(at("design-system"), "Fix button contrast in dark mode", "claude", .wait("approve Bash: npm run test:contrast"))
        // Oldest first: the sidebar lists each project's newest chat on top.
        let chats = [
            pretend(at("shellstar"), "Write release notes", "claude", .run), pretend(at("shellstar"), "Explain the release script", "claude", .run),
            pretend(at("shellstar"), "Bump TerminalKit", "codex", .done), pretend(at("shellstar"), "Network tab tests", "opencode", .run), toolbar, folding,
            pretend(at("coffee-store"), "Move the prices to cents", "claude", .run), dark, cart, expired,
            pretend(at("api-gateway"), "Fix CORS headers", "claude", .run), pretend(at("api-gateway"), "Add OpenAPI docs", "codex", .run),
            pretend(at("api-gateway"), "Rate limit per key", "claude", .run),
            pretend(at("docs-site"), "Fix broken links", "opencode", .work), pretend(at("docs-site"), "Rebuild the search index", "claude", .done),
            pretend(at("mobile-app"), "Dark launch screen", "codex", .run), pretend(at("mobile-app"), "Push token refresh", "codex", .run),
            pretend(at("design-system"), "Update the button docs", "pi", .run), contrast,
        ]
        for chat in chats { terminals.add(chat) }
        state.show(cart)
        let groups = state.sidebar
        check(groups.map(\.project.name) == names && groups.map(\.chats.count) == [6, 4, 3, 2, 2, 2, 0, 0]
              && groups[1].chats.map(SidebarWords.title) == ["An expired code still takes money off", "Write tests for the cart", "Add dark mode to the settings page",
                                                             "Move the prices to cents"]
              && SidebarWords.ask(expired) == "Run npm install?" && SidebarWords.ask(dark) == "Stopped (exit code 1)" && state.calling.count == 4,
              "Many chats under their projects, the worktree's under its repository, newest first; four need the person · " + suffix)
        waited(state, [(folding, 4), (expired, 2), (dark, 9), (contrast, 21)])
        /// Draws the window once `ready` holds in it, and says whether it did. The app has one window, with one list that
        /// says which rows are in view. A closed picture's list is there a moment longer and said it too: the next one
        /// then took the row it had to scroll to for one in view, and stayed where it was. So each is gone before the next.
        func draw(_ state: PickerState, _ pointer: String?, _ name: String, _ size: CGSize, wide: CGFloat? = nil, ready: @escaping () -> Bool = { true }) throws -> Bool {
            weak var views: PictureViews?
            var held = false
            state.sidebarSpan = nil
            try autoreleasepool {
                let kept = PictureViews()
                views = kept
                let root = PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())).environment(\.sidebarWidth, wide)
                    .environment(\.sidebarPointer, pointer).environment(\.browserPaintsGlass, true).modifier(kept.holder)
                try render(AnyView(root), name + "-" + suffix, size) { held = held || ready(); return held }
            }
            let end = Date(timeIntervalSinceNow: 3)
            while views != nil && Date() < end { autoreleasepool { _ = RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) } }
            check(views == nil, "A picture's window is gone with its list before the next is drawn · " + name + "-" + suffix)
            return held
        }
        let size = CGSize(width: LauncherLayout.chat.width, height: 760)
        _ = try draw(state, nil, "Sidebar-Many", size)
        // The last chat shown: the list scrolls down to it.
        state.show(contrast)
        let row = state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(contrast.id) } ?? 0
        check(try draw(state, nil, "Sidebar-Top", LauncherLayout.chat) { state.sidebarInView?.contains(row) == true && (state.sidebarInView?.lowerBound ?? 0) > 0 },
              "The list scrolls to a chat shown further down · " + suffix)
        state.show(cart)
        // Folded, each project keeps what needs the person and the chat shown, and says what goes on in the rest. The
        // pointer is over api-gateway.
        for name in names where name != "api-gateway" { state.fold(at(name), true) }
        let shut = state.sidebar
        check(shut[0].shown.map(\.id) == [folding.id] && shut[0].hidden == 5 && shut[0].hiddenMoods == [.working, .done] && shut[1].shown.count == 3
              && shut[1].hidden == 1 && shut[1].hiddenMoods.isEmpty && shut[2].hiddenMoods.isEmpty && shut[3].hiddenMoods == [.working, .done],
              "Folded projects keep what needs the person and the chat shown, and count and sign the rest · " + suffix)
        _ = try draw(state, at("api-gateway"), "Sidebar-Folded", size)
        state.fold("", false, every: true)
        state.select(state.projects.first { $0.path == at("coffee-store") }!)
        _ = try draw(state, nil, "Sidebar-Project", size)
        state.show(cart)
        state.columns = .detailOnly
        _ = try draw(state, nil, "Sidebar-Hidden", CGSize(width: size.width, height: 560))
        state.columns = .all
        // Long names, as narrow and as wide as the sidebar goes.
        let far = ["coffee-store-admin-dashboard-next", "Uporabniški priročnik 2026", "infra"]
        for name in far { try fm.createDirectory(at: sites.appendingPathComponent(name), withIntermediateDirectories: true) }
        let long = try fresh("long", far.enumerated().map { Project(path: at($0.element), time: 100 - $0.offset) })
        let why = pretend(at(far[0]), "Find out why an expired discount code still takes money off the total", "claude", .wait("approve Bash: pnpm turbo run test --filter=checkout"))
        let backup = pretend(at(far[2]), "Look into the nightly backup that fails", "hermes", .stopped)
        for chat in [pretend(at(far[0]), "Rename every OrderLineItemDiscountStrategy", "codex", .run), pretend(at(far[0]), "Migrate the whole order history to the new schema", "opencode", .work), why,
                     pretend(at(far[1]), "Preglej poglavje o vračilih", "claude", .done), backup] { long.terminals.add(chat) }
        long.show(long.terminals.chats[0])
        waited(long, [(why, 130), (backup, 185)])
        _ = try draw(long, nil, "Sidebar-Narrow", CGSize(width: 900, height: 560), wide: SidebarRoom.sidebar.least)
        _ = try draw(long, nil, "Sidebar-Wide", CGSize(width: 1000, height: 560), wide: SidebarRoom.sidebar.most)
        _ = try draw(try fresh("none", []), nil, "Sidebar-Start", CGSize(width: 900, height: 560))
        for state in [state, long] { for chat in state.terminals.chats { state.terminals.close(chat) } }
    }
}

extension Tests {
    /// The window's sidebar: which projects it lists and in which order, the chats under them, folding, Close Finished
    /// Chats, the search, File › Open Recent, the keys, and which rows are in view for the capsule at the list's edge.
    static func sidebarList(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("sidebar"), sites = dir.appendingPathComponent("Sites")
        let store = Store(dir.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.setChatPlace(.terminal)
        let names = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india"]
        func at(_ name: String) -> String { sites.appendingPathComponent(name).path }
        for name in names { try fm.createDirectory(atPath: at(name), withIntermediateDirectories: true) }
        let worktree = sites.appendingPathComponent("alpha-worktrees/feature")
        try fakeWorktree(worktree, of: sites.appendingPathComponent("alpha"), branch: "feature")
        // The history: alpha the newest and india the oldest, and the worktree's folder after bravo. India is pinned.
        for (i, name) in names.enumerated() { try store.record(at(name), time: 1000 - 10 * i, limit: 50) }
        try store.record(worktree.path, time: 985, limit: 50)
        try store.edit(at("india"), operation: "toggle")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var commands: [[String]] = []
        let state = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        state.catalog = result
        state.quit = {}
        state.reload()
        await state.settled()
        let terminals = state.terminals
        // Nobody looks: a chat that is shown keeps what it waits for.
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        func listed() -> [String] { state.sidebar.map(\.project.name) }
        func group(_ name: String) -> SidebarGroup? { state.sidebar.first { $0.project.name == name } }
        func project(_ name: String) -> Project { state.projects.first { $0.path == at(name) } ?? Project(path: at(name)) }

        check(listed() == ["india", "alpha", "bravo", "charlie", "delta", "echo"] && state.path == at("india"),
              "One list: pinned first, then the five newest projects, without the worktree's own folder; the first is selected")
        check(state.recentFolders.map(\.name) == ["alpha", "bravo", "feature", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india"],
              "Every remembered folder, newest first, is there for Open Recent")
        let recents = OpenRecentMenu.items(state)
        check(recents.map(\.title) == state.recentFolders.map(\.name) && recents.allSatisfy {
                  $0.action == #selector(AppDelegate.openRecent(_:)) && $0.isEnabled && $0.target == nil && $0.subtitle == nil
              } && recents.map { $0.representedObject as? String } == state.recentFolders.map(\.path)
              && recents.map(\.toolTip) == state.recentFolders.map { shortened($0.path) },
              "Open Recent has every folder by its name, with its path in the tooltip")
        let none = OpenRecentMenu.items(nil)
        check(none.count == 1 && none[0].title == "No Recent Folders" && !none[0].isEnabled, "Without a window, Open Recent says there is nothing")
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        // Open Recent asks the app for the window's state, which is there also while the window is closed.
        let file = MainMenu.make(target: target, action: #selector(Target.run(_:)), browser: { nil }, recent: { state })
            .bar.items.first { $0.title == "File" }?.submenu
        let titles = file?.items.map(\.title) ?? []
        let recent = file?.items.first { $0.title == "Open Recent" }?.submenu
        if let recent { recent.delegate?.menuNeedsUpdate?(recent) }
        check(titles.firstIndex(of: "Open Recent") == titles.firstIndex(of: "Open Folder…").map { $0 + 1 }
              && recent?.items.map(\.title) == state.recentFolders.map(\.name) && recent?.items.contains { $0.title == "Clear Menu" } == false,
              "File › Open Recent is under Open Folder…, and lists the folders when it opens")
        state.search = "zz"
        state.openRecent(at("hotel"))
        check(state.path == at("hotel") && state.search.isEmpty && listed() == ["india", "alpha", "bravo", "charlie", "delta", "echo", "hotel"],
              "Open Recent selects a project the list leaves out, and it is listed while it is selected")
        state.select(project("alpha"))
        check(listed() == ["india", "alpha", "bravo", "charlie", "delta", "echo"], "Selected elsewhere, it is left out again")
        state.openRecent(worktree.path)
        check(state.path == worktree.path && !listed().contains("feature") && state.sidebarSelection == at("alpha"),
              "A worktree's folder is not listed beside its repository while it is selected: the repository's row is selected")
        state.select(project("alpha"))

        // A chat started in a project brings it to the top of those that are not pinned.
        state.select(project("golf"))
        state.pickModel(large)
        await state.settled()
        state.launch("new")
        await state.settled()
        check(commands.last?.contains(at("golf")) == true && listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta"],
              "Starting a chat moves its project to the top of the projects that are not pinned")
        // The history is written when a run ends. Read again, it moves nothing.
        try store.record(at("echo"), time: 5000, limit: 50)
        state.reload()
        await state.settled()
        check(listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta"], "A run that ends moves no project")
        // A new folder goes to the top of the projects that are not pinned. One that is listed already stays where it is.
        let fresh = sites.appendingPathComponent("juliet")
        try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
        state.choose(fresh.path)
        await state.settled()
        check(listed() == ["india", "juliet", "golf", "alpha", "bravo", "charlie"], "A new folder goes to the top of the projects that are not pinned")
        state.choose(at("charlie"))
        await state.settled()
        check(listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta"] && state.path == at("charlie"),
              "A folder that is listed already stays in its place")

        // Open chats are listed under their projects, newest first. A chat in a worktree is under its repository.
        let first = OpenChat.still(folder: at("delta"), model: large, phase: .running, title: "✳ Tidy the parser")
        let second = OpenChat.still(folder: at("delta"), model: large, tool: "codex", phase: .running, title: "· Write the docs")
        let branch = OpenChat.still(folder: worktree.path, model: large, phase: .running, title: "Try the new layout")
        for chat in [first, second, branch] { terminals.add(chat) }
        check(listed() == ["india", "golf", "alpha", "bravo", "charlie", "delta", "echo", "foxtrot"]
              && group("delta")?.chats.map(\.id) == [second.id, first.id] && group("alpha")?.chats.map(\.id) == [branch.id]
              && !listed().contains("feature") && SidebarWords.title(first) == "Tidy the parser" && SidebarWords.title(second) == "Write the docs"
              && SidebarWorktree.of(worktree.path) == SidebarWorktree(origin: SidebarWorktree.realPath(at("alpha")), branch: "feature")
              && state.sidebarPlace(of: worktree.path) == at("alpha"),
              "Chats are under their project, newest first, without their harness's leading mark; a worktree's chats are under its repository")
        check(listed().filter { group($0)?.chats.isEmpty == true && $0 != "india" }.count == PickerState.idleProjects,
              "Projects with chats are listed besides the five newest without chats")
        // A chat that changes or closes moves nothing.
        let before = listed()
        first.attention = true
        first.call = ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm run test:contrast")
        check(listed() == before && SidebarWords.line(first) == "Approve Bash: npm run test:contrast" && SidebarMood.of(first) == .waiting,
              "A chat that waits moves nothing, and its second line says what for")
        second.attention = true
        second.call = ChatStop.call(code: 1, harness: second.harness.name)
        check(listed() == before && SidebarMood.of(second) == .stopped && SidebarWords.line(second) == "Stopped (exit code 1)",
              "A chat that stops moves nothing, and its second line says why, without the harness's name")
        for chat in [second, first] {
            state.requestClose(chat)
            state.confirmClose()
        }
        check(terminals.chats.map(\.id) == [branch.id] && listed() == before, "A project whose last chat closed keeps its place")
        // A chat that starts in the worktree brings its repository to the top.
        state.started(in: worktree.path)
        check(listed().prefix(3) == ["india", "alpha", "golf"], "A chat started in a worktree brings its repository to the top")

        // The search finds projects by their name or path and chats by their title or branch, under their project.
        state.search = "layout"
        check(listed() == ["alpha"] && group("alpha")?.shown.map(\.id) == [branch.id] && state.path == at("alpha"),
              "The search finds a chat by its title, under its project, which is selected")
        state.search = "feature"
        check(listed() == ["alpha", "feature"], "And a chat by its branch, and the worktree's folder by its name")
        state.search = "Claude"
        check(listed().isEmpty, "Not by its harness, which every chat of that harness has")
        state.search = ""
        // Typing a search letter by letter leaves the chat that is shown where it is while the search finds it.
        state.show(branch)
        for typed in ["l", "la", "lay", "layout", "layout "] {
            state.search = typed
            guard state.terminals.shownID == branch.id, state.sidebarSelection == SidebarRow.tag(branch.id) else { break }
        }
        check(state.terminals.shownID == branch.id && state.sidebarSelection == SidebarRow.tag(branch.id) && state.path == worktree.path,
              "The chat that is shown stays shown and selected while the search finds it")
        state.search = "bravo"
        check(state.terminals.shownID == nil && state.path == at("bravo") && state.sidebarSelection == at("bravo"),
              "A search that leaves it out shows the project it finds instead")
        state.search = ""

        // Folding. Only the person folds, and a folded project still shows what waits or stopped and the chat shown.
        let waiting = OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: "Waits", attention: true,
                                     call: ChatCall(headline: "Claude Code asks for permission", text: "approve Edit"))
        let stopped = OpenChat.still(folder: at("alpha"), model: large, phase: .ended(2), title: "Stopped")
        let done = OpenChat.still(folder: at("alpha"), model: large, phase: .ended(0), title: "Finished")
        let kept = OpenChat.kept(KeptChat(folder: at("alpha"), harness: "claude", model: large, session: nil),
                                 font: TerminalFont.font(TerminalFont.standard), theme: .light)
        let quiet = OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: "Quiet")
        for chat in [waiting, stopped, done, kept, quiet] { terminals.add(chat) }
        check(group("alpha")?.folded == false && group("alpha")?.shown.count == 6, "Projects are open until the person folds them")
        // Window › Next Chat Needing You (⌥⌘A): from the chat shown to each chat whose mark asks for the person, in the order
        // of Show Next Chat and round again, past one that runs quietly, one that ended well and one kept from the last run.
        state.show(quiet)
        let open = state.chatsInOrder, from = open.firstIndex { $0 === quiet } ?? 0
        let needing = (1 ... open.count).map { open[(from + $0) % open.count] }.filter { SidebarMood.needsYou($0) }.map(\.id)
        var visited: [OpenChat.ID?] = []
        for _ in needing.indices {
            state.perform(.nextNeeding)
            visited.append(terminals.shownID)
        }
        check(needing.contains(waiting.id) && needing.contains(stopped.id) && !needing.contains(quiet.id) && !needing.contains(done.id)
              && !needing.contains(kept.id) && visited == needing.map(Optional.some) && terminals.takeFocusRequest() && state.title(.nextNeeding) == "Next Chat Needing You",
              "Next Chat Needing You shows each chat that waits or stopped in turn, gives it the keyboard, and passes over the others")
        state.show(quiet)
        state.fold(at("alpha"), true)
        check(group("alpha")?.shown.map(\.id) == [quiet.id, stopped.id, waiting.id] && group("alpha")?.hidden == 3,
              "Folded, a project shows what waits or stopped and the chat shown, and counts the rest")
        state.search = "Finished"
        check(group("alpha")?.folded == false && group("alpha")?.shown.map(\.id) == [done.id], "While searching, matches in a folded project show")
        state.search = ""
        check(group("alpha")?.folded == true, "Cleared, the folding is back")
        await state.settled()
        check(store.folded() == [at("alpha")], "Which projects are folded is kept")
        let again = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        again.reload()
        check(again.folded == [at("alpha")], "And read when the window opens again")
        let other = OpenChat.still(folder: at("charlie"), model: large, phase: .running, title: "Elsewhere")
        terminals.add(other)
        state.fold("", true, every: true)
        check(state.folded == [at("alpha"), at("charlie")] && state.sidebar.filter { !$0.chats.isEmpty }.allSatisfy(\.folded),
              "Option-click folds every project with chats")
        state.fold("", false, every: true)
        check(state.folded.isEmpty, "And opens every one")
        state.requestClose(other)
        state.confirmClose()
        await state.settled()
        check(store.folded().isEmpty, "Nothing folded leaves nothing kept")

        // Close Finished Chats: those that ended and those from the last run, never one that runs.
        check(Set(state.finishedChats(in: at("alpha")).map(\.id)) == [stopped.id, done.id, kept.id], "Finished chats are those that ended, and the kept ones")
        state.closeFinished(in: at("alpha"))
        check(Set(terminals.chats.map(\.id)) == [branch.id, waiting.id, quiet.id] && state.closeRequest == nil && state.finishedChats(in: at("alpha")).isEmpty,
              "Close Finished Chats closes them and asks about nothing")

        // The keys. Left on a chat selects its project; left folds it, right opens it; with Option, every project.
        @discardableResult
        func send(_ code: UInt16, option: Bool = false, _ letter: String = "") async -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: option ? [.option] : [], timestamp: 0, windowNumber: 0,
                                         context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
            let handled = state.key(event)
            await state.settled()
            return handled
        }
        state.show(waiting)
        check(await send(123) && state.terminals.shownID == nil && state.path == at("alpha"), "Left on a chat selects its project")
        check(await send(123) && state.folded == [at("alpha")], "Left on a project folds it")
        check(await !send(123) && state.folded == [at("alpha")], "Left on a folded project goes on to the list")
        check(await send(124) && state.folded.isEmpty, "Right opens it")
        check(await send(123, option: true) && state.folded == [at("alpha")], "Option-Left folds every project with chats")
        check(await send(124, option: true) && state.folded.isEmpty, "Option-Right opens them")
        let rows = state.sidebarRows.filter(\.selectable).map(\.id)
        let alphaRow = rows.firstIndex(of: at("alpha"))!
        await send(125)
        check(state.sidebarSelection == rows[alphaRow + 1] && state.terminals.shownID == quiet.id, "Down from a project goes to its first chat")
        await send(126)
        await send(126)
        check(state.sidebarSelection == rows[alphaRow - 1], "Up goes over the rows as the list has them")
        state.select(project("india"))
        await send(126)
        check(state.path == at("india") && rows.first == at("india"), "The arrows stop at the ends of the list")
        await send(19, "2")
        check(state.path == state.sidebar[1].project.path, "A digit selects that project of the list")
        state.select(project("india"))
        let right = await send(124), left = await send(123)
        check(!right && !left, "Left and Right on a project without chats go on to the list")

        // Which rows are in view, so that a chat that is shown is scrolled to only when it is out of view.
        let many = (0 ..< 30).map { OpenChat.still(folder: at("india"), model: large, phase: .running, title: "Chat \($0)") }
        for chat in many { terminals.add(chat) }
        state.select(project("india"))
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)),
                                         size: LauncherLayout.chat, appearance: nil)
        defer { window.contentViewController = nil; window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        check(await until(.seconds(5)) { state.sidebarInView != nil }, "The list says which of its rows are in view")
        check(state.sidebarInView?.lowerBound == 0 && (state.sidebarInView?.count ?? 0) < state.sidebarRows.count, "The first ones, and not all of them")
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        guard let table = views(window.contentView!.superview ?? window.contentView!).compactMap({ $0 as? NSOutlineView }).first,
              let scroll = table.enclosingScrollView else { fatalError("FAILED: no sidebar list") }
        state.show(waiting)
        let index = state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(waiting.id) }!
        check(await until(.seconds(5)) { state.sidebarInView?.contains(index) == true }, "Shown, the chat is scrolled into view")
        func place(_ row: Int) -> CGFloat { table.convert(table.rect(ofRow: row), to: nil).minY }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        check(await until(.seconds(5)) { state.sidebarInView?.lowerBound == 0 }, "Scrolled by hand, the list says so")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: 12).minY - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        check(await until(.seconds(5)) { state.sidebarInView?.lowerBound == 12 }, "Scrolled down by hand as well")
        // A chat above that comes to need the person moves no row in view: the bell counts it, and nothing comes in the list.
        window.contentView?.layoutSubtreeIfNeeded()
        let atFirst = place(16), above = many[29 - 2], called = state.calling.count
        above.attention = true
        above.call = ChatCall(headline: "Claude Code is waiting for you")
        check(state.calling.count == called + 1, "A chat out of view that comes to wait is counted by the bell")
        above.attention = false
        above.call = nil
        try? await Task.sleep(for: .milliseconds(300))
        window.contentView?.layoutSubtreeIfNeeded()
        check(place(16) == atFirst, "And seen again, the rows stand where they stood")

        // The row that is chosen is grey, and in the accent colour only while keys move the selection. The list draws none itself.
        check(table.selectionHighlightStyle == .none, "The list leaves the row that is chosen to the app")
        let keys = SidebarKeys()
        keys.attach(table)
        window.makeFirstResponder(table)
        check(!keys.lead, "A click gives the list the keyboard, and the row stays grey")
        keys.moved()
        check(keys.lead && window.firstResponder === table, "A key moves the selection: the row has the accent colour")
        keys.pressed(window)
        check(!keys.lead && window.firstResponder === table, "The next click makes it grey, and the list keeps the keyboard")
        keys.moved()
        window.makeFirstResponder(nil)
        check(!keys.lead, "It is grey as well once the keyboard is elsewhere")
        keys.moved()
        check(keys.lead && window.firstResponder === table, "With the keyboard nowhere, a key brings it to the list")
        window.makeFirstResponder(nil)
        await send(125)
        check(window.firstResponder === table, "An arrow in the window does the same")
        table.selectionHighlightStyle = .regular
        state.show(many[3])
        check(await until(.seconds(5)) { table.selectionHighlightStyle == .none },
              "Should SwiftUI give the list its own selection back, the next update takes it away again")

        // Rows that come, go or fold while every row is in view change no frame and scroll nothing: the list counts its
        // rows in view again.
        func whole() -> Bool { state.sidebarInView == 0 ..< state.sidebarRows.count }
        for chat in many { terminals.close(chat) }
        check(await until(.seconds(5)) { whole() }, "With few rows every one is in view")
        let newer = (0 ..< 3).map { OpenChat.still(folder: at("india"), model: large, phase: .starting, title: "New \($0)") }
        for chat in newer { terminals.add(chat) }
        check(await until(.seconds(5)) { whole() }, "New chats on top move the others down, still in view")
        state.fold(at("india"), true)
        check(await until(.seconds(5)) { whole() }, "Folding above them moves them up, and they are still in view")
        state.fold(at("india"), false)
        for chat in terminals.chats { terminals.close(chat) }

        // A row partly under the search field or the bar at the bottom is in view while a line of it shows: the second line
        // of a chat that waits is enough, and a sliver is not. A new window lays out its rows of two lines from the start.
        window.contentViewController = nil
        window.close()
        func waiter(_ title: String) -> OpenChat {
            OpenChat.still(folder: at("india"), model: large, phase: .running, title: title, attention: true,
                           call: ChatCall(headline: "Claude Code asks for permission", text: "approve Edit"))
        }
        let top = waiter("Waits on top"), lower = waiter("Waits lower")
        let filler = (0 ..< 30).map { OpenChat.still(folder: at("india"), model: large, phase: .running, title: "Filler \($0)") }
        // Newest first: the one on top is india's first chat, and the lower one has 22 chats above it.
        for chat in filler.prefix(8) + [lower] + filler.dropFirst(8) + [top] { terminals.add(chat) }
        state.select(project("india"))
        state.sidebarSpan = nil
        let framed = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)),
                                         size: LauncherLayout.chat, appearance: nil)
        defer { framed.contentViewController = nil; framed.close() }
        framed.contentView?.layoutSubtreeIfNeeded()
        guard await until(.seconds(5), { state.sidebarInView != nil }),
              let list = views(framed.contentView!.superview ?? framed.contentView!).compactMap({ $0 as? NSOutlineView }).first,
              let clip = list.enclosingScrollView else { fatalError("FAILED: no sidebar list in the second window") }
        func row(_ id: UUID) -> (index: Int, rect: NSRect) {
            let index = state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(id) } ?? 0
            return (index, list.convert(list.rect(ofRow: index), to: clip.contentView))
        }
        func scrolled(to y: CGFloat) {
            clip.contentView.scroll(to: NSPoint(x: 0, y: y))
            clip.reflectScrolledClipView(clip.contentView)
        }
        let (topRow, high) = row(top.id)
        scrolled(to: high.maxY - 14 - clip.contentInsets.top)
        let secondLine = await until(.seconds(5)) { state.sidebarInView?.lowerBound == topRow }
        check(high.height > 30 && secondLine, "With only its second line under the search field, a chat that waits is in view")
        scrolled(to: high.maxY - 5 - clip.contentInsets.top)
        check(await until(.seconds(5)) { state.sidebarInView?.lowerBound == topRow + 1 }, "With less than a line of it there, it is out of view above")
        func bottom() -> CGFloat { clip.contentView.bounds.height - clip.contentInsets.bottom }
        let (lowRow, low) = row(lower.id)
        scrolled(to: low.minY + 14 - bottom())
        check(await until(.seconds(5)) { state.sidebarInView?.contains(lowRow) == true },
              "With only its first line over the bar at the bottom, a chat that waits is in view too")
        try? await Task.sleep(for: .milliseconds(300))
        scrolled(to: low.minY + 5 - bottom())
        check(await until(.seconds(5)) { state.sidebarInView.map { $0.upperBound - 1 } == lowRow - 1 },
              "And with less than a line of it there, it is out of view below")

        // A worktree on show has no row: its project's stands chosen for it, and a click there brings the project's page.
        state.openRecent(worktree.path)
        try? await Task.sleep(for: .milliseconds(300))
        framed.contentView?.layoutSubtreeIfNeeded()
        let its = state.sidebarRows.firstIndex { $0.id == at("alpha") } ?? 0, stood = state.path == worktree.path && state.sidebarSelection == at("alpha")
        list.selectRowIndexes([its], byExtendingSelection: false)
        check(await until(.seconds(5)) { state.path == at("alpha") } && stood && state.terminals.shownID == nil && list.selectedRow == its,
              "A click on a project's row brings its page while a worktree without a row is on show: \(state.path)")

        // The row is chosen now, so that the list has nothing new to say of a click on it: the click itself brings the keyboard.
        let clicks = SidebarKeys()
        clicks.attach(list)
        func press(_ row: Int, x: CGFloat, y: CGFloat) async {
            let place = list.rect(ofRow: row), spot = list.convert(NSPoint(x: place.minX + x, y: place.minY + y), to: nil)
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: framed.windowNumber,
                                   context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            }
            // The list follows the mouse in a loop of its own: the button's release waits for it.
            NSApp.postEvent(event(.leftMouseUp), atStart: false)
            let down = event(.leftMouseDown)
            clicks.clicked(down)
            framed.sendEvent(down)
            while let next = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { framed.sendEvent(next) }
            try? await Task.sleep(for: .milliseconds(200))
        }
        let asked = Shared(0), listening = NotificationCenter.default.addObserver(forName: ChatAttachments.focusing, object: nil, queue: nil) { _ in asked.update { $0 += 1 } }
        defer { NotificationCenter.default.removeObserver(listening) }
        state.settleDraft()
        try? await Task.sleep(for: .milliseconds(300))
        var taken: [Bool] = []
        for (x, y) in [(CGFloat(70), CGFloat(12)), (70, 2), (150, 12), (14, 12)] {
            framed.makeFirstResponder(list)
            await press(its, x: x, y: y)
            taken.append(await until(.seconds(5)) { WritingField.holds(framed) })
        }
        check(taken.allSatisfy { $0 } && state.path == at("alpha") && state.terminals.shownID == nil,
              "A click anywhere on the row of the project on show puts the cursor into its field: \(taken)")
        func place(_ chat: OpenChat) -> Int { state.sidebarRows.firstIndex { $0.id == SidebarRow.tag(chat.id) } ?? 0 }
        // The list's own click leads to what the chosen chat asks, and only then.
        clicks.again = { state.clickedAgain() }
        let asks = FakeChatEngine(), asker = ChatSessionController(harness: "claude", folder: at("india"), model: large, session: nil) { _ in asks }
        let inquirer = OpenChat.still(folder: at("india"), model: large, phase: .running, title: "Asks")
        inquirer.enterChat(asker, resting: true)
        terminals.add(inquirer)
        try await asker.send("Go")
        state.show(inquirer)
        _ = await until(.seconds(5)) { list.selectedRow == place(inquirer) }
        func click(_ row: Int) {
            let area = list.rect(ofRow: row), spot = list.convert(NSPoint(x: area.midX, y: area.midY), to: nil)
            clicks.clicked(NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: framed.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        scrolled(to: row(inquirer.id).rect.midY - clip.contentView.bounds.height / 2)
        try? await Task.sleep(for: .milliseconds(200))
        click(place(inquirer))
        let calm = asker.leads
        await asks.say(.question(id: "q", ChatQuestion(parts: [.init(text: "Which?", choices: [.init(label: "This")])])))
        _ = await until(.seconds(5)) { asker.question == "q" }
        click(place(inquirer) + 1)
        let beside = asker.leads
        click(place(inquirer))
        check(calm == 0 && beside == 0 && asker.leads == 1 && state.terminals.shownID == inquirer.id, "A click on the chosen chat's row leads to its question, once it has one: \(calm), \(beside), \(asker.leads)")
        terminals.close(inquirer)
        state.visit(Project(path: at("alpha")), click: false)
        _ = await until(.seconds(5)) { state.terminals.shownID == nil }

        // Typing in the search may choose another project, or bring a project's page in a chat's place: neither takes the cursor.
        asked.set(0)
        state.search = "bravo"
        let went = await until(.seconds(5)) { state.path == at("bravo") }
        state.settleDraft()
        try? await Task.sleep(for: .milliseconds(400))
        let passed = state.drafts.passing == at("bravo") && state.drafts.focus == nil && asked.get() == 0
        state.search = ""
        state.show(lower)
        state.search = "charlie"
        try? await Task.sleep(for: .milliseconds(400))
        check(went && passed && state.terminals.shownID == nil && state.drafts.passing == at("charlie") && asked.get() == 0,
              "A page that comes while one types in the search leaves the cursor there: \(asked.get())")
        state.search = ""
        state.visit(Project(path: at("alpha")), click: false)

        // The bell and New Chat stand over the sidebar, and while it is hidden at the start of the window's bar: one item, in view.
        func tops() -> [NSToolbarItem] { framed.toolbar?.items.filter { $0.view.map { ToolbarMarker.marks($0, .sidebar) } ?? false } ?? [] }
        func inBar() -> Bool {
            framed.contentView?.superview?.layoutSubtreeIfNeeded()
            let found = tops()
            return found.count == 1 && found.allSatisfy { framed.toolbar?.visibleItems?.contains($0) == true && $0.view?.window === framed }
        }
        func edge() -> CGFloat { tops().first?.view.map { $0.convert($0.bounds, to: nil).maxX } ?? 0 }
        check(await until(.seconds(5)) { inBar() } && edge() < SidebarRoom.sidebar.ideal && state.callers == 2, "The bell and New Chat are over the sidebar, in one item")
        // What VoiceOver hears of them: SwiftUI gives the toolbar's item one name, and each button in it must have its own.
        enhancedAccessibility(true)
        func heard(_ role: String, _ name: String) -> Bool { elements(framed).contains { $0.role == role && $0.text == name } }
        check(await until(.seconds(5)) { heard("AXButton", "2 chats need you") && heard("AXPopUpButton", "New Chat") }, "VoiceOver hears how many chats need the person, and New Chat")
        let asking = list.view(atColumn: 0, row: topRow, makeIfNecessary: true).flatMap { cell in elements(framed, from: cell).first { !$0.text.isEmpty } }
        check(asking?.role == "AXStaticText" && asking?.text == "Waits on top, Claude Code, Approve Edit" && asking?.value == "Needs attention",
              "A chat's row says its title, its harness, what it asks and how it is: \(asking?.role ?? "-"), \(asking?.text ?? "-"), \(asking?.value ?? "-")")
        enhancedAccessibility(false)
        state.columns = .detailOnly
        check(await until(.seconds(5)) { inBar() && edge() > 100 }, "With the sidebar hidden they are in the window's bar, and not in its menu: \(tops().count), \(edge())")
        state.columns = .all
        check(await until(.seconds(5)) { inBar() && edge() < SidebarRoom.sidebar.ideal }, "Shown again, they are back over it")
        for chat in terminals.chats { terminals.close(chat) }

        // Until the conversation has a title, a new chat's row says so, not the name its program gives its terminal.
        let named = [("✳ Claude Code", "claude"), ("Claude Code", "claude"), ("codex", "codex"), ("OpenCode", "opencode"),
                     ("Hermes Agent", "hermes"), ("π - alpha", "pi"), ("Codex · alpha", "codex")].map { title, tool in
            OpenChat.still(folder: at("alpha"), model: large, tool: tool, phase: .running, title: title)
        }
        let starting = OpenChat.still(folder: at("alpha"), model: large, phase: .starting, title: "✳ Claude Code")
        let titled = OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: "✳ Fix the Claude Code hook")
        check(named.allSatisfy { SidebarWords.title($0) == "New chat" } && SidebarWords.title(starting) == "New chat"
              && SidebarMood.of(starting) == .starting && SidebarWords.title(titled) == "Fix the Claude Code hook",
              "A new chat is a New chat while its terminal's title is only its program's name, and starts with the dotted mark")
        let marked = [("✳ [think] Say hi", "[think] Say hi"), ("\u{2810} (draft) notes", "(draft) notes"), ("· \"Quoted\" words", "\"Quoted\" words"),
                      ("✳ /init the project", "/init the project"), ("• $5 budget", "$5 budget")]
        check(marked.allSatisfy { title, shown in
            SidebarWords.title(OpenChat.still(folder: at("alpha"), model: large, phase: .running, title: title)) == shown
        }, "The program's mark goes from a title, and the conversation's own first bracket, quote or slash stays")

        try await sidebarWorktree(dir, result)
        try await sidebarCalls(temp)
    }

    /// A worktree made with the app's own Worktree… sheet, by git, from a pinned repository with one commit whose folder
    /// is listed by its real path, as Finder hands it over. git writes real paths, /private/var for /var, and Foundation's
    /// standard form of a path takes /private off again: the chat in the worktree is still listed under the repository.
    static func sidebarWorktree(_ dir: URL, _ result: Catalog) async throws {
        guard let real = Git.tool() else { return }
        guard let pointer = realpath(dir.path, nil) else { fatalError("FAILED: The checks' folder has a real path") }
        let home = URL(fileURLWithPath: String(cString: pointer)).appendingPathComponent("made")
        free(pointer)
        let coffee = home.appendingPathComponent("Sites/coffee-store"), throwaway = home.appendingPathComponent("home")
        for folder in [coffee, throwaway] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let quiet = ["HOME": throwaway.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                     "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid", "GIT_COMMITTER_NAME": "Test",
                     "GIT_COMMITTER_EMAIL": "test@example.invalid"]
        func git(_ arguments: String...) -> Bool {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: real)
            task.arguments = ["-C", coffee.path, "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main"] + arguments
            task.environment = quiet
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { return false }
            task.waitUntilExit()
            return task.terminationStatus == 0
        }
        try "x".write(to: coffee.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        guard git("init", "-q"), git("add", "."), git("commit", "-q", "-m", "one") else { fatalError("FAILED: git coffee-store") }
        let store = Store(home.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.setChatPlace(.terminal)
        try store.record(coffee.path, time: 1000, limit: 50)
        try store.edit(coffee.path, operation: "toggle")
        var services = inert
        services.worktree = { await Git.addWorktree($0, tool: real, shell: ChatShell(path: "/bin/sh", flags: []), environment: quiet) }
        services.repository = { Git.repository($0) }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: services)
        state.catalog = result
        state.quit = {}
        state.reload()
        await state.settled()
        state.select(Project(path: coffee.path))
        await state.settled()
        state.perform(.worktreeChat)
        state.show(.worktree)
        state.worktreeDraft = "checkout-flow"
        state.nameWorktree()
        state.makeWorktree(try! state.plannedWorktree().get())
        check(await until { !state.worktreeBusy && state.projects.contains { $0.path.hasSuffix("/coffee-store-checkout-flow") } } && state.worktreeFault.isEmpty,
              "git makes the worktree, and its folder joins the projects")
        await state.settled()
        guard let tree = state.projects.first(where: { $0.path.hasSuffix("/coffee-store-checkout-flow") })?.path else { return }
        if coffee.path.hasPrefix("/private/") {
            check(!tree.hasPrefix("/private/") && SidebarWorktree.realPath(tree) == "/private" + tree,
                  "The worktree's folder is spelled without /private, as Foundation has it, and the repository with it")
        }
        // The worktree is selected while its model is still to choose, before a chat runs in it. Its folder has no row
        // beside its repository then either: the repository's row is selected for it.
        check(state.path == tree && state.screen == .models && state.terminals.shownID == nil
              && state.sidebar.map(\.project.path) == [coffee.path] && state.sidebarSelection == coffee.path,
              "While Choose Model is open for the new worktree, its folder has no row of its own, and its repository's is selected")
        state.show(.projects)
        let chat = OpenChat.still(folder: tree, model: large, phase: .running, title: "Add input validation")
        state.terminals.add(chat)
        state.show(chat)
        let groups = state.sidebar
        check(state.sidebarPlace(of: tree) == coffee.path && groups.map(\.project.path) == [coffee.path] && groups[0].chats.map(\.id) == [chat.id]
              && SidebarWorktree.of(tree)?.branch == "checkout-flow",
              "The chat in the new worktree is listed under its pinned repository, and the worktree's folder is not a project row")
        state.search = "checkout"
        check(state.sidebar.map(\.project.path) == [coffee.path, tree], "A search still finds the worktree's folder")
        state.search = ""
        check(state.recentFolders.map(\.path).contains(tree), "Open Recent lists it, as every folder a chat has started in")
        state.terminals.close(chat)
    }
}

extension Tests {
    /// Open Folder… under the list comes with the first project: the empty list has a button of its own for it.
    static func sidebarFoot(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("foot"), shop = dir.appendingPathComponent("coffee-store").path
        try fm.createDirectory(atPath: shop, withIntermediateDirectories: true)
        let state = PickerState(store: Store(dir.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)), size: LauncherLayout.chat, appearance: nil)
        defer { window.contentViewController = nil; window.close() }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        /// The button at the sidebar's bottom left. A list that is not on screen does not name its rows' buttons.
        func foot() -> Bool {
            window.contentView?.layoutSubtreeIfNeeded()
            return elements(window).contains {
                $0.role == "AXButton" && $0.text == Command.openFolder.title && $0.frame.maxX < window.frame.minX + SidebarRoom.sidebar.ideal
                    && $0.frame.maxY < window.frame.minY + 60
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        let bare = state.sidebar.isEmpty && !foot()
        state.search = "coffee"
        let searching = await until(.seconds(5)) { foot() }
        state.search = ""
        let again = await until(.seconds(5)) { !foot() }
        state.projects = [Project(path: shop, time: 1)]
        let first = await until(.seconds(5)) { foot() }
        check(bare && again && searching && first, "Open Folder… is under the list from the first project on, and while a search finds none: \(bare), \(searching), \(again), \(first)")
    }

    /// Every sentence of the app's own that a chat's second line can say, in the sidebar as wide as it is at first: whole
    /// beside a time, or if not, whole without it. Measured in the window's own list, on whichever macOS this runs.
    static func sidebarSecondLines(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("second-lines"), shop = dir.appendingPathComponent("coffee-store").path
        try fm.createDirectory(atPath: shop, withIntermediateDirectories: true)
        let state = PickerState(store: Store(dir.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        state.projects = [Project(path: shop, time: 1)]
        state.terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        let probe = OpenChat.still(folder: shop, model: large, phase: .running, title: "Probe", attention: true, call: ChatCall(headline: "Claude Code stopped", text: "x", stopped: true))
        state.terminals.add(probe)
        SidebarChatRow.room = 0
        // The size of the list's rows is the Mac's own setting. At Medium, macOS's standard one, whatever this Mac has.
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray))
            .environment(\.sidebarRowSize, .medium), size: LauncherLayout.chat, appearance: nil)
        defer { window.contentViewController = nil; window.close(); state.terminals.close(probe) }
        window.contentView?.layoutSubtreeIfNeeded()
        check(await until(.seconds(5)) { SidebarChatRow.room > 0 }, "A chat that needs the person has a second line")
        func rows(_ view: NSView) -> [NSTableView] { ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap(rows) }
        let style = window.contentView.flatMap { rows($0).first?.effectiveRowSizeStyle }, wide = SidebarChatRow.room
        // In the narrowest window the sidebar is 8 points narrower on macOS 26, where it stands in from the window's edge.
        window.setContentSize(LauncherLayout.minimum)
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(400))
        window.contentView?.layoutSubtreeIfNeeded()
        let narrow = SidebarChatRow.room, room: CGFloat
        if #available(macOS 27, *) { room = min(wide, narrow) - 8 } else { room = min(wide, narrow) }
        check(style == .medium && narrow > 130 && wide < SidebarRoom.sidebar.ideal, "At Medium its words and the time share \(wide) points, and \(narrow) in the narrowest window")

        func width(_ words: String) -> CGFloat {
            NSHostingView(rootView: Text(words).fontWeight(.regular).monospacedDigit().font(SidebarText.small(.medium)).fixedSize()).fittingSize.width
        }
        var said: [String] = []
        // Stuck: a few times, and after a night.
        for count in [3, 128] {
            for (kind, command) in [(StuckFinding.Kind.failing, "npm run test:contrast"), (.failing, nil), (.editing, nil), (.repeating, nil), (.writing, nil)] as [(StuckFinding.Kind, String?)] {
                said.append(StuckWords.line(StuckFinding(kind: kind, count: count, name: "Bash", command: command, subject: "s")))
            }
        }
        func row(_ harness: String, _ call: ChatCall) -> String {
            SidebarWords.ask(OpenChat.still(folder: shop, model: large, tool: harness, phase: .running, title: "Chat", attention: true, call: call.said(of: Harness.named(harness).name)))
        }
        for harness in Harness.known {
            // Ended by itself, with each kind of code there is, and an update as well.
            for update in [false, true] {
                for code in [1, 255, 126, 127, OpenChat.unstarted, 128 + SIGKILL, 128 + SIGSEGV, 128 + SIGXCPU, 128 + 31, nil] as [Int32?] {
                    guard let call = ChatStop.call(code: code, harness: harness.name, update: update) else { continue }
                    said.append(row(harness.id, call))
                }
            }
            // It calls for the person and says no more than that, and a sign-in, whose own words are long.
            for kind in ["permission", "question", "auth", ""] { said.append(row(harness.id, ChatActivity.call(kind: kind, message: nil))) }
            said.append(row(harness.id, .failed))
            said.append(row(harness.id, .signIn("Not logged in · Please run /login")))
        }
        // A turn that ended in an error: the memory, the engine by its name, the model's limits.
        let engines = [EngineKind.omlx, .ollama].map(\.name) + EndpointPreset.allCases.map(\.name)
        let errors = [TurnError.memoryAborted, TurnError.memoryExceeded, TurnError.connection, TurnError.timedOut, "The model server answered with an error"]
            + ([502, 400] as [Int]).compactMap { TurnError.describe("API Error: \($0) {}", status: $0) }
        for engine in engines { said += errors.map { row("claude", ChatCall.stopped($0).on(engine)) } }
        said += [ChatTurn.Stop.maxTokens, .refusal, .error("Prompt is too long")].map { row("claude", .stopped(ChatRunState.ending($0).1 ?? "")) }
        // A limit says which one and when it is over.
        let limits = [("You've hit your session limit · resets 3pm (Europe/Ljubljana)", "Session limit until 3pm"),
                      ("You’ve reached your weekly limit · resets Dec 24 at 10am (Europe/Ljubljana)", "Weekly limit until Dec 24, 10am")]
        check(limits.allSatisfy { row("claude", .stopped($0.0)) == $0.1 }, "A limit is said without the words before it and the time zone: \(limits.map { row("claude", .stopped($0.0)) })")
        said.append(limits[0].1)
        // A program that was not started: what kept it.
        said += [("OpenCode", OpenCodeRules.unreadable.title), ("OpenCode", OpenCodeRules.shellUnreadable.title), ("Codex", Fence.problem(.open, harness: "codex", folder: shop).title),
                 ("Codex", Fence.problem(.firstStart(""), harness: "codex", folder: shop).title), ("Goose", "Goose can’t open this conversation"), ("Pi", "Your shell didn’t start the chat"),
                 ("Pi", "Chat view can’t follow it")].map { SidebarWords.refused($0.1, $0.0) }
        // Run Later's tasks.
        said += [1, 2, 128].map { "Later, " + LaterClock.ordinal($0) } + ["Later, next"]

        let all = Set(said).map { (words: $0, width: width($0)) }.sorted { $0.width > $1.width }
        let time = 12 + (["59 min", "23 h", "365 d"].map(width).max() ?? 0)
        let cut = all.filter { $0.width > room }, alone = all.filter { $0.width > room - time }
        print("SECOND LINES room \(wide), \(narrow) in the narrowest window, time \(time): " + all.map { "\($0.words) \(Int($0.width.rounded(.up)))" }.joined(separator: " | "))
        check(all.count > 30 && said.contains("oMLX error (502)") && said.contains("oMLX refused (400)") && cut.isEmpty, "Whatever the app says itself in a second line is whole in a sidebar as wide as it is at first: \(cut.map(\.words))")
        check(!alone.contains { words in ["Same", "Edits", "Later", "Waiting", "Has"].contains { words.words.hasPrefix($0) } },
              "and what a chat that may be stuck or a task for later says is whole beside a time too: \(alone.map(\.words))")

        // The time gives way where the words are whole without it, and stays beside those that are cut either way.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func shown(_ words: String) -> [String] {
            let line = NSWindow(contentRect: NSRect(x: 0, y: 0, width: room, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
            line.isReleasedWhenClosed = false
            line.contentView = NSHostingView(rootView: SidebarAsk(words: words, since: Date(timeIntervalSinceNow: -59 * 60 - 10)).font(SidebarText.small(.medium)).frame(width: room))
            line.contentView?.layoutSubtreeIfNeeded()
            defer { line.close() }
            return elements(line).map(\.text).filter { !$0.isEmpty }
        }
        let command = "Run swift test --filter SidebarCalls --parallel --configuration debug?"
        let seen = [StuckWords.line(StuckFinding(kind: .failing, count: 5, name: "Bash", subject: "s")), limits[0].1, command].map(shown)
        check(seen == [["Same error 5×", "59 min"], [limits[0].1], [command, "59 min"]], "The time gives way first: \(seen)")
    }

    /// What the sidebar says of the chats that need the person: the words of a row, since when, the bell over the list and
    /// where it goes, the harness's name, the signs, and where New Chat begins one.
    static func sidebarCalls(_ temp: URL) async throws {
        // A permission is put as the question it is. A question, a stop and what may be stuck keep their own words.
        let shop = "/Users/you/Sites/coffee-store"
        let asked = [("approve Bash: npm install", "Run npm install?"), ("Run npm install", "Run npm install?"), ("approve shell: ls -la", "Run ls -la?"),
                     ("approve Edit: \(shop)/src/cart.ts", "Edit src/cart.ts?"), ("approve Write: /etc/hosts", "Write /etc/hosts?"),
                     ("approve WebFetch: https://example.com", "Fetch example.com?"),
                     ("approve Bash: cd \(shop) && npm test", "Run npm test?"), ("approve Bash: cd /tmp && ls", "Run cd /tmp && ls?"),
                     ("approve Edit: \(shop)/src/components/checkout/CartLine.tsx", "Edit CartLine.tsx?"),
                     ("approve Write: /etc/nginx/sites-enabled/shop.conf", "Write /etc/nginx/sites-enabled/shop.conf?"), ("approve mcp__notes__add: a: b", "Approve mcp__notes__add: a: b"),
                     ("approve Edit", "Approve Edit"), ("approve Bash: a very long comma…", "Run a very long comma…"), ("Start on the plan", "Start on the plan?")]
        let said = asked.map { SidebarWords.question($0.0, in: shop) }
        check(said == asked.map(\.1), "A permission reads as a question, with a file by its place in the project: \(said)")
        func chat(_ title: String, _ headline: String, _ text: String = "", stopped: Bool = false) -> OpenChat {
            OpenChat.still(folder: shop, model: large, phase: .running, title: title, attention: true, call: ChatCall(headline: headline, text: text, stopped: stopped))
        }
        check(SidebarWords.ask(chat("a", "Claude Code asks for permission", "approve Bash: npm test")) == "Run npm test?"
              && SidebarWords.ask(chat("b", "Claude Code has a question", "Which port")) == "Which port"
              && SidebarWords.ask(chat("c", "Claude Code asks for permission")) == "Asks for permission"
              && SidebarWords.ask(chat("d", "Claude Code stopped", "approve of nothing", stopped: true)) == "Approve of nothing",
              "Only a permission is turned into a question")
        // A command at the start of a line is as it is typed.
        let unanswered = OpenChat.still(folder: shop, model: large, phase: .running, title: "e", attention: true, call: ChatCall(headline: "npm test gave no answer", stopped: true, command: true))
        check(SidebarWords.ask(unanswered) == "npm test gave no answer" && SidebarWords.words(unanswered) == "npm test gave no answer" && SidebarWords.ask(chat("f", "one more try", stopped: true)) == "One more try",
              "A command keeps its small letter: \(SidebarWords.ask(unanswered))")

        try await sidebarSecondLines(temp)
        try await sidebarFoot(temp)

        // For how long: nothing in the first minute.
        check([0, 59, 60, 3_599, 3_600, 86_399, 86_400, 200_000].map { SidebarAge.words($0) } == [nil, nil, "1 min", "59 min", "1 h", "23 h", "1 d", "2 d"],
              "How long a chat has waited is said from the first minute on")

        // Since when. A chat that is looked at and left again still waits for the same thing.
        let terminals = OpenChats()
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        let began = Date(timeIntervalSince1970: 1_000), clock = Shared(began)
        terminals.waits.now = { clock.get() }
        let first = OpenChat.still(folder: shop, model: large, phase: .running, title: "First", activity: .waiting(ChatCall(text: "approve Edit")))
        let quiet = OpenChat.still(folder: shop, model: large, phase: .running, title: "Quiet")
        for chat in [first, quiet] { terminals.add(chat) }
        check(await until { terminals.waits.since == [first.id: began] }, "A chat that waits is noted with the time, one that does not is not")
        let later = began + 60
        clock.set(later)
        func turns() async { for _ in 0 ..< 20 { await Task.yield() } }
        first.attention = true
        first.call = ChatCall(headline: "Claude Code asks for permission", text: "approve Edit")
        await turns()
        first.attention = false
        first.call = nil
        await turns()
        check(terminals.waits.since[first.id] == began, "Marked and seen, it has waited since it asked")
        quiet.attention = true
        quiet.call = ChatCall.done.said(of: "Claude Code")
        await turns()
        check(terminals.waits.since.count == 1, "A turn that finished unseen waits for nobody")
        quiet.call = ChatStop.call(code: 1, harness: "Claude Code")
        check(await until { terminals.waits.since[quiet.id] == later }, "One that stopped is noted as it stops")
        quiet.attention = false
        quiet.call = nil
        check(await until { terminals.waits.since[quiet.id] == nil }, "And gone once it needs nobody")
        terminals.close(first)
        check(await until { terminals.waits.since.isEmpty }, "So is one that is closed")

        // The bell: how many need the person, and a click goes round them, past one that finished unseen.
        let dir = temp.appendingPathComponent("sidebar-calls"), sites = dir.appendingPathComponent("Sites"), store = Store(dir.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.setChatPlace(.terminal)
        func at(_ name: String) -> String { sites.appendingPathComponent(name).path }
        for (i, name) in ["alpha", "bravo", "charlie"].enumerated() {
            try fm.createDirectory(atPath: at(name), withIntermediateDirectories: true)
            try store.record(at(name), time: 100 - i, limit: 50)
        }
        let worktree = sites.appendingPathComponent("alpha-worktrees/feature")
        try fakeWorktree(worktree, of: sites.appendingPathComponent("alpha"), branch: "feature")
        try store.record(worktree.path, time: 95, limit: 50)
        try store.assign(at("bravo"), harness: "codex")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var commands: [[String]] = []
        let state = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        state.catalog = result
        state.quit = {}
        state.reload()
        await state.settled()
        state.terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        func open(_ folder: String, _ title: String, _ tool: String = "claude", _ call: ChatCall? = nil) -> OpenChat {
            let chat = OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: title, attention: call != nil, call: call)
            state.terminals.add(chat)
            return chat
        }
        let waits = open(at("charlie"), "Waits", "claude", ChatCall(headline: "Claude Code asks for permission", text: "approve Edit"))
        let done = open(at("bravo"), "Done", "codex", ChatCall.done.said(of: "Codex"))
        let stuck = open(at("bravo"), "Stuck", "claude", ChatCall(headline: "Claude Code may be stuck", stuck: true))
        let failed = open(at("alpha"), "Failed", "pi", ChatStop.call(code: 1, harness: "Pi"))
        let calm = open(at("alpha"), "Calm"), branch = open(worktree.path, "In a worktree")
        check(state.calling.map(\.id) == [waits.id, stuck.id, failed.id] && SidebarBell.words(3) == "3 chats need you" && SidebarBell.words(1) == "1 chat needs you",
              "The bell counts what waits, stopped or may be stuck, and not a turn that finished unseen")
        check(await until { state.callers == 3 }, "And says the same number")
        let least = SidebarRoom.sidebar.least, ideal = SidebarRoom.sidebar.ideal
        check(SidebarTools.shown(0, width: least) == .newChat && SidebarTools.shown(3, width: ideal) == .both && SidebarTools.shown(12, width: ideal) == .both
              && SidebarTools.shown(3, width: least) == .bell && SidebarTools.shown(12, width: 235) == .bell && SidebarTools.shown(12, width: nil) == .both,
              "Over a sidebar as wide as it begins there is room for the bell and New Chat, over the narrowest for the bell, and in the window's bar for both")
        state.show(calm)
        var visited: [OpenChat.ID?] = []
        for _ in 0 ..< 4 {
            state.answerBell()
            visited.append(state.terminals.shownID)
        }
        check(visited == [failed.id, stuck.id, waits.id, failed.id] && state.terminals.takeFocusRequest(),
              "Its click goes round them in the sidebar's order and gives each the keyboard")
        check(SidebarMood.needsYou(done) && !SidebarMood.of(done).calls, "Next Chat Needing You has the finished one as well, as before")
        state.show(calm)
        state.search = "Calm"
        state.answerBell()
        check(state.search.isEmpty && state.terminals.shownID == failed.id, "A search that hides them all is cleared")

        // The harness's name: where it isn't the project's own.
        let groups = Dictionary(uniqueKeysWithValues: state.sidebar.map { ($0.project.name, $0) })
        check(!state.namesHarness(calm, in: groups["alpha"]!) && state.namesHarness(failed, in: groups["alpha"]!) && !state.namesHarness(done, in: groups["bravo"]!)
              && state.namesHarness(stuck, in: groups["bravo"]!) && !state.namesHarness(branch, in: groups["alpha"]!),
              "A row names the harness only when its project uses another one, a worktree's by its repository's")
        let stray = SidebarGroup(project: Project(path: at("alpha")), unlisted: true, chats: [calm], shown: [calm], folded: false)
        check(state.namesHarness(calm, in: stray), "And always in a folder that is not listed, which has no page to say it")

        // New Chat: where the person is, and the other projects in its menu.
        state.show(branch)
        check(state.newChatCommand == .newChat && state.newChatPlace?.path == worktree.path && Set(state.newChatPlaces.map(\.name)) == ["alpha", "bravo", "charlie"],
              "From a chat in a worktree a new one begins there; its menu has the projects, and no worktree's folder: \(state.newChatPlaces.map(\.name))")
        let bravo = state.projects.first { $0.path == at("bravo") }!
        state.select(bravo)
        check(state.newChatPlace?.path == at("bravo") && Set(state.newChatPlaces.map(\.name)) == ["alpha", "charlie"], "From a project's page it begins in that project")
        let alpha = state.projects.first { $0.path == at("alpha") }!
        state.select(alpha)
        state.pickModel(large)
        await state.settled()
        state.select(bravo)
        state.newChat(in: alpha)
        await state.settled()
        check(state.path == at("alpha") && state.terminals.shown == nil && state.drafts.focus == at("alpha"), "A project chosen there shows its page, to write on")
        state.launch("new")
        await state.settled()
        check(commands.last?.contains(at("alpha")) == true, "and gets the chat")
        for chat in state.terminals.chats { state.terminals.close(chat) }

        let loose = OpenChat.still(folder: LooseChats.folder, model: large, phase: .running, title: "Plan a tasting night")
        state.terminals.add(loose)
        state.show(loose)
        check(state.newChatPlace == nil && state.newChatCommand == .looseChat && !state.newChatPlaces.contains { LooseChats.is($0.path) },
              "From a chat without a project the next one has none either, and their folder is not among the projects")
        state.terminals.close(loose)
        let bare = PickerState(store: Store(dir.appendingPathComponent("bare")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        check(bare.newChatPlace == nil && bare.newChatCommand == (bare.enabled(.looseChat) ? .looseChat : .openFolder), "Before there is anything, it begins a chat without a project or asks for a folder")

        // A sign only where something goes on, and each state's sign has a shape of its own.
        func dots(_ mood: SidebarMood) -> Set<Int> {
            let size = 40, renderer = ImageRenderer(content: SidebarSign(mood: mood).font(.system(size: 24)).frame(width: 40, height: 40))
            guard let image = renderer.cgImage, let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return Set((0 ..< size * size).filter { data[$0 * 4 + 3] > 127 })
        }
        let loud: [SidebarMood] = [.starting, .held, .done, .stuck, .waiting, .stopped], shapes = loud.map(dots)
        check([SidebarMood.running, .ended, .dormant].allSatisfy { dots($0).isEmpty } && !shapes.contains { $0.isEmpty }, "A chat with nothing going on has no sign, and every other one has: \([SidebarMood.running, .ended, .dormant].map { dots($0).count }), \(shapes.map(\.count))")
        check(shapes.indices.allSatisfy { a in shapes.indices.allSatisfy { b in a == b || shapes[a].symmetricDifference(shapes[b]).count > 25 } },
              "Without their colours the signs still differ")
        // 3:1 on a light sidebar and on a dark one, and 4.5:1 for the words, on the row that is chosen too.
        func contrast(_ colour: Color, _ white: CGFloat, dark: Bool) -> Double {
            var found = 0.0
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                let c = NSColor(colour).usingColorSpace(.sRGB)!
                func line(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
                let a = 0.2126 * line(c.redComponent) + 0.7152 * line(c.greenComponent) + 0.0722 * line(c.blueComponent), b = line(white)
                found = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            }
            return found
        }
        let signs = [SidebarTone.green, SidebarTone.orange, SidebarTone.red, SidebarTone.blue, SidebarTone.grey]
        check(signs.allSatisfy { contrast($0, 0.94, dark: false) >= 3 && contrast($0, 0.145, dark: true) >= 3 }, "Every sign has 3:1 on the sidebar")
        check([SidebarMood.waiting, .stopped].allSatisfy { mood in
            let plain = SidebarTone.text(mood), chosen = SidebarTone.text(mood, chosen: true)
            return contrast(plain, 0.94, dark: false) >= 4.5 && contrast(plain, 0.145, dark: true) >= 4.5
                && contrast(chosen, 0.856, dark: false) >= 4.5 && contrast(chosen, 0.256, dark: true) >= 4.5
        }, "And the words 4.5:1, on the row that is chosen too")
    }
}
