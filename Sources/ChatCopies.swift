import Foundation

// Copies of files from elsewhere for a chat that is kept to its project (Keep to This Folder). What the person adds by hand
// they mean the model to read, and the fence lets it read nothing beyond the project. The project is the person's, and no
// place for copies: they lie in the app's own settings folder, in one that the fence lets the chats of this project read,
// and never write. So the person's file can't change, and nothing a chat does there can lead the app elsewhere.
//
//     attached/<project>/<conversation>/notes.txt    what went with a conversation's messages
//     attached/later/<task>/notes.txt                what a task of Run Later will take along; no chat reads these

struct ChatCopies: Sendable {
    /// The folder's name in the app's settings folder.
    static let name = "attached"
    private static let later = "later"
    let root: URL

    init(root: URL) { self.root = root }
    init(_ store: Store) { self.init(root: store.file(Self.name)) }

    /// The folder of a project's copies, under the settings folder: what a kept chat of the project may read
    /// (`Fence.profile`). A worktree's is its repository's, as its instructions are.
    static func place(_ project: String) -> String { name + "/" + Recipe.digest(Fence.real(ProjectInstructions.owner(Fence.real(project)))) }
    /// A conversation's folder in its project's, by the harness and the harness's own name for it.
    static func key(_ harness: String, _ session: String) -> String { Recipe.digest(harness + "\n" + session) }

    /// Where a chat's copies go. Until the harness has named the conversation, a folder of the chat's own, which `sweep` takes
    /// away in time.
    func folder(_ project: String, harness: String, session: String?, chat: UUID) -> URL {
        root.deletingLastPathComponent().appendingPathComponent(Self.place(project))
            .appendingPathComponent(session.map { Self.key(harness, $0) } ?? "new-" + chat.uuidString)
    }

    /// Makes a folder for copies, with those above it: nobody but the person's own account can enter any of them.
    static func make(_ folder: String) throws {
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    // MARK: Taking them away

    /// The harness has a conversation no more: neither has the app what went with it.
    func forget(_ harness: String, _ session: String) {
        let key = Self.key(harness, session)
        for project in names(root) where project != Self.later { remove(root.appendingPathComponent(project).appendingPathComponent(key)) }
    }
    /// At the start and once a day: what no conversation of the record (`known`, by `key`) has, once nothing was added for as
    /// long as pasted pictures are kept; and what belongs to no task on the list.
    func sweep(known: Set<String>, tasks: Set<UUID>, now: Date = Date()) {
        for project in names(root) {
            let folder = root.appendingPathComponent(project)
            for name in names(folder) {
                let one = folder.appendingPathComponent(name)
                guard let date = (try? fm.attributesOfItem(atPath: one.path))?[.modificationDate] as? Date else { continue }
                let age = now.timeIntervalSince(date)
                if project == Self.later {
                    // A day, so that one that is just being added stays.
                    if age > 86_400, !(UUID(uuidString: name).map(tasks.contains) ?? false) { remove(one) }
                } else if age > ChatAttachments.kept, !known.contains(name) { remove(one) }
            }
        }
    }
    private func names(_ folder: URL) -> [String] { (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] }
    /// A folder and what is in it, and the one above when it was the last there.
    private func remove(_ folder: URL) {
        guard (try? fm.removeItem(at: folder)) != nil else { return }
        rmdir(folder.deletingLastPathComponent().path)
    }

    // MARK: Run Later

    func folder(_ task: UUID) -> URL { root.appendingPathComponent(Self.later).appendingPathComponent(task.uuidString) }
    func forget(_ task: UUID) { remove(folder(task)) }
    /// The list was written: what belongs to none of `tasks` goes.
    func keepOnly(_ tasks: Set<UUID>) {
        for name in names(root.appendingPathComponent(Self.later)) where !(UUID(uuidString: name).map(tasks.contains) ?? false) {
            remove(root.appendingPathComponent(Self.later).appendingPathComponent(name))
        }
    }

    /// Copies what a task takes along as it goes on the list: by the night a file may be gone, or changed, or on a disk that
    /// is no longer there. One of the project's that the worktree has goes from there all the same (`LaterTask.files(in:)`).
    @concurrent func keep(_ task: LaterTask) async throws(LooseFiles.Refusal) -> LaterTask {
        var task = task
        let folder = folder(task.id)
        do throws(LooseFiles.Refusal) {
            for index in task.files.indices where !task.files[index].path.isEmpty {
                let file = task.files[index], mine = Fence.within(Fence.real(file.path), Fence.real(task.folder))
                // The task's chat reads what goes with it, and one before it may have left the link.
                if KeptFiles(readable: [task.folder], into: "").planted(file.path) { throw LooseFiles.Refusal(words: LooseFiles.planted((file.path as NSString).lastPathComponent)) }
                var directory: ObjCBool = false
                if fm.fileExists(atPath: file.path, isDirectory: &directory), directory.boolValue {
                    if mine { continue }
                    throw LooseFiles.Refusal(words: LooseFiles.shut((file.path as NSString).lastPathComponent, aside: true))
                }
                let copy = try LooseFiles.bring(file.path, named: (file.path as NSString).lastPathComponent, into: folder.path, aside: true, inside: mine ? task.folder : nil).path
                if mine { task.files[index].copy = copy } else { task.files[index].path = copy }
            }
        } catch {
            forget(task.id)
            throw error
        }
        return task
    }
}
