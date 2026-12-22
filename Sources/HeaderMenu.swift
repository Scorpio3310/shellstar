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
        let hub = networkStandIn ?? state.network, project = Project(path: chat.folder), there = state.available(chat.folder)
        Section("\(chat.harness.name) in \(shortened(chat.folder))") {
            // The Chat view's own panel, over the composer. A terminal is named by its program.
            if let conversation = chat.conversation {
                Button("Rename Chat…") { conversation.requestedPanel = .rename }
            }
        }
        Section {
            KeepAwakeToggle(state: state, chat: chat).labelStyle(.titleOnly)
            if chat.mode != .update {
                let blocked = hub.blocked.contains(chat.id), quiet = hub.quiet.contains(chat.id), why = Self.waits(chat)
                // Switching starts the chat's program again, which would end a reply.
                Toggle(isOn: Binding(get: { blocked }, set: { hub.change(chat.id, blocked: $0, quiet: quiet) })) {
                    Text("Block Internet")
                    if let why { Text(why) }
                }
                .disabled(why != nil)
                FenceToggle(state: state, chat: chat, on: state.keeping(chat).on())
            }
        }
        Section {
            if let conversation = chat.conversation {
                Button("Review Changes…", action: review).disabled(conversation.standing.isEmpty)
            }
        }
        Section {
            Button(Command.showInFinder.title) { state.reveal(project) }.disabled(!there)
            Button(state.title(.editor)) { state.openInEditor(project) }.disabled(!there || state.editor == nil)
            Button("Copy Path") { Self.copy(chat.folder) }
        }
        Section {
            Button("Close Chat") { state.requestClose(chat) }
        }
    }

    /// Why Block Internet can't be switched now. Nil when it can.
    static func waits(_ chat: OpenChat) -> String? { chat.replying ? "Once the reply has ended" : nil }
    static func copy(_ path: String, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(path, forType: .string)
    }
}
