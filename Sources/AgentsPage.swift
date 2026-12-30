import SwiftUI
import Observation

// The agents of a chat, on a page of their own in the pane beside it: one at a time, with its task, its words, its steps as the chat has
// them, what it does now and its report. It opens by a click on an agent's row in the chat's frame (`ChatCrewFrame`), and by the
// capsule in the bar once the chat has agents. Nothing is written to an agent here: only its Stop is, where the harness has one.

/// Which agent each chat's page shows.
@MainActor @Observable final class AgentDesk {
    /// By the agent's id in the chat's list. Without one the page shows the newest turn's: the first that works, or the first.
    var chosen: [UUID: String] = [:]

    /// Whether a chat has a page for its agents: its harness says or writes down what each does, and there is one.
    static func has(_ chat: OpenChat?) -> Bool {
        guard let conversation = chat?.conversation, conversation.hasAgents else { return false }
        return AgentRecords.harnesses.contains(conversation.harness)
    }

    /// The agents that one turn set to work, and the one of them in view.
    static func look(_ conversation: ChatSessionController, chosen: String?) -> (group: [ChatAgent], agent: ChatAgent)? {
        let told = conversation.agents, folder = conversation.folder
        var newest: [ChatAgent]?
        for turn in conversation.turns.reversed() {
            let group = ChatAgents.of(turn, told: told, folder: folder)
            guard !group.isEmpty else { continue }
            if let agent = group.first(where: { $0.id == chosen }) { return (group, agent) }
            newest = newest ?? group
            if chosen == nil { break }
        }
        return newest.map { group in (group, group.first(where: \.live) ?? group[0]) }
    }
}

/// How a row of the frame opens an agent's page, and which one is in view. Nil where there is no pane, as in a picture of a chat.
struct AgentLinks {
    var shown: String?
    var open: @MainActor (ChatAgent) -> Void
}
extension EnvironmentValues {
    @Entry var agentLinks: AgentLinks? = nil
}

struct AgentsPage: View {
    let state: PickerState
    let chat: OpenChat

