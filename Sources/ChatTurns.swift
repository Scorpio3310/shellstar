import Foundation

// Chats on one engine take turns. A Mac has one GPU: it answers one chat well and three badly. So a message of the Chat
// view waits while another chat on the same engine is at work, in the queue over the composer, says for whom, and goes by
// itself. Who is at work is judged each time from how the chats are at that moment, never from a count kept beside them:
// a chat that ended, closed, or asks the person something holds nobody. Where the app can't be sure, the message goes:
// the worst that comes of it is two chats that are slow.

/// What a chat's message waits for, as the queue over its composer and its row in the sidebar say it.
struct ChatHeld: Equatable, Sendable {
    enum Ahead: Equatable, Sendable {
        /// Chats that go before it: the first one's name, and how many more there are.
        case chats(String, more: Int)
        /// The benchmark, and about how long it still takes, where that is known.
        case benchmark(about: String?)
    }
    var ahead: Ahead
    /// When it began to wait.
    var since: Date

    /// "Waiting for design-system". The row in the sidebar has no room for more.
    var line: String {
        switch ahead {
        case .chats(let name, 0): "Waiting for \(name)"
        case .chats(let name, let more): "Waiting for \(name) and \(more) more"
        case .benchmark: "Waiting for the benchmark"
        }
    }
    /// The same over the composer, with about how long the benchmark takes.
    var words: String {
        if case .benchmark(let about?) = ahead { return line + ", about " + about }
        return line
    }
    /// How long it has waited, beside the words: "1:12". Not for the benchmark, which says how long it still takes.
    func waited(at now: Date) -> String? {
        guard case .chats = ahead else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// A time still to come, in whole minutes and never none, and past an hour in steps of five: "25 min", "1 h 05 min".
    static func about(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds < 360_000 else { return "a long time" }
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        guard minutes > 60 else { return minutes == 60 ? "1 h" : "\(minutes) min" }
        let steps = Int((Double(minutes) / 5).rounded()) * 5
        return "\(steps / 60) h" + (steps % 60 == 0 ? "" : String(format: " %02d min", steps % 60))
    }
}

/// A chat that waits for its engine: when it came, and how often another that came later went before it.
struct ChatWaiter: Equatable, Sendable {
    let id: UUID
    /// Its place by when it came.
    let number: Int
    let since: Date
    var passed = 0
    /// A task of Run Later: every chat the person has goes before it, however long it has waited.
    var later = false

    /// How often others may go before it.
    static let patience = 2

    /// Who goes when: one that was passed over often enough first, then the chat the person looks at, then the one that
    /// has waited longest.
    static func order(_ waiters: [ChatWaiter], shown: UUID?) -> [ChatWaiter] {
        func rank(_ waiter: ChatWaiter) -> Int { waiter.later ? 3 : waiter.passed >= patience ? 0 : waiter.id == shown ? 1 : 2 }
        return waiters.sorted { (rank($0), $0.number) < (rank($1), $1.number) }
    }
}

/// A chat whose messages can wait for the engine.
@MainActor protocol ChatInLine: AnyObject {
    /// What its messages wait for. Nil while they don't.
    var held: ChatHeld? { get set }
    /// The engine is free for it: what waits goes now.
    func itsTurn()
}

/// The lines of the chats in the window, one for each engine on this Mac.
@MainActor
final class ChatTurns {
    /// A chat as the line sees it at this moment.
    struct Fact {
        enum State: Equatable {
            /// The model works for it, as far as the app knows.
            case working
            /// It asks the person: to allow something, or a question. The model is idle meanwhile.
            case asking
            case resting
        }
        let id: UUID
        /// Its project's name.
        let name: String
        let folder: String
        /// Nil for a chat that needs none, as an update of a harness.
        let engine: (any Engine)?
        var state = State.resting
        /// In its terminal, where the app learns of a turn's end late or not at all.
        var terminal = false
        /// When it last showed that it is at work.
        var sign = Date.distantPast
        /// What its conversation is called.
        var title: @MainActor () -> String? = { nil }
        /// A task of Run Later, which goes last.
        var later = false
    }
    /// What an engine says of itself: the requests it answers or holds, and how many it answers at once. Nil for what
    /// it does not say.
    struct Said: Equatable, Sendable {
        var active: Int?
        var places: Int?
    }
    struct Benchmark: Equatable, Sendable {
        /// The line of the engine it runs on.
        var line: String
        /// How many seconds it still takes, about.
        var left: TimeInterval?
    }

