import Foundation
import IOKit.ps

// Run Later: a list of tasks that the app works through while nobody is there, each as a chat of its own in a worktree of
// its own, and that says in the morning what came of each.
//
// This file has the values: a task and what came of it, the list and its file, what a task needs before it may start, and
// the two plain machines that say when a task is over (`LaterWatch`) and when the whole list is (`LaterNight`). They do
// nothing and ask nothing, so that the checks drive a whole night through them. `RunLaterRunner.swift` does what they
// say, and `RunLaterSheet.swift` draws it.
//
// Nobody sees it run, so these rules hold for every task:
//  - It starts only in a project whose chats are kept to their folder without questions, which the person chose; and its
//    message goes only once macOS has said that the very process it goes to is kept (`LaterProof`).
//  - A question it asks is never answered for the person: the task waits, and the list says so.
//  - "Passed its check" is said only of a check that ran after the last change, passed, and whose tests the task left alone.
//  - It ends: by itself, by its time, in circles after it was told so once (OneMoreTry.swift), or with the list. After a quit or a
//    crash nothing starts by itself.
//  - Nothing is committed, merged, pushed or removed.

// MARK: A task

struct LaterTask: Identifiable, Equatable, Sendable, Codable {
    var id = UUID()
    /// The project's folder. The task works in a copy of it (`work`), never there.
    var folder: String
    var message: String
    var files: [KeptComposer.File] = []
    var harness: String
    var model: String
    /// The engine it runs on: what tells it from the others (`Engine.identity`), and its name.
    var engine: String
    var engineName: String
    var added = Date()
    var state = State.waiting
    /// Where it works, once it has a worktree.
    var work: Work?

    enum State: Equatable, Sendable, Codable {
        case waiting
        case running(since: Date)
        case over(LaterResult)
    }
    struct Work: Equatable, Sendable, Codable {
        /// The worktree, and the project's folder in it, which is another one where the project is a part of its repository.
        var top: String
        var folder: String
        var branch: String
        /// The commit it was made from.
        var base: String
        /// The conversation, by its harness's own name for it.
        var session: String?
        /// A message went to a harness there. One that nothing ran in serves the task's next try.
        var used = false
    }

    var waiting: Bool { state == .waiting }
    var running: Bool { if case .running = state { true } else { false } }
    var result: LaterResult? { if case .over(let result) = state { result } else { nil } }
    /// What it is called in the list and the sidebar: its message's first line, as a chat is.
    var name: String {
        let line = message.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        let plain = TerminalText.plain(line ?? "", limit: 120)
        return plain.isEmpty ? "Untitled" : plain
    }
    var project: String { Project(path: folder).name }

    /// Whether the app could have written it. One that it could not have is no task: nothing of it runs.
    var sound: Bool {
        folder.hasPrefix("/") && printable(folder) && !message.allSatisfy(\.isWhitespace) && message.count <= KeptComposer.longest
            && Harness.valid(harness) && (model.isEmpty || printable(model) && !model.hasPrefix("-")) && model.count <= 300
            && files.count <= 100 && files.allSatisfy { ($0.path.isEmpty || $0.path.hasPrefix("/") && printable($0.path)) && ($0.copy.map { $0.hasPrefix("/") && printable($0) } ?? true) }
            && (work.map { $0.top.hasPrefix("/") && printable($0.top) && Fence.within($0.folder, $0.top) && printable($0.folder)
                    && Git.names(branch: $0.branch) && ($0.session.map(KeptChat.named) ?? true) } ?? true)
    }

    /// The line that goes with every task's message.
    static let alone = "Nobody can answer questions. Decide yourself, and say at the end what you assumed."
    var words: String { message.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + Self.alone }

    /// Its files as the worktree has them. A file of the project's would be out of the task's reach in the project's own
    /// folder, and an edit there would be of the wrong copy. One that is not in the last commit goes as the copy that was made
    /// of it when the task was added.
    func files(in work: Work) -> [KeptComposer.File] {
        files.map { file in
            guard file.path.hasPrefix(folder + "/") else { return file }
            let there = work.folder + file.path.dropFirst(folder.count)
            guard let path = [there, file.copy].compactMap({ $0 }).first(where: fm.fileExists) else { return file }
            var file = file
            file.path = path
            return file
        }
    }

    /// Names for its branch, the best first: `later/fix-the-coupon-test`, and with a number where that is taken.
    var branches: [String] {
        var short = ""
        for word in Git.slug(name.lowercased()).split(separator: "-") {
            guard short.isEmpty || short.count + word.count < 40 else { break }
            short += (short.isEmpty ? "" : "-") + word.prefix(40)
        }
        while let last = short.last, last == "." || last == "-" { short.removeLast() }
        if short.isEmpty || !Git.names(branch: "later/" + short) { short = "task" }
        return (1 ... 200).map { "later/" + short + ($0 == 1 ? "" : "-\($0)") }
    }
}

// MARK: What came of it

