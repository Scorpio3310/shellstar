import Foundation

/// An agent that a chat's model set to work, as its engine tells of it: who it is, what for, and how it gets on. The frame
/// in the column shows these and nothing else (`ChatCrewFrame`), and so does whatever else tells how many are at work.
struct ChatAgent: Equatable, Sendable, Identifiable {
    enum State: Equatable, Sendable {
        /// Set to work and not begun yet.
        case waiting
        case working
        case done, failed, stopped
        /// Its harness said that it began, and says no more of it: whether it still works is not known.
        case begun
        /// It worked when its program was last heard of, and nobody knows how it ended.
        case left
    }
    /// The harness's own id of it, or that of the call that started it.
    var id: String
    /// The call of the main conversation that its work belongs to: the one that started it, or the agent above it.
    var call: String
    /// The agent that started it, where that wasn't the main conversation.
    var by: String?
    /// What it was set to do, in the model's words.
    var task: String
    /// What the model called it, where its harness gives it a name.
    var name: String?
    var state: State
    /// What it does now, in the app's words: "Reading cart.ts".
    var step: String?
    /// Since when it waits for the model: it has asked, and nothing of the answer has come. The model may be busy with another request,
    /// read this one or write the answer: no engine says for whom it works.
    var waits: Date?
    var began: Date?
    var ended: Date?
    /// It waits for the person.
    var asks = false
    /// What it came back with, or why it failed.
    var says: String?
    /// The harness can stop it and leave the rest at work.
    var stops = false
    /// The person has stopped it, and it hasn't ended yet.
    var halts = false
    /// How many of its commands have failed or were refused in a row, up to the newest: it may look for ways round for long.
    var fails = 0
    /// A workflow's own agents, of which only the numbers are known.
    var many: ChatCrew?
    /// The harness's name for it in its own records, where that is another than `id`.
    var record: String?
    /// The call that started it itself, for one that another agent started.
    var start: String?
    /// Since when it does what it does now, as far as the chat has seen it.
    var since: Date?

    /// It is at work, or will be.
    var live: Bool { state == .waiting || state == .working }
}

/// The agents of a chat, one list, kept by what its engine says.
struct ChatAgents: Equatable, Sendable {
    private(set) var all: [ChatAgent] = []

    /// What an engine says of them. False where nothing is new.
    mutating func hear(_ event: ChatEvent, at now: Date = Date()) -> Bool {
        let before = self
        switch event {
        case .agent(let agent): take(agent, at: now)
        case .ended(let error): leave(error == nil ? .stopped : .left, at: now)
        case .cleared: all = []
        default: return false
        }
        return self != before
    }
    /// The newest word on an agent, in its place; a new one comes last.
    mutating func take(_ agent: ChatAgent, at now: Date = Date()) {
        var agent = agent
        let before = all.first { $0.id == agent.id }
        agent.since = agent.waits ?? (agent.step == nil ? nil : before?.step == agent.step ? before?.since ?? now : now)
        if let place = all.firstIndex(where: { $0.id == agent.id }) { all[place] = agent } else { all.append(agent) }
    }
    /// Their program has gone. What it ran ended with it, or, where it went by itself, may have.
    mutating func leave(_ state: ChatAgent.State, at now: Date = Date()) {
        for place in all.indices where all[place].live {
            all[place].state = state
            (all[place].step, all[place].waits, all[place].since) = (nil, nil, nil)
            all[place].asks = false
            all[place].ended = now
        }
    }
    func of(_ call: String) -> [ChatAgent] { all.filter { $0.call == call } }

    // MARK: From the calls

