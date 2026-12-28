import CoreServices
import Foundation
import Synchronization

// What a chat's commands have changed outside its project. macOS numbers what happens to files, and answers afterwards what has
// changed at a place since a number: so nothing is watched while a command runs. The number is noted at every moment at which the chat
// runs no command, and the question comes once one is over, about the places that it names alone (OutsidePlaces.swift).
//
// macOS answers late on a busy Mac, and it may have lost some. So a mark of the app's own is made after the command, and the question is
// asked until the mark is in the answer: then all from before it is, too. Where macOS lost something, the places are looked at again; and
// where that can't tell either, the chat's line says "At least".
//
// Whose change it was macOS doesn't say. A file counts as the chat's only where the command names it or a folder it lies in, where its
// own time says that it changed while the command ran, and where no other chat was at work there then. All else is "May be by this chat".

/// What macOS says of the files at some places.
enum OutsideEvents {
    struct Event: Sendable, Equatable {
        var path: String
        var flags: Int
        var id: UInt64
        /// The file's own number: it keeps that under another name. One path may have had several.
        var number: UInt64?
    }
    /// The number of the newest event.
    static var newest: UInt64 { FSEventsGetCurrentEventId() }
    /// Where no mark can be made: how long after a write macOS mostly knows of it. On a busy Mac it took up to 0.44 seconds.
    static let settles: Duration = .milliseconds(500)
    /// So long macOS may take before something counts as lost.
    static let patience: Duration = .seconds(10)

    /// An empty file in the folder for what is temporary, gone again at once: what macOS says of it, it says after all that was before it
    /// (tried 480 times, also beside programs that write without end).
    private struct Mark {
        let path: String, number: UInt64
        init?() {
            let name = TurnUndo.real(NSTemporaryDirectory()) + "/outside-" + UUID().uuidString, file = Darwin.open(name, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
            guard file >= 0 else { return nil }
            defer { close(file); unlink(name) }
            var info = stat()
            guard fstat(file, &info) == 0 else { return nil }
            (path, number) = (name, UInt64(info.st_ino))
        }
    }

    private final class Question: @unchecked Sendable {
        private struct State {
            var events: [Event] = []
            var stream: FSEventStreamRef?
            var answer: CheckedContinuation<[Event]?, Never>?
        }
        // Everything of it is touched on this queue alone.
        private let queue = DispatchQueue(label: "Changes outside the project", qos: .utility)
        private var state = State()

        func ask(_ since: UInt64, _ places: [String], within limit: DispatchTimeInterval) async -> [Event]? {
            await withCheckedContinuation { answer in
                queue.async { [self] in
                    state.answer = answer
                    var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
                    let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagUseExtendedData
                    guard let stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, ids in
                        guard let info else { return }
                        Unmanaged<Question>.fromOpaque(info).takeUnretainedValue().came(count, unsafeBitCast(paths, to: NSArray.self), flags, ids)
                    }, &context, places as CFArray, since, 0, FSEventStreamCreateFlags(flags)) else { return end(nil) }
                    state.stream = stream
                    FSEventStreamSetDispatchQueue(stream, queue)
                    guard FSEventStreamStart(stream) else { return end(nil) }
                    queue.asyncAfter(deadline: .now() + limit) { [self] in end(nil) }
                }
            }
        }
        private func came(_ count: Int, _ paths: NSArray, _ flags: UnsafePointer<FSEventStreamEventFlags>, _ ids: UnsafePointer<FSEventStreamEventId>) {
            for index in 0 ..< count {
                let flag = Int(flags[index])
                if flag & kFSEventStreamEventFlagHistoryDone != 0 { return end(state.events) }
                // It has lost some, and can't say which.
                if flag & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped) != 0 { return end(nil) }
                guard let said = paths[index] as? NSDictionary, let path = said[kFSEventStreamEventExtendedDataPathKey] as? String else { continue }
                state.events.append(Event(path: path, flags: flag, id: ids[index], number: (said[kFSEventStreamEventExtendedFileIDKey] as? NSNumber)?.uint64Value))
            }
        }
        private func end(_ events: [Event]?) {
            guard let answer = state.answer else { return }
            state.answer = nil
            if let stream = state.stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                state.stream = nil
            }
            answer.resume(returning: events)
        }
    }
    /// What has happened at these places from the event of that number until now, and nowhere else. Nil when macOS can't say all of it.
    /// `rest`: before it is asked for the first time.
    static func since(_ id: UInt64, at places: [String], rest: Duration = .milliseconds(60)) async -> [Event]? {
        guard !places.isEmpty else { return [] }
        guard let mark = Mark() else {
            try? await Task.sleep(for: settles)
            return await Question().ask(id, places, within: .seconds(5))
        }
        let end = ContinuousClock.now + patience
        var rest = rest
        while true {
            try? await Task.sleep(for: rest)
            guard let events = await Question().ask(id, places + [mark.path], within: .seconds(5)) else { return nil }
            if events.contains(where: { $0.number == mark.number && $0.path == mark.path }) { return events.filter { $0.path != mark.path } }
            guard ContinuousClock.now < end else { return nil }
            rest = min(max(rest * 2, .milliseconds(20)), .seconds(1))
        }
    }
}

