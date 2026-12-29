import Foundation

/// The branch and the uncommitted changes of the folders chats work in, for the line under the shown chat's name. The
/// project's page reads its own (`PickerState.inspect`). Read when a chat is shown, when a reply of its begins or ends,
/// when the window comes in use, and at once after the app itself changed files (`PickerState.filesMoved`); not in between:
/// git takes its time in a large repository.
@MainActor @Observable final class ChatPlaces {
    private(set) var found: [String: Repository] = [:]
    /// Goes up when the window reads everything again, as with Look Again and ⌘R: the shown chat's folder is read then too.
    private(set) var round = 0
    func again() { round += 1 }
    /// The newest look at each folder, and git at work for it. What an older one finds may be from before a commit.
    @ObservationIgnored private var newest: [String: Int] = [:]
    @ObservationIgnored private var counting: [String: Task<Int?, Never>] = [:]

    /// The counts from before are true no more, of a folder or of all: none is said until git has looked again, nor what a
    /// look finds that began before.
    func forget(_ folder: String? = nil) {
        for known in folder.map({ [$0] }) ?? Array(found.keys) {
            newest[known, default: 0] += 1
            if found[known]?.changes != nil { found[known]?.changes = nil }
        }
    }

    /// The branch comes from two small files and shows at once. The count needs git and follows, or never comes.
    func look(_ folder: String, _ services: Services) async {
        let mine = (newest[folder] ?? 0) + 1
        newest[folder] = mine
        let place = await Task.detached(priority: .userInitiated, operation: { services.repository(folder) }).value
        guard newest[folder] == mine else { return }
        guard var repository = place else {
            if found[folder] != nil { found[folder] = nil }
            return
        }
        // The last count stands while git looks again, unless the branch is another one now.
        if found[folder]?.branch == repository.branch { repository.changes = found[folder]?.changes }
        keep(repository, folder)
        // To its end, also when another chat is shown meanwhile and nobody waits for it any more: the next one in this folder
        // says what it finds. Only a newer look stops it.
        counting[folder]?.cancel()
        let git = Task { await services.changes(folder) }
        counting[folder] = git
        let count = await git.value
        guard newest[folder] == mine else { return }
        counting[folder] = nil
        guard found[folder]?.branch == repository.branch else { return }
        repository.changes = count
        keep(repository, folder)
    }
    private func keep(_ repository: Repository, _ folder: String) {
        if found[folder] != repository { found[folder] = repository }
    }
}

extension PickerState {
    /// Whether the toolbar has the engine's capsule. See `EngineCapsule.shown`. A project's page says it under its field, beside what else its
    /// next chat waits for. And it is the window's engine: over a chat that runs on another one it would warn of something that isn't its.
    var engineCapsule: Bool {
        if let chat = terminals.shown { if otherEngine(of: chat) != nil { return false } } else if selected != nil { return false }
        return EngineCapsule.shown(ChatHeader.Facts(self), starting: starting)
    }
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
