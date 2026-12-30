import SwiftUI

/// Something to know or to decide that stands over the Chat view's composer. One at a time: each of them is about what
/// comes next, and two would ask at once.
enum ChatDockNotice: Equatable, Sendable, CaseIterable {
    // In the order they come. The first two always show: with a folder that waits for the person's trust nothing starts,
    // and the edit of an earlier message is what the composer itself holds, begun by the person.
    case folder, edit
    /// Programs from before that Keep to This Folder does not hold: ahead of all that only helps, as it says what is not so.
    case unkept
    /// A chat that goes in circles; failures of the project's check that go back by themselves, with their Stop, and how that
    /// ended; hooks that wait for trust and don't run until then; a context that is nearly full; a line to know of; and that
    /// turns can't be undone in this folder.
    case stuck, check, hooks, context, note, undo

    /// What the conversation is at, as far as its notices go.
    enum Moment: Equatable, Sendable {
        case resting, running
        /// A card in the conversation asks the person: to allow something, or a question.
        case asking
        /// The conversation ends in the card of a failure, which says what helps.
        case failed
    }

    /// Whether it may stand there now. Beside a question or a failure nothing else asks, and what to do with a context
    /// that fills can wait until the turn is over: there is nothing to press before.
    func shows(at moment: Moment) -> Bool {
        switch self {
        case .folder, .edit: true
        case .unkept, .hooks, .stuck, .check, .note, .undo: moment == .resting || moment == .running
        case .context: moment == .resting
        }
    }

    /// The one that shows, of those that have something to say.
    static func first(at moment: Moment, _ says: (ChatDockNotice) -> Bool) -> ChatDockNotice? {
        allCases.first { $0.shows(at: moment) && says($0) }
    }
}

extension ChatDockNotice.Moment {
    @MainActor static func of(_ conversation: ChatSessionController) -> Self {
        if conversation.endsInFailure || conversation.way?.failed != nil { return .failed }
        if conversation.onItsWay, conversation.transcript.openTurn == nil { return .running }
        return switch conversation.status {
        case .waitingApproval, .waitingQuestion: .asking
        case .working, .retrying: .running
        case .starting, .idle, .ended: .resting
        }
    }
}

/// Everything under the conversation: what a new chat can begin with, the strips over the composer as one card, and the
/// composer. The strips are the model's plan and what the turn has changed, a line each, and under them, nearest to where
/// one writes, at most one notice (`ChatDockNotice`).
struct ChatDock: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// The chat has no message yet (see `opens`): it looks as its project's page does, with the title and the composer
    /// at the top, and things to begin with under them.
    let opens: Bool
    /// Who stands on the edge of its topmost card.
    var aster: AsterPlace?
    /// The dock's own room, by which Aster finds that edge from the composer: whatever stands over the composer.
    static let space = "dock"
    /// `empty`: nothing stands in the conversation yet. A first message that waits has answered the question a new chat asks.
    static func opens(_ conversation: ChatSessionController, empty: Bool) -> Bool {
        empty && conversation.queued.isEmpty && ChatOpening.shows(conversation)
    }

    var body: some View {
        let todos = conversation.pinnedPlan?.todos
        // What the whole chat has changed, where the newest turn's card doesn't say it.
        let changed = ChatChangesStrip.files(of: conversation), changes = !changed.isEmpty || ChatChangesStrip.word(of: conversation) != nil
        let notice = Self.notice(state, chat, conversation, putAway: conversation.contextPutAway)
        let shape = RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            if opens { ChatOpening.Title(folder: chat.folder).padding(.bottom, 8) }
            if todos != nil || changes || notice != nil {
                VStack(spacing: 0) {
                    if let todos { ChatPlanStrip(conversation: conversation, todos: todos) }
                    if changes {
                        if todos != nil { hairline }
                        ChatChangesStrip(state: state, conversation: conversation, files: changed)
                    }
                    if let notice {
                        if todos != nil || changes { hairline }
                        strip(notice)
                    }
                }
                .environment(\.chatDocked, true)
                // On a ground of its own: the column's last lines pass under it.
                .background(ChatColumn.card, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(ChatColumn.line))
            }
            if state.available(chat.folder) {
                ChatComposer(state: state, chat: chat, conversation: conversation, noticed: notice != nil, high: opens, aster: aster)
                if opens { ChatOpening(state: state, chat: chat, conversation: conversation).padding(.top, 12) }
            } else {
                // Nothing to work in: the conversation is there to be read.
                ChatFolderGone(folder: chat.folder) { state.perform(.reload) }
            }
        }
        .coordinateSpace(.named(Self.space))
    }

    private var hairline: some View { Rectangle().fill(ChatColumn.line).frame(height: 1).accessibilityHidden(true) }

    /// The notice that shows over the chat's composer now.
    static func notice(_ state: PickerState, _ chat: OpenChat, _ conversation: ChatSessionController, putAway: Double? = nil) -> ChatDockNotice? {
        ChatDockNotice.first(at: .of(conversation)) { notice in
            switch notice {
            case .folder: conversation.folderTrust != nil
            case .edit: conversation.editing != nil
            case .unkept: !state.unkeptNotice(chat).isEmpty
            case .hooks: conversation.hookTrust != nil
            case .stuck: chat.stuck != nil
            case .check: conversation.checker?.banner != nil
            case .context: ChatContextStrip.shown(state.contextPanel(chat, filled: false), putAway: putAway)
            case .note: conversation.notice != nil && conversation.waitWords == nil
            case .undo: conversation.undo.off != nil && !conversation.undo.hidden
            }
        }
    }

    @ViewBuilder private func strip(_ notice: ChatDockNotice) -> some View {
        switch notice {
        case .folder: ChatFolderTrustCard(conversation: conversation)
        case .edit: if let edit = conversation.editing { ChatEditBanner(chat: chat, conversation: conversation, edit: edit) }
        case .unkept: UnkeptNotice(state: state, chat: chat, strays: state.unkeptNotice(chat))
        case .hooks: ChatHookTrustCard(conversation: conversation)
        case .stuck: if let stuck = chat.stuck { StuckStrip(state: state, chat: chat, finding: stuck) }
        case .check:
            if let checker = conversation.checker, let banner = checker.banner {
                ChatCheckBanner(banner: banner, stop: { checker.stopLoop() }, sendBack: { checker.sendBack() }, close: { checker.putAway() })
            }
        case .context: ChatContextStrip(state: state, chat: chat, conversation: conversation) { conversation.contextPutAway = $0 }
        case .note: ChatBanner(symbol: "info.circle", text: conversation.notice, close: { conversation.note(nil) })
        case .undo: if let reason = conversation.undo.off { ChatUndoOff(reason: reason) { conversation.undo.hidden = true } }
        }
    }
}