/// A command of a chat's, from the moment it may have begun.
struct OutsideCommand: Sendable {
    /// What tells a file from the one that lay there before. It is held for as long as the command runs, and written nowhere.
    struct Stamp: Sendable {
        var number: UInt64, size: Int64, changed: Date, told: Date, born: Date
        init(_ info: stat) { (number, size, changed, told, born) = (UInt64(info.st_ino), info.st_size, date(info.st_mtimespec), date(info.st_ctimespec), date(info.st_birthtimespec)) }
        /// Another file, or another content. Not where only who may read it is another.
        func differs(_ other: Stamp) -> Bool { number != other.number || size != other.size || changed != other.changed }
    }
    /// What is known of its changes.
    struct Answer: Sendable {
        var files: [UndoOutside] = []
        /// What it made and what was gone by the time of the question: a later command of the turn may have taken it away.
        var made = Set<String>()
        /// Files in its folders that changed shortly before a word that was held up: its work, or the person's.
        var doubtful = Set<String>()
        /// It may have changed more.
        var missing = false
    }
    var line: String
    var folder: String?
    /// The newest event as the command was said: a harness may say a short one only when that is over.
    var said: UInt64
    /// When it began: as its harness says, else as it was said.
    var began: Date
    /// The last moment before that at which macOS's number was noted. What changed between the two was mostly somebody else.
    var from: (id: UInt64, at: Date)
    var ended: Date?
    /// Nobody said that it ran before it was over.
    var late = false
    /// The person said yes to it: from then on `from` holds, to the event.
    var allowed = false
    /// Its harness said it long after it had begun, by the harness's own clock. How much later the harness itself was nobody knows.
    var behind = false
    /// It goes on in the background, as the harness says.
    var goesOn = false
    var places = OutsidePlaces()
    /// The files at its places as they were looked up, and the places of which these are all. It may have begun by then.
    var there: [String: Stamp] = [:]
    var listed = Set<String>()
    /// The places where nothing was.
    var empty = Set<String>()

    /// How far a file's own time may lie before the word that a command began. Codex's own word of that is up to 0.12 seconds late.
    static let early: TimeInterval = 0.5
    /// A word that took longer than this to come was held up.
    static let held: TimeInterval = 0.3
    /// One that runs longer is a server or a watcher: what changes meanwhile in a folder it names may be the person's work.
    static let long: TimeInterval = 60
    /// No more files than this are looked up before a command.
    static let most = 5_000
    var lasts: Bool { late || (ended ?? Date()).timeIntervalSince(began) > Self.long }
    var earliest: Date { began.addingTimeInterval(-Self.early) }

