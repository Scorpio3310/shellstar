import Foundation

// What a chat changed, from one source for a turn's card, Review and Undo: the pictures of the project before and after each
// turn, which have what a command wrote, deleted or moved as well as what the harness said it edited. What the harness said
// stands for what they don't have: a file outside the project, one git ignores, and a turn without pictures.

/// What the person took back in Review, by the turns' pictures. It is kept with the parts of what the harness said
/// (`ChatRevert.key`), and told from those by its first character.
struct ChatTaken: Equatable {
    struct Turn: Equatable {
        /// Every file of it.
        var all = false
        var files = Set<UndoPath>()
        /// The parts of files, by file, with their lines.
        var parts: [UndoPath: (count: Int, added: Int, removed: Int)] = [:]
        static func == (a: Self, b: Self) -> Bool { a.all == b.all && a.files == b.files && a.parts.mapValues(\.count) == b.parts.mapValues(\.count) }
    }
    private(set) var turns: [UUID: Turn] = [:]
    /// The files of which parts are kept by what the harness said: in them that goes on, for every turn.
    private(set) var said = Set<String>()
    /// The parts taken back by what the harness said: the file and the digest of the part's lines, whichever of several alike it was.
    private(set) var parts = Set<String>()

    init(_ reverted: Set<String> = []) {
        for mark in reverted {
            guard mark.hasPrefix(Self.sign) else {
                let own = mark.hasPrefix(Self.beside) ? mark.dropFirst() : Substring(mark)
                parts.insert(String(own.hasSuffix("\u{1}*") ? own : own[..<(own.lastIndex(of: "#") ?? own.endIndex)]))
                if !mark.hasPrefix(Self.beside), let path = mark.split(separator: "\u{1}", omittingEmptySubsequences: false).first { said.insert(String(path)) }
                continue
            }
            let parts = mark.dropFirst().split(separator: "\u{1}", omittingEmptySubsequences: false)
            guard parts.count >= 2, let id = UUID(uuidString: String(parts[0])) else { continue }
            if parts.count == 2 { turns[id, default: Turn()].all = true; continue }
            let path = UndoPath(String(parts[1]))
            if parts[2] == "*" { turns[id, default: Turn()].files.insert(path); continue }
            let numbers = parts[2].split(separator: ":").dropFirst().compactMap { Int($0) }
            guard numbers.count == 2 else { continue }
            let old = turns[id, default: Turn()].parts[path] ?? (0, 0, 0)
            turns[id, default: Turn()].parts[path] = (old.count + 1, old.added + numbers[0], old.removed + numbers[1])
        }
    }
    static func == (a: Self, b: Self) -> Bool { a.turns == b.turns && a.said == b.said && a.parts == b.parts }

    /// The whole file of a turn is back as it was.
    func whole(_ turn: UUID, _ path: UndoPath) -> Bool { turns[turn].map { $0.all || $0.files.contains(path) } ?? false }
    /// How many of a turn's files are back, of the ones that are named here.
    func count(_ turn: UUID) -> Int { turns[turn]?.files.count ?? 0 }

    private static let sign = "\u{2}"
    /// A part that the harness said, of a file that the pictures have in another turn.
    static let beside = "\u{3}"
    static func all(_ turn: UUID) -> String { sign + turn.uuidString + "\u{1}*" }
    static func file(_ turn: UUID, _ path: UndoPath) -> String { sign + turn.uuidString + "\u{1}" + path.text + "\u{1}*" }
    static func part(_ turn: UUID, _ path: UndoPath, _ hunk: DiffModel.Hunk, _ occurrence: Int) -> String {
        let added = hunk.lines.count { $0.kind == .added }, removed = hunk.lines.count { $0.kind == .removed }
        let digest = ChatRevert.key("", hunk, occurrence).dropFirst()
        return sign + turn.uuidString + "\u{1}" + path.text + "\u{1}" + digest + ":\(added):\(removed)"
    }
}

/// A file as the chat changed it, with where each of its parts comes from.
struct ChatChangedFile {
    /// One turn's change of it, as the pictures have it.
    struct Step: Equatable {
        var turn: UUID
        var path: UndoPath
        /// It is in a repository inside the project, which has pictures of its own.
        var inner = false
        /// The harness said that it changed it in that turn.
        var said = false
    }
    var file: DiffModel
    /// What each part is taken back by.
    var marks: [String] = []
    /// The turns whose pictures have it, oldest first, and whether that is all that is known of it here.
    var steps: [Step] = []
    var whole = true
    /// The turns of the chat of which something of it stands.
    var by: Set<String> = []

    /// What is left of it once the parts in `reverted` are left out. Nil when that is nothing.
    func left(_ reverted: Set<String>) -> DiffModel? {
        guard !marks.isEmpty, !reverted.isEmpty else { return file }
        // One that was made empty, or is not text, goes by its name.
        if file.hunks.isEmpty { return marks.contains(where: reverted.contains) ? nil : file }
        var left = file
        left.hunks = zip(file.hunks, marks).filter { !reverted.contains($0.1) }.map(\.0)
        return left.hunks.isEmpty ? nil : left
    }
}

/// The files of a turn that are at its end just as the harness's edits leave them, by their places in the pictures.
struct ChatSure: Equatable, Sendable {
    var files = Set<UndoPath>()
    /// The disk takes capitals and small letters for the same.
    var folds = false

    func contains(_ path: UndoPath) -> Bool { files.contains(folds ? path.folded : path) }
}

