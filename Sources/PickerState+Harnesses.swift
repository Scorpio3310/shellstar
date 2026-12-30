import SwiftUI

/// What the window does about a harness's version: the line under Harness on a project's page, a harness that the Chat
/// view could not follow, and the way on from its card.
extension PickerState {
    /// The line for the shown project's harness. `upgrade` is its newer version, where it can run here.
    func harnessNote(_ upgrade: Upgrade?) -> HarnessNote? {
        HarnessNote.of(tool, installed: installedVersions[tool], upgrade: upgrade, held: unreadHarnesses.holds(tool, installed: installedVersions[tool]))
    }
    func harnessNoteHelp(_ note: HarnessNote) -> String {
        switch note {
        case .newer: "You have \(installedVersions[tool] ?? "another version"). A harness that \(engine.name) starts does not update itself."
        case .old: "\(harness.name) runs in the terminal. The Chat view needs a newer version."
        case .unfollowed: "It answered in a way this \(appName) does not know, so its new chats begin in the terminal until it or \(appName) is updated."
        }
    }
    func harnessNoteButtonHelp(_ note: HarnessNote) -> String {
        if case .unfollowed = note { return "New chats begin in the Chat view again" }
        return "Runs “\(harness.update.joined(separator: " "))” in this window"
    }
    func act(on note: HarnessNote) {
        if case .unfollowed = note { unreadHarnesses.tryAgain(tool) } else { requestUpdate() }
    }

    /// The Chat view could not follow a chat's harness. The version is read again: it may have changed since the app asked.
    func lost(_ chat: OpenChat, _ loss: ChatUnread.Loss) {
        let harness = chat.harness, id = chat.id
        Task {
            await checkVersion(of: harness, fresh: true)
            unreadHarnesses.lost(harness.id, installed: installedVersions[harness.id], loss: loss, chat: id)
        }
    }
    /// For Copy Details.
    func details(of unread: ChatUnread, loss: ChatUnread.Loss?, harness: Harness) -> String {
        ChatUnfollowed.details(unread, loss: loss, harness: harness, installed: installedVersions[harness.id])
    }

    /// Open in Terminal on the card of a harness that can't be followed, or that did not start: the same conversation, or a new one in the same
    /// row where the harness had not said yet which it is. A message that stood over the card waits here, and is over the composer once the chat is
    /// back in the Chat view.
    func goOnInTerminal(_ chat: OpenChat) async {
        if chat.conversationID != nil { return await move(chat, to: .terminal) }
        let held = KeptComposer(chat.conversation)?.forTerminal
        await chat.conversation?.end()
        guard chat.over, adopt(chat) else { return }
        chat.heldComposer = held
        launch("new", tool: chat.tool, words: ChatSurface.terminalWords(chat.tool, permission: chat.conversation?.permission ?? .ask, effort: nil), replacing: chat)
        guard held?.queued.isEmpty == false else { return }
        enqueue { [self] in if chat.surface == .terminal, notice.isEmpty { notice = Self.heldBack } }
    }
    static let heldBack = "Your message wasn’t sent. It waits in this chat’s Chat view."
}

/// Copy Details on the row under a reply, where something in its turn was unknown: the turn went well all the same, and
/// nothing on screen says so.
struct ChatUnreadMenu: ViewModifier {
    let state: PickerState
    let chat: OpenChat
    let unread: ChatUnread?

    func body(content: Content) -> some View {
        if let unread {
            content.contentShape(Rectangle()).contextMenu {
                Button("Copy Details") { ChatCopy.put(state.details(of: unread, loss: nil, harness: chat.harness)) }
            }
        } else {
            content
        }
    }
}
