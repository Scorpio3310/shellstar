import Foundation
import Synchronization

// Splash serves one model for as long as its server runs: another model is another start. So the app runs the server of the model
// that a chat uses. It starts it, waits while it loads, stops it for the next one, and has it end with the app. It goes by what Splash
// writes down itself (docs/server.md there, "Serve record"): for each port a lock that the server holds, which names its process and its
// model, and a record of how its start goes. A server that the app did not start is used as it is, and never stopped.

/// Splash as it is installed here, and how the app runs it.
struct SplashSite: Sendable {
    /// Its program, with the words that go before any command of it. Nil where there is none.
    var program: [String]?
    /// Where its parts lie, `install/suggested-models.tsv` among them.
    var root: URL?
    /// Its own Python, which runs them.
    var python: String? {
        root.flatMap { root in ["python/bin/python3", ".venv/bin/python"].map { root.appendingPathComponent($0).path }.first(where: fm.isExecutableFile(atPath:)) }
    }
    /// Where each of its servers has its lock and its record.
    var runtime: URL
    /// Its links to the models it has installed: they change with them.
    var models: URL
    /// The app's own folder, for the note of the server that the app started and what was listed last.
    var folder: URL
    var log: URL
    /// A whole command line for a program and its words. In the app the account's shell stands before it, which knows where the person keeps
    /// Hugging Face's files.
    var command: @Sendable ([String]) -> [String] = { $0 }
    var environment = env
    /// Nowhere: for an engine that is asked only what Splash can say.
    static let none: SplashSite = {
        let nowhere = URL(fileURLWithPath: "/dev/null/splash", isDirectory: true)
        return SplashSite(program: nil, root: nil, runtime: nowhere, models: nowhere, folder: nowhere, log: nowhere)
    }()
    /// The process whose end is the server's end too: the app, or a harness in the Terminal app, which the helper becomes.
    var owner = getpid()

    /// Whether this is the app's helper, which runs in the person's shell already.
    static let helps = CommandLine.arguments.dropFirst().first.map { ["--run", "--snapshot", "--away", "--went"].contains($0) } ?? false