/// Why a task could not start, or was ended by something that is not its own. Two in a row that are the same end the list.
enum LaterFault: Error, Equatable, Sendable, Codable {
    /// macOS did not say that the harness's process is kept to the folder.
    case fence
    /// The list says that the internet is blocked, and it was not.
    case online
    case engine(String)
    /// The harness did not start, and why where that is known.
    case start(String, String?)
    /// git's words for a worktree that could not be made.
    case worktree(String)
    /// The turn ended in an error, in the harness's words.
    case turn(String?)
    /// The harness's program went away in the middle.
    case ended(String)
    /// Other chats had the engine for that many hours.
    case busy(Int)
    /// Its worktree is not one that the person's yes for the project covers (`LaterTrust`), and why.
    case trust(String)

    var words: String {
        switch self {
        case .fence: "it could not be kept to its folder"
        case .online: "it could not be kept off the internet"
        case .engine(let name): "\(name) does not answer"
        case .start(let name, let why): "\(name) did not start" + Self.more(why)
        case .worktree(let why): "it has no worktree" + Self.more(why)
        case .turn(let why): Self.plain(why).map { $0 } ?? "the turn ended in an error"
        case .ended(let name): "\(name) ended by itself"
        case .busy(let hours): "the engine was busy for \(hours) h"
        case .trust(let why): Self.plain(why) ?? "its folder is not trusted"
        }
    }
    private static func plain(_ text: String?) -> String? {
        let plain = TerminalText.plain(text ?? "", limit: 160).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return plain.isEmpty ? nil : plain
    }
    private static func more(_ why: String?) -> String { plain(why).map { ": " + $0 } ?? "" }

    /// The same trouble, which the next task would most likely meet as well. Words with a number in them, as a time or a
    /// request's id, are compared without it.
    func same(as other: LaterFault) -> Bool {
        switch (self, other) {
        case (.fence, .fence), (.online, .online), (.busy, .busy), (.worktree, .worktree): true
        case (.engine(let a), .engine(let b)), (.ended(let a), .ended(let b)), (.start(let a, _), .start(let b, _)): a == b
        case (.turn(let a), .turn(let b)): a?.filter { !$0.isNumber } == b?.filter { !$0.isNumber }
        default: false
        }
    }
}

/// Why the whole list stopped before its end.
enum LaterStop: Equatable, Sendable, Codable {
    case person
    /// On its battery, below `LaterMac.leastCharge`, and since when. Nil: it was so from the start.
    case unplugged(Date?)
    case hot(Date)
    case full(Date)
    /// Two tasks in a row met the same trouble.
    case fault(LaterFault)
    /// A program that nothing ends would work on beside the next task.
    case unended(String)
    /// What can't be written down is not begun: after a crash nobody could say what ran.
    case unsaved
    /// The app quit, or crashed.
    case closed

    func words(_ clock: LaterClock = LaterClock()) -> String {
        switch self {
        case .person: "you stopped the list"
        case .unplugged(let since): since.map { "the Mac was unplugged at " + clock.time($0) } ?? "the Mac was not on its charger"
        case .hot(let date): "the Mac got too hot at " + clock.time(date)
        case .full(let date): "the Mac had less than \(LaterMac.leastSpace / 1_000_000_000) GB free at " + clock.time(date)
        case .fault(let fault): fault.words
        case .unended(let name): "\(name) could not be ended"
        case .unsaved: "the list could not be saved"
        case .closed: "\(appName) was closed"
        }
    }
}

/// What came of a task, and what the list says of it in the morning.
struct LaterResult: Equatable, Sendable, Codable {
    enum Kind: Equatable, Sendable, Codable {
        /// The project's check ran after the last change and passed, and the task changed none of its tests. The only one
        /// that says so.
        case passed
        case testsChanged
        /// The check ended well, and something speaks against it: why.
        case doubtful(String)
        /// Done, and no check says whether it works. With the reason, where the project has a check.
        case unchecked(String?)
        case failing(tries: Int, same: Bool)
        case asks
        /// It asked, and its program went with the app before anybody answered.
        case unanswered
        case late(minutes: Int)
        case circles(String)
        /// Its last tool call stands in the reply as text, once more: nothing of it ran.
        case unrun
        case nothing
        /// The person wrote in the chat, or answered it: it is theirs since.
        case yours
        /// The person stopped the task, or closed its chat.
        case stopped
        /// It ran as the app quit or crashed.
        case interrupted
        case fault(LaterFault)
        /// It was at work as the whole list stopped.
        case halted(LaterStop)
        case unstarted(Unstarted)
    }
    enum Unstarted: Equatable, Sendable, Codable {
        case fault(LaterFault)
        case halted(LaterStop)
        /// What the task needs was no longer there when its turn came, as a sentence.
        case needs(String)
    }
    /// A time the Mac slept while the task was at work.
    struct Sleep: Equatable, Sendable, Codable { var from: Date, to: Date }
    enum Tone: Equatable, Sendable { case good, plain, warning, bad, quiet }
    enum Action: Equatable, Sendable, Hashable, CaseIterable {
        case review, commit, open, runAgain
        var title: String {
            switch self { case .review: "Review"; case .commit: "Commit…"; case .open: "Open"; case .runAgain: "Run Again" }
        }
    }