    var body: some View {
        if let conversation = chat.conversation, let (group, agent) = AgentDesk.look(conversation, chosen: state.agentDesk.chosen[chat.id]) {
            let place = group.firstIndex { $0.id == agent.id } ?? 0
            AgentPage(state: state, chat: chat, chatted: conversation, agent: agent, place: place, count: group.count) { state.agentDesk.chosen[chat.id] = group[place + $0].id }
                .id(agent.id)
        } else {
            Text("This chat has no agents.").foregroundStyle(ChatInk.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One agent. What it said and did is a conversation of its own (`AgentWork`), drawn with the chat's own rows, so that words and steps
/// look and behave as they do there.
private struct AgentPage: View {
    let state: PickerState
    let chat: OpenChat
    /// The chat's conversation, which the agent belongs to.
    let chatted: ChatSessionController
    let agent: ChatAgent
    let place: Int, count: Int
    let go: (Int) -> Void
    @State private var work: AgentWork
    @State private var scroll: ChatScroll
    @State private var placed = false

    init(state: PickerState, chat: OpenChat, chatted: ChatSessionController, agent: ChatAgent, place: Int, count: Int, go: @escaping (Int) -> Void) {
        (self.state, self.chat, self.chatted, self.agent, self.place, self.count, self.go) = (state, chat, chatted, agent, place, count, go)
        let work = AgentWork(agent, of: chatted)
        _work = State(initialValue: work)
        _scroll = State(initialValue: ChatScroll(rows: work.conversation.rows))
    }

    /// What the reading of the record goes by: it begins anew when one of these changes.
    private struct Reading: Equatable { var said: Bool, state: ChatAgent.State, record: String?, session: String? }

    var body: some View {
        let said = AgentWork.said(agent, in: chatted)
        VStack(spacing: 0) {
            head
            Rectangle().fill(ChatColumn.line).frame(height: 1).padding(.horizontal, ChatColumn.margin).accessibilityHidden(true)
            column
        }
        .background(ChatColumn.page)
        .environment(\.chatType, state.chatType)
        .task(id: state.reading == .own) { if state.reading == .own { await state.watchingThemes() } }
        .onChange(of: said, initial: true) { _, said in if let said { work.show(said, times: chatted.meter.clock) } }
        .task(id: Reading(said: said != nil, state: agent.state, record: agent.record, session: chatted.session)) {
            guard said == nil else { return }
            await work.follow(agent, in: chatted) { AgentWork.said(agent, in: chatted) != nil }
        }
    }

    // MARK: Its head

    private var head: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ChatAgentWords.title(agent)).font(.title3.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .help(ChatAgentWords.title(agent))
                    .accessibilityAddTraits(.isHeader)
                if agent.live, agent.began != nil { TimelineView(.periodic(from: agent.began ?? .now, by: 1)) { line(at: $0.date) } } else { line(at: .now) }
                if agent.live, !agent.stops, let words = AgentPageWords.noStop(chatted.harness) { Text(words).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                // Its place stays, and empty, once the agent has ended: nothing slides under the pointer, and a late click hits nothing.
                if agent.stops {
                    Button("Stop") { Task { await chatted.end(command: agent.id) } }
                        .help("Ends this agent. The chat goes on.").accessibilityLabel("Stop " + ChatAgentWords.title(agent))
                        .opacity(agent.live && !agent.halts ? 1 : 0).disabled(!agent.live || agent.halts).accessibilityHidden(!agent.live || agent.halts)
                }
                if count > 1 {
                    step("chevron.left", "Previous Agent", by: -1, place > 0)
                    step("chevron.right", "Next Agent", by: 1, place < count - 1)
                }
            }
            .buttonStyle(.bordered).controlSize(.small).padding(.top, 2)
        }
        .padding(.horizontal, ChatColumn.margin).padding(.top, 14).padding(.bottom, 12)
    }
    private func line(at now: Date) -> some View {
        Text(AgentPageWords.line(agent, place: place + 1, of: count, at: now)).font(.callout).monospacedDigit().lineLimit(2)
            .foregroundStyle(agent.asks ? ChatInk.warning : agent.state == .failed ? ChatColumn.removed : ChatInk.secondary)
            .accessibilityAddTraits(agent.live ? .updatesFrequently : [])
    }
    private func step(_ symbol: String, _ words: String, by step: Int, _ on: Bool) -> some View {
        Button { go(step) } label: { Image(systemName: symbol).imageScale(.small).frame(width: 10, height: 13) }
            .disabled(!on).help(words).accessibilityLabel(words)
    }

    // MARK: What it did

    private var column: some View {
        let own = work.conversation, turn = own.transcript.openTurn?.id, blocks = blocks(), rows = own.rows
        let next = agent.live ? ChatConversationView.next(blocks, in: turn) : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let prompt = AgentWork.prompt(agent, in: chatted) { AgentTask(prompt: prompt, conversation: own).padding(.bottom, blocks.isEmpty ? 0 : 10) }
                ChatRows(heights: rows.heights) { ForEach(rows.rows(of: blocks, type: state.chatType)) { row in
                    ChatBlockView(state: state, chat: chat, conversation: own, block: row.entry.block, live: agent.live, going: row.entry.id == next)
                        .padding(.top, row.entry.above)
                        .layoutValue(key: ChatRowPlace.self, value: ChatRowPlace(id: row.entry.id, place: row.place))
                } }
                AgentFoot(agent: agent, work: work, clock: chatted.meter.clock, empty: blocks.isEmpty).padding(.top, blocks.isEmpty && AgentWork.prompt(agent, in: chatted) != nil ? 10 : 0)
            }
            .chatColumn(rows.heights, under: 20, most: state.theme.column)
            .environment(\.chatScroll, scroll)
            .background(ChatScrollWatch(scroll: scroll))
        }
        // Where it goes on is at the end, and the page keeps to it until somebody scrolls away, as the chat does.
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollGeometryChange(for: EdgeInsets.self, of: \.contentInsets) { _, _ in scroll.settle() }
        .onChange(of: blocks.isEmpty, initial: true) { _, empty in if !empty, !placed { open(blocks) } }
        .scrollContentBackground(.hidden)
        .overlay(alignment: .bottom) { ChatLatestPlace(scroll: scroll, below: .plain) }
        .environment(\.chatLinks, ChatLinks(folder: chatted.folder, editor: state.editor, local: { [state, chat] url in state.opensLink(url, in: chat) }, attach: { _ in }))
        .coordinateSpace(.named(AsterPlace.chat))
    }
    /// One at work opens at its end, and one that is through where its report begins.
    private func open(_ blocks: [ChatBlock.Placed]) {
        placed = true
        guard !agent.live, let report = blocks.last(where: { if case .text = $0.block { true } else { false } }) else { return scroll.toEnd() }
        scroll.open(at: report.id, above: report.above)
    }
    /// Its words and steps. What it was told stands over them, and what belongs to a chat of the person's is left out: a reply's own row, the
    /// card of changes, and a question, whose card is in the chat.
    private func blocks() -> [ChatBlock.Placed] {
        let own = work.conversation
        var all = ChatBlock.placed(own.turns, folder: own.folder, kept: own.blocks).filter { entry in
            switch entry.block {
            case .text, .thinking, .tools, .plan, .notice, .compaction: true
            default: false
            }
        }
        ChatRhythm.settle(&all)
        // The first stands under its task, whatever was before it in the record.
        if !all.isEmpty { all[0].above = 0 }
        return all
    }
}

/// "Its task": the whole prompt, closed at first.
private struct AgentTask: View {
    let prompt: String
    let conversation: ChatSessionController
    @Environment(\.chatScroll) private var scroll
    @Environment(\.chatType) private var type

