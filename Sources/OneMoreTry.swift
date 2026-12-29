import Foundation

// One more try: a chat that works on its own (Go On Without Me, Run Later) and goes in circles, ends with a tool call that it
// wrote as text, or has its reply cut at the limit, is told so once and goes on. Only when the same happens again does it end.
//
// By day nobody is told anything: the person is there, and has Ask Why and the notes in the conversation. These rules hold:
//  - Once for each cause in a night or a task, and twice in all.
//  - Never while the chat asks something. It is no answer and no permission, and every limit holds as it is.
//  - What goes is the app's own line, one of a few that never change, and the chat says that it is the app's.
//  - A message of the person's that waits goes in its place, and counts as the try.

/// What such a chat is told once.
enum AloneSlip: String, CaseIterable, Sendable, Codable {
    /// It goes in circles (`StuckFinding.ends`).
    case circles
    /// Its turn ended well, and the last tool call stands in the reply as text: nothing of it ran (`ChatCheck.unrun`).
    case unrun
    /// Its reply was cut off at the longest the model may write.
    case cut

    /// What a turn that ended came to grief with. Nil: with nothing that a word helps against.
    static func of(_ rest: LaterSight.Rest) -> AloneSlip? {
        switch rest.stop {
        case .maxTokens: .cut
        case .endTurn: rest.unrun && AwayRule.unrun.holds ? .unrun : nil
        case .cancelled, .error, .refusal: nil
        }
    }

    // MARK: To the model

    /// What was seen, and what to do. A model has the step itself before it, so its name says nothing more.
    private static let ask = " Try another way. If there is none, stop and say what is missing."
    static let unrunLine = "Your last message had a tool call in it as text, so nothing ran. Call the tool itself. If nothing is left to do, say so."
    static let cutLine = "Your last reply was cut off, as it was longer than a reply may be. Go on from there in shorter steps, or say what is missing."
    /// Nil for what no task ends for: one long reply, and waiting for something.
    static func line(_ finding: StuckFinding) -> String? {
        let seen: String? = switch finding.kind {
        case .failing: "The same \(finding.command == nil ? "step" : "command") failed three times or more with the same error."
        case .editing: "Your edits to the same file failed three times or more."
        case .clicking: finding.key ? "You pressed the same key in the browser five times or more, and nothing changed." : "You clicked the same place in the browser five times or more, and nothing changed."
        case .repeating: "You ran the same step five times or more with the same input."
        case .looking, .writing: nil
        }
        return seen.map { $0 + ask }
    }
    /// Every line there is, by what it is about. Nothing else is taken for one.
    static let lines: [String: AloneSlip] = {
        var all = [unrunLine: AloneSlip.unrun, cutLine: .cut]
        for kind in [StuckFinding.Kind.failing, .editing, .clicking, .repeating] {
            for (command, key) in [(nil, false), ("x", false), (nil, true)] as [(String?, Bool)] {
                if let line = line(StuckFinding(kind: kind, count: 5, name: "", command: command, key: key, subject: "")) { all[line] = .circles }
            }
        }
        return all
    }()
    /// The message as it goes: the line, and that nobody can answer.
    static func told(_ line: String) -> String { line + "\n\n" + LaterTask.alone }
    /// What a message tells, where it is one of these.
    static func of(_ text: String) -> AloneSlip? { lines[String(text.prefix { !$0.isNewline })] }
    /// Under it in the conversation, and in the composer for as long as it `waits` there.
    func caption(waits: Bool = false) -> String {
        let what = switch self { case .circles: "it goes in circles"; case .unrun: "its tool call didn’t run"; case .cut: "its reply was cut off" }
        return "\(appName) \(waits ? "tells" : "told") it that \(what)"
    }

    /// Why it ended, the second time: "Stopped: its last tool call was written as text, so it didn't run".
    static let unrunEnd = "its last tool call was written as text, so it didn’t run"
}

/// One try, as the chat's line and the list say it in the morning.
struct AloneTold: Equatable, Sendable, Codable {
    var slip: AloneSlip
    var at: Date
    /// A message of the person's that waited went in place of the app's.
    var yours = false

    /// "Went in circles at 01:12, was told once, went on".
    func words(_ clock: LaterClock = LaterClock()) -> String {
        let what = switch slip { case .circles: "Went in circles"; case .unrun: "Wrote a tool call as text"; case .cut: "Had its reply cut off" }
        return what + " at \(clock.time(at)), " + (yours ? "read your message" : "was told once") + ", went on"
    }
}

