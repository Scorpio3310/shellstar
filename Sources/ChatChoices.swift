import SwiftUI

// What a chat runs on, as three buttons under its field: the harness, the model with its engine, and the mode. They are one
// piece of code for a project's page, where they are the project's own and hold for its next chats, and for the composer of
// every chat, where the harness stays what it is. Harness and model open a panel each (HarnessPanel.swift, ModelPanel.swift).

/// Which panel of a field is open, and where the arrow keys are in it. The page has one, and each conversation has its own.
@MainActor @Observable final class ChoicePanels {
    enum Panel: Equatable { case harness, model }
    var open: Panel? { didSet { if open != oldValue { (spot, looked, last, more) = (nil, nil, nil, false) } } }
    /// Where the arrow keys are.
    var spot: ChoiceSpot?
    /// The engine whose models are looked at, which the chat or the project isn't on. It goes there with a model.
    var looked: EngineKind?
    /// On a page: the model the project had last on that one.
    var last: String?
    /// More Harnesses… is open.
    var more = false

    /// For the popover of one of the two.
    func shows(_ panel: Panel) -> Binding<Bool> {
        Binding { self.open == panel } set: { if $0 { self.open = panel } else if self.open == panel { self.open = nil } }
    }
    func toggle(_ panel: Panel) { open = open == panel ? nil : panel }
}

/// A row, a tab or a switch of a panel, for the arrow keys.
struct ChoiceSpot: Equatable {
    enum Area: Equatable { case harness, more, engine, model, effort, ultracode }
    var area: Area
    var id = ""
}

/// What the buttons say, worked out apart from the views.
struct ChatChoicesSaid: Equatable {
    var harness: String
    /// The harness can be chosen: on a project's page. A chat stays with its own from its first message on.
    var chooses: Bool
    var model: String
    var engine: String
    /// What follows the engine: the effort where it isn't the harness's own, and Ultracode.
    var after: String?
    var afterLeast: String?
    var badges: [ModelProfile.Badge] = []
    /// There is none, or it can't run here.
    var harnessMissing = false
    var modelMissing = false
    /// The harness changes its model only with its next start.
    var fixed = false

    @MainActor init(_ state: PickerState, chat: OpenChat?, conversation: ChatSessionController?, page: Bool) {
        chooses = page
        if page {
            harness = state.harness.name
            let id = state.chosen?.id ?? state.modelID
            model = id.isEmpty ? "Choose a Model" : id
            engine = state.projectEngine.name
            harnessMissing = !state.harness.usable
            modelMissing = state.chosen?.blocked != false && state.catalog.state == .ready
        } else {
            harness = conversation.map { state.harness($0.harness).name } ?? chat?.harness.name ?? ""
            let id = conversation?.model ?? chat?.model ?? ""
            model = id.isEmpty ? "Choose a Model" : id
            engine = (chat?.engine ?? state.engine).name
            fixed = conversation.map { !$0.capabilities.modelSwitch && $0.runningEngine != nil } ?? false
        }
        guard let conversation else { return }
        after = ChatModelMenu.after(conversation)
        afterLeast = ChatModelMenu.after(conversation, least: true)
        // On a page the panel says it all in words, and the line under the field what is wrong.
        guard !page, let chat, !conversation.model.isEmpty else { return }
        badges = ChatModelMenu.telling(state.profile(of: chat, model: conversation.model).badges, counted: state.statusBar(under: chat, says: .context),
                                       small: state.contextGap(of: chat) != nil || state.contextShortfall(of: chat) != nil)
    }
}

/// How much of their words the buttons have room for. In a narrow column the model's name is cut in its middle first, then
/// its engine goes. Then, on a page, the mode is its symbol and the harness its own; in a chat the harness, which is only said
/// there, goes before the mode's name, and at the last the button at the end has no word.
/// The effort always stays, and so do Stop, Send and a mode's mark.
///
/// Worked out from the row's measured width, and not left to `ViewThatFits`: that made the whole row anew with every word that
/// came in while a reply streamed.
struct ChatChoicesRoom: Equatable {
    var engine = true
    var mode = true
    var harness = true
    /// The button at the end has its word.
    var word = true

    /// Add Files, and what stands between the buttons.
    static let adding: CGFloat = 38
    /// Stop, the longest word and Send, and without the word. The longest, whatever stands there now: nothing gives way with the
    /// first key that is typed.
    static let ending: CGFloat = 153, least: CGFloat = 68
    /// The least the model's name is cut to before its engine goes.
    static let cut: CGFloat = 88