    static func date(_ time: timespec) -> Date { Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9) }
    private static func info(_ path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }
    private static func isFolder(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFDIR }
    /// The files in a folder with all that is below, but for what is left out. Nil when they are more than `most`.
    private static func files(in folder: String, _ rules: OutsideRules, most: Int) -> [String]? {
        guard let all = fm.enumerator(atPath: folder) else { return [] }
        var files: [String] = []
        while let name = all.nextObject() as? String {
            let path = folder + "/" + name
            if rules.leftOut("/" + name) || rules.closed(path) || rules.inside(path) { all.skipDescendants(); continue }
            guard let info = info(path), !isFolder(info) else { continue }
            files.append(path)
            if files.count > most { return nil }
        }
        return files
    }

    /// Whether a path is one of these, or in one of them.
    private static func lies(_ path: String, in places: Set<String>) -> Bool {
        var path = path[...]
        while !path.isEmpty {
            if places.contains(String(path)) { return true }
            path = path.lastIndex(of: "/").map { path[..<$0] } ?? ""
        }
        return false
    }

    /// Looks up its places and the files there, as it begins. What it has changed by then is known by the files' own times.
    mutating func look(_ rules: OutsideRules) {
        places = OutsidePlaces.of(line, in: folder, rules, before: true)
        for place in places.all where !rules.guarded(place) {
            guard let info = Self.info(place) else { listed.insert(place); empty.insert(place); continue }
            guard let files = Self.isFolder(info) ? Self.files(in: place, rules, most: Self.most - there.count) : [place] else { continue }
            for file in files { there[file] = Self.info(file).map(Stamp.init) }
            listed.insert(place)
        }
    }
    /// Whether a file changed last when the command was over already, before macOS had answered: that was the person, or another program. Where its
    /// content is from the command's own time it is the command's all the same, as when the next one only lets it be run.
    private func later(_ stamp: Stamp) -> Bool {
        guard let ended, stamp.told > ended else { return false }
        return stamp.changed < earliest || stamp.changed > ended
    }
    /// The same of one that is gone. It has no time any more, and the folder it lay in has.
    private func later(gone path: String) -> Bool {
        guard let ended, !Self.lies(path, in: places.taken) else { return false }
        var folder = path
        repeat {
            folder = (folder as NSString).deletingLastPathComponent
            if let info = Self.info(folder) { return Self.date(info.st_mtimespec) > ended }
        } while folder.count > 1
        return false
    }
    /// How a file was before the command, where that was still to be seen.
    private func before(_ path: String) -> Stamp? { there[path].flatMap { max($0.told, $0.born) < earliest ? $0 : nil } }

    /// What macOS would say of its places, by looking at them again: for when macOS has lost something. `whole` is false where that can't tell
    /// all: a folder with very many files, one where macOS asks the person first, and a file that nobody saw before it was taken away.
    func again(_ rules: OutsideRules) -> (events: [OutsideEvents.Event], whole: Bool) {
        var events: [OutsideEvents.Event] = [], whole = true
        func add(_ path: String, _ info: stat?) { events.append(.init(path: path, flags: info == nil ? kFSEventStreamEventFlagItemRemoved : kFSEventStreamEventFlagItemModified, id: .max, number: (info.map(Stamp.init) ?? there[path])?.number)) }
        for place in places.all {
            guard let info = Self.info(place) else {
                if empty.contains(place), places.taken.contains(place) || !listed.contains(place) { whole = false }
                // What it writes by its own words and is gone again it had made.
                if empty.contains(place), places.written.contains(place) {
                    events.append(.init(path: place, flags: kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved, id: .max, number: nil))
                }
                for path in there.keys where Fence.within(path, place) { add(path, nil) }
                continue
            }
            guard Self.isFolder(info) else { add(place, info); continue }
            guard listed.contains(place), let files = Self.files(in: place, rules, most: Self.most) else { whole = false; continue }
            for file in files { if let info = Self.info(file), Self.date(info.st_ctimespec) >= earliest || there[file] == nil { add(file, info) } }
            for path in there.keys where Fence.within(path, place) && Self.info(path) == nil { add(path, nil) }
        }
        return (events, whole)
    }

    /// What changed at its places by what macOS says. `shared`: whether another chat was at work at a file meanwhile.
    func changes(_ events: [OutsideEvents.Event], _ rules: OutsideRules, shared: (String) -> Bool) -> Answer {
        struct Said { var all = 0, last: UInt64 = 0, numbers: [UInt64: Int] = [:] }
        var said: [String: Said] = [:]
        for event in events where !rules.leftOut(event.path) && !rules.inside(event.path) && !rules.closed(event.path) {
            said[event.path, default: Said()].all |= event.flags
            said[event.path]!.last = max(said[event.path]!.last, event.id)
            if let number = event.number { said[event.path]!.numbers[number, default: 0] |= event.flags }
        }
        let made = kFSEventStreamEventFlagItemCreated, moved = kFSEventStreamEventFlagItemRenamed, removed = kFSEventStreamEventFlagItemRemoved
        var answer = Answer()
        func add(_ path: String, _ kind: UndoFile.Kind, old: String? = nil, sure: Bool = true) {
            guard let way = places.way(to: path) else { return }
            // In a file that it only names, as a server does its settings, the person may be at work meanwhile. What it writes or takes away by
            // its own words is its work.
            let known = switch way { case .file: !lasts || OutsidePlaces.has(path, in: places.written) || OutsidePlaces.has(path, in: places.taken); case .folder: !lasts; case .script: false }
            answer.files.append(UndoOutside(path: path, old: old, kind: kind, sure: sure && known && !shared(path)))
        }
        // What lies there now, and the folders that got another name meanwhile: of the files in those macOS says nothing.
        var now: [String: stat] = [:], carried = Set<String>(), doubt = Set<String>(), origins: [String: String] = [:], gone = Set<String>(), folders: [(path: String, number: UInt64)] = []
        for (path, one) in said {
            guard let info = Self.info(path) else { gone.insert(path); continue }
            if !Self.isFolder(info) { now[path] = info } else if one.all & moved != 0, Self.date(info.st_ctimespec) >= earliest { folders.append((path, UInt64(info.st_ino))) }
        }
        // The names that are gone, by the number of what was moved from there: looking through all of them for each new file would take minutes
        // where a command exchanges some ten thousand.
        var names: [UInt64: [String]] = [:]
        for path in gone { for (number, flags) in said[path]?.numbers ?? [:] where flags & moved != 0 { names[number, default: []].append(path) } }
        /// Where a file, or a folder, lay before by its number. One that the command itself had made is none.
        func source(_ number: UInt64, of path: String) -> String? {
            (names[number] ?? []).filter { other in
                guard other != path, gone.contains(other), let flags = said[other]?.numbers[number] else { return false }
                return flags & made == 0 || before(other) != nil || OutsidePlaces.has(other, in: places.taken)
            }.min()
        }
        for (folder, number) in folders {
            let old = source(number, of: folder), late = Self.info(folder).map { later(Stamp($0)) } == true
            for file in Self.files(in: folder, rules, most: Self.most) ?? [] {
                now[file] = Self.info(file)
                carried.insert(file)
                if late { doubt.insert(file) }
                if let old { origins[file] = old + file.dropFirst(folder.count) }
            }
            if let old { gone.remove(old) }
        }
        // The files from before that are at their place no more, by their numbers: one of them may lie elsewhere now.
        var left: [UInt64: String] = [:]
        for path in there.keys where now[path] == nil && Self.lies(path, in: gone) && Self.info(path) == nil {
            if let stamp = before(path) { left[stamp.number] = path }
        }
        // The numbers of the files that were followed to another name: a name that one had on the way there is no change of its own.
        var followed = Set<UInt64>()
        for (path, info) in now.sorted(by: { $0.key < $1.key }) {
            let stamp = Stamp(info), sure = !later(stamp) && !doubt.contains(path), flags = said[path]?.numbers[stamp.number] ?? said[path]?.all ?? 0
            // The file's own time says when anything of it changed last, its name too. Before the command that was somebody else. One that came
            // with its folder keeps its time.
            guard carried.contains(path) || stamp.told >= earliest else {
                // From the last moment noted to this command: the command's word may have come too late. A file that it writes by its own words
                // is then most likely its work, and one that only lies in its folder is just as likely the person's.
                guard !allowed, stamp.told >= from.at else { continue }
                if OutsidePlaces.has(path, in: places.written) { add(path, stamp.born >= from.at ? .new : .changed, sure: false) } else if behind, places.way(to: path) != nil { answer.doubtful.insert(path) }
                continue
            }
            if !carried.contains(path), let before = before(path) {
                if stamp.differs(before) { add(path, .changed, sure: sure) }
                continue
            }
            if let old = left.removeValue(forKey: stamp.number) ?? origins[path] ?? source(stamp.number, of: path) {
                gone.remove(old)
                followed.insert(stamp.number)
                add(path, .changed, old: old, sure: sure)
                continue
            }
            let written = stamp.changed >= earliest, others = said[path]?.numbers.filter { $0.key != stamp.number } ?? [:]
            if carried.contains(path) { add(path, .new, sure: sure) } else if OutsidePlaces.has(path, in: places.edited) { add(path, .changed, sure: sure) } else if !others.isEmpty {
                // Another file lay there, which this one took the place of: from before the command, unless it had made that one as well.
                add(path, others.values.contains { $0 & made == 0 } ? .changed : .new, sure: sure)
            } else if stamp.born >= earliest || flags & (made | moved) != 0 && !written {
                // Made just now, or come here with an older time of its own, from the project or an archive.
                add(path, .new, sure: sure)
            } else if there[path] == nil, listed.contains(where: { Fence.within(path, $0) }) {
                add(path, .new, sure: sure)
            } else if written || flags & moved != 0 {
                add(path, .changed, sure: sure)
            }
        }
        // One that went on from its new place already, or away from there: that is told with the command that did it.
        for path in gone.sorted() where before(path) == nil && !OutsidePlaces.has(path, in: places.taken) {
            for (number, flags) in said[path]?.numbers ?? [:] where flags & moved != 0 && !followed.contains(number) {
                guard let old = left.removeValue(forKey: number) ?? source(number, of: path), old != path else { continue }
                followed.insert(number)
                gone.subtract([old, path])
                add(path, .changed, old: old)
            }
        }
        for path in left.values { add(path, .deleted, sure: !later(gone: path)); gone.remove(path) }
        // What was gone as the command was looked at, or lies in a folder that nobody looked at.
        for path in gone {
            guard let one = said[path] else { continue }
            // Of a folder that is gone macOS says nothing more: nobody knows its files any more, if it went before anybody looked.
            if one.all & kFSEventStreamEventFlagItemIsDir != 0 {
                if empty.contains(path), places.taken.contains(path) { add(path, .deleted) }
                continue
            }
            guard one.numbers.isEmpty || !followed.isSuperset(of: one.numbers.keys) else { continue }
            // Made and taken away again. Of the second macOS may have said nothing yet, where the next command does it just now.
            // It says that one was made also of a file that is new for some seconds: then the command's words decide, which only
            // took it away. Whether an earlier command of the turn had made it is told there.
            // They don't where another part of the command, such as `make` in `make && rm a.o`, may have made it and nothing was there before.
            let own = empty.contains(path) && places.named.contains { $0 != path && Fence.within(path, $0) }
            if one.all & made != 0, own || !OutsidePlaces.has(path, in: places.taken) {
                if places.way(to: path) != nil { answer.made.insert(path) }
                continue
            }
            guard one.all & (removed | moved) != 0 else { continue }
            // Nothing says when it went but the number: before the word that the command began, it may have been the person.
            add(path, .deleted, sure: (one.last > self.said || places.way(to: path) == .file) && !later(gone: path))
        }
        return answer
    }
}

