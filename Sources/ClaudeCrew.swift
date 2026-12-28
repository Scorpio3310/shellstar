import Foundation

/// The agents a turn waits for once its own reply is over: Claude Code's subagents and workflows, and Codex's subagents,
/// work on in the background, and the turn ends when they have.
struct ChatCrew: Equatable, Sendable {
    var working = 0
    /// Set to work and not begun yet: a workflow runs only so many at once.
    var waiting = 0
    /// Of those at work the ones that stand still until the person has answered. Only the list of agents knows them.
    var asking = 0
    var done = 0, failed = 0
    /// The main conversation's own turn runs and waits for them, as Codex's `wait` does: it takes nothing meanwhile.
    var awaited = false
    /// The person stopped the turn, and what it set to work is being ended.
    var stopping = false

    /// "5 agents at work, 2 done", "1 agent at work, 9 waiting, 3 done".
    var words: String {
        if stopping { return "Stopping" }
        var parts: [String] = []
        for (count, what) in [(working, "at work"), (asking, "waiting for you"), (waiting, "waiting"), (done, "done"), (failed, "failed")] where count > 0 {
            parts.append((parts.isEmpty ? count == 1 ? "1 agent" : "\(count) agents" : "\(count)") + " " + what)
        }
        return parts.isEmpty ? "Starting its agents" : parts.joined(separator: ", ")
    }
}

