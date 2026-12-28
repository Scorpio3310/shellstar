import Foundation
import Observation

/// What one agent of a chat did and does, as a conversation of its own that only reads: its page draws it with the chat's own views
/// (`AgentsPage`). While it works it comes from where the harness says it: Claude Code, Codex and Copilot CLI tell the chat of every
/// step, and Mistral Vibe and OpenCode write it down, which is read once a second (`AgentRecords`). After a quit all five have it in
/// their records. Only the agent in view is read.
@MainActor @Observable
final class AgentWork {
    /// How far its record is.
    enum Record: Equatable {
        /// Not looked for yet.
        case unread
        case found
        /// The harness has written nothing down of it.
        case none
    }
    let agent: String
    /// It has no program and nothing is sent in it.
    let conversation: ChatSessionController
    private(set) var record = Record.unread

    @ObservationIgnored private let places: AgentRecords.Places
    @ObservationIgnored private var source: AgentRecords.Source?
    @ObservationIgnored private var stamp: String?
    /// How often a record is looked at while its agent works.
    static let look = Duration.seconds(1)

    init(_ agent: ChatAgent, of chat: ChatSessionController, places: AgentRecords.Places = .init()) {
        self.agent = agent.id
        self.places = places
        conversation = ChatSessionController(harness: chat.harness, folder: chat.folder, model: chat.model) { _ in throw ChatEngineError.notRunning }
    }

    // MARK: From the chat

    /// The harnesses that tell the chat all that an agent says and does. Of the others the chat has a single step at most, one that
    /// was asked about, and the rest is in the record.
    static let tells: Set<String> = ["claude", "codex", "copilot"]
    /// What the chat has heard of an agent's own words and steps. Nil where its harness doesn't say them, or where they are from before
    /// this run. What it asks isn't here: its card is in the chat, and only there it can be answered.
    static func said(_ agent: ChatAgent, in chat: ChatSessionController) -> ChatTranscript? {
        guard tells.contains(chat.harness) else { return nil }
        let session = ChatSession(harness: chat.harness, folder: chat.folder, model: chat.model, permission: chat.permission)
        if var work = chat.works[agent.id] {
            guard work.turns.contains(where: { !$0.items.isEmpty }) else { return nil }
            if !agent.live, work.openTurn != nil { work.apply(.turnEnded(stop(agent), usage: nil)) }
            return work
        }
        let start = agent.start ?? agent.call
        guard let turn = chat.turns.last(where: { $0.items.contains { $0.id == start } }) else { return nil }
        var calls: Set<String> = [start], items: [ChatItem] = []
        for item in turn.items {
            guard let parent = item.parent, calls.contains(parent) else { continue }
            switch item.content {
            case .user, .approval, .question: continue
            case .tool: calls.insert(item.id)
            default: break
            }
            items.append(ChatItem(id: item.id, content: item.content, parent: parent == start ? nil : parent))
        }
        guard !items.isEmpty else { return nil }
        return ChatTranscript(session: session, turn: ChatTurn(id: "agent:" + agent.id, items: items, stop: agent.live ? nil : stop(agent)))
    }
    /// All that an agent was told as it was started, where that is more than its row says.
    static func prompt(_ agent: ChatAgent, in chat: ChatSessionController) -> String? {
        let start = agent.start ?? agent.call
        var call: ChatToolCall?
        for turn in chat.turns.reversed() {
            guard let item = turn.items.first(where: { $0.id == start }) else { continue }
            if case .tool(let found) = item.content { call = found }
            break
        }
        let input = call?.arguments
        let said = ["prompt", "task", "message", "instructions", "goal", "description"].lazy.compactMap { input?[$0] as? String }.first { $0.contains(where: \.isLetter) } ?? agent.task
        let words = said.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || words == ChatAgentWords.brief(agent.task) ? nil : words
    }
    private static func stop(_ agent: ChatAgent) -> ChatTurn.Stop { agent.state == .stopped || agent.state == .left ? .cancelled : .endTurn }

    /// Shows what the chat has said of it. `times`: when each call of the chat began and how long it took.
    func show(_ said: ChatTranscript, times: ChatStepClock? = nil) {
        if let times { (conversation.meter.clock.began, conversation.meter.clock.took, conversation.meter.clock.printed) = (times.began, times.took, times.printed) }
        conversation.reads(said)
        if record != .found { record = .found }
    }

