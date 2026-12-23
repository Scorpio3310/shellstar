import SwiftUI
import AppKit

// Where Commit…, Merge Back… and Remove Worktree… meet the window: what its state knows of a chat, the button on a turn's
// card, and the items of the chat's menus.

extension PickerState {
    /// What the three steps need to know of a chat. Made anew for each click and each look at a menu: it holds what the
    /// chat had changed at that moment.
    func gitChat(_ chat: OpenChat) -> GitChat {
        var git = GitChat(folder: chat.folder)
        git.loose = LooseChats.is(chat.folder)
        let conversation = chat.conversation
        // What a command changed is `commanded`.
        git.changes = { [weak conversation] in conversation?.standingSaid }
        git.fence = { [weak self, weak chat] in chat.flatMap { self?.gitFence($0) } }
        git.chats = { [weak self] in self?.chats(within: $0).map { GitChat.Other(title: SidebarWords.title($0), harness: $0.harness.name) } ?? [] }
        git.working = { [weak self] in self?.chats(within: $0).contains(where: Self.atWork) ?? true }
        git.silent = { [weak self] in self?.chats(within: $0).first { $0.running && $0.conversation == nil && $0.activity == nil }?.harness.name }
        git.listed = { [weak self] folder in self?.projects.contains { $0.path == folder } ?? false }
        git.source = { [weak self, weak chat] in chat.flatMap { self?.draftSource($0) } }
        git.check = { [weak conversation] in conversation?.checker?.last.flatMap { GitCheck($0.run, stale: $0.stale) } }
        // After a merge, in the folder it went into. The merge's sheet says what came of it.
        if !checks.isEmpty, let check = check(for: chat.folder), check.on, check.sound {
            git.runCheck = { [weak self, weak chat] folder in
                guard let self, let chat else { return nil }
                let editor = checkEditor(for: folder, after: chat)
                editor.tryNow()
                return editor
            }
        }
        // Said once a commit or a merge is done, in the terminal too.
        git.note = { [weak self, weak conversation] in
            conversation?.note($0)
            self?.filesMoved()
        }
        git.reveal = { NSWorkspace.shared.activateFileViewerSelecting($0) }
        if let conversation {
            let folder = chat.folder
            git.commanded = { [weak conversation] in
                guard let conversation else { return [] }
                // What the harness said it changed is in `changes`, unless the person has taken it back since.
                let said = Set(conversation.chatDiff.flatMap { [$0.path, $0.oldPath].compactMap(\.self) }.map { ChatChanges.placed($0, folder: folder) })
                return Set(await conversation.undo.changed().map { ChatChanges.placed(folder + "/" + $0, folder: folder) }).subtracting(said)
            }
            // What was never copied, and a chat whose turns were not, nobody can tell of: then nothing is said.
            git.changedSince = { [weak conversation] paths in
                guard !paths.isEmpty, case .success(let still)? = await conversation?.undo.compare(paths) else { return [] }
                return Set(paths.filter { still[$0] == .changed })
            }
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
            edit(project, remove: true, trashed: true)
        }
        return git
    }

