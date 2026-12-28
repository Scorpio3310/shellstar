import Foundation
import SQLite3
import Synchronization

/// What was said in the chats of every harness, kept so that it can be found: a second copy of the person's and the
/// models' words, in a database in the app's own folder, which only the person's account can read. It is there only
/// when the person asked for it, and its folder being there is what says so: nothing here makes it but `look` with
/// `make`, and `delete` takes the folder away.
///
/// It is made from the harnesses' own records (`ChatRecords`), one conversation at a time on a queue in the background,
/// each in one transaction: a stop, a crash or a full disk leaves whole conversations and goes on with the next. While
/// a chat works (`hold`) nothing is read. It holds no more than the records do: a conversation that is gone there goes
/// here with the next look, out of the file's free pages and its log too.
///
/// Questions are answered on a queue and a connection of their own, and a new one ends the one before. Every call is
/// safe from any thread.
final class ChatIndex: @unchecked Sendable {
    /// The way the database is laid out and its words are written. A file with another number, older or newer, is made
    /// again: it is only a copy, and is never carried over.
    static let layout = 100 + ChatWords.way
    /// With less free space than this on its disk nothing is added.
    static let room: Int64 = 2 << 30
    /// How often a record is begun and not finished, because the app went with it, before it is passed over.
    static let tries = 3
    /// How many places are weighed against each other as one types: the newest, when a word was said more often.
    static let weighed = 3000

    #if !TESTING
    /// Beside the network history. The checks have no standard folder: each names its own.
    static var standardFolder: URL { homeURL.appendingPathComponent("Library/Application Support/Shellstar/Search", isDirectory: true) }
    #endif
    static let name = "chats.sqlite"

    enum Trouble: Sendable, Equatable {
        /// The database cannot be read as one: only making it again helps.
        case damaged
        case lowDisk
        /// Its folder is not there any more: another copy of the app deleted it.
        case gone
    }
    struct Standing: Sendable, Equatable {
        var chats = 0
        var bytes: Int64 = 0
        /// Every record was looked at once.
        var made = false
        /// How far the first making is.
        var done = 0, of = 0
        var trouble: Trouble?
    }
    struct Answer: Sendable, Equatable {
        var typed = ""
        /// One for each chat, the best first.
        var hits: [ChatHit] = []
        /// How many chats there are in all.
        var chats = 0
        /// There were more places than were weighed: there may be more chats.
        var capped = false
    }

    let folder: URL
    var file: URL { folder.appendingPathComponent(ChatIndex.name) }
    private let places: ChatRecords.Places
    private let free: @Sendable (URL) -> Int64
    /// Pages the database may have. Only the checks set it, to fill it up.
    private let pages: Int?
    private let told: @Sendable (Standing) -> Void

    /// What is to be looked at: the app's folders and the conversations of its Chat view.
    private struct Wanted { var folders: [String], views: [ViewChat] }
    private struct Shared {
        var held = false, stopped = false, scheduled = false
        var wanted: Wanted?
        var ended: [ChatRecord] = []
        var standing = Standing()
    }
    private let shared = Mutex(Shared())

    /// The reading and writing. What follows is used on this queue only.
    private let work = DispatchQueue(label: "Shellstar.chats.index", qos: .utility)
    private var base: Base?
    private var lock: Int32 = -1
    /// How many chats there are and whether every record was looked at once, counted when that may have changed, not
    /// after each conversation: with a model in memory each question to the database can wait for the disk.
    private var counted: (chats: Int, made: Bool)?
    private var job: Job?
    private struct Job {
        var folders: ChatRecords.Folders
        /// Those that changed, and how many there are with those that did not.
        var records: [ChatRecord]
        var all: Int
        var next = 0
    }

    /// The questions, with a connection of their own.
    private let asks = DispatchQueue(label: "Shellstar.chats.asks", qos: .userInitiated)
    private var reader: Base?
    private let race = Race()

    /// Nothing is opened or made yet. `told` hears on the index's queue how it stands.
    init(folder: URL, places: ChatRecords.Places, free: @escaping @Sendable (URL) -> Int64 = ChatIndex.freeSpace, pages: Int? = nil,
         told: @escaping @Sendable (Standing) -> Void = { _ in }) {
        self.folder = folder
        self.places = places
        self.free = free
        self.pages = pages
        self.told = told
    }
    deinit {
        base?.close()
        reader?.close()
        if lock >= 0 { Darwin.close(lock) }
    }

