import CryptoKit
import Foundation
import SwiftUI

// Undo a Turn in one chat: which of its turns can be undone, what the cards and the sheet show of it, and what the
// harness is told. The copies themselves are the folder's (TurnUndo.swift).

/// Undo for the turns of one chat. The chat's controller tells it of each message and each turn, in this order:
/// `before(_:)` as a message is about to go, `wait(_:)` just before it does, `sent(_:)` or `drop(_:)`, `began()` when the
/// harness says that a turn began, `ended(_:)` when it says that it has ended, and `over(_:)` when the program has gone.
@MainActor @Observable
final class ChatUndo {
    typealias Answer = Result<UndoTurn?, UndoReason>

    let harness: String
    let folder: String
    /// The chat's name, for another chat's sheet: "*Fix the header* worked here at the same time".
    @ObservationIgnored var name: () -> String = { "Another chat" }
    /// The files of a turn are as they were before it.
    @ObservationIgnored var undone: @MainActor () -> Void = {}
    /// The conversation's id. The turns kept so far are the conversation's from the moment it has one.
    @ObservationIgnored var session: String? { didSet { if let session, session != oldValue { adopt(session) } } }

    /// The turns that changed files, oldest first, and by their ids in the chat.
    private(set) var kept: [UndoTurn] = []
    private(set) var turns: [String: UndoTurn] = [:] { didSet { stamp += 1 } }
    /// Counts what changes in what is known here of the turns' files.
    private(set) var stamp = 0
    /// The ones that changed files, or may have, and can't be undone (`UndoTurn.missing`), which nothing else counts with:
    /// their cards say why.
    private(set) var without: [String: UndoTurn] = [:] { didSet { stamp += 1 } }
    @ObservationIgnored private var lost: [UndoTurn] = []
    /// The turns without pictures, in a folder that has none.
    @ObservationIgnored private var bare: [UndoTurn] = []
    /// Why these have none, by the turn.
    private(set) var gaps: [String: UndoReason] = [:]
    /// What the harness said in a turn and doesn't say again, or says less of, once the chat was closed or went to its terminal:
    /// a subagent's edits are in no records. `lost`: it says nothing of that file any more.
    private(set) var spoken: [String: [(file: UndoSaid, lost: Bool)]] = [:] { didSet { stamp += 1 } }
    /// The turns that had pictures and changed nothing, which of the chat's turns these are, and since when they are written down.
    @ObservationIgnored private var calm: [UndoTurn] = []
    private(set) var unmoved = Set<String>() { didSet { if unmoved != oldValue { stamp += 1 } } }
    @ObservationIgnored private(set) var since: Date?
    /// The turns whose last picture has taken a second already: their cards say that Undo is being prepared.
    private(set) var preparing = Set<String>()
    /// The turns that have a card for what is known here, whatever their harness said of them.
    var carded: Set<String> {
        Set(turns.keys).union(without.keys).union(spoken.filter { $0.value.contains(where: \.lost) }.keys).union(outsides.filter { $0.value.contains(where: \.sure) }.keys)
    }
    /// What the turns' commands changed outside the project, by the turn.
    private(set) var outsides: [String: [UndoOutside]] = [:] { didSet { stamp += 1 } }
    /// The turns whose commands may have changed more there, as macOS didn't tell of all of it.
    private(set) var unheard = Set<String>() { didSet { if unheard != oldValue { stamp += 1 } } }
    /// When the turns that are over and ran a command were, for what their cards say (`least`).
    @ObservationIgnored private(set) var commanded: [String: (began: Date?, ended: Date?)] = [:]
    /// The records of the turns that ended while the chat is open, by the turn.
    @ObservationIgnored private var records: [String: UUID] = [:]
    /// The turn that runs whose first picture came too late to compare with.
    private(set) var dark: String? { didSet { if dark != oldValue { stamp += 1 } } }
    /// The folder as a whole has no Undo, for the line over the composer, until the person closes it.
    private(set) var off: UndoReason? { didSet { if off != oldValue { stamp += 1 } } }
    var hidden = false
    /// The turn that is being undone or redone, and what the sheet asks about.
    private(set) var working: String?
    /// It has taken a second: the card shows that it is at work.
    private(set) var slow = false
    var asking: ChatUndoAsk?
    /// Why the last try at a turn did nothing, under its card.
    private(set) var refused: [String: String] = [:]

    /// The app has put files of the chat back, or back again: Undo, Redo, and Review.
    @ObservationIgnored var moved: @MainActor () -> Void = {}
    @ObservationIgnored private let keeper: UndoKeeper
    @ObservationIgnored private let chat = UUID().uuidString
    @ObservationIgnored private(set) lazy var store = keeper.store(folder)
    /// Of the kept turns, by their own ids: every file of one that changed more than a turn keeps the names of, and what each
    /// file's change was, once Review asked.
    var names: [UUID: [UndoFile]] = [:] { didSet { stamp += 1 } }
    /// The same of what it changed in repositories inside the project.
    var inners: [UUID: [UndoInner]] = [:] { didSet { stamp += 1 } }
    var lines: [UUID: [UndoPath: ChatReadLines]] = [:] { didSet { stamp += 1 } }
    /// And the files that are at a turn's end just as the harness's edits leave them (`UndoEdits`), once Review asked.
    private(set) var sure: [UUID: ChatSure] = [:] { didSet { stamp += 1 } }
    /// The message whose turn has not ended, since when, when it had gone, and whether its turn has begun.
    @ObservationIgnored private var going: (ticket: UndoTicket, turn: UndoTurn, sent: Date?, began: Bool)?
    /// The messages that wait for that one to go, so that none overtakes it.
    @ObservationIgnored private var behind: [CheckedContinuation<Void, Never>] = []
    /// How long after a message has gone its turn begins at the latest. Some messages begin none, such as a command the
    /// harness answers by itself.
    @ObservationIgnored private let patience: TimeInterval
    /// A turn that no message began.
    @ObservationIgnored private var unasked: (ticket: UndoTicket, turn: UndoTurn)?
    /// What the turn that runs has changed so far, its commands too, as the last look at the folder found it: until its picture
    /// is there, also for the moment after its end.
    private(set) var glanced: (turn: String, files: [UndoFile], aside: [UndoAside], ignored: [String], inner: [UndoInner])? { didSet { stamp += 1 } }
    @ObservationIgnored private var glancing: Task<Void, Never>?
    /// The turn, for the next look: a step has ended since the last one began. And when that one may be.
    @ObservationIgnored private var wanted: (@MainActor () -> ChatTurn?)?
    @ObservationIgnored private var rested = ContinuousClock.now
    /// A look that is due hasn't come for a while, as on a Mac that a model keeps busy: what the last steps changed may be missing.
    private(set) var overdue = false
    /// How long one may take before that is said. The usual look is there sooner, and the word would come and go at every step.
    @ObservationIgnored var lag: Duration = .seconds(3)
    @ObservationIgnored private var lagging: Task<Void, Never>?
    /// A look is being taken.
    @ObservationIgnored private var seeing = false
    /// Whether what the steps changed is still to be looked for, in the middle of a turn or after its end. `fresh`: a look has just come.
    private func owe(fresh: Bool = false) {
        let owed = wanted != nil || seeing || !ending.isEmpty
        if !owed || fresh && !overdue {
            lagging?.cancel()
            lagging = nil
        }
        if !owed, overdue { overdue = false }
        guard owed, !overdue, lagging == nil else { return }
        lagging = Task { [weak self, lag] in
            try? await Task.sleep(for: lag)
            guard !Task.isCancelled, let self else { return }
            lagging = nil
            overdue = true
        }
    }
    /// How many looks there were, for the checks.
    @ObservationIgnored private(set) var looks = 0
    /// How long after a look the next one may be taken.
    @ObservationIgnored var rest: @Sendable (Duration) -> Duration = { ChatUndo.rest(after: $0, saving: ProcessInfo.processInfo.isLowPowerModeEnabled) }
    /// The answers for the turns that ended while the chat is open, and who waits for the ones to come.
    private var answers: [String: Answer] = [:]
    @ObservationIgnored private var waiters: [String: [CheckedContinuation<Answer, Never>]] = [:]
    private(set) var ending = Set<String>() { didSet { owe() } }
    /// How much of what the turns from before changed is being looked up. Until it is there, their files are not all known.
    var looking = 0
    /// The files that the harness said it made in a turn and that are not there any more: made and deleted again, they are no
    /// change of the chat's. By the turn, with whether that is all that the harness said of it.
    private(set) var passed: [String: (files: Set<String>, all: Bool)] = [:] { didSet { stamp += 1 } }
    /// The files that the harness said it made, by the turn, with whether it said others too.
    @ObservationIgnored private var made: [String: (files: [String], others: Bool)] = [:]
    /// Why there are no pictures of a turn of this run.
    @ObservationIgnored private var blind: [String: UndoReason] = [:] { didSet { stamp += 1 } }
    /// The turns of the chat as it last showed them, by which the kept ones are found.
    @ObservationIgnored private var shown: [ChatTurn] = []
    /// What the chat's commands started since a moment and that runs still, by name (`LeftAtWork`).
    @ObservationIgnored var leaves: @Sendable (_ since: Date) async -> [String] = { _ in [] }
    /// What the last turn left at work, until that has ended or the next message goes.
    private(set) var writing: (turn: String, names: [String])? { didSet { stamp += 1 } }
    /// What changed after a turn was over while something it had left ran on, by the turn: that program's work, or the person's.
    private(set) var later: [String: [UndoFile]] = [:] { didSet { stamp += 1 } }
    @ObservationIgnored private var following: (turn: String, kept: UUID, task: Task<Void, Never>)?
    /// How long before it is looked again whether that has ended: a little longer each time.
    @ObservationIgnored var patrol: @Sendable (Duration) -> Duration = { max(.seconds(2), min($0 * 1.5, .seconds(ProcessInfo.processInfo.isLowPowerModeEnabled ? 60 : 20))) }

