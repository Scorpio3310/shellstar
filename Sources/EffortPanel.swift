import SwiftUI

// How hard the model thinks, in a button of its own beside the model's: on a project's page for the chat that begins there, and
// in a chat for its next message. It says the level in words and stays in its place, grey with the reason in its help where there
// is nothing to choose. Claude Code's Ultracode is under the levels in its panel.

/// What the button and its panel say, worked out apart from the views so that the checks can read it.
struct EffortChoices: Equatable {
    struct Row: Equatable, Identifiable {
        /// The level. Empty: the harness's own, which it doesn't name.
        var id: String
        var title: String
        var on = false
        /// At the end of the row: that it is the harness's own, or the quickest or the slowest.
        var note = ""
    }
    var rows: [Row] = []
    /// Under the levels: what another one costs, or that the others are not known yet.
    var cost: String?
    /// Whether it is on. Nil where the harness has none.
    var ultracode: Bool?
    var splits = ""
    /// Why Ultracode can't be turned on. It is there all the same, where the harness would have it.
    var needs: String?
    /// Why there is nothing to choose. The button is grey then, in its place.
    var none: String?
    /// The harness is on its way up, and takes no other level until it is there.
    var waits: String?

    /// The first Claude Code that has Ultracode as a switch.
    static let splitsSince = "2.1.284"

    @MainActor init(_ state: PickerState, _ conversation: ChatSessionController, chat: OpenChat?) {
        let name = state.harness(conversation.harness).name, model = chat.map { state.catalog(of: $0).model(conversation.model) } ?? state.chosen
        let local = (chat?.engine ?? state.engine).local && model?.cloud != true
        // A later version of a harness may offer what the app knows none of: then its own word counts.
        let has = ChatCapabilities.standard(conversation.harness).effort || conversation.capabilities.effort
        let choices = has ? conversation.effortChoices : []
        let notes = ChatEffort.notes(choices, thinks: conversation.thinks(conversation.model) != false)
        rows = zip(choices, notes).map { Row(id: $0.id ?? "", title: $0.title, on: $0.on, note: $1) }
        cost = rows.count == 1 ? "The others are here once \(name) runs" : rows.isEmpty ? nil : ChatEffort.again(turns: conversation.turns.count, local: local)
        ultracode = conversation.ultracode
        splits = ChatEffort.splits(here: local)
        if ultracode == nil, conversation.harness == Harness.standard, let installed = state.installedVersions[Harness.standard], HarnessVersion.newer(Self.splitsSince, than: installed) {
            needs = "Needs \(name) \(Self.splitsSince) or later"
        }
        if rows.isEmpty, ultracode == nil {
            none = !has ? "\(name) has no effort levels"
                : conversation.model.isEmpty ? "Choose a model first"
                : conversation.lacksEfforts ? "This model has no effort levels"
                : ChatEffort.Owns.anyTells(conversation.harness, conversation.model, thinks: conversation.thinks(conversation.model)) ? "Known after a first chat with \(name)"
                : "Known once \(name) has run with this model"
        }
        if conversation.effortWaits { waits = "\(name) is starting" }
    }

    /// What the button says: "High", "Max · Ultracode". `least`: one word, for the narrowest column.
    func said(least: Bool = false) -> String {
        Self.said(none == nil ? rows.first(where: \.on).map { ["", ChatEffort.own].contains($0.id) ? "Default Effort" : $0.title } : nil, ultracode: ultracode == true, least: least)
    }
    static func said(_ level: String?, ultracode: Bool, least: Bool) -> String {
        guard ultracode else { return level ?? "Effort" }
        return least ? level ?? "Ultra" : [level, ChatEffort.ultracode].compactMap { $0 }.joined(separator: " · ")
    }
    func help(chooses: Bool) -> String {
        if let why = none ?? waits { return why }
        let level = rows.first(where: \.on), usual = level?.note == "usual" ? ", as usual" : ""
        return [level.map { "Thinks at the effort \($0.title)" + usual }, ultracode == true ? "Ultracode is on" : nil].compactMap { $0 }.joined(separator: ". ")
            + (chooses ? ", for the chat that begins here" : ", for the next message")
    }

    /// Up and down through the levels to Ultracode, for the arrow keys. Without a place yet it is the level that is on.
    func moved(_ spot: ChoiceSpot?, down: Int) -> ChoiceSpot? {
        let all = rows.map { ChoiceSpot(area: .effort, id: $0.id) } + (ultracode == nil ? [] : [ChoiceSpot(area: .ultracode)])
        guard let spot, let at = all.firstIndex(of: spot) else { return rows.first(where: \.on).map { ChoiceSpot(area: .effort, id: $0.id) } ?? all.first }
        return all[min(max(at + down, 0), all.count - 1)]
    }
}

