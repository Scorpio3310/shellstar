import SwiftUI

// The menu of a chat in the lists of chats, on the project's page and in Show All: a name of the person's own, a pin, and out of
// the way. What it notes is Shellstar's own (ChatLabels.swift). There is no Delete: the files are the harnesses'.

/// A chat as its menu, the sheet with its name and Undo mean it.
struct NotedChat: Identifiable, Equatable, Sendable {
    var harness: String
    var session: String
    var folder: String
    /// Its harness's own name for it, and the person's.
    var title: String
    var named: String?
    var pinned = false
    var hidden = false
    /// It is open in the window: its name in the bar has Rename there, and it is at hand.
    var open = false

    var id: String { harness + "/" + session }
    var name: String { named ?? title }

    init(_ chat: Chat, folder: String) {
        (harness, session, self.folder, title, named, pinned, hidden) = (chat.harness, chat.id, folder, chat.title, chat.named, chat.pinned, chat.hidden)
    }
    @MainActor init?(_ chat: OpenChat, _ state: PickerState) {
        guard chat.mode != .update, let session = chat.conversationID, KeptChat.named(session) else { return nil }
        let label = state.labels.label(chat.tool + "/" + session)
        (harness, self.session, folder, title, named) = (chat.tool, session, chat.folder, SidebarWords.given(chat) ?? SidebarWords.title(chat), label?.name)
        (pinned, hidden, open) = (label?.pinned ?? false, label?.hidden ?? false, true)
    }
}

struct ChatRowMenu: View {
    let state: PickerState
    /// Nil for an open chat whose conversation isn't known yet: nothing can be noted on it.
    let chat: NotedChat?
    let folder: String

    var body: some View {
        if let chat {
            if !chat.open { Button("Rename…", systemImage: "pencil") { state.askName(chat) } }
            Button(chat.pinned ? "Unpin" : "Pin", systemImage: chat.pinned ? "pin.slash" : "pin") { state.pin(chat, !chat.pinned) }
            if !chat.open {
                if chat.hidden { Button("Show Again", systemImage: "eye") { state.showAgain(chat) } }
                else { Button("Hide", systemImage: "eye.slash") { state.hide(chat) } }
            }
            Divider()
        }
        Button("Show in Finder", systemImage: "folder") { if LooseChats.is(folder) { state.revealLoose() } else { state.reveal(Project(path: folder)) } }
            .disabled(!state.available(folder))
    }
}

extension View {
    /// The menu of a chat's row, by right-click and as VoiceOver's actions.
    func chatRowMenu(_ state: PickerState, _ chat: NotedChat?, folder: String) -> some View {
        contextMenu { ChatRowMenu(state: state, chat: chat, folder: folder) }
            .accessibilityActions { ChatRowMenu(state: state, chat: chat, folder: folder) }
    }
    /// The sheet that asks for a chat's name, over the window or over the list that asked.
    func chatNaming(_ state: PickerState, over screen: Screen) -> some View {
        sheet(item: Binding(get: { state.screen == screen ? state.naming : nil }, set: { if $0 == nil { state.naming = nil } })) { chat in
            ChatNameSheet(name: chat.name, chat: chat, harness: state.harness(chat.harness).name) { state.naming = nil } save: { state.setName($0, of: chat) }
        }
    }
}

/// Rename Chat: the person's own name for it, beside which its harness keeps its own.
struct ChatNameSheet: View {
    @State var name: String
    let chat: NotedChat
    let harness: String
    let close: () -> Void
    /// Nil takes the person's name away.
    let save: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Chat").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).focused($focused).accessibilityLabel("Name of the chat")
            // A title is somebody else's words: never drawn as Markdown.
            Text(verbatim: Self.line(chat.title, harness)).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                if chat.named != nil { Button("Use Its Own Name") { close(); save(nil) } }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Rename", action: rename).keyboardShortcut(.defaultAction).disabled(ChatLabel.tidy(name) == nil)
            }
            .padding(.top, 4)
        }
        .padding(20).frame(width: 460)
        .defaultFocus($focused, true).onAppear { focused = true }
    }
    /// What is in the field now. Return can have the button as it was drawn before the last letters: a name that was read while the
    /// sheet was drawn would be saved as the old one.
    private func rename() {
        guard let typed = ChatLabel.tidy(name) else { return }
        close()
        save(typed)
    }
    static func line(_ title: String, _ harness: String) -> String { "\(appName) keeps this name. \(harness) still shows “\(title)”." }
}

/// A chat that was hidden, with the line that says so and has Undo.
struct HiddenChat: Equatable { var chat: NotedChat; var notice: String }

extension PickerState {
    func askName(_ chat: NotedChat) { if naming == nil, chat != naming { naming = chat } }
    /// `name`: nil gives the chat its harness's own back. What is the harness's own already is no name of the person's.
    func setName(_ name: String?, of chat: NotedChat) {
        let name = name.flatMap(ChatLabel.tidy), own = chat.named == nil && name == chat.title
        note(chat.harness, chat.session, folder: chat.folder) { $0.name = own ? nil : name }
    }
    func pin(_ chat: NotedChat, _ on: Bool) { note(chat.harness, chat.session, folder: chat.folder) { $0.pinned = on } }

    /// Out of every list and search of the app's. The conversation stays where its harness has it.
    func hide(_ chat: NotedChat) {
        note(chat.harness, chat.session, folder: chat.folder, then: { [self] saved in if !saved, hid?.chat.id == chat.id { hid = nil; undoManager.removeAllActions(withTarget: self) } }) { $0.hidden = true }
        guard labels.label(chat.id)?.hidden == true else { return }
        let said = HiddenChat(chat: chat, notice: Self.hidden(chat.name, harness(chat.harness).name))
        noteHidden(said)
        notice = said.notice
    }
    static func hidden(_ name: String, _ harness: String) -> String { "“\(name)” is hidden. \(harness) still has it." }
    /// Show Again, and Undo after Hide: with its name and its pin.
    func showAgain(_ chat: NotedChat) {
        if hid?.chat.id == chat.id {
            if notice == hid?.notice { notice = "" }
            hid = nil
            undoManager.removeAllActions(withTarget: self)
        }
        note(chat.harness, chat.session, folder: chat.folder) { $0.hidden = false }
    }
}