/// Whose work the changes in a file are, as far as that can be told: by the same signs as the sheet of a turn's Undo.
struct ChatOwner: Equatable {
    enum Kind: Equatable {
        /// What the harness said that it did is all that happened to it.
        case chat
        /// The harness changed it, and something else did as well: only the harness's own lines go back.
        case both
        /// The harness said nothing of it: a command changed it, or somebody else.
        case unsaid
    }
    var kind = Kind.chat
    /// The app was closed before the turn's end, or another chat worked in the folder.
    var closed = false
    var others = false

    /// Revert All leaves it, as Undo's sheet has it without a tick.
    var stays: Bool { kind == .unsaid && (closed || others) }
    /// Who may have done it, to begin a sentence with.
    var who: String {
        closed ? "A command of the chat, or you until \(appName) was opened again," : others ? "A command of the chat, another chat, or you while a turn ran" : "A command of the chat, or you while a turn ran,"
    }
    func words(_ file: DiffModel) -> String {
        who + (kind == .both ? " changed this file too" : file.created ? " made this file" : file.deleted ? " deleted this file" : " changed this file") + "."
    }
}

/// A file's change as it was read from the pictures, taken apart once: its parts and what each is taken back by, or the words
/// for why there are none.
struct ChatReadLines: Sendable {
    var hunks: [DiffModel.Hunk] = []
    var marks: [String] = []
    var words: String?

    init(words: String) { self.words = words }
    init(_ lines: UndoLines, _ turn: UUID, _ path: UndoPath) {
        guard case .text(let text) = lines else {
            if case .words(let said) = lines { words = said }
            return
        }
        hunks = DiffModel.parse(text).first?.hunks ?? []
        if hunks.isEmpty { words = UndoLines.unread }
        var times: [String: Int] = [:]
        marks = hunks.map { hunk in
            let name = ChatRevert.key("", hunk), time = times[name, default: 0]
            times[name] = time + 1
            return ChatTaken.part(turn, path, hunk, time)
        }
    }
    /// All of a turn's, beside the window's work.
    @concurrent static func all(_ lines: [UndoPath: UndoLines], _ turn: UUID) async -> [UndoPath: ChatReadLines] {
        Dictionary(uniqueKeysWithValues: lines.map { ($0.key, ChatReadLines($0.value, turn, $0.key)) })
    }
}

/// The list of a chat's changes, and what it was made of: views ask for it more often than any of that changes. Review, and the
/// strip over the composer, are both this list.
struct ChatListed {
    var turns: [ChatTurn]
    /// What the harness has said so far of the turn that runs, which is another one at every word.
    var open: [DiffModel]?
    var stamp: Int
    var reverted: Set<String>
    var files: [ChatChangedFile]
    var standing: [DiffModel]
    /// Of these, the ones outside the project, by their paths. The pictures have none: only for the others the disk is asked.
    var outside: Set<String>
    /// The lines of all that stands, together.
    var added = 0
    var removed = 0
    /// The turns that changed any of it.
    var by: Set<String> = []
    /// What the turns changed that is never copied, once each, for Review to name.
    var asides: [UndoAside] = []
    /// What may be this chat's work or the person's: it is named apart and doesn't count.
    var maybe: [DiffModel] = []
    /// The repositories inside the project that have any of it, by their names there.
    var repositories: [String] = []
    /// Whose work the files are, by their paths: of those that the pictures have, once that was looked at (`ChatUndo.judge`).
    var owners: [String: ChatOwner] = [:]
    /// What is known to be missing, but for what the turn that runs may have done: each in a sentence.
    var least: [String] = []
    /// Something outside the project may be missing.
    var unheard = false
    /// Why what a command changed is not known, in one of the turns that are over.
    var blind: UndoReason?
    /// The turns made files that git ignores.
    var ignored = false
}

extension ChatUndo {
    /// Whether the chat's turns so far are all known here, with every file they changed.
    var known: Bool { looking == 0 }
    /// The files that the harness made in a turn and that are not there any more, but for those that a picture has.
    func gone(in turn: String) -> Set<String> {
        guard let gone = passed[turn]?.files else { return [] }
        guard let files = (turns[turn] ?? without[turn]).map({ names[$0.id] ?? $0.files }) ?? (glanced?.turn == turn ? glanced?.files : nil) else { return gone }
        let there = Set(files.map { UndoPath($0.shown).folded })
        return gone.filter { !there.contains(Self.key($0, folder: folder)) }
    }
    /// The turns of which nothing is left with that: no picture has anything of them either.
    var vanished: Set<String> { Set(passed.filter { $0.value.all && turns[$0.key] == nil && without[$0.key] == nil }.keys) }

    /// Why what the commands of a turn changed is not known: it ran one, and there are no pictures. Nil when it is known, and when
    /// there is no saying, as a turn that changed nothing left nothing either before these were written down (`since`).
    func blind(_ turn: ChatTurn) -> UndoReason? { Self.ran(turn) ? blind(turn.id, open: turn.open, began: turn.began, ended: turn.ended) : nil }
    private func blind(_ id: String, open: Bool, began: Date?, ended: Date?) -> UndoReason? {
        guard turns[id] == nil, !ending.contains(id), !unchanged(id) else { return nil }
        if let kept = without[id] { return kept.before.isEmpty ? kept.missing : nil }
        if let reason = unpictured(id) ?? gaps[id] ?? off { return reason }
        guard keeps else { return .off }
        if open, dark == id { return .late }
        guard !open, looking == 0, let ended = ended ?? began else { return nil }
        if Date().timeIntervalSince(ended) > age { return .gone }
        return since.map { (began ?? ended) > $0 } == true ? .unseen : nil
    }
    /// Why a turn that is over may have changed more than its card has, each reason in a sentence: those of the line over the composer, for
    /// this turn alone. The chat itself isn't asked, which is another one at every word that comes.
    func least(_ id: String) -> [String] {
        // Asked for the card's sake: of what is looked up here not all is observed.
        _ = stamp
        let kept = turns[id] ?? without[id], maybe = unsure(id).count + (later[id]?.count ?? 0), blind = commanded[id].flatMap { blind(id, open: false, began: $0.began, ended: $0.ended) }
        return [blind.map(ChatChangesStrip.blind)].compactMap(\.self) + ChatChangesStrip.unlisted(kept?.unlisted ?? [], unread: kept?.unread ?? [])
            + (maybe > 0 ? [ChatChangesStrip.maybe(maybe)] : []) + (unheard.contains(id) ? [ChatChangesStrip.unheard] : [])
    }
    /// One name for a file, however the harness writes it, on a disk that may take capitals and small letters for the same.
    nonisolated static func key(_ path: String, folder: String) -> UndoPath { UndoPath(ChatRevert.relative(path, folder: folder)).folded }

