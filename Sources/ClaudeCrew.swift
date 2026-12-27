import Foundation

/// The agents a turn waits for once its own reply is over: Claude Code's subagents and workflows, and Codex's subagents,
/// work on in the background, and the turn ends when they have.
struct ChatCrew: Equatable, Sendable {
    var working = 0
    /// Set to work and not begun yet: a workflow runs only so many at once.
    var waiting = 0
    var done = 0, failed = 0
    /// The main conversation's own turn runs and waits for them, as Codex's `wait` does: it takes nothing meanwhile.
    var awaited = false
    /// The person stopped the turn, and what it set to work is being ended.
    var stopping = false

    /// "5 agents at work, 2 done", "1 agent at work, 9 waiting, 3 done".
    var words: String {
        if stopping { return "Stopping" }
        var parts: [String] = []
        for (count, what) in [(working, "at work"), (waiting, "waiting"), (done, "done"), (failed, "failed")] where count > 0 {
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
            if !task.workflow, end != .done { over.done -= 1; if end == .failed { over.failed += 1 } }
            return task.call.map { [Ended(call: $0, end: end, says: task.workflow || end == .stopped ? nil : raw["summary"]?.string)] } ?? []
        }
        let now = Set((raw["tasks"]?.array ?? []).compactMap { entry -> String? in
            guard let id = entry["task_id"]?.string, let kind = entry["task_type"]?.string, Self.kinds.contains(kind), entry["ambient"]?.bool != true else { return nil }
            tasks[id, default: Task()].workflow = kind == "local_workflow"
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
            if let call = task.call { ended.append(Ended(call: call, end: end, says: task.workflow || end == .stopped ? nil : task.says)) }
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
    }
    private static func end(_ raw: ClaudeStreamJSON) -> End? {
        switch raw["status"]?.string ?? raw["patch"]?["status"]?.string {
        case "completed": .done
        case "failed": .failed
        case "stopped", "killed": .stopped
        default: nil
        }
    }
}
