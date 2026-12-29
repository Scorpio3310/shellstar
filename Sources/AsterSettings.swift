import AppKit
import SwiftUI

// The section Aster of Settings › Appearance: whether it stands in the Chat view, whether a small star stands there for each agent, and
// whether it moves.

enum AsterSettings {
    static let section = "Aster"
    /// What each is kept as, in a file of its own: on, unless that says off.
    static let shows = "aster", agents = "aster-agents", moves = "aster-moves"

    static let rows: [SettingText] = [
        SettingText(id: shows, pane: .appearance, section: section, title: "Show Aster in the Chat View",
                    detail: "A small star over the field that shows what the chat is doing.",
                    help: "Aster stands at the right over the field and shows what the chat does: it thinks, reads, edits, runs a command, waits for you or has finished its turn. The chat says all of it in words too. Right-click it to hide it.",
                    keywords: ["mascot", "character", "pet", "star", "animation", "motion", "agents", "distracting", "hide", "chats"]),
        SettingText(id: agents, pane: .appearance, section: section, title: "Show a Small Star for Each Agent",
                    detail: "While agents work, up to five small stars stand beside Aster.",
                    help: "Each small star is a subagent at work, and a number says how many more there are. One that asks you something has an orange mark, and one that failed is grey for a moment. Without them Aster still looks after the agents while the chat waits for them.",
                    keywords: ["mascot", "subagents", "animation", "motion", "hide", "chats"]),
        SettingText(id: moves, pane: .appearance, section: section, title: "Let Aster Move",
                    detail: "When off, Aster stands still and only its picture changes.",
                    help: "When off, nothing about it moves: it doesn't hop, and nothing comes or goes step by step. The orange mark as it waits for you and the green tick still show. With Reduce Motion or in Low Power Mode it stands still either way.",
                    keywords: ["mascot", "star", "motion", "animation", "animate", "still", "Reduce Motion", "distracting", "agents", "energy", "chats"]),
    ]
    /// The last row while macOS has Reduce Motion on.
    static func still(_ text: SettingText) -> SettingText {
        var text = text
        text.detail = "Reduce Motion is on in System Settings, so Aster stands still."
        return text
    }
}

/// One of the three. With the first one off the other two are faint and keep what they were.
struct AsterSettingLine: View {
    let state: PickerState
    let text: SettingText
    /// Whether macOS has Reduce Motion on. The checks say it; else it is as the Mac has it, live.
    var reduced: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduces

    var body: some View {
        switch text.id {
        case AsterSettings.shows:
            HStack(spacing: 12) {
                AsterPortrait()
                line(text, Binding(get: { state.aster }, set: state.setAster))
            }
        case AsterSettings.agents:
            line(text, Binding(get: { state.asterAgents }, set: state.setAsterAgents), enabled: state.aster)
        default:
            let still = reduced ?? reduces
            // It shows how it is: with Reduce Motion it doesn't move. What was chosen is kept.
            line(still ? AsterSettings.still(text) : text, Binding(get: { state.asterMoves && !still }, set: state.setAsterMoves), enabled: state.aster && !still)
        }
    }
    private func line(_ text: SettingText, _ isOn: Binding<Bool>, enabled: Bool = true) -> some View {
        SettingLine(text: text, enabled: enabled) { Toggle(text.title, isOn: isOn).labelsHidden() }
    }
}

/// Aster itself, small and still: as it rests.
struct AsterPortrait: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let (wide, high) = (AsterArt.starWide, AsterArt.starHigh)
        if let picture = AsterFilm.still(.rests).part(0, AsterArt.high - high, wide, high).image(AsterInk(dark: scheme == .dark, strong: contrast == .increased)) {
            Image(decorative: picture, scale: 1).interpolation(.none).resizable().frame(width: CGFloat(wide), height: CGFloat(high))
        }
    }
}
