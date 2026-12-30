import SwiftUI
import Synchronization

// A message from Return until the harness says it. It stands in the conversation from the first moment, in a row that stays its own, and
// the line under it says what goes on: the harness starts, a model loads, another chat has the engine. It used to be drawn in three places
// one after the other, over the composer, at the column's end and in its turn, and the window changed its layout with each. Where the
// harness does not start the message stays, with a card in the place of the line that says what stopped it.

struct ChatWay: Equatable, Sendable {
    /// Its row in the column. The harness's own message takes its place in it (`ChatRowTable.follow`).
    var row: String
    /// The message as it was written, and as it stands in the queue while it waits there.
    var one: ChatQueuedMessage
    /// The same as the column shows it.
    var message: ChatUserMessage
    /// When the person sent it, and since when the time in the line under it counts: anew once the engine is the chat's, as another chat's
    /// reply is no work of this one's.
    var sent: Date
    var began: Date
    /// No program ran as it was sent. It stays in the conversation then, whatever comes of the start, and goes into no queue that is seen.
    var fresh: Bool
    /// The person pressed Stop after it had left the queue: it comes back before it goes, or its turn is stopped as it begins.
    var halted = false
    /// The harness is being given it. Until then nothing of it has gone, and Stop has it back at once.
    var handed = false
    /// VoiceOver was told that it was sent.
    var told = false
    /// Why its harness did not start, in words. It isn't sent by itself then.
    var failed: String?
    /// What the harness itself said as it went, its error lines and its other notes. Its own line says what is wrong, where the app's only
    /// says that it stopped.
    var lines: [String] = []
    var notes: [ChatNote] = []
    /// Both, for the card and for Copy Error.
    var why: String? { failed.map { failed in (lines.filter { $0 != failed } + [failed]).joined(separator: "\n") } }
    /// What the app says of the harness under the first message of a conversation (`AcpHarness.caveat`). The engine says it once the program
    /// is there. It has its place from Return on, so that nothing moves for it.
    var caveat: String?
    var caveatRow: String { row + "-note" }

    /// So long a harness takes to start before the line says that this is longer than usual. How long the app waits at the most is each
    /// engine's own.
    static var patience: TimeInterval { patient.withLock { $0 } }
    static let patient = Mutex<TimeInterval>(20)
    /// The most of a program's words that are kept across a quit.
    static let longest = 2_000
}

