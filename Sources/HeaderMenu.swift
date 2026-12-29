import SwiftUI
import AppKit

/// The menu under the chat's name: what the chat is, and what can be done with it that its view has no button for. Each
/// has its place in the menu bar, the chat's menu in the sidebar or the Chat view as well.
struct HeaderMenu: View {
    let state: PickerState
    let chat: OpenChat
    let review: () -> Void
    @Environment(\.networkHub) private var networkStandIn

    var body: some View {
        let hub = networkStandIn ?? state.network, project = Project(path: chat.folder), there = state.available(chat.folder), loose = LooseChats.is(chat.folder)
        Section(Self.place(chat)) {
            // The Chat view's own panel, over the composer. A terminal is named by its program.
            if let conversation = chat.conversation {
                Button("Rename Chat…") { conversation.requestedPanel = .rename }
            }
        }
        Section {
            KeepAwakeToggle(state: state, chat: chat).labelStyle(.titleOnly)
            if chat.mode != .update {
                AwayItem(state: state, chat: chat)
                // What is asked for: a switch waits for the end of a reply, or asks (see `PickerState.switchNetwork`).
                let wanted = hub.wanted(chat.id)
                MenuSwitch(title: "Block Internet", note: hub.waiting[chat.id] != nil && wanted.blocked != hub.blocked.contains(chat.id) ? "When the reply ends" : nil,
                           on: Binding(get: { wanted.blocked }, set: { hub.change(chat.id, blocked: $0, quiet: wanted.quiet) }))
                FenceToggle(state: state, chat: chat, on: state.keeping(chat).on())
            }
        }
        Section {
            let git = state.gitChat(chat)
            if let conversation = chat.conversation {
                let none = conversation.standing.isEmpty, gone = !state.available(chat.folder)
                MenuButton(title: "Review Changes…", note: gone ? "The chat’s folder isn’t there" : none ? "This chat has changed no files" : nil, off: none || gone, action: review)
                if state.git.offer(git) == nil { Divider() }
            }
            GitMenuItems(desk: state.git, chat: git).labelStyle(.titleOnly)
            if loose {
                let why = state.goOnRefusal(chat)
                MenuButton(title: GoOnButton.title, note: GoOnButton.note(why, chat), off: why != nil) { state.askGoOn(chat) }
                Divider()
            }
            Button(Command.showInFinder.title) { if loose { state.revealLoose() } else { state.reveal(project) } }.disabled(!there)
            Button(state.title(.editor)) { state.openInEditor(project) }.disabled(!there || state.editor == nil)
            Button("Copy Path") { Self.copy(chat.folder) }
        }
        Section {
            Button("Close Chat") { state.requestClose(chat) }
        }
    }

    /// The harness and its folder, also in the name's tooltip. The folder of the chats without a project is deep in the
    /// Library and says nothing to a person, so the harness stands alone.
    static func place(_ chat: OpenChat) -> String {
        LooseChats.is(chat.folder) ? chat.harness.name : "\(chat.harness.name) in \(shortened(chat.folder))"
    }
    static func copy(_ path: String, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(path, forType: .string)
    }
}