    /// Whether there is one, which is whether the person turned it on.
    static func there(_ folder: URL) -> Bool {
        var info = stat()
        return stat(folder.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
    static func freeSpace(_ folder: URL) -> Int64 {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return max(values?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(values?.volumeAvailableCapacity ?? 0))
    }
    var standing: Standing { shared.withLock { $0.standing } }

    // MARK: Asked from outside

    /// Opens the index that is there and says how it stands, without a look at any record.
    func wake() {
        work.async { [self] in
            guard !shared.withLock({ $0.stopped }), open(make: false) else { return }
            count()
        }
    }
    /// Goes through the records of these folders: what is new or changed goes in, what is gone goes out. `make` makes
    /// the index when there is none, which only the person's own yes may do: at once, even while a chat works.
    func look(_ folders: [String], views: [ViewChat], make: Bool = false) {
        let wanted = Wanted(folders: folders, views: views)
        guard make else {
            shared.withLock { $0.wanted = wanted }
            return kick()
        }
        // It is there before anything is asked of it: a step that found none would take it for deleted.
        work.async { [self] in
            guard !shared.withLock({ $0.stopped }), open(make: true) else { return }
            count()
            shared.withLock { $0.wanted = wanted }
            kick()
        }
    }
    /// A turn of a chat ended: its conversation is read again, a moment later, when its harness has written it down.
    func ended(harness: String, session: String, folder: String, title: String) {
        guard Histories.readable.contains(harness), KeptChat.named(session) else { return }
        var record = ChatRecord(harness: harness, session: session, stamp: "", time: Date(), folder: folder)
        record.view = ChatRecords.About(folder: folder, title: title)
        shared.withLock { shared in
            shared.ended.removeAll { $0.key == record.key }
            shared.ended.append(record)
        }
        work.asyncAfter(deadline: .now() + 1) { [weak self] in self?.kick() }
    }
    /// While a chat works, nothing is read: the disk and the memory are the model's then. What is being read now, one
    /// conversation, is finished.
    func hold(_ held: Bool) {
        let was = shared.withLock { shared in defer { shared.held = held }; return shared.held }
        if was, !held { kick() }
    }
    /// A conversation that turned out to be gone is taken out at once.
    func forget(harness: String, session: String) {
        work.async { [self] in
            guard !shared.withLock({ $0.stopped }), open(make: false) else { return }
            attempt {
                try remove(harness: harness, session: session)
                try clean()
            }
            count()
        }
    }
    /// Quitting: what is being read is finished if that takes no longer than this, and is read again next time if not.
    func stop(within seconds: Double = 2) {
        shared.withLock { $0.stopped = true }
        race.next()
        let done = DispatchSemaphore(value: 0)
        work.async { [self] in
            asks.sync { closeReader() }
            close()
            done.signal()
        }
        _ = done.wait(timeout: .now() + seconds)
    }
    /// Deletes the index and its folder. False when it is still there. This object has none and makes none after.
    func delete() async -> Bool {
        shared.withLock { $0.stopped = true }
        race.next()
        return await withCheckedContinuation { done in
            work.async { [self] in
                asks.sync { closeReader() }
                close()
                done.resume(returning: ChatIndex.wipe(folder))
            }
        }
    }
    /// Makes a damaged index again from the records.
    func remake(_ folders: [String], views: [ViewChat]) {
        work.async { [self] in
            guard !shared.withLock({ $0.stopped }), ChatIndex.there(folder) else { return }
            asks.sync { closeReader() }
            close()
            ChatIndex.empty(folder)
            shared.withLock { $0.standing = Standing() }
            look(folders, views: views)
        }
    }
    /// Returns when nothing is left to do now. Only the checks wait for it.
    func settled() async {
        while true {
            let idle = await withCheckedContinuation { done in
                work.async { [self] in
                    done.resume(returning: shared.withLock { !$0.scheduled && ($0.held || $0.stopped || $0.wanted == nil && $0.ended.isEmpty && job == nil || $0.standing.trouble != nil) })
                }
            }
            if idle { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    // MARK: Deleting

    /// Empties the database's files before they go: another copy of the app may have them open, and what it holds open
    /// is on the disk until it lets go. The memory file has no words in it, only where the log's pages are, and another
    /// copy maps it: it is taken away as it is.
    private static func empty(_ folder: URL) {
        for ending in ["", "-wal", "-journal"] {
            let handle = Darwin.open(folder.appendingPathComponent(name + ending).path, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
            if handle >= 0 { ftruncate(handle, 0); Darwin.close(handle) }
        }
        for ending in ["", "-wal", "-journal", "-shm"] { unlink(folder.appendingPathComponent(name + ending).path) }
    }
    static func wipe(_ folder: URL) -> Bool {
        empty(folder)
        try? fm.removeItem(at: folder)
        return !fm.fileExists(atPath: folder.path)
    }

    // MARK: The steps

    private func kick() {
        let go = shared.withLock { shared in
            guard !shared.scheduled, !shared.stopped, !shared.held else { return false }
            shared.scheduled = true
            return true
        }
        if go { work.async { [self] in step() } }
    }
    /// One step of the work: the list of what there is, or one conversation. Between two of them it stops when asked.
    private func step() {
        let go = shared.withLock { shared in
            shared.scheduled = false
            return !shared.stopped && !shared.held
        }
        guard go else { return }
        if autoreleasepool(invoking: advance) { kick() }
    }
    /// True when there is more to do.
    private func advance() -> Bool {
        // The chat whose turn just ended first.
        if let ended = shared.withLock({ $0.ended.isEmpty ? nil : $0.ended.removeFirst() }) {
            // Without an index, or before it is made, the look that makes it finds this one too.
            if open(make: false), locked() { attempt { try again(ended) } }
            if job == nil { unlock() }
            count()
            return true
        }
        if let running = job, running.next > 0 || running.records.isEmpty, shared.withLock({ $0.wanted != nil }) { job = nil }
        guard let running = job else {
            guard let wanted = shared.withLock({ shared -> Wanted? in defer { shared.wanted = nil }; return shared.wanted }) else { return false }
            guard open(make: false) else { return false }
            // Another copy of the app is at it: this one only answers.
            guard locked() else { counted = nil; count(); return false }
            return attempt { try begin(wanted) }
        }
        guard running.next < running.records.count else {
            job = nil
            let done = attempt { try finish() }
            unlock()
            count()
            return done && shared.withLock { $0.wanted != nil || !$0.ended.isEmpty }
        }
        guard free(folder) >= ChatIndex.room else { trouble(.lowDisk); return false }
        let went = attempt { try take(running.records[running.next], running.folders) }
        guard went else { return false }
        job?.next += 1
        count()
        return true
    }

    /// Lists the records, takes out what is gone, and notes which are to be read.
    private func begin(_ wanted: Wanted) throws {
        guard let base else { return }
        // Another copy of the app may have been at it since.
        counted = nil
        // What was taken out before the app went is cleaned up now.
        try clean()
        let folders = ChatRecords.Folders(wanted.folders)
        let survey = ChatRecords.survey(folders, views: wanted.views, places: places) { shared.withLock { $0.stopped } }
        // A survey that was broken off knows nothing of what is gone.
        guard !shared.withLock({ $0.stopped }) else { return }
        let listed = Set(folders.paths), found = Dictionary(survey.records.map { ($0.key, $0) }) { first, _ in first }
        var stamps: [String: String] = [:]
        for (harness, session, folder, stamp) in try base.rows("SELECT harness, session, folder, stamp FROM chat", read: { ($0.text(0), $0.text(1), $0.text(2), $0.text(3)) }) {
            let key = harness + "/" + session
            if !listed.contains(folder) || found[key] == nil && !survey.untold(harness, folder) {
                try remove(harness: harness, session: session)
            } else {
                // One whose folder the look names differently now is read again.
                stamps[key] = found[key].map { $0.folder ?? folder } == folder ? stamp : nil
            }
        }
        for key in try base.rows("SELECT key FROM passed", read: { $0.text(0) }) where found[key] == nil {
            try base.run("DELETE FROM passed WHERE key = ?1", [.text(key)])
        }
        try clean()
        job = Job(folders: folders, records: survey.records.filter { stamps[$0.key] != $0.stamp }, all: survey.records.count)
        count()
    }
    private func finish() throws {
        try clean()
        try base?.run("INSERT OR REPLACE INTO meta(name, value) VALUES('made', 1)")
        counted = nil
        try base?.checkpoint()
    }
    /// The conversation of a turn that ended.
    private func again(_ ended: ChatRecord) throws {
        guard let folder = ended.folder, free(self.folder) >= ChatIndex.room,
              case .there(var record) = ChatRecords.look(ended.harness, ended.session, folder: folder, places: places) else { return }
        if job == nil { counted = nil }
        record.view = ended.view
        try take(record, ChatRecords.Folders([folder]))
        try clean()
    }

    /// Reads one conversation and puts it in. One that cannot be read is passed over until its record changes.
    private func take(_ record: ChatRecord, _ folders: ChatRecords.Folders) throws {
        guard let base else { return }
        // Whether a record that names its folder itself is one of the app's changes with the app's folders.
        let key = Value.text(record.key), stamp = Value.text(record.stamp + (record.folder == nil ? "#" + folders.mark : ""))
        let tried = try base.rows("SELECT tries FROM passed WHERE key = ?1 AND stamp = ?2", [key, stamp]) { $0.number(0) }.first ?? 0
        guard tried < ChatIndex.tries else { return }
        // Written down before it is read: should the app go with it, again and again, this record is the one.
        try base.run("INSERT OR REPLACE INTO passed(key, stamp, tries) VALUES(?1, ?2, ?3)", [key, stamp, .number(tried + 1)])
        guard let about = ChatRecords.about(record, folders), let said = ChatRecords.read(record, folder: about.folder, places: places) else {
            switch ChatRecords.look(record.harness, record.session, folder: record.folder, places: places) {
            case .unknown, .away:
                // A database that is being written just now. The next look asks again.
                return try base.run("DELETE FROM passed WHERE key = ?1", [key])
            case .gone:
                try remove(harness: record.harness, session: record.session)
                return try base.run("DELETE FROM passed WHERE key = ?1", [key])
            case .there:
                // Nothing of it is a chat, or nothing of it can be read: what the index had of it goes.
                try remove(harness: record.harness, session: record.session)
                return try base.run("UPDATE passed SET tries = ?2 WHERE key = ?1", [key, .number(Int64(ChatIndex.tries))])
            }
        }
        let pieces = ChatPiece.pieces(of: said.turns, folder: about.folder)
        let begun = pieces.first { $0.who == .person }.flatMap { Sessions.tidy($0.text) }
        let title = (about.title.isEmpty ? begun : Sessions.tidy(about.title).flatMap(ChatSecrets.masked)) ?? "Untitled chat"
        guard intact() else { return }
        try base.whole {
            try store(record, folder: about.folder, title: TerminalText.plain(title, limit: 300), pieces)
            try base.run("DELETE FROM passed WHERE key = ?1", [key])
        }
    }

    // MARK: The rows

    /// Puts a conversation in, and of one that is in already only what changed.
    private func store(_ record: ChatRecord, folder: String, title: String, _ pieces: [ChatPiece]) throws {
        guard let base else { return }
        let time = min(record.time, Date().addingTimeInterval(86_400))
        let known = try base.rows("SELECT 1 FROM chat WHERE harness = ?1 AND session = ?2", [.text(record.harness), .text(record.session)], read: { _ in 1 }).first != nil
        try base.run("""
            INSERT INTO chat(harness, session, folder, title, time, stamp, cut) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7)
            ON CONFLICT(harness, session) DO UPDATE SET folder = ?3, title = ?4, time = ?5, stamp = ?6, cut = ?7
            """, [.text(record.harness), .text(record.session), .text(folder), .text(title), .real(time.timeIntervalSince1970), .text(record.stamp),
                  .number(record.cut ? 1 : 0)])
        guard let chat = try base.rows("SELECT id FROM chat WHERE harness = ?1 AND session = ?2", [.text(record.harness), .text(record.session)],
                                       read: { $0.number(0) }).first else { return }
        struct Old { var id: Int64, at: Int, place: String, who: Int, text: String }
        let old = try base.rows("SELECT id, at, place, who, text FROM turn WHERE chat = ?1 ORDER BY at", [.number(chat)]) {
            Old(id: $0.number(0), at: Int($0.number(1)), place: $0.text(2), who: Int($0.number(3)), text: $0.text(4))
        }
        func same(_ a: Old, _ b: ChatPiece) -> Bool { a.who == b.who.rawValue && a.text.utf8.elementsEqual(b.text.utf8) }
        var start = 0
        while start < min(old.count, pieces.count), same(old[start], pieces[start]) { start += 1 }
        var end = 0
        while end < min(old.count, pieces.count) - start, same(old[old.count - 1 - end], pieces[pieces.count - 1 - end]) { end += 1 }
        try take(out: old[start ..< old.count - end].map { ($0.id, $0.text) })
        // The same words may have moved: a harness that began a new file of the conversation, or a reader that names its
        // blocks by their number.
        for (index, row) in Array(old[..<start].enumerated()) + old[(old.count - end)...].enumerated().map({ ($0.offset + pieces.count - end, $0.element) })
        where row.at != index || row.place != pieces[index].place {
            try base.run("UPDATE turn SET at = ?2, place = ?3 WHERE id = ?1", [.number(row.id), .number(Int64(index)), .text(pieces[index].place)])
        }
        for index in start ..< pieces.count - end {
            let piece = pieces[index], id = try number(for: min(piece.time ?? time, time))
            try base.run("INSERT INTO turn(id, chat, at, place, who, text) VALUES(?1, ?2, ?3, ?4, ?5, ?6)",
                         [.number(id), .number(chat), .number(Int64(index)), .text(piece.place), .number(Int64(piece.who.rawValue)), .text(piece.text)])
            try base.run("INSERT INTO words(rowid, text) VALUES(?1, ?2)", [.number(id), .text(ChatWords.written(piece.text))])
        }
        if !known { counted?.chats += 1 }
    }
    /// A piece's number says when it was said, so that the newest places of a common word are at hand without a sort:
    /// the second, with room for a million pieces in each.
    private static let shift: Int64 = 20
    private func number(for time: Date) throws -> Int64 {
        let first = Int64(min(max(time.timeIntervalSince1970, 1), 1e11)) << ChatIndex.shift
        let last = try base?.rows("SELECT MAX(id) FROM turn WHERE id BETWEEN ?1 AND ?2", [.number(first), .number(first + (1 << ChatIndex.shift) - 1)],
                                  read: { $0.optional(0) }).first ?? nil
        return last.map { $0 + 1 } ?? first
    }

    private func take(out rows: [(id: Int64, text: String)]) throws {
        guard let base, !rows.isEmpty else { return }
        for row in rows {
            // The words' table keeps no text: it is told what it was given.
            try base.run("INSERT INTO words(words, rowid, text) VALUES('delete', ?1, ?2)", [.number(row.id), .text(ChatWords.written(row.text))])
            try base.run("DELETE FROM turn WHERE id = ?1", [.number(row.id)])
        }
        try base.run("INSERT OR REPLACE INTO meta(name, value) VALUES('owed', 1)")
    }
    private func remove(harness: String, session: String) throws {
        guard let base, let chat = try base.rows("SELECT id FROM chat WHERE harness = ?1 AND session = ?2", [.text(harness), .text(session)],
                                                 read: { $0.number(0) }).first else { return }
        counted = nil
        try base.whole {
            try take(out: base.rows("SELECT id, text FROM turn WHERE chat = ?1", [.number(chat)]) { ($0.number(0), $0.text(1)) })
            try base.run("DELETE FROM chat WHERE id = ?1", [.number(chat)])
            try base.run("INSERT OR REPLACE INTO meta(name, value) VALUES('owed', 1)")
        }
    }

    /// After words were taken out: makes sure that they are nowhere in the files. `secure_delete` writes zeros over the
    /// rows, and FTS5's own over the words' lists. But FTS5 leaves a word that began a page of its lists in the table
    /// that says where each page begins (`words_idx`), whole: the lists are written anew, from what is left alone. To
    /// have it do so when they are one list already, they get a second one first. The log, which still has the pages as
    /// they were, is emptied last. Until all of that worked, `owed` stays, and the next look does it again.
    private func clean() throws {
        guard let base, try base.rows("SELECT 1 FROM meta WHERE name = 'owed'", read: { $0.number(0) }).first != nil else { return }
        try base.whole {
            try base.run("INSERT INTO words(rowid, text) VALUES(1, 'a')")
        }
        try base.whole {
            try base.run("INSERT INTO words(words) VALUES('optimize')")
            try base.run("INSERT INTO words(words, rowid, text) VALUES('delete', 1, 'a')")
        }
        try base.run("PRAGMA incremental_vacuum")
        guard try base.checkpoint() else { return }
        try base.run("DELETE FROM meta WHERE name = 'owed'")
        try base.checkpoint()
    }

    // MARK: The file

    /// Opens the database, and with `make` its folder. False when there is none or it cannot be opened.
    private func open(make: Bool) -> Bool {
        if base != nil {
            if intact() { return true }
            return false
        }
        if make {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard ChatIndex.there(folder) else { trouble(.gone); return false }
        chmod(folder.path, 0o700)
        var place = folder, kept = URLResourceValues()
        kept.isExcludedFromBackup = true
        try? place.setResourceValues(kept)
        guard free(folder) >= ChatIndex.room || fm.fileExists(atPath: file.path) else { trouble(.lowDisk); return false }
        for _ in 0 ..< 2 {
            do {
                // SQLite gives the log and its memory file the rights of the database.
                let handle = Darwin.open(file.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard handle >= 0 else { throw Fault(code: errno == ENOSPC ? SQLITE_FULL : SQLITE_CANTOPEN) }
                fchmod(handle, 0o600)
                Darwin.close(handle)
                let opened = try Base(file)
                base = opened
                let found = try opened.rows("PRAGMA user_version") { Int($0.number(0)) }.first ?? 0
                let empty = try opened.rows("SELECT COUNT(*) FROM sqlite_schema") { $0.number(0) }.first == 0
                if found != ChatIndex.layout, !empty {
                    // Another version of the app made it.
                    close()
                    ChatIndex.empty(folder)
                    continue
                }
                if empty { try opened.lay() }
                if let pages { try opened.run("PRAGMA max_page_count = \(pages)") }
                shared.withLock { if $0.standing.trouble != .lowDisk { $0.standing.trouble = nil } }
                return true
            } catch {
                close()
                fault(error)
                return false
            }
        }
        return false
    }
    /// Whether the file that is open is still the one in the folder. Another copy of the app may have deleted it: this
    /// one lets go of it then, and makes none. One that the other copy made since is taken up.
    private func intact() -> Bool {
        guard let base else { return false }
        if base.inPlace { return true }
        asks.sync { closeReader() }
        close()
        job = nil
        shared.withLock { $0.wanted = nil }
        if ChatIndex.there(folder) { return open(make: false) }
        trouble(.gone)
        return false
    }
    private func close() {
        base?.close()
        base = nil
        counted = nil
        job = nil
        unlock()
    }
    private func closeReader() {
        reader?.close()
        reader = nil
    }
    /// One copy of the app makes the index at a time.
    private func locked() -> Bool {
        if lock >= 0 { return true }
        let handle = Darwin.open(folder.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard handle >= 0 else { return false }
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(handle); return false }
        lock = handle
        return true
    }
    private func unlock() {
        guard lock >= 0 else { return }
        Darwin.close(lock)
        lock = -1
    }

    /// Runs what writes. False when it failed, and why is in the standing.
    @discardableResult private func attempt(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            shared.withLock { if $0.standing.trouble == .lowDisk { $0.standing.trouble = nil } }
            return base != nil
        } catch {
            // What was put in is out again.
            counted = nil
            fault(error)
            return false
        }
    }
    private func fault(_ error: any Error) {
        switch (error as? Fault)?.code ?? SQLITE_ERROR {
        case SQLITE_FULL: trouble(.lowDisk)
        // Another copy of the app writes just now. What was to be done is done with the next look.
        case SQLITE_BUSY, SQLITE_LOCKED: job = nil; unlock()
        default:
            // A file that went while it was open fails in ways of its own.
            let here = base?.inPlace ?? true
            asks.sync { closeReader() }
            close()
            trouble(here ? .damaged : ChatIndex.there(folder) ? nil : .gone)
        }
    }
    private func trouble(_ trouble: Trouble?) {
        let now = shared.withLock { shared -> Standing in
            shared.standing.trouble = trouble
            return shared.standing
        }
        told(now)
    }
    /// Counts what there is, and tells.
    private func count() {
        guard let base else { return }
        if counted == nil {
            counted = try? base.rows("SELECT COUNT(*), (SELECT value FROM meta WHERE name = 'made') FROM chat") { (Int($0.number(0)), $0.number(1) == 1) }.first
        }
        let bytes = ["", "-wal"].reduce(Int64(0)) { $0 + Int64(Histories.stamp(folder.appendingPathComponent(ChatIndex.name + $1))?.size ?? 0) }
        let now = shared.withLock { shared -> Standing in
            shared.standing.chats = counted?.chats ?? shared.standing.chats
            shared.standing.made = counted?.made ?? false
            shared.standing.bytes = bytes
            if let job {
                shared.standing.of = job.all
                shared.standing.done = job.all - job.records.count + job.next
            }
            return shared.standing
        }
        told(now)
    }

    // MARK: Questions

    /// Where the words were said, in these folders. Nil when another question came since: only the last one typed is
    /// answered, and the one before ends where it is. `all`: every place is weighed, which takes longer.
    /// `leaving`: the conversations that the person hid, by `ChatHit.id`. They are in no answer, and not counted.
    func find(_ typed: String, in folders: [String], most: Int = 5, all: Bool = false, leaving: Set<String> = []) async -> Answer? {
        await withCheckedContinuation { done in ask(typed, in: folders, most: most, all: all, leaving: leaving) { done.resume(returning: $0) } }
    }
    private func ask(_ typed: String, in folders: [String], most: Int, all: Bool, leaving: Set<String> = [], done: @escaping @Sendable (Answer?) -> Void) {
        let turn = race.next()
        asks.async { [self] in
            guard race.begin(turn), !shared.withLock({ $0.stopped }) else { return done(nil) }
            let answer = answer(typed, folders, most, all ? .max : ChatIndex.weighed, leaving)
            done(race.newest(turn) ? answer : nil)
        }
    }
    /// Nothing is asked any more.
    func quiet() { race.next() }

    private func answer(_ typed: String, _ folders: [String], _ most: Int, _ weighed: Int, _ leaving: Set<String>) -> Answer? {
        var answer = Answer(typed: typed)
        guard let question = ChatWords.question(typed) else { return answer }
        do {
            if reader?.inPlace == false { closeReader() }
            if reader == nil {
                guard fm.fileExists(atPath: file.path) else { return answer }
                reader = try Base(file, asking: race)
                // The file is there a moment before its tables are.
                guard try reader?.rows("PRAGMA user_version", read: { Int($0.number(0)) }).first == ChatIndex.layout else { closeReader(); return answer }
            }
            guard let reader else { return answer }
            let listed = Set(folders)
            let chats = try Set(reader.rows("SELECT id, folder, harness, session FROM chat") { ($0.number(0), $0.text(1), leaving.isEmpty ? "" : $0.text(2) + "/" + $0.text(3)) }
                .filter { listed.contains($0.1) && !leaving.contains($0.2) }.map(\.0))
            struct Found { var id: Int64, score: Double, chat: Int64 }
            var found = try reader.rows("""
                SELECT near.id, near.score, turn.chat FROM
                (SELECT rowid AS id, bm25(words) AS score FROM words WHERE words MATCH ?1 ORDER BY rowid DESC LIMIT ?2) AS near
                JOIN turn ON turn.id = near.id
                """, [.text(question), .number(Int64(weighed))]) { Found(id: $0.number(0), score: $0.real(1), chat: $0.number(2)) }
            answer.capped = found.count >= weighed
            found = found.filter { chats.contains($0.chat) }
            // The best first, and among those that are about as good the newest.
            let best = min(found.map(\.score).min() ?? 0, -1e-9)
            func rank(_ found: Found) -> Int { Int((1 - max(0, found.score / best)) * 4) }
            found.sort { (rank($0), -$0.id) < (rank($1), -$1.id) }
            var seen = Set<Int64>()
            found = found.filter { seen.insert($0.chat).inserted }
            answer.chats = found.count
            for place in found.prefix(most) {
                guard race.newest else { return nil }
                let hit = try reader.rows("""
                    SELECT chat.harness, chat.session, chat.folder, chat.title, chat.cut, turn.place, turn.who, turn.text,
                        (SELECT COUNT(*) FROM turn AS before WHERE before.chat = turn.chat AND before.at < turn.at AND before.who != ?2)
                    FROM turn JOIN chat ON chat.id = turn.chat WHERE turn.id = ?1
                    """, [.number(place.id), .number(Int64(ChatSaid.files.rawValue))]) { row -> ChatHit in
                    let text = row.text(7), who = ChatSaid(rawValue: Int(row.number(6))) ?? .model
                    return ChatHit(harness: row.text(0), session: row.text(1), folder: row.text(2), title: row.text(3),
                                   time: Date(timeIntervalSince1970: Double(place.id >> ChatIndex.shift)), cut: row.number(4) == 1, who: who,
                                   snippet: ChatSnippet.of(text, for: typed),
                                   place: ChatSpot(block: row.text(5), at: Int(row.number(8)), text: ChatSpot.start(of: text), files: who == .files))
                }.first
                if let hit { answer.hits.append(hit) }
            }
            return answer
        } catch {
            let code = (error as? Fault)?.code
            guard code != SQLITE_INTERRUPT else { return nil }
            let here = reader?.inPlace ?? true
            closeReader()
            if [SQLITE_CORRUPT, SQLITE_NOTADB].contains(code), here { work.async { [self] in close(); trouble(.damaged) } }
            return answer
        }
    }

    #if TESTING
    /// Asks all of these in order before the first is begun, and says what each was answered.
    func find(all typed: [String], in folders: [String]) async -> [Answer?] {
        await withCheckedContinuation { done in
            let answers = Mutex<[Answer?]>([])
            asks.suspend()
            for words in typed { ask(words, in: folders, most: 5, all: false) { answer in answers.withLock { $0.append(answer) } } }
            asks.async { done.resume(returning: answers.withLock { $0 }) }
            asks.resume()
        }
    }
    /// Puts conversations in that no harness has a record of.
    func put(_ made: [(record: ChatRecord, title: String, pieces: [ChatPiece])]) async -> Bool {
        await withCheckedContinuation { done in
            work.async { [self] in
                var went = open(make: false)
                if went { went = attempt { try base?.whole { for one in made { try store(one.record, folder: one.record.folder ?? "", title: one.title, one.pieces) } } } }
                count()
                done.resume(returning: went)
            }
        }
    }
    #endif
}

/// A place in a chat where the words were said: a row of the results.
struct ChatHit: Identifiable, Equatable, Sendable {
    var harness: String
    var session: String
    var folder: String
    /// Its harness's own name for it, and the person's, which goes before.
    var title: String
    var named: String?
    var name: String { named ?? title }
    /// When it was said, as far as the records tell, else when the chat was last at work.
    var time: Date
    /// The chat's beginning was too long ago to be read.
    var cut = false
    var who = ChatSaid.model
    var snippet = ChatSnippet()
    var place: ChatSpot

    var id: String { harness + "/" + session }
}

/// Where in a conversation a piece is, to be found again once the conversation is read.
struct ChatSpot: Equatable, Sendable {
    /// The Chat view's block it was in, by its id when it was read, and how many blocks with words came before it.
    var block: String
    var at = 0
    /// How it begins, as far as there is no secret in it.
    var text = ""
    /// It is the names of changed files, which ⌘F does not look through.
    var files = false

    static func start(of text: String) -> String {
        let start = String(text.prefix(400))
        return start.range(of: ChatSecrets.mark).map { String(start[..<$0.lowerBound]) } ?? start
    }
}

// MARK: SQLite

/// What SQLite answered instead of doing what it was asked.
private struct Fault: Error { var code: Int32 }

private enum Value {
    case text(String), number(Int64), real(Double)
}

/// Which question is the newest. SQLite asks it every so often whether to go on.
private final class Race: Sendable {
    private let asked = Atomic<Int>(0), running = Atomic<Int>(0)
    @discardableResult func next() -> Int { asked.add(1, ordering: .sequentiallyConsistent).newValue }
    func begin(_ turn: Int) -> Bool {
        running.store(turn, ordering: .sequentiallyConsistent)
        return newest
    }
    func newest(_ turn: Int) -> Bool { asked.load(ordering: .sequentiallyConsistent) == turn }
    var newest: Bool { newest(running.load(ordering: .sequentiallyConsistent)) }
}

/// A connection to the database, used on one queue. Its statements are made once.
private final class Base {
    private let handle: OpaquePointer
    private var made: [String: OpaquePointer] = [:]
    private let path: String
    private let inode: ino_t
    private var closed = false

    struct Row {
        let statement: OpaquePointer
        func text(_ column: Int32) -> String {
            guard let bytes = sqlite3_column_text(statement, column) else { return "" }
            return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
        }
        func number(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func optional(_ column: Int32) -> Int64? { sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : number(column) }
    }

    /// Opens a file that is there. With `asking` the connection only reads, and gives up a question that is not the
    /// newest any more.
    init(_ file: URL, asking race: Race? = nil) throws {
        // Never through a link in the file's place. SQLite's own NOFOLLOW refuses a home folder that is reached by one too.
        var info = stat(), opened: OpaquePointer?
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Fault(code: SQLITE_CANTOPEN) }
        let code = sqlite3_open_v2(file.path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        guard code == SQLITE_OK, let opened else { sqlite3_close(opened); throw Fault(code: code & 0xFF) }
        handle = opened
        path = file.path
        inode = info.st_ino
        sqlite3_busy_timeout(opened, 3000)
        do {
            if let race {
                try run("PRAGMA query_only = ON")
                sqlite3_progress_handler(opened, 2000, { context in
                    guard let context else { return 0 }
                    return Unmanaged<Race>.fromOpaque(context).takeUnretainedValue().newest ? 0 : 1
                }, Unmanaged.passUnretained(race).toOpaque())
            } else {
                // Before the first table: what is taken out gives its room back.
                try run("PRAGMA auto_vacuum = INCREMENTAL")
                try run("PRAGMA journal_mode = WAL")
                try run("PRAGMA synchronous = NORMAL")
                try run("PRAGMA secure_delete = ON")
                // Nothing of it goes into a temporary file.
                try run("PRAGMA temp_store = MEMORY")
            }
        } catch {
            close()
            throw error
        }
    }
    deinit { close() }
    func close() {
        guard !closed else { return }
        closed = true
        for statement in made.values { sqlite3_finalize(statement) }
        made = [:]
        sqlite3_close(handle)
    }
    /// Whether the file under the database's name is the one that is open.
    var inPlace: Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_ino == inode
    }

    /// The tables. The words' table keeps only the words, not the text a second time.
    func lay() throws {
        try whole {
            try run("""
                CREATE TABLE chat(id INTEGER PRIMARY KEY, harness TEXT NOT NULL, session TEXT NOT NULL, folder TEXT NOT NULL, title TEXT NOT NULL,
                    time REAL NOT NULL, stamp TEXT NOT NULL, cut INTEGER NOT NULL, UNIQUE(harness, session));
                CREATE TABLE turn(id INTEGER PRIMARY KEY, chat INTEGER NOT NULL, at INTEGER NOT NULL, who INTEGER NOT NULL, place TEXT NOT NULL,
                    text TEXT NOT NULL);
                CREATE INDEX turn_chat ON turn(chat, at);
                CREATE TABLE passed(key TEXT PRIMARY KEY, stamp TEXT NOT NULL, tries INTEGER NOT NULL) WITHOUT ROWID;
                CREATE TABLE meta(name TEXT PRIMARY KEY, value INTEGER NOT NULL) WITHOUT ROWID;
                CREATE VIRTUAL TABLE words USING fts5(text, content = '', tokenize = 'unicode61 remove_diacritics 2');
                INSERT INTO words(words, rank) VALUES('secure-delete', 1);
                PRAGMA user_version = \(ChatIndex.layout);
                """)
        }
    }

    /// Several statements without values, one after another.
    func run(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw Fault(code: code & 0xFF) }
    }
    func run(_ sql: String, _ values: [Value]) throws {
        _ = try rows(sql, values) { _ in 0 }
    }
    func rows<T>(_ sql: String, _ values: [Value] = [], read: (Row) -> T) throws -> [T] {
        let statement = try prepared(sql)
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        // SQLite copies the text, so it need not outlive the call.
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            let code = switch value {
            case .number(let number): sqlite3_bind_int64(statement, place, number)
            case .real(let real): sqlite3_bind_double(statement, place, real)
            // With its length: a text may have a zero in it.
            case .text(var text): text.withUTF8 { bytes in
                bytes.withMemoryRebound(to: CChar.self) { sqlite3_bind_text(statement, place, $0.baseAddress ?? UnsafePointer(bitPattern: 1), Int32($0.count), transient) }
            }
            }
            guard code == SQLITE_OK else { throw Fault(code: code & 0xFF) }
        }
        var result: [T] = [], code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            result.append(read(Row(statement: statement)))
            code = sqlite3_step(statement)
        }
        guard code == SQLITE_DONE else { throw Fault(code: code & 0xFF) }
        return result
    }
    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let known = made[sql] { return known }
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK, let statement else { sqlite3_finalize(statement); throw Fault(code: code & 0xFF) }
        made[sql] = statement
        return statement
    }
    /// All of it or nothing.
    func whole(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            // A full disk ends the transaction by itself.
            if sqlite3_get_autocommit(handle) == 0 { try? run("ROLLBACK") }
            throw error
        }
    }
    /// Writes the log into the database and empties it. False when another copy of the app is reading.
    @discardableResult func checkpoint() throws -> Bool {
        try rows("PRAGMA wal_checkpoint(TRUNCATE)") { $0.number(0) == 0 }.first ?? false
    }
}