    init(harness: String, folder: String, keeper: UndoKeeper = .shared, patience: TimeInterval = 5) {
        self.harness = harness
        self.folder = folder
        self.keeper = keeper
        self.patience = patience
    }

    // MARK: What the controller says

    /// The chat is shown, with these turns: the ones that can be undone still are looked up, and the folder's first
    /// picture is taken, or the last one brought up to date.
    func open(_ turns: [ChatTurn]) {
        arrange(turns)
        guard !folder.isEmpty else { return }
        let harness = harness, session = session
        looking += 1
        store.schedule { [weak self] store in
            let kept = store.turns(harness: harness, session: session), still = store.still(harness: harness, session: session)
            let bare = store.bare(harness: harness, session: session)
            Task { @MainActor in
                self?.since = still.since
                let known = Set((self?.calm ?? []).map(\.id) + (self?.bare ?? []).map(\.id))
                self?.calm += still.turns.filter { !known.contains($0.id) }
                self?.bare += bare.filter { !known.contains($0.id) }
                self?.found(kept)
                self?.looking -= 1
            }
        }
        warm()
    }
    private func warm() {
        guard keeper.keeps else { return }
        keeper.make()
        store.schedule { [weak self] store in
            let reason = store.warm()
            Task { @MainActor in
                guard let self else { return }
                self.off = reason.flatMap { $0.lasts ? $0 : nil }
                if await store.owes { self.found(await store.turns(harness: self.harness, session: self.session)) }
            }
        }
    }
    private func found(_ kept: [UndoTurn]) {
        let known = Set((self.kept + lost).map(\.id)), new = kept.filter { !known.contains($0.id) }
        self.kept = (new.filter { $0.missing == nil } + self.kept).sorted { $0.ended < $1.ended }
        lost += new.filter { $0.missing != nil }
        for turn in new { name(turn) }
        arrange(shown)
    }

    /// A message is about to go: its picture begins at once. Nil when there will be none, or when the message goes into
    /// a turn that is at work, and has no Undo of its own. `text` is what the person wrote.
    func before(_ text: String = "") -> UndoTicket? {
        settle()
        guard keeper.keeps, off == nil, !folder.isEmpty, going == nil, unasked == nil else { return nil }
        keeper.make()
        let turn = UndoTurn(harness: harness, session: session, turn: "", prompt: Self.digest(text), began: Date(), ended: Date())
        let ticket = store.ask(chat, turn, name: name())
        going = (ticket, turn, nil, false)
        keeper.company.began(ticket.id, folder: store.folder, chat: chat, name: name())
        // What changed until now was no work of the turn that this message begins.
        if let (turn, kept, _) = unfollow() {
            store.schedule { [weak self, chat] store in
                let files = store.later(kept, chat: chat, next: ticket) ?? []
                Task { @MainActor in self?.came(files, after: turn, kept) }
            }
        }
        return ticket
    }
    /// A turn is over: something that it left at work may change files still. For as long as that runs, and until the next message.
    private func follow(_ turn: String, _ kept: UUID, since: Date) {
        following?.task.cancel()
        following = (turn, kept, Task { [weak self, leaves, patrol] in
            var names = await leaves(since), pause = Duration.zero
            guard !names.isEmpty, !Task.isCancelled else { return }
            while !names.isEmpty {
                if self?.writing?.names != names { self?.writing = (turn, names) }
                pause = patrol(pause)
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled else { return }
                names = await leaves(since)
                guard !Task.isCancelled else { return }
            }
            await self?.settleLater()
        })
    }
    /// What is followed no longer, if that has left anything at work.
    private func unfollow() -> (turn: String, kept: UUID, task: Task<Void, Never>)? {
        defer { following = nil; writing = nil }
        following?.task.cancel()
        return writing == nil ? nil : following
    }
    /// What the last turn left at work has ended, or files are about to be put back: what has changed until now is looked up.
    private func settleLater() async {
        guard let (turn, kept, _) = unfollow() else { return }
        came(await store.later(kept, chat: chat) ?? [], after: turn, kept)
    }
    private func came(_ files: [UndoFile], after turn: String, _ id: UUID) {
        guard !files.isEmpty else { return }
        if let index = kept.firstIndex(where: { $0.id == id }) { kept[index].later = files }
        if let index = lost.firstIndex(where: { $0.id == id }) { lost[index].later = files }
        if let index = calm.firstIndex(where: { $0.id == id }) { calm[index].later = files }
        later[turn] = files
    }
    /// Just before the message goes: waits for the picture, for a second at the most. One without a picture of its own
    /// waits until the one before it has gone.
    func wait(_ ticket: UndoTicket?) async {
        if let ticket {
            await store.wait(for: ticket)
        } else if let going, going.sent == nil, !going.began {
            await withCheckedContinuation { behind.append($0) }
        }
    }
    private func onward() {
        let all = behind
        behind = []
        for one in all { one.resume() }
    }
    /// It has gone.
    func sent(_ ticket: UndoTicket?) {
        guard let ticket, going?.ticket === ticket else { return }
        going?.sent = Date()
        onward()
    }
    /// A message that has gone and began no turn is over.
    private func settle() {
        if let going, !going.began, let sent = going.sent, Date().timeIntervalSince(sent) >= patience { drop(going.ticket) }
    }
    /// The message did not go, or nothing came of it.
    func drop(_ ticket: UndoTicket?) {
        guard let ticket else { return }
        store.schedule { $0.drop(ticket) }
        _ = keeper.company.ended(ticket.id)
        guard going?.ticket === ticket else { return }
        going = nil
        glanced = nil
        onward()
    }
    /// The harness says that a turn began: that of the message on its way, or one that no message of the person's began.
    func began() {
        if going != nil { going?.began = true; return onward() }
        guard keeper.keeps, off == nil, !folder.isEmpty, unasked == nil else { return }
        let turn = UndoTurn(harness: harness, session: session, turn: "", began: Date(), ended: Date())
        let ticket = store.mark(chat, turn, name: name())
        unasked = (ticket, turn)
        keeper.company.began(ticket.id, folder: store.folder, chat: chat, name: name())
        // What changed until now is none of its work, and what the turn before it left at work may have done it.
        if let (turn, kept, _) = unfollow() {
            store.schedule { [weak self, chat, now = Date()] store in
                let files = store.later(kept, chat: chat, until: now) ?? []
                Task { @MainActor in self?.came(files, after: turn, kept) }
            }
        }
    }
    /// A step of the turn that runs has ended that may have changed files without saying which: the folder is looked at, now or
    /// once the last look is long enough ago. `turn` is the turn, by then.
    func glance(_ turn: @escaping @MainActor () -> ChatTurn?) {
        guard keeper.keeps, off == nil, let ticket = under else { return }
        wanted = turn
        owe()
        guard glancing == nil else { return }
        glancing = Task { [weak self, store] in
            while let self, let asked = wanted, under === ticket {
                if rested > .now { try? await Task.sleep(until: rested, clock: .continuous) }
                guard under === ticket else { break }
                wanted = nil
                seeing = true
                let began = ContinuousClock.now, found = await store.glance(ticket)
                seeing = false
                rested = .now + rest(.now - began)
                looks += 1
                guard under === ticket, let turn = asked(), turn.open else { break }
                switch found {
                case .busy: wanted = wanted ?? asked
                case .blind: dark = turn.id
                case .seen(let seen):
                    glanced = (turn.id, seen?.files ?? [], seen?.aside ?? [], seen?.ignored ?? [], seen?.inner ?? [])
                    let gone = await Self.judged(Self.made([turn], folder), folder)
                    if under === ticket { pass([turn.id], gone) }
                }
                if case .seen = found { owe(fresh: true) } else { owe() }
            }
            self?.glancing = nil
            self?.owe()
            // The next turn has begun meanwhile.
            if let self, let wanted, under != nil { glance(wanted) }
        }
    }
    /// How long a step runs before the folder is looked at for what it changed so far, and how long until the next look.
    @ObservationIgnored var paces: (first: Duration, then: Duration) = (.seconds(20), .seconds(60))
    /// A step has begun that may run for minutes, as an install or a scaffold does: the lists get what it has changed meanwhile.
    func watch(while runs: @escaping @MainActor () -> Bool, _ turn: @escaping @MainActor () -> ChatTurn?) {
        guard keeper.keeps, off == nil, let ticket = under else { return }
        Task { [weak self, paces] in
            var pause = paces.first
            while true {
                try? await Task.sleep(for: pause)
                guard let self, under === ticket, runs() else { return }
                glance(turn)
                pause = paces.then
            }
        }
    }
    private var under: UndoTicket? { going?.ticket ?? unasked?.ticket }
    /// Ten times as long as the look took, so that looking is never more than a tenth of the time, and no less than two seconds.
    nonisolated static func rest(after look: Duration, saving: Bool) -> Duration { max(.seconds(saving ? 15 : 2), look * 10) }