    /// The chats in the window, as they are now.
    var facts: @MainActor () -> [Fact] = { [] }
    /// The chat the person looks at.
    var shown: @MainActor () -> UUID? = { nil }
    /// Settings › Engine › Chats Take Turns, for an engine.
    var on: @MainActor (any Engine) -> Bool = { _ in true }
    /// The benchmark while it is at work. It goes first, and to its end.
    var benchmark: @MainActor () -> Benchmark? = { nil }
    /// Asks an engine what it does.
    var ask: @Sendable (any Engine) async -> Said = { _ in Said() }
    var now: @MainActor () -> Date = { Date() }

    /// How long a chat that was let go counts as at work before its turn shows: a command may begin none.
    var grace: TimeInterval = 10
    /// How long a chat in its terminal holds others after it last showed that it is at work.
    var patience: TimeInterval = 120
    /// How often an engine is asked while somebody waits for it. When it answers nobody in two looks, the line moves on.
    var pause: TimeInterval = 15
    /// How often the line is looked at while somebody waits, beside every change of a chat.
    var step = Duration.seconds(1)

    private struct Entry {
        var waiter: ChatWaiter
        weak var chat: (any ChatInLine)?
    }
    private var entries: [Entry] = []
    private var count = 0
    /// The chats that were let go, and when: they count until their turn is over, or none began.
    private var places: [UUID: Date] = [:]
    /// How many chats an engine answers at once, by its line. One for an engine that does not say.
    private var room: [String: Int] = [:]
    /// When each engine was asked last, and since when it answers nobody.
    private var asked: [String: Date] = [:]
    private var quiet: [String: Date] = [:]
    /// The engines found idle twice, whatever the chats say: the next in line goes.
    private var idle: Set<String> = []
    private var entering: UUID?
    private var ticking: Task<Void, Never>?
    private var following = false
    private var looking = false

    var waiting: [ChatWaiter] { entries.map(\.waiter) }

    // MARK: What a chat asks

    /// Whether the chat's message goes now. False: it waits, and `itsTurn` is called when it is its turn.
    func enter(_ id: UUID, _ chat: any ChatInLine) -> Bool {
        guard let fact = facts().first(where: { $0.id == id }), let engine = fact.engine, let line = line(engine) else { return true }
        if let since = places[id], now().timeIntervalSince(since) < grace { return true }
        if !entries.contains(where: { $0.waiter.id == id }) {
            count += 1
            entries.append(Entry(waiter: ChatWaiter(id: id, number: count, since: now(), later: fact.later), chat: chat))
        }
        entering = id
        look()
        entering = nil
        // How many it answers at once is known then before a second chat asks.
        if room[line] == nil, asked[line] == nil, engine.kind == .endpoint { question(engine, line) }
        return !entries.contains { $0.waiter.id == id }
    }
    /// Send Anyway: the chat goes now, whoever is at work.
    func pass(_ id: UUID) {
        let chat = entries.first { $0.waiter.id == id }?.chat
        entries.removeAll { $0.waiter.id == id }
        places[id] = now()
        chat?.held = nil
        soon()
    }
    /// The chat's turn is over, or did not begin.
    func leave(_ id: UUID) {
        places[id] = nil
        soon()
    }
    /// The chat has nothing left to send.
    func giveUp(_ id: UUID) {
        entries.removeAll { $0.waiter.id == id }
        soon()
    }
    /// Whether another of the app's chats, or the benchmark, is at work on the engine of this one, whether or not they take turns.
    func beside(_ id: UUID) -> Bool {
        let facts = facts()
        guard let line = facts.first(where: { $0.id == id })?.engine?.line else { return false }
        return benchmark()?.line == line || !holders(line, among: facts, except: id).isEmpty
    }
    /// The other chats that are at work on the engine of this line, as far as the app knows.
    func atWork(_ line: String, but id: UUID?) -> Set<UUID> { Set(holders(line, among: facts(), except: id).map(\.id)) }
    /// What a chat waited for is there, and its message goes now: it keeps its turn meanwhile.
    func keep(_ id: UUID) { places[id] = now() }
    /// Whether one of the app's chats is at work on the engine of this line.
    func working(_ line: String) -> Bool { !holders(line, among: facts(), except: nil).isEmpty }