/// Which chats are at work where, so that what two of them may have changed is no one's for certain.
final class OutsideCompany: Sendable {
    static let shared = OutsideCompany()
    private struct Work {
        var chat: UUID
        /// The project of a turn, or what a command names.
        var places: OutsidePlaces
        var from: Date
        var to: Date?
    }
    private let work = Mutex<[UUID: Work]>([:])

    /// A turn or a command at work. It is over when nothing holds this any more, however the chat came to its end.
    final class Stay: Sendable {
        private let id = UUID(), chat: UUID, company: OutsideCompany
        init(_ chat: UUID, in company: OutsideCompany) { self.chat = chat; self.company = company }
        func at(_ places: OutsidePlaces, since from: Date = Date()) { company.began(id, chat: chat, places, at: from) }
        deinit { company.ended(id) }
    }
    private func began(_ id: UUID, chat: UUID, _ places: OutsidePlaces, at from: Date) {
        guard !places.isEmpty else { return }
        work.withLock { $0[id] = Work(chat: chat, places: places, from: from) }
    }
    private func ended(_ id: UUID) {
        let to = Date()
        work.withLock { work in
            work[id]?.to = to
            // What was over before anything began that still runs meets nothing any more.
            let oldest = work.values.filter { $0.to == nil }.map(\.from).min() ?? to
            work = work.filter { $0.value.to.map { $0 > oldest.addingTimeInterval(-60) } ?? true }
        }
    }
    /// What the other chats had to do with while this one's command ran.
    func others(than chat: UUID, from: Date, to: Date) -> [OutsidePlaces] {
        work.withLock { work in
            work.values.filter { $0.chat != chat && $0.from <= to && ($0.to ?? .distantFuture) >= from.addingTimeInterval(-OutsideCommand.early) }.map(\.places)
        }
    }
}