    /// A turn has ended. The picture after it is asked for at once, before a message that waited for the end can go.
    func ended(_ turn: ChatTurn) {
        defer { owe() }
        if Self.ran(turn) { commanded[turn.id] = (turn.began, turn.ended ?? Date()) }
        let began = going, alone = unasked
        going = nil
        unasked = nil
        wanted = nil
        dark = nil
        onward()
        guard let ticket = began?.ticket ?? alone?.ticket, var made = began?.turn ?? alone?.turn else { return unseen(turn) }
        let id = turn.id, chat = chat, company = keeper.company
        guard keeper.keeps, off == nil else { unseen(turn); return drop(ticket) }
        (made.session, made.turn, made.prompt, made.ended) = (session, id, Self.prompt(turn), Date())
        made.returned = Self.returned(turn) ? true : nil
        made.said = Self.said(turn, in: folder)
        (made.outside, made.unheard) = (outsides[id], unheard.contains(id) ? true : nil)
        records[id] = made.id
        let record = made, ran = Self.ran(turn), edited = !Self.edits(turn).isEmpty
        ending.insert(id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if self?.ending.contains(id) == true { self?.preparing.insert(id) }
        }
        answers[id] = nil
        let hurries = store.hurries, own = note(made: [turn])
        keeper.end(in: store) { [weak self, folder] store in
            var record = record
            record.others = company.ended(ticket.id)
            // One that it made and took away again within the turn is no change.
            if let passed = Self.gone(own, folder)[id]?.files { record.said?.removeAll { passed.contains($0.path) } }
            let answer = store.end(ticket, record, chat: chat, hurries: hurries, ran: ran, edited: edited), gone = Self.gone(own, folder)
            let bare: UndoReason? = if case .failure(let reason) = answer { reason } else { nil }
            if let bare { store.bare(record, bare) }
            // Of a turn that changed very many files, all their names with it: until they are there its card has more than Review.
            var names: [UndoFile]?, inners: [UndoInner]?
            if case .success(let turn?) = answer, turn.count > turn.files.count, !turn.before.isEmpty { names = try? store.files(of: turn.id).get() }
            if case .success(let turn?) = answer, turn.shortened { inners = store.inners(of: turn.id) }
            let over = record
            Task { @MainActor in
                if case .success(let turn?) = answer, let names { self?.names[turn.id] = names }
                if case .success(let turn?) = answer, let inners { self?.inners[turn.id] = inners }
                self?.pass([id], gone)
                if case .success(nil) = answer { self?.calm.append(over) }
                if let bare {
                    var gap = over
                    gap.missing = bare
                    self?.bare.append(gap)
                }
                self?.took(id, answer)
                if case .success = answer { self?.follow(id, over.id, since: over.began) }
            }
        }
    }
    /// A turn that there are no pictures of has ended. Which of the files that the harness made are there still, the folder says
    /// alone: also of the turns before it.
    private func unseen(_ turn: ChatTurn) {
        glanced = nil
        let reason = off ?? (keeper.keeps ? .late : .off)
        blind[turn.id] = reason
        let own = note(made: [turn])
        // With Keep Copies for Undo off nothing at all is kept.
        if keeper.keeps, !folder.isEmpty {
            var record = UndoTurn(harness: harness, session: session, turn: turn.id, prompt: Self.prompt(turn), began: turn.began ?? Date(), ended: Date())
            record.said = Self.said(turn, in: folder)
            (record.outside, record.unheard) = (outsides[turn.id], unheard.contains(turn.id) ? true : nil)
            records[turn.id] = record.id
            record.missing = reason
            bare.append(record)
            store.schedule { [folder, record] store in
                var record = record
                if let passed = Self.gone(own, folder)[record.turn]?.files { record.said?.removeAll { passed.contains($0.path) } }
                store.bare(record, reason)
            }
        }
        // The list stays in view meanwhile.
        Task { [weak self, made, folder] in self?.pass(Array(made.keys), await Self.judged(made, folder)) }
    }
    private func pass(_ turns: [String], _ gone: [String: (files: Set<String>, all: Bool)]) {
        for id in turns where passed[id]?.files != gone[id]?.files { passed[id] = gone[id] }
    }
    /// Remembers what the harness said it made in these turns, and gives it.
    @discardableResult private func note(made turns: [ChatTurn]) -> [String: (files: [String], others: Bool)] {
        let new = Self.made(turns.filter { !$0.open }, folder, spoken)
        made.merge(new) { $1 }
        return new
    }
    private static func made(_ turns: [ChatTurn], _ folder: String, _ spoken: [String: [(file: UndoSaid, lost: Bool)]] = [:]) -> [String: (files: [String], others: Bool)] {
        var new: [String: (files: [String], others: Bool)] = [:]
        for turn in turns {
            let said = ChatChanges.of(turn, in: folder), lost = spoken[turn.id]?.filter(\.lost).map(\.file) ?? []
            let files = said.filter { $0.created && !$0.deleted }.map(\.path) + lost.filter { $0.made == true }.map(\.path)
            if !files.isEmpty { new[turn.id] = (files, files.count < said.count + lost.count) }
        }
        return new
    }
    /// What a turn's commands have changed outside the project, as far as it is known by now: all of it each time, while the turn runs
    /// and after it, when it is written down with the turn. With Keep Copies for Undo off it is known while the chat is open.
    /// `missing`: there may be more, or macOS is slow to say it.
    func outside(_ files: [UndoOutside], missing: Bool = false, in turn: String) {
        guard outsides[turn] ?? [] != files || unheard.contains(turn) != missing else { return }
        if outsides[turn] ?? [] != files { outsides[turn] = files.isEmpty ? nil : files }
        if missing { unheard.insert(turn) } else { unheard.remove(turn) }
        guard keeper.keeps, let id = records[turn] else { return }
        func set(_ all: inout [UndoTurn]) { for index in all.indices where all[index].id == id { (all[index].outside, all[index].unheard) = (outsides[turn], missing ? true : nil) } }
        set(&kept)
        set(&lost)
        set(&calm)
        set(&bare)
        // After the turn's end, which is asked for already.
        store.schedule { $0.outside(id, files, missing: missing) }
    }
    /// What changed while the chat's turns ran and is in no picture, as git ignores it: counted as Review opens.
    private(set) var passes: [UndoPassed] = []
    func pass(_ known: [DiffModel]) async {
        let times = (kept + lost + calm + bare).map { turn in UndoMoment(turn.began).ns ... max(UndoMoment(turn.began).ns, UndoMoment(turn.ended).ns) }
        let names = Set(known.map { Self.key($0.path, folder: folder) })
        guard keeper.keeps, !times.isEmpty else { return }
        passes = await store.passed(in: times, but: names)
    }
    /// What the harness said that a turn changed, to be written down. Nil when it said nothing.
    private nonisolated static func said(_ turn: ChatTurn, in folder: String) -> [UndoSaid]? {
        let all = ChatChanges.of(turn, in: folder).prefix(UndoSaid.most).map(UndoSaid.init)
        return all.isEmpty ? nil : all
    }
    private func judge(_ made: [String: (files: [String], others: Bool)]) {
        guard !made.isEmpty, !folder.isEmpty else { return }
        looking += 1
        Task { [weak self, folder] in
            let gone = await Self.judged(made, folder)
            self?.pass(Array(made.keys), gone)
            self?.looking -= 1
        }
    }
    @concurrent nonisolated private static func judged(_ made: [String: (files: [String], others: Bool)], _ folder: String) async -> [String: (files: Set<String>, all: Bool)] { gone(made, folder) }
    /// Which of these files are not there. In a project that is not there itself, nobody knows.
    nonisolated static func gone(_ made: [String: (files: [String], others: Bool)], _ folder: String) -> [String: (files: Set<String>, all: Bool)] {
        var info = stat()
        guard !made.isEmpty, stat(folder, &info) == 0 else { return [:] }
        return made.compactMapValues { said in
            let gone = said.files.filter { lstat(ChatChanges.absolute($0, folder: folder), &info) != 0 && [ENOENT, ENOTDIR].contains(errno) }
            return gone.isEmpty ? nil : (Set(gone), !said.others && gone.count == said.files.count)
        }
    }
    /// The program has gone: the turn that was at work ended with it, the last of these. A message no turn began with is
    /// dropped.
    func over(_ turns: [ChatTurn]) {
        if let last = turns.last, going?.began ?? (unasked != nil) { return ended(last) }
        drop(going?.ticket)
    }
    /// The chat went back to before a message, and these are its turns now: the ones after them are its no more, also at
    /// the next start.
    func forget(but turns: [ChatTurn]) {
        shown = turns
        let left = Set(turns.map(\.id)), gone = self.turns.merging(without) { $1 }.filter { !left.contains($0.key) }
        guard !gone.isEmpty else { return }
        let ids = gone.values.map(\.id)
        kept.removeAll { ids.contains($0.id) }
        lost.removeAll { ids.contains($0.id) }
        self.turns = self.turns.filter { left.contains($0.key) }
        without = without.filter { left.contains($0.key) }
        spoken = spoken.filter { left.contains($0.key) }
        later = later.filter { left.contains($0.key) }
        outsides = outsides.filter { left.contains($0.key) }
        unheard.formIntersection(left)
        _ = unfollow()
        store.schedule { $0.named(ids, session: "") }
    }
    /// The chat began a new conversation in the same program: the turns so far are the old one's.
    func cleared(_ session: String?) {
        drop(going?.ticket)
        let alone = unasked?.ticket
        unasked = nil
        drop(alone)
        kept = []
        turns = [:]
        lost = []
        without = [:]
        (calm, bare, unmoved, spoken, later, outsides, unheard) = ([], [], [], [:], [:], [:], [])
        (records, commanded) = ([:], [:])
        _ = unfollow()
        answers = [:]
        refused = [:]
        asking = nil
        shown = []
        (made, passed, blind, glanced) = ([:], [:], [:], nil)
        self.session = session
    }
    private func took(_ id: String, _ answer: Answer) {
        if glanced?.turn == id { glanced = nil }
        ending.remove(id)
        preparing.remove(id)
        var answer = answer
        if case .success(let turn?) = answer, let reason = turn.missing {
            lost.append(turn)
            without[id] = turn
            name(turn)
            answer = .failure(reason)
            if turn.session == nil, let session { adopt(session) }
        }
        answers[id] = answer
        switch answer {
        case .success(let turn?):
            put(turn, as: id)
            name(turn)
        case .success(nil):
            unmoved.insert(id)
            // It may have been written down before the conversation had its id.
            if let session { adopt(session) }
        case .failure(let reason): if reason.lasts { off = reason }
        }
        for waiter in waiters.removeValue(forKey: id) ?? [] { waiter.resume(returning: answer) }
    }
    private func put(_ turn: UndoTurn, as id: String? = nil) {
        if let index = kept.firstIndex(where: { $0.id == turn.id }) {
            // Its last picture was taken again: what was read of it is of the one before.
            if kept[index].after != turn.after { (names[turn.id], inners[turn.id], lines[turn.id], sure[turn.id]) = (nil, nil, nil, nil) }
            kept[index] = turn
        } else {
            kept.append(turn)
            // The conversation may have got its id since.
            if turn.session == nil, let session { adopt(session) }
        }
        if let id { turns[id] = kept.first { $0.id == turn.id } } else { for (id, old) in turns where old.id == turn.id { turns[id] = turn } }
    }
    private func adopt(_ session: String) {
        // The turn at work has begun without it, and is written down already.
        let under = [going?.turn, unasked?.turn].compactMap(\.self)
        let nameless = (kept + lost + calm + bare + under).filter { $0.session == nil }.map(\.id)
        guard !nameless.isEmpty else { return }
        for index in kept.indices where kept[index].session == nil { kept[index].session = session }
        for index in lost.indices where lost[index].session == nil { lost[index].session = session }
        for index in calm.indices where calm[index].session == nil { calm[index].session = session }
        for index in bare.indices where bare[index].session == nil { bare[index].session = session }
        going?.turn.session = session
        unasked?.turn.session = session
        store.schedule { $0.named(nameless, session: session) }
    }

