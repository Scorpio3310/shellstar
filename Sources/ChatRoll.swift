import Foundation
import Observation

// The list of all earlier chats: every conversation of every harness in the folders the app lists, and in their worktrees. Go To…
// and Show All look in it. A project's page reads its own folder's newest fifty of each harness; this one has them all, so it
// goes by the look at the records that the search inside chats goes by (`ChatRecords.survey`): which there are, without opening
// one, and then only those whose record changed since are read for their titles.
//
// It is only in memory. A chat's title is mostly the person's first words in it, and a second copy of those on the disk is what
// Search Inside Chats asks about. Nothing of it is read before somebody looks for something.

/// A conversation in the list.
struct RolledChat: Identifiable, Equatable, Sendable {
    var chat: Chat
    /// The folder it ran in, as the app lists it.
    var folder: String
    /// The project it is listed under, and where it works in one of its worktrees that one's branch.
    var place: String
    var branch: String?
    /// How its record was when it was read (`ChatRecord.stamp`).
    var stamp: String
    /// What is looked for in it, folded once (`GoToWords`).
    var words: GoToWords
    var id: String { chat.key }
}

/// The projects with their worktrees, as folders of chats: whose each one is.
struct RollGround: Sendable {
    struct Place: Sendable, Equatable { var project: String; var branch: String? }
    var folders: [String] = []
    var places: [String: Place] = [:]

