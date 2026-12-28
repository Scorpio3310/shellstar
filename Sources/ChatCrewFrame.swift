import SwiftUI

// The agents that a chat's model set to work, in one frame where it started them: who does what, for how long, and Stop.
// The same for every harness: what it shows comes from one list (`ChatAgents`). While one works it stands open, a row of one
// height for each, whatever comes of it, so nothing in the column moves as they get on. Once all are through it is one line,
// which opens to the rows and their reports.

/// The rows of a group with neighbouring calls that started agents put together.
struct ChatCrewPart: Identifiable {
    enum Kind {
        case row(ChatRuns.Row)
        case crew([ChatSteps.Step])
    }
    var id: String
    var kind: Kind

    /// Whether a step started agents. A workflow is one while its engine tells of it: from the records it is a call as any other.
    static func starts(_ step: ChatSteps.Step, told: ChatAgents) -> Bool {
        ChatToolWords.delegated(step.call) || !step.inner.isEmpty || !told.of(step.id).isEmpty
    }

    static func of(_ rows: [ChatRuns.Row], told: ChatAgents = ChatAgents()) -> [ChatCrewPart] {
        var parts: [ChatCrewPart] = []
        for row in rows {
            guard case .step(let step) = row.kind, starts(step, told: told) else {
                parts.append(ChatCrewPart(id: row.id, kind: .row(row)))
                continue
            }
            if let last = parts.last, case .crew(let steps) = last.kind {
                parts[parts.count - 1].kind = .crew(steps + [step])
            } else {
                parts.append(ChatCrewPart(id: ChatCrewFrame.id(step.id), kind: .crew([step])))
            }
        }
        return parts
    }

    /// The fold of the frame that a step stands in: that of the first agent before it, with nothing but agents between.
    static func frame(of step: String, in group: [ChatItem], told: ChatAgents) -> String? {
        var first: String?
        for one in ChatSteps.of(group) {
            first = starts(one, told: told) ? first ?? one.id : nil
            if one.id == step { return first.map(ChatCrewFrame.id) }
        }
        return nil
    }
}

struct ChatCrewFrame: View {
    let conversation: ChatSessionController
    let steps: [ChatSteps.Step]
    @Environment(\.chatScroll) private var scroll
    @Environment(\.chatType) private var type
    @Environment(\.agentLinks) private var links
    /// Somebody is at the frame: with the pointer, the keyboard or VoiceOver.
    @State private var over = false
    @FocusState private var key: String?
    @AccessibilityFocusState private var voice: String?
    @State private var hold = ChatCrewHold()

    /// What keeps the frame's fold, by the first call that started one of it.
    nonisolated static func id(_ call: String) -> String { "crew:" + call }

    var body: some View {
        let clock = conversation.meter.clock
        let agents = ChatAgents.of(steps, told: conversation.agents, folder: conversation.folder) { (clock.began[$0], clock.took[$0]) }
        Group {
            if agents.contains(where: \.live) || hold.held { frame(agents) } else { line(agents) }
        }
        .animation(ChatMotion.snappy, value: agents.map(\.live))
    }

    // MARK: At work