    // MARK: From the records

    /// Reads the agent's record, and goes on while it works, each time only where something came. `said`: whether the chat tells of the
    /// agent itself by now, which has more.
    func follow(_ agent: ChatAgent, in chat: ChatSessionController, said: @MainActor () -> Bool = { false }) async {
        guard AgentRecords.harnesses.contains(chat.harness), let session = chat.session else {
            if record == .unread { record = .none }
            return
        }
        // By another end the same agent is read anew: what was open in it is over now.
        stamp = nil
        let key = AgentRecords.Key(harness: chat.harness, session: session, folder: chat.folder, call: AgentRecords.Key.call(agent.start ?? agent.call, chat.harness),
                                   agent: agent.record ?? (["claude", "codex"].contains(chat.harness) && agent.id != agent.call ? agent.id : nil))
        // The last words of one that has just ended may come a moment after its end.
        var looks = agent.live ? Int.max : agent.ended.map { Date().timeIntervalSince($0) < 5 } == true ? 3 : 1
        while !Task.isCancelled, looks > 0, !said() {
            looks -= 1
            let places = places, known = source, before = stamp, lives = agent.live, folder = chat.folder
            let (found, now, read) = await VibeCrew.away { () -> (AgentRecords.Source?, String?, ChatTranscript?) in
                guard let source = known ?? AgentRecords.find(key, in: places) else { return (nil, nil, nil) }
                let stamp = AgentRecords.stamp(source)
                guard stamp != nil, stamp != before else { return (source, before, nil) }
                return (source, stamp, AgentRecords.read(source, folder: folder, lives: lives))
            }
            guard !Task.isCancelled, !said() else { return }
            (source, stamp) = (found, now)
            if let read { show(read) } else if record == .unread { record = .none }
            guard looks > 0 else { return }
            try? await Task.sleep(for: Self.look)
        }
    }
}

/// What the page of an agent says beside its work.
enum AgentPageWords {
    /// "At work for 28 s · agent 1 of 3", "Done in 1 min 12 s · agent 2 of 3", "Waiting for you · agent 3 of 3".
    static func line(_ agent: ChatAgent, place: Int, of count: Int, at now: Date) -> String {
        let time = agent.began.map { ChatTimes.length(max(1, (agent.live ? now : agent.ended ?? now).timeIntervalSince($0))) }
        let timed = agent.live || agent.ended != nil ? time : nil
        let state = switch agent.state {
        case .waiting: "Not begun yet"
        case .working: agent.halts ? "Stopping" : agent.asks ? "Waiting for you" : timed.map { "At work for " + $0 } ?? "At work"
        case .done: timed.map { "Done in " + $0 } ?? "Done"
        case .failed: timed.map { "Failed after " + $0 } ?? "Failed"
        case .stopped: timed.map { "Stopped after " + $0 } ?? "Stopped"
        case .begun: "Started"
        case .left: "Was still at work when the turn ended"
        }
        return state + (ChatAgentWords.trouble(agent).map { " · " + $0 } ?? "") + (count > 1 ? " · agent \(place) of \(count)" : "")
    }

    /// Said where a Stop beside an agent would be, of a harness that has a page for its agents and no way to end one.
    static func noStop(_ harness: String) -> String? { harness == "copilot" ? "Copilot CLI can’t stop one agent. Stop ends all of them with the turn." : nil }

    /// Which harnesses hand over what a command prints while it runs.
    static let prints: Set<String> = ["codex", "copilot", "opencode"]
    /// Why there is no more to see of an agent, in one sentence. Nil where nothing is missing.
    static func missing(_ agent: ChatAgent, harness: String, record: AgentWork.Record, runs: Bool) -> String? {
        let name = Harness.named(harness).name
        switch record {
        case .unread: return nil
        case .none:
            // That it waits is said over this, and is all there is to it.
            if agent.waits != nil { return nil }
            if agent.state == .begun { return "\(name) has said that this agent began, and nothing since." }
            return agent.live ? "\(name) has written nothing down of this agent yet." : "\(name) has kept nothing of what this agent did."
        case .found:
            return runs && agent.live && !prints.contains(harness) ? "\(name) hands over what a command prints once it has ended." : nil
        }
    }
}
