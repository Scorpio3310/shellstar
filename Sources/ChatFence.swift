import Foundation
import Synchronization

// Keep to This Folder for one chat (see Fence.swift): what a run was started with, whether macOS says that it holds, and
// what it was kept out of.

/// What one run of a kept chat is started with. An engine that starts its program again in the same run, as an ACP agent
/// does on another model, asks again: each start has a nonce of its own, and only the newest one's counts.
final class FenceRun: Sendable {
    let project: String, also: [String], harness: String
    /// The run's own name, which each of its refusals in macOS's log carries.
    let name = UUID().uuidString.lowercased()
    private let newest = Mutex<Fence.Ask?>(nil)
    private let began = Mutex<(@Sendable () -> Void)?>(nil)

    init(project: String, also: [String] = [], harness: String) {
        self.project = project
        self.also = also
        self.harness = harness
    }

    /// The word to the launcher for the next start.
    func ask() -> Fence.Ask {
        let ask = Fence.Ask(project: project, also: also, chat: name, nonce: UUID().uuidString.lowercased(), harness: harness)
        newest.withLock { $0 = ask }
        began.withLock { $0 }?()
        return ask
    }
    /// What the newest start was asked with.
    var asked: Fence.Ask? { newest.withLock { $0 } }
    /// Hears of each start, wherever the engine makes it.
    func onStart(_ hear: @escaping @Sendable () -> Void) { began.withLock { $0 = hear } }
}

/// A chat's run as the window knows it: whether it is kept to its folder, and whether that is proved.
@MainActor @Observable final class ChatFence {
    /// Nil for a run that is not kept.
    let run: FenceRun?
    /// Both proofs hold for the process that is the harness (`Fence.keeps`), as of the last look. That is the harness alone:
    /// the lock, and an answer that is not asked, need more (`PickerState.locked`, `PickerState.holds`).
    private(set) var held = false
    /// The chat's launcher, which the harness has to be below.
    @ObservationIgnored private let leader: @MainActor () -> pid_t?
    @ObservationIgnored private let keeps: @MainActor (Fence.Ask, pid_t) -> Bool
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private(set) var over = false
    /// The programs from before this run whose notice the person has put away (`PickerState.unkept`).
    var putAway: Set<NetStray.ID> = []
    /// The run is over, for what listens for its refusals.
    @ObservationIgnored var ended: () -> Void = {}

    init(_ run: FenceRun?, pause: Duration = .milliseconds(250), leader: @escaping @MainActor () -> pid_t?,
         keeps: @escaping @MainActor (Fence.Ask, pid_t) -> Bool = { Fence.keeps($0, leader: $1) }) {
        self.run = run
        self.leader = leader
        self.keeps = keeps
        self.pause = pause
        run?.onStart { [weak self] in Task { @MainActor in self?.watch() } }
        if run?.asked != nil { watch() }
    }

    var on: Bool { run != nil }

    /// Asks macOS now.
    @discardableResult func proves() -> Bool {
        let proved = if !over, let ask = run?.asked, let leader = leader() { keeps(ask, leader) } else { false }
        if held != proved { held = proved }
        return proved
    }
    /// Asks macOS now about all of the chat, before an answer that is not asked: what of it runs outside. Nil when not even the
    /// harness is proved. `chat`: its row, by which its programs are known (`ProcessKin`).
    func outside(_ chat: UUID) -> [NetStray]? {
        proves() ? NetStray.look([chat], folder: true, fenced: { NetworkBlock.sandboxed($0) })[chat] ?? [] : nil
    }
    /// Looks until the harness is there and kept. Its shell's startup files and omlx-cli come first, and take what they
    /// take; an update or a first start can take minutes.
    private func watch() {
        looking?.cancel()
        held = false
        looking = Task { [weak self, pause] in
            while !Task.isCancelled {
                guard let self, !self.over, !self.proves() else { return }
                try? await Task.sleep(for: pause)
            }
        }
    }
    /// The run is over: nothing is kept any more.
    func end() {
        guard !over else { return }
        over = true
        defer { ended() }
        looking?.cancel()
        looking = nil
        if held { held = false }
    }
}