extension EnvironmentValues {
    /// The strip is a row of the dock's card (`ChatDock`): it has no ground, edge or corners of its own.
    @Entry var chatDocked = false
    /// Where the page ends that a composer stands at the top of, in the window's content: its lists hang down as far.
    @Entry var chatFoot: CGFloat?
}

private struct ChatStripCard: ViewModifier {
    let edge: AnyShapeStyle
    @Environment(\.chatDocked) private var docked

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)
        if docked {
            content
        } else {
            content.background(ChatColumn.card, in: shape).clipShape(shape).overlay(shape.strokeBorder(edge))
        }
    }
}

extension View {
    /// The card of a strip that stands alone; in the dock, the dock's card is its ground.
    func chatStripCard(edge: AnyShapeStyle = AnyShapeStyle(ChatColumn.line)) -> some View { modifier(ChatStripCard(edge: edge)) }
}

/// The main step of a notice or a card. It is blue while it can be pressed and the composer holds nothing to send: one
/// button at a time says what a click by habit does.
struct ChatMainButton: View {
    let title: String
    let conversation: ChatSessionController
    var enabled = true
    let action: () -> Void

    /// Whether it is the blue one.
    static func leads(enabled: Bool, sending: ChatComposerSend?) -> Bool { enabled && sending == nil }

    var body: some View {
        let button = Button(title, action: action).disabled(!enabled)
        if Self.leads(enabled: enabled, sending: conversation.sending) { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }
}

/// The model's plan of steps over the composer, while it works on it: the step it is on and how far it is, in a line,
/// and, opened by the person, every step. It stays open until the person closes it. Claude Code's to-do list and Codex's
/// plan alike.
struct ChatPlanStrip: View {
    let conversation: ChatSessionController
    let todos: [ChatTodo]
    @Environment(\.chatType) private var type

    /// The strip's name among what the person opened in the conversation.
    static let fold = "todos"
    @MainActor static func open(_ conversation: ChatSessionController) -> Bool { conversation.folds.shows(fold, standard: false) }

    var body: some View {
        let open = Self.open(conversation)
        let done = todos.count { $0.status == .done }
        let active = todos.first { $0.status == .active } ?? todos.first { $0.status == .pending }
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(ChatMotion.snappy) { conversation.folds.flip(Self.fold) }
            } label: {
                HStack(spacing: 10) {
                    // The marks and the words of the dock's rows stand under one another.
                    Image(systemName: "checklist").foregroundStyle(ChatInk.secondary).frame(width: 18).accessibilityHidden(true)
                    if !open, let active {
                        Text(active.text).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                    } else {
                        Text("Plan").fontWeight(.semibold)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Text("\(done) of \(todos.count)").monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize()
                        ChatProgressRing(part: todos.isEmpty ? 0 : Double(done) / Double(todos.count))
                        Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(ChatInk.secondary)
                            .rotationEffect(.degrees(open ? 180 : 0))
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the steps" : "Show every step")
            .accessibilityLabel("Plan, \(done) of \(todos.count) done" + (open ? "" : active.map { ", now: " + $0.text } ?? ""))
            .accessibilityHint(open ? "Hides the steps" : "Shows the steps")
            if open {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(todos.enumerated()), id: \.offset) { index, todo in
                                ChatTodoRow(todo: todo).id(index)
                            }
                        }
                        .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // Seven steps show whole; more scroll.
                    .frame(maxHeight: 7 * (type.step + 9) + 6 * 5 + 12)
                    .fixedSize(horizontal: false, vertical: true)
                    .onAppear { if let at = todos.firstIndex(where: { $0.status == .active }) { reader.scrollTo(at, anchor: .center) } }
                }
            }
        }
        .font(.system(size: type.step))
        .chatStripCard()
    }
}
