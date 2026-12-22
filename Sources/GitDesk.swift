import SwiftUI
import AppKit

// Commit…, Merge Back… and Remove Worktree… as a window has them: what they know of a chat, which of them is open, and what
// the menus say of a folder. What they do to a repository is in GitCommit.swift, GitMerge.swift and GitRemove.swift.

/// What the sheets and the question need to know of the chat they are opened for. What another feature gives is a closure
/// with a plain stand-in, so that without it only its line is missing.
@MainActor struct GitChat {
    struct Other: Equatable, Sendable {
        var title: String
        /// "Claude Code"
        var harness: String
    }
    /// The chat's folder.
    var folder: String
    /// A chat without a project: its folder is the app's, also where that lies in a repository, so none of the three is for it.
    var loose = false
    /// What the chat changed and the person has not taken back (`ChatSessionController.standing`). Nil in the terminal,
    /// where the app does not know: then every file is listed and none is ticked.
    var changed: [DiffModel]? {
        get { changes() }
        set { changes = { newValue } }
    }
    /// Asked when it is needed, not with every look at a menu.
    var changes: @MainActor () -> [DiffModel]? = { nil }
    /// What the chat's turns changed without its harness saying so, with whole paths: a command did, or the person while the
    /// turn ran. Undo's pictures know of it.
    var commanded: @MainActor () async -> Set<String> = { [] }
    /// The fence of Keep to This Folder, for a chat that is kept. Nil runs git as `GitDesk.work` does. Asked for with each
    /// step, not with every look at a menu.
    var fence: @MainActor () -> GitWork.Fence? = { nil }
    /// The chats the app has open in a folder or one inside it, this one too.
    var chats: @MainActor (String) -> [Other] = { _ in [] }
    /// Whether a turn is running, of any chat, in a folder or one inside it.
    var working: @MainActor (String) -> Bool = { _ in false }
    /// The harness of a chat in a folder that runs and never says whether it is at work. Then no one can tell.
    var silent: @MainActor (String) -> String? = { _ in nil }
    /// Whether the app has a worktree among its projects. One it doesn't have it never removes.
    var listed: @MainActor (String) -> Bool = { _ in false }
    /// Which of these files are not as the chat's last turn left them: Undo's last picture against the files now. The paths
    /// are whole. One that nobody can tell of is not among them.
    var changedSince: @MainActor ([String]) async -> Set<String> = { _ in [] }
    /// The project's check, as it stands.
    var check: @MainActor () -> GitCheck? = { nil }
    /// Runs the project's check in a folder. Nil when the project has none.
    var runCheck: (@MainActor (String) -> CheckEditor?)?
    /// The chat's model for the draft, if it is loaded. Nil when there is none: nothing is loaded for a draft.
    var source: @MainActor () -> ModelNote.Source? = { nil }
    /// Sends a message to the chat. Nil in the terminal: then the words are copied.
    var send: (@MainActor (String) -> Void)?
    /// Shows files in the Finder.
    var reveal: @MainActor ([URL]) -> Void = { _ in }
    /// Puts a quiet line in the conversation.
    var note: @MainActor (GitLine) -> Void = { _ in }
    /// Ends the chats in a folder, and comes back when their programs are gone.
    var end: @MainActor (String) async -> Void = { _ in }
    /// Takes a folder out of the app's own list, as Remove from History does.
    var forget: @MainActor (String) async -> Void = { _ in }

    /// The project's name, for a worktree the one it was made from.
    var project: String { named ?? ((SidebarWorktree.of(folder)?.origin ?? folder) as NSString).lastPathComponent }
    /// For a picture, whose folder is not there.
    var named: String?

    /// Gives the chat something to do. False when it is in the terminal, and the words were copied instead.
    func hand(_ text: String, over board: NSPasteboard = .general) -> Bool {
        if let send {
            send(text)
            return true
        }
        board.clearContents()
        board.setString(text, forType: .string)
        return false
    }
}

