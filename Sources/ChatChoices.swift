import SwiftUI

// What a chat runs on, as buttons under its field: the harness, the model, how hard it thinks, and the mode. They are one
// piece of code for a project's page, where they are the project's own and hold for its next chats, and for the composer of
// every chat, where the harness stays what it is. The first three open a panel each (HarnessPanel.swift, ModelPanel.swift,
// EffortPanel.swift).

/// Which panel of a field is open, and where the arrow keys are in it. The page has one, and each conversation has its own.
@MainActor @Observable final class ChoicePanels {
    /// Those of the field, and on a page those of the tray under it.
    enum Panel: Equatable {
        case harness, model, effort, folder, network, check

        /// The place of the tray that it hangs on.
        var setting: ProjectSetting.Kind? { switch self { case .folder: .fence; case .network: .network; case .check: .check; default: nil } }
        /// The others have their window alone.
        init?(_ setting: ProjectSetting.Kind) { switch setting { case .fence: self = .folder; case .network: self = .network; case .check: self = .check; default: return nil } }
    }
    var open: Panel? { didSet { if open != oldValue { (spot, find, asked, last, more) = (nil, "", [], [:], false) } } }
    /// Where the arrow keys are. Nil in the model's panel: in its search field.
    var spot: ChoiceSpot?
    /// What the models are searched for. Another word begins at the top again.
    var find = "" { didSet { if find != oldValue { spot = nil } } }
    /// The engines that the person had asked for their models while the panel is open: those on another computer, which it asks
    /// for nothing by itself.
    var asked: Set<EngineKind> = []
    /// On a page: the model the project had last on each engine.
    var last: [EngineKind: String] = [:]
    /// More Harnesses… is open.
    var more = false

    /// For the popover of one of the three.
    func shows(_ panel: Panel) -> Binding<Bool> {
        Binding { self.open == panel } set: { if $0 { self.open = panel } else if self.open == panel { self.open = nil } }
    }
    func toggle(_ panel: Panel) { open = open == panel ? nil : panel }
}

/// A row, a button or a switch of a panel, for the arrow keys.
struct ChoiceSpot: Equatable {
    /// `engine`: what an engine that isn't just running has for a button. `memory`: Load or Unload in a model's row.
    enum Area: Equatable { case harness, more, engine, model, memory, effort, ultracode, folder }
    var area: Area
    var id = ""
}

/// What the buttons say, worked out apart from the views.
struct ChatChoicesSaid: Equatable {
    var harness: String
    /// The harness can be chosen: on a project's page. A chat stays with its own from its first message on.
    var chooses: Bool
    var model: String
    /// The model's engine, for the pointer and for VoiceOver. The button has no room for it, and the panel says it.
    var engine: String
    /// How the model is.
    var word: ModelWord
    /// How hard it thinks. Nil where nothing is written, and where a chat begins in a terminal: the harness asks there itself.
    var effort: EffortChoices?
    var badges: [ModelProfile.Badge] = []
    /// There is none, or it can't run here.
    var harnessMissing = false
    /// The harness changes its model only with its next start.
    var fixed = false

    @MainActor init(_ state: PickerState, chat: OpenChat?, conversation: ChatSessionController?, page: Bool, terminal: Bool = false) {
        chooses = page
        word = .of(state, page ? nil : chat)
        if page {
            harness = state.harness.name
            let id = state.chosen?.id ?? state.modelID
            model = id.isEmpty ? "Choose a Model" : id
            engine = state.projectEngine.name
            harnessMissing = !state.harness.usable
        } else {
            harness = conversation.map { state.harness($0.harness).name } ?? chat?.harness.name ?? ""
            let id = conversation?.model ?? chat?.model ?? ""
            model = id.isEmpty ? "Choose a Model" : id
            engine = (chat?.engine ?? state.engine).name
            fixed = conversation.map { !$0.capabilities.modelSwitch && $0.runningEngine != nil } ?? false
        }
        guard let conversation else { return }
        if !terminal { effort = EffortChoices(state, conversation, chat: page ? nil : chat) }
        // On a page the panel says it all in words, and the line under the field what is wrong.
        guard !page, let chat, !conversation.model.isEmpty else { return }
        badges = ChatModelMenu.telling(state.profile(of: chat, model: conversation.model).badges, counted: state.statusBar(under: chat, says: .context),
                                       small: state.contextGap(of: chat) != nil || state.contextShortfall(of: chat) != nil)
    }
}

/// How much of their words the buttons have room for. In a narrow column the model's name is cut in its middle first, then the
/// quiet word after it goes, which its sign says too. Then, on a page, the mode is its symbol and the harness its own; in a chat
/// the harness, which is only said there, goes before the mode's name. Then the effort is one word, the button at the end has
/// none, and at the last the effort is its symbol.
/// The buttons themselves always stay, and so do Stop, Send and a mode's mark.
///
/// Worked out from the row's measured width, and not left to `ViewThatFits`: that made the whole row anew with every word that
/// came in while a reply streamed.
struct ChatChoicesRoom: Equatable {
    enum Effort: Equatable { case whole, least, sign }
    /// The quiet word after the model's name: "not loaded".
    var state = true
    var mode = true
    var harness = true
    var effort = Effort.whole
    /// The button at the end has its word.
    var word = true

