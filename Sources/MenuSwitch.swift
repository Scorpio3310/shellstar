import SwiftUI

// Items of a menu with a second line that says what they mean. macOS 26 keeps the room of that line and draws nothing there,
// so on it the line is an item of its own under them. A check (`headerMenus`) finds a switch or a button with two lines that
// is not made with these.

/// A switch or a choice.
struct MenuSwitch: View {
    let title: Text
    let note: String?
    @Binding var on: Bool
    let off: Bool, apart: Bool

    /// `title`: with symbols in it, as a model's badges.
    init(_ title: Text, note: String?, on: Binding<Bool>, off: Bool = false, apart: Bool = HeaderRoom.wide) {
        self.title = title
        self.note = note
        _on = on
        self.off = off
        self.apart = apart
    }
    init(title: String, note: String?, on: Binding<Bool>, off: Bool = false, apart: Bool = HeaderRoom.wide) {
        self.init(Text(title), note: note, on: on, off: off, apart: apart)
    }

    var body: some View {
        Toggle(isOn: $on) {
            title
            if let note, !apart { Text(note) }
        }
        .disabled(off)
        if let note, apart { Text(note) }
    }
}

/// A button. One that is off with the reason under a `Label`, as in `GitMenuItems`, has its line on macOS 26 too.
struct MenuButton: View {
    let title: String
    let note: String?
    var off = false
    var apart = HeaderRoom.wide
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
            if let note, !apart { Text(note) }
        }
        .disabled(off)
        if let note, apart { Text(note) }
    }
}