    /// The fence for what git runs of a repository's own for a chat that is kept to its folder: its hooks and its filters,
    /// which the chat may have written. Nil for a chat that is not kept.
    private func gitFence(_ chat: OpenChat) -> GitWork.Fence? {
        let setting = fence(of: chat)
        // By the run it has, or by what it would start with next: either is enough.
        guard keeping(chat).on() || setting.on else { return nil }
        return Self.gitFence(chat.folder, also: setting.also, offline: network.switches(of: chat.id).enclosed || Fence.harnesses[chat.tool]?.offline == true)
    }
    /// It is around the folder git works in: the chat's own, and for a merge the repository's. When it can't be made, git
    /// is not started.
    nonisolated static func gitFence(_ folder: String, also: [String], offline: Bool) -> GitWork.Fence {
        { command, folders in
            guard let top = folders.first else { return nil }
            let own = GitPlace.real(folder) ?? folder, project = own.hasPrefix(top + "/") ? own : top
            let git = Fence.gitFencing(for: project)
            guard let start = try? Fence.start(FencePlan(project: project, extra: also, cache: Fence.cacheFolder(for: project, harness: "").path, tag: "shellstar-git",
                                                         harness: "", common: git.common, worktree: git.worktree, offline: offline)) else { return nil }
            return [Fence.sandbox, "-p", start.profile, "/usr/bin/env"] + start.environment.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value } + command
        }
    }

    /// The same for a project's folder, where the page asks and no chat: what is not committed there is everybody's, and what git
    /// says goes to no conversation. `source`: the page's chat, whose model drafts the message.
    func gitChat(in folder: String, source: OpenChat?) -> GitChat {
        var git = GitChat(folder: folder)
        git.fence = { [weak self] in
            guard let setting = self?.fence(for: folder), setting.on else { return nil }
            return Self.gitFence(folder, also: setting.also, offline: false)
        }
        git.chats = { [weak self] in self?.chats(within: $0).map { GitChat.Other(title: SidebarWords.title($0), harness: $0.harness.name) } ?? [] }
        git.working = { [weak self] in self?.chats(within: $0).contains(where: Self.atWork) ?? true }
        git.silent = { [weak self] in self?.chats(within: $0).first { $0.running && $0.conversation == nil && $0.activity == nil }?.harness.name }
        git.listed = { [weak self] folder in self?.projects.contains { $0.path == folder } ?? false }
        git.source = { [weak self, weak source] in source.flatMap { self?.draftSource($0) } }
        git.reveal = { NSWorkspace.shared.activateFileViewerSelecting($0) }
        git.note = { [weak self] _ in self?.filesMoved() }
        return git
    }

    /// Looks at the folders of the open chats for what the menus say of them, one after another.
    func lookAtGit(_ chats: [OpenChat]? = nil) {
        var seen: Set<String> = []
        let folders = (chats ?? terminals.chats).filter { seen.insert($0.folder).inserted }.map(gitChat)
        guard !folders.isEmpty else { return }
        Task { for chat in folders { await git.look(chat) } }
    }
    /// Takes back what is left of merges that the app was stopped in, at its start.
    func takeBackMerges() {
        let folders = projects.filter { !LooseChats.is($0.path) }.map { project in
            let setting = store.fence(for: project.path)
            return (folder: project.path, fence: setting.on ? Self.gitFence(project.path, also: setting.also, offline: false) : nil)
        }
        Task {
            await git.recover(folders)
            // The menus go by how the folders stood while there was one.
            lookAtGit()
        }
    }

    /// What the menu bar's Chat menu says of the chat shown. Nil for every other command, and where there is nothing to say.
    func reason(_ command: Command) -> String? {
        if command == .keepTask { return keepsNewest?.reason }
        guard [.commit, .mergeBack, .removeWorktree].contains(command), let chat = terminals.shown, let offer = git.offer(gitChat(chat)) else { return nil }
        let reason = switch command {
        case .commit: offer.commit
        case .mergeBack: offer.linked ? offer.merge : nil
        default: offer.linked ? offer.remove : nil
        }
        return reason.map(GitOffer.under)
    }
    /// Whether one of the three can be asked for in the chat shown.
    func gitCan(_ command: Command) -> Bool {
        guard let chat = terminals.shown, let offer = git.offer(gitChat(chat)) else { return false }
        return (command == .commit || offer.linked) && reason(command) == nil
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
    /// Closes the sheet that the button is in. The next one opens when it has gone.
    var leave: (() -> Void)?

    var body: some View {
        if let offer = desk.offer(chat) {
            Button("Commit…") {
                guard let leave else { return desk.commit(chat) }
                desk.commitNext(chat)
                leave()
            }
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
        MenuButton(title: title, symbol: symbol, note: reason.map(GitOffer.under), off: reason != nil, action: action)
    }
}