/// The last result of the project's own check, for one line in the sheet. It never keeps anyone from committing.
struct GitCheck: Equatable, Sendable {
    /// `weakened`: it passed, and the chat had changed the project's tests.
    enum Result: Equatable, Sendable { case passed, weakened, failed, stale }
    var command: String
    var result: Result
    var words: String {
        switch result {
        case .passed: "passed after the last turn"
        case .weakened: "passed after the last turn, but tests changed"
        case .failed: "failed after the last turn"
        case .stale: "The files changed since the check"
        }
    }
}

/// The quiet line that a commit or a merge leaves in the conversation, with the next step.
enum GitLine: Equatable, Sendable {
    /// `linked`: the chat is in a worktree, so that there is somewhere to merge to.
    case committed(String, subject: String, linked: Bool, note: String? = nil)
    case merged(String)

    enum Step { case merge, remove }
    var symbol: String { if case .merged = self { "arrow.triangle.merge" } else { "checkmark.circle" } }
    var text: String {
        switch self {
        case .committed(let commit, let subject, _, let note): "Committed \(commit): \(subject)" + (note.map { ". " + $0 } ?? "")
        case .merged(let target): "Merged into \(GitPath.shown(target))"
        }
    }
    var step: Step? {
        switch self {
        case .committed(_, _, let linked, _): linked ? .merge : nil
        case .merged: .remove
        }
    }
    var next: String? { step.map { $0 == .merge ? "Merge Back…" : "Remove Worktree…" } }
}

/// What the menus and the changes card say of the three steps. Nil is: click it.
struct GitOffer: Equatable, Sendable {
    /// Whether the folder is a worktree. Without one there is nothing to merge back or to remove.
    var linked = false
    var commit: String?
    var merge: String?
    var remove: String?

    /// A reason as it stands under an item: without its full stop, unless it is more than one sentence.
    static func under(_ reason: String) -> String { reason.hasSuffix(".") && !reason.dropLast().contains(". ") ? String(reason.dropLast()) : reason }
}

/// One for a window. Attach it once with `.gitDesk(…)`, and call `commit`, `merge` and `remove` from the menus.
@MainActor @Observable final class GitDesk {
    enum Sheet: Identifiable {
        case commit(CommitModel)
        case merge(MergeModel)
        var id: ObjectIdentifier {
            switch self {
            case .commit(let model): ObjectIdentifier(model)
            case .merge(let model): ObjectIdentifier(model)
            }
        }
    }

    static let committed = "Everything the chat changed is committed."
    static let wait = "Wait until the turn is over."
    static let nowhere = "This folder is in no git repository that can be read."
    static let pasted = "Copied. Paste it into the chat."

    let work: GitWork
    var sheet: Sheet?
    var removal: RemoveModel?
    /// What was done at this start about merges that the app was stopped in. The first is told first.
    private(set) var told: [GitRecovery] = []
    /// Merges from before the app was stopped that are not settled, by git's folder, which all worktrees of a repository
    /// share, and the project that was asked for.
    private(set) var pending: [String: (merge: GitPending, folder: String)] = [:]
    /// Said to one who asks for one of the three meanwhile.
    private(set) var refused: GitPending?
    @ObservationIgnored private var folders: [(folder: String, fence: GitWork.Fence?)] = []
    private(set) var glances: [String: GitGlance] = [:]
    @ObservationIgnored private var next: (@MainActor () -> Void)?
    /// The chat whose sheet is open.
    @ObservationIgnored private var shown: GitChat?
    @ObservationIgnored private var looking: Set<String> = []
    /// Folders that were asked for while they were being looked at.
    @ObservationIgnored private var again: Set<String> = []
    /// Whether a folder is in a repository, as it was when it was last looked at. The card of every turn asks.
    @ObservationIgnored private var repositories: [String: Bool] = [:]

    /// Whether the window waits for an answer to one of these.
    var open: Bool { sheet != nil || removal != nil || !told.isEmpty || refused != nil }

