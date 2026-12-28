import CryptoKit
import Darwin
import Foundation
import Synchronization

// Undo a Turn, for every harness: before each message the app takes a picture of the project's folder, and another at
// the turn's end. Undo puts the files that differ between the two back, also those a command changed. The conversation
// stays, and so do the project's own repository, its index and its hooks, which nothing here writes to.
//
// The pictures are git trees in a store of the app's own, one for each folder. What git leaves out of a tree and an undo
// has to know is in the notes beside it (`UndoNotes`): the other permission bits, the folders without files, and what was
// there and was not copied. Three rules keep the person's own work whole:
// - A file goes back only while it is exactly as the turn left it. That is asked of a third picture, taken as the undo
//   begins, and once more of the file itself as it is swapped.
// - A file is taken away as new only when it is sure that it was not there before the turn. A file that was there but
//   not copied, as git ignored it, is not new when the turn changes what git ignores.
// - A message waits a second for its picture, and the picture goes on after it. It is the one from before the turn only
//   where the disk says that nothing in the folder was touched since the message went (`untouched`).
// - What an undo takes from its place is in the store before it does (`Undone.picture`), so that it can be redone, also
//   once the app was quit half way through.
//
// What other features ask of it. A chat asks through its own `ChatUndo` (`ChatSessionController.undo`), by the id of the
// transcript's turn; anything without a chat asks the folder's store, `UndoKeeper.shared.store(folder)`. Every answer is
// a `Result`: a failure says why there is no knowing (`UndoReason`), which is never the same as "nothing changed".
// - Did a turn change files, and which:     `ChatUndo.result(of:)` waits for the picture at the turn's end and gives the
//   `UndoTurn`, or nil when nothing changed. `UndoTurn.count` is how many files, `files` the first of them with their
//   counts, `aside` what changed and is never copied. `ChatUndo.files(of:)` has all of them, however many.
// - What a check wrote belongs to the turn: `ChatUndo.extend(_:)` after the check has run, before the next message goes.
// - Is a file still as the last turn left it: `ChatUndo.compare(_:)`, a `UndoStill` for each path. Commits do not matter
//   to it, and a file that was undone since is compared with what the undo left.
// - The files before a turn, or after it, in a fresh folder: `TurnUndo.takeOut(_:_:to:)`.
// - What a turn changed in one file, also one a command changed: `ChatUndo.difference(_:in:)`, a `DiffModel`.
// A folder without git works as any other, `~/Library/Application Support/Shellstar/Chats` too.

/// Why there is no picture of a folder, or why a turn cannot be undone.
enum UndoReason: Error, Equatable, Sendable, Codable {
    /// Keep Copies for Undo is off.
    case off
    /// The project is the home folder, a folder around it, or the whole disk.
    case home
    /// More files, or more bytes of them, than a picture may have.
    case files(Int)
    case bytes(Int64)
    /// Even the first look, which has minutes, did not come to its end.
    case slow
    /// The Mac has too little space left for copies.
    case space
    /// There is no git on this Mac.
    case git
    /// It took longer than a message waits, or than a later look may take.
    case late
    case failed
    /// The turn switched to another branch, or the person has since.
    case switched
    case elsewhere
    /// The copies of this turn are not there any more.
    case gone
    /// None were ever made of it: it ran in the terminal, or outside the app.
    case unseen
    /// The project's folder is not where it was: moved, renamed, or on a disk that is away. The copies are kept.
    case away

    /// Said on a button that is dimmed, or once in the chat.
    var words: String {
        switch self {
        case .off: "Keep Copies for Undo is off in Settings › Chats."
        case .home: "Undo works in a project’s folder, not in the home folder or on a whole disk."
        case .files(let most): "It has more than \(most.formatted(.number.locale(Self.english))) files that git does not ignore."
        case .bytes(let most): "It has more than \(Self.size(most)) of files that git does not ignore."
        case .slow: "It takes too long to look through."
        case .space: "There is too little space left on this Mac to keep copies."
        case .git: "Undo needs git, which is not on this Mac."
        case .late: "The folder was not looked through in time."
        case .failed: "The folder could not be looked through."
        case .switched: "This turn switched to another branch, so its files can’t be put back here."
        case .elsewhere: "The project is on another branch now, so this turn’s files can’t be put back here."
        case .gone: "The copies for this turn are gone."
        case .unseen: "No copies were made during this turn."
        case .away: "The project’s folder isn’t there now. The copies are kept."
        }
    }
    /// The folder as a whole is the reason, not the moment: said once in a chat, and not asked again at each message.
    var lasts: Bool {
        switch self {
        case .files, .bytes, .home, .slow: true
        default: false
        }
    }
    /// Why a turn can't be undone, on its card after "Can’t be undone: ".
    var because: String {
        switch self {
        case .off: "Keep Copies for Undo is off in Settings › Chats."
        case .home: "the home folder and whole disks have no Undo."
        case .files(let most): "the project has more than \(most.formatted(.number.locale(Self.english))) files that git does not ignore."
        case .bytes(let most): "the project has more than \(Self.size(most)) of files that git does not ignore."
        case .slow: "the project takes too long to look through."
        case .space: "there is too little space left on this Mac to keep copies."
        case .git: "Undo needs git, which is not on this Mac."
        case .late: "its files changed before they could be copied."
        case .failed: "the project’s folder could not be looked through."
        case .switched, .elsewhere: "the project is on another branch now."
        case .gone: "the copies are gone."
        case .unseen: "no copies are made while a chat runs in its terminal."
        case .away: "the project’s folder isn’t there now."
        }
    }
    /// Numbers are written as the words around them are, whatever the Mac's own language.
    private static let english = Locale(identifier: "en_US")
    static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file).locale(english)) }
}

/// How much is kept, how long, and how long anything may take.
struct UndoLimits: Sendable {
    var files = 50_000
    var bytes: Int64 = 2_000_000_000
    /// A file larger than this is never copied.
    var file: Int64 = 20_000_000
    /// So many files and folders of a repository inside the project are gone through to see whether it changed.
    var repository = 20_000
    /// So many repositories inside the project have pictures of their own, and so many inside one another.
    var repositories = 30
    var depth = 3
    /// The first picture of a folder, and any later one. Nobody waits for them, and a Mac that runs a model is a busy one:
    /// this only ends a git that hangs.
    var first: Duration = .seconds(180)
    var later: Duration = .seconds(120)
    /// How long a quit waits for the picture after a turn it cut short. The next start takes the one that did not come.
    var quit: Duration = .seconds(6)
    /// The picture an undo begins with, which the person waits for.
    var undo: Duration = .seconds(30)
    /// How long a message waits for its picture.
    var message: Duration = .seconds(1)
    /// The longest a look at a turn under way may take, and how much longer once something else waits for the store.
    var glance: Duration = .seconds(10)
    var grace: Duration = .milliseconds(500)
    var age: TimeInterval = 7 * 86_400
    var turns = 100
    /// The turns that changed nothing, of which only a line each is kept.
    var still = 1_000
    /// All the copies together, and the space the Mac must have left for any.
    var store: Int64 = 5_000_000_000
    var free: Int64 = 5_000_000_000
    /// A store larger than this is packed together.
    var pack: Int64 = 500_000_000
    /// So much may be copied before what nothing needs any more goes, without waiting for the daily clean-up.
    var spare: Int64 = 100_000_000
    /// A turn keeps the names and the counts of this many files, for its card.
    var shown = 200
}

/// What the store uses of the Mac. The checks put others in their place.
struct UndoTools: Sendable {
    var git: @Sendable () -> String? = { Git.tool() }
    /// `$HOME`, and where the person's own git settings are read from.
    var home = accountHome
    var settings = env["XDG_CONFIG_HOME"]
    var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    var now: @Sendable () -> Date = { Date() }
    var free: @Sendable (String) -> Int64 = { path in
        var info = statfs()
        return statfs(path, &info) == 0 ? Int64(info.f_bavail) * Int64(info.f_bsize) : .max
    }
    /// Called before each step that changes something in the project.
    var step: @Sendable () -> Void = {}
}

/// What is known of a folder at a picture's time beside its files, which are in the picture's tree.
struct UndoNotes: Codable, Equatable, Sendable {
    struct Perms: Codable, Equatable, Sendable {
        var path: UndoPath
        var perms: UInt16
    }
    /// Something that is never copied: whether it changed is known by its size and its time alone.
    struct Mark: Codable, Equatable, Sendable {
        var path: UndoPath
        var why: UndoAside.Why
        var print: String
        /// How far it was gone through, where it is too large for all of it: nobody can say of the rest that it did not change.
        var most: Int?
        /// Of a repository: its own picture, and what its head was on.
        var picture: String?
        var head: UndoHead?
    }
    /// The files and the folders whose permission bits are not the usual ones.
    var files: [Perms] = []
    var folders: [Perms] = []
    /// The folders that hold none of the picture's files.
    var bare: [UndoPath] = []
    /// What is there and is not in the picture: a file git ignores, a whole folder of them, a repository.
    var apart: [UndoPath] = []
    /// Folders with more of those than are worth a name each: nothing in them is known to be missing.
    var crowded: [UndoPath] = []
    var marks: [Mark] = []
}

/// A picture, read: the state of every file in it, and its notes.
struct UndoScene: Sendable {
    let id: String
    private(set) var files: [UndoPath: UndoState]
    let notes: UndoNotes
    private let apart: Set<UndoPath>
    private let crowded: Set<UndoPath>
    private let perms: [UndoPath: UInt16]
    /// The volume takes capitals and small letters for one: what was there and not copied is there under any of them.
    private let folds: Bool
    /// Every folder that was there and that the picture looked at.
    let folders: Set<UndoPath>

    init(id: String, files: [UndoPath: UndoState], notes: UndoNotes, folds: Bool) {
        self.id = id
        self.folds = folds
        self.notes = notes
        self.files = files
        for note in notes.files { self.files[note.path]?.perms = note.perms }
        apart = Set(folds ? notes.apart.map(\.folded) : notes.apart)
        crowded = Set(folds ? notes.crowded.map(\.folded) : notes.crowded)
        perms = Dictionary(notes.folders.map { ($0.path, $0.perms) }) { $1 }
        var folders = Set(notes.bare)
        for path in files.keys { TurnUndo.climb(path, into: &folders) }
        self.folders = folders
    }

    /// The path itself was there and not copied.
    func apart(_ path: UndoPath) -> Bool { !apart.isEmpty && apart.contains(folds ? path.folded : path) }
    /// The path may have been there: in something that was not looked into, or was not copied.
    func maybe(_ path: UndoPath) -> Bool {
        if apart.isEmpty, crowded.isEmpty { return false }
        let path = folds ? path.folded : path, folders = path.folders
        if apart.contains(path) { return true }
        if folders.contains(where: apart.contains) { return true }
        // The folder at the top has no name of its own here: the notes give it an empty one.
        return !crowded.isEmpty && (folders.contains(where: crowded.contains) || crowded.contains(UndoNotes.top))
    }
    func perms(_ folder: UndoPath) -> UInt16 { perms[folder] ?? UndoState.usualFolder }
}
extension UndoNotes { static let top = UndoPath([UInt8]()) }

/// Something a turn changed that is never undone, for the person to read.
struct UndoAside: Codable, Equatable, Hashable, Sendable {
    enum Why: String, Codable, Sendable {
        /// Its name says it holds a secret.
        case secret
        case large
        /// It can't be read, or is in iCloud only.
        case closed
        /// git ignores it, or did before the turn.
        case ignored
        /// A repository of its own.
        case repository
    }
    var shown: String
    var why: Why
    /// What became of a file. Nil for a repository, and in a turn from before this was written down.
    var kind: UndoFile.Kind?
    /// It is one file, of the project's own.
    var file: Bool { [.secret, .large, .closed].contains(why) }
    /// Why its lines are nowhere to be read.
    var words: String {
        switch why {
        case .secret: "Its name says that it holds a secret, so nothing of it is copied or shown."
        case .large: "It is too large to be copied, so its lines aren’t shown."
        case .closed: "It can’t be read, so its lines aren’t shown."
        case .ignored, .repository: "It is never copied."
        }
    }
    static let stays = "There is no copy of it as it was."
}

/// One file a turn changed, as the card and the sheet show it.
struct UndoFile: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case changed, new, deleted }
    enum Group: String, Codable, Sendable {
        /// The harness said it edited it.
        case said
        /// A command changed it, or the person did meanwhile.
        case unsaid
        /// It is not as the turn left it any more, and stays.
        case since
    }
    /// Its path below the top folder of the pictures.
    var path: UndoPath
    /// Its path in the project.
    var shown: String
    /// Its path since, where the turn changed only capitals and small letters in it and the disk takes both for one.
    var renamed: String?
    var kind = Kind.changed
    /// The lines the turn added and removed. Nil for a file that is not text.
    var added: Int?
    var removed: Int?
    var group = Group.said
    /// The others that can only go back together with it, as when a folder took a file's place.
    var tied: [UndoPath] = []
    var id: UndoPath { path }
}

/// A file that the harness said it changed in a turn, as it is written down at the turn's end. A subagent's edits are said once:
/// neither the harness's records nor its program say them again. The lines themselves are not kept, only how many there are.
struct UndoSaid: Codable, Equatable, Sendable {
    /// A part of the change: a digest of its lines, by which Review knows that it was taken back (`ChatRevert.key`).
    struct Part: Codable, Equatable, Sendable {
        var digest: String
        var added: Int
        var removed: Int
    }
    /// The file as the harness names it, and the name it had before.
    var path: String
    var old: String?
    /// The harness made it, or took it away. Nil for neither.
    var made: Bool?
    var gone: Bool?
    var parts: [Part] = []

    /// So many files of a turn are written down.
    static let most = 500
}

/// A file outside the project that a turn's commands changed, as far as that can be known. The harness's own word of a file, which
/// has its lines, comes before this.
struct UndoOutside: Codable, Equatable, Sendable {
    /// The whole path, and the one it had before.
    var path: String
    var old: String?
    var kind: UndoFile.Kind
    /// It is this chat's work. One that may be another program's is named apart, and counts nowhere.
    var sure: Bool
    /// Its lines, where these are known.
    var added: Int?
    var removed: Int?
}

/// Files that no picture has, as git ignores them or as they are in a folder that tools fill, and that changed while turns ran: how
/// many, and where.
struct UndoPassed: Equatable, Sendable {
    /// The folder, from the project's; empty for that one itself.
    var place: String
    var count: Int
    /// There is more in it than was looked at.
    var more = false
    /// The folder is in no repository: it is left out for its name alone.
    var tools = false

    /// "Not counted: 1,204 files that git ignores, in .next and node_modules."
    static func words(_ all: [UndoPassed]) -> String? {
        let count = all.reduce(0) { $0 + $1.count }
        guard count > 0 else { return nil }
        let places = all.filter { $0.count > 0 }.sorted { ($1.count, $0.place) < ($0.count, $1.place) }.map { $0.place.isEmpty ? "the project’s own folder" : $0.place }
        let number = (all.contains(where: \.more) ? "at least " : "") + (count == 1 ? "1 file" : count.formatted(.number.locale(Locale(identifier: "en_US"))) + " files")
        let which = all.allSatisfy(\.tools) ? "in folders that tools fill, " : "that git ignores, in "
        var named = Array(places.prefix(3))
        if places.count > 3 { named.append("\(places.count - 3) other \(places.count == 4 ? "place" : "places")") }
        return "Not counted: \(number) \(which)\(ChatRevert.list(named))."
    }
}

/// What the head of the project's repository was on.
struct UndoHead: Codable, Equatable, Sendable {
    /// Nil when no branch is checked out.
    var branch: String?
    var commit: String?
}

/// An undo that was made, or begun.
struct Undone: Codable, Equatable, Sendable {
    /// The folder as it was just before: what Redo goes back to.
    var picture: String
    /// What was put back, by the paths of the pictures. Written down whole before the first is touched.
    var files: [UndoPath]
    /// The names some of these had before in other letters.
    var from: [UndoPath] = []
    /// What stayed as it is, of the files the turn changed.
    var stayed: [UndoPath]
    /// The folders that went and the ones that came with it.
    var gone: [UndoPath] = []
    var made: [UndoPath] = []
    /// Folders closed to writing that are open while it lasts, with the permissions they had.
    var opened: [UndoNotes.Perms] = []
    /// What its files for the time being are marked with.
    var mark: String
    /// False until all of it has been done, and so when the app was quit in the middle.
    var finished = false
    var at: Date
}

/// A turn that changed files, and whether it was undone.
struct UndoTurn: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var harness: String
    var session: String?
    /// The turn's id in the chat while it was live, and what finds it again once the chat's records were read: the
    /// digest of the message that began it.
    var turn: String
    var prompt: String?
    /// The message was the app's, with a failure of the project's check. Nil for the person's.
    var returned: Bool?
    var began: Date
    var ended: Date
    /// The pictures before it and after it, and where the project is in them.
    var before = ""
    var after = ""
    var prefix: UndoPath?
    var headBefore: UndoHead?
    var headAfter: UndoHead?
    /// The names of the chats that worked in the folder meanwhile.
    var others: [String] = []
    /// What it changed, up to `UndoLimits.shown` of it, and how many there are.
    var files: [UndoFile] = []
    var count = 0
    /// The lines of all of them together. Nil in a turn from before these were counted.
    var added: Int?
    var removed: Int?
    /// What it changed that is never copied, and so never undone.
    var aside: [UndoAside] = []
    /// The repositories in the project that were too large to go through whole. In what was looked at nothing changed.
    var unread: [String]?
    /// What it changed in repositories inside the project, which an undo leaves. `count` and `files` are without these.
    var inner: [UndoInner]?
    /// Files and folders that git ignores and that came with it, the first few: none of the lists has them.
    var ignored: [String]?
    /// What the harness said it changed in it, wherever that is.
    var said: [UndoSaid]?
    /// What its commands changed outside the project.
    var outside: [UndoOutside]?
    /// They may have changed more there: macOS didn't tell of all of it.
    var unheard: Bool?
    /// What changed after it was over and before the next message, while something that it had started ran on: that program's work,
    /// or the person's. The first few.
    var later: [UndoFile]?
    /// Why it can't be undone, though it changed files or may have: `files` are then what changed since the last picture
    /// there was before it, if there was one.
    var missing: UndoReason?
    /// What had changed since that picture before the message went: the person's work, and none of the turn's.
    var prior: [UndoPath]?
    /// No message began it, so its first picture is an older one: what had changed before this moment is none of its work.
    var from: Date?
    /// The app was gone before the turn's end, and the picture after it is of the next start: what the person changed until
    /// then is in it too.
    var cut: Bool?
    var undone: Undone?
    /// It changed nothing: it is kept only to be known as one that had pictures.
    var rested: Bool { before.isEmpty && missing == nil }
    /// Another chat worked in the folder meanwhile, or the person had it while the app was closed: what the harness didn't say is left
    /// as it is until the person says otherwise, by Undo and by Review.
    var shared: Bool { !others.isEmpty || cut == true }
    /// The files the harness was told of as undone, while it takes them for that; and those of them that were redone,
    /// which it has not been told of yet.
    var told: [String]?
    var back: [String]?

    /// The repositories inside of which it is only known that something changed there: one that came or went with the turn, or that has
    /// no pictures.
    var unlisted: [String] {
        let known = (inner ?? []).map(\.shown) + aside.filter(\.file).map(\.shown)
        return aside.filter { $0.why == .repository }.map(\.shown).filter { name in !known.contains { $0 == name || $0.hasPrefix(name + "/") } }
    }
    /// Not every file in a repository inside is named here.
    var shortened: Bool { inner?.contains { $0.count > $0.files.count } == true }
    /// How many files it changed, wherever they are in the project's folder: also the ones that no undo puts back.
    var total: Int { count + (inner ?? []).reduce(0) { $0 + $1.count } + aside.count(where: \.file) }
    /// The turn left the repository on another commit of the same branch.
    var committed: Bool { headAfter?.commit != nil && headBefore?.commit != headAfter?.commit && !switched }
    /// It left it on another branch, with other files. A new branch on the same commit has the same files.
    var switched: Bool {
        guard let headBefore, let headAfter, headBefore.commit != nil, headBefore.commit != headAfter.commit else { return false }
        return headBefore.branch == nil || headBefore.branch != headAfter.branch
    }
    /// A path of the pictures as the person knows it, from the project's folder.
    func shown(_ path: UndoPath) -> String {
        guard let prefix, path.below(prefix) else { return path.text }
        return UndoPath(path.bytes.dropFirst(prefix.bytes.count + 1)).text
    }
    /// What was put back, and what stayed though the turn changed it.
    var undoneFiles: [String] {
        guard let undone else { return [] }
        // An undo that was cut short names what it had not come to in both.
        let stayed = Set(undone.stayed)
        return undone.files.filter { !stayed.contains($0) }.map(shown)
    }
    var stayedFiles: [String] { undone?.stayed.map(shown) ?? [] }
}