    private func frame(_ agents: [ChatAgent]) -> some View {
        let fold = Self.id(steps[0].id), all = conversation.folds.shows(fold, standard: false)
        let shown = hold.shown(agents, all: all), here = over || key != nil || voice != nil, rest = agents.filter { agent in !shown.contains { $0.id == agent.id } }
        let halted = conversation.halted != nil, ends = halted ? [] : agents.filter { $0.live && $0.stops && !$0.halts }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ChatStep.gap) {
                Image(systemName: "person.2").foregroundStyle(.tint).breathing().frame(width: ChatStep.mark).accessibilityHidden(true)
                numbers(halted ? ChatAgentWords.stopping(agents) : ChatAgentWords.working(agents))
                if ends.count > 1 {
                    stop("Stop All", help: "Ends the agents. The chat goes on.") { for agent in ends { end(agent) } }
                }
            }
            .frame(minHeight: ChatStep.height(type))
            ForEach(shown) { row($0) }
            if !rest.isEmpty || all && ChatAgents.shown(agents).count < agents.count {
                Button { scroll.fold(opens: !all) { conversation.folds.flip(fold) } } label: {
                    HStack(spacing: ChatStep.gap) {
                        Image(systemName: "chevron.right").font(.system(size: type.step - 3, weight: .semibold)).rotationEffect(.degrees(all ? 90 : 0))
                            .frame(width: ChatStep.mark).accessibilityHidden(true)
                        Text(all ? "Show fewer" : ChatAgentWords.more(rest)).monospacedDigit().lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: ChatStep.height(type), alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(all ? "Shows the first ones" : "Shows every agent")
            }
        }
        .font(type.stepFont).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line) }
        .onHover { over = $0 }
        .onChange(of: here) { _, here in
            if here { hold.hold(shown) } else { withAnimation(ChatMotion.snappy) { hold.release() } }
        }
        // Opened to all, or back, by whoever is at it: the rows are those that stand there from then on.
        .onChange(of: all) { _, all in
            guard hold.held else { return }
            hold.release()
            hold.hold(all ? agents : ChatAgents.shown(agents))
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    /// How they are. In a narrow column "agents" is left out before a number would be, and else they take two lines.
    private func numbers(_ words: String) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(words).lineLimit(1)
            Text(words.replacing(" agents ", with: " ").replacing(" agent ", with: " ")).lineLimit(1)
            Text(words).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .fontWeight(.medium).monospacedDigit().contentTransition(.opacity)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(words).accessibilityAddTraits([.isStaticText, .isHeader, .updatesFrequently])
    }

    // MARK: Through

    private func line(_ agents: [ChatAgent]) -> some View {
        let fold = Self.id(steps[0].id), open = conversation.folds.shows(fold, standard: false)
        let (words, failed) = ChatAgentWords.over(agents), time = ChatAgents.took(agents).map(ChatTimes.length)
        let task = agents.count == 1 ? ChatAgentWords.title(agents[0]) : nil, bad = failed > 0 ? "\(failed) failed" : nil
        return VStack(alignment: .leading, spacing: 0) {
            Button { scroll.fold(opens: !open) { conversation.folds.flip(fold) } } label: {
                ChatStepLine(symbol: "person.2", open: open, holds: true) {
                    if failed < agents.count { Text(words).fontWeight(.medium).monospacedDigit().fixedSize() }
                    if let bad {
                        Text(failed < agents.count ? "· " + bad : ChatAgentWords.count(failed) + " failed")
                            .fontWeight(failed < agents.count ? .regular : .medium).foregroundStyle(ChatColumn.removed).fixedSize().padding(.leading, failed < agents.count ? -4 : 0)
                    }
                    if let task { Text("· " + task).lineLimit(1).truncationMode(.tail).padding(.leading, -4) }
                    if let time { Text("· " + time).monospacedDigit().fixedSize().padding(.leading, -4) }
                }
            }
            .buttonStyle(.plain)
            .help(open ? "Fold the agents away" : "Show each agent and what it came back with")
            .accessibilityLabel([failed < agents.count ? words : nil, bad, task, time].compactMap { $0 }.joined(separator: ", "))
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityHint(open ? "Hides the agents" : "Shows the agents")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(agents) { row($0) }
                    // What the model thought before it started one has no line of its own.
                    ForEach(steps.flatMap(\.thoughts)) { item in
                        if case .thinking(let thinking) = item.content { ChatThinkingView(conversation: conversation, id: item.id, thinking: thinking, fold: "in:" + item.id) }
                    }
                }
                    .padding(.leading, ChatStep.indent)
                    .overlay(alignment: .leading) { Rectangle().fill(ChatColumn.bar).frame(width: 1).padding(.leading, ChatStep.mark / 2 - 0.5).accessibilityHidden(true) }
                    .padding(.bottom, 4)
            }
        }
    }

    // MARK: An agent

    private func row(_ agent: ChatAgent) -> some View {
        if let links {
            return ChatAgentRow(agent: agent, open: false, opens: true, away: true, shown: links.shown == agent.id, marks: marks(agent), halted: conversation.halted, emptied: hold.ended(agent), here: ChatCrewHere(key: $key, voice: $voice)) {
                links.open(agent)
            } stop: { end(agent) }
        }
        let id = "agent:" + agent.id, opens = agent.says?.contains(where: { !$0.isWhitespace }) == true && !agent.live, open = opens && conversation.folds.shows(id, standard: false)
        return ChatAgentRow(agent: agent, open: open, opens: opens, marks: marks(agent), halted: conversation.halted, emptied: hold.ended(agent), here: ChatCrewHere(key: $key, voice: $voice)) {
            scroll.fold(opens: !open) { conversation.folds.flip(id) }
        } stop: { end(agent) }
    }
    private func end(_ agent: ChatAgent) { Task { await conversation.end(command: agent.id) } }

    /// How the person answered what the agent asked, where that lasts or was a no.
    private func marks(_ agent: ChatAgent) -> [String] {
        guard agent.by == nil, let step = steps.first(where: { $0.id == agent.call }) else { return [] }
        var marks: [String] = []
        for answer in step.answers { if let mark = ChatApprovalWords.mark(answer.approval, harness: conversation.harness), !marks.contains(mark) { marks.append(mark) } }
        let refused = step.answers.count { $0.inner && $0.approval.resolution == .chosen(.deny) }
        return refused > 0 ? marks + ["\(refused) denied"] : marks
    }

    private func stop(_ words: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(words, action: action).buttonStyle(.plain).foregroundStyle(Color(nsColor: .linkColor)).fixedSize().help(help)
    }
}

