import SwiftUI

/// A switch or a choice in a menu, with a second line that says what it means. macOS 26 keeps the room of a switch's second
/// line and draws nothing there, so on it the line is an item of its own under the switch. A check (`headerMenus`) finds a
/// `Toggle` with two lines that is not made with this.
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