/// What an undo would do, for the person to decide on.
struct UndoPlan: Equatable, Identifiable, Sendable {
    var id: UUID { turn.id }
    var turn: UndoTurn
    var files: [UndoFile]
    var aside: [UndoAside] = []

    func files(_ group: UndoFile.Group) -> [UndoFile] { files.filter { $0.group == group } }
    /// Of the files the harness said it edited, only the ones in `sure` are at the turn's end just as it left them. The
    /// others changed without its saying so as well.
    mutating func doubt(but sure: Set<UndoPath>, folds: Bool) {
        for index in files.indices where files[index].group == .said && !sure.contains(folds ? files[index].path.folded : files[index].path) {
            files[index].group = .unsaid
        }
    }
    var repositories: [String] { aside.filter { $0.why == .repository }.map(\.shown) }
    /// Whether it is not sure whose changes all of these are, or the person has to know of something first.
    var asks: Bool { files.contains { $0.group != .said } || turn.committed || turn.shared || !repositories.isEmpty }
    /// What is ticked at first: all that can go back, but for what another chat may have changed, or the person while the
    /// app was closed. One that hangs
    /// together with another goes with it or not at all.
    var ticked: Set<UndoPath> {
        let sure = Set(files.filter { $0.group == .said || $0.group == .unsaid && !turn.shared }.map(\.path))
        return Set(files.filter { sure.contains($0.path) && $0.tied.allSatisfy(sure.contains) }.map(\.path))
    }
}

/// What a turn changed in one of its files, as git writes a change down, or the words for why no lines can be shown.
enum UndoLines: Equatable, Sendable {
    case text(String)
    case words(String)

    /// A file larger than this, one with more changed lines, and all of a turn's files together: nobody reads on.
    static let large = 1_000_000, rows = 5_000, most = 8_000_000
    static let binary = "Not text, so there are no lines to show."
    static let long = "Too long to show here."
    static let many = "This turn changed too much to show all of it here."
    static let link = "A link to another file."
    static let perms = "Only its permissions changed."
    static let name = "Only its name changed."
    static let both = "Its name changed as well as its lines, which don’t show here."
    static let empty = "An empty file."
    static let unread = "Its lines could not be read."
}
/// A file that Review takes back, by its place in the pictures, and the turns that changed it, oldest first.
struct UndoBack: Equatable, Sendable {
    var path: UndoPath
    var turns: [UUID]
}
/// How that went: what is back as it was, what stayed as it is not as the chat left it, and what could not be put back.
struct UndoTaken: Sendable {
    var done: [UndoPath] = []
    var stayed: [UndoPath] = []
    var failed: [(path: UndoPath, words: String)] = []
}

/// How an undo or a redo went.
struct UndoOutcome: Equatable, Sendable {
    struct Failure: Equatable, Sendable {
        var shown: String
        var reason: String
    }
    /// The turn as it is written down now.
    var turn: UndoTurn
    /// What was put back, what stayed because it had changed since or was not chosen, and what could not be put back.
    var done: [String] = []
    var stayed: [String] = []
    var failed: [Failure] = []
}

/// Whether a file is still as the conversation's last turn left it.
enum UndoStill: Equatable, Sendable {
    case same, changed
    /// It is never copied: nobody can say.
    case unknown
}
/// The two pictures of a turn.
enum UndoSide: Sendable { case before, after }
/// What a look at a turn under way gives: what it has changed so far, nil for nothing, that this was not the moment, or that there is
/// no picture from before the turn to compare with.
enum UndoGlance: Sendable {
    case seen(UndoTurn?)
    case busy, blind
}