/// Tells the frame which of its buttons the keyboard or VoiceOver is at.
struct ChatCrewHere {
    let key: FocusState<String?>.Binding
    let voice: AccessibilityFocusState<String?>.Binding
}
private struct ChatCrewHereAt: ViewModifier {
    let here: ChatCrewHere?
    let id: String
    func body(content: Content) -> some View {
        if let here { content.focused(here.key, equals: id).accessibilityFocused(here.voice, equals: id) } else { content }
    }
}

/// One agent: its state, its task and its time on the first line, what it does or came back with on the second. Both are
/// always there, so a row is as tall at its start as at its end.
struct ChatAgentRow: View {
    let agent: ChatAgent
    let open: Bool
    let opens: Bool
    /// A click shows the agent beside the chat, and doesn't open its report here. `shown`: it is the one in view there.
    var away = false
    var shown = false
    var marks: [String] = []
    /// The person stopped the whole turn, then: its clock stands, and it has no Stop of its own any more.
    var halted: Date?
    /// It had a Stop when somebody came to the frame, and has ended since.
    var emptied = false
    var here: ChatCrewHere?
    let toggle: () -> Void
    let stop: () -> Void
    @State private var over = false
    @Environment(\.chatType) private var type
    /// A row that opens is a button, any other one words.
    private var traits: AccessibilityTraits {
        var traits: AccessibilityTraits = agent.live ? .updatesFrequently : []
        if !opens { _ = traits.insert(.isStaticText) }
        if shown { _ = traits.insert(.isSelected) }
        return traits
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: ChatStep.gap) {
                said
                ending
            }
            if open, let says = agent.says {
                Group {
                    if agent.state == .failed { ChatOutputView(output: says, label: "Copy Error") } else { report(says) }
                }
                .padding(.leading, ChatStep.indent).padding(.top, 4).padding(.bottom, 8)
            }
        }
        .background { if shown { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.quinary).padding(.horizontal, -7) } }
        .font(type.stepFont).foregroundStyle(ChatInk.secondary)
        .onHover { over = $0 }
        .help(agent.task.count > ChatAgentWords.brief(agent.task).count ? String(agent.task.prefix(600)) : "")
    }

    private var said: some View {
        let label = ChatAgentWords.spoken(agent) + marks.map { ", " + $0 }.joined()
        let value = opens && !away ? open ? "Expanded" : "Collapsed" : "", hint = away ? "Shows what it does, beside the chat" : opens ? open ? "Hides its report" : "Shows its report" : ""
        return Button(action: toggle) { words }.buttonStyle(.plain).allowsHitTesting(opens)
            .accessibilityLabel(label).accessibilityValue(value).accessibilityHint(hint)
            .accessibilityAddTraits(traits).accessibilityRemoveTraits(opens ? [] : .isButton)
            .modifier(ChatCrewHereAt(here: here, id: "row:" + agent.id))
    }
    /// Stop, or its empty place once the agent has ended: a click that comes too late does nothing. It is the same button, so that
    /// the keyboard and VoiceOver stay at it.
    @ViewBuilder private var ending: some View {
        if emptied || agent.live && agent.stops && halted == nil {
            let task = ChatAgentWords.title(agent)
            let gone = emptied || agent.halts
            Button("Stop") { if !gone { stop() } }
                .buttonStyle(.plain).foregroundStyle(Color(nsColor: .linkColor)).fixedSize().opacity(gone ? 0 : 1).frame(height: line).padding(.top, Self.edge)
                .help(gone ? "" : "Ends this agent. The chat goes on.").accessibilityLabel(emptied ? task + " has ended" : agent.halts ? "Stopping " + task : "Stop " + task)
                .modifier(ChatCrewHereAt(here: here, id: "stop:" + agent.id))
        }
    }

    /// What it came back with is written for a reader, as a reply is, and reads as one, under the head that every box has.
    private func report(_ says: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatWellHeader { Text("Report") } trailing: { ChatCopyButton(text: says, label: "Copy Report") }
            ChatMarkdownView(text: says, compact: true, size: type.step).padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .chatInset()
        .contextMenu { Button("Copy Report") { ChatCopy.put(says) } }
    }

    private var words: some View {
        HStack(alignment: .top, spacing: ChatStep.gap) {
            Image(systemName: mark.symbol).foregroundStyle(mark.ink).frame(width: ChatStep.mark, height: line).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: ChatStep.gap) {
                    Text(ChatAgentWords.title(agent)).foregroundStyle(agent.live || agent.state == .failed ? AnyShapeStyle(Color.primary) : AnyShapeStyle(ChatInk.secondary)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    time
                    if opens {
                        Image(systemName: "chevron.right").font(.system(size: type.step - 3, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                            .opacity(open || over ? 1 : 0.55)
                    }
                }
                .frame(height: line)
                under
            }
        }
        .padding(.vertical, Self.edge)
        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    /// While it waits for the model the line has a clock of its own, which goes once a minute.
    @ViewBuilder private var under: some View {
        if halted == nil, let waits = agent.waits, !agent.asks, agent.state == .working, agent.many == nil {
            TimelineView(.periodic(from: waits, by: 60)) { under(at: $0.date) }
        } else { under(at: nil) }
    }
    private func under(at now: Date?) -> some View {
        let trouble = halted == nil ? ChatAgentWords.trouble(agent) : nil
        let does = halted != nil && agent.live ? "Stopping" : ChatAgentWords.under(agent, at: now)
        // The trouble goes first: a long step would push it out of a narrow line.
        let warns = Text(trouble.map { $0.prefix(1).uppercased() + $0.dropFirst() + " · " } ?? "").foregroundStyle(ChatInk.warning)
        return Text("\(warns)\(([does] + marks).joined(separator: " · "))").font(type.metaFont).lineLimit(1).truncationMode(.tail)
            .foregroundStyle(agent.asks ? ChatInk.warning : agent.state == .failed ? ChatColumn.removed : ChatInk.secondary)
            .contentTransition(.opacity).animation(ChatMotion.quick, value: agent.step)
    }

    /// The first line's height, whatever stands in it: a mark, Stop and the arrow each sit on a line of text in their own way,
    /// and would make the row taller by a part of a point as they come and go.
    private var line: CGFloat { (type.step * 1.3).rounded(.up) }
    private static let edge: CGFloat = 3

    /// Its own clock, so that a second that passes lays out nothing but itself.
    @ViewBuilder private var time: some View {
        if let began = agent.began {
            if agent.live, let halted {
                Text(ChatTimes.length(max(1, halted.timeIntervalSince(began)))).font(type.metaFont).monospacedDigit().fixedSize()
            } else if agent.live {
                TimelineView(.periodic(from: began, by: 1)) { context in
                    Text(ChatTimes.length(max(1, context.date.timeIntervalSince(began)))).font(type.metaFont).monospacedDigit().fixedSize()
                }
            } else if let ended = agent.ended {
                Text(ChatTimes.length(ended.timeIntervalSince(began))).font(type.metaFont).monospacedDigit().fixedSize()
            }
        }
    }

    private var mark: (symbol: String, ink: Color) {
        if agent.asks { return ("bell.fill", ChatInk.warning) }
        return switch agent.state {
        case .waiting: ("circle.dotted", ChatInk.secondary)
        case .working: ("circle.dotted.circle", .accentColor)
        case .done: ("checkmark", ChatColumn.added)
        case .failed: ("xmark", ChatColumn.removed)
        case .stopped: ("stop.circle", ChatInk.secondary)
        case .begun: ("arrow.up.right", ChatInk.secondary)
        case .left: ("questionmark.circle", ChatInk.secondary)
        }
    }
}