/// The changes outside the project in one chat, turn by turn. The chat's controller tells it of every event, and each time a command is over
/// and something was found it says the turn's whole list.
@MainActor final class OutsideWatch {
    /// The whole list of a turn, each time it is another one, and whether something may be missing in it.
    var tell: @MainActor (_ files: [UndoOutside], _ missing: Bool, _ turn: String) -> Void = { _, _, _ in }
    /// Whom it asks, for the checks.
    var macOS: @Sendable (_ since: UInt64, _ places: [String]) async -> [OutsideEvents.Event]? = { await OutsideEvents.since($0, at: $1) }
    private let rules: OutsideRules?, harness: String, chat = UUID(), company: OutsideCompany
    /// macOS's number at the moments of the chat, the newest last: as a turn began, and as each command was said and was over. The word of
    /// a command may come late, so the one to ask from is known only once it has.
    private var notes: [(id: UInt64, at: Date)] = []
    private struct Run { var command: OutsideCommand; var turn: String; var stay: OutsideCompany.Stay; var look: Task<OutsideCommand, Never> }
    private var running: [String: Run] = [:]
    /// The commands of the turn that left something running, which are asked about once more at its end.
    private var left: [Run] = []
    private var found: [String: [String: UndoOutside]] = [:]
    /// The files that a turn made and that were gone before anybody asked, by the turn.
    private var made: [String: Set<String>] = [:]
    /// The turns of which something is missing for good, and those that macOS is slow to answer about.
    private var missing = Set<String>(), slow: [UUID: String] = [:]
    /// The tool that a question is about, by the question.
    private var asked: [String: String] = [:]
    private var turn: (id: String, stay: OutsideCompany.Stay)?
    /// The newest turn, also once it is over.
    private var latest: String?
    /// The steps of agents that have a conversation of their own.
    private var agents = Set<String>()
    /// The last question: the next waits for its answer, so that what two commands did to one file is told in their order.
    private var last: Task<Void, Never>?
    /// The questions to macOS that are not answered yet, for the checks.
    private(set) var open = 0
    /// So many files of a turn are listed. Where there are more, the list says that something is missing.
    static let most = 1_000
    /// After so long without an answer the list says that something may be missing.
    static let slowly: Duration = .seconds(1.5)

