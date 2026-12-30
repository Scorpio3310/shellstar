import Foundation

// A message written while a turn runs. The model reads it after the step under way and goes on with its task, or it goes once
// the turn has ended, as the person says on it (`ChatWhen`). How it gets into the turn is each engine's (`ChatEngine.add`).

/// When a message that waits is read.
enum ChatWhen: Equatable, Sendable {
    /// After the step under way, before the model's next request.
    case step
    /// As a message of its own, once the turn has ended.
    case end
}

/// What became of a message for the turn that runs (`ChatEngine.add`).
enum ChatAdded: Equatable, Sendable {
    /// It didn't go in: no turn runs, or the harness takes none now. The caller keeps it for the turn's end.
    case refused
    /// It is in the chat already.
    case went
    /// It waits for the end of the step. Once the model has read it, it comes into the chat under this id (`ChatEvent.user`).
    /// A turn that ends before that gives it back, unless it `stays`: the harness then begins the next turn with it.
    case waits(id: String, stays: Bool = false)
}

/// How a harness takes a message while a turn runs.
enum ChatTakes: Equatable, Sendable {
    /// Not at all, as far as it was tried.
    case none
    /// The harness has it from the moment it is given, and it can't be changed any more.
    case given
    /// It can be taken back until the model reads it.
    case kept
}

/// The line the app puts after such a message, for the model. It stands in the conversation as it was sent, and the bubble says
/// what it is (`ChatUndo.parted`).
///
/// Qwen3 4B, on a chain of seven commands with a message during the third (28 December 2026): without a line "How far are you?"
/// ended its task in four of five tries and a question about a file in five of five; with this one it went on in all of them, and
/// "Stop here" still stopped it. Words that ask it to answer first got an answer each time and lost the task in one of three.
/// Not tried with a larger model: this is the place to change it. A line that was sent once stays in `known`, so that
/// conversations that have it still read as they do.
enum ChatMidway {
    static let line = "(Sent while you were working. Unless it says otherwise, go on with your task afterwards.)"
    /// The same after a step that was stopped for the message: by the person, or by the cancel that made room for it, where the model had begun
    /// its next step by then (`AcpEngine.passed`). The same model often lost its task or the message then, whatever the
    /// line said. With this one, three tries each, it went on after "How far are you?" and after "At the end also …", which it then
    /// left out; a question about a file ended its task; and it obeyed "Stop here" and "Not that one" every time. A line that only told it to
    /// run the step again and go on kept the task, and was obeyed over the person's "Stop here".
    static let stopped = "(I stopped your last step for this. Do what it says. If your task still stands, run that step again and go on with it.)"
    private static let known = [line, stopped]

