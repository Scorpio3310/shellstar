import SwiftUI

// Items of a menu with a second line that says what they mean. SwiftUI hands that line over as the item's subtitle.
//
// macOS 26 leaves it out, room and all, once the item's title has a style of its own, and gives every title one with the
// second time a menu opens: so there both lines are the title. macOS 27 keeps the room, but under a title with symbols in it
// the line shows only once the pointer has been over the item. A title of plain words has its line from the start: so these
// take no other. A check (`headerMenus`) finds a switch or a button with two lines that is not made with these.

/// The label of such an item.
struct MenuLines: View {
    let title: String
    let note: String?
    var symbol: String?
    var joined = HeaderRoom.wide

    /// The second line of a joined title. It has no colour of its own: macOS 26 draws a coloured one as pale as what can't be
    /// had, 2:1 on a dark menu, and one without in the title's ink, white on the chosen item and dimmed on one that is off.
    static func line(_ note: String) -> AttributedString {
        var line = AttributedString(note)
        line.font = .system(size: 11)
        return line
    }

    /// How wide a second line may be before macOS breaks it, and gives what is left a whole line of the title's height.
    static let widest: CGFloat = 272
    static func wide(_ note: String) -> CGFloat { ceil((note as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width) }
    /// A harness's own words for one of its modes, cut after a word where they are longer. The app's own fit as they are.
    static func fit(_ note: String) -> String {
        guard wide(note) > widest else { return note }
        var words = note.split(separator: " ")
        while words.count > 1, wide(words.joined(separator: " ") + "…") > widest { words.removeLast() }
        return words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters) + "…"
    }

    var body: some View {
        let first = if joined, let note { Text("\(Text(verbatim: title))\n\(Text(Self.line(note)))") } else { Text(verbatim: title) }
        if let symbol { Label { first } icon: { Image(systemName: symbol) } } else { first }
        if let note, !joined { Text(note) }
    }
}

/// A switch or a choice.
struct MenuSwitch: View {
    let title: String
    var symbol: String?
    let note: String?
    @Binding var on: Bool
    var off = false
    var joined = HeaderRoom.wide

    var body: some View {
        Toggle(isOn: $on) { MenuLines(title: title, note: note, symbol: symbol, joined: joined) }.disabled(off)
    }
}

/// A button.
struct MenuButton: View {
    let title: String
    var symbol: String?
    let note: String?
    var off = false
    var joined = HeaderRoom.wide
    let action: () -> Void

    var body: some View {
        Button(action: action) { MenuLines(title: title, note: note, symbol: symbol, joined: joined) }.disabled(off)
    }
}