    /// The chat's turns are other ones now: read from the records, said again by the harness, or under other ids. The
    /// kept ones are found among them again.
    func arrange(_ turns: [ChatTurn]) {
        shown = turns
        // The harness may say less of its edits than it did.
        if !sure.isEmpty { sure = [:] }
        commanded = Dictionary(turns.filter { !$0.open && Self.ran($0) }.map { ($0.id, ($0.began, $0.ended)) }) { $1 }
        // The ones that changed nothing too: else the pictures of a turn before them with the same words were taken for theirs.
        let none = Set(bare.map(\.id)), places = Self.places((kept + lost + calm + bare).sorted { $0.ended < $1.ended }, among: turns)
        self.turns = places.filter { $0.value.missing == nil && !$0.value.rested }
        unmoved = Set(places.filter { $0.value.rested }.keys)
        without = places.filter { $0.value.missing != nil && !none.contains($0.value.id) }
        gaps = places.filter { none.contains($0.value.id) }.compactMapValues(\.missing)
        later = places.compactMapValues(\.later)
        // What was never written down is known by the turn's name alone.
        outsides = outsides.filter { records[$0.key] == nil && places[$0.key] == nil }.merging(places.compactMapValues(\.outside)) { $1 }
        unheard = unheard.filter { records[$0] == nil && places[$0] == nil }.union(places.filter { $0.value.unheard == true }.keys)
        spoken = Dictionary(uniqueKeysWithValues: turns.compactMap { turn in
            guard let said = places[turn.id]?.said, !turn.open else { return nil }
            let less = Self.less(ChatChanges.of(turn, in: folder), than: said, in: folder)
            return less.isEmpty ? nil : (turn.id, less)
        })
        judge(note(made: turns.filter { made[$0.id] == nil || spoken[$0.id] != nil }))
    }
    /// What was written down of a turn that the harness doesn't say of it, or of which it says less.
    private nonisolated static func less(_ now: [DiffModel], than then: [UndoSaid], in folder: String) -> [(file: UndoSaid, lost: Bool)] {
        let own = Dictionary(now.map { (key($0.path, folder: folder), $0) }) { first, _ in first }
        return then.compactMap { one in
            guard let mine = own[key(one.path, folder: folder)] else { return (one, true) }
            return one.lines > mine.added + mine.removed || one.made == true && !mine.created ? (one, false) : nil
        }
    }
    /// What the harness says of a turn, with what it said as the turn ran and says no more. Of that only the numbers are known.
    /// `said` may be what is left of it once something was taken back.
    func whole(_ said: [DiffModel], of turn: String, taken: ChatTaken) -> [DiffModel] {
        guard let spoken = spoken[turn] else { return said }
        var all = said
        for (one, lost) in spoken {
            let left = one.parts.filter { !taken.parts.contains(one.path + "\u{1}" + $0.digest) }
            if lost {
                guard one.parts.isEmpty ? !taken.parts.contains(ChatRevert.whole(one.path)) : !left.isEmpty else { continue }
                var file = DiffModel(path: one.path, oldPath: one.old, created: one.made == true, deleted: one.gone == true)
                file.counted = .init(added: left.reduce(0) { $0 + $1.added }, removed: left.reduce(0) { $0 + $1.removed })
                (file.words, file.stays, file.parts) = (DiffModel.unkept, DiffModel.unkeptStays, false)
                all.append(file)
            } else if let index = all.firstIndex(where: { Self.key($0.path, folder: folder) == Self.key(one.path, folder: folder) }) {
                if one.made == true, !all[index].deleted { (all[index].created, all[index].overwritten) = (true, false) }
                guard left.count == one.parts.count, one.lines > all[index].added + all[index].removed else { continue }
                all[index].counted = .init(added: one.parts.reduce(0) { $0 + $1.added }, removed: one.parts.reduce(0) { $0 + $1.removed })
                (all[index].words, all[index].stays, all[index].parts) = (DiffModel.unkeptPart, DiffModel.unkeptStays, false)
            }
        }
        return all
    }
    /// Which turn of the chat each kept one is: the turn that began with the same message, counted from the end, as the
    /// ids of a chat's turns are not the same from one run to the next. A turn that no message began has its id alone.
    nonisolated static func places(_ kept: [UndoTurn], among turns: [ChatTurn]) -> [String: UndoTurn] {
        var places: [String: UndoTurn] = [:], end = turns.count
        let prompts = turns.map(prompt)
        for turn in kept.reversed() {
            if let index = turns.firstIndex(where: { $0.id == turn.turn }), prompts[index] == turn.prompt, places[turn.turn] == nil {
                places[turn.turn] = turn
                end = min(end, index)
            } else if let prompt = turn.prompt, let index = prompts[..<end].lastIndex(of: prompt) {
                places[turns[index].id] = turn
                end = index
            }
        }
        return places
    }
    /// The digest of the message that began a turn, without what the app told the harness after it.
    nonisolated static func prompt(_ turn: ChatTurn) -> String? {
        for item in turn.items where item.parent == nil {
            guard case .user(let message) = item.content else { continue }
            return digest(parted(message.text).asked)
        }
        return nil
    }
    private nonisolated static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
    /// Whether the harness ran something in the turn that may have changed files without its saying which.
    nonisolated static func ran(_ turn: ChatTurn) -> Bool {
        turn.items.contains { if case .tool(let call) = $0.content { [.execute, .other].contains(call.kind) && call.status != .pending } else { false } }
    }