/// The copies of one folder: its pictures, and the turns that lie between them. Everything it does, it does whole and one
/// thing after another, on a queue of its own: two chats in the folder never have pictures taken at once.
actor TurnUndo {
    nonisolated let queue: DispatchSerialQueue
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    /// The project's folder, its links followed.
    nonisolated let folder: String
    /// Where its copies are.
    nonisolated let place: URL
    nonisolated let limits: UndoLimits
    nonisolated let tools: UndoTools
    /// When messages went before their picture was done, one after another: a turn's last picture that was being taken as
    /// one went may have what the next turn did in it (`untouched`). And how many messages wait for theirs.
    nonisolated private let hurried = Mutex<[UndoMoment]>([])
    nonisolated private let asked = Mutex(0)
    /// A look at a turn under way (`glance`): whether there is one, until when it may go on, and how much else waits here.
    nonisolated private let glances = Mutex<(on: Bool, until: ContinuousClock.Instant?, others: Int)>((false, nil, 0))
    /// What runs is such a look, and the picture before the turn, read once for all of its looks.
    private var glancing = false
    private var ground: UndoScene?
    /// The store of the project around it, for one of a repository inside. It does everything on that one's queue, and only when that one
    /// asks for it.
    nonisolated private unowned let outer: TurnUndo?
    nonisolated private let depth: Int
    /// The stores of the repositories inside, and of which of them the newest picture was taken anew.
    private var inner: [UndoPath: TurnUndo] = [:]
    private var portrayed = Set<UndoPath>()
    /// What was copied since the store was last cleaned up, before git makes it smaller, and whether that is asked for already.
    private var copied: Int64 = 0
    private var lightens = false
    /// The person's own repository, where there is one here, and whether its list of files was taken over.
    private var lender: UndoLender?
    private var lent = false

    /// What is written down beside the pictures.
    private struct Book: Codable {
        var version = 1
        /// The top folder the pictures' paths begin at, and the project below it, nil when it is the top.
        var top: String
        var prefix: UndoPath?
        /// The newest picture and the repository's head then, while nothing has happened since that no picture shows.
        var last: String?
        var head: UndoHead?
        /// A picture has been taken whole: from then on only what changed has to be read.
        var whole = false
        var turns: [UndoTurn] = []
        /// The turns that changed nothing, by no more than what finds them again, and since when they are written down: a turn from
        /// after that which is in neither list had no pictures.
        var still: [UndoTurn]?
        var since: Date?
        /// The turns without pictures, in a folder that has none, for what their harness said.
        var bare: [UndoTurn]?
        /// Why there are no pictures of the folder.
        var off: UndoReason?
        var used: Date
    }
    private var book: Book?
    /// The file it was read from, or written to last. Another one there is of another copy of the app.
    private var written: (number: UInt64, moment: UndoMoment)?
    private var tool: String?
    /// What turns under way begin at, by the message.
    private struct Start {
        /// The project before the turn, and nil with the reason when that is not known. `last` is then the newest picture
        /// from before.
        var picture: String?
        var head: UndoHead?
        var last: String?
        var missing: UndoReason?
        /// When the message went, where that was before its picture.
        var went: UndoMoment?
        /// When a turn began that no message began.
        var from: Date?
    }
    private var starts: [UUID: Start] = [:]
    /// The turns under way as they are written down beside the copies, for the next start should the app go before they
    /// end. `running` are the ones of this store.
    private struct Running: Codable {
        var ticket: UUID
        var pid: pid_t
        var started: Int64
        var name: String
        var turn: UndoTurn
    }
    private var running: [UUID: Running] = [:]
    /// What the newest picture was taken of: its folders, its files, and what was in the one before and is not there now.
    private var seen: (folders: [UndoPath], files: Set<UndoPath>, gone: Set<UndoPath>)?
    /// How many messages each chat has begun, and how many it had as a turn ended (see `extend`).
    private var begun: [String: Int] = [:]
    private var closed: [UUID: (chat: String, count: Int)] = [:]
    /// The picture at the end of each chat's last turn, for what changes after it (`later`).
    private var ends: [String: (turn: UUID, picture: String, at: Date)] = [:]
    /// The notes of the newest picture.
    private var lastNotes: UndoNotes?
    /// What git ignores has changed: a file that was copied may be one of those now.
    private var reconsider = true
    /// Whether the repository around the folder ignores it, by that repository's top.
    private var strangers: [String: Bool] = [:]
    private var lock: Int32 = -1

    init(folder: String, place: URL, limits: UndoLimits = UndoLimits(), tools: UndoTools = UndoTools(), inside outer: TurnUndo? = nil) {
        self.folder = folder
        self.place = place
        self.limits = limits
        self.tools = tools
        self.outer = outer
        depth = outer.map { $0.depth + 1 } ?? 0
        queue = outer?.queue ?? DispatchSerialQueue(label: "shellstar.undo", qos: .userInitiated)
    }

    /// Does `work` after everything asked for before it, whoever asks: tasks of their own would not keep the order.
    nonisolated func schedule(_ work: @escaping @Sendable (isolated TurnUndo) -> Void) { schedule(after: limits.grace, work) }
    /// A look at a turn under way gives way to it within `grace`.
    nonisolated private func schedule(after grace: Duration, _ work: @escaping @Sendable (isolated TurnUndo) -> Void) {
        glances.withLock {
            $0.others += 1
            if $0.on { $0.until = min($0.until ?? .now + grace, .now + grace) }
        }
        queue.async {
            self.assumeIsolated { work($0) }
            self.glances.withLock { $0.others -= 1 }
        }
    }

    // MARK: The turns

    /// Takes the folder's first picture, or brings the last one up to date, so that the next message finds little to do.
    /// Why there is none, when there is none.
    @discardableResult func warm() -> UndoReason? {
        do throws(UndoReason) {
            _ = try held { () throws(UndoReason) in try take(.background) }
            return nil
        } catch { return error }
    }

    /// A message of `chat` is about to go: the picture before it begins at once. `turn` is the turn it will begin, as far as
    /// it is known, of the chat called `name`.
    nonisolated func ask(_ chat: String, _ turn: UndoTurn? = nil, name: String = "") -> UndoTicket {
        let ticket = UndoTicket(chat: chat)
        asked.withLock { $0 += 1 }
        // A message waits for its picture: a look that is being taken is over at once.
        schedule(after: .zero) { store in
            store.asked.withLock { $0 -= 1 }
            store.begin(ticket, turn, name)
        }
        return ticket
    }
    /// A turn of `chat` began that no message began. It goes on from the last picture there is by now: one that is taken
    /// from here on, as before another chat's message, may have some of what this turn does in it.
    nonisolated func mark(_ chat: String, _ turn: UndoTurn? = nil, name: String = "") -> UndoTicket {
        let ticket = UndoTicket(chat: chat), from = Date()
        var turn = turn
        turn?.from = from
        schedule { [turn] store in
            store.begun[ticket.chat, default: 0] += 1
            let book = try? store.opened()
            let start = Start(picture: book?.last, head: book?.head, missing: book?.last == nil ? .late : nil, from: from)
            store.starts[ticket.id] = start
            ticket.settle(start.picture.map { .taken(picture: $0, head: start.head) } ?? .refused(.late))
            store.note(ticket, start, turn, name)
        }
        return ticket
    }
    /// Waits for the picture, and no longer than a message may. False when the message goes before it is there.
    @discardableResult nonisolated func wait(for ticket: UndoTicket) async -> Bool {
        await ticket.wait(limits.message)
        switch ticket.state {
        case .taken: return true
        case .late(let gone): hurried.withLock { $0.append(gone) }; return false
        case .refused, .waiting: return false
        }
    }
    private func begin(_ ticket: UndoTicket, _ turn: UndoTurn?, _ name: String) {
        begun[ticket.chat, default: 0] += 1
        let last = (try? opened())?.last
        var start: Start
        do throws(UndoReason) {
            start = try held { () throws(UndoReason) in
                let picture = try take(.message), head = book?.head
                // The message has gone meanwhile. What the folder was before it is still to be seen, if nothing was touched since.
                if !ticket.settle(.taken(picture: picture, head: head)), case .late(let gone) = ticket.state, try !untouched(since: gone) { throw .late }
                return Start(picture: picture, head: head)
            }
        } catch {
            start = Start(head: book?.head, last: last, missing: error, went: .now)
            // Whatever the message set off is in no picture yet.
            if !ticket.settle(.refused(error)) { update { $0.last = nil } }
            if case .late(let gone) = ticket.state { start.went = gone }
        }
        starts[ticket.id] = start
        note(ticket, start, turn, name)
    }
    /// What a turn under way has changed so far, with every file of it, as its last picture will say it. It is a picture like
    /// any other, so that both have the same. One at a time on this Mac, and only while nothing else is asked of the store: what
    /// is asked meanwhile ends it.
    nonisolated func glance(_ ticket: UndoTicket) async -> UndoGlance {
        guard Self.glances.withLock({ on in
            guard !on, glances.withLock({ now in
                guard now.others == 0 else { return false }
                now = (true, nil, 0)
                return true
            }) else { return false }
            on = true
            return true
        }) else { return .busy }
        return await withCheckedContinuation { answer in
            queue.async {
                let found = self.assumeIsolated { $0.glanced(ticket.id) }
                self.glances.withLock { $0.on = false; $0.until = nil }
                Self.glances.withLock { $0 = false }
                answer.resume(returning: found)
            }
        }
    }
    private static let glances = Mutex(false)
    /// Something else waits, and has waited long enough.
    nonisolated private var pressed: Bool { outer?.pressed ?? glances.withLock { $0.on && $0.until.map { $0 <= .now } == true } }
    private func glanced(_ id: UUID) -> UndoGlance {
        guard there, let start = starts[id], start.missing == nil, let before = start.picture, book?.whole == true, book?.off == nil,
              tools.free(place.path) >= limits.free else { return .blind }
        guard !pressed else { return .busy }
        glancing = true
        defer { glancing = false }
        do throws(UndoReason) {
            return try held { () throws(UndoReason) in
                let picture = try shoot(.glance, [], .now + limits.glance), head = head()
                if book?.last != picture || book?.head != head { update { $0.last = picture; $0.head = head } }
                guard picture != before else { return .seen(nil) }
                if ground?.id != before { ground = try scene(before) }
                var turn = UndoTurn(harness: "", turn: "", began: .distantPast, ended: .distantPast)
                (turn.before, turn.after, turn.prefix) = (before, picture, prefix)
                guard let ground else { return .busy }
                let now = try scene(picture)
                if let from = start.from { turn.prior = try prior(from: ground, to: now, UndoMoment(from)) }
                try sum(&turn, ground, now, most: .max, inner: .look)
                return .seen(turn)
            }
        } catch {
            // What it read may be in the store's index and in no picture: the next one is made anew.
            lastNotes = nil
            return .busy
        }
    }
    /// The message did not go, or nothing came of it.
    func drop(_ ticket: UndoTicket) {
        ground = nil
        starts[ticket.id] = nil
        forget(ticket.id)
    }
    nonisolated var hurries: Int { hurried.withLock { $0.count } }
    /// Whether the picture that was just taken has nothing in it of what messages set off that went without waiting for
    /// theirs, after there had been `hurries` of them.
    private func calm(_ hurries: Int) throws(UndoReason) -> Bool {
        guard let first = hurried.withLock({ $0.count > hurries ? $0[hurries] : nil }) else { return true }
        return try untouched(since: first)
    }
    /// Whether nothing the newest picture shows was made, changed, moved or taken away since `moment`: so the picture shows
    /// the folder as it was then, though it was taken later. By the times that the system alone writes.
    private func untouched(since moment: UndoMoment) throws(UndoReason) -> Bool {
        guard let seen, let disk = try? UndoFolder(top) else { throw .failed }
        // Some disks write down a moment that is a little old already.
        let before = moment.ns - 100_000_000
        func old(_ info: stat?) -> Bool { info.map { UndoMoment($0.st_ctimespec).ns < before } ?? false }
        func old(at path: String) -> Bool? {
            var info = stat()
            return lstat(path, &info) == 0 ? old(info) : nil
        }
        // A commit alone changes no file, and the turn is to be known for it.
        for name in ["HEAD", "logs/HEAD"] { if let data, old(at: data.appendingPathComponent(name).path) == false { return false } }
        for folder in (prefix == nil ? [nil] : []) + seen.folders.map(Optional.some) {
            guard folder.map({ old(disk.look($0)) }) ?? (old(at: top) == true), let listed = try? disk.list(folder) else { return false }
            for entry in listed where entry.touched >= before && entry.kind != .folder {
                if seen.files.contains(folder?.adding(entry.name) ?? UndoPath(entry.name)) { return false }
            }
        }
        // What went took its place in the folder with it, and that folder may have gone too.
        for path in seen.gone {
            var end = path.bytes.count, known = false
            while !known, let slash = path.bytes[..<end].lastIndex(of: 0x2F) {
                end = slash
                if let info = disk.look(UndoPath(path.bytes[..<slash])) {
                    guard old(info) else { return false }
                    known = true
                }
            }
        }
        return portrayed.allSatisfy { path in child(path).assumeIsolated { (try? $0.untouched(since: moment)) ?? false } }
    }

    // MARK: A turn under way, for the next start

    /// Writes down that a turn has begun, and where.
    private func note(_ ticket: UndoTicket, _ start: Start, _ turn: UndoTurn?, _ name: String) {
        guard var turn, let before = start.picture ?? start.last, start.missing.map({ !$0.lasts && $0 != .off }) ?? true else { return }
        turn.before = before
        turn.headBefore = start.head
        turn.missing = start.missing
        running[ticket.id] = Running(ticket: ticket.id, pid: Self.own.pid, started: Self.own.started, name: name, turn: turn)
        keep()
    }
    private func forget(_ ticket: UUID) { if running.removeValue(forKey: ticket) != nil { keep() } }
    private static let own = ProcessTree.entry(getpid()) ?? ProcessEntry(pid: getpid(), parent: 0, group: 0)
    private var notes: URL { place.appendingPathComponent("running.json") }
    private func noted() -> [Running] { (try? Data(contentsOf: notes)).flatMap { try? JSONDecoder().decode([Running].self, from: $0) } ?? [] }
    /// Writes this store's turns down beside those of others: another copy of the app, or one that has gone.
    private func keep(but over: Set<UUID> = []) {
        _ = try? held { () throws(UndoReason) in
            let own = Self.own, others = noted().filter { ($0.pid != own.pid || $0.started != own.started) && !over.contains($0.ticket) }
            let all = others + running.values.sorted { $0.turn.began < $1.turn.began }
            if all.isEmpty { unlink(notes.path) } else if let data = try? JSONEncoder().encode(all) { _ = write(Array(data), to: notes) }
        }
    }
    /// The turns that were under way as the app went, without a word or by a quit that could not wait: they end now, and what
    /// has changed since they began is theirs or the person's. One whose folder is away waits for it.
    private func pickUp() throws(UndoReason) {
        let left = noted().filter { one in ProcessTree.entry(one.pid).map { $0.started != one.started } ?? true }
        guard !left.isEmpty else { return }
        let known = Set(try opened().turns.map(\.id)), now = tools.now()
        let open = left.filter { !known.contains($0.turn.id) && now.timeIntervalSince($0.turn.began) < limits.age }
        var after: String?, trouble: UndoReason?
        if !open.isEmpty {
            do throws(UndoReason) { after = try take(.end) } catch {
                // It is tried again the next time somebody asks.
                if [.away, .late, .space, .git].contains(error) { throw error }
                trouble = error
            }
        }
        for one in open {
            var turn = one.turn
            turn.cut = true
            turn.ended = now
            turn.others = open.filter { $0.ticket != one.ticket && !$0.name.isEmpty }.map(\.name)
            var why = trouble
            if let after {
                // One that went before its picture has an older one.
                let went = turn.missing == nil ? nil : UndoMoment(turn.began)
                do throws(UndoReason) { guard try finish(&turn, after, went: went) else { rested(turn); continue } } catch { why = error }
            }
            if let why { turn = Self.unknown(turn, why) }
            update { $0.turns.append(turn) }
        }
        keep(but: Set(left.map(\.ticket)))
    }
    /// Looks at them now, whoever asks later.
    func resume() {
        guard fm.fileExists(atPath: notes.path) else { return }
        do throws(UndoReason) { try held { () throws(UndoReason) in try pickUp() } } catch {}
    }
    /// A turn waits still for the look at what it changed: its folder was away, or another program had the copies.
    var owes: Bool { noted().contains { one in ProcessTree.entry(one.pid).map { $0.started != one.started } ?? true } }
    /// A turn of which only the reason is known why it can't be undone.
    private static func unknown(_ turn: UndoTurn, _ reason: UndoReason) -> UndoTurn {
        var turn = turn
        turn.missing = reason
        (turn.before, turn.after, turn.files, turn.count, turn.added, turn.removed, turn.aside, turn.unread, turn.prior, turn.inner) = ("", "", [], 0, nil, nil, [], nil, nil, nil)
        return turn
    }

    /// The picture at a turn's end, and what the turn changed. `ticket` is that of the message that began it (`ask`), or of
    /// the turn no message began (`mark`); `hurries` is their count as it ended. Nil when it changed nothing. A failure when
    /// there is no saying what. `ran` and `edited`: the harness ran a command in it, and said that it edited files. Such a
    /// turn is written down also when it can't be undone, with the reason (`UndoTurn.missing`).
    func end(_ ticket: UndoTicket, _ turn: UndoTurn, chat: String, hurries: Int, ran: Bool = false, edited: Bool = false) -> Result<UndoTurn?, UndoReason> {
        // A turn whose copies were deleted meanwhile has no start any more.
        let start = starts[ticket.id] ?? Start(missing: .gone)
        ground = nil
        defer {
            starts[ticket.id] = nil
            forget(ticket.id)
        }
        if let why = start.missing, why.lasts || why == .off { return .failure(why) }
        var turn = turn, last: String?
        turn.from = start.from
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) -> UndoTurn? in
                let after = try take(.end)
                guard try calm(hurries) else {
                    update { $0.last = nil }
                    throw .late
                }
                last = after
                guard let picture = start.picture else { throw start.missing ?? .gone }
                turn.before = picture
                turn.headBefore = start.head
                turn.ended = tools.now()
                ends[chat] = (turn.id, after, turn.ended)
                do throws(UndoReason) { guard try finish(&turn, after) else { rested(turn); return nil } } catch {
                    // A picture that can't be read: this turn has no undo, and the next one is not to go the same way.
                    if error == .gone, !sound() { erase() }
                    throw error
                }
                closed[turn.id] = (chat, begun[chat] ?? 0)
                update { $0.turns.append(turn) }
                return turn
            })
        } catch {
            guard ran || edited, !error.lasts, error != .off else { return .failure(error) }
            return .success(missed(turn, error, start, last, ran: ran))
        }
    }
    /// A turn that changed files, or may have, and can't be undone is written down as well: its card says so and why, now and
    /// at the next start. What a command changed is told by the newest picture from before, if there is one, less what the
    /// person had changed after that one and before the message went. Nil when nothing has changed since.
    private func missed(_ turn: UndoTurn, _ reason: UndoReason, _ start: Start, _ after: String?, ran: Bool) -> UndoTurn? {
        var made = Self.unknown(turn, reason)
        made.ended = tools.now()
        if ran, let before = start.picture ?? start.last, let after {
            var told = made
            (told.before, told.headBefore) = (before, start.head)
            if let changed = try? held({ () throws(UndoReason) in try finish(&told, after, went: start.picture == nil ? start.went : nil) }) {
                guard changed else { _ = try? held { () throws(UndoReason) in rested(made) }; return nil }
                made = told
            }
        }
        _ = try? held { () throws(UndoReason) in
            _ = try opened()
            update { $0.turns.append(made) }
        }
        return made
    }
    /// A turn that changed nothing.
    private func rested(_ turn: UndoTurn) {
        var turn = Self.unknown(turn, .gone)
        (turn.missing, turn.others, turn.headBefore, turn.headAfter) = (nil, [], nil, nil)
        update { book in
            let all = (book.still ?? []) + [turn]
            // The oldest go. Of the time before them nothing is said any more.
            if all.count > limits.still, let last = all.dropLast(limits.still).last { book.since = max(book.since ?? last.ended, last.ended) }
            book.still = Array(all.suffix(limits.still))
        }
    }
    /// What a turn's commands changed outside the project is known a moment after its end.
    func outside(_ id: UUID, _ files: [UndoOutside], missing: Bool = false) {
        _ = try? held { () throws(UndoReason) in
            _ = try opened()
            update { book in
                func set(_ turn: inout UndoTurn) { (turn.outside, turn.unheard) = (files.isEmpty ? nil : files, missing ? true : nil) }
                for index in book.turns.indices where book.turns[index].id == id { set(&book.turns[index]) }
                for index in book.still?.indices ?? 0 ..< 0 where book.still![index].id == id { set(&book.still![index]) }
                for index in book.bare?.indices ?? 0 ..< 0 where book.bare![index].id == id { set(&book.bare![index]) }
            }
        }
    }
    /// A turn that there are no pictures of has ended, in a folder that can have none: what its harness said is written down all the
    /// same, with what finds the turn again.
    func bare(_ turn: UndoTurn, _ reason: UndoReason) {
        _ = try? held { () throws(UndoReason) in
            _ = try opened()
            update { $0.bare = Array((($0.bare ?? []) + [Self.unknown(turn, reason)]).suffix(limits.still)) }
        }
    }
    func bare(harness: String, session: String?) -> [UndoTurn] {
        guard let session, fm.fileExists(atPath: place.appendingPathComponent("turns.json").path), let book = try? opened() else { return [] }
        return book.bare?.filter { $0.harness == harness && $0.session == session } ?? []
    }
    /// The turns of a conversation that changed nothing, and since when such turns are written down.
    func still(harness: String, session: String?) -> (turns: [UndoTurn], since: Date?) {
        guard let session, fm.fileExists(atPath: place.appendingPathComponent("turns.json").path), let book = try? opened() else { return ([], nil) }
        return (book.still?.filter { $0.harness == harness && $0.session == session } ?? [], book.since)
    }
    /// Writes down what lies between the turn's first picture and `after`. False when nothing does. `went`: the first picture is an
    /// older one than of the moment at which the message went.
    private func finish(_ turn: inout UndoTurn, _ after: String, went: UndoMoment? = nil) throws(UndoReason) -> Bool {
        turn.after = after
        turn.headAfter = book?.head
        turn.prefix = prefix
        guard turn.before != after else { return false }
        let before = try scene(turn.before), after = try scene(after), went = went ?? turn.from.map { UndoMoment($0) }
        if let went {
            let prior = try self.prior(from: before, to: after, went)
            turn.prior = prior.isEmpty ? nil : prior
        }
        try sum(&turn, before, after, inner: .keep(went))
        return turn.count > 0 || !turn.aside.isEmpty
    }

    /// What has changed since the end of the chat's last turn, for one that left something at work: up to now, or up to the message
    /// `next`, whose turn it is not. It is written down with the turn and is no part of it: the person may have changed it, and an
    /// undo leaves it. Nil when that is not known. What another chat's turn changed meanwhile is that one's. `until`: a turn that no
    /// message began has begun then, and what changed after it may be its work.
    func later(_ id: UUID, chat: String, next: UndoTicket? = nil, until: Date? = nil) -> [UndoFile]? {
        guard let end = ends[chat], end.turn == id else { return nil }
        ends[chat] = nil
        do throws(UndoReason) {
            return try held { () throws(UndoReason) in
                let now: String
                if let next {
                    guard let picture = starts[next.id]?.picture else { return nil }
                    now = picture
                } else { now = try take(.background) }
                var turn = UndoTurn(harness: "", turn: "", began: .distantPast, ended: .distantPast)
                (turn.before, turn.after, turn.prefix) = (end.picture, now, prefix)
                if end.picture != now { try sum(&turn, try scene(end.picture), try scene(now), most: .max, inner: .look) }
                if let until, end.picture != now {
                    let old = Set(try prior(from: scene(end.picture), to: scene(now), UndoMoment(until)))
                    turn.files.removeAll { !old.contains($0.path) }
                }
                let others = Set((book?.turns ?? []).filter { $0.id != id && $0.ended > end.at }.flatMap { $0.files + ($0.inner ?? []).flatMap(\.files) }.map(\.path))
                let files = Array((turn.files + (turn.inner ?? []).flatMap(\.files)).filter { !others.contains($0.path) }.prefix(limits.shown))
                guard !files.isEmpty else { return [] }
                update { book in
                    if let index = book.turns.firstIndex(where: { $0.id == id }) { book.turns[index].later = files } else if let index = book.still?.firstIndex(where: { $0.id == id }) { book.still?[index].later = files }
                }
                return files
            }
        } catch { return nil }
    }

    /// What differs between two pictures and was so already before a moment, by the times that the system alone writes. A file that
    /// is gone was gone by then where the folder that it was in is as it was. A new one may have come with its folder, which alone has
    /// another time for that.
    private func prior(from before: UndoScene, to after: UndoScene, _ moment: UndoMoment) throws(UndoReason) -> [UndoPath] {
        guard let disk = try? UndoFolder(top) else { throw .failed }
        // As in `untouched`: some disks write down a moment that is a little old already.
        let then = moment.ns - 100_000_000
        func old(_ path: UndoPath) -> Bool? { disk.look(path).map { UndoMoment($0.st_ctimespec).ns < then } }
        return changes(from: after, to: before, folds: try folds()).moves.filter { move in
            if let own = old(move.path) { return own && (move.then != nil || move.path.folders.allSatisfy { old($0) == true }) }
            if let folder = move.path.folders.reversed().lazy.compactMap(old).first { return folder }
            var info = stat()
            return lstat(top, &info) == 0 && UndoMoment(info.st_ctimespec).ns < then
        }.map(\.path)
    }

    /// Of the files that no picture has, those that last changed in one of these times, by the system's own clock: from the first
    /// moment to the last of each, in nanoseconds. `but` are files that are known by the harness's word, by their names in the project.
    /// Nothing is written down of them, so this is of now: what came and went isn't in it.
    func passed(in times: [ClosedRange<Int64>], but said: Set<UndoPath>) -> [UndoPassed] {
        // After a new start nobody has asked yet whether this folder is a repository.
        if data == nil, there { try? held { () throws(UndoReason) in _ = try opened(); try settle(.now + limits.undo) } }
        guard !times.isEmpty, there, let last = try? opened().last, let notes = lastNotes ?? self.notes(of: last), let disk = try? UndoFolder(top) else { return [] }
        var turn = UndoTurn(harness: "", turn: "", began: .distantPast, ended: .distantPast)
        turn.prefix = prefix
        let sorted = times.sorted { $0.lowerBound < $1.lowerBound }, shown = turn
        func fits(_ moment: Int64) -> Bool { sorted.prefix { $0.lowerBound <= moment }.contains { $0.upperBound >= moment } }
        var counts: [UndoPath: Int] = [:], more = Set<UndoPath>(), left = limits.repository * 3
        func count(_ path: UndoPath, _ moment: Int64, _ place: UndoPath) { if fits(moment), !said.contains(UndoPath(shown.shown(path)).folded) { counts[place, default: 0] += 1 } }
        let apart = Set(notes.marks.map(\.path)), bare = Set(notes.bare), home = prefix ?? UndoNotes.top
        for path in notes.apart where !apart.contains(path) {
            guard let info = disk.look(path) else { continue }
            // Named is the outermost folder that has nothing else in it: `.next`, not each of the folders in there.
            let above = path.folders.first(where: bare.contains)
            guard UndoFolder.kind(info) == .folder else { count(path, UndoMoment(info.st_ctimespec).ns, above ?? path.parent ?? home); continue }
            let named = above ?? path
            var todo = [path]
            while let folder = todo.popLast() {
                guard left > 0, let listed = try? disk.list(folder) else { more.insert(named); continue }
                left -= listed.count + 1
                for entry in listed where !UndoPath.git(entry.name) {
                    if entry.kind == .folder { todo.append(folder.adding(entry.name)) } else { count(folder.adding(entry.name), entry.touched, named) }
                }
            }
        }
        // Of a folder with thousands of such names none is written down.
        if !notes.crowded.isEmpty, let files = try? scene(last).files {
            for folder in notes.crowded {
                let here = folder == UndoNotes.top ? nil : folder
                for entry in (try? disk.list(here)) ?? [] where entry.kind != .folder {
                    let path = here?.adding(entry.name) ?? UndoPath(entry.name)
                    if files[path] == nil, !apart.contains(path) { count(path, entry.touched, folder) }
                }
            }
        }
        var all = Set(counts.keys).union(more).sorted().map { UndoPassed(place: $0 == home ? "" : shown.shown($0), count: counts[$0] ?? 0, more: more.contains($0), tools: data == nil) }
        for mark in notes.marks where mark.why == .repository && mark.picture != nil {
            let name = shown.shown(mark.path), inside = Set(said.compactMap { $0.from(UndoPath(name).folded) })
            all += child(mark.path).assumeIsolated { $0.passed(in: times, but: inside) }.map { UndoPassed(place: $0.place.isEmpty ? name : name + "/" + $0.place, count: $0.count, more: $0.more, tools: $0.tools) }
        }
        return all
    }

    /// One more picture for a turn that has ended: what has been written since, as by the check that ran after it,
    /// belongs to the turn too. Nil when that has put everything back as it was before. Refused once the chat's next
    /// message has begun, whose changes these may be, and the turn stays as it was.
    func extend(_ id: UUID, others: [String] = [], hurries: Int) -> Result<UndoTurn?, UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) -> UndoTurn? in
                var turn = try opened().turns[try index(of: id)]
                guard turn.undone == nil else { throw .gone }
                guard let closed = closed[id], begun[closed.chat] ?? 0 == closed.count else { throw .late }
                guard turn.missing == nil else { throw turn.missing! }
                let after = try take(.end)
                guard try calm(hurries) else {
                    update { $0.last = nil }
                    throw .late
                }
                for other in others where !turn.others.contains(other) { turn.others.append(other) }
                if ends[closed.chat]?.turn == id { ends[closed.chat]?.picture = after }
                let changed = try finish(&turn, after), index = try index(of: id)
                update { if changed { $0.turns[index] = turn } else { $0.turns.remove(at: index) } }
                return changed ? turn : nil
            })
        } catch { return .failure(error) }
    }

    /// The turns of a conversation that are kept, oldest first. An undo that was cut short is looked at first, and so are the
    /// turns that the app did not see the end of.
    func turns(harness: String, session: String?) -> [UndoTurn] {
        guard fm.fileExists(atPath: place.appendingPathComponent("turns.json").path) else { return [] }
        do throws(UndoReason) { try held { () throws(UndoReason) in try recover() } } catch {}
        do throws(UndoReason) { try held { () throws(UndoReason) in try pickUp() } } catch {}
        guard let session else { return [] }
        return book?.turns.filter { $0.harness == harness && $0.session == session } ?? []
    }
    /// The harness has said what the conversation is called since.
    func named(_ ids: [UUID], session: String) {
        update { book in
            for index in book.turns.indices where ids.contains(book.turns[index].id) { book.turns[index].session = session }
            for index in book.still?.indices ?? 0 ..< 0 where ids.contains(book.still![index].id) { book.still![index].session = session }
            for index in book.bare?.indices ?? 0 ..< 0 where ids.contains(book.bare![index].id) { book.bare![index].session = session }
        }
        let under = running.filter { ids.contains($0.value.turn.id) }.keys
        for ticket in under { running[ticket]?.turn.session = session }
        if !under.isEmpty { keep() }
    }
    /// The harness was told what was undone, and what was redone.
    func told(_ ids: [UUID]) {
        update { book in
            for index in book.turns.indices where ids.contains(book.turns[index].id) {
                book.turns[index].told = book.turns[index].undone == nil ? nil : book.turns[index].undoneFiles
                book.turns[index].back = nil
            }
        }
    }

    /// Every file a turn changed, with its counts.
    func files(of id: UUID) -> Result<[UndoFile], UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                guard var turn = try opened().turns.first(where: { $0.id == id }) else { throw .gone }
                try sum(&turn, try scene(turn.before), try scene(turn.after), most: .max)
                return turn.files
            })
        } catch { return .failure(error) }
    }

    /// Every file it changed in the repositories inside the project.
    func inners(of id: UUID) -> [UndoInner] {
        guard let turn = try? opened().turns.first(where: { $0.id == id }), let some = turn.inner else { return [] }
        return some.map { one in
            guard one.count > one.files.count else { return one }
            let (own, deeper) = child(one.via).assumeIsolated { (try? $0.files(of: id).get(), $0.inners(of: id)) }
            var one = one
            if let all = one.path == one.via ? own : deeper.first(where: { $0.path.inside(one.via) == one.path })?.files { one.files = all.map { Self.inside(one.via, $0, turn) } }
            return one
        }
    }
    /// A file of a repository inside, by its names here.
    private static func inside(_ repository: UndoPath, _ file: UndoFile, _ turn: UndoTurn) -> UndoFile {
        var file = file
        file.path = file.path.inside(repository)
        file.shown = turn.shown(repository) + "/" + file.shown
        file.renamed = file.renamed.map { turn.shown(repository) + "/" + $0 }
        file.tied = file.tied.map { $0.inside(repository) }
        return file
    }
    /// The repository inside whose store has a file of the turn's.
    private static func via(_ path: UndoPath, _ turn: UndoTurn) -> UndoPath? { turn.inner?.lazy.map(\.via).first(where: path.below) }

    /// What the turn changed in one of its files, as git writes a change down. Empty for one that is not text.
    func difference(_ id: UUID, _ path: UndoPath) -> Result<String, UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                guard let turn = try opened().turns.first(where: { $0.id == id }) else { throw .gone }
                if let via = Self.via(path, turn), let own = path.from(via) {
                    switch child(via).assumeIsolated({ $0.difference(id, own) }) {
                    case .success(let text): return text
                    case .failure(let reason): throw reason
                    }
                }
                let said = try git(["diff-tree", "-p", "-r", "--no-commit-id", "--no-ext-diff", "--no-textconv", "--no-renames", "--no-color", turn.before + ":files", turn.after + ":files", "--", path.text],
                                   until: .now + limits.later)
                return String(decoding: said.prefix(2_000_000), as: UTF8.self)
            })
        } catch { return .failure(error) }
    }

    /// What the turn changed in each of its files, line by line, for Review. A file whose lines can't be shown has the words
    /// for it. Of all of them only so much is read as somebody reads through.
    func lines(of id: UUID) -> Result<[UndoPath: UndoLines], UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                guard var turn = try opened().turns.first(where: { $0.id == id }) else { throw .gone }
                let before = try scene(turn.before), after = try scene(turn.after)
                try sum(&turn, before, after, most: .max)
                let blobs = turn.files.flatMap { [before.files[$0.path], after.files[$0.path]].compactMap(\.self) }, sizes = try sizes(of: blobs.map(\.blob))
                var lines: [UndoPath: UndoLines] = [:], open: [UndoPath] = [], left = UndoLines.most
                for file in turn.files {
                    let since = file.renamed.map { name in turn.prefix.map { UndoPath($0.text + "/" + name) } ?? UndoPath(name) }
                    let old = before.files[file.path], new = after.files[since ?? file.path]
                    let size = [old, new].compactMap { $0.flatMap { sizes[$0.blob] } }.reduce(0, +), rows = (file.added ?? 0) + (file.removed ?? 0)
                    if old?.kind == .link || new?.kind == .link { lines[file.path] = .words(UndoLines.link) } else if let old, let new, old.blob == new.blob {
                        lines[file.path] = .words(old.kind != new.kind || old.perms != new.perms ? UndoLines.perms : UndoLines.name)
                    } else if since != nil { lines[file.path] = .words(UndoLines.both) } else if file.added == nil { lines[file.path] = .words(UndoLines.binary) } else if rows == 0 { lines[file.path] = .words(UndoLines.empty) } else if size > UndoLines.large || rows > UndoLines.rows {
                        lines[file.path] = .words(UndoLines.long)
                    } else if left < size { lines[file.path] = .words(UndoLines.many) } else {
                        left -= size
                        open.append(file.path)
                    }
                }
                // git says them in the order of their bytes, which is how a name with odd letters is known again.
                open.sort()
                for start in stride(from: 0, to: open.count, by: 200) {
                    let batch = Array(open[start ..< min(start + 200, open.count)])
                    let said = try git(["diff-tree", "-p", "-r", "--no-commit-id", "--no-ext-diff", "--no-textconv", "--no-renames", "--no-color", turn.before + ":files", turn.after + ":files", "--"] + batch.map(\.text),
                                       until: .now + limits.later)
                    let parts = Self.parts(said)
                    for (index, path) in batch.enumerated() { lines[path] = parts.count == batch.count ? .text(parts[index]) : .words(UndoLines.unread) }
                }
                for one in turn.inner ?? [] { for file in one.files { lines[file.path] = .words(UndoLines.unread) } }
                for via in Set((turn.inner ?? []).map(\.via)) {
                    guard case .success(let own) = child(via).assumeIsolated({ $0.lines(of: id) }) else { continue }
                    for (path, line) in own { lines[path.inside(via)] = line }
                }
                return lines
            })
        } catch { return .failure(error) }
    }
    /// A patch of many files, taken apart by file. A line of a file never begins as a header does.
    private static func parts(_ patch: [UInt8]) -> [String] {
        let header = Array("diff --git ".utf8)
        var starts: [Int] = [], at = 0
        while at < patch.count {
            if patch[at...].starts(with: header) { starts.append(at) }
            guard let end = patch[at...].firstIndex(of: 0x0A) else { break }
            at = end + 1
        }
        return starts.indices.map { String(decoding: patch[starts[$0] ..< ($0 + 1 < starts.count ? starts[$0 + 1] : patch.count)], as: UTF8.self) }
    }

    /// Puts files back as they were before the first of the turns that changed them, through all of these, the last first:
    /// what Review takes back. The turns can still be undone, for the rest of their files. A file that somebody changed in
    /// between or since stays as it is, and so does one that can only go back together with another that was not chosen.
    func takeBack(_ files: [UndoBack]) -> Result<UndoTaken, UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                var taken = UndoTaken(), scenes: [String: UndoScene] = [:], open: [UndoBack] = []
                func picture(_ id: String) throws(UndoReason) -> UndoScene {
                    if let known = scenes[id] { return known }
                    let read = try scene(id)
                    scenes[id] = read
                    return read
                }
                let turns = Dictionary(try opened().turns.map { ($0.id, $0) }) { first, _ in first }
                // Those in a repository inside go back from its own pictures.
                let inside = Dictionary(grouping: files) { file in file.turns.lazy.compactMap { turns[$0].flatMap { Self.via(file.path, $0) } }.first }
                for case (let via?, let some) in inside {
                    switch child(via).assumeIsolated({ $0.takeBack(some.map { UndoBack(path: $0.path.from(via) ?? $0.path, turns: $0.turns) }) }) {
                    case .success(let part):
                        taken.done += part.done.map { $0.inside(via) }
                        taken.stayed += part.stayed.map { $0.inside(via) }
                        taken.failed += part.failed.map { ($0.path.inside(via), via.text + "/" + $0.words) }
                    case .failure(let reason): taken.failed += some.map { ($0.path, reason.words) }
                    }
                }
                let apart = taken.done
                for file in inside[nil] ?? [] {
                    let steps = file.turns.compactMap { turns[$0] }.filter { $0.missing == nil && $0.undone == nil && !$0.switched }
                    // What one turn left has to be what the next one found.
                    var whole = steps.count == file.turns.count && !steps.isEmpty
                    for (one, next) in zip(steps, steps.dropFirst()) where whole { whole = try picture(one.after).files[file.path] == picture(next.before).files[file.path] }
                    if whole { open.append(file) } else { taken.stayed.append(file.path) }
                }
                let order = Set(open.flatMap(\.turns)).compactMap { turns[$0] }.sorted { $0.ended > $1.ended }
                for turn in order {
                    let chosen = Set(open.filter { $0.turns.contains(turn.id) }.map(\.path))
                    guard !chosen.isEmpty else { continue }
                    var stopped = chosen
                    switch undo(turn.id, only: chosen) {
                    case .failure(let reason): taken.failed += chosen.sorted().map { ($0, reason.words) }
                    case .success(let outcome):
                        // An undo names files as the project does. What was as it was before already has gone back too.
                        let names = Dictionary(chosen.map { (turn.shown($0), $0) }) { first, _ in first }
                        let failed = outcome.failed.compactMap { one in names[one.shown].map { ($0, "\(one.shown) could not be put back: \(one.reason).") } }
                        taken.failed += failed
                        let stayed = outcome.stayed.compactMap { names[$0] }
                        taken.stayed += stayed
                        stopped = Set(failed.map(\.0) + stayed)
                        // The card's own Undo is another matter: it is there for what is left.
                        if let index = book?.turns.firstIndex(where: { $0.id == turn.id }) { update { $0.turns[index].undone = nil } }
                    }
                    open.removeAll { stopped.contains($0.path) }
                }
                taken.done = apart + open.map(\.path)
                return taken
            })
        } catch { return .failure(error) }
    }

    /// The files at `paths`, which the harness said it edited in the turn, as text before it and after it (`UndoEdits`).
    func texts(_ id: UUID, _ paths: [String]) -> Result<UndoTexts, UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                guard let turn = try opened().turns.first(where: { $0.id == id }) else { throw .gone }
                let before = try scene(turn.before), after = try scene(turn.after)
                var texts = UndoTexts(folds: try folds())
                // What is in a repository inside, that one's pictures have.
                var inside: [UndoPath: [String]] = [:]
                for path in paths { if let via = local(path).first.flatMap({ Self.via($0, turn) }) { inside[via, default: []].append(path) } }
                let deeper = Set(inside.values.joined())
                let places = Dictionary(paths.filter { !deeper.contains($0) }.map { ($0, local($0).map(texts.key)) }) { $1 }, wanted = Set(places.values.joined())
                func states(_ scene: UndoScene) -> [UndoPath: UndoState] {
                    var states: [UndoPath: UndoState] = [:]
                    for (path, state) in scene.files { let key = texts.key(path); if wanted.contains(key) { states[key] = state } }
                    return states
                }
                let old = states(before), new = states(after)
                // Through a link, the file it leads to is the one that was edited.
                for (path, places) in places { texts.names[path] = places.first { old[$0] != new[$0] } ?? places.first }
                let names = Set(texts.names.values), files = names.flatMap { [old[$0], new[$0]].compactMap(\.self) }.filter { $0.kind != .link }
                let sizes = try sizes(of: files.map(\.blob)), copies = try contents(of: files.map(\.blob).filter { sizes[$0] ?? .max <= UndoTexts.most })
                func side(_ name: UndoPath, _ state: UndoState?, _ scene: UndoScene) -> UndoTexts.Side {
                    guard let state else { return scene.maybe(name) ? .other : .absent }
                    return state.kind == .link ? .other : copies[state.blob].map { .text($0) } ?? .other
                }
                for name in names {
                    texts.before[name] = side(name, old[name], before)
                    texts.after[name] = side(name, new[name], after)
                    // No edit changes what a file may be used for: somebody else did.
                    guard let new = new[name] else { continue }
                    if let old = old[name] { if old.kind != new.kind || old.perms != new.perms { texts.after[name] = .other } } else if new.kind != .file { texts.after[name] = .other }
                }
                for (via, some) in inside {
                    let whole = Dictionary(some.map { ($0, $0.hasPrefix("/") ? $0 : folder + "/" + $0) }) { $1 }
                    guard let part = try? child(via).assumeIsolated({ $0.texts(id, Array(Set(whole.values))) }).get() else { continue }
                    for (path, full) in whole { texts.names[path] = part.names[full].map { texts.key($0.inside(via)) } }
                    for (path, side) in part.before { texts.before[texts.key(path.inside(via))] = side }
                    for (path, side) in part.after { texts.after[texts.key(path.inside(via))] = side }
                }
                return texts
            })
        } catch { return .failure(error) }
    }

    /// Whether these files, by their paths in the project or whole ones, are still as the conversation's last turn left
    /// them. One that was undone since is compared with what the undo left.
    func compare(_ paths: [String], harness: String, session: String?) -> Result<[String: UndoStill], UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                let turns = try opened().turns.filter { $0.harness == harness && $0.session == session && session != nil && $0.missing == nil }
                guard let last = turns.last else { throw .gone }
                guard there, let disk = try? UndoFolder(top) else { throw .away }
                let after = try scene(last.after)
                var found: [String: UndoStill] = [:]
                /// The picture that has the file as it should be, if it is not the last one.
                var scenes: [(files: Set<UndoPath>, scene: UndoScene)] = []
                for turn in turns.sorted(by: { ($0.undone?.at ?? .distantPast) > ($1.undone?.at ?? .distantPast) }) {
                    guard let undone = turn.undone, undone.at >= last.ended || turn.id == last.id else { continue }
                    scenes.append((Set(undone.files), try scene(turn.before)))
                }
                for said in paths {
                    guard let path = local(said).first else { found[said] = .unknown; continue }
                    let picture = scenes.first { $0.files.contains(path) }?.scene ?? after
                    if picture.files[path] == nil, picture.maybe(path) { found[said] = .unknown; continue }
                    guard let info = disk.look(path) else { found[said] = picture.files[path] == nil ? .same : .changed; continue }
                    guard let then = picture.files[path], info.st_size <= limits.file else { found[said] = .changed; continue }
                    found[said] = (try? disk.state(path)) == then ? .same : .changed
                }
                return found
            })
        } catch { return .failure(error) }
    }

    /// Writes the project as it was before the turn, or after it, into `target`, which is made and must be empty. What
    /// is never copied is not in it: git's ignored files, and the ones it names (`UndoAside`).
    func takeOut(_ id: UUID, _ side: UndoSide, to target: URL) -> Result<[UndoAside], UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                guard let turn = try opened().turns.first(where: { $0.id == id }) else { throw .gone }
                let scene = try scene(side == .before ? turn.before : turn.after)
                try? fm.createDirectory(at: target, withIntermediateDirectories: true)
                guard (try? fm.contentsOfDirectory(atPath: target.path))?.isEmpty == true, let disk = try? UndoFolder(Self.real(target.path)) else { throw .failed }
                /// Its path in the project, nil for what is beside it in the repository.
                func inner(_ path: UndoPath) -> UndoPath? {
                    guard let prefix else { return path }
                    return path.below(prefix) ? UndoPath(path.bytes.dropFirst(prefix.bytes.count + 1)) : nil
                }
                var folders: [UndoPath: UInt16] = [:]
                for folder in scene.folders { if let own = inner(folder) { folders[own] = scene.perms(folder) } }
                let files = scene.files.filter { inner($0.key) != nil }.sorted { $0.key < $1.key }
                let sizes = try sizes(of: files.map(\.value.blob))
                do {
                    for folder in folders.keys.sorted() { _ = try disk.makeFolder(folder, perms: folders[folder]!) }
                    for batch in Self.batches(files, size: { sizes[$0.value.blob] ?? 0 }) {
                        let contents = try contents(of: batch.map(\.value.blob))
                        for (path, state) in batch {
                            try disk.create(inner(path)!, state, contents: contents[state.blob] ?? Data(), mark: "out", safely: false) {}
                        }
                    }
                    for (folder, perms) in folders.sorted(by: { $0.key > $1.key }) where perms & 0o700 != 0o700 { try disk.permit(folder, now: perms | 0o700, perms) }
                } catch { throw error as? UndoReason ?? .failed }
                return scene.notes.marks.compactMap { mark in inner(mark.path).map { UndoAside(shown: $0.text, why: mark.why) } }
            })
        } catch { return .failure(error) }
    }

    // MARK: Undo and Redo

    /// What undoing the turn would do now. `said` are the files the harness said it edited in it, by their paths.
    func plan(_ id: UUID, said: [String]) -> Result<UndoPlan, UndoReason> {
        do throws(UndoReason) { return .success(try held { () throws(UndoReason) in try prepare(id, said: said).plan }) } catch { return .failure(error) }
    }

    /// Puts the turn's files back: `only` these, or all that the plan ticks. Whatever has changed since stays.
    func undo(_ id: UUID, said: [String] = [], only: Set<UndoPath>? = nil) -> Result<UndoOutcome, UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                let work = try prepare(id, said: said), turn = work.plan.turn, chosen = only ?? work.plan.ticked
                // What hangs together goes together or stays together.
                let kept = Set(work.moves.filter { $0.since || !chosen.contains($0.path) }.map(\.tie))
                let moves = work.moves.filter { !kept.contains($0.tie) }, going = Set(moves.map(\.path))
                var undone = Undone(picture: work.now.id, files: moves.map(\.path), from: moves.compactMap(\.from),
                                    stayed: work.plan.files.map(\.path).filter { !going.contains($0) }, mark: Self.mark(), at: tools.now())
                // Nothing that can go back, or that was chosen: then nothing is touched, folders neither.
                guard !moves.isEmpty else { return UndoOutcome(turn: turn, stayed: undone.stayed.map(turn.shown)) }
                // Not a folder that somebody gave other letters since: it is theirs under that name. And not one in whose
                // place a file came from that does not go back.
                let letters = Dictionary(work.now.folders.map { ($0.folded, $0) }) { $1 }, staying = Set(work.moves.map(\.path)).subtracting(going)
                let disk = try? UndoFolder(top)
                func there(_ folder: UndoPath) -> Bool { disk?.look(folder).map { $0.st_mode & S_IFMT == S_IFDIR } ?? false }
                undone.gone = work.after.folders.subtracting(work.before.folders)
                    .filter { !work.before.maybe($0) && letters[$0.folded] ?? $0 == $0 && !staying.contains($0) && there($0) }.sorted()
                // The folders the turn took away, and the ones somebody did since that something needs to come back to. One
                // that somebody made again since is theirs: a redo leaves it. One the turn gave other letters is there too.
                let own = Set(work.after.folders.map(\.folded))
                let taken = work.before.folders.subtracting(work.after.folders).filter { !work.after.maybe($0) && (own.contains($0.folded) || !there($0)) }
                var needed = Set<UndoPath>()
                for move in moves where move.then != nil { Self.climb(move.path, into: &needed) }
                for folder in taken { Self.climb(folder, into: &needed) }
                undone.made = taken.union(needed.filter { disk?.look($0) == nil }).sorted()
                undone.opened = closed(moves, undone.gone, undone.made)
                // Written down before the first file is touched. The picture it names is on the disk already.
                guard save({ $0.turns[work.index].undone = undone }) else { throw .failed }
                let failed = try apply(moves, from: work.after, to: work.before, now: work.now, gone: undone.gone, made: undone.made, opened: undone.opened, mark: undone.mark)
                let failing = Set(failed.map(\.move.path))
                undone.files.removeAll(where: failing.contains)
                undone.stayed += failed.map(\.move.path)
                undone.finished = true
                // Nothing went back: the turn is as it was, its folders too, and there is nothing to redo.
                if undone.files.isEmpty { _ = try apply([], from: work.before, to: work.now, now: work.before, gone: undone.made, made: undone.gone, opened: [], mark: undone.mark) }
                update {
                    $0.turns[work.index].undone = undone.files.isEmpty ? nil : undone
                    $0.turns[work.index].back = nil
                    $0.last = nil
                }
                return UndoOutcome(turn: book?.turns[work.index] ?? turn, done: undone.files.map(turn.shown),
                                   stayed: undone.stayed.filter { !failing.contains($0) }.map(turn.shown),
                                   failed: failed.map { UndoOutcome.Failure(shown: turn.shown($0.move.path), reason: $0.fault.words) })
            })
        } catch { return .failure(error) }
    }

    /// Puts back what an undo took back. What has changed since the undo stays.
    func redo(_ id: UUID) -> Result<UndoOutcome, UndoReason> {
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                let turn = try opened().turns[try index(of: id)]
                guard turn.missing == nil else { throw turn.missing! }
                guard var undone = turn.undone else { throw .gone }
                let from = try scene(turn.before), to = try scene(undone.picture)
                clean(undone, from)
                let found = changes(from: from, to: to, only: Set(undone.files + undone.from), folds: try folds())
                let now = try scene(try take(.undo, wanted: Set(found.moves.flatMap(\.names))))
                let moves = try judge(found.moves, from: from, to: to, now: now, back: true), index = try index(of: id)
                let stay = moves.filter(\.since), go = moves.filter { !$0.since }, staying = Set(stay.map(\.path))
                undone.made.removeAll(where: staying.contains)
                undone.mark = Self.mark()
                undone.finished = false
                undone.opened = closed(go, undone.made, undone.gone)
                guard save({ $0.turns[index].undone = undone }) else { throw .failed }
                let failed = try apply(go, from: from, to: to, now: now, gone: undone.made, made: undone.gone, opened: undone.opened, mark: undone.mark)
                // What could not be put back is as the undo left it still: that can be tried again.
                let left = Set((failed.map(\.move) + stay).flatMap(\.names))
                let done = undone.files.filter { !left.contains($0) }
                undone.files = failed.map(\.move.path)
                undone.from = failed.compactMap(\.move.from)
                undone.finished = true
                update {
                    $0.turns[index].undone = undone.files.isEmpty ? nil : undone
                    if let told = turn.told {
                        let names = Set(done.map(turn.shown))
                        $0.turns[index].back = told.filter(names.contains)
                        $0.turns[index].told = nil
                    }
                    $0.last = nil
                }
                return UndoOutcome(turn: book?.turns[index] ?? turn, done: done.map(turn.shown), stayed: stay.map { turn.shown($0.path) },
                                   failed: failed.map { UndoOutcome.Failure(shown: turn.shown($0.move.path), reason: $0.fault.words) })
            })
        } catch { return .failure(error) }
    }

    /// Where a turn is written down. A picture that finds the store damaged, or the project moved, makes it anew: so it is
    /// asked for after the picture, never before.
    private func index(of id: UUID) throws(UndoReason) -> Int {
        guard let index = try opened().turns.firstIndex(where: { $0.id == id }) else { throw .gone }
        return index
    }

    // MARK: What goes where

    /// One file's way back.
    private struct Move {
        /// Its name in the end; for a file that is taken away, the one it has.
        var path: UndoPath
        /// The name it has now, where the volume takes the two for one.
        var from: UndoPath?
        /// As it is now, and as it will be. Nil is not there.
        var now: UndoState?
        var then: UndoState?
        var since = false
        /// Moves with the same number go together.
        var tie = 0
        var names: [UndoPath] { from.map { [path, $0] } ?? [path] }
    }
    private struct Work {
        var index: Int
        var before, after, now: UndoScene
        var moves: [Move]
        var plan: UndoPlan
    }

    /// Everything there is to know before an undo: the turn's pictures, one of now, and what each file would do.
    private func prepare(_ id: UUID, said: [String]) throws(UndoReason) -> Work {
        let turn = try opened().turns[try index(of: id)]
        guard turn.missing == nil else { throw turn.missing! }
        guard turn.undone == nil else { throw .gone }
        guard !turn.switched else { throw .switched }
        let before = try scene(turn.before), after = try scene(turn.after), folds = try folds()
        let found = changes(from: after, to: before, folds: folds)
        let now = try scene(try take(.undo, wanted: Set(found.moves.flatMap(\.names))))
        guard here(turn.headAfter) else { throw .elsewhere }
        let moves = try judge(found.moves, from: after, to: before, now: now)
        // What the harness said it edited, by the names the disk has for them.
        let edited = Dictionary(said.flatMap(local).enumerated().map { (folds ? $1.folded : $1, $0) }) { first, _ in first }
        func place(_ path: UndoPath) -> Int? { edited[folds ? path.folded : path] }
        func own(_ path: UndoPath) -> Bool { place(path) != nil }
        let counts = (try? counts(turn.before, turn.after)) ?? [:]
        var ties: [Int: [UndoPath]] = [:]
        for move in moves { ties[move.tie, default: []].append(move.path) }
        // As the turn's card has them: what the harness said first, in its order, then the others by name.
        let files = moves.map { move in (move, move.names.compactMap(place).min() ?? .max) }.sorted { ($0.1, $0.0.path) < ($1.1, $1.0.path) }.map { move, _ in
            var file = Self.file(move, turn, counts)
            file.group = move.since ? .since : move.names.contains(where: own) ? .said : .unsaid
            file.tied = ties[move.tie]!.filter { $0 != move.path }
            return file
        }
        // What the harness said it edited and nobody copied has to be named, whatever the reason.
        var aside = turn.aside
        for path in found.held where own(path) && !aside.contains(where: { $0.shown == turn.shown(path) }) {
            aside.append(UndoAside(shown: turn.shown(path), why: .ignored))
        }
        return Work(index: try index(of: id), before: before, after: after, now: now, moves: moves, plan: UndoPlan(turn: turn, files: files, aside: aside))
    }
    private static func file(_ move: Move, _ turn: UndoTurn, _ counts: [UndoPath: (Int?, Int?)]) -> UndoFile {
        var file = UndoFile(path: move.path, shown: turn.shown(move.path), kind: move.then == nil ? .new : move.now == nil ? .deleted : .changed)
        // The two names of one file would each count all of its lines.
        if let from = move.from { file.renamed = turn.shown(from) } else { (file.added, file.removed) = counts[move.path] ?? (nil, nil) }
        return file
    }

    /// The files that differ between two pictures. `held` are the ones of which one of the two has no copy, though they
    /// were there, or may have been: they are nobody's to take away or to bring back.
    private func changes(from a: UndoScene, to b: UndoScene, only: Set<UndoPath>? = nil, folds: Bool) -> (moves: [Move], held: [UndoPath]) {
        var moves: [Move] = [], held: [UndoPath] = []
        func consider(_ path: UndoPath, _ x: UndoState?, _ y: UndoState?) {
            if let only, !only.contains(path) { return }
            if y == nil && b.maybe(path) || x == nil && a.apart(path) { held.append(path); return }
            moves.append(Move(path: path, now: x, then: y))
        }
        for (path, x) in a.files where b.files[path] != x { consider(path, x, b.files[path]) }
        for (path, y) in b.files where a.files[path] == nil { consider(path, nil, y) }
        moves.sort { $0.path < $1.path }
        // Two names that differ only as this volume does not tell apart are one file, whose name has changed.
        if folds {
            var coming: [UndoPath: Int] = [:], taken = Set<Int>()
            for (index, move) in moves.enumerated() where move.now == nil { coming[move.path.folded] = index }
            for (index, move) in moves.enumerated() where move.then == nil {
                guard let other = coming[move.path.folded], moves[other].from == nil else { continue }
                moves[other].from = move.path
                moves[other].now = move.now
                taken.insert(index)
            }
            if !taken.isEmpty { moves = moves.enumerated().filter { !taken.contains($0.offset) }.map(\.element) }
        }
        return (moves, held)
    }
    private func folds() throws(UndoReason) -> Bool {
        guard there, let disk = try? UndoFolder(top) else {
            // What a turn changed can still be read with the project's folder away: its disk was asked before.
            if let folded { return folded }
            throw there ? .failed : .away
        }
        folded = !disk.tellsCase
        return !disk.tellsCase
    }
    private var folded: Bool?

    /// Which of the moves can go, given the folder as it is `now`, and what hangs together. The ones whose file is where
    /// it would go already are left out. `back` is for a redo, which finds what the undo put into a folder that has other
    /// letters now; an undo takes such a file for changed.
    private func judge(_ found: [Move], from a: UndoScene, to b: UndoScene, now: UndoScene, back: Bool = false) throws(UndoReason) -> [Move] {
        guard let disk = try? UndoFolder(top) else { throw .failed }
        let folds = !disk.tellsCase
        func key(_ path: UndoPath) -> UndoPath { folds ? path.folded : path }
        /// What is at the path now. `known` is false for something that can't be compared.
        func there(_ path: UndoPath) -> (state: UndoState?, known: Bool) {
            if let state = now.files[path] { return (state, true) }
            guard now.maybe(path), let info = disk.look(path), UndoFolder.kind(info) != .folder else { return (nil, true) }
            guard info.st_size <= limits.file, let state = try? disk.state(path) else { return (nil, false) }
            return (state, true)
        }
        var moves: [Move] = []
        for move in found {
            var move = move
            if let from = move.from {
                let old = there(from), new = there(move.path)
                guard old.known, new.known else { move.since = true; moves.append(move); continue }
                // The same file, by whichever of its two names, before either half of its way back or after it.
                if new.state == move.then { continue }
                guard let state = old.state ?? new.state, state == move.now || state == move.then else { move.since = true; moves.append(move); continue }
                move.now = state
                if old.state == nil { move.from = nil }
            } else {
                var there = there(move.path)
                if back, there.known, there.state == nil { there.state = astray(move.path, now, disk) }
                if there.known, there.state == move.then { continue }
                move.since = !there.known || there.state != move.now
            }
            moves.append(move)
        }
        for index in moves.indices { moves[index].tie = index }

        // A name that comes back while a file is there that goes: one file, if the volume says so.
        var leaving: [UndoPath: Int] = [:], numbers: [UInt64: Int]?, taken = Set<Int>()
        for (index, move) in moves.enumerated() where move.then == nil && !move.since { leaving[key(move.path)] = index }
        func tie(_ a: Int, _ b: Int) {
            let old = moves[b].tie, new = moves[a].tie
            if old != new { for index in moves.indices where moves[index].tie == old { moves[index].tie = new } }
        }
        // Few of the files a turn deleted are in the way of anything: their folders are looked at once.
        var clear: [UndoPath: UndoPath?] = [:], going: Set<UndoPath>?
        for index in moves.indices where moves[index].now == nil && !moves[index].since {
            let path = moves[index].path
            // Something that is no folder where one is needed.
            if let parent = path.parent {
                if clear[parent] == nil { clear[parent] = .some((parent.folders + [parent]).first { disk.look($0).map { UndoFolder.kind($0) != .folder } ?? false }) }
                if let block = clear[parent] ?? nil {
                    if let other = leaving[key(block)] { tie(index, other) } else { moves[index].since = true; continue }
                }
            }
            guard let there = disk.look(path) else { continue }
            guard UndoFolder.kind(there) == .folder else {
                if numbers == nil { numbers = Dictionary(leaving.values.compactMap { index in disk.look(moves[index].path).flatMap { $0.st_nlink == 1 ? ($0.st_ino, index) : nil } }) { a, _ in a } }
                if let other = numbers?[there.st_ino], !taken.contains(other) {
                    moves[index].from = moves[other].path
                    moves[index].now = moves[other].now
                    taken.insert(other)
                } else if (try? disk.state(path)) == moves[index].then {
                    // It is there as it was, where no picture could see it. It was never gone, and nothing is to be redone.
                    taken.insert(index)
                } else { moves[index].since = true }
                continue
            }
            // A folder where the file goes: all there is in it has to be leaving.
            if going == nil { going = Set(a.folders.subtracting(b.folders).map(key)) }
            guard let inside = Self.contents(of: path, disk, bare: { going!.contains(key($0)) }) else { moves[index].since = true; continue }
            for path in inside {
                if let other = leaving[key(path)] { tie(index, other) } else { moves[index].since = true }
            }
        }
        let stuck = Set(moves.filter(\.since).map(\.tie))
        for index in moves.indices where stuck.contains(moves[index].tie) { moves[index].since = true }
        return taken.isEmpty ? moves : moves.enumerated().filter { !taken.contains($0.offset) }.map(\.element)
    }
    /// The file at a path whose folder has other letters now, under which the picture has it.
    private func astray(_ path: UndoPath, _ now: UndoScene, _ disk: UndoFolder) -> UndoState? {
        guard let parent = path.parent, !now.folders.contains(parent), let info = disk.look(path), UndoFolder.kind(info) != .folder, info.st_size <= limits.file else { return nil }
        return try? disk.state(path)
    }
    /// Every file below a folder; nil when it holds a folder that `bare` does not know, or can't be read.
    private static func contents(of folder: UndoPath, _ disk: UndoFolder, bare: (UndoPath) -> Bool) -> [UndoPath]? {
        guard let listed = try? disk.list(folder) else { return nil }
        var files: [UndoPath] = []
        for entry in listed where entry.name != UndoFolder.finder {
            let path = folder.adding(entry.name)
            guard entry.kind == .folder else { files.append(path); continue }
            guard bare(path), let inside = contents(of: path, disk, bare: bare) else { return nil }
            files += inside
        }
        return files
    }

    // MARK: Putting back

    private struct Failure {
        var move: Move
        var fault: UndoFault
    }
    /// Makes the moves. First what is in the way goes, then what changed changes places with its old self, then what is
    /// missing comes back. Each file is done whole or not at all, and one that can't be done stops none of the others.
    private func apply(_ moves: [Move], from a: UndoScene, to b: UndoScene, now: UndoScene, gone: [UndoPath], made: [UndoPath], opened: [UndoNotes.Perms],
                       mark: String) throws(UndoReason) -> [Failure] {
        guard let disk = try? UndoFolder(top) else { throw .failed }
        // Nothing is touched before it is sure that every copy is there.
        let sizes = try sizes(of: moves.flatMap { [$0.now?.blob, $0.then?.blob].compactMap { $0 } }), step = tools.step, trash = tools.trash
        var failed: [Failure] = []
        func attempt(_ move: Move, _ body: () throws -> Void) {
            do { try body() } catch { failed.append(Failure(move: move, fault: error as? UndoFault ?? UndoFault("it could not be written"))) }
        }
        // The permissions of folders: the ones each has while this lasts, and the ones it has in the end.
        var perms: [UndoPath: (now: UInt16, then: UInt16)] = [:]
        for folder in a.folders.intersection(b.folders) where a.perms(folder) != b.perms(folder) && now.perms(folder) == a.perms(folder) {
            perms[folder] = (a.perms(folder), b.perms(folder))
        }
        for folder in opened {
            step()
            guard (try? disk.permit(folder.path, now: folder.perms, folder.perms | 0o700)) != nil else { continue }
            perms[folder.path] = (folder.perms | 0o700, perms[folder.path]?.then ?? folder.perms)
        }

        // 1. What is taken away: a folder in one piece where all of it goes, so that the Trash has it and not its files.
        let leaving = moves.filter { $0.then == nil }, goes = Set(gone)
        let names = Dictionary(leaving.map { ($0.path, $0) }) { $1 }
        var away = Set<UndoPath>()
        func whole(_ folder: UndoPath) -> [Move]? {
            guard goes.contains(folder), let listed = try? disk.list(folder) else { return nil }
            var all: [Move] = []
            for entry in listed where entry.name != UndoFolder.finder {
                let path = folder.adding(entry.name)
                if entry.kind == .folder {
                    guard let inside = whole(path) else { return nil }
                    all += inside
                } else {
                    guard let move = names[path] else { return nil }
                    all.append(move)
                }
            }
            return all
        }
        func same(_ moves: [Move]) throws { for move in moves { guard try disk.state(move.path) == move.now else { throw UndoFault.changed } } }
        func clear(_ folder: UndoPath) {
            if let all = whole(folder) {
                if all.isEmpty { return }
                if (try? disk.discard(folder, to: trash, check: { try same(all) }, step: step)) != nil { away.formUnion(all.map(\.path)); return }
            }
            // Not in one piece: perhaps a folder in it is.
            for entry in (try? disk.list(folder)) ?? [] where entry.kind == .folder && goes.contains(folder.adding(entry.name)) { clear(folder.adding(entry.name)) }
        }
        for folder in gone where folder.parent.map({ !goes.contains($0) }) ?? true { clear(folder) }
        for move in leaving where !away.contains(move.path) {
            attempt(move) { try disk.discard(move.path, to: trash, check: { try same([move]) }, step: step) }
        }
        for folder in gone.reversed() where disk.look(folder) != nil {
            step()
            disk.removeFolder(folder)
        }

        // 2. What is there under both, or under a name in other letters. 3. What is missing.
        let staying = moves.filter { $0.then != nil && $0.now != nil }, coming = moves.filter { $0.then != nil && $0.now == nil }
        /// The folders that had to be made. Each can be written to until the end.
        var fresh: [UndoPath] = []
        for batch in Self.batches(staying + coming, size: { $0.then.flatMap { sizes[$0.blob] } ?? 0 }) {
            let contents: [UndoBlob: Data]
            do { contents = try self.contents(of: batch.compactMap { $0.then?.blob }) } catch {
                failed += batch.map { Failure(move: $0, fault: .copy) }
                continue
            }
            for move in batch {
                attempt(move) {
                    guard let then = move.then, let data = contents[then.blob] else { throw UndoFault.copy }
                    guard let now = move.now else {
                        // A folder that could not be looked into may have had it all along.
                        if disk.look(move.path) != nil, (try? disk.state(move.path)) == then { return }
                        fresh += try disk.makeFolders(to: move.path, perms: b.perms)
                        return try disk.create(move.path, then, contents: data, mark: mark, step: step)
                    }
                    let place = move.from ?? move.path
                    if now.kind != .link, then.kind != .link, now.blob == then.blob {
                        if now.perms != then.perms {
                            guard try disk.state(place) == now else { throw UndoFault.changed }
                            step()
                            try disk.permit(place, now: now.perms, then.perms)
                        }
                    } else if now != then {
                        try disk.replace(place, now: now, with: then, contents: data, mark: mark, step: step)
                    }
                    if move.from != nil { try disk.rename(move.path, step: step) }
                }
            }
        }

        // 4. The folders that held none of the files, the letters of the others' names, and their permissions.
        let letters = Dictionary(a.folders.map { ($0.folded, $0) }) { $1 }
        for folder in made {
            if disk.look(folder) != nil {
                // Only the letters the turn changed itself: a folder somebody made since keeps its own.
                if let old = letters[folder.folded], old != folder, now.folders.contains(old) { try? disk.rename(folder, step: step) }
            } else if b.notes.bare.contains(folder) {
                step()
                if let all = try? disk.makeFolders(to: folder, perms: b.perms) { fresh += all }
                if (try? disk.makeFolder(folder, perms: b.perms(folder))) == true { fresh.append(folder) }
            }
        }
        for folder in fresh { perms[folder] = (b.perms(folder) | 0o700, b.perms(folder)) }
        for (folder, perms) in perms.sorted(by: { $0.key > $1.key }) where perms.now != perms.then {
            step()
            try? disk.permit(folder, now: perms.now, perms.then)
        }
        return failed
    }
    /// The folders that have to be written to and are closed to it: they are opened for as long as it takes.
    private func closed(_ moves: [Move], _ gone: [UndoPath], _ made: [UndoPath]) -> [UndoNotes.Perms] {
        guard let disk = try? UndoFolder(top) else { return [] }
        var seen = Set<UndoPath>(), found: [UndoNotes.Perms] = []
        /// False when there is no such folder.
        func look(_ folder: UndoPath) -> Bool {
            if seen.contains(folder) { return true }
            guard let info = disk.look(folder), UndoFolder.kind(info) == .folder else { return false }
            seen.insert(folder)
            if info.st_mode & 0o700 != 0o700, info.st_uid == geteuid() { found.append(.init(path: folder, perms: UInt16(info.st_mode & 0o7777))) }
            return true
        }
        for folder in gone { _ = look(folder) }
        for path in moves.flatMap(\.names) + gone + made { _ = path.folders.reversed().first(where: look) }
        return found.sorted { $0.path < $1.path }
    }
    /// As many at a time as fit in memory.
    private static func batches<Item>(_ items: [Item], size: (Item) -> Int) -> [[Item]] {
        var batches: [[Item]] = [], bytes = 0
        for item in items {
            let next = size(item)
            if batches.isEmpty || batches[batches.count - 1].count >= 1_000 || bytes + next > 32_000_000 { batches.append([]); bytes = 0 }
            batches[batches.count - 1].append(item)
            bytes += next
        }
        return batches
    }
    private static func mark() -> String { UUID().uuidString.prefix(8).lowercased() }

    /// Takes away what an undo that was cut short had not put in its place yet. A file nobody has a copy of, saved by
    /// the person in the very moment of the change, goes to the Trash instead.
    private func clean(_ undone: Undone, _ before: UndoScene) {
        guard !undone.finished, let disk = try? UndoFolder(top) else { return }
        for folder in Set((undone.files + undone.from).map(\.parent)) {
            for path in disk.leftovers(in: folder, mark: undone.mark) {
                if let blob = try? disk.state(path)?.blob, (try? sizes(of: [blob])) != nil { disk.remove(path) } else {
                    try? disk.discard(path, to: tools.trash, check: {}, step: {})
                }
            }
        }
        // Opened for the time being, or made and not closed yet, the deepest first.
        var perms = Dictionary(undone.opened.map { ($0.path, $0.perms) }) { $1 }
        for folder in undone.made { perms[folder] = before.perms(folder) }
        if !undone.gone.isEmpty, let picture = try? scene(undone.picture) { for folder in undone.gone { perms[folder] = picture.perms(folder) } }
        for (folder, then) in perms.sorted(by: { $0.key > $1.key }) where then & 0o700 != 0o700 { try? disk.permit(folder, now: then | 0o700, then) }
    }
    /// An undo that the app's end cut short: what it had done by then is done, the rest stayed, and Redo is there for it.
    private func recover() throws(UndoReason) {
        for turn in try opened().turns {
            guard var undone = turn.undone, !undone.finished else { continue }
            guard let before = try? scene(turn.before) else { continue }
            clean(undone, before)
            guard let picture = try? take(.undo, wanted: Set(undone.files + undone.from)), let now = try? scene(picture) else { continue }
            // Redo is told of all of it, and passes over what is in its place.
            let known = Set(undone.stayed)
            undone.stayed += undone.files.filter { now.files[$0] != before.files[$0] && !known.contains($0) }
            undone.finished = true
            guard let index = try? index(of: turn.id) else { return }
            // In a repository inside it was Review that put files back, which has no Redo and goes on where it stopped.
            update { $0.turns[index].undone = outer == nil ? undone : nil }
        }
        for via in Set(try opened().turns.flatMap { ($0.inner ?? []).map(\.via) }) {
            child(via).assumeIsolated { inner in
                guard fm.fileExists(atPath: inner.place.appendingPathComponent("turns.json").path) else { return }
                _ = try? inner.held { () throws(UndoReason) in try inner.recover() }
            }
        }
    }

    // MARK: A picture

    /// What a picture is for: how long it may take, and what it owes to whom.
    private enum Purpose {
        /// The first one of a folder, or a fresh one as a chat opens. It gives way to everything else.
        case background
        case message, end
        /// Of the folder as it is now, before files are put back.
        case undo
        /// In the middle of a turn (`glance`).
        case glance
    }
    /// What a look at the folder found, before anything of it is kept.
    private struct Look {
        var notes = UndoNotes()
        /// The files that go into the picture, and of them the ones git has yet to read.
        var files = Set<UndoPath>()
        var fresh = Set<UndoPath>()
        var bytes: Int64 = 0
        /// Every folder that was looked into for them.
        var visited: [UndoPath] = []
        /// How many names in folders of nothing but ignored files are worth writing down one by one, and how many files
        /// of the repositories inside are looked at.
        var patience = 5_000, prints = 60_000
        /// And how many of one of them.
        let each: Int

        mutating func note(_ path: UndoPath, _ why: UndoAside.Why?, _ entry: UndoFolder.Entry) {
            notes.apart.append(path)
            if let why { notes.marks.append(.init(path: path, why: why, print: "\(entry.size) \(entry.changed) \(entry.number) \(entry.perms)")) }
        }
        /// A repository of its own, which is not looked into for files.
        mutating func repository(_ path: UndoPath, _ disk: UndoFolder) {
            notes.apart.append(path)
            let most = min(prints, each), (print, whole) = TurnUndo.print(path, disk, most: most, left: &prints)
            notes.marks.append(.init(path: path, why: .repository, print: print, most: whole ? nil : most))
        }
        /// A folder that holds none of the picture's files: its folders and files by name, when they are few.
        mutating func loose(_ path: UndoPath, _ entry: UndoFolder.Entry, _ disk: UndoFolder, below prefix: UndoPath?) -> Bool {
            var todo = [(path, entry.perms)], bare: [(UndoPath, UInt16)] = [], files: [(UndoPath, UndoFolder.Entry)] = [], inner: [UndoPath] = [], repositories: [UndoPath] = []
            while let (folder, perms) = todo.popLast() {
                guard patience > 0, let listed = try? disk.list(folder) else { return false }
                patience -= listed.count + 1
                if listed.contains(where: { UndoPath.git($0.name) }) { repositories.append(folder); continue }
                bare.append((folder, perms))
                for entry in listed where !TurnUndo.ours(entry.name) {
                    let path = folder.adding(entry.name)
                    if entry.kind != .folder { files.append((path, entry)) } else if TurnUndo.heavy.contains(entry.name) { inner.append(path) } else { todo.append((path, entry.perms)) }
                }
            }
            notes.bare += bare.map(\.0)
            notes.folders += bare.filter { $0.1 != UndoState.usualFolder }.map { .init(path: $0.0, perms: $0.1) }
            notes.apart += inner
            for path in repositories { repository(path, disk) }
            for (path, entry) in files { note(path, TurnUndo.secret(path, below: prefix) ? .secret : nil, entry) }
            return true
        }
        /// Once it is sure which files go in: the folders without one, and everything in its order.
        mutating func finish() {
            var folders = Set<UndoPath>()
            for path in files { TurnUndo.climb(path, into: &folders) }
            notes.bare += visited.filter { !folders.contains($0) }
            notes.files.removeAll { !files.contains($0.path) }
            notes.files.sort { $0.path < $1.path }
            notes.folders.sort { $0.path < $1.path }
            notes.bare.sort()
            notes.apart.sort()
            notes.crowded.sort()
            notes.marks.sort { $0.path < $1.path }
        }
    }

    /// Takes a picture of the folder as it is, and gives its id. When nothing has changed it is the last one. `wanted`
    /// are files that go into it also when git ignores them by now.
    private func take(_ purpose: Purpose, wanted: Set<UndoPath> = []) throws(UndoReason) -> String {
        // Before anything is made of it: a folder that is away is neither an empty one nor another one.
        guard there else { throw .away }
        let book = try opened()
        if purpose != .background, let off = book.off { throw off }
        guard tools.free(place.path) >= limits.free else { throw .space }
        let whole = book.whole, limit = switch purpose {
        case .background: limits.first
        case .message: limits.later
        case .end: whole ? limits.later : limits.first
        case .undo: limits.undo
        case .glance: limits.glance
        }
        let deadline = ContinuousClock.now + limit
        do throws(UndoReason) {
            var picture: String
            do throws(UndoReason) {
                picture = try shoot(purpose, wanted, deadline)
                // Nothing has changed in the folder, which says nothing about the store: as a chat opens there is time to look.
                if purpose == .background, picture == book.last, !sound() {
                    erase()
                    _ = try opened()
                    picture = try shoot(purpose, wanted, deadline)
                }
            } catch {
                guard error == .failed else { throw error }
                guard there else { throw .away }
                // A file that went as it was read is enough for git to give up. Once more, unless the store is broken.
                if !sound() {
                    erase()
                    _ = try opened()
                }
                picture = try shoot(purpose, wanted, deadline)
            }
            let head = head(), now = tools.now()
            if self.book?.last != picture || self.book?.head != head || self.book?.whole != true || self.book?.off != nil || now.timeIntervalSince(book.used) > 3_600 {
                update { $0.last = picture; $0.head = head; $0.whole = true; $0.off = nil; $0.used = now }
            }
            return picture
        } catch {
            let reason = error == .late && !whole && limit == limits.first ? UndoReason.slow : error
            if reason.lasts { update { $0.off = reason; $0.last = nil } }
            throw reason
        }
    }

    private func shoot(_ purpose: Purpose, _ wanted: Set<UndoPath>, _ deadline: ContinuousClock.Instant) throws(UndoReason) -> String {
        try settle(deadline)
        // Every file the last picture has, with whether it has changed, and every other one git does not ignore. `git
        // add -A` would do all of it in one, and too much: a project's own .gitignore can ask for `.env`, a repository
        // inside would go in as a link to its commit, and a file whose name changed only in its letters twice.
        let quiet = purpose == .background || purpose == .glance
        let said = try git(["status", "--porcelain=v2", "-z", "--untracked-files=all", "--no-renames", "--ignore-submodules=all"]
                           + (prefix.map { ["--", $0.text] } ?? []), until: deadline, quiet: quiet)
        var known: [UndoPath: Bool] = [:], tracked = Set<UndoPath>(), repositories = Set<UndoPath>()
        for line in said.split(separator: 0) {
            switch line.first {
            case 0x31: // "1 XY sub mH mI mW hH hI path"
                let parts = line.split(separator: 0x20, maxSplits: 8, omittingEmptySubsequences: false)
                guard parts.count == 9, parts[1].count == 2 else { throw .failed }
                let path = UndoPath(parts[8])
                known[path] = parts[1].last != 0x2E
                tracked.insert(path)
            case 0x3F: // "? path", with a slash at its end for a repository
                let path = line.dropFirst(2)
                if path.last == 0x2F { repositories.insert(UndoPath(path.dropLast())) } else { known[UndoPath(path), default: true] = true }
            default: throw .failed
            }
        }
        for path in wanted where known[path] == nil && path.sound { known[path] = true }
        guard known.count <= limits.files else { throw .files(limits.files) }
        var look = try walk(known, tracked, repositories, deadline)
        guard look.bytes <= limits.bytes else { throw .bytes(limits.bytes) }

        // A file that was copied and that git is told to ignore by now is copied no more, from the next message on.
        if !wanted.isEmpty || look.fresh.union(tracked.subtracting(look.files)).contains(where: { $0.name == Self.rules }) { reconsider = true }
        if reconsider, purpose == .message || purpose == .background {
            let ignored = Set(try git(["ls-files", "-i", "-c", "-z", "--exclude-standard"], until: deadline, quiet: quiet).split(separator: 0).map(UndoPath.init))
            if !ignored.isEmpty {
                look.notes.apart += look.files.intersection(ignored)
                look.files.subtract(ignored)
                look.fresh.subtract(ignored)
            }
            reconsider = false
        }

        // What is not there under that very name goes, and what is new or has changed comes.
        let gone = tracked.subtracting(look.files), come = look.fresh
        if !gone.isEmpty { _ = try git(["update-index", "--force-remove", "-z", "--stdin"], input: Self.lines(gone), until: deadline, quiet: quiet) }
        if !come.isEmpty {
            // Many at once go into one file, ten times as fast as one for each. And except where a message waits, they
            // are to be on the disk itself, not on their way there: an undo stands on them.
            let how = (come.count > 200 ? ["-c", "core.bigFileThreshold=1"] : []) + (purpose == .message ? [] : Self.firmly)
            let answer = try run(how + ["update-index", "--add", "--remove", "--replace", "-z", "--stdin"], input: Self.lines(come), until: deadline, quiet: quiet)
            // git leaves out a name that it does not take, and says so. Then it is one of the things that are not copied.
            if !answer.errors.isEmpty {
                let kept = Set(try git(["ls-files", "-z"], until: deadline, quiet: quiet).split(separator: 0).map(UndoPath.init))
                look.notes.apart += look.files.subtracting(kept)
                look.files.formIntersection(kept)
            }
            // All of a first picture is needed.
            if book?.whole == true { copied += look.bytes }
        }
        try portray(&look, purpose, deadline)
        look.finish()
        seen = (look.visited + look.notes.bare, look.files.union(look.notes.marks.map(\.path)), gone)
        if gone.isEmpty, come.isEmpty, look.notes == lastNotes, let last = book?.last { return last }

        let firmly = purpose == .message ? [] : Self.firmly
        let tree = try id(try git(firmly + ["write-tree"] + borrows, until: deadline, quiet: quiet))
        let coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? coder.encode(look.notes) else { throw .failed }
        let notes = try id(try git(firmly + ["hash-object", "-w", "--no-filters", "--stdin"], input: Array(data), until: deadline, quiet: quiet))
        let picture = try id(try git(firmly + ["mktree"], input: Array("040000 tree \(tree)\tfiles\n100644 blob \(notes)\tnotes\n".utf8), until: deadline, quiet: quiet))
        // A name for it, without which git would take it away as something nobody needs.
        guard write(Array((picture + "\n").utf8), to: store.appendingPathComponent("refs/pictures/" + picture)) else { throw .failed }
        lastNotes = look.notes
        if outer == nil, !lightens, spent > limits.spare {
            lightens = true
            schedule { $0.lighten() }
        }
        return picture
    }
    private var spent: Int64 { inner.values.reduce(copied) { sum, store in sum + store.assumeIsolated { $0.spent } } }
    /// What the person's own repository has is not in the store, and no reason not to take a picture.
    private var borrows: [String] { lender == nil ? [] : ["--missing-ok"] }

    /// A picture of every repository inside, each by its own store. One that is as it was when it was last looked at keeps the picture it
    /// had, so that nothing is started for it. A repository without one is only known to have changed, or not (`print`).
    private func portray(_ look: inout Look, _ purpose: Purpose, _ deadline: ContinuousClock.Instant) throws(UndoReason) {
        portrayed = []
        guard depth < limits.depth, look.notes.marks.contains(where: { $0.why == .repository }) else { return }
        let before = Dictionary(((lastNotes ?? book?.last.flatMap { notes(of: $0) })?.marks ?? []).map { ($0.path, $0) }) { $1 }
        // One that has pictures already keeps its place when others come.
        let places = look.notes.marks.indices.filter { look.notes.marks[$0].why == .repository }.sorted {
            let (a, b) = (look.notes.marks[$0].path, look.notes.marks[$1].path), (old, other) = (before[a]?.picture != nil, before[b]?.picture != nil)
            return old == other ? a < b : old
        }
        for (count, index) in places.enumerated() {
            let mark = look.notes.marks[index]
            if let last = before[mark.path], last.picture != nil, last.print == mark.print, last.most == mark.most, mark.most == nil || purpose == .undo {
                (look.notes.marks[index].picture, look.notes.marks[index].head) = (last.picture, last.head)
                continue
            }
            // What an undo puts back is not in there.
            guard purpose != .undo, count < limits.repositories else { continue }
            switch child(mark.path).assumeIsolated({ $0.portrait(purpose, deadline) }) {
            case .success(let own):
                (look.notes.marks[index].picture, look.notes.marks[index].head) = (own.picture, own.head)
                portrayed.insert(mark.path)
            case .failure(let reason): if purpose == .glance, reason == .late { throw reason }
            }
        }
    }
    private struct Portrait: Sendable {
        var picture: String
        var head: UndoHead?
    }
    /// For the store around it: this repository as it is now.
    private func portrait(_ purpose: Purpose, _ deadline: ContinuousClock.Instant) -> Result<Portrait, UndoReason> {
        glancing = purpose == .glance
        defer { glancing = false }
        do throws(UndoReason) {
            return .success(try held { () throws(UndoReason) in
                guard purpose == .glance else { return Portrait(picture: try take(purpose), head: head()) }
                if let off = try opened().off { throw off }
                let picture = try shoot(.glance, [], deadline), head = head()
                if book?.last != picture || book?.head != head || book?.whole != true { update { $0.last = picture; $0.head = head; $0.whole = true } }
                return Portrait(picture: picture, head: head)
            })
        } catch {
            if purpose == .glance { lastNotes = nil }
            return .failure(error)
        }
    }
    private func child(_ path: UndoPath) -> TurnUndo {
        if let known = inner[path] { return known }
        try? fm.createDirectory(at: place.appendingPathComponent("inner"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let made = TurnUndo(folder: Self.real(top + "/" + path.text), place: place.appendingPathComponent("inner/" + UndoKeeper.name(path.text)), limits: limits, tools: tools, inside: self)
        inner[path] = made
        return made
    }
    private func notes(of picture: String) -> UndoNotes? {
        let said = run(["cat-file", "blob", picture + ":notes"], until: .now + limits.undo)
        return said.done ? try? JSONDecoder().decode(UndoNotes.self, from: Data(said.output)) : nil
    }

    /// For the store around it: what lies between two pictures of this repository. `keep`: a turn is over, and Review may ask for it.
    private func between(_ turn: UndoTurn, keep: Bool, went: UndoMoment?, most: Int?) -> UndoTurn? {
        try? held { () throws(UndoReason) in
            _ = try opened()
            var turn = turn
            let before = try scene(turn.before), after = try scene(turn.after)
            if let went {
                let prior = try self.prior(from: before, to: after, went)
                turn.prior = prior.isEmpty ? nil : prior
            }
            if keep { takeOver(before, after) }
            try sum(&turn, before, after, most: most, inner: keep ? .keep(went) : .look)
            if keep {
                update { book in
                    book.turns.removeAll { $0.id == turn.id }
                    book.turns.append(turn)
                }
            }
            return turn
        }
    }

    // MARK: What a repository inside lends

    /// Before the first picture: the person's own list of files, as far as each is on the disk as git has it. A file whose size is
    /// another than that of its contents there went through a filter or got other line ends, as one of Git LFS did: it is
    /// copied as it is, and so is one of which git was told not to look, or that is in a conflict.
    private func borrow(_ deadline: ContinuousClock.Instant) {
        guard let lender else { return }
        let lists = lender.lists()
        guard !lists.isEmpty else { return }
        for (name, data) in lists { guard write(Array(data), to: store.appendingPathComponent(name)) else { return unlist() } }
        // A list may have folders in place of files that aren't on the disk. To name those files git would write down the folders again,
        // and take them for its own where they are lent.
        let sparse = lists[0].data.range(of: Data("sdir".utf8)) != nil
        let listed = run(["ls-files", "-v", "-s"] + (sparse ? ["--sparse"] : []) + ["-z"], until: deadline, quiet: true)
        guard listed.done, let disk = try? UndoFolder(top) else { return unlist() }
        var files: [(path: UndoPath, blob: UndoBlob, mode: String)] = [], other = Set<UndoPath>()
        for line in listed.output.split(separator: 0) {
            // "H 100644 <digest> 0\t<path>"
            guard let tab = line.firstIndex(of: 0x09) else { return unlist() }
            let parts = line[..<tab].split(separator: 0x20), path = UndoPath(line[(tab + 1)...])
            guard parts.count == 4 else { return unlist() }
            let mode = String(decoding: parts[1], as: UTF8.self)
            if parts[0].elementsEqual("H".utf8), parts[3].elementsEqual("0".utf8), ["100644", "100755", "120000"].contains(mode), let blob = UndoBlob(parts[2]) {
                files.append((path, blob, mode))
            } else { other.insert(path) }
        }
        let sizes = stored(Set(files.map(\.blob)), lent: true, until: deadline)
        for (path, blob, _) in files where !other.contains(path) {
            if let size = sizes[blob], let info = disk.look(path), info.st_size == size { continue }
            other.insert(path)
        }
        var made = true
        if sparse {
            // Such a list is written anew, without the folders. Its files are all read once then.
            unlist()
            var rows: [UInt8] = []
            for (path, blob, mode) in files where !other.contains(path) {
                rows += Array("\(mode) \(blob.hex) 0\t".utf8)
                rows += path.bytes
                rows.append(0)
            }
            made = run(["update-index", "-z", "--index-info"], top: nil, input: rows, until: deadline, quiet: true).done
        } else if !other.isEmpty { made = run(["update-index", "--force-remove", "-z", "--stdin"], top: nil, input: Self.lines(other), until: deadline, quiet: true).done }
        // The list says of folders that git has them already, which is true there and not here.
        guard made, run(["write-tree", "--missing-ok", "--ignore-cache-tree"], until: deadline, quiet: true).done else { return unlist() }
        unlist(shared: true)
    }
    private func unlist(shared: Bool = false) {
        for name in (try? fm.contentsOfDirectory(atPath: store.path)) ?? [] where name == "index" && !shared || name.hasPrefix("sharedindex.") { unlink(store.appendingPathComponent(name).path) }
    }
    /// Of these contents the ones that are in the store, or also those that are lent, with their sizes.
    private func stored(_ blobs: Set<UndoBlob>, lent: Bool, until deadline: ContinuousClock.Instant) -> [UndoBlob: Int64] {
        guard !blobs.isEmpty else { return [:] }
        var sizes: [UndoBlob: Int64] = [:]
        for line in run(["cat-file", "--batch-check"], input: Array(blobs.map { $0.hex + "\n" }.joined().utf8), until: deadline, lent: lent).output.split(separator: 0x0A) {
            let parts = line.split(separator: 0x20)
            if parts.count == 3, let blob = UndoBlob(parts[0]), let size = Int64(String(decoding: parts[2], as: UTF8.self)) { sizes[blob] = size }
        }
        return sizes
    }
    /// What the files that a turn changed held before it and after it, taken into the store: the person's repository may clean up any day.
    private func takeOver(_ before: UndoScene, _ after: UndoScene) {
        guard lender != nil, let folds = try? folds() else { return }
        let deadline = ContinuousClock.now + limits.undo
        let states = Set(changes(from: after, to: before, folds: folds).moves.flatMap { [$0.then, $0.now].compactMap { $0?.blob } })
        let missing = states.subtracting(stored(states, lent: false, until: deadline).keys)
        var left = limits.pack, wanted: [UndoBlob] = []
        for (blob, size) in stored(missing, lent: true, until: deadline) where size <= limits.file && size <= left { wanted.append(blob); left -= size }
        guard !wanted.isEmpty else { return }
        // One command that reads there and writes to its output, and one that writes here.
        let pack = run(["pack-objects", "--stdout", "-q", "--window=0"], input: Array(wanted.map { $0.hex + "\n" }.joined().utf8), until: deadline, lent: true)
        if pack.done { _ = run(["unpack-objects", "-q"], input: pack.output, until: deadline) }
    }

    private static let firmly = ["-c", "core.fsync=loose-object,pack,pack-metadata", "-c", "core.fsyncMethod=batch"]
    private static let rules = Array(".gitignore".utf8)

    /// Looks at every folder that holds files of the picture, for what git does not say: whether a file is there under
    /// that very name, its permission bits, and what else is there.
    private func walk(_ known: [UndoPath: Bool], _ tracked: Set<UndoPath>, _ repositories: Set<UndoPath>, _ deadline: ContinuousClock.Instant) throws(UndoReason) -> Look {
        guard let disk = try? UndoFolder(top) else { throw .failed }
        var look = Look(each: limits.repository), folders = Set<UndoPath>()
        for path in known.keys { Self.climb(path, into: &folders) }
        for path in repositories { Self.climb(path, into: &folders) }
        var stack: [UndoPath?] = [prefix]
        while let folder = stack.popLast() {
            guard ContinuousClock.now < deadline, !(glancing && pressed) else { throw .late }
            guard let listed = try? disk.list(folder) else {
                // It can't be looked into, or went this moment. Whatever it holds is not known to be missing.
                guard let folder else { throw .failed }
                look.notes.apart.append(folder)
                look.notes.bare.append(folder)
                continue
            }
            if let folder { look.visited.append(folder) }
            var apart: [(UndoPath, UndoAside.Why?, UndoFolder.Entry)] = []
            for entry in listed where !Self.ours(entry.name) && !UndoPath.git(entry.name) {
                let path = folder?.adding(entry.name) ?? UndoPath(entry.name)
                switch entry.kind {
                case .folder:
                    if folders.contains(path), !repositories.contains(path) {
                        if entry.perms != UndoState.usualFolder { look.notes.folders.append(.init(path: path, perms: entry.perms)) }
                        stack.append(path)
                    } else if repositories.contains(path) || disk.look(path.adding(".git".utf8)) != nil {
                        look.repository(path, disk)
                    } else if Self.heavy.contains(entry.name) || !look.loose(path, entry, disk, below: prefix) {
                        look.notes.apart.append(path)
                    }
                case .file, .link:
                    if Self.secret(path, below: prefix) { apart.append((path, .secret, entry)); continue }
                    guard let changed = known[path] else { apart.append((path, nil, entry)); continue }
                    if entry.kind == .file {
                        if entry.size > limits.file { apart.append((path, .large, entry)); continue }
                        if changed || entry.perms & 0o400 == 0 {
                            let open = (try? disk.at(path) { folder, name in faccessat(folder, name, R_OK, AT_EACCESS) == 0 }) ?? false
                            if !open || entry.away { apart.append((path, .closed, entry)); continue }
                        }
                        if entry.perms != 0o644, entry.perms != 0o755 { look.notes.files.append(.init(path: path, perms: entry.perms)) }
                    }
                    look.files.insert(path)
                    if changed || !tracked.contains(path) { look.fresh.insert(path); look.bytes += entry.size }
                case .other:
                    apart.append((path, nil, entry))
                }
            }
            if apart.count > 5_000 {
                look.notes.crowded.append(folder ?? UndoNotes.top)
                apart.removeAll { $0.1 == nil }
            }
            for (path, why, entry) in apart { look.note(path, why, entry) }
        }
        return look
    }
    /// What Finder writes to know how to show a folder, and an undo's files for the time being: neither is anyone's work.
    private static func ours(_ name: [UInt8]) -> Bool { name == UndoFolder.finder || name.starts(with: ours) }
    private static let ours = Array(UndoFolder.temporary("").utf8.dropLast())

    /// Adds every folder on the way to a path.
    static func climb(_ path: UndoPath, into folders: inout Set<UndoPath>) {
        var end = path.bytes.count
        while let slash = path.bytes[..<end].lastIndex(of: 0x2F) {
            guard folders.insert(UndoPath(path.bytes[..<slash])).inserted else { return }
            end = slash
        }
    }

    /// Whether a repository inside the project has changed, by its files' sizes and times and the length of its own log.
    /// git is not asked: it would run what that repository's settings name.
    private static func print(_ path: UndoPath, _ disk: UndoFolder, most: Int, left all: inout Int) -> (String, whole: Bool) {
        var digest = SHA256(), todo = [path], whole = true, left = most
        while let folder = todo.popLast() {
            guard left > 0, let listed = try? disk.list(folder) else { whole = false; continue }
            left -= listed.count + 1
            for entry in listed.sorted(by: { $0.name.lexicographicallyPrecedes($1.name) }) where !ours(entry.name) {
                let path = folder.adding(entry.name)
                if UndoPath.git(entry.name) {
                    for name in ["HEAD", "logs/HEAD"] {
                        guard let info = disk.look(folder.adding(entry.name + [0x2F] + name.utf8)) else { continue }
                        digest.update(data: Data("\(name) \(info.st_size) \(info.st_mtimespec.tv_sec) \(info.st_mtimespec.tv_nsec)\n".utf8))
                    }
                } else if entry.kind == .folder {
                    digest.update(data: Data(path.bytes + [0]))
                    if !heavy.contains(entry.name) { todo.append(path) }
                } else {
                    digest.update(data: Data(path.bytes + "\u{0}\(entry.kind) \(entry.size) \(entry.changed) \(entry.perms)\n".utf8))
                }
            }
        }
        all -= most - max(0, left)
        return (digest.finalize().prefix(12).map { String(format: "%02x", $0) }.joined(), whole)
    }

    // MARK: What is never copied

    /// Whether a name on a file's path, from the project's folder on, says that it holds a secret. The project's own rules
    /// can't change this. It is the app's one list: what never goes into a picture never goes into a benchmark task either.
    ///
    /// Two of the names are loose, and packages have code under them, such as gRPC's `call-credentials.js`: below a
    /// package folder a file of code is none for such a name. An `.env`, a key or a certificate is one anywhere.
    static func secret(_ path: UndoPath, below prefix: UndoPath? = nil) -> Bool {
        let own = prefix.map { path.below($0) ? UndoPath(path.bytes.dropFirst($0.bytes.count + 1)) : path } ?? path
        let parts = own.parts
        return parts.indices.contains { index in
            // Nothing in the list is without one of these letters.
            guard parts[index].contains(where: { $0 == 0x2E || $0 == 0x5F || $0 | 0x20 == 0x63 }) else { return false }
            let name = String(decoding: parts[index], as: UTF8.self).lowercased()
            if named(name) { return true }
            guard loose(name) else { return false }
            return !(parts[..<index].contains { packages.contains(String(decoding: $0, as: UTF8.self)) } && code(parts[parts.count - 1]))
        }
    }
    /// The names that are a secret wherever they stand, and the ones that only sound like it. In small letters.
    static func named(_ name: String) -> Bool {
        name == ".env" || name.hasPrefix(".env.") && name != ".env.example" || name == ".npmrc" || name == ".netrc"
            || name.hasSuffix(".pem") || name.hasSuffix(".key") || name.hasSuffix(".p12")
    }
    static func loose(_ name: String) -> Bool { name.hasPrefix("id_") || name.contains("credentials") }
    /// The folders that a package manager fills with other people's code.
    static let packages: Set<String> = ["node_modules", "bower_components", "site-packages", "vendor", "Pods", "Carthage", ".build", "deps"]
    private static let codes: Set<String> = ["js", "mjs", "cjs", "jsx", "ts", "mts", "cts", "tsx", "py", "pyi", "rb", "php", "go", "rs", "swift", "java", "kt",
                                             "c", "h", "cc", "cpp", "hpp", "m", "mm", "cs", "ex", "exs"]
    private static func code(_ name: ArraySlice<UInt8>) -> Bool {
        guard let dot = name.lastIndex(of: 0x2E) else { return false }
        return codes.contains(String(decoding: name[(dot + 1)...], as: UTF8.self).lowercased())
    }
    /// Folders that tools fill: left out of a folder without git, where nothing says what to ignore, and never looked
    /// through for names.
    static let made = ["node_modules", ".venv", "DerivedData", "target", ".build", "dist", "build"]
    private static let heavy = Set(made.map { Array($0.utf8) })

    // MARK: What a turn changed

    /// What is asked of the repositories inside, as the files of a turn are gone through: nothing, what changed there, or that with a place
    /// for the turn in their own stores. `keep` has the moment at which the message went, where the first picture is an older one.
    private enum Inner {
        case no, look
        case keep(UndoMoment?)
    }
    /// The files a turn changed with their counts, and what it changed that is never undone.
    private func sum(_ turn: inout UndoTurn, _ before: UndoScene, _ after: UndoScene, most: Int? = nil, inner asked: Inner = .no) throws(UndoReason) {
        var moves = changes(from: after, to: before, folds: try folds()).moves
        if let prior = turn.prior.map(Set.init) { moves.removeAll { prior.contains($0.path) } }
        turn.count = moves.count
        let counts = moves.isEmpty ? [:] : (try? counts(turn.before, turn.after)) ?? [:], named = turn
        let files = moves.map { Self.file($0, named, counts) }
        turn.files = Array(files.prefix(most ?? limits.shown))
        (turn.added, turn.removed) = (files.reduce(0) { $0 + ($1.added ?? 0) }, files.reduce(0) { $0 + ($1.removed ?? 0) })
        let old = Dictionary(before.notes.marks.map { ($0.path, $0) }) { $1 }, new = Dictionary(after.notes.marks.map { ($0.path, $0) }) { $1 }
        var aside: [UndoAside] = [], unread: [String] = [], inner: [UndoInner] = [], passed: [String] = []
        for path in Set(old.keys).union(new.keys).sorted() {
            guard let mark = new[path] ?? old[path] else { continue }
            if let a = old[path], let b = new[path], let was = a.picture, let now = b.picture {
                // A commit alone, or what git ignores there, changes no file.
                guard was != now else { continue }
                guard let part = share(of: turn, path, a, b, asked, most: most) else { aside.append(UndoAside(shown: named.shown(path), why: .repository)); continue }
                let name = named.shown(path)
                if part.count > 0 {
                    inner.append(UndoInner(path: path, shown: name, via: path, files: part.files.map { Self.inside(path, $0, named) }, count: part.count, added: part.added ?? 0, removed: part.removed ?? 0))
                }
                for one in part.inner ?? [] {
                    inner.append(UndoInner(path: one.path.inside(path), shown: name + "/" + one.shown, via: path, files: one.files.map { Self.inside(path, $0, named) }, count: one.count, added: one.added, removed: one.removed))
                }
                if part.count > 0 || !part.aside.isEmpty { aside.append(UndoAside(shown: name, why: .repository)) }
                aside += part.aside.map { UndoAside(shown: name + "/" + $0.shown, why: $0.why, kind: $0.kind) }
                unread += (part.unread ?? []).map { name + "/" + $0 }
                passed += (part.ignored ?? []).map { name + "/" + $0 }
                continue
            }
            // Gone through to another point than before, it can't be compared; to the same one, what is behind that is not known.
            let far = old[path]?.most, near = new[path]?.most
            if old[path] != nil, new[path] != nil, far != near || old[path] == new[path] {
                if far != nil || near != nil { unread.append(named.shown(path)) }
            } else {
                var one = UndoAside(shown: named.shown(path), why: mark.why)
                // It may have been copied until it was too large for that.
                if one.file { one.kind = new[path] == nil && after.files[path] == nil ? .deleted : old[path] == nil && before.files[path] == nil ? .new : .changed }
                aside.append(one)
            }
        }
        (turn.aside, turn.unread) = (aside, unread.isEmpty ? nil : unread)
        if case .no = asked {} else { turn.inner = inner.isEmpty ? nil : inner }
        let ignored = Set(after.notes.apart).subtracting(before.notes.apart).filter { new[$0] == nil }.sorted().prefix(20).map(named.shown) + passed
        turn.ignored = ignored.isEmpty ? nil : Array(ignored)
    }
    /// A turn's part in a repository inside, from that one's store. Nil when it is not asked for, or not known.
    private func share(of turn: UndoTurn, _ path: UndoPath, _ a: UndoNotes.Mark, _ b: UndoNotes.Mark, _ asked: Inner, most: Int?) -> UndoTurn? {
        guard let was = a.picture, let now = b.picture else { return nil }
        let keep: Bool, went: UndoMoment?
        switch asked {
        case .no: return nil
        case .look: (keep, went) = (false, nil)
        case .keep(let moment): (keep, went) = (true, moment)
        }
        var part = Self.unknown(turn, .gone)
        (part.missing, part.said, part.outside, part.unheard, part.later, part.undone, part.others) = (nil, nil, nil, nil, nil, nil, [])
        (part.before, part.after, part.prefix, part.headBefore, part.headAfter) = (was, now, nil, a.head, b.head)
        return child(path).assumeIsolated { [part] in $0.between(part, keep: keep, went: went, most: most) }
    }

    /// The lines added and removed in each file between two pictures. Files that are not text have none.
    private func counts(_ a: String, _ b: String) throws(UndoReason) -> [UndoPath: (Int?, Int?)] {
        let text = try git(["diff-tree", "-r", "--no-renames", "--no-ext-diff", "--no-textconv", "--numstat", "-z", a + ":files", b + ":files"],
                           until: .now + limits.undo)
        var counts: [UndoPath: (Int?, Int?)] = [:]
        for line in text.split(separator: 0) {
            let parts = line.split(separator: 0x09, maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            counts[UndoPath(parts[2])] = (Int(String(decoding: parts[0], as: UTF8.self)), Int(String(decoding: parts[1], as: UTF8.self)))
        }
        return counts
    }

    /// The paths of the pictures that a path the harness names stands for: the file itself first, then what it points at
    /// if it is a link. None for one outside.
    private func local(_ said: String) -> [UndoPath] {
        let whole = said.hasPrefix("/") ? said : folder + "/" + said
        let parent = (whole as NSString).deletingLastPathComponent, name = (whole as NSString).lastPathComponent, base = Array(top.utf8) + [0x2F]
        var paths: [UndoPath] = []
        for path in [Self.real(parent) + "/" + name, Self.real(whole)] {
            let bytes = Array(path.utf8)
            guard bytes.starts(with: base) else { continue }
            let path = UndoPath(bytes.dropFirst(base.count))
            if path.sound, !paths.contains(path) { paths.append(path) }
        }
        return paths
    }
    /// A path with the links on it followed, as far as it is there.
    static func real(_ path: String) -> String {
        if let found = realpath(path, nil) {
            defer { free(found) }
            return String(cString: found)
        }
        let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
        guard !name.isEmpty, parent != path, name != ".." else { return path }
        let base = real(parent)
        return name == "." ? base : (base == "/" ? "" : base) + "/" + name
    }

    // MARK: The project's repository, which is only read

    /// The top folder of the pictures' paths, and the project below it when it is a folder inside a repository: the rules
    /// of the folders above it count too.
    private var top: String { book?.top ?? folder }
    /// The project's folder is where it was.
    private var there: Bool {
        var folderThere: ObjCBool = false
        return fm.fileExists(atPath: folder, isDirectory: &folderThere) && folderThere.boolValue
    }
    private var prefix: UndoPath? { book?.prefix }
    /// The repository's own folder.
    private var data: URL?
    /// The person's own list of what git ignores everywhere.
    private var excludes: (path: String, found: ContinuousClock.Instant)?

    /// Finds out where the pictures begin and writes down what git leaves out, before each one. When the top has moved,
    /// as with a repository made around the project, the old pictures say nothing any more.
    private func settle(_ deadline: ContinuousClock.Instant) throws(UndoReason) {
        var (top, prefix) = (folder, UndoPath?.none), data: URL?
        if let found = Git.place(for: folder) {
            let outer = Self.real(found.top.path)
            // A repository inside whose own data is away is a plain folder.
            if outer == folder { data = found.data } else if self.outer == nil, !Self.around(Self.real(tools.home), outer), folder.hasPrefix(outer + "/") {
                // A folder that the repository around it ignores is no part of it.
                let inner = UndoPath(folder.utf8.dropFirst(outer.utf8.count + 1))
                if strangers[outer] == nil {
                    try exclude(found.data)
                    strangers[outer] = run(["check-ignore", "-q", "--no-index", "--", inner.text + "/"], top: outer, until: deadline).status == 0
                }
                if strangers[outer] == false { (top, prefix, data) = (outer, inner, found.data) }
            }
        }
        if book?.top != top || book?.prefix != prefix {
            guard there else { throw .away }
            if book?.whole == true || book?.turns.isEmpty == false { erase() }
            _ = try opened()
            update { $0.top = top; $0.prefix = prefix }
        }
        if self.data != data || excludes.map({ ContinuousClock.now - $0.found > .seconds(60) }) ?? true { excludes = (personal(data, deadline), .now) }
        self.data = data
        try exclude(data)
        guard self.outer != nil else { return }
        lender = data.flatMap { UndoLender($0, common: Self.common($0)) }
        if !lent, book?.whole != true { borrow(deadline) }
        lent = true
    }
    /// The project's own list, beside its .gitignore files; in a folder without git what tools fill.
    private func exclude(_ data: URL?) throws(UndoReason) {
        var rules = Self.made.map { $0 + "/\n" }.joined()
        if let data {
            let own = try? Data(contentsOf: Self.common(data).appendingPathComponent("info/exclude"))
            rules = own.map { $0.count < 1 << 20 ? String(decoding: $0, as: UTF8.self) + "\n" : "" } ?? ""
        }
        let file = store.appendingPathComponent("info/exclude")
        if (try? Data(contentsOf: file)) == Data(rules.utf8) { return }
        guard write(Array(rules.utf8), to: file) else { throw .failed }
        reconsider = true
    }
    private func personal(_ data: URL?, _ deadline: ContinuousClock.Instant) -> String {
        var environment = ["HOME": tools.home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GIT_TERMINAL_PROMPT": "0"]
        let folder = tools.settings.flatMap { $0.hasPrefix("/") ? $0 : nil }
        environment["XDG_CONFIG_HOME"] = folder
        // Asked of the project's repository, whose settings may name another. Reading a setting runs nothing.
        let said = tool.map {
            UndoProcess.run($0, (data.map { ["--git-dir=" + $0.path] } ?? []) + ["config", "--includes", "--path", "--get", "core.excludesFile"],
                            environment: environment, directory: "/", deadline: deadline)
        }
        let line = said?.output.split(separator: 0x0A).first.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return line.hasPrefix("/") ? line : (folder ?? tools.home + "/.config") + "/git/ignore"
    }

    /// Whether `folder` is `home` or a folder around it.
    static func around(_ home: String, _ folder: String) -> Bool { folder == "/" || home == folder || home.hasPrefix(folder + "/") }

    /// What linked worktrees share: the repository's own folder.
    private static func common(_ data: URL) -> URL {
        guard let text = try? String(contentsOf: data.appendingPathComponent("commondir"), encoding: .utf8) else { return data }
        let name = text.trimmingCharacters(in: .newlines)
        return name.isEmpty ? data : URL(fileURLWithPath: name, relativeTo: data).standardizedFileURL
    }

    /// The branch and the commit the project's repository is on, read from its files.
    private func head() -> UndoHead? {
        guard let data, let text = Self.line(data.appendingPathComponent("HEAD")) else { return nil }
        guard text.hasPrefix("ref:") else { return UndoHead(commit: text) }
        let ref = text.dropFirst(4).trimmingCharacters(in: .whitespaces)
        // A repository that keeps its branches in a table only git reads.
        if ref == "refs/heads/.invalid" {
            let branch = theirs(data, ["symbolic-ref", "-q", "HEAD"]), commit = theirs(data, ["rev-parse", "-q", "--verify", "HEAD"])
            func line(_ answer: UndoProcess.Answer) -> String? { answer.done ? String(decoding: answer.output, as: UTF8.self).trimmingCharacters(in: .newlines) : nil }
            return UndoHead(branch: line(branch), commit: line(commit))
        }
        let common = Self.common(data)
        if let commit = Self.line(common.appendingPathComponent(ref)) { return UndoHead(branch: ref, commit: commit) }
        let packed = (try? String(contentsOf: common.appendingPathComponent("packed-refs"), encoding: .utf8)) ?? ""
        let line = packed.split(separator: "\n").first { $0.hasSuffix(" " + ref) && !$0.hasPrefix("#") && !$0.hasPrefix("^") }
        return UndoHead(branch: ref, commit: line.map { String($0.prefix { $0 != " " }) })
    }
    private static func line(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    /// git asked about the project's own repository, by questions that only read and run none of its programs.
    private func theirs(_ data: URL, _ arguments: [String]) -> UndoProcess.Answer {
        guard let tool else { return UndoProcess.Answer() }
        return UndoProcess.run(tool, ["--git-dir=" + data.path, "--no-optional-locks"] + BenchSandbox.gitSettings + arguments, environment: environment, directory: "/",
                               deadline: .now + limits.later)
    }
    /// Whether the project is still where the turn left it: on the same branch, the same commit, or a commit that came
    /// after that one. On another branch, a file that is not there says nothing about the turn.
    private func here(_ after: UndoHead?) -> Bool {
        guard let after, let old = after.commit, let now = head(), let new = now.commit, old != new, after.branch != now.branch || now.branch == nil, let data else { return true }
        return theirs(data, ["merge-base", "--is-ancestor", old, new]).status == 0
    }

    // MARK: git, on the store

    private var store: URL { place.appendingPathComponent("store.git") }
    private var environment: [String: String] {
        BenchSandbox.gitEnvironment().merging(["GIT_NO_LAZY_FETCH": "1", "GIT_LITERAL_PATHSPECS": "1", "HOME": place.path]) { $1 }
    }
    /// `lent`: what the person's own repository holds is read as well, where there is one here. Never for a command that writes
    /// (`UndoLender`).
    private func run(_ arguments: [String], top: String? = nil, input: [UInt8] = [], until deadline: ContinuousClock.Instant, quiet: Bool = false,
                     lent: Bool? = nil, stop: () -> Bool = { false }) -> UndoProcess.Answer {
        guard let tool else { return UndoProcess.Answer() }
        var environment = environment
        if let lender, lent ?? (arguments.first.map(Self.reads.contains) == true) { environment["GIT_ALTERNATE_OBJECT_DIRECTORIES"] = lender.variable }
        // What looks at the copies alone does it beside them: it is not to fail, and the copies not to seem broken, because
        // the project's folder is away.
        let top = top ?? (arguments.first.map(Self.within.contains) == true ? place.path : self.top)
        // What is said here outranks every setting, also one that something wrote into the store's own.
        return UndoProcess.run(tool, ["--git-dir=" + store.path, "--work-tree=" + top] + BenchSandbox.gitSettings
                               + ["-c", "core.bare=false", "-c", "core.excludesFile=" + (excludes?.path ?? "/dev/null"), "-c", "core.ignoreCase=false",
                                  "-c", "core.precomposeUnicode=false", "-c", "core.autocrlf=false", "-c", "core.quotePath=false", "-c", "core.splitIndex=false"] + arguments,
                               environment: environment, directory: top, input: input, deadline: deadline, quiet: quiet, holding: lock,
                               stop: { stop() || glancing && pressed })
    }
    private static let within: Set = ["cat-file", "ls-tree", "diff-tree", "write-tree", "prune", "gc", "pack-objects", "unpack-objects"]
    private static let reads: Set = ["cat-file", "ls-tree", "diff-tree"]
    private func run(_ arguments: [String], input: [UInt8], until deadline: ContinuousClock.Instant, quiet: Bool) throws(UndoReason) -> UndoProcess.Answer {
        let answer = run(arguments, top: nil, input: input, until: deadline, quiet: quiet)
        guard answer.end == .exited else { throw .late }
        guard answer.status == 0 else { throw .failed }
        return answer
    }
    private func git(_ arguments: [String], input: [UInt8] = [], until deadline: ContinuousClock.Instant, quiet: Bool = false) throws(UndoReason) -> [UInt8] {
        try run(arguments, input: input, until: deadline, quiet: quiet).output
    }
    private func id(_ output: [UInt8]) throws(UndoReason) -> String {
        guard let line = output.split(separator: 0x0A).first, UndoBlob(line) != nil else { throw .failed }
        return String(decoding: line, as: UTF8.self)
    }
    private static func lines(_ paths: Set<UndoPath>) -> [UInt8] {
        var bytes: [UInt8] = []
        for path in paths.sorted() { bytes += path.bytes; bytes.append(0) }
        return bytes
    }

    /// Reads a picture back.
    private func scene(_ id: String) throws(UndoReason) -> UndoScene {
        let deadline = ContinuousClock.now + limits.undo
        do throws(UndoReason) {
            guard let notes = try? JSONDecoder().decode(UndoNotes.self, from: Data(try git(["cat-file", "blob", id + ":notes"], until: deadline))) else { throw .gone }
            var files: [UndoPath: UndoState] = [:]
            for line in try git(["ls-tree", "-r", "-z", "--full-tree", id + ":files"], until: deadline).split(separator: 0) {
                // "100644 blob <digest>\t<path>"
                guard let tab = line.firstIndex(of: 0x09), tab - line.startIndex == 52, let blob = UndoBlob(line[(line.startIndex + 12) ..< tab]) else { throw .gone }
                let kind: UndoState.Kind
                switch String(decoding: line.prefix(6), as: UTF8.self) {
                case "100644": kind = .file
                case "100755": kind = .program
                case "120000": kind = .link
                default: throw .gone
                }
                files[UndoPath(line[(tab + 1)...])] = UndoState(kind: kind, blob: blob, perms: UndoState.usual(kind))
            }
            return UndoScene(id: id, files: files, notes: notes, folds: try folds())
        } catch { throw error == .failed ? .gone : error }
    }
    /// The sizes of copies; throws when one of them is not there.
    private func sizes(of blobs: [UndoBlob]) throws(UndoReason) -> [UndoBlob: Int] {
        let wanted = Set(blobs)
        guard !wanted.isEmpty else { return [:] }
        var sizes: [UndoBlob: Int] = [:]
        for line in try git(["cat-file", "--batch-check"], input: Array(wanted.map { $0.hex + "\n" }.joined().utf8), until: .now + limits.undo).split(separator: 0x0A) {
            let parts = line.split(separator: 0x20)
            guard parts.count == 3, let blob = UndoBlob(parts[0]), let size = Int(String(decoding: parts[2], as: UTF8.self)) else { throw .gone }
            sizes[blob] = size
        }
        guard sizes.count == wanted.count else { throw .gone }
        return sizes
    }
    /// The contents of copies, each checked against its digest.
    private func contents(of blobs: [UndoBlob]) throws(UndoReason) -> [UndoBlob: Data] {
        let wanted = Array(Set(blobs))
        guard !wanted.isEmpty else { return [:] }
        let output = try git(["cat-file", "--batch"], input: Array(wanted.map { $0.hex + "\n" }.joined().utf8), until: .now + limits.undo * 2)
        var contents: [UndoBlob: Data] = [:], at = 0
        while at < output.count {
            guard let end = output[at...].firstIndex(of: 0x0A) else { throw .gone }
            let parts = output[at ..< end].split(separator: 0x20)
            guard parts.count == 3, let blob = UndoBlob(parts[0]), let size = Int(String(decoding: parts[2], as: UTF8.self)), end + 1 + size < output.count else { throw .gone }
            let data = Data(output[(end + 1) ..< (end + 1 + size)])
            guard UndoBlob(of: data) == blob else { throw .gone }
            contents[blob] = data
            at = end + 2 + size
        }
        guard contents.count == wanted.count else { throw .gone }
        return contents
    }

    // MARK: The store

    /// Whether the store can be used at all: its list of files is readable, and so is the last picture.
    private func sound() -> Bool {
        let deadline = ContinuousClock.now + limits.undo
        guard run(["ls-files", "-s"], top: place.path, until: deadline).done, run(["write-tree"] + borrows, until: deadline).done else { return false }
        guard let last = book?.last else { return true }
        return run(["ls-tree", "-r", last], until: deadline).done
    }

    /// Opens the store, made on the first use. One that can't be read is made anew: the turns it had can't be undone any
    /// more, and nothing else is lost.
    @discardableResult private func opened() throws(UndoReason) -> Book {
        if let book { return book }
        guard allowed else { throw .home }
        guard let tool = tools.git() else { throw .git }
        self.tool = tool
        let file = place.appendingPathComponent("turns.json")
        if let data = try? Data(contentsOf: file) {
            if let read = try? JSONDecoder().decode(Book.self, from: data), read.version == 1, fm.fileExists(atPath: store.appendingPathComponent("HEAD").path) {
                book = read
                // A store from before these were written down begins now.
                if read.since == nil { book?.since = tools.now() }
                written = paper()
                // The next picture says them anew.
                lastNotes = nil
                return book ?? read
            }
            erase()
        }
        do {
            for path in ["objects", "refs/pictures", "info"] {
                try fm.createDirectory(at: store.appendingPathComponent(path), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
        } catch { throw .failed }
        chmod(place.path, 0o700)
        let settings = """
            [core]
            \trepositoryformatversion = 0
            \tfilemode = true
            \tbare = false
            \tignorecase = false
            \tprecomposeunicode = false
            \tautocrlf = false
            \tsafecrlf = false
            \tfsmonitor = false
            \thooksPath = /dev/null
            \tattributesFile = /dev/null
            \tuntrackedCache = false
            \tsharedRepository = 0600
            \tlooseCompression = 1
            [pack]
            \tcompression = 1
            [gc]
            \tauto = 0
            \tpackRefs = false
            [maintenance]
            \tauto = false

            """
        guard write(Array(settings.utf8), to: store.appendingPathComponent("config")),
              // This file outranks every .gitattributes: no filter runs, and no file is changed on its way in.
              write(Array("* -filter -text !eol -ident !working-tree-encoding !diff\n".utf8), to: store.appendingPathComponent("info/attributes")),
              write(Array("ref: refs/heads/none\n".utf8), to: store.appendingPathComponent("HEAD")) else { throw .failed }
        let fresh = Book(top: folder, since: tools.now(), used: tools.now())
        book = fresh
        reconsider = true
        guard save({ _ in }) else { book = nil; throw .failed }
        return fresh
    }
    /// Whether the folder may have copies: not the home folder or anything around it, and neither the copies' own.
    private var allowed: Bool {
        let base = Self.real(place.deletingLastPathComponent().path)
        return !Self.around(Self.real(tools.home), folder) && !Self.around(base, folder) && !folder.hasPrefix(base + "/")
    }

    /// Runs `work` with the store for itself, also against another copy of the app.
    private func held<Value>(_ work: () throws(UndoReason) -> Value) throws(UndoReason) -> Value {
        guard lock < 0 else { return try work() }
        // Known before anything is made for a folder that will have no copies.
        guard allowed else { throw .home }
        do { try fm.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw .failed }
        let file = open(place.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw .failed }
        defer { close(file); lock = -1 }
        var tries = 0
        while flock(file, LOCK_EX | LOCK_NB) != 0 {
            tries += 1
            guard tries < 100 else { throw .late }
            usleep(20_000)
        }
        lock = file
        // What another copy of the app wrote since counts: its picture may be a newer one than the last that is known here.
        if book != nil, let now = paper(), let written, now != written { (book, lastNotes) = (nil, nil) }
        // Whatever holds the store is this, so a lock git left behind is nobody's.
        for name in ["index.lock", "HEAD.lock", "config.lock", "packed-refs.lock", "gc.pid"] { unlink(store.appendingPathComponent(name).path) }
        return try work()
    }

    private func paper() -> (number: UInt64, moment: UndoMoment)? {
        var info = stat()
        return lstat(place.appendingPathComponent("turns.json").path, &info) == 0 ? (UInt64(info.st_ino), UndoMoment(info.st_mtimespec)) : nil
    }
    /// Changes what is written down. True once it is on the disk.
    @discardableResult private func save(_ change: (inout Book) -> Void) -> Bool {
        guard var next = book else { return false }
        change(&next)
        let coder = JSONEncoder()
        coder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? coder.encode(next), write(Array(data), to: place.appendingPathComponent("turns.json")) else { return false }
        book = next
        written = paper()
        return true
    }
    private func update(_ change: (inout Book) -> Void) { if !save(change), book != nil { change(&book!) } }

    /// Writes a file whole, for the person's eyes only.
    private func write(_ bytes: [UInt8], to url: URL) -> Bool {
        let spare = place.appendingPathComponent("new").path
        unlink(spare)
        let file = open(spare, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes { Darwin.write(file, $0.baseAddress! + sent, $0.count - sent) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            sent += count
        }
        let done = sent == bytes.count && fsync(file) == 0
        close(file)
        guard done, rename(spare, url.path) == 0 else { unlink(spare); return false }
        return true
    }

    /// The project whose copies are at `place`, as they say themselves.
    static func folder(at place: URL) -> String? {
        guard let data = try? Data(contentsOf: place.appendingPathComponent("turns.json")), let book = try? JSONDecoder().decode(Book.self, from: data) else { return nil }
        return book.prefix.map { book.top + "/" + $0.text } ?? book.top
    }

    /// Forgets all of it. The project's files stay as they are.
    func erase() {
        // Out of the way in one step, so that nothing half deleted is ever read.
        let old = place.deletingLastPathComponent().appendingPathComponent(".old-" + UUID().uuidString)
        if (try? fm.createDirectory(at: old, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil {
            for name in ["turns.json", "running.json", "store.git", "inner"] { rename(place.appendingPathComponent(name).path, old.appendingPathComponent(name).path) }
            try? fm.removeItem(at: old)
        }
        book = nil
        lastNotes = nil
        seen = nil
        starts = [:]
        running = [:]
        closed = [:]
        ends = [:]
        inner = [:]
        portrayed = []
        lent = false
        copied = 0
    }

    /// Lets go of what is too old or too much, oldest first, and has git take away what nothing names any more. A message
    /// that comes meanwhile does not wait for that. What is left of the store, in bytes.
    @discardableResult func tidy(keeping most: Int? = nil) -> Int64 {
        guard fm.fileExists(atPath: place.appendingPathComponent("turns.json").path) else { return 0 }
        resume()
        do throws(UndoReason) {
            return try held { () throws(UndoReason) in
                let book = try opened(), now = tools.now()
                let turns = Array(book.turns.filter { now.timeIntervalSince($0.ended) < limits.age }.suffix(min(limits.turns, most ?? limits.turns)))
                let under = noted()
                if turns.isEmpty, starts.isEmpty, under.isEmpty, now.timeIntervalSince(book.used) >= limits.age || most == 0 {
                    erase()
                    return 0
                }
                let still = book.still?.filter { now.timeIntervalSince($0.ended) < limits.age }, bare = book.bare?.filter { now.timeIntervalSince($0.ended) < limits.age }
                if turns.count != book.turns.count || still?.count != book.still?.count || bare?.count != book.bare?.count {
                    update { ($0.turns, $0.still, $0.bare) = (turns, still, bare) }
                }
                let needed = needed(turns, under), deadline = ContinuousClock.now + .seconds(300), hurry = { self.asked.withLock { $0 > 0 } }
                sweep(needed, deadline, hurry)
                tidyInner(needed, Set(turns.map(\.id)), deadline)
                var size = Self.size(place)
                if size > limits.pack, !hurry() {
                    _ = run(["gc", "-q", "--prune=now"], until: deadline, quiet: true, stop: hurry)
                    size = Self.size(place)
                }
                return size
            }
        } catch { return Self.size(place) }
    }
    /// The pictures that these turns, the ones under way and the next picture stand on.
    private func needed(_ turns: [UndoTurn], _ under: [Running]) -> Set<String> {
        var needed = Set(turns.flatMap { [$0.before, $0.after] + ($0.undone.map { [$0.picture] } ?? []) })
        needed.formUnion(starts.values.flatMap { [$0.picture, $0.last].compactMap(\.self) })
        needed.formUnion(ends.values.map(\.picture) + under.map(\.turn.before) + [book?.last].compactMap(\.self))
        return needed
    }
    /// Takes the names from all other pictures, and has git take away what only these had.
    private func sweep(_ needed: Set<String>, _ deadline: ContinuousClock.Instant, _ hurry: () -> Bool = { false }) {
        let names = store.appendingPathComponent("refs/pictures"), over = ((try? fm.contentsOfDirectory(atPath: names.path)) ?? []).filter { !needed.contains($0) }
        for name in over { unlink(names.appendingPathComponent(name).path) }
        // One that was cut short is made up for.
        if !over.isEmpty || copied > limits.spare, run(["prune", "--expire=now"], until: deadline, quiet: true, stop: hurry).done { copied = 0 }
    }
    /// Every look at a turn under way copies whole what has changed. Of a large file that is written at each step only the first and
    /// the newest are needed, and fifty steps would be a gigabyte until the daily clean-up.
    private func lighten() {
        lightens = false
        let hurry = { self.asked.withLock { $0 > 0 } }
        // A message waits: the next picture asks again.
        guard spent > limits.spare, !hurry() else { return }
        _ = try? held { () throws(UndoReason) in
            let turns = try opened().turns, needed = needed(turns, noted()), deadline = ContinuousClock.now + .seconds(60)
            sweep(needed, deadline, hurry)
            if !inner.isEmpty, !hurry() { tidyInner(needed, Set(turns.map(\.id)), deadline) }
        }
    }
    /// Of the repositories inside, what these pictures and turns need stays.
    private func tidyInner(_ pictures: Set<String>, _ turns: Set<UUID>, _ deadline: ContinuousClock.Instant) {
        let folder = place.appendingPathComponent("inner")
        guard let there = try? fm.contentsOfDirectory(atPath: folder.path), !there.isEmpty else { return }
        var needed: [UndoPath: Set<String>] = [:]
        for picture in pictures where !picture.isEmpty {
            // One that can't be read says nothing about what may go.
            guard let read = notes(of: picture) else { return }
            for mark in read.marks { if let own = mark.picture { needed[mark.path, default: []].insert(own) } }
        }
        let names = Set(needed.keys.map { UndoKeeper.name($0.text) })
        for name in there where !names.contains(name) { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        inner = inner.filter { needed[$0.key] != nil }
        for (path, own) in needed { child(path).assumeIsolated { $0.keep(own, turns, deadline) } }
    }
    private func keep(_ pictures: Set<String>, _ turns: Set<UUID>, _ deadline: ContinuousClock.Instant) {
        guard fm.fileExists(atPath: place.appendingPathComponent("turns.json").path) else { return }
        _ = try? held { () throws(UndoReason) in
            let left = try opened().turns.filter { turns.contains($0.id) }
            if left.count != book?.turns.count { update { $0.turns = left } }
            let needed = pictures.union(left.flatMap { [$0.before, $0.after] + ($0.undone.map { [$0.picture] } ?? []) }).union(book?.last.map { [$0] } ?? [])
            sweep(needed, deadline)
            tidyInner(needed, turns, deadline)
        }
    }
    /// When the oldest turn kept here ended, and how many there are.
    var oldest: Date? { (try? opened())?.turns.first?.ended }
    var count: Int { (try? opened())?.turns.count ?? 0 }

    /// What a folder takes on the disk.
    static func size(_ folder: URL) -> Int64 {
        var total: Int64 = 0
        guard let items = fm.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        for case let url as URL in items { total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
        return total
    }
}

/// A moment by the clock that the disk's times are written by.
struct UndoMoment: Equatable, Sendable {
    /// Nanoseconds since 1970.
    var ns: Int64
    init(_ time: timespec) { ns = Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec) }
    init(_ date: Date) { ns = Int64(date.timeIntervalSince1970 * 1e9) }
    static var now: UndoMoment {
        var time = timespec()
        clock_gettime(CLOCK_REALTIME, &time)
        return UndoMoment(time)
    }
}

/// A message on its way, and the picture that is taken before it goes.
final class UndoTicket: Sendable {
    enum State: Equatable, Sendable {
        case waiting
        case taken(picture: String, head: UndoHead?)
        /// The message went first, at this moment.
        case late(UndoMoment)
        /// There is none, and the message does not wait for it.
        case refused(UndoReason)
    }
    let id = UUID()
    let chat: String
    private struct Inside {
        var state = State.waiting
        var waiter: CheckedContinuation<Void, Never>?
    }
    private let inside = Mutex(Inside())
    init(chat: String) { self.chat = chat }
    var state: State { inside.withLock { $0.state } }

    /// Says how it went. False when that is settled already.
    @discardableResult func settle(_ state: State) -> Bool {
        let (first, waiter) = inside.withLock { inside -> (Bool, CheckedContinuation<Void, Never>?) in
            guard inside.state == .waiting else { return (false, nil) }
            inside.state = state
            defer { inside.waiter = nil }
            return (true, inside.waiter)
        }
        waiter?.resume()
        return first
    }
    /// Waits for the picture, and no longer than `limit`: then it is late. For one waiter.
    func wait(_ limit: Duration) async {
        let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + seconds) { self.settle(.late(.now)) }
        await withCheckedContinuation { waiter in
            let done = inside.withLock { inside in
                guard inside.state == .waiting else { return true }
                inside.waiter = waiter
                return false
            }
            if done { waiter.resume() }
        }
    }
}

/// The turns under way in the app, by their folders: two that overlap in time and in place may have changed each
/// other's files.
final class UndoCompany: Sendable {
    private struct Turn {
        var folder: String
        var chat: String
        var name: String
        var others: [String] = []
    }
    private let turns = Mutex<[UUID: Turn]>([:])

    private static func meet(_ a: String, _ b: String) -> Bool { a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/") }

    /// A turn of `chat`, called `name`, begins in `folder`.
    func began(_ id: UUID, folder: String, chat: String, name: String) {
        turns.withLock { turns in
            var turn = Turn(folder: folder, chat: chat, name: name)
            for (other, there) in turns where there.chat != chat && Self.meet(there.folder, folder) {
                if !turn.others.contains(there.name) { turn.others.append(there.name) }
                if !there.others.contains(name) { turns[other]?.others.append(name) }
            }
            turns[id] = turn
        }
    }
    /// Files in `folder` were put back meanwhile, for the chat called `name`.
    func changed(_ folder: String, chat: String, name: String) {
        turns.withLock { turns in
            for (id, there) in turns where there.chat != chat && Self.meet(there.folder, folder) && !there.others.contains(name) { turns[id]?.others.append(name) }
        }
    }
    /// It has ended, its last picture taken. The chats that worked there meanwhile.
    func ended(_ id: UUID) -> [String] { turns.withLock { $0.removeValue(forKey: id)?.others.sorted() ?? [] } }
}

/// All the copies on this Mac: the store of each folder, the limits on all of them together, and Delete Copies.
final class UndoKeeper: Sendable {
    static let shared = UndoKeeper()
    /// Where the app keeps them. `SHELLSTAR_UNDO_DIR` names another place, for the checks.
    static var standard: URL {
        if let path = env["SHELLSTAR_UNDO_DIR"], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return homeURL.appendingPathComponent("Library/Application Support/Shellstar/Undo")
    }

    let base: URL
    let limits: UndoLimits
    let tools: UndoTools
    let company = UndoCompany()
    private let stores = Mutex<[String: TurnUndo]>([:])
    private let on = Mutex(true)
    private let ending = Mutex(0)

    init(_ base: URL = UndoKeeper.standard, limits: UndoLimits = UndoLimits(), tools: UndoTools = UndoTools()) {
        self.base = base
        self.limits = limits
        self.tools = tools
    }

    /// Keep Copies for Undo. Off, no picture is taken; the ones there are stay until they are too old or deleted.
    var keeps: Bool {
        get { on.withLock { $0 } }
        set { on.withLock { $0 = newValue } }
    }

    /// The store of a folder, the same one for every chat there, by the folder's real path. Nothing is made for it
    /// before its first picture.
    func store(_ folder: String) -> TurnUndo {
        let real = TurnUndo.real(folder)
        return stores.withLock { stores in
            if let store = stores[real] { return store }
            let store = TurnUndo(folder: real, place: base.appendingPathComponent(Self.name(real)), limits: limits, tools: tools)
            stores[real] = store
            return store
        }
    }
    /// Does what belongs to a turn's end in `store`. The app does not go before it is done (`settled`).
    func end(in store: TurnUndo, _ work: @escaping @Sendable (isolated TurnUndo) -> Void) {
        ending.withLock { $0 += 1 }
        store.schedule { [self] store in
            work(store)
            ending.withLock { $0 -= 1 }
        }
    }
    /// The picture after a turn is still being taken, somewhere.
    var isEnding: Bool { ending.withLock { $0 > 0 } }
    /// Waits for those pictures as the app quits, for what the person changes after it is not to be in them. Not for long:
    /// the next start takes the ones that did not come.
    @concurrent func settled(within limit: Duration? = nil) async {
        let end = ContinuousClock.now + (limit ?? limits.quit)
        while isEnding, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }
    static func name(_ folder: String) -> String { SHA256.hash(data: Data(folder.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }

    /// Makes the folder of them all: the person's alone, and in no backup. Before the first picture.
    func make() {
        if !fm.fileExists(atPath: base.path) { try? fm.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        chmod(base.path, 0o700)
        var values = URLResourceValues(), url = base
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Every store on the disk. One of a folder no chat is in is opened by its place alone.
    private func all() -> [TurnUndo] {
        let open = stores.withLock { Array($0.values) }, places = Set(open.map(\.place.lastPathComponent))
        let others = ((try? fm.contentsOfDirectory(atPath: base.path)) ?? []).filter { !places.contains($0) && $0.count == 32 && $0.allSatisfy(\.isHexDigit) }
        return open + others.map { name in
            let place = base.appendingPathComponent(name)
            // One with a turn that the app did not see the end of looks at its folder.
            if fm.fileExists(atPath: place.appendingPathComponent("running.json").path), let folder = TurnUndo.folder(at: place), Self.name(folder) == name { return store(folder) }
            return TurnUndo(folder: "/nowhere/" + name, place: place, limits: limits, tools: tools)
        }
    }
    /// At the app's start, before the person changes more: the turns that were under way as the app went.
    @concurrent func resume() async { for store in all() where fm.fileExists(atPath: store.place.appendingPathComponent("running.json").path) { await store.resume() } }
    /// At the app's start, and once a day: what is too old goes, then the oldest turns until all of it is small enough.
    @concurrent func tidy() async {
        guard fm.fileExists(atPath: base.path) else { return }
        for name in (try? fm.contentsOfDirectory(atPath: base.path)) ?? [] where name.hasPrefix(".old-") { try? fm.removeItem(at: base.appendingPathComponent(name)) }
        var sizes: [(store: TurnUndo, size: Int64)] = []
        for store in all() { sizes.append((store, await store.tidy())) }
        while sizes.reduce(0, { $0 + $1.size }) > limits.store {
            // The folder whose oldest turn is the oldest of all gives up half of its turns, and its store with the last.
            var oldest: (index: Int, date: Date)?
            for (index, entry) in sizes.enumerated() where entry.size > 0 {
                let date = await entry.store.oldest ?? .distantPast
                if oldest.map({ date < $0.date }) ?? true { oldest = (index, date) }
            }
            guard let index = oldest?.index else { return }
            let count = await sizes[index].store.count
            let size = await sizes[index].store.tidy(keeping: count / 2)
            sizes[index].size = count == 0 ? 0 : size
        }
    }
    /// What the copies take on this Mac.
    @concurrent func size() async -> Int64 { fm.fileExists(atPath: base.path) ? TurnUndo.size(base) : 0 }
    /// Delete Copies: every one of them, at once. The files in the projects stay as they are.
    @concurrent func deleteAll() async {
        for store in all() {
            await store.erase()
            try? fm.removeItem(at: store.place)
        }
    }
}

/// `home`, under a name that no member here hides.
private let accountHome = home
extension UndoFault { static let copy = UndoFault("its copy can’t be read") }