    /// Every file that a turn with pictures changed and that is not back as it was: by an undo, or in Review.
    func left(_ turn: UndoTurn, _ taken: ChatTaken) -> [UndoFile] {
        let undone = turn.undone.map { Set($0.files).subtracting($0.stayed) } ?? []
        // An undo leaves what is in a repository inside.
        return ((names[turn.id] ?? turn.files).filter { !undone.contains($0.path) } + inner(turn)).filter { !taken.whole(turn.id, $0.path) }
    }
    /// Whose work these files are. One is left out as long as a turn of it wasn't looked at.
    func owners(_ files: [ChatChangedFile]) -> [String: ChatOwner] {
        guard !sure.isEmpty else { return [:] }
        let kept = Dictionary(turns.values.map { ($0.id, $0) }) { first, _ in first }
        var owners: [String: ChatOwner] = [:]
        for file in files {
            // A turn that can't be undone has nothing that goes back from its pictures.
            let steps = file.steps.filter { kept[$0.turn] != nil }
            guard !steps.isEmpty, steps.allSatisfy({ sure[$0.turn] != nil }) else { continue }
            var owner = ChatOwner()
            for step in steps where sure[step.turn]?.contains(step.path) == false {
                if step.said { owner.kind = .both } else if owner.kind == .chat { owner.kind = .unsaid }
                if kept[step.turn]?.cut == true { owner.closed = true }
                if kept[step.turn]?.others.isEmpty == false { owner.others = true }
            }
            owners[file.file.path] = owner
        }
        return owners
    }
    /// The files that a turn changed in repositories inside the project.
    func inner(_ turn: UndoTurn) -> [UndoFile] { (inners[turn.id] ?? turn.inner ?? []).flatMap(\.files) }
    /// A turn with all its files named, for its card.
    func named(_ turn: UndoTurn) -> UndoTurn {
        guard names[turn.id] != nil || inners[turn.id] != nil else { return turn }
        var turn = turn
        turn.files = names[turn.id] ?? turn.files
        turn.inner = inners[turn.id] ?? turn.inner
        return turn
    }