    var kind: Kind
    /// How many files differ from the commit it began on. Nil when that is not known.
    var files: Int?
    /// How long it was at work, without what it waited and the Mac slept.
    var seconds: TimeInterval = 0
    var ended = Date()
    var slept: [Sleep] = []
    /// What it asked, or the end of what the failed check printed. The chat has both only until the app quits.
    var note: String?
    /// Why it had to ask: something of it was not kept to its folder.
    var because: String?
    /// What it was told once, and went on.
    var told: [AloneTold]?

    /// The last lines a failed check printed, as plain text.
    static func tail(_ output: String) -> String? {
        let lines = output.split(separator: "\n").map { TerminalText.plain(String($0), limit: 200) }.filter { !$0.allSatisfy(\.isWhitespace) }
        return lines.isEmpty ? nil : lines.suffix(20).joined(separator: "\n")
    }
    /// The two of them that say most: a test runner's very last lines are often brackets. Without any such, the last two.
    static func telling(_ tail: String) -> String {
        let lines = tail.split(separator: "\n"), found = lines.filter { line in
            let line = line.lowercased()
            return ["fail", "error", "expected", "actual", "assert"].contains { line.contains($0) }
        }
        return (found.isEmpty ? lines : found).suffix(2).joined(separator: "\n")
    }

    var tone: Tone {
        switch kind {
        case .passed: .good
        case .unchecked: .plain
        case .failing: .bad
        case .testsChanged, .doubtful, .asks, .unanswered, .late, .circles, .unrun, .interrupted, .fault, .halted: .warning
        case .nothing, .yours, .stopped, .unstarted: .quiet
        }
    }
    var actions: [Action] {
        switch kind {
        case .passed, .unchecked: [.review, .commit]
        case .testsChanged, .doubtful: [.review]
        case .failing, .asks, .circles, .nothing, .yours: [.open]
        case .unanswered, .late, .unrun, .stopped, .interrupted, .fault, .halted: [.open, .runAgain]
        case .unstarted: [.runAgain]
        }
    }

    /// "Passed its check · 4 files · 22 min".
    func words(_ clock: LaterClock = LaterClock()) -> String {
        switch kind {
        case .passed: facts("Passed its check")
        case .testsChanged: facts("Passed, but tests changed")
        case .doubtful(let why): facts("Passed, but " + why)
        case .unchecked(let why): facts("Done, not checked" + (why.map { ": " + $0 } ?? ""))
        case .failing(let tries, let same):
            facts(same ? "Still failing: the same failure twice" : tries == 0 ? "Its check fails" : "Still failing after \(tries) \(tries == 1 ? "try" : "tries")")
        case .asks: "Waits for your answer"
        case .unanswered: "Stopped with a question nobody answered"
        case .late(let minutes): "Stopped after " + LaterClock.length(TimeInterval(minutes * 60))
        case .circles(let what): "Stopped: " + what
        case .unrun: "Stopped: " + AloneSlip.unrunEnd
        case .nothing: "Changed nothing"
        case .yours: "You went on with it"
        case .stopped: "You stopped it"
        case .interrupted: "Interrupted"
        case .fault(let fault): "Stopped: " + fault.words
        case .halted(let stop): "Stopped: " + stop.words(clock)
        case .unstarted(.fault(let fault)): "Not started: " + fault.words
        case .unstarted(.halted(let stop)): "Not started: " + stop.words(clock)
        case .unstarted(.needs(let why)): "Not started: " + why
        }
    }
    /// The same without its figures, where there is little room.
    var head: String { words().components(separatedBy: " · ")[0] }
    private func facts(_ head: String) -> String {
        [head, files.map { $0 == 1 ? "1 file" : "\($0) files" }, LaterClock.length(seconds)].compactMap { $0 }.joined(separator: " · ")
    }
    /// "The Mac slept from 02:10 to 07:30".
    func sleeping(_ clock: LaterClock = LaterClock()) -> String? {
        guard !slept.isEmpty else { return nil }
        return "The Mac slept from " + slept.map { clock.time($0.from) + " to " + clock.time($0.to) }.joined(separator: " and from ")
    }

    /// What a turn that ended by itself came to. `changed`: the files that differ from the commit the task began on, nil
    /// when that could not be told, and then nothing is promised.
    static func of(_ rest: LaterSight.Rest, changed: [String]?, folder: String) -> Kind {
        switch rest.stop {
        case .cancelled: return .stopped
        case .error(let why): return .fault(.turn(why))
        case .maxTokens: return .fault(.turn("the answer reached the longest the model may write"))
        case .refusal: return .fault(.turn("the model refused"))
        // It meant to go on, whatever its check says of what it did before.
        case .endTurn where AloneSlip.of(rest) == .unrun: return .unrun
        case .endTurn: break
        }
        if changed?.isEmpty == true { return .nothing }
        guard let run = rest.check else { return .unchecked(rest.unchecked) }
        switch run.state {
        case .passed:
            // The chat's own record of the tests it touched, and all that differs now: one of the two is enough.
            let tests = changed.map { CheckTests.among($0, folder: folder, command: run.check.command) }
            if !run.tests.isEmpty || tests?.isEmpty == false { return .testsChanged }
            if let detail = run.contradicted ? run.detail : nil { return .doubtful(Self.printed(detail)) }
            guard changed != nil else { return .doubtful("what it changed is not known") }
            return run.clean ? .passed : .doubtful("its output speaks against it")
        case .failed: return .failing(tries: rest.tries, same: rest.same)
        case .running: return .unchecked("the check had not ended")
        case .late, .missing, .unstarted, .stopped:
            return .unchecked(run.words.prefix(1).lowercased() == run.words.prefix(1) ? run.words : run.words.prefix(1).lowercased() + run.words.dropFirst())
        }
    }
    /// The part of `CheckRun.detail` that says what was printed.
    private static func printed(_ detail: String) -> String {
        detail.firstMatch(of: /“(.+)”/).map { "it printed “\($0.1)”" } ?? "its output speaks against it"
    }
}