    /// Whether the app's own message began the turn, with a failure of the project's check.
    nonisolated static func returned(_ turn: ChatTurn) -> Bool {
        for item in turn.items where item.parent == nil { if case .user(let message) = item.content { return CheckMessage.isOne(message.text) } }
        return false
    }

    // MARK: What others ask

    /// What a turn changed, by its id in the chat, once the picture after it is taken. Nil when it changed nothing; a
    /// failure when there is no knowing.
    func result(of id: String) async -> Answer {
        if ending.contains(id) { return await withCheckedContinuation { waiters[id, default: []].append($0) } }
        if let turn = turns[id] { return .success(turn) }
        if unmoved.contains(id) { return .success(nil) }
        return answers[id] ?? .failure(.gone)
    }
    /// Why a turn of this run has no pictures, whether any are taken from here on, and how long they are kept.
    func unpictured(_ id: String) -> UndoReason? { if case .failure(let reason)? = answers[id] { reason } else { blind[id] } }
    var keeps: Bool { keeper.keeps }
    var age: TimeInterval { keeper.limits.age }
    /// Its pictures from before and after are the same.
    func unchanged(_ id: String) -> Bool { if case .success(nil)? = answers[id] { true } else { unmoved.contains(id) } }
    /// Every file the turn changed, however many.
    func files(of id: String) async -> Result<[UndoFile], UndoReason> {
        guard let turn = turns[id] else { return .failure(.gone) }
        return await store.files(of: turn.id)
    }
    /// Every file of the project that the chat's turns changed and nobody has put back, by its path in the project: also
    /// what a command changed, of which the harness says nothing. Not of a turn while another chat worked in the folder:
    /// that could be the other one's.
    func changed() async -> Set<String> {
        var found: Set<String> = []
        for turn in kept where turn.others.isEmpty && turn.cut != true {
            var files = turn.files
            // A turn keeps the names of the first few hundred by itself.
            if turn.count > files.count, case .success(let all) = await store.files(of: turn.id) { files = all }
            let back = Set(turn.undone?.files ?? []).subtracting(turn.undone?.stayed ?? [])
            for file in files where !back.contains(file.path) && turn.prefix.map(file.path.below) != false { found.insert(turn.shown(file.path)) }
        }
        return found
    }
    /// One more picture for a turn that has ended, once what ran after it is done: what that wrote belongs to the turn.
    /// Ask before the chat's next message goes.
    func extend(_ id: String) async -> Answer {
        guard let turn = turns[id] else { return .failure(.gone) }
        let answer = await store.extend(turn.id, hurries: store.hurries)
        switch answer {
        case .success(let next?):
            put(next)
            name(next)
        case .success(nil):
            kept.removeAll { $0.id == turn.id }
            turns[id] = nil
            answers[id] = .success(nil)
        case .failure: break
        }
        return answer
    }
    /// Whether these files are still as the chat's last turn left them.
    func compare(_ paths: [String]) async -> Result<[String: UndoStill], UndoReason> {
        await store.compare(paths, harness: harness, session: session)
    }

    /// What the turn changed in one of its files, for a file whose change the harness did not say.
    func difference(_ path: UndoPath, in id: String) async -> DiffModel? {
        guard let turn = turns[id] ?? without[id], case .success(let text) = await store.difference(turn.id, path), var diff = DiffModel.parse(text, path: turn.shown(path)).first else { return nil }
        // A repository inside knows its files by their names in it.
        if inner(turn).contains(where: { $0.path == path }) { diff.path = turn.shown(path) }
        return diff
    }

    // MARK: Undo and Redo

    /// A turn of this chat is at work: its files are not to move under it. While the picture at a turn's end is taken an
    /// undo may be asked for: the store does one thing after another, and that picture came first.
    private var busy: Bool {
        settle()
        return going != nil || unasked != nil
    }
    /// One undo or redo at a time, whose card says so once it takes long.
    private func work<Value>(_ id: String, _ body: () async -> Value) async -> Value {
        working = id
        let watch = Task { @MainActor [weak self] in
            try await Task.sleep(for: .seconds(1))
            self?.slow = true
        }
        defer { watch.cancel(); working = nil; slow = false }
        return await body()
    }