    /// Where the `splash` program is: `SHELLSTAR_SPLASH`, the `PATH`, the usual places, then inside Splash's app, which has its parts without a
    /// program of that name.
    static func program(_ values: [String: String] = env) -> [String]? {
        func file(_ path: String) -> Bool {
            var directory: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &directory) && !directory.boolValue && fm.isExecutableFile(atPath: path)
        }
        func parts(_ root: String) -> [String]? {
            let words = [root + "/python/bin/python3", "-s", "-u", root + "/install/launcher.py"]
            return file(words[0]) && fm.fileExists(atPath: words[3]) ? words : nil
        }
        if let named = values["SHELLSTAR_SPLASH"], named.hasPrefix("/") { return file(named) ? [named] : parts(named) }
        let path = (values["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return (path + ["/opt/homebrew/bin", "/usr/local/bin"]).map { ($0 as NSString).appendingPathComponent("splash") }.first(where: file).map { [$0] }
            ?? ["", home].lazy.compactMap { parts($0 + "/Applications/Splash.app/Contents/Resources/splash") }.first
    }
    /// The folder of its parts: where the program lies, or the one that Homebrew's small script names.
    static func root(of program: [String]) -> URL? {
        func whole(_ url: URL) -> Bool { fm.fileExists(atPath: url.appendingPathComponent("install/launcher.py").path) }
        if program.count > 1, let launcher = program.last { return URL(fileURLWithPath: launcher).deletingLastPathComponent().deletingLastPathComponent() }
        guard let first = program.first else { return nil }
        let file = URL(fileURLWithPath: first).resolvingSymlinksInPath(), beside = file.deletingLastPathComponent()
        if whole(beside) { return beside }
        guard let handle = FileHandle(forReadingAtPath: file.path), let data = try? handle.read(upToCount: 4096),
              let named = String(decoding: data, as: UTF8.self).firstMatch(of: /"?(\/[^"\n]+)\/install\/launcher\.py/) else { return nil }
        // Its first path is that of its Python: the last one before the launcher's name counts.
        let url = URL(fileURLWithPath: String(named.1.split(separator: "\"").last ?? named.1), isDirectory: true)
        return whole(url) ? url : nil
    }
    static func make(_ folder: URL, values: [String: String] = env) -> SplashSite {
        // `SHELLSTAR_SPLASH_HOME` stands for the home folder in what Splash keeps there, for the checks.
        let its = values["SHELLSTAR_SPLASH_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL
        let program = program(values), root = program.flatMap(root), support = its.appendingPathComponent("Library/Application Support/Splash", isDirectory: true)
        // One that was built from its source keeps both in its own folder.
        let built = root.flatMap { fm.fileExists(atPath: $0.appendingPathComponent("release.json").path) ? nil : $0 }
        let data = values["SPLASH_DATA_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
        var site = SplashSite(program: program, root: root,
                              runtime: built?.appendingPathComponent("build/runtime", isDirectory: true) ?? support.appendingPathComponent("runtime", isDirectory: true),
                              models: data?.appendingPathComponent("models", isDirectory: true) ?? built?.appendingPathComponent("install/models", isDirectory: true)
                                  ?? support.appendingPathComponent("models", isDirectory: true),
                              folder: folder, log: homeURL.appendingPathComponent("Library/Logs/\(appName)/splash.log"))
        if !helps {
            let shell = ChatShell.account
            site.command = { [shell.path] + shell.arguments($0) }
            site.environment = ChatEnvironment.make(values, version: version)
            site.environment["SHELLSTAR_EMBEDDED"] = nil
        }
        return site
    }

    private static let known = Mutex<[String: (at: ContinuousClock.Instant, site: SplashSite)]>([:])
    /// The same, looked for again only after a few seconds: the window asks with each drawing.
    static func found(_ folder: URL) -> SplashSite {
        let now = ContinuousClock.now
        if let last = known.withLock({ $0[folder.path] }), last.at.duration(to: now) < .seconds(5) { return last.site }
        let site = make(folder)
        known.withLock { $0[folder.path] = (now, site) }
        return site
    }

    /// The words of its program, whole.
    func words(_ words: [String]) -> [String]? {
        guard let program else { return nil }
        // A key that the person's shell sets for their own servers would be asked for by this one as well.
        return command(["/usr/bin/env", "-u", "SPLASH_API_KEY", "SPLASH_APP_PID=\(owner)"] + program + words)
    }
}

/// Why a server of Splash's could not start or stay, as its record says it.
struct SplashFailure: Equatable, Sendable {
    /// "memory_budget", "host_memory", "device", "model", "install", "port", "stopped" and the like.
    var kind = ""
    var message = ""
    /// What bounded it, and the numbers, where it lacked memory.
    var bound = ""
    var needs: Int?
    var budget: Int?
    /// The longest context window that there is memory for, where the one that was asked for is too long.
    var fits: Int?

    /// It lacked memory that another program holds, or that this Mac has not got.
    var memory: Bool { ["memory_budget", "host_memory", "command_memory"].contains(kind) }
    /// The command by which the draft comes that a model from a folder needs and that isn't on this Mac.
    var draft: String? { message.firstMatch(of: /hf download ([A-Za-z0-9._-]+\/[A-Za-z0-9._-]+)/).map { String($0.1) } }

    func words(_ model: String, log: URL) -> String {
        // Splash's own words are for its command line, and may be long.
        let said = printable(message) ? String(message.prefix(300)) : "", end = said.isEmpty || said.hasSuffix(".") ? "" : "."
        switch kind {
        case "memory_budget" where bound == "device_memory" && needs != nil && budget != nil:
            return "\(model) needs \(Catalog.bytes(needs!)) of memory, and this Mac can give it \(Catalog.bytes(budget!)). Choose a smaller model."
        case "memory_budget", "host_memory", "command_memory": return "There isn’t enough free memory for \(model) now."
        case "context_budget": return fits.map { "There is memory for a context window of \(Catalog.size(($0 >> 10) << 10)) at the most for \(model) now." } ?? "There isn’t enough memory for the context window that you chose for \(model)."
        case "port": return "Splash could not listen at its port. Try again."
        case "upgrade": return "Splash is being updated. Try again once that is done."
        case "device": return "Splash can’t run on this Mac: \(said)\(end)"
        case "model", "install", "configuration":
            if draft != nil { return "Splash writes \(model) with a small second model, its draft, which isn’t on this Mac. Get a Model… in the model’s panel has it." }
            return "Splash can’t run \(model): \(said)\(end)"
        default: return (said.isEmpty ? "Splash stopped as it started \(model)." : "Splash could not start \(model): \(said)\(end)") + " Its log is \(shortened(log.path))."
        }
    }
}

/// A server of Splash's that runs now.
struct SplashServer: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case starting, loading, warming, ready, recovering
        /// The app has it stop: it answers nobody any more, while its engine takes a moment to go and its record still says "ready".
        case ending
        /// It has said why it ends, and is about to.
        case failed(SplashFailure)
        /// It loads its model, or warms it up.
        var comes: Bool { [.starting, .loading, .warming].contains(self) }
    }
    var pid: pid_t
    var port: Int
    var host = "127.0.0.1"
    var model: String
    var phase = Phase.starting
    /// When it began.
    var since: Date?
    /// The app started it, for itself: it may stop it.
    var own = false
    /// The app or its helper started it, as their note says.
    var noted = false
    /// It has its port's lock. A start that has none yet is the person's shell, or Python on its way, and only the note knows of it.
    var locked = true

    /// Whether this is a model's name as Hugging Face has them, with a GGUF's variant: no word of it can be read as an option.
    static func named(_ id: String) -> Bool { id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*\/[A-Za-z0-9._-]+(:[A-Za-z0-9._-]+)?/) != nil }
    /// Its address, as this Mac's programs reach it. Nil for one that listens elsewhere alone, as at a socket file.
    var base: URL? {
        guard ["127.0.0.1", "localhost", "0.0.0.0"].contains(host) else { return nil }
        return URL(string: "http://127.0.0.1:\(port)")
    }

    // MARK: Which run

    private struct Lock: Decodable { let pid: pid_t; let model: String; let port: Int; let host: String? }
    private struct Record: Decodable {
        struct Failure: Decodable { let kind: String; let message: String?; let bound: String?; let required_bytes, budget_bytes, plan_context_tokens: Int? }
        let pid: pid_t
        let phase: String
        let failure: Failure?
    }
    /// How a server's start goes, or how it ended, by its record. Nil where that is another's, from before it.
    static func phase(_ port: Int, of pid: pid_t, in runtime: URL) -> Phase? {
        guard let data = try? Data(contentsOf: runtime.appendingPathComponent("serve-\(port).json")), let record = try? JSONDecoder().decode(Record.self, from: data), record.pid == pid
        else { return nil }
        switch record.phase {
        case "starting": return .starting
        case "loading": return .loading
        case "warming": return .warming
        case "ready": return .ready
        case "recovering": return .recovering
        case "failed":
            let failure = record.failure
            return .failed(SplashFailure(kind: failure?.kind ?? "", message: failure?.message ?? "", bound: failure?.bound ?? "", needs: failure?.required_bytes, budget: failure?.budget_bytes,
                                         fits: failure?.plan_context_tokens.flatMap { $0 > 0 ? $0 : nil }))
        // A later version may write others. What it does then its answers say.
        default: return nil
        }
    }
    /// Whether somebody holds a lock file, as a server does for as long as it runs. A process that has ended leaves the file, and its number may
    /// be another program's by now.
    private static func held(_ file: URL) -> Bool {
        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_SH | LOCK_NB) != 0 else { flock(descriptor, LOCK_UN); return false }
        return errno == EWOULDBLOCK
    }
    /// The servers that run now, by their locks, and the start that the app's note names: the app's own first, then those that answer.
    static func running(_ site: SplashSite) -> [SplashServer] {
        let note = SplashNote.read(site.folder), leaving = leaving.withLock { $0 }
        func known(_ server: inout SplashServer, _ entry: ProcessEntry) {
            server.since = Date(timeIntervalSince1970: Double(entry.started) / 1_000_000)
            server.noted = note.map { $0.pid == entry.pid && $0.started == entry.started } ?? false
            server.own = server.noted && note?.mine(site.owner) == true
            // One that its chat in the Terminal app has left goes by itself, and answers nobody while it does.
            if leaving.contains(Self.run(entry)) || server.noted && note?.left == true && !server.phase.fails { server.phase = .ending }
        }
        var found: [SplashServer] = []
        for name in (try? fm.contentsOfDirectory(atPath: site.runtime.path)) ?? [] where name.hasPrefix("serve-") && name.hasSuffix(".lock") {
            let file = site.runtime.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file), let lock = try? JSONDecoder().decode(Lock.self, from: data), name == "serve-\(lock.port).lock",
                  (1 ... 65535).contains(lock.port), printable(lock.model), !lock.model.isEmpty,
                  let entry = ProcessTree.entry(lock.pid), !entry.zombie, held(file) else { continue }
            var server = SplashServer(pid: lock.pid, port: lock.port, host: lock.host ?? "127.0.0.1", model: lock.model)
            server.phase = phase(lock.port, of: lock.pid, in: site.runtime) ?? .starting
            known(&server, entry)
            found.append(server)
        }
        if let note, !found.contains(where: { $0.pid == note.pid }), let entry = ProcessTree.entry(note.pid), !entry.zombie, entry.started == note.started {
            var server = SplashServer(pid: note.pid, port: note.port, model: note.model, locked: false)
            // A record of its own from this run can only say why it ends.
            if let phase = phase(note.port, of: note.pid, in: site.runtime), phase.fails { server.phase = phase }
            known(&server, entry)
            found.append(server)
        }
        func rank(_ server: SplashServer) -> Int { server.own ? 0 : server.phase == .ready ? 1 : 2 }
        return found.sorted { (rank($0), $0.port) < (rank($1), $1.port) }
    }

    private static let last = Mutex<[String: (at: ContinuousClock.Instant, servers: [SplashServer])]>([:])
    /// The one that the app's chats use, looked for at most twice a second.
    static func current(_ site: SplashSite) -> SplashServer? {
        let now = ContinuousClock.now, key = site.runtime.path
        if let known = last.withLock({ $0[key] }), known.at.duration(to: now) < .milliseconds(500) { return known.servers.first }
        let servers = running(site)
        last.withLock { $0[key] = (now, servers) }
        return servers.first
    }
    /// The servers that the app is stopping now, each by its number and when it began.
    private static let leaving = Mutex<Set<String>>([])
    private static func run(_ entry: ProcessEntry) -> String { "\(entry.pid) \(entry.started)" }
    static func forget(_ site: SplashSite) { last.withLock { $0[site.runtime.path] = nil } }

    // MARK: Its port

    /// oMLX's is 8000, and Splash's own by itself.
    static let ports = 8001 ... 8099
    /// Whether nobody listens at a port of this Mac's.
    static func free(_ port: Int) -> Bool {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        func tried(_ act: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
            let descriptor = socket(AF_INET, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            defer { close(descriptor) }
            var on: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { act(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
        }
        // One that listens at every address leaves this one free to be taken beside it.
        return tried { bind($0, $1, $2) } && !tried { connect($0, $1, $2) }
    }
    /// Where the chats find Splash: at the server that runs, else at the port that the app's server had last. So a chat that runs on keeps its
    /// address from one model to the next.
    static func port(_ site: SplashSite) -> Int {
        if let server = current(site), server.base != nil { return server.port }
        return reserved(site) ?? ports.lowerBound
    }
    private static let kept = Mutex<[String: Int]>([:])
    /// The port for the next server of the app's: the last one's, else the first that is free. It stands from then on, as a chat's door may be made
    /// for it before the server is there. Nil where every one is taken.
    static func reserved(_ site: SplashSite, again: Bool = false) -> Int? {
        let key = site.folder.path
        if !again, let port = kept.withLock({ $0[key] }) { return port }
        let port = ([SplashNote.read(site.folder)?.port].compactMap { $0 }.filter(ports.contains) + ports).first(where: free)
        kept.withLock { $0[key] = port }
        return port
    }

    // MARK: Starting and stopping

    /// Starts Splash with a model, or waits for the server that has it already. Another model's server is stopped first where it is the app's.
    /// `.pending`: another model was asked for meanwhile, and this one is no longer waited for.
    static func bring(_ model: SplashModel, _ site: SplashSite, pause: Duration = .milliseconds(200)) async -> Outcome {
        guard site.program != nil else { return .failed("Splash is not installed.") }
        guard named(model.id) else { return .failed("Splash has no model called \(model.id).") }
        guard let gate = await SplashGate.enter(site.folder) else { return .pending }
        var open = Optional(gate)
        defer { open?.leave() }
        var servers = running(site)
        if let there = servers.first(where: { $0.model == model.id && $0.base != nil && $0.phase != .ending }), !there.phase.fails {
            open?.leave(); open = nil
            return await arrival(of: there, model.id, site, pause: pause)
        }
        if let other = servers.first(where: { !$0.own }) { return .failed(foreign(other)) }
        for old in servers where !(await stop(old, site)) { return .failed("Splash did not stop \(old.model). Try again.") }
        if Task.isCancelled { return .pending }
        servers = []
        guard let port = reserved(site).flatMap({ free($0) ? $0 : reserved(site, again: true) }) else { return .failed("Every port from \(ports.lowerBound) to \(ports.upperBound) is taken, and Splash needs one.") }
        guard let words = site.words(["serve", "--model", model.id] + (model.folder.map { ["--model-dir", $0] + (model.draft.map { ["--draft-model", $0] } ?? []) } ?? []) + (model.room.map { ["--max-memory", "\($0)G"] } ?? []) + (model.context.map { ["--max-context", String($0)] } ?? [])
                                     + ["--port", String(port), "--offline"]) else { return .failed("Splash is not installed.") }
        try? fm.createDirectory(at: site.log.deletingLastPathComponent(), withIntermediateDirectories: true)
        EngineRun.setAside(site.log)
        guard let pid = EngineRun.detach(words[0], Array(words.dropFirst()), environment: site.environment, log: site.log.path), let entry = ProcessTree.entry(pid)
        else { return .failed("Splash could not be started.") }
        collect(pid)
        SplashNote(pid: pid, started: entry.started, port: port, model: model.id, owner: site.owner, ownerStarted: ProcessTree.entry(site.owner)?.started ?? 0, room: model.room).write(site.folder)
        forget(site)
        // The next one that looks finds its lock, not only the note.
        let seen = ContinuousClock.now + .seconds(20)
        func locked() -> Bool { running(site).contains { $0.pid == pid && $0.locked } }
        while ContinuousClock.now < seen, !Task.isCancelled, ProcessTree.alive(entry), !locked() { try? await Task.sleep(for: pause) }
        // Another model was chosen before it got that far. It is over before the next one starts, which writes its own note over this one's.
        if Task.isCancelled, !locked() { _ = await end(entry, site, patience: .seconds(30)); return .pending }
        open?.leave(); open = nil
        return await arrival(of: SplashServer(pid: pid, port: port, model: model.id, own: true), model.id, site, pause: pause)
    }
    /// Takes note of the end of a server that this process started, so that nothing of it stays behind.
    static func collect(_ pid: pid_t) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        source.setEventHandler { source.cancel(); var status: Int32 = 0; waitpid(pid, &status, 0) }
        source.resume()
    }
    /// What a start comes to: ready, or why not. A model may take minutes to load.
    private static func arrival(of server: SplashServer, _ model: String, _ site: SplashSite, pause: Duration) async -> Outcome {
        let entry = ProcessTree.entry(server.pid)
        while true {
            switch phase(server.port, of: server.pid, in: site.runtime) {
            case .ready?, .recovering?: forget(site); return .done
            case .failed(let failure)?:
                SplashGate.say(failure, of: model, site.folder)
                return .failed(failure.words(model, log: site.log))
            default: break
            }
            guard let entry, ProcessTree.alive(entry) else {
                // It wrote its last word as it ended.
                if case .failed(let failure)? = phase(server.port, of: server.pid, in: site.runtime) {
                    SplashGate.say(failure, of: model, site.folder)
                    return .failed(failure.words(model, log: site.log))
                }
                // Another model took its place.
                if Task.isCancelled || running(site).contains(where: { $0.own && $0.model != model }) { return .pending }
                return .failed(SplashFailure().words(model, log: site.log))
            }
            if Task.isCancelled { return .pending }
            try? await Task.sleep(for: pause)
        }
    }
    /// Why another model can't take the place of a server that isn't whoever asks's. `helps`: the app's helper asks, for a chat in the Terminal app.
    static func foreign(_ server: SplashServer, helps: Bool = SplashSite.helps) -> String {
        if server.noted {
            return helps ? "Splash runs \(server.model) already, which \(appName) or another chat started. Splash has one model at a time: choose this one in \(appName), or end that chat first."
                : "Splash runs \(server.model) for a chat in the Terminal app. Splash has one model at a time: end that chat, then choose this one."
        }
        return "Splash runs \(server.model) already, and \(appName) didn’t start it. Splash has one model at a time: stop it where it was started, then choose this one."
    }
    /// Ends a server of the app's as Ctrl+C does, and waits until it is gone. It gets the time to finish that Splash asks for.
    static func stop(_ server: SplashServer, _ site: SplashSite, patience: Duration = .seconds(30)) async -> Bool {
        // Looked at again: its number may be another program's by now.
        guard let note = SplashNote.read(site.folder), note.pid == server.pid, note.mine(site.owner), let entry = ProcessTree.entry(server.pid), entry.started == note.started else {
            return ProcessTree.entry(server.pid) == nil
        }
        return await end(entry, site, patience: patience)
    }
    private static func end(_ entry: ProcessEntry, _ site: SplashSite, patience: Duration) async -> Bool {
        defer { forget(site) }
        guard entry.pid > 1, entry.group == entry.pid else { return false }
        // Asked once: a second Ctrl+C would stop its engine at once, whatever that has to write down.
        let first = leaving.withLock { $0.insert(run(entry)).inserted }
        forget(site)
        if first { killpg(entry.pid, SIGINT) }
        // Whoever asked may have given up meanwhile: the server ends all the same, and the next one waits for that.
        return await Task.detached {
            defer { if first { leaving.withLock { _ = $0.remove(run(entry)) } } }
            func locked() -> Bool { running(site).contains { $0.pid == entry.pid && $0.locked } }
            let began = ContinuousClock.now, deadline = began + patience
            var early = first && !locked()
            while ContinuousClock.now < deadline {
                if !ProcessTree.alive(entry) { return true }
                // Without a lock it was still the person's shell, which may have kept the Ctrl+C to itself. What has come out of it since is asked
                // again, and what hasn't has nothing yet that could be lost.
                if early, began.duration(to: .now) > .seconds(1) {
                    if locked() { killpg(entry.pid, SIGINT); early = false } else { killpg(entry.pid, SIGKILL) }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if ProcessTree.alive(entry) { killpg(entry.pid, SIGKILL) }
            for _ in 0 ..< 20 where ProcessTree.alive(entry) { try? await Task.sleep(for: .milliseconds(100)) }
            return !ProcessTree.alive(entry)
        }.value
    }
    /// As the app starts: a server that its last run left, as after a crash, goes. Splash sees to that itself, unless it hung. One whose owner
    /// still runs, as a harness in the Terminal app, stays.
    static func sweep(_ site: SplashSite) async {
        guard let note = SplashNote.read(site.folder), note.owner != site.owner, note.mine(site.owner), let entry = ProcessTree.entry(note.pid), !entry.zombie, entry.started == note.started else { return }
        _ = await end(entry, site, patience: .seconds(30))
    }
}

extension SplashServer.Phase {
    var fails: Bool { if case .failed = self { true } else { false } }
}

/// The server that the app started last: its process, by its number and when it began, and whose it is. A number alone may be another
/// program's by the time it is looked at.
struct SplashNote: Codable, Equatable, Sendable {
    var pid: pid_t
    var started: Int64
    var port: Int
    var model: String
    var owner: pid_t
    var ownerStarted: Int64
    /// The memory that it may take, in GB. Nil: what it planned for itself, for the whole Mac.
    var room: Int?

    static let file = "splash-server.json"
    static func read(_ folder: URL) -> SplashNote? {
        (try? Data(contentsOf: folder.appendingPathComponent(file))).flatMap { try? JSONDecoder().decode(SplashNote.self, from: $0) }
    }
    func write(_ folder: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: folder.appendingPathComponent(Self.file), options: .atomic)
    }
    /// Whether whoever asks may stop it: who started it, and anybody once that one has gone.
    func mine(_ asks: pid_t) -> Bool { owner == asks || left }
    /// Whether the one who started it has gone.
    var left: Bool {
        guard let entry = ProcessTree.entry(owner), !entry.zombie else { return true }
        return entry.started != ownerStarted
    }
}

/// One start at a time, among the app and its helpers, and what the last one failed for.
struct SplashGate {
    private let descriptor: Int32
    private init(_ descriptor: Int32) { self.descriptor = descriptor }
    /// Waits for whoever starts or stops a server now. Nil once nobody waits for it any more.
    static func enter(_ folder: URL) async -> SplashGate? {
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.appendingPathComponent("splash-start.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        // Without the file nobody can wait for anybody. Splash's own lock keeps two servers from one port all the same.
        guard descriptor >= 0 else { return SplashGate(-1) }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, !Task.isCancelled else { close(descriptor); return nil }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return SplashGate(descriptor)
    }
    func leave() { if descriptor >= 0 { close(descriptor) } }

    private static let failures = Mutex<[String: (model: String, failure: SplashFailure)]>([:])
    static func say(_ failure: SplashFailure, of model: String, _ folder: URL) { failures.withLock { $0[folder.path] = (model, failure) } }
    /// Why the last start failed, once.
    static func failed(_ model: String, _ folder: URL) -> SplashFailure? {
        failures.withLock { failures in
            guard let last = failures[folder.path], last.model == model else { return nil }
            failures[folder.path] = nil
            return last.failure
        }
    }
}

/// The starts asked for in this process: who asks for the model that is on its way waits for it too, and another model takes its place.
actor SplashStarts {
    static let shared = SplashStarts()
    private var under: [String: (model: String, number: Int, task: Task<Outcome, Never>)] = [:]
    private var count = 0

    func bring(_ model: SplashModel, _ site: SplashSite) async -> Outcome {
        let key = site.runtime.path
        if let now = under[key], now.model == model.id { return await now.task.value }
        under[key]?.task.cancel()
        count += 1
        let number = count, task = Task { await SplashServer.bring(model, site) }
        under[key] = (model.id, number, task)
        let outcome = await task.value
        if under[key]?.number == number { under[key] = nil }
        return outcome
    }
    /// The model that is on its way.
    func coming(_ site: SplashSite) -> String? { under[site.runtime.path]?.model }
    /// Stops the app's own server.
    func stop(_ site: SplashSite) async -> Bool {
        under[site.runtime.path]?.task.cancel()
        guard let gate = await SplashGate.enter(site.folder) else { return false }
        defer { gate.leave() }
        for server in SplashServer.running(site) where server.own { if !(await SplashServer.stop(server, site)) { return false } }
        return true
    }
}