    /// What a turn changed: `said` is what the harness said of it. For each file its name among the files, the change, what its
    /// parts are taken back by, and its place in the pictures. `seen` counts the parts that the harness said.
    func changes(of turn: ChatTurn, said: [DiffModel], taken: ChatTaken, seen: inout [String: Int]) -> [(key: UndoPath, file: DiffModel, marks: [String], step: ChatChangedFile.Step?)] {
        let said = whole(said, of: turn.id, taken: taken)
        let kept = turns[turn.id] ?? without[turn.id]
        var all: [(key: UndoPath, file: DiffModel, marks: [String], step: ChatChangedFile.Step?)] = [], had = Set<UndoPath>()
        /// The files that the harness said, by name.
        let edits = Dictionary(said.map { (Self.key($0.path, folder: folder), $0) }) { first, _ in first }
        // Everything the harness said is counted, whatever is shown for it: its parts have the same names then in each case.
        let keys = Dictionary(said.map { file in (file.path, file.hunks.isEmpty ? [ChatRevert.whole(file.path)] : ChatRevert.keyed(file, seen: &seen).map(\.key)) }) { $0 + $1 }
        if let kept {
            let there = Set(left(kept, taken).map(\.path)), read = lines[kept.id], own = names[kept.id] ?? kept.files
            for (index, file) in (own + inner(kept)).enumerated() {
                let inside = index >= own.count
                let name = UndoPath(file.shown).folded, mine = edits[name]
                // What was begun by what the harness said goes on by that. And where a turn can't be undone, its picture from
                // before may be an old one: the harness knows its own edits better.
                if let mine, taken.said.contains(mine.path) || kept.missing != nil { continue }
                had.insert(name)
                guard there.contains(file.path) else { continue }
                var model = DiffModel(path: mine?.path ?? folder + "/" + (file.renamed ?? file.shown), oldPath: file.renamed == nil ? nil : folder + "/" + file.shown, created: file.kind == .new, deleted: file.kind == .deleted), marks: [String] = []
                if let read = read?[file.path] { (model.hunks, model.words, marks) = (read.hunks, read.words, read.marks) } else { model.words = DiffModel.reading }
                if model.hunks.isEmpty {
                    let back = taken.turns[kept.id]?.parts[file.path]
                    model.counted = .init(added: max(0, (file.added ?? 0) - (back?.added ?? 0)), removed: max(0, (file.removed ?? 0) - (back?.removed ?? 0)))
                }
                // The one part of a file that was made or deleted is the file.
                model.parts = file.kind == .changed && kept.missing == nil
                if let reason = kept.missing { model.stays = "Can’t be put back: " + reason.because } else if inside, model.words != DiffModel.reading, model.hunks.isEmpty { model.stays = DiffModel.innerStays }
                all.append((name, model, marks, ChatChangedFile.Step(turn: kept.id, path: file.path, inner: inside, said: mine != nil)))
            }
        }
        // In the turn that runs the harness's own edits stand as it said them, and what its commands did beside them.
        if kept == nil, let glanced, glanced.turn == turn.id {
            for file in glanced.files + glanced.inner.flatMap(\.files) {
                let name = UndoPath(file.shown).folded
                guard edits[name] == nil else { continue }
                had.insert(name)
                var model = DiffModel(path: folder + "/" + (file.renamed ?? file.shown), oldPath: file.renamed == nil ? nil : folder + "/" + file.shown, created: file.kind == .new, deleted: file.kind == .deleted)
                (model.words, model.stays, model.parts) = (DiffModel.later, DiffModel.waits, false)
                model.counted = .init(added: file.added ?? 0, removed: file.removed ?? 0)
                all.append((name, model, [], nil))
            }
        }
        // A file that is never copied has changed all the same, whatever an undo has put back: by its name, and without its lines.
        let own = Set(said.map { Self.key($0.path, folder: folder) })
        for aside in kept?.aside ?? (glanced?.turn == turn.id ? glanced?.aside : nil) ?? [] where aside.file {
            let name = UndoPath(aside.shown).folded
            guard !own.contains(name), had.insert(name).inserted else { continue }
            var model = DiffModel(path: folder + "/" + aside.shown, created: aside.kind == .new, deleted: aside.kind == .deleted)
            (model.words, model.stays, model.parts) = (aside.words, UndoAside.stays, false)
            all.append((name, model, [], nil))
        }
        // A file that an undo put back is not changed any more, whoever said that it was.
        let undone = Set((kept?.undoneFiles ?? []).map { UndoPath($0).folded }), gone = gone(in: turn.id)
        for file in said {
            let name = Self.key(file.path, folder: folder)
            guard !had.contains(name), !undone.contains(name), !gone.contains(file.path) else { continue }
            var file = file
            if file.binary { (file.hunks, file.words, file.stays) = ([], UndoLines.binary, "It is not text, and there is no copy of it as it was.") } else if file.hunks.isEmpty, file.created, file.words == nil { file.words = UndoLines.empty }
            all.append((name, file, file.binary || file.words == DiffModel.unkept ? [] : keys[file.path] ?? [], nil))
        }
        for file in outside(turn.id, but: Set(edits.keys)) where !had.contains(Self.key(file.path, folder: folder)) { all.append((Self.key(file.path, folder: folder), file, [], nil)) }
        // As the turn's card has them: what the harness said first, in its order, then the others by name. When a command
        // wrote a file nobody knows.
        var order: [UndoPath: Int] = [:]
        for file in said {
            for path in [file.path, file.oldPath].compactMap(\.self).map({ Self.key($0, folder: folder) }) where order[path] == nil { order[path] = order.count }
        }
        return all.enumerated().sorted { (order[$0.element.key] ?? .max, $0.offset) < (order[$1.element.key] ?? .max, $1.offset) }.map(\.element)
    }

    /// What a turn's commands are known to have changed outside the project, without what the harness said itself.
    func outside(_ turn: String, but own: Set<UndoPath>) -> [DiffModel] {
        (outsides[turn] ?? []).filter { $0.sure && !own.contains(Self.key($0.path, folder: folder)) }.map { Self.outside($0, DiffModel.elsewhere) }
    }
    private static func outside(_ file: UndoOutside, _ words: String) -> DiffModel {
        var model = DiffModel(path: file.path, oldPath: file.old, created: file.kind == .new, deleted: file.kind == .deleted)
        (model.words, model.stays, model.parts) = (words, DiffModel.elsewhereStays, false)
        model.counted = .init(added: file.added ?? 0, removed: file.removed ?? 0)
        return model
    }
    /// The files outside the project that another program may have changed.
    func unsure(_ turn: String) -> [DiffModel] { (outsides[turn] ?? []).filter { !$0.sure }.map { Self.outside($0, DiffModel.unsure) } }
    /// A file that is not sure to be the chat's, with why.
    static func maybe(_ file: UndoFile, _ why: String, folder: String) -> DiffModel {
        var model = DiffModel(path: folder + "/" + (file.renamed ?? file.shown), oldPath: file.renamed == nil ? nil : folder + "/" + file.shown, created: file.kind == .new, deleted: file.kind == .deleted)
        (model.words, model.stays, model.parts) = (why, why, false)
        model.counted = .init(added: file.added ?? 0, removed: file.removed ?? 0)
        return model
    }
    /// The files whose names a turn does not keep, for a turn that changed very many.
    func name(_ turn: UndoTurn) {
        let own = turn.count > turn.files.count && names[turn.id] == nil && !turn.before.isEmpty, inner = turn.shortened && inners[turn.id] == nil
        guard own || inner else { return }
        looking += 1
        Task { [weak self, store] in
            if own, case .success(let all) = await store.files(of: turn.id) { self?.names[turn.id] = all }
            if inner { self?.inners[turn.id] = await store.inners(of: turn.id) }
            self?.looking -= 1
        }
    }
    /// Reads the lines of every turn that has not been read, the newest first: Review shows them.
    func read() async {
        for turn in (Array(turns.values) + without.values).sorted(by: { $0.ended > $1.ended }) where lines[turn.id] == nil && !turn.before.isEmpty {
            if turn.count > turn.files.count, names[turn.id] == nil, case .success(let all) = await store.files(of: turn.id) { names[turn.id] = all }
            if turn.shortened, inners[turn.id] == nil { inners[turn.id] = await store.inners(of: turn.id) }
            switch await store.lines(of: turn.id) {
            case .success(let read): lines[turn.id] = await ChatReadLines.all(read, turn.id)
            case .failure: lines[turn.id] = Dictionary(((names[turn.id] ?? turn.files) + inner(turn)).map { ($0.path, ChatReadLines(words: UndoLines.unread)) }) { first, _ in first }
            }
        }
    }
    /// Puts whole files back from the pictures. Nil when there is no knowing how it went, with the reason.
    func takeBack(_ files: [UndoBack]) async -> Result<UndoTaken, UndoReason> { await store.takeBack(files) }
}

