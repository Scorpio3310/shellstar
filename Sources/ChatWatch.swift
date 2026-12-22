import CryptoKit
import Foundation

/// Keeps an eye on the engines that chats run on and on the Mac's memory while chats run in the window, also while
/// the window is closed and the app waits in the menu bar. A chat whose server has gone, or a Mac that has run out of
/// memory, says nothing by itself until the next prompt fails. This tells the person before they write one.
///
/// It runs only while a chat runs. Once a round it asks each engine that a running chat is on whether it answers,
/// unless the window has had an answer of its own from that engine in that time, which it takes instead: an open
/// window does not double the requests. Memory is not polled at all: macOS says when its pressure changes.
@MainActor
final class ChatWatch {
    /// What the watch tells the person about. Each has a notification of its own, under a name that never changes,
    /// so that a second word takes the place of the first and the word can be taken back.
    enum Trouble: Hashable, Sendable {
        /// An engine did not answer two rounds in a row: by the engine's identity (`Engine.identity`).
        case server(String)
        /// macOS says that memory is critical.
        case memory

        var id: UUID {
            switch self {
            case .server(let engine):
                // The same engine has the same name for its notification at every start.
                SHA256.hash(data: Data(("watch " + engine).utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            case .memory: UUID(uuidString: "5E11E57A-0000-4000-8000-000000000002")!
            }
        }
    }

    /// A round. Long enough that a request a minute or two costs nothing, short enough that a server that has
    /// gone is told within a minute.
    static let every: TimeInterval = 30
    /// A third of a round, so that macOS can wake the app together with others.
    static let leeway: TimeInterval = 10
    /// Rounds in a row without an answer before the person is told. One may be a server that is busy for a moment.
    static let patience = 2

    /// A request of the watch's own: whether an engine answers. See `Engine.health`.
    private let ask: @Sendable (any Engine) async -> Catalog.State
    /// How hard macOS is pressed for memory right now.
    private let level: @Sendable () -> MemoryPressure
    /// Whether macOS's own word about memory is listened for. The checks hand in their events themselves.
    private let listens: Bool

    /// The engines that running chats are on, one each. The window hands them in.
    var engines: @MainActor () -> [any Engine] = { [] }
    /// The window's newest answer from each engine it asked, by the engine's identity: when it came, and what it said.
    var heard: [String: (at: Date, state: Catalog.State)] = [:]
    /// Tells the person. False when nothing was said, because nobody is to be told just now: the next round
    /// tries again, as long as the trouble lasts.
    var tell: @MainActor (Trouble) async -> Bool = { _ in false }
    /// Takes back what was said about a trouble that is over.
    var untell: @MainActor (Trouble) -> Void = { _ in }

    private var timer: Timer?
    private var source: DispatchSourceMemoryPressure?
    private var checking = false
    /// Rounds in a row in which each engine did not answer, by its identity.
    private(set) var misses: [String: Int] = [:]
    /// What the last round found each engine to be, by its identity. Nothing before the first.
    private(set) var found: [String: Catalog.State] = [:] { didSet { if found != oldValue { changed(found) } } }
    /// Told of `found` whenever it changes, for the status bar under a chat on another engine than the window's.
    var changed: @MainActor ([String: Catalog.State]) -> Void = { _ in }
    /// How hard macOS was pressed for memory at its last word.
    private(set) var pressure = MemoryPressure.normal
    /// What the person has been told about, and still holds. Each is told once, until it is over.
    private(set) var told: Set<Trouble> = []
    /// Requests the watch sent itself, for the checks.
    private(set) var requests = 0
    var running: Bool { timer != nil }

    init(ask: @escaping @Sendable (any Engine) async -> Catalog.State, level: @escaping @Sendable () -> MemoryPressure, listens: Bool) {
        self.ask = ask
        self.level = level
        self.listens = listens
    }

    /// The window's answer from an engine, which a round takes while it is fresh.
    func hear(_ state: Catalog.State, from engine: String, at date: Date = Date()) { heard[engine] = (date, state) }

    /// What an engine said when it was asked between two rounds, after a chat's request went unanswered or after it was
    /// started. Nil before its answer is in: what the last round found does not hold any more.
    func find(_ state: Catalog.State?, of engine: String) { found[engine] = state }

    /// Starts or stops the watch: it runs while a chat does.
    func run(_ wanted: Bool) {
        if wanted, timer == nil {
            let timer = Timer(timeInterval: Self.every, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Task { await self.round() }
                }
            }
            timer.tolerance = Self.leeway
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            if listens { listen() }
            // A Mac that is short of memory already says so only at its next change. It is asked once now.
            let now = level()
            Task { await felt(now) }
        } else if !wanted, timer != nil {
            timer?.invalidate()
            timer = nil
            source?.cancel()
            source = nil
            misses = [:]
            found = [:]
            pressure = .normal
            // What was said was about chats that ran. With none left it no longer holds.
            for trouble in told { untell(trouble) }
            told = []
        }
    }
    /// The chats' engines changed. What was found and said of an engine that no running chat is on any more goes, and
    /// an engine that comes back later starts afresh.
    func follow(_ engines: Set<String>) {
        for id in Set(misses.keys).union(found.keys) where !engines.contains(id) {
            misses[id] = nil
            found[id] = nil
        }
        for case .server(let id) in told where !engines.contains(id) { clear(.server(id)) }
    }
    private func listen() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        // The event says which level macOS has reached. The kernel's own figure says the same, and is what the
        // status bar shows, so it is read here too.
        let level = level
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = level()
                Task { await self.felt(now) }
            }
        }
        source.resume()
        self.source = source
    }

    /// macOS says how hard it is pressed for memory. Critical while a chat runs is told once, until it is normal again.
    func felt(_ level: MemoryPressure) async {
        guard running else { return }
        pressure = level
        switch level {
        case .critical: await report(.memory)
        case .normal: clear(.memory)
        // Short of critical, macOS still makes room by itself.
        case .warning: break
        }
    }

    /// One round: whether each engine of the running chats answers, from the window's answer when it is fresh, else
    /// from a request of its own. Engines that have to be asked are asked at once, so that a slow one holds up none.
    func round(now: Date = Date()) async {
        guard running, !checking else { return }
        checking = true
        defer { checking = false }
        let watched = engines()
        follow(Set(watched.map(\.identity)))
        var states: [String: Catalog.State] = [:], asking: [any Engine] = []
        for engine in watched {
            if let heard = heard[engine.identity], now.timeIntervalSince(heard.at) < Self.every { states[engine.identity] = heard.state }
            else { asking.append(engine) }
        }
        requests += asking.count
        let ask = ask
        let answers = await withTaskGroup(of: (String, Catalog.State).self) { group in
            for engine in asking { group.addTask { (engine.identity, await ask(engine)) } }
            var answers: [String: Catalog.State] = [:]
            for await (id, state) in group { answers[id] = state }
            return answers
        }
        states.merge(answers) { $1 }
        // The last chat may have ended while the engines were asked, or the last chat on one of them.
        guard running else { return }
        let still = Set(engines().map(\.identity))
        for engine in watched where still.contains(engine.identity) {
            let id = engine.identity
            guard let state = states[id] else { continue }
            found[id] = state
            if Catalog.answered(state) {
                misses[id] = 0
                clear(.server(id))
            } else {
                misses[id, default: 0] += 1
                if misses[id, default: 0] >= Self.patience { await report(.server(id)) }
            }
        }
        // Memory that stays critical is told once there is somebody to tell.
        if pressure == .critical { await report(.memory) }
    }

    private func report(_ trouble: Trouble) async {
        guard !told.contains(trouble) else { return }
        // Marked before the word goes out, so that a round in the meantime does not say it twice.
        told.insert(trouble)
        if await !tell(trouble) {
            told.remove(trouble)
        } else if !told.contains(trouble) {
            // It was over before the word was out.
            untell(trouble)
        }
    }
    private func clear(_ trouble: Trouble) {
        guard told.remove(trouble) != nil else { return }
        untell(trouble)
    }
}

/// Names in a sentence: "a", "a and b", "a, b and c".
enum Phrase {
    static func list(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }
}