    init(work: GitWork = GitWork()) { self.work = work }

    static func copy(_ output: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output.joined(separator: "\n"), forType: .string)
    }

    private func work(for chat: GitChat) -> GitWork {
        var work = work
        if let fence = chat.fence() { work.fence = fence }
        return work
    }
    func commit(_ chat: GitChat) {
        guard settled(chat) else { return }
        let model = CommitModel(chat, work: work(for: chat))
        sheet = .commit(model)
        shown = chat
        Task { await model.load() }
    }
    func merge(_ chat: GitChat) {
        guard settled(chat) else { return }
        let model = MergeModel(chat, work: work(for: chat))
        sheet = .merge(model)
        shown = chat
        Task { await model.load() }
    }
    func remove(_ chat: GitChat) {
        // A sheet must be gone before the question can show in the same window.
        guard sheet == nil else {
            next = { [weak self] in self?.remove(chat) }
            sheet = nil
            return
        }
        guard settled(chat) else { return }
        let model = RemoveModel(chat, work: work(for: chat))
        removal = model
        Task { await model.load() }
    }
    /// For a button in a sheet of another's, such as Review: that one goes first, and says so with `dismissed()`.
    func commitNext(_ chat: GitChat) { next = { [weak self] in self?.commit(chat) } }
    /// A sheet has gone, one of these or one that a button of these is in.
    func dismissed() {
        if let chat = shown, sheet == nil {
            shown = nil
            Task { await look(chat) }
        }
        let step = next
        next = nil
        step?()
    }
    /// The question is answered, or read.
    func answered() {
        let chat = removal?.chat
        removal = nil
        if let chat { Task { await look(chat) } }
    }

    // MARK: At a start

    /// Takes back what is left of merges that the app was stopped in, in any of these folders. See GitRecover.swift.
    /// All at once: one that waits for a git of before keeps no other waiting.
    func recover(_ folders: [(folder: String, fence: GitWork.Fence?)]) async {
        self.folders = folders
        await withTaskGroup(of: Void.self) { group in
            for (folder, fence) in folders { group.addTask { await self.recover(folder, fence) } }
        }
    }
    private func recover(_ folder: String, _ fence: GitWork.Fence?) async {
        var work = work
        if let fence { work.fence = fence }
        guard let common = await Task.detached(operation: { GitPlace.of(folder)?.common }).value else { return }
        let found = await work.recover(folder) { [weak self] merge in await self?.hold(merge, common, folder) }
        if pending[common]?.folder == folder { pending[common] = nil }
        for one in found { if let left = GitPending(one, top: (common as NSString).deletingLastPathComponent) { hold(left, common, folder) } }
        told += found
    }
    private func hold(_ merge: GitPending, _ common: String, _ folder: String) { pending[common] = (merge, folder) }
    /// The merge from before that is not settled in a folder's repository.
    func pending(in folder: String) -> GitPending? {
        guard !pending.isEmpty, let common = GitPlace.of(folder)?.common else { return nil }
        return pending[common]?.merge
    }
    /// Looks again at a merge that could not be taken back.
    func lookAgain(_ folder: String) {
        guard let common = GitPlace.of(folder)?.common, let left = pending[common], left.merge.run == nil else { return }
        let fence = folders.first { $0.folder == left.folder }?.fence
        Task { await recover(left.folder, fence) }
    }
    /// Whether one of the three can begin. Said when not: their buttons are off then, but not all of them know.
    private func settled(_ chat: GitChat) -> Bool {
        refused = pending(in: chat.folder)
        return refused == nil
    }
    func understood() { refused = nil }
    func read() { if !told.isEmpty { told.removeFirst() } }
    /// For a picture.
    func tell(_ recovery: GitRecovery) { told.append(recovery) }
    func go(_ step: GitLine.Step, _ chat: GitChat) { step == .merge ? merge(chat) : remove(chat) }

    // MARK: What the menus say

    /// Looks at a chat's folder for the menus. Call it when a turn ends, when the chat is shown, when the app comes to the
    /// front, and after each of the three steps. It asks git nothing that could start a program of the repository's.
    func look(_ chat: GitChat) async {
        let folder = chat.folder
        guard !chat.loose else { return }
        // One look at a time for a folder: a big repository may take a second. Asked meanwhile, it looks once more after it.
        guard looking.insert(folder).inserted else {
            again.insert(folder)
            return
        }
        defer { looking.remove(folder) }
        // A menu is no reason to keep git at it for minutes. Without an answer the items are offered, and the click looks.
        var work = work
        work.patience = .seconds(20)
        let working = chat.working
        repeat {
            again.remove(folder)
            repositories[folder] = Git.repository(folder) != nil
            glances[folder] = await work.glance(folder, listed: chat.listed(folder)) { await working($0) }
        } while again.contains(folder)
    }
    /// What can be done in a chat's folder. Nil outside a git repository, where none of the three is shown.
    func offer(_ chat: GitChat) -> GitOffer? {
        guard !chat.loose else { return nil }
        let known = repositories[chat.folder] ?? (Git.repository(chat.folder) != nil)
        repositories[chat.folder] = known
        // Asked for before anything else, also in a folder that is gone: a look at it changes this, and the card that asked
        // asks again when the folder is back.
        let glance = glances[chat.folder]
        guard known else { return nil }
        let held = pending(in: chat.folder) == nil ? nil : GitPending.reason, busy = held ?? (chat.working(chat.folder) ? Self.wait : nil)
        var offer = GitOffer(linked: glance?.linked ?? (SidebarWorktree.of(chat.folder) != nil))
        offer.commit = busy ?? glance?.obstacle ?? (glance?.changes == 0 ? Self.committed : nil)
        offer.merge = busy
        offer.remove = held != nil ? held : chat.working(chat.folder) ? GitRemoval.working : chat.silent(chat.folder).map(GitRemoval.silent) ?? glance?.remove
        return offer
    }
    /// For a picture.
    func show(_ glance: GitGlance, for folder: String) { glances[folder] = glance }
}

