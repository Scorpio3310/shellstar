import CoreServices
import Foundation
import Synchronization

// What a chat's commands have changed outside its project. macOS numbers what happens to files, and answers afterwards what has
// changed at a place since a number: so nothing is watched while a command runs. The number is noted at every moment at which the chat
// runs no command, and the question comes once one is over, about the places that it names alone (OutsidePlaces.swift).
//
// Whose change it was macOS doesn't say. A file counts as the chat's only where the command names it or a folder it lies in, where its
// own time says that it changed while the command ran, and where no other chat was at work there then. All else is "May be by this chat".

/// What macOS says of the files at some places.
enum OutsideEvents {
    struct Event: Sendable, Equatable {
        var path: String
        var flags: Int
        var id: UInt64
    }
    /// The number of the newest event.
    static var newest: UInt64 { FSEventsGetCurrentEventId() }
    /// How long after a write macOS knows of it for certain. Asked at once it had missed two of three (measured on macOS 26 and 27: from 0.05
    /// seconds on none of 60).
    static let settles: Duration = .milliseconds(250)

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
                    let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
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
                if flag & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagEventIdsWrapped) != 0 { return end(nil) }
                if let path = paths[index] as? String { state.events.append(Event(path: path, flags: flag, id: ids[index])) }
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
    /// What has happened at these places since the event of that number, and nowhere else. Nil when macOS can't say.
    static func since(_ id: UInt64, at places: [String], within limit: DispatchTimeInterval = .seconds(5)) async -> [Event]? {
        places.isEmpty ? [] : await Question().ask(id, places, within: limit)
    }
}

/// A command of a chat's, from the moment it may have begun.
struct OutsideCommand: Sendable {
    /// What tells a file from the one that lay there before. It is held for as long as the command runs, and written nowhere.
    struct Stamp: Equatable, Sendable {
        var number: UInt64, size: Int64, changed: Date
        init(_ info: stat) { (number, size, changed) = (UInt64(info.st_ino), info.st_size, OutsideCommand.date(info.st_mtimespec)) }
    }
    var line: String
    var folder: String?
    /// The newest event before anything of it can have happened, and as it was said: a harness may say a short one only when that is over.
    var since: UInt64
    var said: UInt64
    var began: Date
    var ended: Date?
    /// Nobody said that it ran before it was over.
    var late = false
    /// It goes on in the background, as the harness says.
    var goesOn = false
    var places = OutsidePlaces()
    /// The files at its places before it, and the places of which these are all.
    var there: [String: Stamp] = [:]
    var listed = Set<String>()
    /// The places where nothing was.
    var empty = Set<String>()

    /// How far a file's own time may lie before the word that a command began.
    static let early: TimeInterval = 0.5
    /// One that runs longer is a server or a watcher: what changes meanwhile in a folder it names may be the person's work.
    static let long: TimeInterval = 60
    /// No more files than this are looked up before a command.
    static let most = 5_000
    var lasts: Bool { late || (ended ?? Date()).timeIntervalSince(began) > Self.long }
    private var earliest: Date { began.addingTimeInterval(-Self.early) }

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

    /// Looks up its places and the files there, as it begins. One that it has made or replaced by then is known by its age.
    mutating func look(_ rules: OutsideRules) {
        places = OutsidePlaces.of(line, in: folder, rules, before: true)
        for place in places.all where !rules.guarded(place) {
            guard let info = Self.info(place) else { listed.insert(place); empty.insert(place); continue }
            guard let files = Self.isFolder(info) ? Self.files(in: place, rules, most: Self.most - there.count) : [place] else { continue }
            for file in files {
                guard let info = Self.info(file), Self.date(info.st_birthtimespec) < earliest else { continue }
                there[file] = Stamp(info)
                // Codex says a short command only as it is over: how the file was before nobody knows then, but that it was another.
                if Self.date(info.st_ctimespec) >= earliest { there[file]?.changed = .distantPast }
            }
            listed.insert(place)
        }
    }