    /// Undo on a turn's card. It is done at once when the harness said all that was changed and nothing else is to be
    /// known; else the sheet asks, also when a file the harness edited is not as its edits leave it. `edits` are what the
    /// harness said it changed in the turn, one after another (`edits(_:)`).
    func undo(_ id: String, edits: [DiffModel]) async {
        guard working == nil, !busy, let turn = turns[id] else { return }
        refused[id] = nil
        // In the order it said them, which is the sheet's too.
        var had = Set<String>()
        let said = edits.flatMap { [$0.path, $0.oldPath].compactMap(\.self) }.filter { had.insert($0).inserted }
        await work(id) {
            switch await store.plan(turn.id, said: said) {
            case .failure(let reason): refused[id] = reason.words
            case .success(var plan):
                if !plan.files(.said).isEmpty {
                    let sure = await certain(turn.id, edits, said)
                    plan.doubt(but: sure.files, folds: sure.folds)
                }
                if plan.files.isEmpty { refused[id] = Self.nothing } else if plan.asks { asking = ChatUndoAsk(id: id, said: said, plan: plan) } else { await make(id, said, plan.ticked) }
            }
        }
    }
    static let nothing = "Its files are as they were before it already."
    /// The files that are at the turn's end just as the harness's edits leave them. In the others somebody else wrote too, a command or
    /// the person. What can't be looked at is not sure.
    private func certain(_ turn: UUID, _ edits: [DiffModel], _ said: [String]) async -> ChatSure {
        guard !said.isEmpty else { return ChatSure() }
        let texts = (try? await store.texts(turn, said).get()) ?? UndoTexts()
        return ChatSure(files: await Self.explained(edits, texts), folds: texts.folds)
    }
    /// Looks through the edits of every turn that has pictures, before Review takes anything back.
    func judge(_ turns: [ChatTurn]) async {
        var found: [UUID: ChatSure] = [:]
        for turn in turns {
            guard let kept = self.turns[turn.id], sure[kept.id] == nil else { continue }
            let edits = Self.edits(turn), one = await certain(kept.id, edits, Array(Set(edits.flatMap { [$0.path, $0.oldPath].compactMap(\.self) })))
            // Its last picture may have been taken again meanwhile.
            if self.turns[turn.id]?.after == kept.after { found[kept.id] = one }
        }
        if !found.isEmpty { sure.merge(found) { $1 } }
    }
    /// Goes through the edits beside the window's work.
    @concurrent nonisolated private static func explained(_ edits: [DiffModel], _ texts: UndoTexts) async -> Set<UndoPath> {
        UndoEdits.explained(edits, texts)
    }
    /// What a harness said it changed in a turn, edit by edit; the turn's changes as a whole, as Codex says them too, only
    /// where no edit says them. An edit that was refused or stopped changed nothing.
    nonisolated static func edits(_ turn: ChatTurn) -> [DiffModel] {
        let edits = turn.items.flatMap { item -> [DiffModel] in if case .tool(let call) = item.content, call.status == .done { call.diffs } else { [] } }
        let said = Set(edits.flatMap { [$0.path, $0.oldPath].compactMap(\.self) })
        return edits + turn.diffs.filter { !said.contains($0.path) }
    }
    /// Undo in the sheet: the files that are ticked.
    func confirm(_ only: Set<UndoPath>) async {
        guard working == nil, !busy, let ask = asking else { return }
        await work(ask.id) { await make(ask.id, ask.said, only) }
    }
    private func make(_ id: String, _ said: [String], _ only: Set<UndoPath>) async {
        guard let turn = turns[id] else { return }
        await settleLater()
        let answer = await store.undo(turn.id, said: said, only: only)
        switch answer {
        case .failure(let reason):
            asking = nil
            refused[id] = reason.words
        case .success(let outcome):
            put(outcome.turn)
            if !outcome.done.isEmpty {
                keeper.company.changed(store.folder, chat: chat, name: name())
                undone()
                look()
                moved()
            }
            // What could not be put back is said in the sheet, which opens for it.
            if outcome.failed.isEmpty { asking = nil } else {
                asking = ChatUndoAsk(id: id, said: said, plan: asking?.plan ?? UndoPlan(turn: turn, files: turn.files), failed: outcome.failed, done: outcome.done.count)
            }
        }
    }
    /// The files have moved, and the newest picture is of before that: the next turn begins at one that is right.
    func look() { if keeper.keeps { store.schedule { _ = $0.warm() } } }
    /// Review has put files back. Another chat at work in the folder is told of that as of an undo: it is none of its turn's work.
    func tookBack() {
        keeper.company.changed(store.folder, chat: chat, name: name())
        moved()
        look()
    }
    func redo(_ id: String) async {
        guard working == nil, !busy, let turn = turns[id] else { return }
        refused[id] = nil
        await settleLater()
        switch await work(id, { await store.redo(turn.id) }) {
        case .failure(let reason): refused[id] = reason.words
        case .success(let outcome):
            put(outcome.turn)
            if !outcome.done.isEmpty {
                keeper.company.changed(store.folder, chat: chat, name: name())
                look()
                moved()
            }
            let left = outcome.failed.map { "\($0.shown) could not be put back: \($0.reason)." }
                + (outcome.stayed.isEmpty ? [] : [ChatUndo.list(outcome.stayed) + (outcome.stayed.count == 1 ? " has changed since and stays as it is." : " have changed since and stay as they are.")])
            if !left.isEmpty { refused[id] = left.joined(separator: " ") }
        }
    }

    // MARK: What the harness is told

    /// What has been undone, and what redone, since the harness was told last: by turns, for `told(_:)` once the message
    /// has gone.
    var untold: (ids: [UUID], undone: [String], redone: [String]) {
        var ids: [UUID] = [], undone: [String] = [], redone: [String] = []
        for turn in kept {
            let files = turn.undoneFiles, before = Set(turn.told ?? [])
            let fresh = files.filter { !before.contains($0) }, back = turn.back ?? []
            if fresh.isEmpty && back.isEmpty { continue }
            ids.append(turn.id)
            undone += fresh
            redone += back
        }
        func once(_ names: [String]) -> [String] { var seen = Set<String>(); return names.filter { seen.insert($0).inserted } }
        // Undone in one turn and put back in another: as it is now.
        let now = Set(undone)
        return (ids, once(undone), once(redone).filter { !now.contains($0) })
    }
    /// The message has gone, with what `untold` said.
    func told(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        for index in kept.indices where ids.contains(kept[index].id) {
            kept[index].told = kept[index].undone == nil ? nil : kept[index].undoneFiles
            kept[index].back = nil
            for (id, old) in turns where old.id == kept[index].id { turns[id] = kept[index] }
        }
        store.schedule { $0.told(ids) }
    }