extension DiffModel {
    /// The lines added and removed, where the lines themselves are not here.
    struct Counted: Equatable, Sendable {
        var added: Int
        var removed: Int
    }
    /// Of a file that changed after a turn was over, while something it had left ran on.
    static let after = "It changed after the turn was over: by something the turn left running, or by you."
    /// Of a file outside the project that a command changed, and of one that another program may have changed.
    static let elsewhere = "A command changed it. Which lines isn’t known."
    static let elsewhereStays = "It is outside the project, and there is no copy of it as it was."
    static let unsure = "It changed while a command of the chat ran: by that, or by another program."
    static let reading = "Reading the changes…"
    /// Of a file that a command of the turn that runs has changed.
    static let later = "Its lines show once the turn is over."
    static let waits = "It can be put back once the turn is over."
    /// Of a file in a repository inside the project: only what Review shows can be taken back there.
    static let innerStays = "It is in a repository of its own, and without lines to show it isn’t put back."
    /// Of a file that only the app remembers the harness's word for (`ChatUndo.spoken`), and of one it says less of than it did.
    static let unkept = "Only how many lines changed was kept, and not which."
    static let unkeptPart = "Only some of the changed lines were kept."
    static let unkeptStays = "The lines weren’t all kept, so it can’t be put back here."
}

/// One place in which the chat changed files, for Review.
struct ChangedPlace: Identifiable, Equatable {
    enum Kind: Equatable { case project, repository, outside, maybe }
    var kind: Kind
    var name: String
    var files: [DiffModel]
    var id: String { "\(kind):" + name }
}

extension UndoSaid {
    init(_ file: DiffModel) {
        path = file.path
        old = file.oldPath
        made = file.created && !file.deleted ? true : nil
        gone = file.deleted ? true : nil
        parts = file.hunks.map { hunk in
            Part(digest: String(ChatRevert.key("", hunk).dropFirst().prefix(while: { $0 != "#" })), added: hunk.lines.count { $0.kind == .added }, removed: hunk.lines.count { $0.kind == .removed })
        }
    }
    var lines: Int { parts.reduce(0) { $0 + $1.added + $1.removed } }
}