extension ChatWay {
    /// The notes that waited for the message's turn, now that there is none. What the app says of the harness itself is no news of this start.
    mutating func hears(_ early: [ChatEvent]) {
        for case .notice(_, let note) in early where note.text != caveat {
            if note.level == .error { lines.append(Self.headless(note.text)) } else { notes.append(note) }
        }
        lines.removeAll(where: \.isEmpty)
    }
    /// The harness's own lines, without the head that the launcher script writes before them: the project, the model and a rule, which the chat
    /// shows already.
    static func headless(_ text: String) -> String {
        let raw = text.split(separator: "\n", omittingEmptySubsequences: false), all = raw.prefix(8).map { $0.trimmingCharacters(in: .whitespaces) }
        let rule = all.firstIndex { $0.count > 9 && $0.allSatisfy { $0 == "─" } }, starts = all.first { !$0.isEmpty }?.hasPrefix("❯") == true
        let own = if starts, let rule { raw[(rule + 1)...].joined(separator: "\n") } else { text }
        return own.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A message over the composer, and its place among all that wait.
struct ChatWaitingRow: Equatable, Sendable {
    var place: Int
    var message: ChatQueuedMessage
}

/// The person took the message back before it went. It is in the composer again, and whoever was sending it has nothing more to do.
struct ChatTakenBack: Error {}

extension ChatSessionController {
    /// A message is on its way, or its harness starts for it: a line under it says what goes on.
    var onItsWay: Bool { way != nil && way?.failed == nil }
    /// The messages that stand over the composer: all that wait but the one that the conversation has.
    var waitingRows: [ChatWaitingRow] {
        let shown = way?.one.id
        return queued.enumerated().filter { $0.element.id != shown }.map { ChatWaitingRow(place: $0.offset, message: $0.element) }
    }
    /// The message stands in the conversation from now on.
    func stand(_ one: ChatQueuedMessage, fresh: Bool, row: String? = nil, sent: Date = Date(), failed: String? = nil) {
        way = ChatWay(row: row ?? rows.next(), one: one, message: Self.outgoing(one.text, one.attachments, folder: folder), sent: sent, began: Date(),
                      fresh: fresh, failed: failed, caveat: fresh && !recorded && AcpHarness.harnesses.contains(harness) ? AcpHarness.caveat(harness) : nil)
    }
    /// The message as a turn of its own at the column's end, with what is said under it.
    var ownTurn: ChatTurn? {
        guard let way else { return nil }
        let notes = way.failed == nil ? way.caveat.map { [(way.caveatRow, ChatNote(level: .info, text: $0))] } ?? []
            : way.notes.enumerated().map { ("\(way.row)-said-\($0.offset)", $0.element) }
        return ChatTurn(id: way.row, items: [ChatItem(id: way.row, content: .user(underway ?? way.message))] + notes.map { ChatItem(id: $0.0, content: .notice($0.1)) })
    }
    /// A note that the engine gives as the program starts, before there is a turn: it would push the message down that stands there already.
    /// It waits until the message is in its turn, and goes under it.
    func comesEarly(_ event: ChatEvent) -> Bool {
        guard case .notice = event, way?.fresh == true, transcript.turns.isEmpty else { return false }
        early.append(event)
        if way?.failed != nil { way?.hears(early); early = [] }
        return true
    }
    /// Puts them there, or where such notes go in a chat without a message.
    func placeEarly(under message: Bool) {
        let notes = early
        early = []
        for event in notes {
            guard case .notice(let id, let note) = event else { continue }
            put(note: event)
            if message, note.text == way?.caveat, let way, let item = id ?? transcript.turns.last?.items.last?.id { rows.follow(way.caveatRow, as: item) }
        }
    }
    /// What waited goes, as one message. It stands in the conversation before it leaves the queue, so that no moment is without it.
    func leaves(_ waiting: [ChatQueuedMessage], as one: ChatQueuedMessage) {
        if let way, waiting.contains(where: { $0.id == way.one.id }) {
            let message = way.one.id == one.id ? way.message : Self.outgoing(one.text, one.attachments, folder: folder)
            self.way?.one = one
            self.way?.message = message
        } else { stand(one, fresh: false) }
        underway = way?.message
        queued.removeAll { message in waiting.contains { $0.id == message.id } }
    }
    /// It is neither in the queue nor on its way any more: the harness has said it, or the person has it back.
    func settleWay() {
        guard let way, underway == nil, !queued.contains(where: { $0.id == way.one.id }) else { return }
        self.way = nil
        // Nor does a reply to it come, unless its turn is open.
        if transcript.openTurn == nil { opening = false }
        if !early.isEmpty { placeEarly(under: false) }
    }
    /// The harness has said it, under this id: the same row, and the time it was sent at.
    func landed(as id: String) {
        guard let way else { return }
        if seen[id] == nil { seen[id] = way.sent }
        rows.follow(way.row, as: id)
        // Another one went before the one that stands there, which has a row of its own from now on.
        if queued.contains(where: { $0.id == way.one.id }) { self.way?.row = rows.next() }
    }

    /// Stop before there is a turn. What the harness has not been given is in the composer again at once, with what waited behind it, and the
    /// program goes on starting for the next message, or the model loading. False when there is a turn to stop.
    func takeBack() -> Bool {
        guard let way, way.failed == nil, transcript.openTurn == nil else { return false }
        guard !way.handed || queued.contains(where: { $0.id == way.one.id }) else { self.way?.halted = true; return true }
        opening = false
        if !queued.contains(where: { $0.id == way.one.id }) {
            givenBack.insert(way.row)
            self.way = nil
            underway = nil
            queued.insert(way.one, at: 0)
            line?.leave()
            meter.gaveUp()
        }
        unqueue()
        return true
    }
    /// Before the harness gets it: the person may have taken it back meanwhile, and sent another. `row`: its own.
    func heeded(_ row: String?) throws { if tookBack(row) { throw ChatTakenBack() } }
    func tookBack(_ row: String?) -> Bool { row.map(givenBack.contains) == true }

    /// The harness did not start for the message that stands in the conversation. It stays there, with a card that says why, and waits for the
    /// person; what was written after it goes back into the composer. False where no message stands there: each goes back then.
    @discardableResult
    func stumbled(_ words: String) -> Bool {
        guard var way, way.fresh, !way.halted, folderTrust == nil else { return false }
        opening = false
        // That a program is gone says less than why, which is known a moment before or after.
        if way.failed == nil || words != chatWords(ChatEngineError.notRunning) { way.failed = words }
        way.hears(early)
        early = []
        (way.one.kept, way.handed) = (true, false)
        unanswered = nil
        self.way = nil
        underway = nil
        queued.removeAll { $0.id == way.one.id }
        unqueue()
        queued.insert(way.one, at: 0)
        self.way = way
        return true
    }

    /// The same for what a send or a start threw. A program that runs and refuses the message, as for a file that can't be had, is no start
    /// that failed: the words go back into the composer, where they can be changed.
    @discardableResult
    func stumbled(over error: any Error) -> Bool {
        guard !(error is ChatTakenBack), phase != .running || error as? ChatEngineError == .notRunning else { return false }
        return stumbled(chatWords(error))
    }

    // MARK: What its card does

    /// The harness starts again from a card that says why it did not, and the message that waits for it in the conversation goes.
    func startAgain() { if way?.failed != nil { tryAgain() } else { begin() } }
    /// The message under a card is to go: the card makes room for the line, with the time from now on, and for Stop. False where none stands there.
    @discardableResult
    func revive() -> Bool {
        guard way?.failed != nil, let place = queued.firstIndex(where: { $0.id == way?.one.id }) else { return false }
        way?.failed = nil
        way?.lines = []
        way?.notes = []
        way?.began = Date()
        way?.told = false
        way?.one.kept = false
        queued[place].kept = false
        lostNoMore()
        return true
    }
    /// Try Again: the same message goes once more, and once, however often the button is pressed.
    func tryAgain() {
        guard revive() else { return }
        sends += 1
        guard line?.enter(self) ?? true else { return }
        goOn()
    }
    /// Edit: its words are in the composer again, before what is written there, and the conversation is as it was before it.
    func changeFailed() {
        guard way?.failed != nil, let id = way?.one.id else { return }
        editQueued(id)
        lostNoMore()
    }

    /// Whether nothing came of a turn but the person's message, and what the app says under it.
    func bare(_ turn: ChatTurn) -> Bool {
        var own = 0
        for item in turn.items {
            guard item.parent == nil else { return false }
            switch item.content {
            case .user: own += 1
            case .notice: break
            default: return false
            }
        }
        return own == 1
    }
    /// The newest turn failed before the model had said a word: its card can have the message go again in its place, or give it back.
    func canGoAgain(_ turn: String) -> Bool { newest(turn) && turns.last.map(bare) == true && prompt(of: turn) != nil }
    /// Takes such a turn out of the column, and says what its message was, its row and when it was sent.
    private func lift(_ turn: String) -> (one: ChatQueuedMessage, row: String, sent: Date)? {
        guard canGoAgain(turn), let message = prompt(of: turn),
              let id = turns.last?.items.first(where: { if case .user = $0.content { true } else { false } })?.id else { return nil }
        let found = (ChatQueuedMessage(text: message.text, attachments: message.attachments), rows.row(of: id), seen[id] ?? Date())
        forget(from: id)
        return found
    }
    /// Try Again on the card of a turn that failed. Where nothing came of it the message stays where it stands. `afresh`: the harness starts
    /// again for it, as it reads its sign-in only then.
    func again(_ turn: String, afresh: Bool = false) async throws {
        guard let (one, row, sent) = lift(turn) else {
            if afresh { return try await signedIn(retrying: turn) }
            if let message = prompt(of: turn) { try await send(message.text, attachments: message.attachments) }
            return
        }
        stand(one, fresh: true, row: row, sent: sent)
        queued.insert(one, at: 0)
        sends += 1
        if afresh, active { await restart(keepsQueue: true) }
        guard onItsWay, line?.enter(self) ?? true else { return }
        goOn()
    }
    /// Edit on such a card.
    func change(_ turn: String) {
        guard let (one, _, _) = lift(turn) else { return }
        draft = [one.text, draft.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = one.attachments + attachments
    }

    /// The program went before the first message of a new conversation had a word of an answer. The message stands where it is, once, and goes
    /// into a conversation of its own when it goes again: the one that ended may have it in its records.
    func standsAlone(_ words: String) -> Bool {
        guard way == nil, startedNew, earlier.isEmpty, transcript.turns.count == 1, let turn = transcript.turns.first, bare(turn), let message = unanswered,
              let id = turn.items.first(where: { if case .user = $0.content { true } else { false } })?.id else { return false }
        let one = ChatQueuedMessage(text: message.text, attachments: message.attachments), row = rows.row(of: id), sent = seen[id] ?? Date()
        // What the harness said into that turn as it went is why it did.
        early += turn.items.compactMap { if case .notice(let note) = $0.content { .notice(id: nil, note) } else { nil } }
        unanswered = nil
        forget(from: id)
        // Nor has the next conversation what was written into that turn.
        for place in queued.indices where queued[place].doubted { (queued[place].kept, queued[place].doubted, queued[place].left) = (false, false, nil) }
        stand(one, fresh: true, row: row, sent: sent)
        queued.insert(one, at: 0)
        guard stumbled(words) else { return false }
        begins()
        return true
    }
}

// MARK: The line under it

extension ChatPhaseLine {
    /// What goes on before there is a turn: what is known to hold the message up, or that the harness starts. `starts`: the engine itself is
    /// on its way.
    static func before(_ way: ChatWay, _ conversation: ChatSessionController, loads: Bool, engine: String? = nil, at now: Date) -> (now: ChatNow, time: String?) {
        let name = Harness.named(conversation.harness).name, time = ChatProgress.clock(now.timeIntervalSince(way.began))
        if way.halted { return (ChatNow(symbol: "stop.circle", words: "Stopping"), time) }
        if let held = conversation.held {
            if case .chats = held.ahead { return (ChatNow(symbol: "hourglass", words: held.words), time) }
            return (ChatNow(symbol: "hourglass", words: held.words), nil)
        }
        if loads { return (said(.loading(left: nil), turn: nil, left: nil, elapsed: nil).now, time) }
        if let engine { return (ChatNow(symbol: "power", words: "Starting " + engine), time) }
        // Claude Code takes messages before it has said that it runs.
        guard conversation.runningEngine == nil || !conversation.offerSaid else { return (ChatNow(symbol: "ellipsis", words: "Working"), time) }
        switch conversation.waitsFor {
        case .fetching: return (ChatNow(symbol: "arrow.down.circle", words: name + " is fetching its plugins"), time)
        case .shell: return (ChatNow(symbol: "terminal", words: "Waiting for your shell’s startup files"), time)
        case nil: return (starting(name, for: now.timeIntervalSince(way.began)), time)
        }
    }
    /// "Starting Mistral Vibe", and after a while that it takes longer than usual.
    static func starting(_ name: String, for time: TimeInterval) -> ChatNow {
        ChatNow(symbol: "ellipsis", words: "Starting " + name + (time >= ChatWay.patience ? " takes longer than usual" : ""))
    }
    /// The same for the line's tooltip: what a word or two there leave out.
    static func why(_ conversation: ChatSessionController) -> String {
        let name = Harness.named(conversation.harness).name
        if conversation.held != nil { return "Chats on one engine take turns. The message goes by itself once it is this chat’s." }
        if let words = conversation.waitWords { return words }
        return conversation.runningEngine == nil ? "The message goes as soon as \(name) runs." : ""
    }
}

/// What a start is known to wait for.
enum ChatStartWait: Equatable, Sendable { case fetching, shell }

extension ChatSessionController {
    var waitsFor: ChatStartWait? {
        guard phase == .starting, let notice else { return nil }
        return notice == Self.shellSlow ? .shell : notice == fetchSaid ? .fetching : nil
    }
    /// The line over the composer that says so, where the one under the message says it already.
    var waitWords: String? { onItsWay && waitsFor != nil ? notice : nil }
}

/// The ways on that belong to a message with no answer: into the field again, or once more as it is.
struct ChatAgainButtons: View {
    var leads = true
    let change: () -> Void
    let again: () -> Void

    var body: some View {
        Button("Edit", action: change).help("Puts the message back into the field, to change it")
        let button = Button("Try Again", action: again).help("Sends this message once more")
        if leads { button.buttonStyle(.borderedProminent) } else { button }
    }
}