    /// The agents of some steps. An engine that tells of each has them in the list; of the others the calls that started
    /// them say what is known. `times`: when a call began and how long it took.
    static func of(_ steps: [ChatSteps.Step], told: ChatAgents, folder: String, times: (String) -> (began: Date?, took: TimeInterval?) = { _ in (nil, nil) }) -> [ChatAgent] {
        steps.flatMap { step -> [ChatAgent] in
            let known = told.of(step.id)
            guard known.isEmpty else {
                return known.map { agent in
                    var agent = agent
                    if agent.by == nil { agent.fails = max(agent.fails, fails(step.inner)) }
                    guard agent.step == nil, agent.waits == nil, agent.live, agent.by == nil else { return agent }
                    agent.step = step.inner.last.map { ChatAgentWords.step($0, folder: folder) }
                    return agent
                }
            }
            return [agent(step, folder: folder, times: times(step.id))]
        }
    }
    /// Every agent of a conversation, in the order they were set to work: those of the turns before too.
    @MainActor static func all(of conversation: ChatSessionController) -> [ChatAgent] {
        let told = conversation.agents
        return conversation.turns.flatMap { of($0, told: told, folder: conversation.folder) }
    }
    /// The agents that a turn has set to work, for what isn't in the column.
    static func of(_ turn: ChatTurn?, told: ChatAgents, folder: String) -> [ChatAgent] {
        guard let turn else { return [] }
        let calls = Set(turn.items.lazy.filter { $0.parent == nil && ChatAgentWords.starts($0) }.map(\.id))
        guard !calls.isEmpty else { return [] }
        return of(ChatSteps.of(turn.items.filter { calls.contains($0.id) || $0.parent.map(calls.contains) == true }), told: told, folder: folder)
    }
    private static func agent(_ step: ChatSteps.Step, folder: String, times: (began: Date?, took: TimeInterval?)) -> ChatAgent {
        let call = step.call
        let state: ChatAgent.State = switch call.status {
        case .pending: .waiting
        case .running, .runsOn: .working
        // Mistral Vibe's call is over as soon as the agent has begun.
        case .done: ChatAgentWords.onlyBegins(call) && call.output.isEmpty ? .begun : .done
        case .failed: call.denied ? .stopped : .failed
        case .cancelled: .stopped
        case .ranOn: .left
        }
        return ChatAgent(id: step.id, call: step.id, task: ChatAgentWords.task(call), name: ChatAgentWords.name(call), state: state,
                         step: state == .working ? step.inner.last.map { ChatAgentWords.step($0, folder: folder) } : nil,
                         began: times.began, ended: times.took.flatMap { took in times.began?.addingTimeInterval(took) },
                         says: ChatAgentWords.report(call.output), stops: call.status == .runsOn)
    }

    /// The commands at the end of an agent's steps that failed or were refused, with none between them that ran. One that runs is not counted yet.
    static func fails(_ calls: [ChatToolCall]) -> Int {
        calls.lazy.filter { $0.kind == .execute && ![.pending, .running].contains($0.status) }.reversed().prefix { $0.status == .failed }.count
    }

    // MARK: What the frame shows

    /// How many agents stand in the frame before the rest go under one line.
    static let limit = 5

    /// The agents in view: those that ask or failed always, then those at work, in the order they were started. A line for
    /// one alone would take the room of its row.
    static func shown(_ agents: [ChatAgent], limit: Int = limit) -> [ChatAgent] {
        guard agents.count > limit + 1 else { return agents }
        var ids = Set(agents.filter { $0.asks || $0.state == .failed }.map(\.id))
        for wanted in [agents.filter(\.live), agents] {
            for agent in wanted where ids.count < limit { ids.insert(agent.id) }
        }
        return agents.filter { ids.contains($0.id) }
    }
    /// How they are, a workflow's agents with its own.
    static func roll(_ agents: [ChatAgent]) -> ChatCrew {
        agents.reduce(into: ChatCrew()) { roll, agent in
            if let many = agent.many {
                let asks = agent.asks ? min(1, many.working) : 0
                roll.working += many.working - asks
                roll.asking += asks
                roll.waiting += many.waiting
                roll.done += many.done
                roll.failed += many.failed
                return
            }
            switch agent.state {
            case .waiting, .working: if agent.asks { roll.asking += 1 } else { roll.working += 1 }
            case .done: roll.done += 1
            case .failed: roll.failed += 1
            case .stopped, .begun, .left: break
            }
        }
    }
    /// From the first one's start to the last one's end. Nil while one works, and where a time isn't known.
    static func took(_ agents: [ChatAgent]) -> TimeInterval? {
        guard !agents.contains(where: \.live), let began = agents.compactMap(\.began).min(), let ended = agents.compactMap(\.ended).max(), ended >= began else { return nil }
        return ended.timeIntervalSince(began)
    }
}

