import Foundation

/// The branch and the uncommitted changes of the folders chats work in, for the line under the shown chat's name. The
/// project's page reads its own (`PickerState.inspect`). Read when a chat is shown, when a reply of its begins or ends
/// and when the window comes in use; not in between: git takes its time in a large repository.
@MainActor @Observable final class ChatPlaces {
    private(set) var found: [String: Repository] = [:]
    /// Goes up when the window reads everything again, as with Look Again and ⌘R: the shown chat's folder is read then too.
    private(set) var round = 0
    func again() { round += 1 }

    /// The branch comes from two small files and shows at once. The count needs git and follows, or never comes.
    func look(_ folder: String, _ services: Services) async {
        guard var repository = await Task.detached(priority: .userInitiated, operation: { services.repository(folder) }).value else {
            if found[folder] != nil { found[folder] = nil }
            return
        }
        // The last count stands while git looks again, unless the branch is another one now.
        if found[folder]?.branch == repository.branch { repository.changes = found[folder]?.changes }
        keep(repository, folder)
        let count = await services.changes(folder)
        guard !Task.isCancelled, found[folder]?.branch == repository.branch else { return }
        repository.changes = count
        keep(repository, folder)
    }
    private func keep(_ repository: Repository, _ folder: String) {
        if found[folder] != repository { found[folder] = repository }
    }
}

extension PickerState {
    /// What a look at the branch and the changes follows: which chat is shown, its replies, the window in use, a commit, a
    /// folder that has gone or is back, and Look Again. `active`: the window is in use.
    func placeKey(_ active: Bool) -> String {
        guard let chat = terminals.shown else { return "" }
        return "\(chat.id) \(chat.replying) \(active) \(git.open) \(available(chat.folder)) \(places.round)"
    }
    /// Where a chat works, for the line under its name.
    func headerLine(_ chat: OpenChat) -> HeaderLine {
        let model = statusBar || chat.mode == .update ? "" : self.model(of: chat)
        let kept = locked(chat), loose = unkept(chat).count
        // Its folder is the app's own, and says nothing to a person.
        if LooseChats.is(chat.folder) { return HeaderLine(place: "Chats", kept: kept, loose: loose, model: model.isEmpty ? nil : model) }
        let repository = places.found[chat.folder]
        // A worktree is named after its project, and its branch says which one it is.
        let project = SidebarWorktree.of(chat.folder).map { ($0.origin as NSString).lastPathComponent }
        return HeaderLine(place: project ?? chat.name, kept: kept, loose: loose,
                          branch: repository.map { $0.detached ? "commit \($0.branch)" : $0.branch },
                          changes: repository?.changes, model: model.isEmpty ? nil : model)
    }
    /// Whether what is said in a chat goes to another computer: its engine is there, or passes its model on to one.
    func promptsLeave(_ chat: OpenChat) -> Bool {
        guard chat.mode != .update else { return false }
        let engine = chat.engine ?? self.engine
        // oMLX runs on this Mac, whatever address it listens at.
        return engine.kind != .omlx && NetEngine.outside(engine) != nil || modelPlace(chat.id) != nil
    }
}
