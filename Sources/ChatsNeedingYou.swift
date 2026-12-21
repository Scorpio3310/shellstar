/// Window › Next Chat Needing You (⌥⌘A): the next chat whose mark asks for the person, as the sidebar draws it
/// (`SidebarMark`): one whose turn finished while nobody looked, one that waits for an approval, a question or a bell,
/// one that may be going in circles, and one that stopped. A mark of a chat that was not looked at goes once it is shown
/// (`OpenChats.seen`), as it always has.
extension SidebarMood {
    @MainActor static func needsYou(_ chat: OpenChat) -> Bool {
        chat.attention || of(chat).needs
    }
}

extension PickerState {
    /// The first chat after the one shown, in the order of Show Next Chat, that needs the person. Nil when none but the
    /// one shown does.
    var nextNeeding: OpenChat? {
        let chats = terminals.chats
        let start = chats.firstIndex { $0.id == terminals.shownID }.map { $0 + 1 } ?? 0
        let order = chats.indices.map { chats[(start + $0) % chats.count] }
        return order.first { $0.id != terminals.shownID && SidebarMood.needsYou($0) }
    }
}