    // MARK: Who goes

    private func line(_ engine: any Engine) -> String? { on(engine) ? engine.line : nil }

    /// The chats that hold the line now, but for `me`.
    private func holders(_ line: String, among facts: [Fact], except me: UUID?) -> [Fact] {
        let now = now()
        return facts.filter { fact in
            guard fact.id != me, let engine = fact.engine, engine.line == line, fact.state != .asking else { return false }
            if let since = places[fact.id], now.timeIntervalSince(since) < grace { return true }
            return fact.state == .working && (!fact.terminal || now.timeIntervalSince(fact.sign) < patience)
        }
    }

    /// Lets go whose turn it is, and tells the others for whom they wait.
    func look() {
        looking = false
        guard !entries.isEmpty else { return }
        let facts = facts(), shown = shown(), benchmark = benchmark()
        let here = Dictionary(facts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        entries.removeAll { here[$0.waiter.id] == nil || $0.chat == nil }
        places = places.filter { here[$0.key] != nil }
        var going: [any ChatInLine] = []
        func go(_ id: UUID) {
            guard let index = entries.firstIndex(where: { $0.waiter.id == id }) else { return }
            let entry = entries.remove(at: index)
            places[id] = now()
            if id != entering, let chat = entry.chat { going.append(chat) }
        }
        func waiters(_ line: String) -> [ChatWaiter] {
            entries.map(\.waiter).filter { here[$0.id]?.engine.flatMap(self.line) == line }
        }
        // An engine whose chats take no turns, or a model on another computer now: nothing to wait for.
        for entry in entries where here[entry.waiter.id]?.engine.flatMap(self.line) == nil { go(entry.waiter.id) }
        let lines = Set(entries.compactMap { here[$0.waiter.id]?.engine.flatMap(self.line) })
        for line in lines where benchmark?.line != line {
            while let next = ChatWaiter.order(waiters(line), shown: shown).first,
                  idle.contains(line) || holders(line, among: facts, except: next.id).count < max(room[line] ?? 1, 1) {
                idle.remove(line)
                quiet[line] = nil
                for index in entries.indices where entries[index].waiter.number < next.number
                    && here[entries[index].waiter.id]?.engine.flatMap(self.line) == line { entries[index].waiter.passed += 1 }
                go(next.id)
            }
        }
        for line in lines {
            let order = ChatWaiter.order(waiters(line), shown: shown)
            for (place, waiter) in order.enumerated() {
                guard let me = here[waiter.id], let chat = entries.first(where: { $0.waiter.id == waiter.id })?.chat else { continue }
                let held: ChatHeld
                if let benchmark, benchmark.line == line {
                    held = ChatHeld(ahead: .benchmark(about: benchmark.left.map(ChatHeld.about)), since: waiter.since)
                } else {
                    let before = holders(line, among: facts, except: waiter.id) + order.prefix(place).compactMap { here[$0.id] }
                    held = ChatHeld(ahead: .chats(before.first.map { name($0, for: me) } ?? "another chat", more: max(0, before.count - 1)),
                                    since: waiter.since)
                }
                if chat.held != held { chat.held = held }
            }
        }
        for line in Set(asked.keys).subtracting(lines) { asked[line] = nil; quiet[line] = nil; idle.remove(line) }
        for chat in going {
            chat.held = nil
            chat.itsTurn()
        }
        for entry in entries {
            guard let engine = here[entry.waiter.id]?.engine, let line = line(engine), benchmark?.line != line else { continue }
            if asked[line].map({ now().timeIntervalSince($0) >= pause }) ?? true { question(engine, line) }
        }
        follow()
    }
    /// A chat ahead, by its project's name. One in the same project goes by its own, as the project's would say nothing.
    private func name(_ fact: Fact, for me: Fact) -> String {
        guard fact.folder == me.folder else { return fact.name }
        return fact.title() ?? "another chat"
    }

    // MARK: Looking again

    /// Looks once more in a moment, after what is under way now.
    private func soon() {
        guard !entries.isEmpty, !looking else { return }
        looking = true
        Task { [weak self] in self?.look() }
    }
    /// While somebody waits: at every change of a chat, and every `step` for what no change says.
    private func follow() {
        guard !entries.isEmpty else { return }
        if !following {
            following = true
            withObservationTracking { _ = (facts(), shown(), benchmark()) } onChange: { [weak self] in
                Task { @MainActor in
                    self?.following = false
                    self?.look()
                }
            }
        }
        if ticking == nil {
            ticking = Task { [weak self, step] in
                while true {
                    try? await Task.sleep(for: step)
                    guard let self else { return }
                    guard !self.entries.isEmpty else { return self.ticking = nil }
                    self.look()
                }
            }
        }
    }
    private func question(_ engine: any Engine, _ line: String) {
        asked[line] = now()
        Task { [weak self, ask] in
            let said = await ask(engine)
            self?.heard(said, line)
        }
    }
    /// What an engine said of itself. One that answers nobody in two looks `pause` apart, while no chat on it showed a sign
    /// of work in between, is idle, whatever the chats say.
    func heard(_ said: Said, _ line: String) {
        if let places = said.places, places > 0 { room[line] = places }
        let now = now()
        if said.active == 0 {
            let sign = holders(line, among: facts(), except: nil).map(\.sign).max() ?? .distantPast
            if let since = quiet[line], sign <= since {
                if now.timeIntervalSince(since) >= pause * 0.9 { idle.insert(line) }
            } else {
                quiet[line] = now
            }
        } else {
            quiet[line] = nil
        }
        soon()
    }
}

/// A chat's place in its engine's line, as its conversation asks for it.
@MainActor struct ChatLinePlace {
    weak var turns: ChatTurns?
    let chat: UUID