    /// Add Files, and what stands between the buttons.
    static let adding: CGFloat = 38
    /// Stop, the longest word and Send, and without the word. The longest, whatever stands there now: nothing gives way with the
    /// first key that is typed.
    static let ending: CGFloat = 157, least: CGFloat = 68
    /// The least the model's name is cut to before anything else goes.
    static let cut: CGFloat = 88

    /// How wide each part is. `model`: the button without the name in it. `state`: the quiet word after the name.
    struct Parts: Equatable {
        var name, model, state: CGFloat
        var mode: CGFloat = 0, symbol: CGFloat = 0
        /// The harness's button with its name, and without. In a chat, where it is only said, nothing stays of it.
        var harness: CGFloat = 0, sign: CGFloat = 0
        /// The effort's, with all it says, with one word and with its symbol alone. Nothing where there is none.
        var effort: CGFloat = 0, level: CGFloat = 0, gauge: CGFloat = 0
        /// The button at the end can have a word: in a chat, not on a page.
        var words = true
    }

    static func of(_ width: CGFloat, _ parts: Parts) -> ChatChoicesRoom {
        let narrow = ChatChoicesRoom(state: false, mode: false, harness: false)
        let steps = [ChatChoicesRoom(), .init(state: false), parts.words ? .init(state: false, harness: false) : .init(state: false, mode: false), narrow,
                     .init(state: false, mode: false, harness: false, effort: .least)]
            + (parts.words ? [.init(state: false, mode: false, harness: false, effort: .least, word: false)] : [])
            + [.init(state: false, mode: false, harness: false, effort: .sign, word: !parts.words)]
        return steps.first { step in
            let end = step.word && parts.words ? ending : least
            let effort = step.effort == .whole ? parts.effort : step.effort == .least ? parts.level : parts.gauge
            let left = width - adding - end - parts.model - (step.state ? parts.state : 0) - (step.mode ? parts.mode : parts.symbol) - (step.harness ? parts.harness : parts.sign) - effort
            return left >= min(parts.name, cut)
        } ?? steps.last!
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
        var parts = ChatChoicesRoom.Parts(name: Label.wide(said.model), model: ModelLabel.around(said.word.sign, badges: said.badges.count), state: said.word.width > 0 ? said.word.width + 5 : 0,
                                          mode: mode.map { Label.width($0.title, mark: $0.mark) + 2 } ?? 0, symbol: mode.map { Label.width(nil, mark: $0.mark) + 2 } ?? 0,
                                          harness: Label.width(said.harness, opens: said.chooses) + 2, sign: said.chooses ? Label.width(nil) + 2 : 0, words: word ?? !said.chooses)
        if let effort = said.effort {
            let opens = effort.none == nil
            (parts.effort, parts.level, parts.gauge) = (Label.width(effort.said(), opens: opens) + 2, Label.width(effort.said(least: true), opens: opens) + 2, Label.width(nil, opens: opens) + 2)
        }
        return parts
    }
    private var panels: ChoicePanels { page == nil ? conversation?.panels ?? state.drafts.panels : state.drafts.panels }