extension ChatSessionController {
    /// Everything the chat changed, file by file, in the order it first changed them, with what was taken back.
    private var changed: [ChatChangedFile] { allChanges.files }
    /// What the chat changed that is not back as it was, file by file: what Review lists. The numbers are those of the turns'
    /// cards.
    var standing: [DiffModel] { allChanges.standing }
    var allChanges: ChatListed {
        let turns = turns, stamp = undo.stamp, reverted = reverted
        // The turn that runs is another one at every word that comes, and what it changed is mostly what it was.
        let open = turns.last.flatMap { $0.open ? ChatChanges.of($0, in: folder) : nil }
        if let open, let made = changeList, made.stamp == stamp, made.reverted == reverted, made.open == open, made.turns.count == turns.count,
           made.turns.last?.id == turns.last?.id, made.turns.dropLast() == turns.dropLast() { return made }
        // A turn that has not changed shares its items' storage with the one kept, and is told from it at once.
        if open == nil, let made = changeList, made.stamp == stamp, made.reverted == reverted, made.turns == turns { return made }
        let files = gathered(turns)
        let outside = files.filter { $0.steps.isEmpty && ChatChanges.outside($0.file.path, folder: folder) }.map(\.file.path)
        var list = ChatListed(turns: turns, open: open, stamp: stamp, reverted: reverted, files: files, standing: [], outside: Set(outside))
        for file in files {
            guard let left = file.left(reverted) else { continue }
            list.standing.append(left)
            list.added += left.added
            list.removed += left.removed
            list.by.formUnion(file.by)
        }
        list.owners = undo.owners(files)
        var seen = Set<String>()
        let kept = turns.compactMap { undo.turns[$0.id] ?? undo.without[$0.id] }
        list.asides = (kept.flatMap(\.aside) + (undo.glanced?.aside ?? [])).filter { seen.insert($0.shown).inserted }
        list.repositories = list.asides.filter { !$0.file }.map(\.shown)
        // Of the turn that runs, as the last look has it.
        var now = UndoTurn(harness: "", turn: "", began: .distantPast, ended: .distantPast)
        (now.aside, now.inner) = (undo.glanced?.aside ?? [], undo.glanced?.inner)
        list.least = ChatChangesStrip.unlisted((kept + [now]).flatMap(\.unlisted), unread: kept.flatMap { $0.unread ?? [] })
        // What the harness wrote itself is there by its word.
        let named = turns.flatMap { undo.turns[$0.id].flatMap { $0.undone == nil ? $0.ignored : nil } ?? [] } + (undo.glanced?.ignored ?? [])
        if !named.isEmpty {
            let own = files.filter { $0.steps.isEmpty }.map { ChatUndo.key($0.file.path, folder: folder) }
            list.ignored = named.contains { name in
                let name = UndoPath(name).folded
                return !own.contains { $0 == name || $0.below(name) }
            }
        }
        if !undo.later.isEmpty || !undo.outsides.isEmpty {
            var had = Set(files.flatMap { [$0.file.path, $0.file.oldPath].compactMap(\.self) }.map { ChatUndo.key($0, folder: folder) })
            for turn in turns {
                let some = (undo.later[turn.id] ?? []).map { ChatUndo.maybe($0, DiffModel.after, folder: folder) } + undo.unsure(turn.id)
                for file in some where had.insert(ChatUndo.key(file.path, folder: folder)).inserted { list.maybe.append(file) }
            }
            if !list.maybe.isEmpty { list.least.append(ChatChangesStrip.maybe(list.maybe.count)) }
        }
        list.unheard = turns.contains { undo.unheard.contains($0.id) }
        if list.unheard { list.least.append(ChatChangesStrip.unheard) }
        list.blind = turns.lazy.filter { !$0.open }.compactMap(undo.blind).first
        changeList = list
        return list
    }
    /// The same, the ones in the project, which Review takes back, apart from the ones outside it, which it only shows.
    var standingParted: (inside: [DiffModel], outside: [DiffModel]) {
        let list = allChanges
        return (list.standing.filter { !list.outside.contains($0.path) }, list.standing.filter { list.outside.contains($0.path) })
    }
    private func gathered(_ turns: [ChatTurn]) -> [ChatChangedFile] {
        var files: [ChatChangedFile] = [], places: [UndoPath: Int] = [:], seen: [String: Int] = [:]
        for turn in turns {
            for change in undo.changes(of: turn, said: ChatChanges.of(turn, in: folder), taken: taken, seen: &seen) {
                let stands = change.marks.isEmpty || !change.marks.allSatisfy(reverted.contains) ? [turn.id] : Set<String>()
                let old = change.file.oldPath.map { ChatUndo.key($0, folder: folder) }
                guard let index = places[change.key] ?? old.flatMap({ places[$0] }) else {
                    places[change.key] = files.count
                    files.append(ChatChangedFile(file: change.file, marks: change.marks, steps: change.step.map { [$0] } ?? [], whole: change.step != nil, by: stands))
                    continue
                }
                places[change.key] = index
                files[index].add(change.file, change.marks, change.step)
                files[index].by.formUnion(stands)
            }
        }
        // One that the chat made and deleted again is no change of it. And what the harness said of a file that the pictures have
        // in another turn is kept apart from what it said alone.
        return files.filter { !($0.file.created && $0.file.deleted) }.map { file in
            guard !file.steps.isEmpty, !file.whole else { return file }
            var file = file
            file.marks = file.marks.map { $0.hasPrefix("\u{2}") || taken.said.contains(file.file.path) ? $0 : ChatTaken.beside + $0 }
            return file
        }
    }
    /// Of these, the ones that the harness said it changed.
    var standingSaid: [DiffModel] {
        let said = Set(chatDiff.map { ChatUndo.key($0.path, folder: folder) })
        return standing.filter { said.contains(ChatUndo.key($0.path, folder: folder)) }
    }
    /// The turns whose cards have nothing left to say, as all they changed was taken back in Review.
    var emptied: Set<String> {
        let taken = taken, gone = undo.vanished.union(undo.spoken.keys.filter { id in
            undo.turns[id] == nil && undo.without[id] == nil && turns.first { $0.id == id }.map { turn in
                undo.whole(ChatRevert.remaining(ChatChanges.of(turn, in: folder), reverted: reverted), of: id, taken: taken).isEmpty
            } == true
        })
        guard !taken.turns.isEmpty || !taken.said.isEmpty else { return gone }
        return emptied(taken).union(taken.said.isEmpty ? [] : saidBack(taken)).union(gone)
    }
    /// All that the harness said of a turn, for its card, once anything was taken back by that: in 1.0.0 everything was.
    func said(_ turn: String) -> [DiffModel] {
        guard !taken.said.isEmpty, let turn = turns.last(where: { $0.id == turn }) else { return [] }
        return ChatChanges.of(turn, in: folder)
    }
    /// The turns of which every file in the pictures is one that the harness said and that was taken back by that.
    private func saidBack(_ taken: ChatTaken) -> [String] {
        var seen: [String: Int] = [:]
        return turns.filter { turn in
            let said = ChatChanges.of(turn, in: folder), left = ChatRevert.remaining(said, reverted: reverted, seen: &seen)
            guard left.isEmpty, !said.isEmpty, let kept = undo.turns[turn.id] ?? undo.without[turn.id], kept.undone == nil, kept.count == kept.files.count,
                  !kept.aside.contains(where: \.file) else { return false }
            let back = Set(said.map { ChatUndo.key($0.path, folder: folder) })
            return undo.left(kept, taken).allSatisfy { back.contains(UndoPath($0.shown).folded) }
        }.map(\.id)
    }
    private func emptied(_ taken: ChatTaken) -> Set<String> {
        guard !taken.turns.isEmpty else { return [] }
        return Set(turns.filter { turn in
            guard let kept = undo.turns[turn.id] ?? undo.without[turn.id], taken.turns[kept.id] != nil, kept.undone == nil else { return false }
            var seen: [String: Int] = [:]
            return max(kept.count - (taken.turns[kept.id]?.all == true ? kept.count : taken.count(kept.id)), 0) == 0
                && undo.changes(of: turn, said: ChatChanges.of(turn, in: folder), taken: taken, seen: &seen).isEmpty
        }.map(\.id))
    }

    /// When the chat began, as far as the app saw it: its first message of the app's runs.
    var began: Date? { seen.values.min() }