    /// The message with a line after it that tells the harness which files are not as it left them any more.
    nonisolated static func told(_ text: String, undone: [String], redone: [String] = []) -> String {
        var lines: [String] = []
        if !undone.isEmpty { lines.append("(I undid your changes to " + list(undone) + (undone.count == 1 ? ". It is as it was" : ". They are as they were") + " before that message.)") }
        if !redone.isEmpty { lines.append("(I put your changes to " + list(redone) + " back.)") }
        return ([text] + lines).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    /// Names one after another, ten at the most and then how many more. One that would not read as a name on one line is
    /// put between backquotes.
    nonisolated static func list(_ names: [String]) -> String {
        let most = 10
        var parts = names.prefix(most).map { name in
            let plain = String(name.unicodeScalars.map { $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}" ? " " : Character($0) })
            let odd = plain != name || plain.contains(", ") || plain.contains(" and ") || plain.contains("`") || plain.contains(")") || plain.contains(". ") || plain != plain.trimmingCharacters(in: .whitespaces)
            return odd ? "`" + plain.replacingOccurrences(of: "`", with: "'") + "`" : plain
        }
        if names.count > most { parts.append("\(names.count - most) more") }
        return ChatRevert.list(parts)
    }
    /// How many files a list names, without the ones between backquotes being read as more.
    private nonisolated static func count(_ list: Substring) -> Int {
        var bare = "", quoted = false
        for letter in list { if letter == "`" { quoted.toggle(); bare.append("x") } else if !quoted { bare.append(letter) } }
        let parts = bare.replacingOccurrences(of: " and ", with: ", ").components(separatedBy: ", ")
        guard let last = parts.last, last.hasSuffix(" more"), let more = Int(last.dropLast(5)) else { return parts.count }
        return parts.count - 1 + more
    }

    /// A message, the person's words apart from the app's.
    struct Parted: Equatable {
        var text: String
        var notes: [String]
        /// The line that went with a message the model read while it worked (`ChatMidway`), as it was sent.
        var midway: String? = nil
        /// The person's notes on lines in Review, which stood before the text (`ChatLineNote`).
        var onLines: [ChatLineNote] = []

        /// The message as it went, without the app's lines.
        var whole: String { onLines.isEmpty ? text : ChatLineNote.told(onLines, text, folder: "") }
        /// The words that the person wrote, those of the notes too: a turn is found again by them.
        var asked: String { (onLines.map(\.words) + [text]).filter { !$0.isEmpty }.joined(separator: "\n\n") }
        /// Those texts of the bubble that find looks through, in its order.
        var searchable: [String] { onLines.map(\.words) + [text] }
        /// The same where one line has to do: "cart.ts:39: Why not reuse lineTotal here? The rest is fine."
        var brief: String { (onLines.map { $0.title + ": " + $0.words } + [text]).filter { !$0.isEmpty }.joined(separator: " ") }
    }
    /// A message the person sent and the lines the app put after it, apart: those of the Review sheet too
    /// (`ChatRevert.told`), in the order they were put. `harness` is its name.
    nonisolated static func parted(_ text: String, harness: String = "The harness") -> Parted {
        var rest = text, notes: [String] = [], midway: String?
        while true {
            let revert = ChatRevert.parted(rest)
            if let note = revert.note { rest = revert.text; notes.insert(note, at: 0); continue }
            let line = rest.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
            func files(_ start: String, _ ends: [String]) -> Int? {
                guard line.hasPrefix(start), let end = ends.first(where: line.hasSuffix) else { return nil }
                return count(line.dropFirst(start.count).dropLast(end.count))
            }
            let note: String
            if ChatMidway.tells(line) {
                // The app's own message has two of them.
                midway = [String(line), midway].compactMap { $0 }.joined(separator: "\n\n")
                rest = String(rest.dropLast(line.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if EndedServers.tells(line) {
                note = "\(harness) was told that its servers ended"
            } else if let number = files("(I undid your changes to ", [". It is as it was before that message.)", ". They are as they were before that message.)"]) {
                note = "\(harness) was told that \(number == 1 ? "1 file was" : "\(number) files were") undone"
            } else if let number = files("(I put your changes to ", [" back.)"]) {
                note = "\(harness) was told that \(number == 1 ? "1 file was" : "\(number) files were") redone"
            } else {
                let own = ChatLineNote.parted(rest)
                return Parted(text: own.text, notes: notes, midway: midway, onLines: own.notes)
            }
            rest = String(rest.dropLast(line.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            notes.insert(note, at: 0)
        }
    }
}

/// What the sheet asks about, or says went wrong.
struct ChatUndoAsk: Identifiable, Equatable {
    /// The turn's id in the chat.
    var id: String
    /// The files the harness said it edited.
    var said: [String]
    var plan: UndoPlan
    /// What could not be put back, and how many files were.
    var failed: [UndoOutcome.Failure] = []
    var done = 0

    /// What the sheet says above the files, for as many as are ticked.
    func intro(_ count: Int, harness: String, now: Date = Date()) -> String {
        let when = ChatTimes.short(plan.turn.began, now: now), before = plan.turn.prompt == nil ? "this turn began at \(when)" : plan.turn.returned == true ? "the failure went back at \(when)" : "your message at \(when)"
        let puts = count == 0 ? "Puts the files you choose back as they were before \(before)." : count == 1 ? "Puts 1 file back as it was before \(before)." : "Puts \(count) files back as they were before \(before)."
        return puts + " The conversation stays, and \(harness) is told with your next message."
    }
    /// Who else may have changed what the harness did not say it changed.
    var company: String {
        let others = plan.turn.others
        if plan.turn.cut == true { return "\(appName) was closed while this turn ran: what you changed until it opened again is here too." }
        if others.isEmpty { return "By a command it ran, or by you meanwhile." }
        return ChatRevert.list(others.prefix(3) + (others.count > 3 ? ["\(others.count - 3) more"] : [])) + " worked here at the same time."
    }
    /// What an undo leaves as it is, below the files.
    var stays: String {
        ([plan.turn.committed ? "The commit it made stays." : nil, ChatTurnChanges.aside(plan.aside)].compactMap { $0 }
            + ["What commands did elsewhere, such as in a database or with git push, is not undone."]).joined(separator: " ")
    }
    var trouble: String? {
        guard !failed.isEmpty else { return nil }
        let said = failed.prefix(3).map { "\($0.shown) could not be put back: \($0.reason)." } + (failed.count > 3 ? ["Nor could \(failed.count - 3) more."] : [])
        return (said + (done > 0 ? [done == 1 ? "The other was." : "The others were."] : [])).joined(separator: " ")
    }
}

/// What a turn's card shows: the files the harness said it edited, the ones it did not say, and where Undo stands.
struct ChatTurnChanges: Equatable {
    /// Whether there is an undo for it, or was one. Without one there is no button. `preparing`: the picture after it is
    /// still being taken.
    enum Undo: Equatable { case none, preparing, can, undone, partly }
    struct Row: Equatable, Identifiable {
        var path: String
        /// Nil for a file that is not text.
        var added: Int?
        var removed: Int?
        var outside = false
        var badge: String?
        /// The change as the harness said it; else the file's place in the pictures, by which the change is read.
        var diff: DiffModel?
        var kept: UndoPath?
        var id: String { path }
    }
    var rows: [Row] = []
    /// How many files changed, and of those not shown.
    var count = 0
    var more = 0
    var undo = Undo.none
    /// Not now, or not here: the button is dimmed and says why. Empty while it is at work, which `slow` shows.
    var blocked: String?
    var slow = false
    /// Why there may be more, each reason in a sentence, as the line over the composer has them.
    var least: [String] = []
    /// What is said below the files, and what kept an undo from being made.
    var foot: String?
    var trouble: String?

    static let most = 20
    static let wait = "Wait for the turn to end"
    static let prepares = "Preparing Undo…"
    /// It has files that a commit of the project's may take.
    var commits: Bool { more > 0 || rows.contains { !$0.outside } }
    /// Whether the lines added and removed show: not once they were put back.
    var counts: Bool { undo == .none || undo == .can || undo == .preparing }

    var added: Int { rows.reduce(0) { $0 + ($1.added ?? 0) } + rest.added }
    var removed: Int { rows.reduce(0) { $0 + ($1.removed ?? 0) } + rest.removed }
    private var rest = (added: 0, removed: 0)
    var heading: String {
        let number = ChatCounts.words(count), changed = count == 1 ? "1 file changed" : number + " files changed"
        switch undo {
        case .undone: return changed + " · Undone"
        case .partly: return "Undone, except " + (count == 1 ? "1 file" : number + " files")
        case .none where count == 0: return "Files may have changed"
        default: return (least.isEmpty ? "" : "At least ") + changed
        }
    }

    static func == (a: Self, b: Self) -> Bool {
        a.rows == b.rows && a.count == b.count && a.more == b.more && a.least == b.least && a.undo == b.undo && a.blocked == b.blocked && a.slow == b.slow && a.foot == b.foot && a.trouble == b.trouble && a.rest == b.rest
    }

    /// `files` are the ones the harness said it edited, `turn` what the pictures say. `busy` is a chat with a turn at
    /// work, `preparing` a turn whose last picture is still being taken, and `off` why the folder as a whole has no Undo.
    @MainActor init(_ files: [DiffModel], _ turn: UndoTurn?, folder: String, busy: Bool = false, working: Bool = false, slow: Bool = false, trouble: String? = nil,
                    preparing: Bool = false, off: UndoReason? = nil, taken: ChatTaken = ChatTaken(), back: Set<String> = []) {
        self.trouble = trouble
        // The disk may hold a name in other letters than the harness says it in.
        func key(_ path: String) -> UndoPath { UndoPath(path).folded }
        // The pictures' own numbers, as Undo and Review have them, less what was taken back in Review.
        let gone = Set(turn.map { turn in (turn.files + (turn.inner ?? []).flatMap(\.files)).filter { taken.whole(turn.id, $0.path) }.map { key($0.shown) } } ?? [])
            .union(back.map { key(ChatRevert.relative($0, folder: folder)) })
        let all = turn.map { $0.files + ($0.inner ?? []).flatMap(\.files) } ?? []
        let known = turn?.missing == nil ? Dictionary(all.map { (key($0.shown), $0) }) { first, _ in first } : [:]
        func count(_ file: UndoFile) -> (added: Int?, removed: Int?) {
            let back = turn.flatMap { taken.turns[$0.id]?.parts[file.path] }
            return (file.added.map { max(0, $0 - (back?.added ?? 0)) }, file.removed.map { max(0, $0 - (back?.removed ?? 0)) })
        }
        var rows = files.filter { !gone.contains(key(ChatRevert.relative($0.path, folder: folder))) }.map { file in
            let path = ChatRevert.relative(file.path, folder: folder), seen = taken.said.contains(file.path) ? nil : known[key(path)]
            let lines = seen.map(count) ?? (file.added, file.removed)
            return Row(path: path, added: lines.added, removed: lines.removed,
                       outside: ChatChanges.outside(file.path, folder: folder), badge: ChatChanges.outside(file.path, folder: folder) ? ChatFileBadge.outside(file) : nil, diff: file.words == DiffModel.unkept || file.words == DiffModel.elsewhere ? nil : file, kept: seen?.path)
        }
        // Where the harness moved a file, the pictures have the old name as a file that is gone: a row of its own, as in Review.
        let said = Set(files.map { key(ChatRevert.relative($0.path, folder: folder)) })
        guard let turn else {
            if preparing { undo = .preparing } else if let off, !files.isEmpty { foot = Self.cant(off) }
            set(rows)
            return
        }
        let unsaid = all.filter { !said.contains(key($0.shown)) && !gone.contains(key($0.shown)) }
        rows += unsaid.map { Row(path: $0.renamed ?? $0.shown, added: count($0).added, removed: count($0).removed, badge: $0.renamed.map { _ in "Renamed" }, kept: $0.path) }
        // More files than a turn keeps the names of are counted all the same.
        let left = (turn.inner ?? []).reduce(0) { $0 + $1.count - $1.files.count }
        var hidden = taken.turns[turn.id]?.all == true ? 0 : max(0, turn.count - turn.files.count) + left
        // What is never copied is a file of the turn's as well, without numbers.
        rows += turn.aside.filter { $0.file && !said.contains(key($0.shown)) }.map { Row(path: $0.shown) }
        // A turn that changed nothing but what is in repositories of their own has a card too, without Undo.
        if rows.isEmpty { rows = turn.aside.map { Row(path: $0.shown) } }
        let whose = turn.cut == true ? "By a command it ran, or by you until \(appName) was opened again."
            : turn.others.isEmpty ? "By a command it ran, or by you meanwhile." : "By a command it ran, or by others meanwhile."
        foot = [turn.missing.map(Self.cant), files.isEmpty && !rows.isEmpty ? whose : nil,
                turn.missing == nil ? Self.leaves(turn, outside: rows.count(where: \.outside), taken: { gone.contains(key($0.shown)) }) : nil].compactMap { $0 }.joined(separator: " ")
        if foot == "" { foot = nil }

        if let undone = turn.undone {
            let back = Set(turn.undoneFiles.map(key)), stayed = Set(turn.stayedFiles.map(key)), aside = Set(turn.aside.map { key($0.shown) }), inner = Set((turn.inner ?? []).flatMap(\.files).map { key($0.shown) })
            // The files that stayed first, by name. The turn may have no row for one, as it keeps the names of a few hundred alone.
            let known = Dictionary(rows.map { (key($0.path), $0) }) { first, _ in first }
            var seen = Set<UndoPath>()
            let named = undone.stayed.sorted().filter { !taken.whole(turn.id, $0) && seen.insert(key(turn.shown($0))).inserted }.map { path in
                known[key(turn.shown(path))] ?? Row(path: turn.shown(path), kept: path)
            }
            let left = named + rows.filter { !back.contains(key($0.path)) && !stayed.contains(key($0.path)) && ($0.badge != nil || aside.contains(key($0.path)) || inner.contains(key($0.path))) }
            if left.isEmpty { undo = .undone } else {
                undo = .partly
                rows = left.map { row in var row = row; row.badge = row.badge ?? "Stayed"; return row }
                hidden = 0
                foot = Self.leaves(turn, outside: 0, undone: true, taken: { gone.contains(key($0.shown)) })
            }
        } else if turn.count == 0 || turn.missing != nil || !gone.isEmpty && gone.count >= turn.files.count && hidden == 0 { undo = .none } else {
            undo = .can
            if turn.switched { blocked = UndoReason.switched.words }
        }
        if working { blocked = ""; self.slow = slow } else if busy, blocked == nil { blocked = Self.wait }
        set(rows, hidden)
        // The lines of the files that have no row here, and that the turn has no names of.
        if undo != .partly, let added = turn.added, let removed = turn.removed, hidden > 0 {
            rest.added += max(0, (turn.inner ?? []).reduce(added) { $0 + $1.added } - all.reduce(0) { $0 + ($1.added ?? 0) })
            rest.removed += max(0, (turn.inner ?? []).reduce(removed) { $0 + $1.removed } - all.reduce(0) { $0 + ($1.removed ?? 0) })
        }
    }
    static func cant(_ reason: UndoReason) -> String { "Can’t be undone: " + reason.because }
    private mutating func set(_ all: [Row], _ hidden: Int = 0) {
        rows = Array(all.prefix(Self.most))
        count = all.count + hidden
        more = count - rows.count
        for row in all.dropFirst(Self.most) { rest.added += row.added ?? 0; rest.removed += row.removed ?? 0 }
    }

    /// What an undo of the turn leaves as it is, and where that can be put back instead. `undone`: it was made, and what stayed is
    /// listed over these words.
    static func leaves(_ turn: UndoTurn, outside: Int, undone: Bool = false, taken: (UndoFile) -> Bool = { _ in false }) -> String? {
        // Less what Review has taken back already.
        let inner = (turn.inner ?? []).compactMap { one in
            var one = one
            one.count -= one.files.count(where: taken)
            return one.count > 0 ? one : nil
        }
        let count = inner.reduce(0) { $0 + $1.count }, unknown = turn.unlisted
        let words = aside(turn.aside.filter { $0.file || unknown.contains($0.shown) })
        guard count > 0 else {
            // A badge says that it is outside; that an undo doesn't reach it is said where there is one.
            let leaves = turn.count > 0 && outside > 0 && !undone ? "Undo leaves the \(outside == 1 ? "file" : "\(outside) files") outside the project as \(outside == 1 ? "it is" : "they are")." : nil
            return leaves.map { $0 + (words.map { " " + $0 } ?? "") } ?? words
        }
        let names = ChatRevert.list(inner.prefix(3).map(\.shown) + (inner.count > 3 ? ["\(inner.count - 3) more"] : []))
        let back: String = if undone || outside == 0 && turn.count > 0 { count == 1 ? "Review can take it back." : "Review can take them back." } else if turn.count > 0 {
            "Review can take back \(count == 1 ? "the one" : "those") in the \(inner.count == 1 ? "repository" : inner.count == 2 ? "two repositories" : "repositories")."
        } else { "Undo is for the project’s own files. Review can take back \(count == 1 ? "the one" : "the ones") in \(names)." }
        let leaves = undone || turn.count == 0 ? nil : "Undo leaves the \(count == 1 ? "file" : "\(count) files") in \(names)"
            + (outside > 0 ? " and the \(outside == 1 ? "one" : "\(outside)") outside the project" : "") + " as \(count + outside == 1 ? "it is" : "they are")."
        return [leaves, back, words].compactMap(\.self).joined(separator: " ")
    }
    /// What a turn changed that no undo puts back.
    static func aside(_ aside: [UndoAside]) -> String? {
        func some(_ names: [String]) -> String { ChatRevert.list(names.prefix(3) + (names.count > 3 ? ["\(names.count - 3) more"] : [])) }
        let files = aside.filter { $0.why != .repository }.map(\.shown), inside = aside.filter { $0.why == .repository }.map(\.shown)
        let said = [files.isEmpty ? nil : "Never copied, so not undone: " + some(files) + ".",
                    inside.isEmpty ? nil : "Changes in " + some(inside) + (inside.count == 1 ? ", a repository of its own, are not undone." : ", repositories of their own, are not undone.")]
        return said.contains { $0 != nil } ? said.compactMap { $0 }.joined(separator: " ") : nil
    }
}
extension ChatUndo {
    /// The card of a turn, by its id in the chat. `files` is what is left of what the harness said, and `said` all of it, where
    /// parts were taken back by that: the pictures still have a file of which nothing is left.
    func card(_ id: String, files: [DiffModel], said: [DiffModel] = [], busy: Bool, taken: ChatTaken = ChatTaken()) -> ChatTurnChanges {
        let gone = gone(in: id), files = whole(gone.isEmpty ? files : files.filter { !gone.contains($0.path) }, of: id, taken: taken), said = gone.isEmpty ? said : said.filter { !gone.contains($0.path) }
        let own = Set((files + said).map { Self.key($0.path, folder: folder) })
        var changes = ChatTurnChanges(files + outside(id, but: own), (turns[id] ?? without[id]).map(named), folder: folder, busy: busy, working: working == id, slow: slow, trouble: refused[id],
                        preparing: preparing.contains(id), off: off, taken: taken, back: Self.back(said, but: files))
        changes.least = least(id)
        return changes
    }
    /// Whether a turn changed anything that Review has: what its harness said, what the pictures have, or what is outside the project.
    func reviews(_ id: String, _ files: [DiffModel]) -> Bool {
        !files.isEmpty || (turns[id] ?? without[id]).map { $0.total > 0 } == true || outsides[id]?.contains(where: \.sure) == true
    }
    /// The files of which nothing is left.
    static func back(_ said: [DiffModel], but left: [DiffModel]) -> Set<String> { Set(said.map(\.path)).subtracting(left.map(\.path)) }
}