    var body: some View {
        let open = conversation.folds.shows("task", standard: false)
        VStack(alignment: .leading, spacing: 0) {
            Button { scroll.fold(opens: !open) { conversation.folds.flip("task") } } label: {
                ChatStepLine(symbol: "text.document", open: open, holds: true) { Text("Its task").fontWeight(.medium) }
            }
            .buttonStyle(.plain).help(open ? "Fold its task away" : "Show all that it was told")
            .accessibilityLabel("Its task").accessibilityValue(open ? "Expanded" : "Collapsed").accessibilityHint(open ? "Hides what it was told" : "Shows what it was told")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ChatWellHeader { Text("Task") } trailing: { ChatCopyButton(text: prompt, label: "Copy Task") }
                    ChatMarkdownView(text: prompt, size: type.step).padding(.horizontal, 12).padding(.vertical, 10)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .chatInset()
                .padding(.leading, ChatStep.indent).padding(.top, 4).padding(.bottom, 6)
            }
        }
        .foregroundStyle(ChatInk.secondary)
    }
}

/// Under its words: what it does now with what that prints, why it failed, and in one sentence what can't be seen.
private struct AgentFoot: View {
    let agent: ChatAgent
    let work: AgentWork
    /// When each call of the chat began.
    let clock: ChatStepClock
    let empty: Bool
    @Environment(\.chatType) private var type
    @Environment(\.chatScroll) private var scroll

    var body: some View {
        let own = work.conversation, turn = own.transcript.openTurn, now = agent.live && !agent.asks ? ChatNow.of(turn, folder: own.folder) : nil
        let printed = now?.command.flatMap { id -> ChatToolCall? in if case .tool(let call)? = own.transcript.item(id)?.content { call } else { nil } }
        VStack(alignment: .leading, spacing: 8) {
            if agent.live {
                line(now, turn: turn, since: now?.call.flatMap { clock.began[$0] ?? work.conversation.meter.clock.began[$0] } ?? agent.since, opens: printed?.output.isEmpty == false)
                if let printed, !printed.output.isEmpty, own.folds.shows(Self.fold, standard: true) {
                    ChatOutputView(output: printed.output, tail: true, command: ChatToolWords.command(printed, harness: own.harness), brief: true, whole: ChatToolWords.command(printed, harness: own.harness))
                        .padding(.leading, ChatStep.indent)
                }
            }
            if agent.state == .failed, let why = agent.says { ChatOutputView(output: why, label: "Copy Error") }
            // Of one whose work nobody kept the report is there all the same: its call has it.
            if work.record == .none, agent.state == .done, let says = agent.says { ChatMarkdownView(text: says) }
            if let missing = AgentPageWords.missing(agent, harness: own.harness, record: work.record, runs: now?.command != nil) {
                Text(missing).font(type.metaFont).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.leading, agent.live ? ChatStep.indent : 0)
            }
        }
    }
    static let fold = "agent-now"

    @ViewBuilder private func line(_ now: ChatNow?, turn: ChatTurn?, since: Date?, opens: Bool) -> some View {
        let open = opens && work.conversation.folds.shows(Self.fold, standard: true)
        let row = TimelineView(.periodic(from: since ?? .now, by: 1)) { context in
            ChatStepLine(symbol: agent.asks ? "bell" : now?.symbol ?? symbol(turn), open: open, opens: opens, holds: opens) {
                if let now, !now.code.isEmpty {
                    Text("\(Text(now.words)) \(Text(now.code).font(type.outputFont))").lineLimit(1).truncationMode(.middle)
                } else { Text(now?.words ?? words(turn)).lineLimit(1) }
                if let since, !agent.asks { Text("· " + ChatProgress.clock(max(0, context.date.timeIntervalSince(since)))).monospacedDigit().fixedSize().padding(.leading, -4) }
            }
        }
        .font(type.stepFont).foregroundStyle(agent.asks ? ChatInk.warning : ChatInk.secondary)
        if opens {
            Button { scroll.fold(opens: !open) { work.conversation.folds.flip(Self.fold) } } label: { row }.buttonStyle(.plain)
                .accessibilityAddTraits(.updatesFrequently).accessibilityHint(open ? "Hides the output" : "Shows the output")
        } else { row.accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently) }
    }
    /// What it does with no step running: it writes, thinks or waits.
    private func words(_ turn: ChatTurn?) -> String {
        if agent.asks { return "Waiting for you. Its question is in the chat" }
        switch turn?.items.last?.content {
        case .assistant(let text)? where text.streaming: return "Writing"
        case .thinking(let thought)? where thought.streaming: return "Thinking"
        default: return agent.waits != nil ? "Waiting for the model" : agent.step ?? "Starting"
        }
    }
    private func symbol(_ turn: ChatTurn?) -> String { agent.waits != nil ? "hourglass" : "ellipsis" }
}