/// Times as the list says them.
struct LaterClock: Sendable {
    var calendar = Calendar.current
    var locale = Locale.current

    /// "02:10", as this Mac's clock shows it. `Date.FormatStyle` would say 2:10.
    func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
    /// "Today at 23:00", "Tomorrow at 01:00".
    func day(_ date: Date, now: Date) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return (days <= 0 ? "Today at " : "Tomorrow at ") + time(date)
    }
    /// Whole minutes and never none: "22 min", "1 h", "1 h 5 min".
    static func length(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        guard minutes >= 60 else { return "\(minutes) min" }
        return "\(minutes / 60) h" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
    }
    /// "1st", "2nd", "3rd", "11th".
    static func ordinal(_ number: Int) -> String {
        let end = (11 ... 13).contains(number % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][number % 10] ?? "th"
        return "\(number)" + end
    }
}

// MARK: The list

/// How the list runs, chosen for the whole of it.
struct LaterSettings: Equatable, Sendable, Codable {
    /// The hour it starts at, or nil: as soon as Start is pressed.
    var hour: Int? = LaterSettings.standardHour
    /// How long each task may work.
    var minutes = 60
    /// Off: as the project has it.
    var blocked = true

    static let standardHour = 23
    static let limits = [30, 60, 120, 240]
    /// The hours that are offered: the evening's and the night's.
    static let hours = Array(18 ... 23) + Array(0 ... 6)

    init(hour: Int? = LaterSettings.standardHour, minutes: Int = 60, blocked: Bool = true) {
        self.hour = hour
        self.minutes = minutes
        self.blocked = blocked
    }
    /// What makes no sense in the file is what it is without one. Internet is open only where it says so.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let hour = try? values.decodeIfPresent(Int.self, forKey: .hour), minutes = try? values.decode(Int.self, forKey: .minutes)
        self.init(hour: hour.flatMap { Self.hours.contains($0) ? $0 : Self.standardHour },
                  minutes: minutes.flatMap { Self.limits.contains($0) ? $0 : nil } ?? 60, blocked: (try? values.decode(Bool.self, forKey: .blocked)) ?? true)
    }

    /// The next moment this Mac's clock shows that hour. Where the clock skips it that night, the first after it.
    static func next(_ hour: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, second: 0), matchingPolicy: .nextTime)
    }
    /// The hours to choose from, the next one first.
    static func choices(now: Date, calendar: Calendar = .current) -> [(hour: Int, date: Date)] {
        hours.compactMap { hour in next(hour, after: now, calendar: calendar).map { (hour, $0) } }.sorted { $0.date < $1.date }
    }
}

/// The list, as it is kept in `run-later.json`.
struct LaterList: Equatable, Sendable, Codable {
    var tasks: [LaterTask] = []
    var settings = LaterSettings()
    /// When it starts by itself. Only while the app runs that was told so.
    var armed: Date?
    /// The tasks of the run that is under way. Nil while none is.
    var night: [UUID]?
    /// How the last run ended, or why it never began, until the next one.
    var word: Word?
    /// What the window says of a run that ended with nobody there, in the notification's words, until the list has been
    /// looked at. Also after a quit or a crash.
    var news: String?
    /// "Run Later is done: 3 of 5 passed their check", "Run Later stopped: Shellstar was closed", "Run Later did not start at …".
    static func news(_ title: String, _ text: String) -> String {
        let text = text.hasSuffix(".") ? String(text.dropLast()) : text
        if text.hasPrefix("It ") { return title + text.dropFirst(2) }
        return title + (text.hasPrefix("Stopped") ? " " : ": ") + text.prefix(1).lowercased() + text.dropFirst()
    }

    enum Word: Equatable, Sendable, Codable {
        /// It stopped, after so many tasks.
        case stopped(LaterStop, after: Int)
        /// It was to start then, and did not: the app was closed, or the Mac asleep.
        case missed(Date, closed: Bool)
        /// The file could not be read. What it had is beside it under another name.
        case damaged

        func words(_ clock: LaterClock = LaterClock()) -> String {
            switch self {
            case .stopped(let stop, 0): "Stopped: " + stop.words(clock)
            case .stopped(let stop, let count): "Stopped after \(count == 1 ? "1 task" : "\(count) tasks"): " + stop.words(clock)
            case .missed(let date, let closed): "It did not start at \(clock.time(date)): " + (closed ? "\(appName) was closed." : "the Mac was asleep.")
            case .damaged: "The list could not be read, and was set aside. Add your tasks again."
            }
        }
    }