    init(harness: String, folder: String, company: OutsideCompany = .shared, rules: OutsideRules? = nil) {
        self.harness = harness
        self.company = company
        self.rules = folder.isEmpty ? nil : rules ?? OutsideRules(project: folder)
    }

    /// An event of the harness's, once the transcript has it. `call`: a tool call by its id.
    func hear(_ event: ChatEvent, in turn: String?, call: (String) -> ChatToolCall?) {
        guard rules != nil, !event.piece || harness == "hermes" else { return }
        var event = event
        // An agent with a conversation of its own, as Codex's have: its commands are the chat's as well, its turns aren't. It may work on when
        // the chat's turn is over, and what it changes then belongs to that one.
        if case .work(_, let inner) = event {
            guard let turn = turn ?? latest else { return }
            switch inner {
            case .toolStarted(let id, _, _, _), .toolInput(let id, _), .toolUpdated(let id, _), .toolFinished(let id, _, _):
                agents.insert(id)
                follow(inner, id, turn, call)
            default: break
            }
            return
        }
        while case .child(_, let inner) = event { event = inner }
        switch event {
        // Hermes Agent's title is "echo new + 2 commands", and the command whole stands where its output comes.
        case .toolOutputDelta(let id, let text) where harness == "hermes" && text.hasPrefix("$ ") && !text.hasSuffix("…"):
            if let turn, let call = call(id), ChatToolWords.runs(call) { step(id, call, turn, String(text.dropFirst(2))) }
        case .turnStarted, .user: begin(turn)
        case .toolStarted(let id, _, _, _), .toolInput(let id, _), .toolUpdated(let id, _), .toolFinished(let id, _, _):
            // An agent's step that asks something is said here a second time.
            if let turn, !agents.contains(id) { follow(event, id, turn, call) }
        case .approval(let id, let approval): asked[id] = approval.tool
        // It can't have begun before the person said yes, and until then they may have changed anything themselves.
        case .approvalResolved(let id, _):
            guard let tool = asked.removeValue(forKey: id), let line = running[tool]?.command.line else { break }
            // Hermes Agent asks about a call by another one with the same command.
            for (id, run) in running where run.command.line == line { start(id, line, run.command.folder, run.turn, again: true) }
        case .turnEnded, .ended: end()
        default: break
        }
    }
    private func follow(_ event: ChatEvent, _ id: String, _ turn: String, _ call: (String) -> ChatToolCall?) {
        // One that ran is a command to its end, whatever its harness calls it then.
        if let call = call(id), running[id] != nil || ChatToolWords.runs(call) { step(id, call, turn) }
        if case .toolUpdated(_, let update) = event, let began = update.began { stamp(id, began) }
    }
    private func begin(_ id: String?) {
        // Nothing of a turn that is over begins it again.
        guard let id, turn?.id != id, latest != id, let rules else { return }
        let stay = OutsideCompany.Stay(chat, in: company)
        stay.at(OutsidePlaces(named: [rules.project]))
        (turn, latest) = ((id, stay), id)
        // What was before the turn is none of its commands' work.
        notes = []
        note()
    }
    private func note() {
        notes.append((OutsideEvents.newest, Date()))
        if notes.count > 200 { notes.removeFirst(100) }
    }
    /// A command began at this moment, by its harness's own clock: the word of it may have come later.
    private func stamp(_ id: String, _ began: Date) {
        guard let command = running[id]?.command, !command.allowed, began < command.began else { return }
        running[id]?.command.behind = command.began.timeIntervalSince(began) > OutsideCommand.held
        running[id]?.command.began = began
    }

