import SwiftUI

// Items of a menu with a second line that says what they mean. SwiftUI hands that line over as the item's subtitle, which
// macOS 26 leaves out, room and all, once the item's title has a style of its own, and that comes with the second time a menu
// opens. So there both lines are the title. A check (`headerMenus`) finds a switch or a button with two lines that is not made
// with these.

/// The label of such an item.
struct MenuLines: View {
    let title: Text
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
        let first = if joined, let note { Text("\(title)\n\(Text(Self.line(note)))") } else { title }
        if let symbol { Label { first } icon: { Image(systemName: symbol) } } else { first }
        if let note, !joined { Text(note) }
    }
}

/// A switch or a choice.
struct MenuSwitch: View {
    let title: Text
    let note: String?
    @Binding var on: Bool
    let off: Bool, joined: Bool

    /// `title`: with symbols in it, as a model's badges.
    init(_ title: Text, note: String?, on: Binding<Bool>, off: Bool = false, joined: Bool = HeaderRoom.wide) {
        self.title = title
        self.note = note
        _on = on
        self.off = off
        self.joined = joined
    }
    init(title: String, note: String?, on: Binding<Bool>, off: Bool = false, joined: Bool = HeaderRoom.wide) {
        self.init(Text(title), note: note, on: on, off: off, joined: joined)
    }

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
        Button(action: action) { MenuLines(title: Text(title), note: note, symbol: symbol, joined: joined) }.disabled(off)
    }
}