    /// How wide each part is. `model`: the button without the name in it.
    struct Parts: Equatable {
        var name, model, engine: CGFloat
        var mode: CGFloat = 0, symbol: CGFloat = 0
        /// The harness's button with its name, and without. In a chat, where it is only said, nothing stays of it.
        var harness: CGFloat = 0, sign: CGFloat = 0
        /// The button at the end can have a word: in a chat, not on a page.
        var words = true
    }

    static func of(_ width: CGFloat, _ parts: Parts) -> ChatChoicesRoom {
        let steps = [ChatChoicesRoom(), .init(engine: false), parts.words ? .init(engine: false, harness: false) : .init(engine: false, mode: false), .init(engine: false, mode: false, harness: false),
                     .init(engine: false, mode: false, harness: false, word: false)]
        return steps.first { step in
            let end = step.word && parts.words ? ending : least
            let left = width - adding - end - parts.model - (step.engine ? parts.engine : 0) - (step.mode ? parts.mode : parts.symbol) - (step.harness ? parts.harness : parts.sign)
            return left >= min(parts.name, cut)
        } ?? steps[parts.words ? 4 : 3]
    }
}

struct ChatChoices: View {
    let state: PickerState
    /// Nil where nothing is written: in the field of a project whose chats open in a terminal.
    let chat: OpenChat?
    let conversation: ChatSessionController?
    /// On a project's page.
    var page: ProjectField?
    var mode: ChatPermissionMode?
    var room = ChatChoicesRoom()

    /// How wide the buttons are, for `ChatChoicesRoom`.
    static func parts(_ said: ChatChoicesSaid, mode: ChatPermissionMode?, word: Bool? = nil) -> ChatChoicesRoom.Parts {
        typealias Label = ChatMenuLabel
        let signs = said.badges.isEmpty ? 0 : CGFloat(said.badges.count) * 18 + 5
        return .init(name: Label.wide(said.model), model: Label.width(nil) + 5 + signs + Label.width(after: said.after), engine: Label.width(engine: said.engine),
                     mode: mode.map { Label.width($0.title, mark: $0.mark) + 2 } ?? 0, symbol: mode.map { Label.width(nil, mark: $0.mark) + 2 } ?? 0,
                     harness: Label.width(said.harness, opens: said.chooses) + 2, sign: said.chooses ? Label.width(nil) + 2 : 0, words: word ?? !said.chooses)
    }
    private var panels: ChoicePanels { page == nil ? conversation?.panels ?? state.drafts.panels : state.drafts.panels }

    var body: some View {
        let said = ChatChoicesSaid(state, chat: chat, conversation: conversation, page: page != nil)
        HStack(spacing: 2) {
            if said.chooses { chooser(said).layoutPriority(1) } else if room.harness { HarnessSaid(name: said.harness).layoutPriority(1) }
            model(said)
            if let mode, let conversation { ChatModeMenu(state: state, conversation: conversation, current: mode, short: !room.mode).layoutPriority(1) }
        }
        .font(.system(size: ChatMenuLabel.size))
    }

    private func chooser(_ said: ChatChoicesSaid) -> some View {
        Button { panels.toggle(.harness) } label: {
            ChatMenuLabel(title: room.harness ? said.harness : nil, symbol: "terminal", ink: said.harnessMissing ? ChatInk.warning : .primary)
                .background(panels.open == .harness ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        }
        .buttonStyle(ProjectChoiceStyle()).fixedSize()
        .panel(isPresented: panels.shows(.harness), arrowEdge: .bottom) { HarnessPanel(state: state, panels: state.drafts.panels) }
        .help("\(said.harness) works in this project’s new chats")
        .accessibilityLabel("Harness").accessibilityValue(said.harness)
    }

    private func model(_ said: ChatChoicesSaid) -> some View {
        let words = conversation.map { ChatModelMenu.spoken(state, chat, $0) } ?? said.model
        return Button { panels.toggle(.model) } label: {
            ChatMenuLabel(title: said.model, engine: room.engine ? said.engine : nil, after: room.word || said.chooses ? said.after : said.afterLeast, symbol: "cube", badges: said.badges,
                          ink: said.modelMissing ? ChatInk.warning : .primary)
                .background(panels.open == .model ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        }
        .buttonStyle(ProjectChoiceStyle())
        .fixedSize(horizontal: false, vertical: true)
        .disabled(said.fixed)
        .panel(isPresented: panels.shows(.model), arrowEdge: page == nil ? .top : .bottom) { ModelPanel(state: state, chat: page == nil ? chat : nil, conversation: conversation, panels: panels) }
        .help(help(said))
        .accessibilityLabel("Model").accessibilityValue(words + ", on " + said.engine)
        .task(id: chat.flatMap { state.listing($0) }) { if let chat { await state.keepList(for: chat) } }
    }

    private func help(_ said: ChatChoicesSaid) -> String {
        guard !said.fixed else { return "\(said.harness) changes its model when it starts again" }
        let on = said.modelMissing ? "Choose a model" : "\(said.model) on \(said.engine)"
        let named = conversation?.effortNamed.map { ", at the effort " + $0 } ?? "", splits = conversation?.ultracode == true ? ", with Ultracode on" : ""
        return on + (said.chooses ? ", for this project’s new chats" : ", for the next message") + named + splits
            + (said.badges.contains { $0.kind == .blind } ? ". This one can’t see pictures" : "")
    }
}

/// The harness of a chat, which stays with it: a quiet word, and why.
struct HarnessSaid: View {
    let name: String
    static func why(_ name: String) -> String { "A chat stays with its harness. A new chat (⌘N) can begin with another one than \(name)." }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "terminal").imageScale(.small)
            Text(name).lineLimit(1)
        }
        .padding(.horizontal, 6).frame(height: ChatMenuLabel.height).fixedSize()
        .foregroundStyle(ChatInk.secondary).contentShape(Rectangle())
        .help(Self.why(name))
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Harness").accessibilityValue(name).accessibilityHint("A chat stays with its harness")
    }
}

