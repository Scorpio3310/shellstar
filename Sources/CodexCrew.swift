import Foundation

/// The subagents of a Codex chat. Each works in a thread of its own, which `codex app-server` tells of as it does of the
/// main one: the call that started it names the thread (`spawnAgent`, `receiverThreadIds`), and each of its turns says for
/// which of the person's messages it is (`rootTurnId`). A subagent starts others in the same way. All of them are known
/// here, also those the main conversation never hears of: Codex stops each by itself, and only that one.
struct CodexCrew: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// Its thread is there, and its first turn has not begun.
        case starting
        case working
        case done
        /// With Codex's words for it, where it has any.
        case failed(String?)
        case stopped

        var ended: Bool { self != .starting && self != .working }
    }
    struct Agent: Equatable, Sendable {
        let thread: String
        /// The call that started it, and the thread that made the call. Nil while Codex has only said that it works.
        var call: String?
        var parent: String?
        var task = ""
        /// Its turn that runs.
        var turn: String?
        /// The turn of the main conversation it works for.
        var root: String?
        var state = State.starting
        /// The last it said: its report, once it is done.
        var says: String?
        /// The model has closed it. It takes no more, and has nothing that runs.
        var closed = false
        /// What it does now, in the app's words, and when it was started and ended. Its items that run, and since when it waits for the
        /// model, with none of them running.
        var step: String?
        var open: Set<String> = []
        var waits: Date?
        var since: Date?
        var over: Date?
    }

    private var agents: [String: Agent] = [:]
    /// In the order they were started, so that a parent comes before its children.
    private var order: [String] = []
    /// Those that worked in the open turn.
    private var here: Set<String> = []

    func agent(_ thread: String) -> Agent? { agents[thread] }
    /// Those of these threads, in the order they were started.
    func agents(of threads: Set<String>) -> [Agent] { order.filter(threads.contains).compactMap { agents[$0] } }
    /// Those the call started.
    func started(by call: String) -> [Agent] { order.compactMap { agents[$0] }.filter { $0.call == call } }
    var working: [Agent] { order.compactMap { agents[$0] }.filter { !$0.state.ended } }
    /// Those of the open turn, how ever they are.
    var members: [Agent] { order.compactMap { here.contains($0) ? agents[$0] : nil } }
    /// An agent and all it started, and what those started.
    func below(_ thread: String) -> [Agent] {
        var found: Set<String> = [thread]
        for one in order { if let parent = agents[one]?.parent, found.contains(parent) { found.insert(one) } }
        return order.compactMap { found.contains($0) ? agents[$0] : nil }
    }
    /// The call of the main conversation that an agent's work belongs to: its own, or that of the agent above it.
    func call(of thread: String, in main: String?) -> String? {
        var next = agents[thread]
        for _ in 0 ... agents.count {
            guard let agent = next else { return nil }
            if agent.parent == main { return agent.call }
            next = agent.parent.flatMap { agents[$0] }
        }
        return nil
    }
    /// How they are, those that have ended in the open turn among them.
    var roll: ChatCrew {
        members.reduce(into: ChatCrew()) { roll, agent in
            switch agent.state {
            case .starting, .working: roll.working += 1
            case .done: roll.done += 1
            case .failed: roll.failed += 1
            case .stopped: break
            }
        }
    }

    /// A turn of the main conversation begins: what ended before it is not of it.
    mutating func begin() { here = Set(working.map(\.thread)) }

    /// A call has started agents, each in one of `threads`.
    mutating func started(_ threads: [String], by call: String, in parent: String, task: String, root: String?, at now: Date = Date()) {
        for thread in threads {
            // Its first turn may have been told of before the call that started it was over.
            var agent = known(thread)
            agent.call = call
            agent.parent = parent
            agent.task = task
            agent.root = agent.root ?? root ?? agents[parent]?.root
            agent.since = agent.since ?? now
            agents[thread] = agent
            here.insert(thread)
        }
    }
    /// A turn of an agent's begins, its first or one for what it was told since.
    mutating func began(_ turn: String, in thread: String, root: String?, at now: Date = Date()) {
        var agent = known(thread)
        agent.turn = turn
        agent.root = root ?? agent.root
        agent.state = .working
        agent.says = nil
        agent.closed = false
        (agent.step, agent.open, agent.waits) = (nil, [], now)
        // One that is told more after its end works anew.
        if agent.since == nil || agent.over != nil { agent.since = now }
        agent.over = nil
        agents[thread] = agent
        here.insert(thread)
    }
    mutating func said(_ words: String, in thread: String) {
        guard !words.isEmpty else { return }
        agents[thread]?.says = words
    }
    /// What an agent does now. False where that is no news.
    mutating func does(_ step: String, in thread: String) -> Bool {
        guard let agent = agents[thread], !agent.state.ended, agent.step != step else { return false }
        agents[thread]?.step = step
        agents[thread]?.waits = nil
        return true
    }
    /// An item of an agent's has begun, and is over: with the last of them it asks the model again. False where that is no news.
    mutating func runs(_ item: String, in thread: String) { agents[thread]?.open.insert(item) }
    mutating func ran(_ item: String, in thread: String, at now: Date = Date()) -> Bool {
        guard agents[thread]?.open.remove(item) != nil, let agent = agents[thread], !agent.state.ended, agent.open.isEmpty else { return false }
        agents[thread]?.step = nil
        agents[thread]?.waits = now
        return true
    }
    /// An agent's turn has ended. Returns the agent, unless it has gone on in another turn or had ended before.
    mutating func ended(_ turn: String?, in thread: String, as state: State, says: String? = nil, at now: Date = Date()) -> Agent? {
        guard var agent = agents[thread], !agent.state.ended, turn == nil || agent.turn == nil || agent.turn == turn else { return nil }
        agent.turn = nil
        agent.state = state
        (agent.step, agent.open, agent.waits) = (nil, [], nil)
        agent.over = now
        if let says, !says.isEmpty { agent.says = says }
        agents[thread] = agent
        return agent
    }
    mutating func closed(_ thread: String) { agents[thread]?.closed = true }

    private mutating func known(_ thread: String) -> Agent {
        if let agent = agents[thread] { return agent }
        order.append(thread)
        return Agent(thread: thread)
    }

    /// How an agent is by what its parent was told of it (`agentsStates`), and what it said. Nil while it works.
    static func state(_ told: CodexAppServer.JSON) -> (State, String?)? {
        let words = told["message"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        switch told["status"]?.string {
        case "completed": return (.done, words)
        case "errored": return (.failed(words), nil)
        case "interrupted", "shutdown", "notFound": return (.stopped, nil)
        default: return nil
        }
    }
}