    /// `said`: its command, where that doesn't stand in its input.
    private func step(_ id: String, _ call: ChatToolCall, _ turn: String, _ said: String? = nil) {
        begin(turn)
        let over = switch call.status { case .pending, .running: false; case .done, .failed, .cancelled, .runsOn, .ranOn: true }
        let known = said ?? ChatToolWords.command(call, harness: harness), first = running[id]?.command.line
        if said != nil || call.inputState != .streaming || over, !call.denied, !call.unanswered,
           let line = known ?? (call.title.hasSuffix("…") ? nil : ChatShellWords.bare(call.title, tool: call.name)), !line.isEmpty,
           // OpenCode says the tool's name first, and its command only as it runs.
           first == nil || known != nil && line != first {
            let arguments = call.arguments
            start(id, line, ["cwd", "workdir", "directory"].lazy.compactMap { arguments?[$0] as? String }.first { !$0.isEmpty }, turn, late: over)
        }
        if over, let run = running.removeValue(forKey: id) {
            var run = run
            run.command.ended = Date()
            run.command.goesOn = [.runsOn, .ranOn].contains(call.status) || call.arguments?["run_in_background"] as? Bool == true
            if !call.denied, !call.unanswered { settle(run, atEnd: false) }
            note()
        }
    }
    private func start(_ id: String, _ line: String, _ folder: String?, _ turn: String, late: Bool = false, again: Bool = false) {
        guard let rules else { return }
        // One that is said only once it is over may have begun as soon as the one before it was.
        let last = notes.last
        note()
        let now = notes.last!
        var command = OutsideCommand(line: line, folder: folder, said: now.id, began: late ? last?.at ?? now.at : now.at, from: now, late: late, allowed: again)
        // The same call, of which more is known now, began when it was first heard of.
        if !again, let first = running[id]?.command { (command.said, command.began, command.late, command.behind) = (first.said, first.began, false, first.behind) }
        let stay = OutsideCompany.Stay(chat, in: company)
        let look = Task.detached(priority: .userInitiated) { [command, rules] in
            var command = command
            command.look(rules)
            stay.at(command.places, since: command.began)
            return command
        }
        running[id] = Run(command: command, turn: turn, stay: stay, look: look)
    }
    /// Asks what a command has changed once it is over. `atEnd`: the turn is, and what the command left may have gone on until then.
    private func settle(_ run: Run, atEnd: Bool) {
        guard let rules else { return }
        open += 1
        var known = run.command
        // From the last moment noted before it can have begun. Of what the person allowed that is the moment of their yes.
        // The notes of a long turn's beginning are gone by its end: then its own is the earliest there is.
        if !known.allowed { known.from = notes.last { $0.at <= known.earliest } ?? notes.first.flatMap { $0.id < known.from.id ? $0 : nil } ?? known.from }
        // On a busy Mac the answer takes a while: until then something may be missing.
        let question = UUID(), waiting = Task { [weak self] in
            try? await Task.sleep(for: Self.slowly)
            guard !Task.isCancelled, let self else { return }
            slow[question] = run.turn
            say(run.turn)
        }
        last = Task { [weak self, company, chat, last, macOS, known] in
            var command = await run.look.value
            (command.began, command.from, command.behind) = (known.began, known.from, known.behind)
            (command.ended, command.goesOn) = (atEnd ? Date() : known.ended, known.goesOn)
            if atEnd { command.late = true }
            await last?.value
            let answer = await Self.ask(command, rules, company, chat, macOS)
            guard let self else { return }
            open -= 1
            waiting.cancel()
            if !atEnd, command.places.leaves || command.goesOn, turn?.id == run.turn { left.append(run) }
            take(answer, run.turn, heard: slow.removeValue(forKey: question) != nil)
        }
    }
    @concurrent nonisolated private static func ask(_ command: OutsideCommand, _ rules: OutsideRules, _ company: OutsideCompany, _ chat: UUID,
                                                    _ macOS: @Sendable (UInt64, [String]) async -> [OutsideEvents.Event]?) async -> OutsideCommand.Answer {
        // By now a folder may be there that wasn't as the command began, and a script be another.
        var command = command
        let now = OutsidePlaces.of(command.line, in: command.folder, rules)
        command.places.named.formUnion(now.named)
        command.places.scripted.formUnion(now.scripted)
        command.places.written.formUnion(now.written)
        command.places.more = command.places.more || now.more
        guard !command.places.isEmpty else { return .init() }
        let said = await macOS(command.from.id, command.places.all), again = said == nil ? command.again(rules) : (events: [], whole: true)
        let others = company.others(than: chat, from: command.began, to: command.ended ?? Date())
        var answer = command.changes(said ?? again.events, rules) { path in others.contains { $0.way(to: path) != nil } }
        if !again.whole || command.places.more { answer.missing = true }
        return answer
    }
    /// `heard`: the turn's list was said to have gaps until now.
    private func take(_ answer: OutsideCommand.Answer, _ turn: String, heard: Bool = false) {
        let before = found[turn] ?? [:], lacked = missing.contains(turn)
        var all = before, dropped = false
        for file in answer.files {
            var file = file
            guard all[file.path] != nil || file.old.map({ all[$0] != nil }) == true || all.count < Self.most else { dropped = true; continue }
            // One that the turn had made itself is new under its other name, and none at all once it is gone.
            if let old = file.old {
                let first = all.removeValue(forKey: old)
                // The chat's for certain under its new name too, where it had made it. Of any other one the move may be the person's.
                file.sure = file.sure || first?.sure == true && first?.kind == .new
                if first?.kind == .new || first == nil && made[turn]?.contains(old) == true { (file.kind, file.old) = (.new, nil) } else if let origin = first?.old { file.old = origin }
                // And back where it was.
                if file.old == file.path { file.old = nil }
            }
            if file.kind == .deleted, all[file.path] == nil, made[turn]?.contains(file.path) == true { continue }
            // Moved, and then taken away: it is gone from where it was.
            if file.kind == .deleted, let origin = all[file.path]?.old { all[file.path] = nil; file.path = origin }
            all[file.path] = Self.joined(all[file.path], file)
        }
        if !answer.made.isEmpty { made[turn, default: []].formUnion(answer.made) }
        // What an earlier command of the turn did is in the list already.
        if answer.missing || dropped || !answer.doubtful.subtracting(made[turn] ?? []).allSatisfy({ all[$0] != nil }) { missing.insert(turn) }
        guard all != before || heard || missing.contains(turn) != lacked else { return }
        found[turn] = all.isEmpty ? nil : all
        say(turn)
    }
    private func say(_ turn: String) { tell(files(in: turn), missing.contains(turn) || slow.values.contains(turn), turn) }
    /// A file that two commands of a turn changed. Nil for one that the first made and the second took away.
    static func joined(_ first: UndoOutside?, _ second: UndoOutside) -> UndoOutside? {
        guard let first else { return second }
        var both = second
        both.old = second.old ?? first.old
        switch (first.kind, second.kind) {
        case (.new, .deleted): return nil
        case (.new, _): both.kind = .new
        case (.deleted, .new): both.kind = .changed
        default: break
        }
        // The first is the chat's for certain, and the second made something else of it: then that may be anybody's.
        both.sure = second.sure || first.sure && both.kind == first.kind
        return both
    }
    /// The turn is over, or the program has gone.
    private func end() {
        // One whose question nobody answered has never run.
        let never = Set(asked.values.compactMap { running[$0]?.command.line })
        for run in running.values where !never.contains(run.command.line) { settle(run, atEnd: true) }
        for run in left { settle(run, atEnd: true) }
        if let turn { tidy(turn.id) }
        (running, asked, left, turn) = ([:], [:], [], nil)
        note()
    }
    /// A new file that isn't there at the turn's end is no change, whoever took it away: as in the project. A moved one is gone from where it was.
    private func tidy(_ turn: String) {
        open += 1
        last = Task { [weak self, last] in
            await last?.value
            let new = self?.found[turn]?.values.filter { $0.kind == .new || $0.old != nil }.map(\.path) ?? []
            let gone = new.isEmpty ? [] : await Self.gone(new)
            guard let self else { return }
            open -= 1
            guard !gone.isEmpty else { return }
            for path in gone {
                guard let file = found[turn]?.removeValue(forKey: path), let old = file.old else { continue }
                found[turn]?[old] = UndoOutside(path: old, kind: .deleted, sure: file.sure)
            }
            say(turn)
        }
    }
    @concurrent nonisolated private static func gone(_ paths: [String]) async -> [String] {
        var info = stat()
        return paths.filter { lstat($0, &info) != 0 && [ENOENT, ENOTDIR].contains(errno) }
    }
    /// What a turn of this run has changed so far, by path.
    func files(in turn: String) -> [UndoOutside] { found[turn]?.values.sorted { $0.path < $1.path } ?? [] }
    /// Forgets the turns that the chat has no more.
    func forget(but turns: Set<String>) {
        found = found.filter { turns.contains($0.key) }
        made = made.filter { turns.contains($0.key) }
        missing.formIntersection(turns)
        if turns.isEmpty { agents = [] }
    }
}