/// What keeps the rows of a frame in their places while somebody is at it, with the pointer, the keyboard or VoiceOver: a row
/// that moved up as another agent ended would put its Stop under the pointer, and end the wrong one.
struct ChatCrewHold: Equatable, Sendable {
    /// The rows as they stood when somebody came, and those that could be stopped then.
    private(set) var rows: [String]?
    private(set) var ends: Set<String> = []

    var held: Bool { rows != nil }
    mutating func hold(_ shown: [ChatAgent]) {
        guard rows == nil else { return }
        rows = shown.map(\.id)
        ends = Set(shown.lazy.filter { $0.live && $0.stops }.map(\.id))
    }
    mutating func release() { (rows, ends) = (nil, []) }

    /// The agents in view. While they are held each keeps its place, also one that has ended, and what comes to them comes
    /// after them. `all`: the frame is opened to every one.
    func shown(_ agents: [ChatAgent], all: Bool) -> [ChatAgent] {
        let now = all ? agents : ChatAgents.shown(agents)
        guard let rows else { return now }
        var kept = rows.compactMap { id in agents.first { $0.id == id } }
        for agent in now where !rows.contains(agent.id) && (all || agent.asks || agent.state == .failed || kept.count < ChatAgents.limit) { kept.append(agent) }
        return kept
    }
    /// Whether a row had a Stop as somebody came, which it has no more: its place stays, and does nothing.
    func ended(_ agent: ChatAgent) -> Bool { ends.contains(agent.id) && !agent.live }
}