    /// What changed at its places by what macOS says. `shared`: whether another chat was at work at a file meanwhile.
    func changes(_ events: [OutsideEvents.Event], _ rules: OutsideRules, shared: (String) -> Bool) -> [UndoOutside] {
        var flags: [String: (all: Int, last: UInt64)] = [:]
        for event in events where !rules.leftOut(event.path) && !rules.inside(event.path) && !rules.closed(event.path) {
            let old = flags[event.path] ?? (0, 0)
            flags[event.path] = (old.all | event.flags, max(old.last, event.id))
        }
        var found: [UndoOutside] = []
        func add(_ path: String, _ kind: UndoFile.Kind, old: String? = nil, sure: Bool = true) {
            guard let way = places.way(to: path) else { return }
            let known = switch way { case .file: true; case .folder: !lasts; case .script: false }
            found.append(UndoOutside(path: path, old: old, kind: kind, sure: sure && known && !shared(path)))
        }
        // What lies there now, with the files of a folder that got its name meanwhile: of those macOS says nothing.
        var now: [String: stat] = [:], carried = Set<String>(), gone = Set<String>()
        for (path, said) in flags {
            guard let info = Self.info(path) else { gone.insert(path); continue }
            if !Self.isFolder(info) { now[path] = info } else if said.all & kFSEventStreamEventFlagItemRenamed != 0, Self.date(info.st_ctimespec) >= earliest {
                for file in Self.files(in: path, rules, most: Self.most) ?? [] { now[file] = Self.info(file); carried.insert(file) }
            }
        }
        // The files from before that are at their place no more, by their numbers: one of them may lie elsewhere now.
        var left: [UInt64: String] = [:]
        for (path, stamp) in there where now[path] == nil && gone.contains(where: { Fence.within(path, $0) }) && Self.info(path) == nil { left[stamp.number] = path }
        for (path, info) in now.sorted(by: { $0.key < $1.key }) {
            // The file's own time says when anything of it changed last, its name too. Before the command that was somebody else. One that came
            // with its folder keeps its time.
            guard carried.contains(path) || Self.date(info.st_ctimespec) >= earliest else { continue }
            if let before = there[path] {
                // Only who may read it, or when it was read.
                if Stamp(info) != before { add(path, .changed) }
            } else if let old = left.removeValue(forKey: UInt64(info.st_ino)) {
                add(path, .changed, old: old)
            } else {
                let said = flags[path]?.all ?? 0, whole = listed.contains { Fence.within(path, $0) }
                let young = Self.date(info.st_birthtimespec) >= earliest
                let new = whole || young && said & kFSEventStreamEventFlagItemCreated != 0
                if new || said & kFSEventStreamEventFlagItemRenamed != 0 || Self.date(info.st_mtimespec) >= earliest { add(path, new ? .new : .changed) }
            }
        }
        for path in left.values { add(path, .deleted) }
        // What was gone as the command was looked at, or in a folder too large to be: made and taken away again, unless macOS never saw it made. Of a
        // file that is new for some seconds macOS says so still as it goes: then the command's words decide, which only took it away.
        for path in gone where there[path] == nil {
            guard let said = flags[path] else { continue }
            // Of a folder that is gone macOS says nothing more: nobody knows its files any more, if it went before anybody looked.
            if said.all & kFSEventStreamEventFlagItemIsDir != 0 {
                if empty.contains(path), places.taken.contains(path) { add(path, .deleted) }
                continue
            }
            guard said.all & kFSEventStreamEventFlagItemCreated == 0 || places.taken.contains(where: { Fence.within(path, $0) }),
                  said.all & (kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed) != 0 else { continue }
            // Nothing says when it went but the number: before the word that the command began, it may have been the person.
            add(path, .deleted, sure: said.last > self.said || places.way(to: path) == .file)
        }
        return found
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
    /// The whole list of a turn, each time it is another one.
    var tell: @MainActor (_ files: [UndoOutside], _ turn: String) -> Void = { _, _ in }
    private let rules: OutsideRules?, harness: String, chat = UUID(), company: OutsideCompany
    /// When the chat ran no command last, by macOS's count and by the clock.
    private var quiet = (id: UInt64(0), at: Date())
    private struct Run { var command: OutsideCommand; var turn: String; var stay: OutsideCompany.Stay; var look: Task<OutsideCommand, Never> }
    private var running: [String: Run] = [:]
    /// The commands of the turn that left something running, which are asked about once more at its end.
    private var left: [Run] = []
    private var found: [String: [String: UndoOutside]] = [:]
    /// The tool that a question is about, by the question.
    private var asked: [String: String] = [:]
    private var turn: (id: String, stay: OutsideCompany.Stay)?
    /// The last question: the next waits for its answer, so that what two commands did to one file is told in their order.
    private var last: Task<Void, Never>?
    /// The questions to macOS that are not answered yet, for the checks.
    private(set) var open = 0
    static let most = 1_000

    init(harness: String, folder: String, company: OutsideCompany = .shared, rules: OutsideRules? = nil) {
        self.harness = harness
        self.company = company
        self.rules = folder.isEmpty ? nil : rules ?? OutsideRules(project: folder)
    }

    /// An event of the harness's, once the transcript has it. `call`: a tool call by its id.
    func hear(_ event: ChatEvent, in turn: String?, call: (String) -> ChatToolCall?) {
        guard rules != nil, !event.piece || harness == "hermes" else { return }
        var event = event
        while case .child(_, let inner) = event { event = inner }
        switch event {
        // Hermes Agent's title is "echo new + 2 commands", and the command whole stands where its output comes.
        case .toolOutputDelta(let id, let text) where harness == "hermes" && text.hasPrefix("$ ") && !text.hasSuffix("…"):
            if let turn, let call = call(id), ChatToolWords.runs(call) { step(id, call, turn, String(text.dropFirst(2))) }
        case .turnStarted, .user: begin(turn)
        case .toolStarted(let id, _, _, _), .toolInput(let id, _), .toolUpdated(let id, _), .toolFinished(let id, _, _):
            // One that ran is a command to its end, whatever its harness calls it then.
            if let turn, let call = call(id), running[id] != nil || ChatToolWords.runs(call) { step(id, call, turn) }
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
    private func begin(_ id: String?) {
        guard let id, turn?.id != id, let rules else { return }
        let stay = OutsideCompany.Stay(chat, in: company)
        stay.at(OutsidePlaces(named: [rules.project]))
        turn = (id, stay)
        rest()
    }
    /// No command runs: what happens from here on is no work of one that is over.
    private func rest() { if running.isEmpty { quiet = (OutsideEvents.newest, Date()) } }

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
            rest()
        }
    }
    private func start(_ id: String, _ line: String, _ folder: String?, _ turn: String, late: Bool = false, again: Bool = false) {
        guard let rules else { return }
        let now = OutsideEvents.newest
        // While another command runs, `quiet` is from before that one: what that did is told from this one's by the files' own times.
        var command = OutsideCommand(line: line, folder: folder, since: again || quiet.id == 0 ? now : quiet.id, said: now, began: late ? quiet.at : Date(), late: late)
        // The same call, of which more is known now, began when it was first heard of.
        if !again, let first = running[id]?.command { (command.since, command.said, command.began, command.late) = (first.since, first.said, first.began, false) }
        let stay = OutsideCompany.Stay(chat, in: company)
        let look = Task.detached(priority: .userInitiated) { [command, rules] in
            var command = command
            command.look(rules)
            stay.at(command.places, since: command.began)
            return command
        }
        running[id] = Run(command: command, turn: turn, stay: stay, look: look)
    }
    /// Asks what a command has changed, a moment after it is over. `atEnd`: the turn is, and what the command left may have gone on until then.
    private func settle(_ run: Run, atEnd: Bool) {
        guard let rules else { return }
        open += 1
        last = Task { [weak self, company, chat, last] in
            try? await Task.sleep(for: OutsideEvents.settles)
            var command = await run.look.value
            (command.ended, command.goesOn) = (atEnd ? Date() : run.command.ended, run.command.goesOn)
            if atEnd { command.late = true }
            await last?.value
            let files = await Self.ask(command, rules, company, chat)
            guard let self else { return }
            open -= 1
            if !atEnd, command.places.leaves || command.goesOn, turn?.id == run.turn { left.append(run) }
            take(files, run.turn)
        }
    }
    @concurrent nonisolated private static func ask(_ command: OutsideCommand, _ rules: OutsideRules, _ company: OutsideCompany, _ chat: UUID) async -> [UndoOutside] {
        // By now a folder may be there that wasn't as the command began, and a script be another.
        var command = command
        let now = OutsidePlaces.of(command.line, in: command.folder, rules)
        command.places.named.formUnion(now.named)
        command.places.scripted.formUnion(now.scripted)
        guard !command.places.isEmpty, let events = await OutsideEvents.since(command.since, at: command.places.all), !events.isEmpty else { return [] }
        let others = company.others(than: chat, from: command.began, to: command.ended ?? Date())
        return command.changes(events, rules) { path in others.contains { $0.way(to: path) != nil } }
    }
    private func take(_ files: [UndoOutside], _ turn: String) {
        guard !files.isEmpty else { return }
        let before = found[turn] ?? [:]
        var all = before
        for file in files where all[file.path] != nil || all.count < Self.most {
            var file = file
            // One that the turn had made itself is new under its other name.
            if let old = file.old, let first = all[old], first.kind == .new { (file.kind, file.old, file.sure, all[old]) = (.new, nil, file.sure || first.sure, nil) }
            all[file.path] = Self.joined(all[file.path], file)
        }
        guard all != before else { return }
        found[turn] = all
        tell(self.files(in: turn), turn)
    }
    /// A file that two commands of a turn changed. Nil for one that the first made and the second took away.
    static func joined(_ first: UndoOutside?, _ second: UndoOutside) -> UndoOutside? {
        guard let first else { return second }
        var both = second
        both.sure = first.sure || second.sure
        both.old = second.old ?? first.old
        switch (first.kind, second.kind) {
        case (.new, .deleted): return nil
        case (.new, _): both.kind = .new
        case (.deleted, .new): both.kind = .changed
        default: break
        }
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
        rest()
    }
    /// A new file that isn't there at the turn's end is no change, whoever took it away: as in the project.
    private func tidy(_ turn: String) {
        open += 1
        last = Task { [weak self, last] in
            await last?.value
            let new = self?.found[turn]?.values.filter { $0.kind == .new }.map(\.path) ?? []
            let gone = new.isEmpty ? [] : await Self.gone(new)
            guard let self else { return }
            open -= 1
            guard !gone.isEmpty else { return }
            for path in gone { found[turn]?[path] = nil }
            tell(files(in: turn), turn)
        }
    }
    @concurrent nonisolated private static func gone(_ paths: [String]) async -> [String] {
        var info = stat()
        return paths.filter { lstat($0, &info) != 0 && [ENOENT, ENOTDIR].contains(errno) }
    }
    /// What a turn of this run has changed so far, by path.
    func files(in turn: String) -> [UndoOutside] { found[turn]?.values.sorted { $0.path < $1.path } ?? [] }
    /// Forgets the turns that the chat has no more.
    func forget(but turns: Set<String>) { found = found.filter { turns.contains($0.key) } }
}