    init(tasks: [LaterTask] = [], settings: LaterSettings = LaterSettings()) {
        self.tasks = tasks
        self.settings = settings
    }

    var busy: Bool { night != nil }
    var waiting: [LaterTask] { tasks.filter(\.waiting) }
    var finished: [LaterTask] { tasks.filter { $0.result != nil } }
    /// A task's place among those that wait, from 1.
    func place(_ id: UUID) -> Int? { waiting.firstIndex { $0.id == id }.map { $0 + 1 } }
    /// The second line of a waiting task's row in the sidebar: "Later, 2nd", and "Later, next" while the list runs.
    func line(_ id: UUID) -> String? {
        place(id).map { busy && $0 == 1 ? "Later, next" : "Later, " + LaterClock.ordinal($0) }
    }
    subscript(id: UUID) -> LaterTask? {
        get { tasks.first { $0.id == id } }
        set {
            guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
            if let newValue { tasks[index] = newValue } else { tasks.remove(at: index) }
        }
    }

    /// "3 of 5 passed their check": those that passed, of all that have ended. One that passed with other tests has not.
    static func count(_ tasks: [LaterTask]) -> String {
        let over = tasks.compactMap(\.result), passed = over.count { $0.kind == .passed }
        return "\(passed) of \(over.count) passed \(over.count == 1 ? "its" : "their") check"
    }

    /// The list as the app finds it when it starts. Whatever ran or was to run did so in another process: nothing goes on
    /// by itself.
    func recovered() -> LaterList {
        var list = self
        let ran = night.map { night in tasks.count { night.contains($0.id) && $0.result != nil } } ?? 0
        for index in list.tasks.indices {
            if list.tasks[index].running {
                list.tasks[index].state = .over(LaterResult(kind: .interrupted))
            } else if var result = list.tasks[index].result, result.kind == .asks {
                // The program that asked is gone, and with it the card to answer on.
                result.kind = .unanswered
                list.tasks[index].state = .over(result)
            } else if list.tasks[index].waiting, night?.contains(list.tasks[index].id) == true {
                list.tasks[index].state = .over(LaterResult(kind: .unstarted(.halted(.closed))))
            }
        }
        if night != nil { list.word = .stopped(.closed, after: ran) } else if let armed { list.word = .missed(armed, closed: true) }
        if night != nil || armed != nil, let word = list.word { list.news = Self.news("Run Later", word.words()) }
        list.night = nil
        list.armed = nil
        return list
    }
}

/// `run-later.json`. A message may have anything in it, so only the person's own account can read the file.
enum LaterFile {
    static let name = "run-later.json"

    /// A list in which one entry makes no sense keeps the others.
    private struct Raw: Decodable {
        struct Entry: Decodable {
            var task: LaterTask?
            init(from decoder: Decoder) throws { task = try? LaterTask(from: decoder) }
        }
        var tasks: [Entry], settings: LaterSettings?, armed: Date?, night: [UUID]?, word: LaterList.Word?, news: String?
    }

    /// What the file has, and whether that is all of it: one that can't be read, or has an entry that can't, is set aside
    /// before it is written over. Nothing here starts anything (see `LaterList.recovered`).
    static func read(_ file: URL) -> (list: LaterList, whole: Bool) {
        guard let data = try? Data(contentsOf: file) else {
            return (LaterList(), (try? fm.attributesOfItem(atPath: file.path)) == nil)
        }
        if data.isEmpty { return (LaterList(), true) }
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data) else {
            var list = LaterList()
            list.word = .damaged
            return (list, false)
        }
        var seen = Set<UUID>()
        let tasks = raw.tasks.compactMap(\.task).filter { $0.sound && seen.insert($0.id).inserted }
        var list = LaterList(tasks: tasks, settings: raw.settings ?? LaterSettings())
        list.armed = raw.armed
        list.night = raw.night
        list.word = raw.word
        list.news = raw.news.map { TerminalText.plain($0, limit: 300) }
        return (list, tasks.count == raw.tasks.count)
    }

    static func write(_ list: LaterList, to file: URL) throws { try put(list, to: file, name: name) }
    /// Puts a file of the app's in its place whole, or leaves the one that is there. Only the person's own account can read it.
    static func put(_ list: some Encodable, to file: URL, name: String) throws {
        let folder = file.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(list), draft = folder.appendingPathComponent(".\(name)-\(UUID().uuidString)")
        let descriptor = open(draft.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(draft.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            unlink(draft.path)
            throw error
        }
    }

    /// Puts what is there under another name, before a list that lacks some of it takes its place.
    static func setAside(_ file: URL, now: Date = Date()) {
        let folder = file.deletingLastPathComponent(), stem = "run-later.damaged-\(Int(now.timeIntervalSince1970))"
        var copy = folder.appendingPathComponent(stem + ".json"), n = 1
        while fm.fileExists(atPath: copy.path) { n += 1; copy = folder.appendingPathComponent("\(stem)-\(n).json") }
        try? fm.moveItem(at: file, to: copy)
    }
}

// MARK: What a task needs