/// The words of the agents, in the frame, on its line and for VoiceOver.
enum ChatAgentWords {
    /// The line under the turn while only agents work. Their number and how each gets on is in the frame.
    static func waiting(_ crew: ChatCrew) -> String { crew.working + crew.waiting == 1 ? "Waiting for its agent" : "Waiting for its agents" }
    /// "2 agents at work, 1 done", "1 agent at work, 1 waiting for you".
    static func working(_ agents: [ChatAgent]) -> String {
        let roll = ChatAgents.roll(agents)
        let stopped = agents.count { $0.state == .stopped }
        if roll != ChatCrew() { return roll.words + (stopped > 0 ? ", \(stopped) stopped" : "") }
        // Every one was stopped, or left at work.
        if !agents.isEmpty, !agents.contains(where: { $0.live || $0.state == .begun }) { return over(agents).words }
        return count(agents.count) + (agents.contains { $0.state == .begun } ? " started" : " starting")
    }
    /// After Stop, until they have ended: "Stopping 2 agents".
    static func stopping(_ agents: [ChatAgent]) -> String { "Stopping " + count(max(1, agents.count(where: \.live))) }
    /// "3 agents done", "2 agents done, 1 stopped". What failed is said apart, in its colour.
    static func over(_ agents: [ChatAgent]) -> (words: String, failed: Int) {
        let roll = ChatAgents.roll(agents)
        let parts = [(roll.done, "done"), (agents.count { $0.state == .stopped }, "stopped"), (agents.count { $0.state == .begun }, "started"), (agents.count { $0.state == .left }, "still at work when the turn ended")]
            .filter { $0.0 > 0 }
        guard let first = parts.first else { return (count(max(roll.failed, 1)), roll.failed) }
        return (([count(first.0) + " " + first.1] + parts.dropFirst().map { "\($0.0) \($0.1)" }).joined(separator: ", "), roll.failed)
    }
    /// The agents that are not in view: "4 more: 3 at work, 1 done".
    static func more(_ agents: [ChatAgent]) -> String {
        let asking = agents.count { $0.live && $0.asks }, working = agents.count(where: \.live) - asking, done = agents.count { $0.state == .done }
        let said = [(working, "at work"), (asking, "waiting for you"), (done, "done")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return "\(agents.count) more" + (said.isEmpty ? "" : ": " + said.joined(separator: ", "))
    }
    static func count(_ number: Int) -> String { number == 1 ? "1 agent" : "\(number) agents" }

    /// An agent that has asked the model. From a minute on it says for how long, as a local model may take many: the time beside
    /// it is that of the whole work.
    static func waiting(since: Date, at now: Date?) -> String {
        guard let now, now.timeIntervalSince(since) >= 60 else { return "Waiting for the model" }
        return "Waiting for the model · " + ChatTimes.length((now.timeIntervalSince(since) / 60).rounded(.down) * 60)
    }
    /// The second line of an agent's row: what it does, or how it ended and with what. `now`: for a line that is drawn again as time
    /// goes by.
    static func under(_ agent: ChatAgent) -> String { under(agent, at: nil) }
    /// "its last 4 commands failed", of one that is still at it: from the third on. One that fails or is refused alone is every agent's.
    static func trouble(_ agent: ChatAgent) -> String? { agent.live && !agent.halts && agent.fails >= 3 ? "its last \(agent.fails) commands failed" : nil }
    static func under(_ agent: ChatAgent, at now: Date?) -> String {
        if agent.live, agent.halts { return agent.step.flatMap { $0.hasPrefix("Stopping") ? $0 : nil } ?? "Stopping" }
        if agent.asks { return "Waiting for you" }
        switch agent.state {
        case .waiting: return "Not begun yet"
        case .working: return agent.many.map(\.words) ?? agent.waits.map { waiting(since: $0, at: now) } ?? agent.step ?? "Starting"
        case .done: return agent.says.flatMap(first) ?? "Done"
        case .failed: return agent.says.map(reason).flatMap(first).map { "Failed: " + $0 } ?? "Failed"
        case .stopped: return "Stopped"
        case .begun: return "Started. How it gets on is not known here"
        case .left: return "Was still at work"
        }
    }
    /// Why it failed, in the words that an engine's answer has for people: `{"error":{"message":"…"}}`. Else as it was said.
    static func reason(_ says: String) -> String {
        guard let start = says.firstIndex(of: "{"), let end = says.lastIndex(of: "}"), start < end,
              let said = try? JSONSerialization.jsonObject(with: Data(says[start ... end].utf8)) as? [String: Any] else { return says }
        let error = said["error"] as? [String: Any]
        guard let words = error?["message"] as? String ?? said["error"] as? String ?? said["message"] as? String ?? said["detail"] as? String, words.contains(where: \.isLetter) else { return says }
        return words
    }
    /// A report's first words.
    static func first(_ says: String) -> String? {
        says.prefix(2_000).split(whereSeparator: \.isNewline).first { $0.contains(where: \.isLetter) }
            .map { ChatMarks.shown($0.trimmingCharacters(in: CharacterSet(charactersIn: " #*->")).replacing("**", with: "").replacing("`", with: "")) }
    }
    /// The row for VoiceOver. Of one at work it says since when: how long that is would be wrong a second later.
    static func spoken(_ agent: ChatAgent) -> String {
        var time: String?
        if let began = agent.began {
            if agent.live { time = "since " + began.formatted(date: .omitted, time: .shortened) } else if let ended = agent.ended { time = ChatTimes.length(ended.timeIntervalSince(began)) }
        }
        return [title(agent), agent.live && !agent.asks ? "at work" : nil, under(agent), trouble(agent), time].compactMap { $0 }.joined(separator: ", ")
    }

    /// The first line of an agent's row: what it was set to do, after the name the model gave it, by which several with the same
    /// beginning are told apart.
    static func title(_ agent: ChatAgent) -> String {
        let brief = brief(agent.task)
        guard let name = agent.name, !brief.lowercased().contains(name.lowercased()) else { return brief }
        return ChatMarks.shown(TerminalText.plain(name, limit: 60)) + ": " + brief
    }
    /// What an agent was set to do, short: the first sentence or line of a prompt that says it. Many begin with who the agent is ("You
    /// are a careful reviewer."), a greeting or a heading ("# Task"): these are passed over where something comes after them.
    static func brief(_ task: String) -> String {
        var first: String?
        for (place, sentence) in sentences(task.prefix(4_000)).prefix(12).enumerated() {
            first = first ?? sentence
            if place > 0, sentence.hasSuffix(":"), sentence.count < 24 { continue }
            if !aside(sentence) { return short(sentence) }
        }
        return first.map(short) ?? "An agent"
    }
    /// The sentences of a text, line by line, without the marks of its headings and lists. One ends with a space and no small letter after
    /// it: "e.g. the totals" goes on.
    private static func sentences(_ text: Substring) -> some Sequence<String> {
        text.split(whereSeparator: \.isNewline).lazy.flatMap { line -> [String] in
            var rest = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t#*->"))[...], found: [String] = []
            var place = rest.startIndex
            while let stop = rest[place...].firstIndex(where: { ".?!".contains($0) }) {
                let next = rest.index(after: stop)
                guard next < rest.endIndex else { break }
                if rest[next].isWhitespace, let more = rest[next...].first(where: { !$0.isWhitespace }), !more.isLowercase {
                    found.append(String(rest[..<next]))
                    rest = rest[next...].drop(while: \.isWhitespace)
                    place = rest.startIndex
                } else { place = next }
            }
            return (found + [String(rest)]).filter { $0.contains(where: \.isLetter) }
        }
    }
    /// A sentence that says who the agent is, greets it or heads a part, and not what it is to do.
    private static func aside(_ sentence: String) -> Bool {
        let words = sentence.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .:!*_`"))
        if ["you are ", "you're ", "you’re ", "act as ", "your role ", "i am ", "i'm ", "i’m "].contains(where: words.hasPrefix) { return true }
        return ["hi", "hello", "hey", "hi there", "hello there", "task", "your task", "the task", "goal", "your goal", "objective", "instructions", "context", "background", "role", "prompt", "overview", "assignment"].contains(words)
    }
    /// One sentence as a row has it: without the words that only lead to it, and its last mark but a question's.
    private static func short(_ sentence: String) -> String {
        var said = sentence
        for lead in ["Your task is to ", "Your job is to ", "Your goal is to ", "I want you to ", "I need you to ", "I would like you to ", "I'd like you to ", "Please "] where said.hasPrefix(lead) {
            said = String(said.dropFirst(lead.count))
            said = said.prefix(1).uppercased() + said.dropFirst()
            break
        }
        var words = TerminalText.plain(said, limit: 120)
        while words.last == "." || words.last == ":" { words.removeLast() }
        return ChatMarks.shown(words)
    }
    /// What a call that starts an agent sets it to do.
    static func task(_ call: ChatToolCall) -> String {
        let input = call.arguments
        for key in ["description", "task", "prompt", "message", "goal", "instructions"] {
            if let said = input?[key] as? String, said.contains(where: \.isLetter) { return said }
        }
        return call.title
    }
    /// The name that a call gives the agent it starts. Only Mistral Vibe's is one that people can read.
    static func name(_ call: ChatToolCall) -> String? {
        guard onlyBegins(call), let name = call.arguments?["name"] as? String, name.contains(where: \.isLetter) else { return nil }
        return name
    }
    /// A step of an agent's as it is under way: "Running npm test", "Reading cart.ts".
    static func step(_ call: ChatToolCall, folder: String) -> String {
        var now = call
        now.status = .running
        let title = ChatToolWords.title(now, folder: folder), verb = now.kind == .read && ChatMCPTool.words(now) == nil ? "Reading" : ChatToolWords.verb(now)
        return title.isEmpty ? verb : verb + " " + title
    }

    /// What a call gave back of its agent, as a person reads it: OpenCode puts the report into tags of its own. Nil for nothing.
    static func report(_ output: String) -> String? {
        var words = output[...]
        if let start = words.range(of: "<task_result>") { words = words[start.upperBound...] }
        if let end = words.range(of: "</task_result>") { words = words[..<end.lowerBound] }
        var said = words.trimmingCharacters(in: .whitespacesAndNewlines)
        // Its question was refused, as nobody would have heard it (`OpenCodeRules.refused`).
        if said.contains(OpenCodeRules.refused) { said = "OpenCode can’t pass its question on, so this was refused.\n\n" + said }
        return said.isEmpty ? nil : said
    }

    /// Whether an item is a call that starts an agent.
    static func starts(_ item: ChatItem) -> Bool { if case .tool(let call) = item.content { ChatToolWords.delegated(call) } else { false } }
    /// The harness's call is over once the agent has begun, and nothing says how it ends: Mistral Vibe's.
    static func onlyBegins(_ call: ChatToolCall) -> Bool { call.name == "agents.spawn" }
}