    func enter(_ conversation: any ChatInLine) -> Bool { turns?.enter(chat, conversation) ?? true }
    func pass() { turns?.pass(chat) }
    func leave() { turns?.leave(chat) }
    func giveUp() { turns?.giveUp(chat) }
}

extension Engine {
    /// The line the engine's chats stand in. Nil for one on another computer, whose load the app knows nothing of. A custom
    /// endpoint's goes by its address alone: its key and the ways it answers may change while chats run on it.
    var line: String? {
        guard local else { return nil }
        if let endpoint = self as? EndpointEngine { return kind.rawValue + " " + endpoint.settings.url }
        return identity
    }
}

// MARK: The conversation's side

extension ChatSessionController: ChatInLine {
    /// Whether a message, or a command as the person would type it, goes to the harness now. If not, it stands in the
    /// queue, where it shows, can be changed and is kept with the chat, and goes from there. What goes into a turn that
    /// runs never waits.
    func mayGo(_ text: String, _ attachments: [ChatAttachment] = [], command: Bool = false) -> Bool {
        guard let line, transcript.openTurn == nil else { return true }
        // One that the conversation has already stays there, and its line says for whom it waits.
        let stands = underway != nil && way?.fresh == true ? way?.one : nil, message = stands ?? ChatQueuedMessage(text: text, attachments: attachments)
        if held != nil {
            queued.append(message)
        } else if line.enter(self) {
            return true
        } else {
            queued.insert(message, at: 0)
        }
        // Its row in the sidebar is called by what it was asked, while it waits too.
        if !command, transcript.title == nil { heard(.prompted(ChatLineNote.asked(text, attachments))) }
        return false
    }

    func itsTurn() {
        guard !queued.isEmpty else { line?.leave(); return }
        goOn()
    }

    /// Send Anyway: what waits goes now, beside whoever is at work.
    func sendAnyway() {
        guard held != nil else { return }
        line?.pass()
        held = nil
        sends += 1
        passes += 1
        goOn()
    }

    /// Nothing waits any more: the last message was taken back, or given back to the composer.
    func waitsNoMore() {
        guard held != nil else { return }
        held = nil
        meter.gaveUp()
        line?.giveUp()
    }

    /// Messages that were kept wait in the queue, after a quit or a move to the terminal and back, and nothing is to send
    /// them: the queue says so, with Send beside it.
    var resting: Bool {
        guard held == nil, transcript.openTurn == nil, !opening, phase != .starting else { return false }
        return queued.contains(where: \.kept)
    }
    /// Send over the queue: what was kept goes, all of it, in its order. With another message (`all` false) goes what surely wasn't sent
    /// yet; one that the model may have waits on for a Send of its own.
    func sendResting(all: Bool = true) {
        guard resting else { return }
        // The one under a card goes first, and its card has gone with that.
        revive()
        release(all: all)
        sends += 1
        guard line?.enter(self) ?? true else { return }
        goOn()
    }