    var body: some View {
        let said = ChatChoicesSaid(state, chat: chat, conversation: conversation, page: page != nil, terminal: page?.terminal == true)
        HStack(spacing: 2) {
            if said.chooses { chooser(said).layoutPriority(1) } else if room.harness { HarnessSaid(name: said.harness).layoutPriority(1) }
            model(said)
            if let effort = said.effort, let conversation {
                EffortButton(state: state, chat: page == nil ? chat : nil, conversation: conversation, choices: effort, panels: panels, room: room.effort).layoutPriority(1)
            }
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
        .help("\(said.harness) works in \(Self.whose(state))")
        .accessibilityLabel("Harness").accessibilityValue(said.harness)
    }

    private func model(_ said: ChatChoicesSaid) -> some View {
        let words = conversation.map { ChatModelMenu.spoken(state, chat, $0) }.flatMap { $0.isEmpty ? nil : $0 } ?? said.model
        return Button { panels.toggle(.model) } label: {
            ModelLabel(name: said.model, word: said.word, says: room.state, badges: said.badges)
                .background(panels.open == .model ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        }
        .buttonStyle(ProjectChoiceStyle())
        .fixedSize(horizontal: false, vertical: true)
        .disabled(said.fixed)
        // It hangs on the button's beginning, which stays: the end moves with what the button says while a model loads.
        .background(alignment: .leading) {
            Color.clear.frame(width: 140)
                .panel(isPresented: panels.shows(.model), arrowEdge: page == nil ? .top : .bottom) { ModelPanel(state: state, chat: page == nil ? chat : nil, conversation: conversation, panels: panels) }
        }
        .help(Self.help(said, for: Self.whose(state)))
        .accessibilityLabel("Model").accessibilityValue([words, said.word.spoken, "on " + said.engine].filter { !$0.isEmpty }.joined(separator: ", "))
        .task(id: chat.flatMap { state.listing($0) }) { if let chat { await state.keepList(for: chat) } }
    }

    /// Whose chats a page's choices are for.
    private static func whose(_ state: PickerState) -> String { LooseChats.is(state.path) ? "new chats without a project" : "this project’s new chats" }
    static func help(_ said: ChatChoicesSaid, for whose: String = "this project’s new chats") -> String {
        guard !said.fixed else { return "\(said.harness) changes its model when it starts again" }
        guard !said.word.warns else { return said.word.help }
        return "\(said.model) on \(said.engine)" + (said.chooses ? ", for " + whose : ", for the next message")
            + (said.badges.contains { $0.kind == .blind } ? ". This one can’t see pictures" : "")
            + (said.word.help.isEmpty ? "" : "\n" + said.word.help)
    }
}

/// The model's button: how it is, its name, and a quiet word where the sign alone would leave a question.
struct ModelLabel: View {
    let name: String
    let word: ModelWord
    /// There is room for the word.
    var says = true
    var badges: [ModelProfile.Badge] = []

    /// All of the button but the name and the word: the padding, the sign and the arrows with their gaps, and the badges.
    static func around(_ sign: ModelWord.Sign, badges: Int) -> CGFloat {
        ChatMenuLabel.padding * 2 + (sign.width > 0 ? sign.width + 5 : 0) + 5 + 9 + (badges > 0 ? CGFloat(badges) * 18 + 5 : 0)
    }

    var body: some View {
        HStack(spacing: 5) {
            if word.sign != .unknown { ModelSignView(sign: word.sign) }
            // A long name keeps its start and its end: models of one family differ there.
            Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(word.warns ? ChatInk.warning : .primary)
            if says {
                if let loads = word.loads {
                    // It counts down, so it is drawn again every second, in the room of the longest it says.
                    TimelineView(.periodic(from: .now, by: 1)) { context in Text(loads.words(at: context.date)).monospacedDigit() }.lineLimit(1).fixedSize()
                } else if let word = word.word { Text(word).lineLimit(1).fixedSize() }
            }
            if !badges.isEmpty { ChatModelBadges(badges: badges) }
            ChatMenuLabel.arrows
        }
        .font(.system(size: ChatMenuLabel.size)).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, ChatMenuLabel.padding).frame(height: ChatMenuLabel.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
        .padding(.horizontal, ChatMenuLabel.padding).frame(height: ChatMenuLabel.height).fixedSize()
        .foregroundStyle(ChatInk.secondary).contentShape(Rectangle())
        .help(Self.why(name))
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("Harness").accessibilityValue(name).accessibilityHint("A chat stays with its harness")
    }
}

/// A button of the field, in the page's ink, with a ground under the pointer.
struct ProjectChoiceStyle: ButtonStyle {
    /// How much of it shows, where that isn't by whether it can be pressed: a button that waits for a moment stays as it is.
    var shows: Double?
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, shows: shows) }
    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let shows: Double?
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .background(enabled && (over || configuration.isPressed) ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                .opacity(shows ?? (enabled ? 1 : 0.6))
                .onHover { over = $0 }
        }
    }
}

/// What the panels share: a row that is a button, the heading over a list and the line between two parts.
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

/// A row of the model's and of the effort's panel: the mark of the one that is chosen before its name, and what else is said at
/// its end.
struct ChoiceLine<End: View>: View {
    let name: String
    /// Under the name.
    var line: String?
    var chosen = false
    /// Grey: it can't be had.
    var off = false
    var cloud = false
    /// The arrow keys are here.
    var marked = false
    @ViewBuilder let end: End
    let pick: () -> Void
    @State private var here = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(chosen ? 1 : 0).frame(width: 12).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(off ? ChatInk.secondary : .primary)
                        if cloud { Image(systemName: "cloud").font(.system(size: 11)).foregroundStyle(ChatInk.secondary).accessibilityHidden(true) }
                    }
                    if let line { Text(line).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.tail) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                end
            }
            .padding(.horizontal, 9).frame(minHeight: line == nil ? 26 : 41)
            .background(here && !off || marked ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { if marked { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle()).disabled(off)
        .onHover { here = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A small button in a row or beside a heading of the panel.
struct ChoiceActStyle: ButtonStyle {
    var marked = false
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration, marked: marked) }
    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        let marked: Bool
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.system(size: 11.5)).lineLimit(1).fixedSize().foregroundStyle(.primary)
                .padding(.horizontal, 9).frame(height: 20)
                .background(Color.primary.opacity(configuration.isPressed ? 0.28 : over && enabled ? 0.22 : 0.13), in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .overlay { if marked { RoundedRectangle(cornerRadius: 5.5, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                .opacity(enabled ? 1 : 0.4).contentShape(Rectangle())
                .onHover { over = $0 }
        }
    }
}
