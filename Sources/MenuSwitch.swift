import SwiftUI

// Items of a menu with a second line that says what they mean. SwiftUI hands that line over as the item's subtitle, which
// macOS leaves out, room and all, once the item's title has a style of its own. macOS 26 gives every title one with the
// second time a menu opens, so there both lines are the title. On macOS 27 a title of plain words has none, and these take no
// other: a symbol in a title is a style. A check (`headerMenus`) finds a switch or a button with two lines that is not made
// with these.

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

    var body: some View {
        let first = if joined, let note { Text("\(Text(verbatim: title))\n\(Text(Self.line(note)))") } else { Text(verbatim: title) }
        if let symbol { Label { first } icon: { Image(systemName: symbol) } } else { first }
        if let note, !joined { Text(note) }
    }
}

/// A switch or a choice.
struct MenuSwitch: View {
    let title: String
    let note: String?
    @Binding var on: Bool
    var off = false
    var joined = HeaderRoom.wide

    var body: some View {
        Toggle(isOn: $on) { MenuLines(title: title, note: note, joined: joined) }.disabled(off)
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