    func release(all: Bool) {
        for index in queued.indices where all || !queued[index].unsure { queued[index].kept = false }
    }

    /// Lets what waits go, wherever that is decided: at a turn's end, at the chat's turn on its engine, with Send, Send Anyway and Try Again.
    func goOn() {
        booked = true
        Task {
            booked = false
            do { try await proceed() } catch {
                // Why they did not go, where the composer has them back: another program has the conversation open, or a file is none to send.
                guard way?.failed == nil else { return }
                if case ChatEngineError.refused(let why) = error { note(why) } else if error is LooseFiles.Refusal { note(chatWords(error)) }
            }
        }
    }
    /// The next turn is somebody's already: of a message or a command on its way to the harness, or that waits for its program to start. Another
    /// one waits behind it for the turn's end, whoever sends it. Two at once are two prompts to the harness, and most lose one of them.
    var nextTaken: Bool { transcript.openTurn == nil && (onItsWay || proceeds || booked || aside) }
    /// The one road on which what waits goes to the harness, for one at a time. The message that stands in the conversation goes alone, and the
    /// others at the end of its turn. Without one, all that waited as this was asked goes as one message, as the terminals send their queues; a
    /// command goes alone. What is kept waits on. Each stays in the queue, where it can still be taken out, until the program has been seen to run.
    /// What does not go is given back to the composer. `person`: they press Return, and are there to take it out of it. `command`: theirs, whose
    /// words are put back by whoever sent it, once (`ChatComposer.act`, `sendNow`).
    func proceed(person: Bool = false, command own: UUID? = nil) async throws {
        guard !proceeds, !aside, underway == nil else { return }
        proceeds = true
        let chosen = Set(queued.filter { !$0.kept }.map(\.id))
        var waiting: [ChatQueuedMessage] = []
        do {
            _ = try await ready()
            proceeds = false
            // Another turn began meanwhile: its end sends the rest.
            guard transcript.openTurn == nil, underway == nil else { return }
            let all = queued.filter { !$0.kept }, first = all.filter { onItsWay && $0.id == way?.one.id }, those = all.filter { chosen.contains($0.id) }
            let due = !first.isEmpty ? first : those.isEmpty ? all : those
            guard !due.isEmpty else { line?.leave(); return }
            let command = command(in: due[0])
            waiting = command != nil || due[0].slash ? [due[0]] : Array(due.prefix { self.command(in: $0) == nil && !$0.slash })
            let one = waiting.count == 1 ? waiting[0] : ChatQueuedMessage(text: waiting.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n"), attachments: waiting.flatMap(\.attachments))
            leaves(waiting, as: one)
            if way?.fresh == true { opening = true }
            if let command {
                meter.gaveUp()
                try await carryOut(command.command, arguments: command.arguments, mine: true)
                if !queued.allSatisfy(\.kept) { afterCommand() }
            } else {
                try await deliver(one.text, attachments: one.attachments)
            }
        } catch {
            (proceeds, opening) = (false, false)
            line?.leave()
            meter.gaveUp()
            // The one that stands in the conversation stays there, with a card that says why.
            if way?.failed != nil || (person || mayStart == nil) && stumbled(over: error) { throw error }
            queued = (waiting + queued).filter { $0.id != own }
            // Nobody is there to take them out of the composer: they stay where they are.
            if mayStart != nil, !person { keepQueue() } else { unqueue() }
            throw error
        }
    }
    /// The harness's command a queued message is, as the composer would take it.
    func command(in message: ChatQueuedMessage) -> (command: ChatCommand, arguments: String)? {
        guard message.attachments.isEmpty, let typed = ChatSlashMenu.split(message.text),
              let command = message.command ?? commands.first(where: { $0.named(typed.name) }) else { return nil }
        switch command.kind {
        case .engine, .prompt, .skill: return (command, typed.arguments)
        case .app, .terminal, .kept: return nil
        }
    }
    /// The rest goes at the end of the command's turn. One that begins none, as Pi's compaction, has no end to wait for.
    func afterCommand() {
        Task {
            try? await Task.sleep(for: commandLull)
            guard !queued.allSatisfy(\.kept), held == nil, !busy, !nextTaken else { return }
            line?.leave()
            if line?.enter(self) ?? true { goOn() }
        }
    }
}