/// A button of the field, in the page's ink, with a ground under the pointer.
struct ProjectChoiceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }
    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(enabled && (over || configuration.isPressed) ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                .opacity(enabled ? 1 : 0.6)
                .onHover { over = $0 }
        }
    }
}

/// What the two panels share: a row that is a button, the heading over a list and the line between two parts.
@MainActor enum ChoiceLook {
    static func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(ChatInk.secondary).padding(.leading, 8).frame(height: 22)
            .accessibilityAddTraits(.isHeader)
    }
    static var line: some View { Rectangle().fill(ChatColumn.line).frame(height: 1).accessibilityHidden(true) }
}

/// A row of a panel: a name, what is said of it under it or at its end, and the mark of the one that is chosen.
struct ChoiceRow: View {
    let name: String
    /// Under the name.
    var line: String?
    /// At the end of the row.
    var note = ""
    var chosen = false
    /// Grey: it can't be had, or not yet.
    var grey = false
    var off = false
    var cloud = false
    /// The arrow keys are here.
    var marked = false
    let pick: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(grey ? ChatInk.secondary : .primary)
                        if cloud { Image(systemName: "cloud").font(.system(size: 11)).foregroundStyle(ChatInk.secondary).accessibilityHidden(true) }
                    }
                    if let line { Text(line).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 4)
                if !note.isEmpty { Text(note).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).lineLimit(1).layoutPriority(1) }
                if chosen { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
            }
            .padding(.horizontal, 8).padding(.vertical, line == nil ? 0 : 4).frame(minHeight: 26)
            .background(chosen ? AnyShapeStyle(.quaternary) : AnyShapeStyle((over || marked) && !off ? ChatColumn.well : .clear),
                        in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
            .overlay { if marked { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle()).disabled(off)
        .onHover { over = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A row that is a button. One that can't be pressed keeps its ink: it is grey already, and its reason is to be read.
struct ProjectRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

/// One of a few, side by side: the engines, and the efforts.
struct ChoiceTab: View {
    let title: String
    let on: Bool
    var dot: Color?
    var marked = false
    let pick: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 6, height: 6).accessibilityHidden(true) }
                Text(title).fontWeight(on ? .semibold : .regular)
            }
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 10).frame(height: 24)
            .background(on ? AnyShapeStyle(.quaternary) : AnyShapeStyle(over ? ChatColumn.well : .clear), in: Capsule()).contentShape(Capsule())
            .overlay { if marked { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
        }
        .buttonStyle(.plain).foregroundStyle(on ? .primary : ChatInk.secondary)
        .onHover { over = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Side by side, in as many lines as it takes.
struct ChoiceFlow: Layout {
    var spacing: CGFloat = 2
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(proposal.width ?? .infinity, subviews)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
    private func places(_ most: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var at = CGPoint.zero, tall: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if at.x > 0, at.x + size.width > most { at = CGPoint(x: 0, y: at.y + tall + spacing); tall = 0 }
            defer { at.x += size.width + spacing; tall = max(tall, size.height) }
            return CGRect(origin: at, size: size)
        }
    }
}