/// Which tries a night or a task has had. A plain value, which its watch keeps.
struct AloneTries: Equatable, Sendable {
    static let most = 2
    /// What the model has been told. What didn't get to it isn't said to have.
    private(set) var told: [AloneTold] = []
    private var used: Set<AloneSlip> = []
    /// The one whose message is on its way, and that the last look saw it nowhere.
    private var waits: AloneTold?, missed = false

    /// Whether it may still be told of this.
    func open(_ slip: AloneSlip) -> Bool { AwayRule.oneMore.holds && used.count < Self.most && !used.contains(slip) }
    /// Takes the try, where there is one. `yours`: a message of the person's goes in its place.
    mutating func takes(_ slip: AloneSlip, yours: Bool = false, at date: Date) -> Bool {
        guard open(slip) else { return false }
        used.insert(slip)
        (waits, missed) = (AloneTold(slip: slip, at: date, yours: yours), false)
        return true
    }
    /// Its message didn't go. There is no other try.
    mutating func unsent() { waits = nil }
    /// What became of the message, as the chat has it now.
    mutating func look(_ sight: LaterSight, at date: Date) {
        // The queue goes by itself as a turn ends well: the person's message went before the app could say anything.
        if sight.followed, open(.unrun) {
            used.insert(.unrun)
            told.append(AloneTold(slip: .unrun, at: date, yours: true))
        }
        guard let one = waits, !sight.telling else { return }
        if one.yours || sight.told.contains(one.slip) { told.append(one) } else {
            // Its turn ended before the model read it, and with that the circle: the chat hasn't been told, and may be. Twice, as it may be
            // on its way from the composer into the conversation.
            guard missed else { missed = true; return }
            used.remove(one.slip)
        }
        waits = nil
    }
}

extension ChatCheck {
    /// Whether a turn's last words are a tool call as text, after which no call came: a call in them was never made.
    static func unrun(_ turn: ChatTurn) -> Bool { lastWords(turn).map(toolAsText) ?? false }
    /// The turn's last words. Nil where a call came after them.
    static func lastWords(_ turn: ChatTurn) -> String? {
        let last = turn.items.last { item in
            guard item.parent == nil else { return false }
            switch item.content { case .assistant, .tool: return true; default: return false }
        }
        guard case .assistant(let text)? = last?.content else { return nil }
        return text.text
    }
}

extension LaterSight {
    /// What became of the app's word, in a chat whose night or task began with the turn at `first`.
    @MainActor mutating func look(_ conversation: ChatSessionController, from first: Int) {
        telling = conversation.queued.contains { $0.tells || $0.afresh } || conversation.underway.map { AloneSlip.of($0.text) != nil } ?? false
        let turns = Array(conversation.turns.dropFirst(first))
        for turn in turns { for item in turn.items where item.parent == nil { if case .user(let message) = item.content, let slip = AloneSlip.of(message.text) { told.insert(slip) } } }
        followed = zip(turns, turns.dropFirst()).contains { one, next in
            guard one.stop == .endTurn, let prompt = conversation.prompt(of: next.id), !CheckMessage.isOne(prompt.text), !AwayWords.isOne(prompt.text) else { return false }
            return ChatCheck.unrun(one)
        }
    }
}

extension ChatSessionController {
    /// Has the app's line go to the model of a chat that is on its own: after the step under way while a turn runs, so that nothing of it
    /// is cut off, and else as the next message. A message of the person's that waits goes in its place. False: it did not go.
    func tellAlone(_ line: String) async -> Bool {
        guard transcript.openTurn != nil else {
            if queued.contains(where: { !$0.kept && !$0.own }) {
                if self.line?.enter(self) ?? true { goOn() }
                return true
            }
            do { try await send(AloneSlip.told(line)) } catch { return false }
            return true
        }
        if let place = queued.firstIndex(where: { $0.next }) { queued[place].afresh = true } else {
            var word = ChatQueuedMessage(text: AloneSlip.told(line))
            // Nobody is there to change it: it goes at once.
            (word.when, word.written, word.afresh) = (.step, ContinuousClock.now - Self.graceful, true)
            queued.append(word)
            arrange()
            give()
        }
        return true
    }
    /// The chat is no longer on its own, and what the model hasn't read of the app's goes. The person says what comes next.
    func untell() {
        for word in queued where word.tells { Task { await takeOut(word.id) } }
    }
}