/// What the app knows of a task's project, harness and engine at this moment.
struct LaterFacts: Equatable, Sendable {
    var there = true
    var repository = true
    /// The repository has a commit to start from.
    var commit = true
    /// The harness has a Chat view, in which the person can see what a task did and answer it.
    var view = true
    var fence = Fence.Availability.available
    /// Keep to This Folder, as the person set it for the project.
    var keeping = Fence.Setting(on: false)
    /// The folder can be kept: it is not, and does not hold, the home folder.
    var fenceable = true
    /// Why the person's trust in the project does not cover a task's copy of it. Nil: it does, or the harness is not asked.
    var distrust: LaterTrust.Refusal?
    var check: ProjectCheck?
    /// The engine is on another computer: its name there.
    var host: String?
    /// What else would keep its chat from starting, in a sentence: its engine is gone, or can't be reached without internet.
    var problem: String?
    /// The changes in the project's folder that are not committed. A task does not see them.
    var uncommitted = 0
}

/// Whether a task can start, and what its row in the list says and offers.
struct LaterReadiness: Equatable, Sendable {
    enum Level: Equatable, Sendable {
        case ready
        /// It starts, and there is something to know.
        case unchecked
        /// It does not start before the person has done something.
        case needs
        case never
    }
    enum Fix: Equatable, Sendable {
        /// The sheet Keep to This Folder. The choice is the person's: nothing here makes it.
        case fence
        case check
        var title: String { switch self { case .fence: "Turn On…"; case .check: "Add Check…" } }
    }
    var level: Level
    var words: String?
    var fix: Fix?
    /// What else the person ought to know. Nothing keeps the task from starting.
    var notes: [String] = []

    var starts: Bool { level == .ready || level == .unchecked }
    /// The same as part of "Not started: …", where only a name keeps its capital.
    var refusal: String {
        let text = (words ?? "it could not start").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return ["Needs ", "Not ", "This "].contains { text.hasPrefix($0) } ? text.prefix(1).lowercased() + text.dropFirst() : text
    }

    init(_ level: Level, _ words: String? = nil, fix: Fix? = nil, notes: [String] = []) {
        self.level = level
        self.words = words
        self.fix = fix
        self.notes = notes
    }

    init(_ facts: LaterFacts, harness: String, project: String) {
        let name = Harness.named(harness).name
        guard facts.there else { self.init(.never, "This folder is unavailable. Check your drive."); return }
        guard facts.view else { self.init(.never, "\(name) runs in the terminal only, where a task can't be followed."); return }
        switch facts.fence {
        case .gateway, .pending: self.init(.never, "\(name) can't be kept to a folder."); return
        case .firstStart: self.init(.needs, "\(name) has to be started once without Keep to This Folder. It sets up its own files then."); return
        case .available: break
        }
        guard facts.repository else { self.init(.never, "Not a git repository, so it can't have a worktree."); return }
        guard facts.commit else { self.init(.never, "This repository has no commit yet, and a worktree starts from one."); return }
        guard facts.fenceable else { self.init(.never, "This folder holds your home folder, so nothing can be kept to it."); return }
        guard facts.keeping.choice == .keepUnasked else {
            self.init(.needs, "Needs “This folder only, and don’t ask”: nobody is there to answer.", fix: .fence)
            return
        }
        if let problem = facts.problem { self.init(.needs, problem); return }
        if let distrust = facts.distrust { self.init(.needs, distrust.words(harness: harness, project: project)); return }
        var notes: [String] = []
        if let host = facts.host { notes.append("Your code goes to \(host) while you are away.") }
        if facts.uncommitted > 0 {
            notes.append("\(project) has \(facts.uncommitted == 1 ? "1 change that is" : "\(facts.uncommitted) changes that are") not committed. The task starts from the last commit.")
        }
        if let check = facts.check, check.on, check.sound { self.init(.ready, notes: notes); return }
        self.init(.unchecked, "Will run, but not be checked: " + (facts.check == nil ? "this project has no check." : "this project's check is off."), fix: .check, notes: notes)
    }
}

// MARK: One task at work

/// A moment by the three clocks a night needs: the wall's, which a person or a time zone may change; one that counts only
/// while the Mac is awake; and one that also counts its sleep.
struct LaterMoment: Equatable, Sendable {
    var date: Date
    var awake: TimeInterval
    var clock: TimeInterval

    /// How long the Mac has slept since the first of these moments, to the second.
    var slept: TimeInterval { (clock - awake).rounded() }

    private static let began = (SuspendingClock.now, ContinuousClock.now)
    static func now() -> LaterMoment {
        LaterMoment(date: Date(), awake: (SuspendingClock.now - began.0) / .seconds(1), clock: (ContinuousClock.now - began.1) / .seconds(1))
    }
}

/// What macOS says of the process a task's words go to: `Fence.keeps`, and Block Internet's own proof.
enum LaterProof: Equatable, Sendable {
    /// Both proofs hold for the very process that is the harness now.
    case holds
    /// No harness is there now: it has not started yet, or has ended. Nothing runs that could do harm.
    case nothing
    case fails
}