/// The button.
struct EffortButton: View {
    let state: PickerState
    /// Nil on a project's page.
    let chat: OpenChat?
    let conversation: ChatSessionController
    let choices: EffortChoices
    let panels: ChoicePanels
    var room = ChatChoicesRoom.Effort.whole

    var body: some View {
        let off = choices.none != nil || choices.waits != nil
        Button { panels.toggle(.effort) } label: {
            ChatMenuLabel(title: room == .sign ? nil : choices.said(least: room == .least), symbol: Self.symbol, ink: .primary, opens: choices.none == nil)
                .background(panels.open == .effort ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        }
        .buttonStyle(ProjectChoiceStyle(shows: choices.none == nil ? 1 : 0.45)).fixedSize()
        .disabled(off)
        .panel(isPresented: panels.shows(.effort), arrowEdge: chat == nil ? .bottom : .top) { EffortPanel(state: state, chat: chat, conversation: conversation, panels: panels) }
        .help(choices.help(chooses: chat == nil))
        .accessibilityLabel("Effort").accessibilityValue(choices.none ?? choices.said())
    }
    static let symbol = "gauge.with.dots.needle.50percent"
}

/// The panel. A level chooses and closes it, as a menu does; Ultracode is a switch and leaves it open.
struct EffortPanel: View {
    let state: PickerState
    let chat: OpenChat?
    let conversation: ChatSessionController
    let panels: ChoicePanels
    static let width: CGFloat = 288

    var body: some View {
        let choices = EffortChoices(state, conversation, chat: chat)
        VStack(alignment: .leading, spacing: 0) {
            if !choices.rows.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(choices.rows) { row in
                        ChoiceLine(name: row.title, chosen: row.on, marked: panels.spot == .init(area: .effort, id: row.id)) {
                            if !row.note.isEmpty { Text(row.note).font(.system(size: 11)).foregroundStyle(ChatInk.secondary) }
                        } pick: { state.choose(effort: row, conversation, panels) }
                    }
                    if let cost = choices.cost {
                        Text(cost).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 29).padding(.trailing, 9).padding(.top, 4).padding(.bottom, 3)
                    }
                }
                .padding(6)
            }
            if choices.ultracode != nil || choices.needs != nil {
                if !choices.rows.isEmpty { ChoiceLook.line }
                splits(choices)
            }
        }
        .font(.system(size: 13)).frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel("Effort")
    }

    /// A switch and no level: it is on at any of them.
    private func splits(_ choices: EffortChoices) -> some View {
        Toggle(isOn: Binding { choices.ultracode == true } set: { state.choose(ultracode: $0, conversation) }) {
            VStack(alignment: .leading, spacing: 1) {
                Text(ChatEffort.ultracode).foregroundStyle(choices.needs == nil ? .primary : ChatInk.secondary)
                Text(choices.needs ?? choices.splits).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch).controlSize(.mini).disabled(choices.needs != nil)
        .accessibilityLabel(ChatEffort.ultracode).accessibilityHint(choices.needs ?? choices.splits)
        .padding(.leading, 35).padding(.trailing, 13).padding(.vertical, 8)
        .overlay { if panels.spot?.area == .ultracode { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5).padding(4) } }
    }
}

extension PickerState {
    /// The effort's button as it stands, for its key and its place in the menu. Nil where there is none, as on the page of a
    /// project whose chats open in a terminal.
    var effortAtHand: EffortChoices? {
        guard screen == .projects else { return nil }
        let chat = terminals.shown
        guard chat != nil || selected != nil && available(path), let conversation = chat == nil ? draft?.conversation : chat?.conversation else { return nil }
        return ChatChoicesSaid(self, chat: chat, conversation: conversation, page: chat == nil, terminal: chat == nil && opensInTerminal).effort
    }
    /// One that is on already closes the panel as well.
    func choose(effort row: EffortChoices.Row, _ conversation: ChatSessionController?, _ panels: ChoicePanels) {
        panels.open = nil
        guard let conversation, !row.on else { return }
        Task { await conversation.asked { try await conversation.setEffort(row.id.isEmpty ? nil : row.id) } }
    }
    func choose(ultracode on: Bool, _ conversation: ChatSessionController?) {
        guard let conversation else { return }
        Task { await conversation.asked { try await conversation.setUltracode(on) } }
    }
}
