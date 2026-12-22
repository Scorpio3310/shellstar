import SwiftUI
import AppKit

// Where Commit…, Merge Back… and Remove Worktree… meet the window: what its state knows of a chat, the button on a turn's
// card, and the items of the chat's menus.

extension PickerState {
    /// What the three steps need to know of a chat. Made anew for each click and each look at a menu: it holds what the
    /// chat had changed at that moment.
    func gitChat(_ chat: OpenChat) -> GitChat {
        var git = GitChat(folder: chat.folder)
        let conversation = chat.conversation
        git.changed = conversation?.standing
        git.chats = { [weak self] in self?.chats(within: $0).map { GitChat.Other(title: SidebarWords.title($0), harness: $0.harness.name) } ?? [] }
        git.working = { [weak self] in self?.chats(within: $0).contains(where: Self.atWork) ?? true }
        git.silent = { [weak self] in self?.chats(within: $0).first { $0.running && $0.conversation == nil && $0.activity == nil }?.harness.name }
        git.listed = { [weak self] folder in self?.projects.contains { $0.path == folder } ?? false }
        git.source = { [weak self, weak chat] in chat.flatMap { self?.draftSource($0) } }
        git.reveal = { NSWorkspace.shared.activateFileViewerSelecting($0) }
        if let conversation {
            git.send = { [weak self] text in
                Task {
                    do { try await conversation.send(text) } catch { self?.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
                }
            }
        }
        git.end = { [weak self] folder in
            guard let self else { return }
            for chat in chats(within: folder) { confirmClose(chat.id) }
            // Their programs are ended in the background, by force in the end, so this comes to an end too.
            while terminals.busy { try? await Task.sleep(for: .milliseconds(20)) }
        }
        git.forget = { [weak self] folder in
            guard let self, let project = projects.first(where: { $0.path == folder }) else { return }
            edit(project, remove: true)
        }
        return git
    }

    /// The chats in a folder or in one inside it, those that have ended too.
    private func chats(within folder: String) -> [OpenChat] {
        let top = ChatChanges.resolved(folder)
        return terminals.chats.filter { chat in
            let own = ChatChanges.resolved(chat.folder)
            return own == top || own.hasPrefix(top + "/")
        }
    }
    /// Whether a chat is in the middle of something: a turn, a question that it waits with, or its start.
    private static func atWork(_ chat: OpenChat) -> Bool {
        if chat.over { return false }
        if chat.phase == .starting || chat.conversation?.busy == true { return true }
        switch chat.activity {
        case .working, .waiting: return true
        case .idle, .done, .failed, nil: return false
        }
    }
    /// Where the draft of a message is asked for: the chat's own engine and model, and only while that model is loaded.
    private func draftSource(_ chat: OpenChat) -> ModelNote.Source? {
        // The list of models is that of the engine the window is on. Of another one it is not known what is loaded.
        guard let used = chat.engine, used.identity == engine.identity, let model = catalog.model(chat.model), model.loaded || model.served,
              let request = ToolProbe.request(for: used, tool: chat.tool, model: model.id) else { return nil }
        return ModelNote.Source(request: request, name: model.alias.isEmpty ? model.id : model.alias, host: used.local ? nil : URL(string: request.base)?.host() ?? used.name)
    }
}

/// Commit… on a turn's card and in the Review sheet. Not there outside a git repository; off with the reason in its help.
struct GitCommitButton: View {
    let desk: GitDesk
    let chat: GitChat
    /// Before the sheet opens: the Review sheet closes itself.
    var before: () -> Void = {}

    var body: some View {
        if let offer = desk.offer(chat) {
            Button("Commit…") {
                before()
                desk.commit(chat)
            }
            .controlSize(.small)
            .disabled(offer.commit != nil)
            .help(offer.commit ?? "Commit what the chat changed")
        }
    }
}

/// The three steps in a chat's menu, in the sidebar and in the menu bar. What can't be done says why under its name.
struct GitMenuItems: View {
    let desk: GitDesk
    let chat: GitChat

    var body: some View {
        if let offer = desk.offer(chat) {
            item("Commit…", "checkmark.circle", offer.commit) { desk.commit(chat) }
            if offer.linked {
                item("Merge Back…", "arrow.triangle.merge", offer.merge) { desk.merge(chat) }
                item("Remove Worktree…", "trash", offer.remove) { desk.remove(chat) }
            }
            Divider()
        }
    }
    private func item(_ title: String, _ symbol: String, _ reason: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
            if let reason { Text(GitOffer.under(reason)) }
        }
        .disabled(reason != nil)
    }
}