    /// Takes back parts of one of the `standing` files, by their places in it, or the whole file, by its lines, and leaves
    /// them out of the changes from then on. The next message tells the harness.
    func revert(_ parts: [Int], of file: DiffModel, whole: Bool = false) throws {
        guard let known = changed.first(where: { $0.file.path == file.path }) else { return }
        try revert(parts, of: file, known, whole: whole)
    }
    /// What the harness said that it did to a file, turn after turn, with nothing of what the pictures have of it.
    private func said(of path: String) -> ChatChangedFile? {
        let taken = taken
        var seen: [String: Int] = [:], files: [ChatChangedFile] = [], places: [UndoPath: Int] = [:]
        for turn in turns {
            for file in undo.whole(ChatChanges.of(turn, in: folder), of: turn.id, taken: taken) {
                let marks = file.hunks.isEmpty ? [ChatRevert.whole(file.path)] : ChatRevert.keyed(file, seen: &seen).map(\.key)
                let name = ChatUndo.key(file.path, folder: folder)
                if let index = places[name] ?? file.oldPath.flatMap({ places[ChatUndo.key($0, folder: folder)] }) {
                    places[name] = index
                    files[index].add(file, marks, nil)
                } else {
                    places[name] = files.count
                    files.append(ChatChangedFile(file: file, marks: marks, whole: false))
                }
            }
        }
        return places[ChatUndo.key(path, folder: folder)].map { files[$0] }
    }
    /// Takes back what the harness said that it did to a file in which somebody else wrote too, and leaves the rest of it.
    private func revertSaid(_ file: DiffModel) throws {
        guard let known = said(of: file.path), known.file.stays == nil, let left = known.left(reverted),
              !left.hunks.isEmpty || left.created || left.oldPath != nil else { throw ChatRevert.Failure.changed(file.path) }
        try revert([], of: left, known, whole: true)
    }
    private func revert(_ parts: [Int], of file: DiffModel, _ known: ChatChangedFile, whole: Bool) throws {
        guard !busy, undo.ending.isEmpty else { throw ChatRevert.Failure.atWork((file.path as NSString).lastPathComponent) }
        let full = known.file, marks = known.marks, left = full.hunks.indices.filter { !reverted.contains(marks[$0]) }
        let chosen = whole ? left : parts.filter(left.indices.contains).map { left[$0] }
        try ChatRevert.revert(chosen.map { full.hunks[$0] }, of: file, folder: folder, whole: whole, since: began,
                              places: ChatRevert.places(chosen, of: full.hunks, reverted: Set(full.hunks.indices).subtracting(left)))
        // A file with parts goes by them alone, so that what is changed in it from here on shows (`ChatChangedFile.left`).
        var back = reverted.union(full.hunks.isEmpty ? (whole ? marks : []) : chosen.map { marks[$0] })
        // Once every part of what a turn did to it is back, the turn did nothing to it.
        for step in known.steps {
            let own = marks.filter { $0.hasPrefix(ChatTaken.file(step.turn, step.path).dropLast()) }
            if whole || !own.isEmpty && own.allSatisfy(back.contains) { back.insert(ChatTaken.file(step.turn, step.path)) }
        }
        reverted = back
        tell([file.path] + (whole ? [file.oldPath].compactMap { $0 } : []))
        undo.moved()
        undo.look()
    }
    private func tell(_ paths: [String]) {
        for path in paths.map({ ChatRevert.relative($0, folder: folder) }) where !untold.contains(path) { untold.append(path) }
    }