/// A task's chat, as it is at one moment.
struct LaterSight: Equatable, Sendable {
    enum Doing: Equatable, Sendable {
        /// Its message waits for the engine, and for whom.
        case waiting(String?)
        case working
        /// The project's check runs. It counts as work.
        case checking
        /// It asks the person: to allow something, or a question.
        case asking
        /// Nothing is at work, and nothing goes on by itself: the turn has ended, its check has run, and no failure goes back.
        case resting(Rest)
        /// The person closed the chat.
        case gone
    }
    /// How a turn ended, with its check.
    struct Rest: Equatable, Sendable {
        /// The turn, by its id. Nil: none has begun since the message went.
        var turn: String?
        var stop = ChatTurn.Stop.endTurn
        /// The check that ran after the last change. Nil where none did, and why in `unchecked`.
        var check: CheckRun?
        var unchecked: String?
        /// How many times its failure went back, and that the same one came again.
        var tries = 0
        var same = false
        /// The last tool call stands in the reply as text, and nothing of it ran (`ChatCheck.unrun`).
        var unrun = false
    }
    var doing: Doing
    /// What it asks, while it does, and why it asks at all, where Don't Ask in This Folder would have answered.
    var asks: String?
    var because: String?
    var proof = LaterProof.holds
    /// The chat is kept off the internet.
    var blocked = true
    var stuck: StuckFinding?
    /// The person wrote in the chat since the task began.
    var person = false
    /// The app's word about what went wrong is on its way to the model (`AloneSlip`), and what it has been told of since the night or the
    /// task began.
    var telling = false
    var told: Set<AloneSlip> = []
    /// A turn that ended with a call as text was followed by a message of the person's that waited.
    var followed = false
}

/// Says when a task is over. A plain value: it is shown the chat every few seconds, with the clocks, and answers with the
/// first reason to end it.
struct LaterWatch: Equatable, Sendable {
    enum End: Equatable, Sendable {
        case rest(LaterSight.Rest)
        /// It asks, and nobody answered. Its chat stays as it is, with the question.
        case asks
        case late(minutes: Int)
        case circles(String)
        case yours
        case gone
        case fault(LaterFault)

        /// Whether its program is ended. One that asks waits for the answer, and one the person took over is theirs.
        var ends: Bool {
            switch self { case .asks, .yours, .gone: false; default: true }
        }
    }
    /// How long a question waits for a person who may still be there.
    static let patience: TimeInterval = 120
    /// How long a task's message may wait for the engine in all, so that the list ends.
    static let longestWait: TimeInterval = 4 * 3_600
    /// How long a message may take to begin a turn, and how long a harness that went away may take to come back.
    static let gap: TimeInterval = 300
    /// A look this much later than the last one by the clock that counts sleep, and not by the other: the Mac slept.
    static let nap: TimeInterval = 60

    let limit: TimeInterval
    let blocked: Bool
    let harness: String
    private(set) var worked: TimeInterval = 0
    private(set) var slept: [LaterResult.Sleep] = []
    private(set) var tries = AloneTries()
    /// The line it is to be told after this look, once for each cause, instead of ending for it.
    private(set) var tells: String?
    private var last: LaterMoment
    private var doing: LaterSight.Doing?
    private var waited: TimeInterval = 0, asked: TimeInterval = 0, idle: TimeInterval = 0, absent: TimeInterval = 0
    /// The last look could not prove the fence, or found the internet open.
    private var doubt: LaterFault?

    init(minutes: Int, blocked: Bool, harness: String, at now: LaterMoment) {
        limit = TimeInterval(minutes * 60)
        self.blocked = blocked
        self.harness = harness
        last = now
    }

    mutating func look(_ sight: LaterSight, at now: LaterMoment) -> End? {
        // Only what the Mac was awake for counts, and it counts for what the chat did until now.
        let passed = max(0, now.awake - last.awake), before = doing
        if now.clock - last.clock - passed >= Self.nap { slept.append(.init(from: last.date, to: now.date)) }
        switch before {
        case .working, .checking: worked += passed
        case .waiting: waited += passed
        default: break
        }
        asked = before == .asking && sight.doing == .asking ? asked + passed : 0
        absent = before != nil && sight.proof == .nothing && Self.busy(sight.doing) ? absent + passed : 0
        last = now
        doing = sight.doing
        tells = nil
        tries.look(sight, at: now.date)

        if sight.doing == .gone { return .gone }
        if sight.person { return .yours }
        // Asked before anything else is believed of it. Twice, as a program that has just ended may still be listed.
        let wrong: LaterFault? = sight.proof == .fails ? .fence : blocked && !sight.blocked ? .online : nil
        if let wrong, doubt != nil { return .fault(wrong) }
        doubt = wrong
        if case .resting(let rest) = sight.doing {
            guard rest.turn != nil else {
                idle += passed
                return idle >= Self.gap ? .fault(.start(harness, "its turn did not begin")) : nil
            }
            // At rest in two looks: between a turn, its check and what goes back there may be a moment with nothing in it.
            guard before == sight.doing, wrong == nil else { return nil }
            // Told only while its program is there, and both proofs hold for it: the message starts none.
            guard let slip = AloneSlip.of(rest), sight.proof == .holds, worked < limit, tries.takes(slip, at: now.date) else { return .rest(rest) }
            tells = slip == .cut ? AloneSlip.cutLine : AloneSlip.unrunLine
            return nil
        }
        idle = 0
        if absent >= Self.gap { return .fault(.ended(harness)) }
        // One that asks is told nothing: its question waits for the morning, as any other.
        if let stuck = sight.stuck, stuck.ends, sight.doing != .asking || !tries.open(.circles) {
            guard worked < limit, let line = AloneSlip.line(stuck), tries.takes(.circles, at: now.date) else { return .circles(Self.words(stuck)) }
            tells = line
            return nil
        }
        if asked >= Self.patience { return .asks }
        if worked >= limit { return .late(minutes: Int(limit / 60)) }
        if waited >= Self.longestWait { return .fault(.busy(Int(Self.longestWait / 3_600))) }
        return nil
    }