// MARK: In a window

struct GitDeskModifier: ViewModifier {
    @Bindable var desk: GitDesk
    /// How tall the window is inside, which is all that the merge's sheet may take.
    @State private var room = CGFloat.infinity
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            .sheet(item: $desk.sheet, onDismiss: { desk.dismissed() }) { sheet in
                switch sheet {
                case .commit(let model): CommitSheet(model: model)
                case .merge(let model): MergeSheet(model: model, room: room, commit: { desk.commit(model.chat) }, remove: { desk.remove(model.chat) })
                }
            }
            .modifier(RemoveQuestion(model: desk.removal) { desk.answered() })
            .modifier(RecoveryNote(desk: desk))
    }
}
/// What was done at the start about a merge that the app was stopped in: said once, and to be read.
struct RecoveryNote: ViewModifier {
    let desk: GitDesk
    func body(content: Content) -> some View {
        content.alert(desk.told.first?.title ?? "", isPresented: Binding(get: { !desk.told.isEmpty }, set: { _ in }), presenting: desk.told.first) { _ in
            Button("OK", role: .cancel, action: desk.read)
        } message: { Text($0.text) }
        .alert(GitPending.reason.trimmingCharacters(in: ["."]), isPresented: Binding(get: { desk.refused != nil && desk.told.isEmpty }, set: { _ in }), presenting: desk.refused) { _ in
            Button("OK", role: .cancel, action: desk.understood)
        } message: { Text("\($0.shop)'s page says how it stands, and what can be done about it.") }
    }
}
extension View {
    /// The sheets and the question of Commit…, Merge Back… and Remove Worktree….
    func gitDesk(_ desk: GitDesk) -> some View { modifier(GitDeskModifier(desk: desk)) }
}
