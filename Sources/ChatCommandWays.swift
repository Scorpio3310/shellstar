import AppKit

// What a command does in a chat that is at work. What the app or a request to the harness answers happens at once, also in
// the middle of a turn, and a line in the conversation says so. What the harness does itself waits in the queue for the end of
// the turn: Claude Code holds each of its commands back until then by itself and says nothing of it, and the others take none.

extension ChatSessionController {
    /// The harness takes a command only once the turn has ended. While nothing of a turn but its agents in the background is at
    /// work, it takes one at once.
    var commandsWait: Bool {
        // Also behind the one that has the next turn, or that a card asks about.
        held != nil || nextTaken || way?.failed != nil || ChatComposerAction.of(status, draft: "") == .stop && transcript.crew?.awaited != false
    }
    /// Whether Return on the command queues it.
    func waits(_ command: ChatCommand) -> Bool {
        switch command.kind {
        case .app, .terminal, .kept: false
        case .engine where command.name == "usage": false
        case .engine where command.name == "compact": commandsWait || busy
        case .engine, .prompt, .skill: commandsWait
        }
    }

    /// Runs a command of the harness's now, or keeps it for the end of the turn, where the queue shows it.
    func give(_ command: ChatCommand, arguments: String) async throws {
        if waits(command) { waitsBehind(ChatQueuedMessage(text: command.line(arguments), command: command)) } else { try await carryOut(command, arguments: arguments) }
    }
    /// Compact with nothing after it goes the way the context's popover compacts.
    /// `mine`: it has the next turn (`proceed`).
    func carryOut(_ command: ChatCommand, arguments: String, mine: Bool = false) async throws {
        if command.name == "compact", arguments.isEmpty, compacts { try await compact(mine: mine) } else { try await run(command, arguments: arguments, mine: mine) }
    }
    /// It goes once the turn of the one before it has ended. That one goes again first, where a card asks about it.
    func waitsBehind(_ one: ChatQueuedMessage) {
        // The one before it was taken back meanwhile: then it is the next itself, and stands in the conversation.
        if proceeds, way == nil, held == nil, queued.allSatisfy(\.kept) { stand(one, fresh: runningEngine == nil) }
        queued.append(one)
        if way?.failed != nil { sendResting(all: false) }
    }
    /// Sends a message that waited, or does what it says where it is a command.
    func carryOut(_ message: ChatQueuedMessage) async throws {
        if let own = command(in: message) { try await carryOut(own.command, arguments: own.arguments) } else {
            try await send(message.stopped ? ChatMidway.told(message.text, stopping: true) : message.text, attachments: message.attachments)
        }
    }

    /// /usage and /cost: what the conversation cost so far, by the harness's own count, asked beside the turn. One that doesn't
    /// know the question gets the command.
    func tellUsage(_ command: ChatCommand, arguments: String) async throws {
        if arguments.isEmpty, let engine = runningEngine, let words = try? await engine.cost(), !words.isEmpty { return tell(words) }
        if commandsWait { waitsBehind(ChatQueuedMessage(text: command.line(arguments), command: command)) } else { try await run(command, arguments: arguments) }
    }
    /// /model with a name.
    func chooseModel(_ name: String) async throws {
        try await setModel(name)
        tell("Model: \(name), from the next message on.")
    }
    /// /effort with a level, by its name or as the menu calls it.
    func chooseEffort(_ word: String) async throws {
        _ = try await ready()
        let word = word.lowercased()
        if word == ChatEffort.ultracode.lowercased(), ultracode != nil {
            try await setUltracode(true)
            return tell("Ultracode is on.")
        }
        let choices = capabilities.effort ? effortChoices : []
        guard !choices.isEmpty else { throw ChatEngineError.refused("This model takes no effort here.") }
        if ["auto", "default", "usual"].contains(word) {
            try await setEffort(nil)
            return tell("Effort: the harness’s own again.")
        }
        guard let level = choices.compactMap(\.id).first(where: { $0.lowercased() == word || ChatEffort.title($0).lowercased() == word }) else {
            throw ChatEngineError.refused("“\(word)” is no effort of this model’s. It has \(choices.compactMap(\.id).map(ChatEffort.title).formatted(.list(type: .and))).")
        }
        try await setEffort(level)
        tell("Effort: \(ChatEffort.title(level)).")
    }
}

extension ChatQueuedMessage {
    /// It reads as a command, known or not: a slash and a name. It goes alone, since the harness takes one only at the start of a
    /// message. A path is none.
    var slash: Bool {
        guard attachments.isEmpty, let typed = ChatSlashMenu.split(text) else { return false }
        return typed.name.allSatisfy { $0.isLetter || $0.isNumber || "-_:".contains($0) }
    }
}

/// Which row is chosen of the list over the composer, for what is typed now: the first, until the arrows or the pointer choose
/// another. A list that comes up under a pointer at rest is not pointed at: Return ran the row that lay there, and not the
/// command that was typed.
struct ChatMenuChoice: Equatable {
    private var typed: String?
    /// Nil as long as the person has chosen none.
    private var row: Int?
    /// Where the pointer was when the list last changed or its rows moved.
    private var rest: CGPoint?

    /// The row for what is typed now: one chosen in an earlier list says nothing of this one, which the keys may come before.
    /// `first`: the one that a list has chosen by itself.
    func row(for typed: String?, first: Int = 0) -> Int { typed == self.typed ? row ?? first : first }
    /// A list has come up, or another one in its place.
    mutating func begin(for typed: String?, pointer: CGPoint) { self = ChatMenuChoice(typed: typed, row: nil, rest: pointer) }
    mutating func choose(_ row: Int, for typed: String?, pointer: CGPoint) {
        self = ChatMenuChoice(typed: typed, row: row, rest: pointer)
    }
    /// The pointer is over a row. It chooses it once it has moved there.
    mutating func point(at row: Int, for typed: String?, pointer: CGPoint) {
        guard let rest, rest != pointer else { return rest = pointer }
        choose(row, for: typed, pointer: pointer)
    }
    init() {}
    private init(typed: String?, row: Int?, rest: CGPoint?) { (self.typed, self.row, self.rest) = (typed, row, rest) }
}