    /// Takes back whole files, as they were before the chat changed them: from the pictures, byte for byte as an undo does it,
    /// where these have all that happened to the file; else by its lines. What stayed, and why, in words.
    func takeBack(_ files: [DiffModel]) async -> [String] {
        // Under a turn at work nothing moves: its last picture would have that as the turn's own change, and its Undo would bring back
        // what the person had just taken back.
        for id in undo.ending { _ = await undo.result(of: id) }
        guard !busy else { return files.map { "\(ChatRevert.relative($0.path, folder: folder)) stays as it is. \(DiffModel.waits)" } }
        await undo.judge(turns)
        let list = allChanges, known = Dictionary(list.files.map { ($0.file.path, $0) }) { first, _ in first }
        var problems: [String] = [], stayed: [String] = [], byLines: [DiffModel] = [], open: [UndoPath: DiffModel] = [:], wanted: [UndoBack] = [], shared: [DiffModel] = []
        for file in files {
            if let stays = file.stays { problems.append("\(ChatRevert.relative(file.path, folder: folder)) stays as it is. \(stays)"); continue }
            if list.owners[file.path]?.kind == .both { shared.append(file); continue }
            guard let known = known[file.path], let last = known.steps.last, known.whole, !known.marks.contains(where: reverted.contains),
                  known.steps.allSatisfy({ $0.path == last.path }) else { byLines.append(file); continue }
            open[last.path] = file
            wanted.append(UndoBack(path: last.path, turns: known.steps.map(\.turn)))
        }
        if !wanted.isEmpty {
            switch await undo.takeBack(wanted) {
            case .failure(let reason):
                // By their lines then, where they are known.
                byLines += wanted.compactMap { open[$0.path] }.filter { !$0.hunks.isEmpty }
                if wanted.contains(where: { open[$0.path]?.hunks.isEmpty == true }) { problems.append(reason.words) }
            case .success(let taken):
                let done = Set(taken.done), steps = Dictionary(wanted.map { ($0.path, $0.turns) }) { first, _ in first }
                reverted.formUnion(taken.done.flatMap { path in (steps[path] ?? []).map { ChatTaken.file($0, path) } })
                shorten()
                tell(wanted.filter { done.contains($0.path) }.compactMap { open[$0.path]?.path })
                // Somebody changed it since, perhaps elsewhere in it: its lines may still be found.
                for file in taken.stayed.compactMap({ open[$0] }) { if file.hunks.isEmpty { stayed.append(ChatRevert.relative(file.path, folder: folder)) } else { byLines.append(file) } }
                for words in taken.failed.map(\.words) where !problems.contains(words) { problems.append(words) }
                if !done.isEmpty {
                    undo.moved()
                    undo.look()
                }
            }
        }
        for file in byLines {
            do { try revert([], of: file, whole: true) } catch {
                if case ChatRevert.Failure.changed? = error as? ChatRevert.Failure { stayed.append(ChatRevert.relative(file.path, folder: folder)) } else {
                    problems.append((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                }
            }
        }
        // Where somebody else wrote in it too, a picture would take that away as well.
        let mixed = shared.filter { file in (try? revertSaid(file)) == nil }
        if !mixed.isEmpty {
            problems.append(ChatUndo.list(mixed.map { ChatRevert.relative($0.path, folder: folder) }) + (mixed.count == 1 ? " stays as it is. A command changed it too, or you did, and the chat’s own edits can’t be told from that."
                : " stay as they are. A command changed them too, or you did, and the chat’s own edits can’t be told from that."))
        }
        if !stayed.isEmpty { problems.insert(ChatUndo.list(stayed) + (stayed.count == 1 ? " has changed since and stays as it is." : " have changed since and stay as they are."), at: 0) }
        return problems
    }
    /// One mark for a turn of which every file is back, in place of thousands.
    private func shorten() {
        var short = reverted
        for turn in undo.turns.values {
            let files = undo.names[turn.id] ?? turn.files
            guard files.count == turn.count, files.count > 1, undo.inner(turn).isEmpty, let back = taken.turns[turn.id], files.allSatisfy({ back.files.contains($0.path) }) else { continue }
            short.subtract(files.map { ChatTaken.file(turn.id, $0.path) })
            short.insert(ChatTaken.all(turn.id))
        }
        if short.count != reverted.count { reverted = short }
    }
    /// What the chat's turns changed that is never copied, once each, for Review to name.
    var asides: [UndoAside] { allChanges.asides }
    /// The chats that worked in the folder while turns ran that changed these files: some of it may be theirs, as Undo says too.
    func others(_ files: [DiffModel]) -> [String] {
        let paths = Set(files.map(\.path)), by = allChanges.files.filter { paths.contains($0.file.path) }.reduce(into: Set<String>()) { $0.formUnion($1.by) }
        var had = Set<String>()
        return turns.filter { by.contains($0.id) }.flatMap { (undo.turns[$0.id] ?? undo.without[$0.id])?.others ?? [] }.filter { had.insert($0).inserted }
    }
    /// Why there may be more than the lists have, each reason in a sentence. Empty where nothing is known to be missing.
    var least: [String] {
        [blind.map(ChatChangesStrip.blind), undo.overdue ? ChatChangesStrip.overdue : nil, undo.writing.map { ChatChangesStrip.writing($0.names) }].compactMap(\.self) + allChanges.least
    }
    /// Whether the chat ran commands, which may have changed something elsewhere that nobody saw.
    var ranCommands: Bool { turns.contains(where: ChatUndo.ran) }
    /// What the chat changed, by where it is: the project's own files, those of each repository inside it, those outside, and what may be
    /// somebody else's work.
    var places: [ChangedPlace] {
        let list = allChanges, (inside, outside) = standingParted, roots = list.repositories.sorted { $0.count > $1.count }
        var own: [DiffModel] = [], inner: [String: [DiffModel]] = [:]
        for file in inside {
            let name = roots.isEmpty ? "" : ChatRevert.relative(file.path, folder: folder)
            if let root = roots.first(where: { name.hasPrefix($0 + "/") }) { inner[root, default: []].append(file) } else { own.append(file) }
        }
        var all = [ChangedPlace(kind: .project, name: (folder as NSString).lastPathComponent, files: own)]
        for (name, files) in inner.sorted(by: { $0.key < $1.key }) { all.append(ChangedPlace(kind: .repository, name: name, files: files)) }
        all.append(ChangedPlace(kind: .outside, name: "", files: outside))
        all.append(ChangedPlace(kind: .maybe, name: "", files: list.maybe))
        return all.filter { !$0.files.isEmpty }
    }
    /// Why the list has the harness's edits alone for some of the chat's turns: what their commands changed is not known.
    var blind: UndoReason? { allChanges.blind ?? transcript.openTurn.flatMap(undo.blind) }
}
extension ChatTaken {
    /// A turn's change of a file without the parts that were taken back.
    func left(_ diff: DiffModel, _ turn: UUID, _ path: UndoPath, _ reverted: Set<String>) -> DiffModel {
        guard turns[turn]?.parts[path] != nil else { return diff }
        var diff = diff, times: [String: Int] = [:]
        diff.hunks = diff.hunks.filter { hunk in
            let name = ChatRevert.key("", hunk), time = times[name, default: 0]
            times[name] = time + 1
            return !reverted.contains(Self.part(turn, path, hunk, time))
        }
        return diff
    }
}
extension ChatChangedFile {
    /// One more change of the same file, after the ones it has.
    fileprivate mutating func add(_ change: DiffModel, _ marks: [String], _ step: Step?) {
        // Lines that are not all here are none: the numbers stay right without them.
        if file.words != nil || change.words != nil {
            file.counted = .init(added: file.added + change.added, removed: file.removed + change.removed)
            file.words = change.words == DiffModel.reading ? change.words : file.words ?? change.words
            file.hunks = []
            self.marks = []
        } else { self.marks += marks }
        var next = change
        if file.words != nil { next.hunks = [] }
        file = ChatChanges.join(file, next)
        file.parts = file.parts && change.parts
        file.stays = file.stays ?? change.stays
        if let step { steps.append(step) } else { whole = false }
    }
}