/// What a chat's conversation asks of its fence. The app fills it in (`PickerState.keeping`); without it nothing is kept.
struct ChatKeeping {
    /// Whether the chat is kept to its folder: the run that goes on, else the next one.
    var on: @MainActor () -> Bool = { false }
    /// The last look at the run that goes on, for the lock: all of the chat is kept (`PickerState.locked`).
    var held: @MainActor () -> Bool = { false }
    /// How many programs of the chat still run outside the fence, from before it.
    var loose: @MainActor () -> Int = { 0 }
    /// A look now, before an answer that is not asked, and when a turn begins and ends: all of the chat is kept, not only its
    /// harness (`PickerState.holds`).
    var look: @MainActor () -> Bool = { false }
    /// Why the fence does not hold all of the chat, as of the last look, in words that follow a colon. Nil when it does, and
    /// while nothing is known yet.
    var why: @MainActor () -> String? = { nil }
    @discardableResult @MainActor func proves() -> Bool { look() }
    /// What the run was kept out of since this was last asked, for the line at a turn's end.
    var refused: @MainActor () -> [Fence.Refusal] = { [] }
    /// Why the fence kept a run from starting, once it has ended. Nil when it was not the fence.
    var stopped: @MainActor () -> ChatSetupProblem? = { nil }
}

/// macOS's log of what the fences refused, read by one program for the whole app, and only while a kept chat runs in the
/// Chat view, which has the line that says it. An account that may not read the log gets no line, and nothing else changes.
@MainActor final class FenceLog {
    /// Starts the program, hands each of its lines on, and returns what ends it. The checks hand in their own.
    typealias Reader = @MainActor (_ line: @escaping @Sendable (Data) -> Void) -> (@Sendable () -> Void)?
    private let read: Reader
    private var stop: (@Sendable () -> Void)?
    /// The runs that are listened for, by their names, with what each was refused and nobody has asked for yet.
    private var runs: [String: (harness: String, project: String, found: [Fence.Refusal])] = [:]
    /// The runs whose refused services are told of (`LocalServices`), and whom.
    private var services: [String: @MainActor (LocalServices.Kind, String) -> Void] = [:]

    init(read: @escaping Reader = FenceLog.stream) { self.read = read }

    func listen(for run: FenceRun) {
        runs[run.name] = (run.harness, Fence.real(run.project), [])
        start()
    }
    /// The same for the services that a chat with Block Internet finds shut, by its run's name.
    func listen(services name: String, _ heard: @escaping @MainActor (LocalServices.Kind, String) -> Void) {
        services[name] = heard
        start()
    }
    func leave(services name: String) {
        services[name] = nil
        rest()
    }
    private func start() {
        guard stop == nil else { return }
        stop = read { [weak self] line in Task { @MainActor in self?.take(line) } }
    }
    func leave(_ run: FenceRun) {
        runs[run.name] = nil
        rest()
    }
    private func rest() {
        guard runs.isEmpty, services.isEmpty else { return }
        stop?()
        stop = nil
    }
    /// What a run was refused since the last time, each place once.
    func refused(_ run: FenceRun) -> [Fence.Refusal] {
        defer { runs[run.name]?.found = [] }
        return runs[run.name]?.found ?? []
    }
    /// The most places kept for one turn: a search through the home folder is refused thousands of times.
    static let most = 50

    func take(_ line: Data) {
        guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let message = entry["eventMessage"] as? String else { return }
        for (name, heard) in services {
            guard let (kind, program) = LocalServices.refused(message, tag: name) else { continue }
            return heard(kind, program)
        }
        for (name, run) in runs where message.contains(name) {
            guard run.found.count < Self.most, let refusal = Fence.refusal(from: message, tag: Fence.tag(name), harness: run.harness, project: run.project),
                  !run.found.contains(refusal) else { return }
            runs[name]?.found.append(refusal)
            return
        }
    }