    static func told(_ text: String, stopping: Bool = false) -> String {
        [text, stopping ? stopped : line].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    /// A message for the turn, with the line that a step was stopped for it in place of the other.
    static func stopping(_ text: String) -> String { text.hasSuffix(line) ? text.dropLast(line.count) + stopped : text }
    static func tells(_ line: Substring) -> Bool { known.contains { $0 == line } || AwayWords.tells(line) }
    /// Whether a message was read within a turn: it ends with the line, but for its files. `orStopped`: one that a step was stopped for is
    /// too, where only the step was.
    static func isOne(_ text: String, orStopped: Bool = false) -> Bool {
        (read(text).last?.line ?? text.split(separator: "\n").last).map { $0 == line || orStopped && $0 == stopped } ?? false
    }
    /// The messages that went in together after one step: a harness may keep them as one, under one another. Only the app's own line parts
    /// them, and only where each of them has it: else it is one message, whatever stands in it.
    static func apart(_ text: String) -> [String] {
        let all = read(text)
        return all.count > 1 ? all.map(\.text) : [text]
    }
    /// Each message with its line, as `told` puts it: by itself, after an empty one. None where words are left that have no line.
    private static func read(_ text: String) -> [(text: String, line: Substring)] {
        guard known.contains(where: text.contains) else { return [] }
        let lines = text.components(separatedBy: "\n")
        var all: [(text: String, line: Substring)] = [], from = 0, at = 0
        while at < lines.count {
            defer { at += 1 }
            guard known.contains(lines[at]), at == from || lines[at - 1].isEmpty else { continue }
            let line = lines[at][...]
            // Its pictures and files, which went behind its words (`ChatUserMessage.parts`).
            while at + 1 < lines.count, lines[at + 1].hasPrefix("[Image: /"), lines[at + 1].hasSuffix("]") { at += 1 }
            at = ChatFileWords.end(of: lines, after: at)
            all.append((lines[from ... at].joined(separator: "\n"), line))
            while at + 1 < lines.count, lines[at + 1].isEmpty { at += 1 }
            from = at + 1
        }
        return from == lines.count ? all : []
    }
    /// The person's words of a message that didn't go after all.
    static func plain(_ text: String) -> String { isOne(text, orStopped: true) ? ChatUndo.parted(text).whole : text }
    /// A message as the person wrote it, that Hermes Agent keeps between two lines of its own.
    static func bare(_ text: String) -> String {
        let end = "\n[/OUT-OF-BAND USER MESSAGE]"
        guard text.hasPrefix("[OUT-OF-BAND USER MESSAGE"), text.hasSuffix(end), let first = text.firstIndex(of: "\n"), text.distance(from: first, to: text.endIndex) > end.count else { return text }
        return String(text[text.index(after: first)...].dropLast(end.count))
    }
    /// How often words that waited stand in a message of the person's as the records have it: they are the message, or a part of one that
    /// several went in as.
    static func times(_ words: String, in said: String) -> Int {
        let words = ChatLineNote.asked(in: plain(words)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return 0 }
        var parts = [""]
        for line in bare(said).split(separator: "\n", omittingEmptySubsequences: false) { if tells(line) { parts.append("") } else { parts[parts.count - 1] += line + "\n" } }
        return parts.count { ("\n\n" + ChatLineNote.asked(in: $0).trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n").contains("\n\n" + words + "\n\n") }
    }
    static func times(_ words: String, in turns: ArraySlice<ChatTurn>) -> Int {
        turns.reduce(0) { all, turn in all + turn.items.reduce(0) { if $1.parent == nil, case .user(let message) = $1.content { $0 + times(words, in: message.text) } else { $0 } } }
    }
    /// What the bubble says of it. `read`: the model went on after it (`ChatSessionController.wentOn`).
    static func caption(_ line: Substring, read: Bool = true) -> String { AwayWords.caption(line) ?? (line == stopped ? "Its step was stopped for this" : read ? "Read while it worked" : "Sent while it worked") }
}

/// What Stop This Step and Send ends, and since when that has run: "Ends npm test, which has run for 4 min".
struct ChatStopping: Equatable, Sendable {
    var ends: String
    var began: Date?
    func words(at now: Date) -> String {
        let ran = began.map { now.timeIntervalSince($0) } ?? 0
        return ends + (ran < 60 ? "" : ", which has run for \(Int(ran) / 60) min")
    }
}

/// What the row of a message that waits says of when it is read, and what can be chosen instead.
struct ChatQueuedTime: Equatable, Sendable {
    /// The harness's name.
    var name: String
    var words: String
    var when: ChatWhen
    /// Either time can be chosen.
    var steps = false
    /// What Stop This Step and Send ends. Nil where that isn't offered.
    var stop: ChatStopping?
    /// What it does as the answer to a card that waits: "Deny with This".
    var answers: String?
    /// The harness has it and doesn't give it back.
    var fixed = false
    /// The person pressed Stop: it goes nowhere by itself.
    var stopped = false
    var choices: Bool { !fixed && (steps || stop != nil || answers != nil) }

    var help: String {
        stopped ? "You stopped \(name): it waits here for you to send it" : fixed ? "\(name) has it already, and it can’t be changed any more" : when == .step ? "\(name) reads it before its next step, and goes on with its task" : "It is sent once \(name) has finished"
    }
}

extension ChatSessionController {
    /// What a message that waits says of itself while a turn runs. Nil when none does: the line over it says what it waits for.
    func time(of message: ChatQueuedMessage, short: Bool = false) -> ChatQueuedTime? {
        // While the first message is on its way, the others wait for its turn's end already.
        guard held == nil || onItsWay, !message.kept, onItsWay && transcript.openTurn == nil || runningEngine != nil && (message.stays || ChatComposerAction.of(status, draft: "") == .stop) else { return nil }
        let name = Harness.named(harness).name, isCommand = command(in: message) != nil
        var time = ChatQueuedTime(name: name, words: "", when: isCommand ? .end : message.when)
        time.words = time.when == .step ? short ? "After this step" : "Read after this step"
            : short ? "When it finishes" : (isCommand ? "Runs" : "Sent") + " when \(name) finishes"
        time.fixed = message.given != nil && capabilities.adding == .given
        if halted != nil, jumping == nil, !time.fixed { (time.words, time.stopped) = ("Not sent after Stop", true) }
        time.steps = adds && !isCommand
        // While a card waits the message can answer it, and stopping is the card's.
        if transcript.pendingApproval != nil || transcript.pendingQuestion != nil {
            if !isCommand, answering != nil || questioned != nil {
                time.answers = ChatComposerSend.of(status, draft: message.text, attachments: message.attachments.count, card: answering?.approval, question: questioned != nil)?.word
            }
        } else if stopsStep, !isCommand { time.stop = Self.stopping(transcript.openTurn, folder: folder, began: { meter.clock.began[$0] }) }
        return time
    }
    /// What Stop This Step and Send ends now.
    static func stopping(_ turn: ChatTurn?, folder: String, began: (String) -> Date?) -> ChatStopping {
        guard let step = ChatNow.of(turn, folder: folder) else { return ChatStopping(ends: "Cuts the reply off here") }
        guard step.command != nil, !step.code.isEmpty else { return ChatStopping(ends: "Ends what it does now") }
        return ChatStopping(ends: "Ends " + (step.code.count > 40 ? step.code.prefix(39) + "…" : step.code[...]), began: step.call.flatMap(began))
    }

    /// Whether the model went on after the message `id`. One that stands last in a turn the person stopped may be read only with the next.
    func wentOn(after id: String) -> Bool {
        guard let turn = turns.last(where: { $0.items.contains { $0.id == id } }), turn.stop == .cancelled, let at = turn.items.firstIndex(where: { $0.id == id }) else { return true }
        return turn.items[(at + 1)...].contains { item in
            guard item.parent == nil else { return false }
            return switch item.content { case .assistant, .thinking, .tool: true; default: false }
        }
    }

    /// How long a message can still be changed that the harness keeps itself from the moment it has it.
    static var graceful = Duration.seconds(3)
    /// How long a harness has to begin the next turn with one that it had as the last one ended.
    static var patient = Duration.seconds(10)

    /// Whether a message written now can be read after the step under way: a turn runs that isn't being stopped, and the harness takes one in it.
    var adds: Bool {
        halted == nil && !cutting && runningEngine != nil && held == nil && capabilities.adding != .none && ChatComposerAction.of(status, draft: "") == .stop
    }
    /// Whether the step under way can be stopped for a message and nothing else: by the engine, or, where the whole turn stops
    /// for it, while no agent works beside it that would be stopped too.
    var stopsStep: Bool {
        halted == nil && ChatComposerAction.of(status, draft: "") == .stop && (capabilities.stopsStep || transcript.crew == nil && !agents.all.contains(where: \.live))
    }

    // MARK: Giving them to the turn

    /// Gives the turn that runs the messages that are to be read after its step, one after another in their order.
    func give() {
        guard giving == nil, next != nil else { return }
        giving = Task { [weak self] in
            while let message = self?.next {
                if self?.capabilities.adding == .given, case let left = Self.graceful - (ContinuousClock.now - message.written), left > .zero || self?.choosing == message.id && left > .seconds(-15) {
                    // It may be changed, or taken out, or the turn may end meanwhile. A pointer that only rests there doesn't hold it for good.
                    try? await Task.sleep(for: max(.milliseconds(50), min(left, .milliseconds(250))))
                    continue
                }
                await self?.give(message)
            }
            self?.giving = nil
        }
    }
    private var next: ChatQueuedMessage? { adds && !leaving ? queued.first { $0.when == .step && $0.given == nil } : nil }

    private func change(_ id: UUID, _ change: (inout ChatQueuedMessage) -> Void) {
        guard let place = queued.firstIndex(where: { $0.id == id }) else { return }
        change(&queued[place])
    }

    /// One that didn't go into the turn waits for its end, among the others in the order they were written.
    private func ends(_ id: UUID) {
        guard let place = queued.firstIndex(where: { $0.id == id }) else { return }
        var one = queued.remove(at: place)
        // The app's line about a turn that is over helps nobody.
        if one.tells, transcript.openTurn == nil { return }
        (one.given, one.when) = (nil, .end)
        queued.insert(one, at: queued.firstIndex { $0.when == .end && $0.at > one.at } ?? queued.count)
    }
    /// Gives one to the engine. What the harness doesn't take waits for the turn's end, and its row says so.
    private func give(_ message: ChatQueuedMessage, stopping: Bool = false) async {
        guard let engine = runningEngine else { return }
        change(message.id) { $0.given = "" }
        var became = ChatAdded.refused
        do {
            let one = await outgoing(message.text, message.attachments), files = Self.seen(await filled(try await brought(one.files)), by: sight)
            // Claude Code says of such a message itself what it is.
            let words = harness == "claude" ? one.text : ChatMidway.told(one.text, stopping: stopping)
            if transcript.openTurn != nil { became = try await engine.add(ChatUserMessage(text: words, attachments: files), stopping: stopping) }
        } catch { note(chatWords(error)) }
        switch became {
        case .refused: ends(message.id)
        case .went: reached(message.id)
        case .waits(let id, let stays):
            // The model may have it already.
            if transcript.item(id) != nil {
                change(message.id) { $0.given = id }
                reached(message.id)
            } else if transcript.openTurn == nil, !stays {
                // The turn ended before the harness had said that it takes it.
                ends(message.id)
            } else { change(message.id) { ($0.given, $0.stays) = (id, stays) } }
        }
        if transcript.openTurn == nil, phase == .running { afterTurn() }
    }
    /// The engine has said a message of the person's: one that waited is with the model now.
    func read(_ id: String) {
        guard let message = queued.first(where: { $0.given == id || $0.had == id }) else { return }
        reached(message.id)
    }
    private func reached(_ id: UUID) {
        guard let place = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: place)
        if let given = message.given, !given.isEmpty { readNow[given] = message }
        if message.afresh { heard(.afresh) }
        wrote(message.text)
    }
    /// It didn't get to the model after all: it waits again, for its next try, or, `kept`, for the person's Send.
    func unsaid(_ id: String, kept: Bool, why: String? = nil) {
        let place = queued.firstIndex { $0.given == id }
        guard var message = place.map({ queued.remove(at: $0) }) ?? readNow.removeValue(forKey: id) else { return }
        // The app's line isn't the person's to send.
        if message.tells, kept { return }
        (message.given, message.when, message.kept, message.why) = (kept ? nil : id, kept ? .end : .step, kept, kept ? why : nil)
        queued.insert(message, at: place ?? 0)
    }

    /// The turn is over: what was given and not read is the app's again, unless the harness begins the next turn with it.
    func givenBack(_ stop: ChatTurn.Stop) {
        readNow = [:]
        for place in queued.indices where queued[place].given != nil && queued[place].given != "" && (stop == .cancelled || !queued[place].stays) {
            (queued[place].given, queued[place].stays, queued[place].when) = (nil, false, .end)
        }
        // The app's line is about the turn that is over.
        queued.removeAll { $0.tells && $0.given == nil }
        // One that was never given is as any other for the turn's end now.
        for id in queued.filter({ $0.when == .step && $0.given == nil }).map(\.id) { ends(id) }
        guard queued.contains(where: \.stays) else { return }
        // It has gone by, or the harness doesn't begin with it after all. One that the harness doesn't give back it may have begun with, as
        // behind a slow hook: that one isn't given twice, and waits for the person.
        Task { [weak self] in
            try? await Task.sleep(for: Self.patient)
            guard let self, self.transcript.openTurn == nil, let engine = self.runningEngine else { return }
            for message in self.queued where message.stays {
                guard let id = message.given else { continue }
                let back = await engine.takeBack(id)
                guard self.transcript.openTurn == nil else { return }
                self.change(message.id) {
                    ($0.given, $0.stays, $0.when) = (nil, false, .end)
                    if !back { ($0.kept, $0.doubted, $0.had) = (true, true, id) }
                }
            }
            self.afterTurn()
        }
    }
    /// What waits goes on once nothing is on its way into a turn any more. After the person's Stop it waits for them.
    private func afterTurn() {
        if wasStopped, transcript.openTurn == nil { for place in queued.indices where queued[place].given == nil { queued[place].kept = true } }
        guard transcript.openTurn == nil, !queued.isEmpty, !queued.allSatisfy(\.kept), !queued.contains(where: { $0.given != nil }) else { return }
        if line?.enter(self) == false { return }
        goOn()
    }

    // MARK: What the person does with one

    /// Takes a message back from the engine, to change it. False once the model has it, or the harness keeps it.
    func recall(_ id: UUID) async -> Bool {
        while queued.first(where: { $0.id == id })?.given == "" { try? await Task.sleep(for: .milliseconds(10)) }
        guard let message = queued.first(where: { $0.id == id }) else { return false }
        guard let given = message.given else { return true }
        guard capabilities.adding == .kept, let engine = runningEngine, await engine.takeBack(given) else { return false }
        change(id) { ($0.given, $0.stays) = (nil, false) }
        return queued.contains { $0.id == id }
    }
    func takeToField(_ id: UUID) async { if await recall(id) { editQueued(id) } }
    func takeOut(_ id: UUID) async { if await recall(id) { unqueue(id) } }

    /// The other time for one that waits.
    func setWhen(_ id: UUID, _ when: ChatWhen) async {
        guard queued.first(where: { $0.id == id })?.when != when, await recall(id) else { return }
        change(id) { ($0.when, $0.written) = (when, .now) }
        if when == .step, let at = queued.firstIndex(where: { $0.id == id }) { await place(id, at: at) } else { arrange() }
    }
    /// The composer shows what waits in the order in which it is read: what goes into the turn that runs, then what waits for its end.
    func arrange() {
        let now = queued.filter { $0.when == .step } + queued.filter { $0.when == .end }
        if now.map(\.id) != queued.map(\.id) { queued = now }
    }
    /// Another place among those that wait. The ones the engine has go in again after it, in their order. Behind one that the harness
    /// keeps, which is read before it.
    func place(_ id: UUID, at place: Int) async {
        var kept: UUID?
        for one in queued.filter({ $0.given != nil }).map(\.id) where await !recall(one) && queued.contains(where: { $0.id == one }) { kept = one }
        guard queued.first(where: { $0.id == id })?.given == nil else { return give() }
        let last = kept.flatMap { kept in queued.filter { $0.id != id }.firstIndex { $0.id == kept } } ?? -1
        moveQueued(id, to: max(place, last + 1))
        arrange()
        give()
    }
    /// Stops the step under way for the message, which is read then. Where the engine can't stop that alone, the turn stops, and the
    /// message begins the next one.
    func stopStep(_ id: UUID) async throws {
        guard await recall(id), let message = queued.first(where: { $0.id == id }) else { return }
        sends += 1
        if capabilities.stopsStep, command(in: message) == nil, adds { return await give(message, stopping: true) }
        guard ChatComposerAction.of(status, draft: "") == .stop else { return try await sendNow(id) }
        queued.removeAll { $0.id == id }
        jumping = message
        jumping?.stopped = command(in: message) == nil
        await stop()
    }
}