    /// The line did not go: it is over as it is.
    mutating func unsent(_ sight: LaterSight, at now: LaterMoment) -> End? {
        tries.unsent()
        return look(sight, at: now)
    }

    private static func busy(_ doing: LaterSight.Doing) -> Bool {
        switch doing { case .working, .checking: true; default: false }
    }
    /// "the same step 5 times".
    static func words(_ finding: StuckFinding) -> String {
        switch finding.kind {
        case .failing: "the same failing \(finding.command == nil ? "step" : "command") \(finding.count) times"
        case .editing: "edits to one file failed \(finding.count) times"
        case .clicking: "the same \(finding.key ? "key" : "click") in the browser \(finding.count) times"
        case .repeating: "the same step \(finding.count) times"
        case .looking: "looked \(finding.count) times"
        case .writing: "one reply for \(finding.count) min"
        }
    }
}

// MARK: The whole list at work

/// The Mac, as far as a night depends on it.
struct LaterMac: Equatable, Sendable {
    var onBattery = false
    /// In whole percent. Nil when macOS does not say.
    var charge: Int?
    /// macOS calls the heat critical.
    var hot = false
    /// The least space left on the disks the tasks write to. Nil when that can't be told.
    var free: Int64?

    static let leastCharge = 50
    static let leastSpace: Int64 = 10_000_000_000

    static func now(_ folders: [String]) -> LaterMac {
        var mac = LaterMac(hot: ProcessInfo.processInfo.thermalState == .critical)
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            mac.onBattery = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
            let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
            for source in sources {
                guard let about = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                      about[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                      let has = about[kIOPSCurrentCapacityKey] as? Int, let most = about[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
                mac.charge = has * 100 / most
            }
        }
        mac.free = folders.compactMap { folder in
            (try? URL(fileURLWithPath: folder).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        }.min()
        return mac
    }
}

/// Says which task is next, and when the list stops before its end. A plain value.
struct LaterNight: Equatable, Sendable {
    /// The tasks it began with, and those that joined it. One that was never ready stays in the list as it is.
    private(set) var tasks: [UUID]
    /// The tasks of Run Now, and no other. Nil: the whole list, with what is added while it runs.
    private(set) var only: Set<UUID>?
    private(set) var stop: LaterStop?
    /// How many tasks have been at work, or tried.
    private(set) var count = 0
    private var fault: LaterFault?
    private var unplugged: Date?
    private var looked = false
    /// Those that could not start when they were looked at, and were not counted on.
    private var passed: Set<UUID> = []

    init(tasks: [UUID]) { self.tasks = tasks }
    init(only id: UUID) {
        tasks = [id]
        only = [id]
    }

    /// The first of those that wait, in the list's order, whatever that is by now.
    func next(in list: LaterList) -> LaterTask? {
        guard stop == nil else { return nil }
        return list.tasks.first { $0.waiting && !passed.contains($0.id) && only?.contains($0.id) != false }
    }
    /// Whether a task that can't start now was to run in this list, so that the list has to say so.
    func planned(_ id: UUID) -> Bool { tasks.contains(id) }
    mutating func pass(_ id: UUID) { passed.insert(id) }
    mutating func begin(_ id: UUID) { if !tasks.contains(id) { tasks.append(id) } }
    /// Run Now, while tasks run: the person counts on this one too.
    mutating func join(_ id: UUID) {
        begin(id)
        only?.insert(id)
        passed.remove(id)
    }

    mutating func halt(_ why: LaterStop) { if stop == nil { stop = why } }

    /// The Mac at this moment.
    mutating func look(_ mac: LaterMac, at date: Date) {
        if !mac.onBattery { unplugged = nil } else if unplugged == nil { unplugged = date }
        // On its battery from the first look on: since when is not known.
        let since = looked || !mac.onBattery ? unplugged : nil
        if !looked, mac.onBattery { unplugged = .distantPast }
        looked = true
        if mac.hot { halt(.hot(date)) }
        if let free = mac.free, free < LaterMac.leastSpace { halt(.full(date)) }
        // A charge that macOS does not say is no reason to go on with.
        if mac.onBattery, mac.charge ?? 0 < LaterMac.leastCharge { halt(.unplugged(since == .distantPast ? nil : since)) }
    }
    /// A task is over, by a fault or not. The second in a row that is the same ends the list: the next would meet it too.
    mutating func took(_ fault: LaterFault?) {
        count += 1
        if let fault, self.fault?.same(as: fault) == true { halt(.fault(fault)) }
        self.fault = fault
    }
}