    /// `Fence.watch`, in a process of its own.
    static func stream(_ line: @escaping @Sendable (Data) -> Void) -> (@Sendable () -> Void)? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: Fence.watch[0])
        process.arguments = Array(Fence.watch.dropFirst())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let pid = process.processIdentifier
        Thread {
            var lines = ChatLines(limit: 1 << 20)
            while true {
                let data = output.fileHandleForReading.availableData
                if data.isEmpty { break }
                for case .line(let one) in lines.feed(data) { line(one) }
            }
            process.waitUntilExit()
        }.start()
        return { if process.isRunning { kill(pid, SIGTERM) } }
    }
}

/// The harness's own words in a chat that is kept, for its terminal (`ChatLaunch.moveWordsVariable`). Claude Code's sandbox is
/// turned off in the settings the app gives it with its hooks (`HookWiring.claude`).
enum FenceWiring {
    /// `words`: the harness's words so far, its mode and effort from the Chat view. `hooked`: it gets the app's hooks.
    /// `terminal`: it starts in its terminal, where it asks its own questions.
    static func words(_ tool: String, _ words: [String], folder: String, hooked: Bool, terminal: Bool = false) -> [String] {
        switch tool {
        // Without the hooks nobody else gives it settings.
        case "claude" where !hooked: return words + [#"--settings={"sandbox":{"enabled":false},"useAutoModeDuringPlan":false,"# + ProjectInstructions.claudeBridgeJSON + "}"]
        case "codex": return codex(words, folder: folder, terminal: terminal)
        default: return words
        }
    }

    /// Codex's own sandbox is off, as one can't run in another: as a setting, so that a sandbox in the folder's own words
    /// for Codex stands beside it rather than twice. That one wins then, and Codex can run no command, which is safe.
    ///
    /// Its question whether to trust the folder can't be answered in the fence, as the answer goes into Codex's own
    /// settings, which are shut: it would stay at the question. Where those settings know the folder it does not ask, nor
    /// after the person's yes to the app's own question (`CodexTrust`). Else it hears that the folder is not trusted, and
    /// loads nothing of the project's `.codex`.
    ///
    /// Its terminal (0.179) then still shows a page with **Open restricted**, which no setting takes away. But a folder in no
    /// project it does not ask about at all, unless it is told something of it: there it is told nothing. In the Chat view,
    /// where it asks nothing, its app-server would write the folder down as trusted, and may not.
    static func codex(_ words: [String], folder: String, terminal: Bool = false, record: ChatFolderTrust.Record = .init(), home: URL = CodexStore.root) -> [String] {
        var words = words
        if let index = words.firstIndex(of: "-s"), index + 1 < words.count { words.removeSubrange(index ... index + 1) }
        words += ["-c", #"sandbox_mode="danger-full-access""#]
        let places = ChatFolderTrust.spellings(folder), tops = Git.place(for: folder).map { ChatFolderTrust.spellings($0.top.path) } ?? []
        guard ChatFolderTrust.codexLevel(places + tops, file: home.appendingPathComponent("config.toml")) == nil, let place = places.last else { return words }
        let yes = CodexTrust.words(words, folder: folder, kept: true, terminal: terminal, record: record, home: home)
        if yes == nil, terminal, !inProject(places, home: home) { return words }
        // A folder it does not trust it asks about everything in, with a policy its terminal refuses to start in. And one
        // it trusts could have it ask nothing.
        if !words.contains("-a") { words += ["-c", #"approval_policy="on-request""#] }
        if let yes { return words + yes }
        return words + ["-c", "projects={\(Recipe.toml(place))={trust_level=\"untrusted\"}}"]
    }
    /// Whether Codex may take a folder for one in a project: with settings of its own for Codex, below a `.git`, or where the
    /// person's settings name other marks of a project's top.
    private static func inProject(_ places: [String], home: URL) -> Bool {
        func there(_ path: String) -> Bool { var info = stat(); return lstat(path, &info) == 0 || errno != ENOENT && errno != ENOTDIR }
        let settings = home.appendingPathComponent("config.toml")
        if there(settings.path), (try? String(contentsOf: settings, encoding: .utf8))?.contains("project_root_markers") ?? true { return true }
        return places.contains { place in
            var at = place == "/" ? "" : place
            if there(at + "/.codex") { return true }
            while !there(at + "/.git") {
                guard let cut = at.lastIndex(of: "/") else { return false }
                at = String(at[..<cut])
            }
            return true
        }
    }
}