    init() {}
    /// Read from git's own files, without a process. It looks at every folder, so it runs away from the main thread.
    init(_ projects: [(path: String, pinned: Bool)]) {
        let real = Dictionary(projects.map { (SidebarWorktree.real($0.path), $0.path) }) { first, _ in first }
        for (path, pinned) in projects {
            folders.append(path)
            // As the sidebar has it: a worktree is under the repository it was made from, unless it was pinned.
            if !pinned, let tree = SidebarWorktree.read(path), let origin = real[tree.origin] { places[path] = Place(project: origin, branch: tree.branch) }
            else { places[path] = Place(project: path) }
        }
        for (path, _) in projects where places[path]?.branch == nil {
            for tree in Self.trees(of: path) where places[tree.folder] == nil && real[SidebarWorktree.real(tree.folder)] == nil {
                folders.append(tree.folder)
                places[tree.folder] = Place(project: path, branch: tree.branch)
            }
        }
    }
    /// A repository's linked worktrees, with the project's own folder in each: git names them in its `worktrees`.
    static func trees(of project: String) -> [(folder: String, branch: String)] {
        guard let (top, data) = Git.place(for: project), folder(top.appendingPathComponent(".git").path) else { return [] }
        let here = SidebarWorktree.real(project), root = SidebarWorktree.real(top.path), inner = here.hasPrefix(root + "/") ? String(here.dropFirst(root.count)) : ""
        let kept = data.appendingPathComponent("worktrees", isDirectory: true)
        return ((try? fm.contentsOfDirectory(atPath: kept.path)) ?? []).sorted().prefix(200).compactMap { name in
            guard let line = try? String(contentsOf: kept.appendingPathComponent(name + "/gitdir"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                  line.hasPrefix("/"), line.hasSuffix("/.git"), printable(line) else { return nil }
            let folder = String(line.dropLast(5)) + inner
            return (folder, Git.repository(folder)?.branch ?? name)
        }
    }
}

@MainActor @Observable final class ChatRoll {
    /// What the app tells when it is asked.
    struct Source {
        var projects: @MainActor () -> [(path: String, pinned: Bool)] = { [] }
        /// The Chat view's conversations, which some harnesses' lists leave out.
        var views: @MainActor () -> [ViewChat] = { [] }
    }
    /// How far the reading is.
    struct Reading: Equatable { var done: Int; var of: Int }

    /// The newest first. Hidden ones are in it: whoever shows them asks the notes (`ChatLabels`).
    private(set) var chats: [RolledChat] = []
    /// Another number with every change of the list.
    private(set) var version = 0
    /// Nil while nothing is read. Known once it is known how many there are.
    private(set) var reading: Reading?
    /// A look is under way that may still find something.
    private(set) var busy = false
    /// Everything there was at the last look has been read.
    private(set) var whole = false
    /// The harnesses whose records are there and could not be read at the last look.
    private(set) var unsure: [String] = []

    @ObservationIgnored var source = Source()
    /// Nil: there is nowhere to look, as in the checks, which give places of their own.
    @ObservationIgnored let places: ChatRecords.Places?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var looked: (projects: [String], at: ContinuousClock.Instant)?
    /// Records that are no chat of the person's, by how they were when that was seen: one without a prompt, a helper's.
    @ObservationIgnored private var none: [String: String] = [:]
    /// How many conversations were read for their titles so far. The checks count.
    @ObservationIgnored private(set) var opened = 0
    /// How long a look is good for, and how often the list is told on while it is read.
    static let fresh = Duration.seconds(20), often = Duration.milliseconds(250)
    /// So many are read at a time. Between two batches a project's page, whose list is read on the same queue, has its turn.
    nonisolated static let batch = 20

    init(places: ChatRecords.Places?) { self.places = places }
    static func standard() -> ChatRoll {
        #if TESTING
        ChatRoll(places: nil)
        #else
        ChatRoll(places: .standard)
        #endif
    }

    /// Looks at the records again, at most once in a while unless the projects changed.
    func look(again: Bool = false) {
        guard let places else { whole = true; return }
        let projects = source.projects(), names = projects.map { ($0.pinned ? "+" : "-") + $0.path }.sorted()
        if !again, let looked, looked.projects == names, busy || looked.at.duration(to: .now) < Self.fresh { return }
        job?.cancel()
        looked = (names, .now)
        busy = true
        let views = source.views()
        job = Task { [weak self] in
            await self?.read(projects, views, places)
            guard let self, !Task.isCancelled else { return }
            (self.busy, self.reading) = (false, nil)
        }
    }
    /// Waits for the look that is under way. Only the checks do.
    func settled() async { while let job, busy { await job.value } }

    /// A conversation that its harness has no longer.
    func forget(_ key: String) {
        guard let at = chats.firstIndex(where: { $0.id == key }) else { return }
        chats.remove(at: at)
        version += 1
    }

    private func read(_ projects: [(path: String, pinned: Bool)], _ views: [ViewChat], _ places: ChatRecords.Places) async {
        guard let (ground, folders) = await Histories.reading({ let ground = RollGround(projects); return (ground, ChatRecords.Folders(ground.folders)) }), !Task.isCancelled,
              let survey = await Histories.reading({ ChatRecords.survey(folders, views: views, places: places) }), !Task.isCancelled else { return }
        let known = Dictionary(chats.map { ($0.id, $0) }) { first, _ in first }
        var kept: [RolledChat] = [], news: [ChatRecord] = []
        for record in survey.records {
            if none[record.key] == record.stamp { continue }
            guard let old = known[record.key], old.stamp == record.stamp, record.folder == nil || record.folder == old.folder,
                  let place = ground.places[old.folder], record.view != nil || !old.chat.inView else { news.append(record); continue }
            var chat = old
            chat.chat.inView = record.view != nil
            if (chat.place, chat.branch) != (place.project, place.branch) {
                (chat.place, chat.branch) = (place.project, place.branch)
                chat.words = Self.words(chat)
            }
            kept.append(chat)
        }
        // Of a harness whose records can't be read just now, and of a project whose folder is away, nothing is known to be gone.
        if !survey.unsure.isEmpty || !survey.away.isEmpty {
            let there = Set(survey.records.map(\.key))
            kept += chats.filter { survey.untold($0.chat.harness, $0.folder) && !there.contains($0.id) && ground.places[$0.folder] != nil }
        }
        let names = survey.unsure.sorted()
        if unsure != names { unsure = names }
        var done = survey.records.count - news.count, told = ContinuousClock.now
        let all = survey.records.count
        // One that is read again stays in its place meanwhile, as it was.
        var standing = Dictionary(kept.map { ($0.id, $0) }) { first, _ in first }
        for record in news { if let old = known[record.key], ground.places[old.folder] != nil { standing[record.key] = old } }
        // The records are in their order already, but for a harness that says another time in one than its file has: so there is next
        // to nothing to sort each time, and nothing to compare.
        var changed = kept.count != chats.count || !news.isEmpty || !zip(kept, chats).allSatisfy { $0.id == $1.id && $0.place == $1.place && $0.branch == $1.branch && $0.chat.inView == $1.chat.inView }
        let named = Set(survey.records.map(\.key)), order = survey.records.map(\.key) + kept.map(\.id).filter { !named.contains($0) }
        func tell() {
            if changed {
                chats = order.compactMap { standing[$0] }.sorted { $0.chat.time != $1.chat.time ? $0.chat.time > $1.chat.time : $0.id < $1.id }
                version += 1
                changed = false
            }
            let now = news.isEmpty ? nil : Reading(done: done, of: all)
            if reading != now { reading = now }
            told = .now
        }
        tell()
        for from in stride(from: 0, to: news.count, by: Self.batch) {
            let part = Array(news[from ..< min(from + Self.batch, news.count)])
            guard let found = await Histories.reading({ part.map { ($0, ChatRoll.rolled($0, folders, ground, places)) } }), !Task.isCancelled else { return }
            for (record, chat) in found {
                standing[record.key] = chat
                none[record.key] = chat == nil ? record.stamp : nil
            }
            changed = true
            opened += part.count
            done += part.count
            if told.duration(to: .now) >= Self.often { tell() }
        }
        tell()
        if !whole { whole = true }
    }

    /// A record as the list has it. Nil for one that is no chat of the person's.
    nonisolated private static func rolled(_ record: ChatRecord, _ folders: ChatRecords.Folders, _ ground: RollGround, _ places: ChatRecords.Places) -> RolledChat? {
        guard let (folder, found) = ChatRecords.chat(record, folders, places: places), let place = ground.places[folder] else { return nil }
        // As in a project's list: none later than now.
        guard let chat = PickerState.past([found], now: Date()).first else { return nil }
        var rolled = RolledChat(chat: chat, folder: folder, place: place.project, branch: place.branch, stamp: record.stamp, words: GoToWords())
        rolled.words = words(rolled)
        return rolled
    }
    nonisolated static func words(_ chat: RolledChat) -> GoToWords {
        GoToWords(name: chat.chat.title, beside: [Project(path: chat.place).name, chat.branch ?? "", Harness.named(chat.chat.harness).name])
    }
}
