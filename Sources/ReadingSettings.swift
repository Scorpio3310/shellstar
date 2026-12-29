import SwiftUI

// The section Reading of Settings › Chats: the two styles of the model's words side by side, each with the same short reply as
// a chat would show it.

enum ReadingSettings {
    static let section = "Reading"
    /// What the choice is kept as, in a file of its own.
    static let file = "reading"

    static let row = SettingText(id: file, pane: .chats, section: section, title: section,
                                 detail: "How the model's words look in the Chat view.",
                                 help: "Both have the same room between the parts, so a change moves nothing. Open chats follow at once. Their size is Settings › Terminal › Text Size, or ⌘+ and ⌘−.",
                                 keywords: ["font", "text", "style", "spacing", "line height", "density", "compact", "colour", "color", "readability", "plain", "headings", "Markdown", "code"])

    /// The reply in both cards. Made up.
    static let sample = """
        ### What was wrong

        - **The total was a cent too high.**
          Each line was rounded in `orderTotal`, and then the sum. Now it is rounded once.
        - **Two smaller things:**
          - `ROAST3` is `ROAST5` now.
          - The test is in [cart.js](https://example.com/cart.js).
        """
}

extension ChatReading {
    var name: String { self == .plain ? "Plain" : "Colour" }
    /// What it is, in a line.
    var line: String { self == .plain ? "One ink, code on a soft ground." : "Headings and code in colour, as in a terminal." }
}

/// The row: a card for each style. A click chooses it, and so do the arrow keys once Tab has come to the row.
struct ReadingSettingLine: View {
    let state: PickerState
    let text: SettingText
    @FocusState private var keyed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title)
                Text(text.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .help(text.help)
            HStack(alignment: .top, spacing: 14) {
                ForEach(ChatReading.allCases, id: \.self) { reading in
                    ReadingCard(reading: reading, chosen: state.reading == reading, keyed: keyed && state.reading == reading) { state.setReading(reading) }
                }
            }
            .focusable(interactions: .edit)
            .focused($keyed)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { press in
                guard let next = Self.chosen(by: press.key) else { return .ignored }
                state.setReading(next)
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(text.title)
        }
        .padding(.vertical, 2)
    }

    /// What an arrow key chooses: the card on its side.
    static func chosen(by key: KeyEquivalent) -> ChatReading? {
        switch key {
        case .leftArrow, .upArrow: .plain
        case .rightArrow, .downArrow: .colour
        default: nil
        }
    }
}

/// A style as a chat has it, small, with its name and what it is.
struct ReadingCard: View {
    let reading: ChatReading
    let chosen: Bool
    /// The arrow keys go to the row, and this one is chosen.
    var keyed = false
    let choose: () -> Void

    /// How tall the picture is, and the size of its words.
    static let tall: CGFloat = 176, words: CGFloat = 10

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 8) {
                ChatMarkdownView(text: ReadingSettings.sample)
                    .environment(\.chatType, ChatType(words: Self.words, reading: reading))
                    .environment(\.chatPictured, true)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: Self.tall, maxHeight: Self.tall, alignment: .topLeading)
                    .background(ChatColumn.page)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(chosen ? Color.accentColor : ChatColumn.line, lineWidth: chosen ? 2 : 1) }
                    .background { if keyed { shape.inset(by: -3).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3) } }
                    .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(chosen ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(reading.name).fontWeight(.medium)
                        Text(reading.line).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(reading.name + ". " + reading.line)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

extension EnvironmentValues {
    /// The words are a picture of themselves, as in Settings: not to be selected, and nothing in them to be clicked.
    @Entry var chatPictured = false
}