/// What of Claude Code's works on in the background after a reply, as its stream says it: `background_tasks_changed` lists
/// all that is live, each time anew, and the `task_…` lines say of each which call began it, how far it is and how it
/// ended. Only what a turn waits for: subagents and workflows. A command in the background is most often a server.
struct ClaudeCrew: Sendable {
    enum End: Sendable { case done, failed, stopped }
    /// The work of a call that has ended, and what a subagent came back with.
    struct Ended: Sendable {
        var call: String
        var end: End
        var says: String?
    }
    private struct Task {
        /// The tool call that began it.
        var call: String?
        var end: End?
        var says: String?
        /// A workflow's agents, by their places in it. A subagent has none.
        var agents: [Int: Agent] = [:]
        var workflow = false
    }
    private struct Agent {
        enum State { case waiting, working, done, failed }
        var id: String?
        var state: State
    }
    /// What a workflow's script says it is for, in the `meta` it begins with: its description, or else its name.
    static func about(_ script: String) -> String? {
        guard let start = script.prefix(400).range(of: "meta")?.upperBound, let open = script[start...].firstIndex(of: "{") else { return nil }
        // The members of the outer object alone: its phases have titles and details of their own.
        var said: [String: String] = [:], depth = 0, quote: Character?, escaped = false, words = "", key = ""
        for character in script[open...].prefix(8_000) {
            if let ends = quote {
                if escaped { words.append(character); escaped = false }
                else if character == "\\" { escaped = true }
                else if character == ends { quote = nil; if depth == 1, !key.isEmpty { said[key] = words; key = ""; words = "" } }
                else { words.append(character) }
                continue
            }
            switch character {
            case "'", "\"", "`": quote = character; words = ""
            case "{", "[": depth += 1; words = ""
            case "}", "]": depth -= 1; words = ""
            case ":": if depth == 1 { key = words.trimmingCharacters(in: .whitespacesAndNewlines) }; words = ""
            case ",": key = ""; words = ""
            default: words.append(character)
            }
            if depth == 0 { break }
        }
        return ["description", "name"].lazy.compactMap { said[$0] }.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// All that Claude Code has told of, by its id: what is no longer live is let go of as it leaves the list.
    private var tasks: [String: Task] = [:]
    private var live: Set<String> = []
    /// Those that have ended since the turn began.
    private var over = ChatCrew()
    /// Those that left the list before Claude Code said how they ended, as versions before 2.1.284 do.
    private var unsaid: [String: Task] = [:]
    /// The same for the chat's list, by Claude Code's names, also those that a reply waits for in the foreground; and those of
    /// which something is new.
    private(set) var agents: [String: ChatAgent] = [:]
    private var fresh: [String] = []

    /// Claude Code says "Running" before what a command is for, which mostly begins with a verb of its own: "Running Run the tests". Then that
    /// says it alone. A command as it was written stays: "Running npm test".
    static func step(_ words: String) -> String {
        let rest = words.dropFirst("Running ".count)
        return words.hasPrefix("Running ") && rest.first?.isUppercase == true ? String(rest) : words
    }
    static let lines: Set<String> = ["background_tasks_changed", "task_started", "task_progress", "task_updated", "task_notification"]
    static let kinds: Set<String> = ["local_agent", "local_workflow"]

    var isEmpty: Bool { live.isEmpty }
    /// A turn begins: what ended before it is not of it.
    mutating func begin() { over = ChatCrew(); unsaid = [:] }
    /// What works on now, by Claude Code's names.
    var all: [String] { live.sorted() }
    /// None of them is waited for any longer.
    mutating func forget() {
        for id in live { tasks[id] = nil }
        live = []
        for id in agents.keys.sorted() where agents[id]?.live == true { change(id) { ($0.state, $0.step, $0.waits, $0.ended) = (.stopped, nil, nil, Date()) } }
    }

    /// The agents of which something is new since this was asked last, in the order it came.
    mutating func news() -> [ChatAgent] {
        defer { fresh = [] }
        return fresh.compactMap { agents[$0] }
    }
    private mutating func change(_ id: String, _ change: (inout ChatAgent) -> Void) {
        guard var agent = agents[id] else { return }
        change(&agent)
        guard agent != agents[id] else { return }
        agents[id] = agent
        if !fresh.contains(id) { fresh.append(id) }
    }
    /// Which of them wait for the person: those named, by themselves or by one of a workflow's agents, and those whose call it is.
    mutating func asking(_ names: Set<String>, calls: Set<String>) {
        for (id, agent) in agents where agent.live {
            let asks = names.contains(id) || calls.contains(agent.call) || tasks[id]?.agents.values.contains { $0.id.map(names.contains) == true } == true
            if asks != agent.asks { change(id) { $0.asks = asks } }
        }
    }
    /// A step of an agent's has begun, and is over: with the last of those that ran it asks the model again. `call`: the one that began the
    /// agent.
    mutating func runs(_ step: String, of call: String) {
        guard let id = agents.first(where: { $0.value.live && $0.value.call == call })?.key else { return }
        open[id, default: []].insert(step)
        change(id) { $0.waits = nil }
    }
    mutating func ran(_ step: String, of call: String, at now: Date = Date()) {
        guard let id = agents.first(where: { $0.value.live && $0.value.call == call })?.key, open[id]?.remove(step) != nil, open[id]?.isEmpty == true else { return }
        change(id) { ($0.step, $0.waits) = (nil, now) }
    }
    private var open: [String: Set<String>] = [:]

    /// The call that began an agent has its result, and the agent isn't one that works on in the background: it has ended.
    mutating func answered(_ call: String, failed: Bool, says: String?) {
        for (id, agent) in agents where agent.live && agent.call == call && !live.contains(id) {
            change(id) { ($0.state, $0.says, $0.step, $0.waits, $0.asks, $0.ended) = (failed ? .failed : .done, says, nil, nil, false, Date()) }
        }
    }

    /// How the agents are, those that have ended in this turn among them.
    var roll: ChatCrew {
        live.reduce(into: over) { roll, id in
            guard let task = tasks[id] else { return }
            if task.workflow { Self.count(task, in: &roll) } else { roll.working += 1 }
        }
    }
    private static func count(_ task: Task, in roll: inout ChatCrew) {
        for agent in task.agents.values {
            switch agent.state {
            case .waiting: roll.waiting += 1
            case .working: roll.working += 1
            case .done: roll.done += 1
            case .failed: roll.failed += 1
            }
        }
    }

    /// Whether what the call began works on.
    func works(_ call: String) -> Bool { task(of: call) != nil }
    /// Claude Code's name for what the call began, while it works on.
    func task(of call: String) -> String? { live.first { tasks[$0]?.call == call } }
    /// Claude Code's name for an agent that is at work, by that name or by the call that began it: also for one that the reply waits for.
    func atWork(_ id: String) -> String? {
        if let task = task(of: id) { return task }
        return live.contains(id) || agents[id]?.live == true ? id : agents.first { $0.value.live && $0.value.call == id }?.key
    }
    /// The call that set the agent to work, itself or its workflow.
    func call(of agent: String) -> String? {
        if let task = tasks[agent] { return task.call }
        return tasks.values.first { $0.agents.values.contains { $0.id == agent } }?.call
    }

    /// Takes one of `lines`. Returns the calls whose work has ended with it.
    mutating func take(_ line: String, _ raw: ClaudeStreamJSON) -> [Ended] {
        guard line == "background_tasks_changed" else {
            guard let id = raw["task_id"]?.string else { return [] }
            guard let task = unsaid[id] else { tell(id, line, raw); return [] }
            guard let end = Self.end(raw) else { return [] }
            unsaid[id] = nil
            let words = task.workflow || end == .stopped ? nil : raw["summary"]?.string
            change(id) { ($0.state, $0.says) = (Self.state(end), words ?? $0.says) }
            if !task.workflow, end != .done { over.done -= 1; if end == .failed { over.failed += 1 } }
            return task.call.map { [Ended(call: $0, end: end, says: task.workflow || end == .stopped ? nil : raw["summary"]?.string)] } ?? []
        }
        let now = Set((raw["tasks"]?.array ?? []).compactMap { entry -> String? in
            guard let id = entry["task_id"]?.string, let kind = entry["task_type"]?.string, Self.kinds.contains(kind), entry["ambient"]?.bool != true else { return nil }
            tasks[id, default: Task()].workflow = kind == "local_workflow"
            if agents[id] == nil {
                let began = (entry["start_time"]?.double).map { Date(timeIntervalSince1970: $0 / 1_000) }
                agents[id] = ChatAgent(id: id, call: tasks[id]?.call ?? "", task: entry["description"]?.string ?? "", state: .working, began: began ?? Date(), stops: true)
                fresh.append(id)
            }
            return id
        })
        var ended: [Ended] = []
        for id in live.subtracting(now).sorted() {
            guard var task = tasks.removeValue(forKey: id) else { continue }
            let end = task.end ?? .done
            if task.end == nil { unsaid[id] = task }
            if task.workflow {
                // What a stopped workflow had not done never will be, and an agent that was stopped with it did not fail.
                task.agents = task.agents.filter { $0.value.state == .done || $0.value.state == .failed && end != .stopped }
                Self.count(task, in: &over)
            } else if end != .stopped {
                if end == .done { over.done += 1 } else { over.failed += 1 }
            }
            let words = task.workflow || end == .stopped ? nil : task.says
            if let call = task.call { ended.append(Ended(call: call, end: end, says: words)) }
            change(id) { ($0.state, $0.says, $0.step, $0.waits, $0.asks, $0.ended) = (Self.state(end), words, nil, nil, false, Date()) }
        }
        live = now
        return ended
    }

    private mutating func tell(_ id: String, _ line: String, _ raw: ClaudeStreamJSON) {
        // Also of what is not waited for, as a command: it is passed over, and nothing is kept of it.
        guard tasks[id] != nil || line == "task_started" && raw["task_type"]?.string.map(Self.kinds.contains) == true && raw["ambient"]?.bool != true else { return }
        var task = tasks[id] ?? Task()
        if let call = raw["tool_use_id"]?.string, !call.isEmpty { task.call = call }
        if line == "task_started" { task.workflow = raw["task_type"]?.string == "local_workflow" }
        for entry in raw["workflow_progress"]?.array ?? [] where entry["type"]?.string == "workflow_agent" {
            guard let place = entry["index"]?.int else { continue }
            let state: Agent.State = switch entry["state"]?.string ?? "" {
            case "done": .done
            case "error", "failed": .failed
            // One that waits for its turn is there as one that starts, and has not begun.
            default: entry["startedAt"] == nil ? .waiting : .working
            }
            task.agents[place] = Agent(id: entry["agentId"]?.string ?? task.agents[place]?.id, state: state)
        }
        if line == "task_notification", let says = raw["summary"]?.string, !says.isEmpty { task.says = says }
        task.end = Self.end(raw) ?? task.end
        tasks[id] = task
        if agents[id] == nil {
            agents[id] = ChatAgent(id: id, call: "", task: "", state: .working, began: Date(), stops: true)
            fresh.append(id)
        }
        let listed = live.contains(id)
        change(id) { agent in
            if let call = task.call { agent.call = call }
            // What it was set to do is with its start. Later lines describe its newest step.
            if line == "task_started", let words = raw["description"]?.string, !words.isEmpty { agent.task = words }
            // At first the model has its task.
            if line == "task_started", !task.workflow, agent.step == nil, agent.waits == nil { agent.waits = agent.began }
            if line == "task_progress", !task.workflow, let words = raw["description"]?.string, !words.isEmpty { (agent.step, agent.waits) = (Self.step(words), nil) }
            if task.workflow {
                var many = ChatCrew()
                Self.count(task, in: &many)
                agent.many = many
            }
            // One in the foreground isn't on the list of those that work on: its own line is the word on its end.
            if let end = task.end, !listed {
                (agent.state, agent.step, agent.waits, agent.asks, agent.ended) = (Self.state(end), nil, nil, false, Date())
                agent.says = end == .stopped || task.workflow ? nil : task.says ?? raw["patch"]?["error"]?.string
            }
        }
    }
    private static func state(_ end: End) -> ChatAgent.State { switch end { case .done: .done; case .failed: .failed; case .stopped: .stopped } }
    private static func end(_ raw: ClaudeStreamJSON) -> End? {
        switch raw["status"]?.string ?? raw["patch"]?["status"]?.string {
        case "completed": .done
        case "failed": .failed
        case "stopped", "killed": .stopped
        default: nil
        }
    }
}
