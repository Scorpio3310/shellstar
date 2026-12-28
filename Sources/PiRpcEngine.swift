import Foundation
import Synchronization

/// Pi in the Chat view: `pi --mode rpc`, the person's own Pi without its terminal, driven with the commands of its RPC
/// mode (`PiRpc`) and told in the app's own words (`ChatEvent`).
///
/// The program starts as a chat in the window starts Pi, on pipes (see `ChatLaunch.piped(_:)`): the launcher runs Pi's
/// recipe, `pi -e <provider> --model shellstar/<id>`, with `--mode rpc` and the app's extension (`PiChat`) after it, so
/// Pi runs on the chat's engine with the same provider and keeps its conversations where its terminal does: one begun
/// here goes on in the terminal by its id, and the other way round. A conversation is gone on with by `--session <id>`;
/// a new one takes the id the chat knows already, where it has one, by `--session-id`.
///
/// A chat goes like this. `start` asks for Pi's state, its thinking levels, models and commands, puts the extension in
/// the chat's mode, and for a conversation it goes on with says its turns again from `get_messages`. `send` opens a
/// turn with the person's message and sends `prompt`; the run that starts says itself in events until
/// `agent_settled`, which ends the turn. Pi asks nothing itself: the app's extension asks before commands and changes,
/// as the mode says, with a dialog that the engine shows as an approval, and the dialogs of the person's own extensions
/// are questions. `interrupt` answers what waits as cancelled, which Pi needs before it stops, and sends `abort`.
actor PiRpcEngine: ChatEngine {
    /// The engine's way to its program, as `CodexAppServerEngine` has it.
    struct Connection: Sendable {
        var output: AsyncStream<ChatPipe.Output>
        /// Sends one command, a line without its break. False once the program takes no more.
        var send: @Sendable (Data) -> Bool
        /// Ends the program and what it started.
        var stop: @Sendable () async -> Void
        /// Returns once the program holds its pipes: the person's shell files run first (see `ChatPipe.ready`).
        var ready: @Sendable () async throws -> Void = {}
        /// Use Browser Tools Without Asking: a command that is one step in the app's browser is let through without a card.
        var unasked = false

        static func pipe(_ pipe: ChatPipe, unasked: Bool = false) -> Connection {
            Connection(output: pipe.output, send: { pipe.send($0) }, stop: { _ = await pipe.stop() }, ready: { try await pipe.ready() }, unasked: unasked)
        }
    }

    /// How many of the last lines of standard error the notice of a program that ended in an error shows.
    static let errorLines = 20
    /// Pi's own tools that only read, which the extension never asks about, and the ones that change files.
    static let reading: Set<String> = ["read", "grep", "find", "ls"]
    static let writing: Set<String> = ["edit", "write"]
    /// The most of a file that is read before a write, for the diff of what it changes.
    static let previousLimit = 1 << 20

    nonisolated let harness = "pi"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let tally = Mutex(0)
    nonisolated var eventCount: Int? { tally.withLock { $0 } }
    private let connect: @Sendable (ChatStart, [String]) throws -> Connection
    /// The app's extension, as a file the program loads. Without it Pi runs as it does in its terminal, asking nothing.
    private let extensionFile: String?
    private let patience: Duration, grace: Duration
    /// What the ids of the person's messages, turns and texts begin with: each engine has its own, so that a chat
    /// that goes on in a new program gives none of them an id of an earlier one.
    private let tag: String

    /// What the engine offers, read without waiting for the actor.
    private struct Offered: Sendable {
        var efforts: [String] = []
        var standing = ChatEffort.Standing()
        var modes: [ChatModeOption] = []
        var models: [ChatModelOption] = []
        var commands: [ChatCommand] = PiRpc.builtIns
        var capabilities: ChatCapabilities
    }
    private let offered: Mutex<Offered>
    nonisolated var efforts: [String] { offered.withLock { $0.efforts } }
    nonisolated var effortStanding: ChatEffort.Standing { offered.withLock { $0.standing } }
    nonisolated var modes: [ChatModeOption] { offered.withLock { $0.modes } }
    nonisolated var models: [ChatModelOption] { offered.withLock { $0.models } }
    nonisolated var capabilities: ChatCapabilities { offered.withLock { $0.capabilities } }
    nonisolated var commands: [ChatCommand] { offered.withLock { $0.commands } }

    private var connection: Connection?
    private var reader: Task<Void, Never>?
    /// Which program the reader reads: one started again on the same conversation has the next number.
    private var generation = 0
    private var nextID = 1
    /// The app's commands that something waits on, by their ids.
    private var waiters: [String: CheckedContinuation<PiJSON, any Error>] = [:]
    /// The prompts whose answer has not come, by their ids, with the turn each went into.
    private var prompts: [String: String] = [:]
    private var begun: ChatStart?
    private var session: String?
    private var sessionFile: String?
    /// The extension's mode, and the tools the person allowed for the rest of the chat, as the extension keeps them.
    private var mode = ChatPermission.ask.rawValue
    private var allowed: Set<String> = []
    /// Pi has the extension loaded, as its commands say: without it nothing asks.
    private var guarded = false
    private var effort: String? { didSet { offered.withLock { $0.standing.now = effort } } }
    /// The chat has heard of the session: a change of the effort is then said with another `.session`.
    private var introduced = false
    private var window: Int?
    private var images = false
    /// The model on the chat's engine that Pi runs, by the engine's id for it.
    private var engineModel = ""
    /// The turn that runs, and whether Pi's run in it has begun and not settled.
    private var turn: String?
    /// The last turn the person stopped.
    private var halted: String?
    private var running = false
    /// How the run's last reply ended, which says how the turn does.
    private var stopped: ChatTurn.Stop?
    private var turns = 0, messages = 0, texts = 0, compactions = 0, asking = 0
    /// The person's messages Pi has yet to say back as its run begins: the engine said them already.
    private var echoes = 0
    /// The blocks of the reply being written, by Pi's index of them: text, thinking, or a tool call by its id.
    private var blocks: [Int: Block] = [:]
    private enum Block {
        case text(id: String, thought: Bool, text: String, done: Bool)
        case call(String)
    }
    private var tools: [String: Tool] = [:]
    private struct Tool {
        var name: String
        var input: PiJSON?
        /// The call another one made, Pi's tools that call tools.
        var parent: String?
        /// The output said so far, while the call runs.
        var output = ""
        var done = false
        /// What the file held before a write, for its diff, and whether it was there; nil when not known.
        var previous: String?
        var existed: Bool?
        var started = false
    }
    /// The dialogs that wait for the person, by the card's id.
    private var dialogs: [String: Dialog] = [:]
    private struct Dialog {
        /// Pi's id of it.
        let request: String
        let method: String
        /// The call an approval is about, and its tool.
        var call: String?
        var tool: String?
        var approval: ChatApproval?
        let number: Int
        /// The choices of a question's, by their words.
        var choices: [String] = []
    }
    private var given: Set<String> = []
    /// The turn is an extension command's, whose dialogs it waits for: it ends with the last of them.
    private var afterDialogs = false
    /// The compaction under way, and whether the engine opened a turn for it alone.
    private var compaction: String?
    private var compactionTurn = false
    private var usage = ChatUsage()
    private var errors: [String] = []
    private var stopping = false, ended = false
    /// The engine is starting its program again on the same conversation, after a model it was not started with, and
    /// what the program says of the turns before is not said again.
    private var quiet = false
    private var reason: String?
    /// Pi has answered the first command. One that has not taken it can't be followed (`ChatEngineError.unread`).
    private var greeted = false

    /// `connect` starts the program with the engine's words for it, `words`, for the chat that `start` describes.
    /// `extensionFile`: the app's extension, already written, which asks before commands and changes. `patience` is
    /// how long a command waits for its answer, and `grace` how long a stopped turn waits for Pi to stop.
    init(messages: String? = nil, extensionFile: String?, patience: Duration = .seconds(120), grace: Duration = .seconds(5),
         connect: @escaping @Sendable (ChatStart, [String]) throws -> Connection) {
        self.connect = connect
        self.extensionFile = extensionFile
        self.patience = patience
        self.grace = grace
        tag = messages ?? "pi-" + UUID().uuidString.prefix(8).lowercased()
        var can = ChatCapabilities.standard("pi")
        if extensionFile == nil { can.modes = false; can.approvals = false }
        offered = Mutex(Offered(modes: extensionFile == nil ? [] : PiChat.modes, capabilities: can))
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    /// A chat in the window, whose program `connect` starts. The extension is written to `files`, the app's folder of
    /// files for the harnesses. When it cannot be written, Pi runs only in Never Ask, which asks nothing: a chat in
    /// another mode does not start (`start`).
    init(files: String, connect: @escaping @Sendable (ChatStart, [String]) throws -> Connection) {
        self.init(extensionFile: BrowserWiring.save(Data(PiChat.source.utf8), as: PiChat.file, in: files), connect: connect)
    }

    /// The words that start Pi for a chat after its recipe's: its RPC mode, the app's extension, and the conversation.
    static func words(_ start: ChatStart, extensionFile: String?) -> [String] {
        var words = ["--mode", "rpc"]
        if let extensionFile { words += ["-e", extensionFile] }
        if let id = start.resume, KeptChat.named(id) { words += ["--session", id] }
        else if let id = start.named, KeptChat.named(id) { words += ["--session-id", id] }
        return words
    }

    // MARK: Commands

    func start(_ start: ChatStart) async throws {
        guard connection == nil, !ended else { throw ChatEngineError.refused("This chat has started already.") }
        // Without the extension nothing asks, so a chat that should ask does not run unguarded.
        if extensionFile == nil, start.permission != .bypass {
            let name = PiChat.modes.first { $0.id == PiChat.mode(start.permission) }?.name ?? "its mode"
            let words = "Shellstar could not write its extension for Pi, which asks before commands and changes in the Chat view, so this chat does not start in \(name). Open Pi in the terminal, or start the chat in Never Ask."
            finish(error: words)
            throw ChatEngineError.refused(words)
        }
        begun = start
        engineModel = start.model
        do {
            try await open(start)
        } catch {
            stopping = true
            finish(error: Self.describe(error))
            await connection?.stop()
            throw error
        }
    }

    /// Starts the program on the conversation and learns what it offers.
    private func open(_ start: ChatStart) async throws {
        let connection = try connect(start, Self.words(start, extensionFile: extensionFile))
        self.connection = connection
        try await connection.ready()
        generation += 1
        let output = connection.output, generation = generation
        reader = Task { for await piece in output { take(piece, of: generation) } }
        let state = try await request("get_state")
        guard let id = state["sessionId"]?.string, KeptChat.named(id) else {
            throw ChatEngineError.unread(.shape)
        }
        greeted = true
        session = id
        sessionFile = state["sessionFile"]?.string
        let model = state["model"]
        window = model?["contextWindow"]?.int
        images = model?["input"]?.array?.contains(.string("image")) ?? false
        effort = state["thinkingLevel"]?.string
        // A conversation gone on with is at the level it was left at, which may be another than Pi's own.
        if start.resume == nil { offered.withLock { $0.standing.own = $0.standing.now } }
        let levels = (try? await request("get_available_thinking_levels"))?["levels"]?.array?.compactMap(\.string) ?? []
        let listed = (try? await request("get_available_models"))?["models"]?.array ?? []
        let known = (try? await request("get_commands"))?["commands"], commands = PiRpc.commands(known)
        guarded = known?.array?.contains { $0["name"]?.string == PiChat.modeCommand } ?? false
        offer(levels: levels, models: listed, commands: commands)
        // Each program's extension begins in Ask First, and with nothing allowed for the rest of the chat.
        mode = ChatPermission.ask.rawValue
        allowed = []
        if extensionFile != nil {
            let wanted = PiChat.mode(start.permission)
            if guarded {
                if wanted != mode { try await applyMode(wanted) }
            } else if wanted == ChatPermission.bypass.rawValue {
                mode = wanted
            } else {
                if ended { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
                throw ChatEngineError.setup(PiChat.missing(wanted))
            }
        }
        let doubt = try await settle(on: start.model, running: model)
        if let wanted = start.effort, efforts.contains(wanted), wanted != effort {
            _ = try? await request("set_thinking_level", ["level": .string(wanted)])
            effort = wanted
        }
        if start.resume != nil, !quiet { try await replay() }
        if ended { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
        emit(.session(id: id, model: doubt == nil ? start.model : nil, permission: extensionFile == nil ? start.permission : ChatPermission(rawValue: mode)))
        introduced = true
        emit(.commands(commands))
        if let doubt { emit(.notice(id: nil, doubt)) }
    }

    /// Puts Pi on the chat's model as it begins, where it says it runs another: as a conversation gone on with may keep
    /// the one it had. When it can't be, the chat does not start, and nothing is sent (`AcpHarness.modelRefused`). Where
    /// Pi says no model and doesn't list the chat's, it runs on, with the note returned.
    private func settle(on chosen: String, running: PiJSON?) async throws -> ChatNote? {
        if chosen.isEmpty || running.map({ Self.runs($0, chosen) }) == true { return nil }
        let id = running?["id"]?.string
        var why: String?
        if let option = models.first(where: { $0.engineModel == chosen }) {
            do {
                try await choose(option)
                return nil
            } catch {
                if ended { throw error }
                why = Self.describe(error)
            }
        } else if id == nil {
            return ChatNote(level: .info, text: AcpHarness.modelUnsaid(harness))
        }
        let shown = id.map { id in running?["provider"]?.string.map { [Recipe.provider, "omlx"].contains($0) ? id : $0 + "/" + id } ?? id }
        throw ChatEngineError.setup(AcpHarness.modelRefused(harness, chosen: chosen, running: shown, why: why ?? "it doesn’t offer it"))
    }
    /// Whether what Pi says of its model is the chat's engine's `model`: under the provider its recipe registers, or oMLX's own.
    private static func runs(_ said: PiJSON, _ model: String) -> Bool {
        guard let id = said["id"]?.string, AcpHarness.same(id, model) else { return false }
        return said["provider"]?.string.map { [Recipe.provider, "omlx"].contains($0) } ?? true
    }
    /// Chooses one of the models Pi has. Its answer is the model it then runs.
    private func choose(_ option: ChatModelOption) async throws {
        let parts = option.id.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw ChatEngineError.unsupported("change the model") }
        let chosen = try await request("set_model", ["provider": .string(parts[0]), "modelId": .string(parts[1])])
        if let id = chosen["id"]?.string, let model = option.engineModel, !Self.runs(chosen, model) {
            throw ChatEngineError.refused("Pi didn’t change to \(model): it says it runs \(id).")
        }
        if let size = chosen["contextWindow"]?.int { window = size }
        images = chosen["input"]?.array?.contains(.string("image")) ?? images
        await refreshLevels()
    }

    /// The conversation's turns so far, as Pi has them, and how full the context is.
    private func replay() async throws {
        let said = try await request("get_messages")
        var replay = PiReplay(tag: tag + "-replay", folder: begun?.folder ?? "", window: window)
        for message in said["messages"]?.array ?? [] { replay.take(message) }
        for event in replay.end() { emit(event) }
        if let stats = try? await request("get_session_stats"), let used = stats["contextUsage"]?["tokens"]?.int {
            (usage.context, usage.prompt) = (used, nil)
            usage.window = stats["contextUsage"]?["contextWindow"]?.int ?? window
            emit(.usage(usage))
        }
    }

    func send(_ message: ChatUserMessage) async throws {
        guard connection != nil, !ended, session != nil else { throw ChatEngineError.notRunning }
        var fields = try Self.prompt(message, folder: begun?.folder ?? "")
        let turn = self.turn ?? open()
        // What an extension asks from now on may be about this message.
        halted = nil
        messages += 1
        emit(.user(id: "\(tag)-\(messages)", message))
        // A message while Pi runs waits for the run to end: the composer holds messages until then, so it is rare.
        if running { fields["streamingBehavior"] = .string("followUp") }
        echoes += 1
        let id = nextRequest()
        prompts[id] = turn
        guard write(PiRpc.command(id, "prompt", fields)) else {
            prompts[id] = nil
            echoes -= 1
            throw ChatEngineError.notRunning
        }
    }

    /// The messages Pi has for the run that goes on, which it gives the model after the step under way, each on its own (its
    /// `steer`). `said`: what Pi says it back as.
    private var added: [(id: String, message: ChatUserMessage, fields: [String: PiJSON])] = []

    func add(_ message: ChatUserMessage, stopping now: Bool) async throws -> ChatAdded {
        guard !now, connection != nil, !ended, session != nil, running, let turn, turn != halted else { return .refused }
        messages += 1
        let id = "\(tag)-\(messages)", fields = try Self.prompt(message, folder: begun?.folder ?? "")
        added.append((id, message, fields))
        let answer = try? await request("steer", fields)
        guard let place = added.firstIndex(where: { $0.id == id }) else { return .waits(id: id) }
        // Refused, or an extension of the person's took it.
        guard answer?["disposition"]?.string == "queued" else {
            added.remove(at: place)
            if answer?["disposition"]?.string == "handled" { emit(.user(id: id, message)); return .went }
            return .refused
        }
        return .waits(id: id)
    }

    /// Pi gives back all that waits. The others go in again, in their order.
    func takeBack(_ id: String) async -> Bool {
        guard added.contains(where: { $0.id == id }), let given = try? await request("clear_queue") else { return false }
        let back = (given["steering"]?.array ?? []).compactMap(\.string)
        // One that Pi doesn't give back is with the model.
        guard let place = added.firstIndex(where: { $0.id == id }), let text = added[place].fields["message"]?.string, back.contains(text) else {
            await giveAgain(back)
            return false
        }
        added.remove(at: place)
        var left = back
        if let one = left.firstIndex(of: text) { left.remove(at: one) }
        await giveAgain(left)
        return true
    }
    private func giveAgain(_ texts: [String]) async {
        var texts = texts
        for one in added {
            guard let text = one.fields["message"]?.string, let place = texts.firstIndex(of: text) else { continue }
            texts.remove(at: place)
            _ = try? await request("steer", one.fields)
        }
    }

    func interrupt() async {
        guard connection != nil, !ended, let turn else { return }
        halted = turn
        // Pi goes on with what it still has after an abort: it goes back to the chat instead.
        if !added.isEmpty { write(PiRpc.command(nextRequest(), "clear_queue")) }
        // Pi stops only once the extension's dialog has its answer.
        cancelDialogs()
        write(PiRpc.command(nextRequest(), "abort"))
        if afterDialogs { return settleDialogs(.cancelled) }
        let grace = grace
        Task {
            try? await Task.sleep(for: grace)
            await overdue(turn)
        }
    }

    func respond(to approval: String, with option: ChatApproval.Option) async throws {
        guard let choice = PiChat.choices.first(where: { $0.option == option }) else {
            throw ChatEngineError.unsupported("allow this from now on")
        }
        try await respond(to: approval, choosing: choice.id)
    }

    func respond(to approval: String, choosing choice: String) async throws {
        guard let dialog = dialogs[approval], var offered = dialog.approval else { throw ChatEngineError.unknown(approval) }
        guard let chosen = offered.choices.first(where: { $0.id == choice }) else { throw ChatEngineError.unknown(choice) }
        guard write(PiRpc.answer(dialog.request, value: chosen.id)) else { throw ChatEngineError.notRunning }
        dialogs[approval] = nil
        if chosen.kind == .allowAlways, let tool = dialog.tool { allowed.insert(tool) }
        offered.picked = chosen.id
        emit(.approval(id: approval, offered))
        emit(.approvalResolved(id: approval, .chosen(chosen.option)))
        if chosen.kind.allows, let call = dialog.call, tools[call]?.done == false {
            emit(.toolUpdated(id: call, ChatToolUpdate(status: .running)), under: tools[call]?.parent)
        }
    }

    /// Answers an extension's dialog: the choice or the words of its one part, yes or no to a confirmation. Nothing
    /// said dismisses it, as Escape does in Pi's terminal.
    func answer(_ question: String, with answers: [[String]]) async throws {
        guard let dialog = dialogs[question], dialog.approval == nil else { throw ChatEngineError.unknown(question) }
        let words = (answers.first ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let line: Data
        switch (dialog.method, words.first) {
        case (_, nil): line = PiRpc.cancel(dialog.request)
        case ("confirm", let said?): line = PiRpc.answer(dialog.request, confirmed: said == Self.yes)
        case ("select", let said?): line = PiRpc.answer(dialog.request, value: said)
        default: line = PiRpc.answer(dialog.request, value: words.joined(separator: "\n"))
        }
        guard write(line) else { throw ChatEngineError.notRunning }
        dialogs[question] = nil
        emit(.questionResolved(id: question, words.isEmpty ? .cancelled : .answered([words])))
        settleDialogs()
    }

    /// A dialog that asks for words takes the person's. One with choices takes only those, by their words too: its extension
    /// reads nothing else.
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool {
        guard let dialog = dialogs[question], dialog.approval == nil else { throw ChatEngineError.unknown(question) }
        guard message.attachments.isEmpty else { return false }
        guard ["input", "editor"].contains(dialog.method) else {
            guard let choice = dialog.choices.first(where: { $0.caseInsensitiveCompare(message.text.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }) else { return false }
            try await answer(question, with: [[choice]])
            return true
        }
        guard write(PiRpc.answer(dialog.request, value: message.text)) else { throw ChatEngineError.notRunning }
        dialogs[question] = nil
        emit(.questionResolved(id: question, .said(with: [[]])))
        emit(.user(id: "answer:" + question, ChatUserMessage(text: message.text, answer: true)))
        settleDialogs()
        return true
    }

    /// A model of the chat's engine. One that Pi has, as its recipe registered it, is chosen with `set_model`; another
    /// starts the program again on it, going on with the same conversation, as the recipe registers that one.
    func setModel(_ next: String) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        if let option = models.first(where: { $0.engineModel == next }) {
            if next != engineModel { try await choose(option) }
            engineModel = next
        } else {
            try await relaunch(model: next)
        }
        emit(.session(id: nil, model: next, permission: nil))
    }

    func setPermission(_ permission: ChatPermission) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        // Without the extension Pi runs as it does: there is nothing to set.
        guard extensionFile != nil else { return }
        let wanted = PiChat.mode(permission)
        if wanted != mode { try await applyMode(wanted) }
        emit(.session(id: nil, model: nil, permission: ChatPermission(rawValue: wanted)))
    }

    func setMode(_ id: String) async throws { try await setPermission(ChatPermission(rawValue: id)) }

    /// The extension's mode, by its command: Pi runs an extension's command at once, also while a run goes on.
    /// Without the extension the words would go to the model.
    private func applyMode(_ wanted: String) async throws {
        guard guarded else { throw ChatEngineError.refused("Pi runs without Shellstar's extension, which its modes need.") }
        let answer = try await request("prompt", ["message": .string("/\(PiChat.modeCommand) \(wanted)")])
        guard answer["disposition"]?.string == "handled" else { throw ChatEngineError.refused("Pi did not take the chat's mode.") }
        mode = wanted
    }

    func setEffort(_ level: String?) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        guard let next = level ?? effortStanding.own else { throw ChatEngineError.unsupported("go back to an effort of its own, which it does not say") }
        guard efforts.contains(next) else { throw ChatEngineError.unsupported("think at “\(next)”") }
        _ = try await request("set_thinking_level", ["level": .string(next)])
        effort = next
    }

    /// Pi's own commands that its RPC does with requests of their own; the rest go as a message that begins with the
    /// command, which Pi runs (an extension's) or expands (a prompt template, a skill).
    func run(_ command: ChatCommand, arguments: String) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        let words = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        switch command.name {
        case "compact" where command.kind == .engine:
            try await compact(words)
        case "name" where command.kind == .engine, "rename" where command.kind == .engine:
            guard !words.isEmpty else { throw ChatEngineError.refused("Give the conversation its name after /name.") }
            try await rename(words)
        case "export" where command.kind == .engine:
            let made = try await request("export_html", words.isEmpty ? [:] : ["outputPath": .string(words)])
            guard let path = made["path"]?.string else { return }
            let folder = begun?.folder ?? ""
            let whole = path.hasPrefix("/") || folder.isEmpty ? path : (folder as NSString).appendingPathComponent(path)
            emit(.notice(id: nil, ChatNote(level: .info, text: "Pi exported the conversation to \(whole).")))
        default:
            try await send(ChatUserMessage(text: command.line(arguments)))
        }
    }

    /// Pi's own compaction, its `compact` command, as its terminal's /compact.
    func compact() async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        try await compact("")
    }

    /// Names the conversation in Pi's session, as its terminal's /name does: the name is the conversation's, there too.
    func rename(_ name: String) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        _ = try await request("set_session_name", ["name": .string(name)])
        emit(.title(name))
    }

    /// Compacts the conversation, in a turn of its own: the person's command, then the compaction, which Pi says.
    private func compact(_ instructions: String) async throws {
        guard turn == nil else { throw ChatEngineError.refused("Pi compacts the conversation once the turn has ended.") }
        open()
        compactionTurn = true
        // The line for the compaction says it, but for what the person wrote with it.
        if !instructions.isEmpty {
            messages += 1
            emit(.user(id: "\(tag)-\(messages)", ChatUserMessage(text: "/compact " + instructions)))
        }
        do {
            // Compacting has the model write a summary of the whole conversation, which can take a while.
            _ = try await request("compact", instructions.isEmpty ? [:] : ["customInstructions": .string(instructions)], patience: .seconds(1800))
            if compactionTurn { close(.endTurn) }
        } catch {
            // Pi says why in the compaction's end too, as "Compaction failed: …".
            if compactionTurn {
                if compaction == nil { emit(.notice(id: nil, ChatNote(level: .warning, text: Self.describe(error)))) }
                close(.endTurn)
            }
        }
    }

    func stop() async {
        guard !ended else { return }
        guard let connection else { return finish(error: nil) }
        stopping = true
        cancelDialogs()
        await connection.stop()
        finish(error: nil)
    }

    // MARK: Options

    private func offer(levels: [String], models listed: [PiJSON], commands: [ChatCommand]) {
        let models = listed.compactMap { model -> ChatModelOption? in
            guard model["provider"]?.string == Recipe.provider, let id = model["id"]?.string, !id.isEmpty else { return nil }
            return ChatModelOption(id: Recipe.provider + "/" + id, name: model["name"]?.string ?? id, engineModel: id)
        }
        let efforts = levels.count > 1 ? levels : []
        let harness = harness, images = images, window = window, asks = extensionFile != nil
        offered.withLock { offered in
            offered.efforts = efforts
            offered.models = models
            offered.commands = commands
            var can = ChatCapabilities.standard(harness)
            can.images = images
            can.effort = !efforts.isEmpty
            can.exactContext = window != nil
            can.modes = asks
            can.approvals = asks
            offered.capabilities = can
        }
    }

    /// The thinking levels of the model Pi runs now.
    private func refreshLevels() async {
        let levels = (try? await request("get_available_thinking_levels"))?["levels"]?.array?.compactMap(\.string) ?? []
        let efforts = levels.count > 1 ? levels : [], images = images, window = window
        offered.withLock { offered in
            offered.efforts = efforts
            offered.capabilities.effort = !efforts.isEmpty
            offered.capabilities.images = images
            offered.capabilities.exactContext = window != nil
        }
    }

    /// Starts the program again on the same conversation with another model of the chat's engine, which its recipe
    /// then registers: what it says of the conversation's turns is not said again, the chat has them.
    private func relaunch(model next: String) async throws {
        guard var start = begun, let session else { throw ChatEngineError.notRunning }
        guard turn == nil, prompts.isEmpty else { throw ChatEngineError.refused("The model changes once the turn has ended.") }
        // A conversation Pi has not written down yet is begun again under its id.
        let written = sessionFile.map { fm.fileExists(atPath: $0) } ?? false
        start.model = next
        start.resume = written ? session : nil
        start.named = written ? nil : session
        start.permission = ChatPermission(rawValue: mode)
        start.effort = effort
        let old = connection
        reader?.cancel()
        connection = nil
        // The end of the program before is not heard: one that ends from here on is the new one's, and says why.
        generation += 1
        quiet = true
        defer { quiet = false }
        stopping = true
        await old?.stop()
        stopping = false
        for waiter in waiters.values { waiter.resume(throwing: ChatEngineError.notRunning) }
        waiters = [:]
        tools = [:]
        blocks = [:]
        errors = []
        do {
            try await open(start)
        } catch {
            // The chat does not go on in a program that opened the conversation in part, or in a mode it was not to.
            stopping = true
            finish(error: Self.describe(error))
            await connection?.stop()
            throw error
        }
        engineModel = next
        begun = start
    }

    // MARK: Requests

    private func nextRequest() -> String {
        defer { nextID += 1 }
        return "\(tag)-req-\(nextID)"
    }

    /// Sends a command and waits for its answer, for `patience` at most.
    private func request(_ type: String, _ fields: [String: PiJSON] = [:], patience: Duration? = nil) async throws -> PiJSON {
        guard let connection, !ended else { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
        // Asked while the shell is still at its files: the wait for Pi's answer begins after them.
        try await connection.ready()
        let id = nextRequest()
        let patience = patience ?? self.patience
        return try await withCheckedThrowingContinuation { waiter in
            waiters[id] = waiter
            if !connection.send(PiRpc.command(id, type, fields)) {
                waiters[id] = nil
                waiter.resume(throwing: ChatEngineError.notRunning)
                return
            }
            Task {
                try? await Task.sleep(for: patience)
                expire(id)
            }
        }
    }

    private func expire(_ id: String) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.resume(throwing: greeted ? ChatEngineError.refused("Pi did not answer in time.") : .unread(.silent))
    }

    @discardableResult private func write(_ line: Data) -> Bool {
        guard let connection, !ended else { return false }
        return connection.send(line)
    }

    /// A stopped turn that Pi has not ended in time: the program is ended, as closing its terminal would, and the
    /// next message goes on with the conversation in a new one.
    private func overdue(_ stopped: String) async {
        guard turn == stopped, !ended, !stopping else { return }
        emit(.notice(id: nil, ChatNote(level: .warning, text: "Pi did not stop the turn, so its program was ended. The next message goes on with the conversation.")))
        await stop()
    }

    /// Answers every dialog that waits as cancelled, in the order they were asked: an approval's call is then not
    /// allowed, and a question is dismissed.
    private func cancelDialogs() {
        for (id, dialog) in dialogs.sorted(by: { $0.value.number < $1.value.number }) {
            write(PiRpc.cancel(dialog.request))
            if dialog.approval != nil { emit(.approvalResolved(id: id, .cancelled)) } else { emit(.questionResolved(id: id, .cancelled)) }
        }
        dialogs = [:]
    }

    // MARK: What the program says

    private func take(_ piece: ChatPipe.Output, of program: Int) {
        guard !ended, program == generation else { return }
        switch piece {
        case .line(let data): read(PiRpc.read(data))
        case .errorLine(let text):
            // The launcher's words for what it left out of the folder's words for Pi's terminal (acp_folder_words).
            if text.hasPrefix(AcpEngine.leftOutMark) {
                let words = text.dropFirst(AcpEngine.leftOutMark.count).trimmingCharacters(in: .whitespaces)
                if !words.isEmpty, !quiet {
                    emit(.notice(id: nil, ChatNote(level: .info, text: "Pi started without this folder's words for its terminal, "
                        + "which its Chat view does not take: \(words)")))
                }
                return
            }
            errors.append(text)
            if errors.count > Self.errorLines { errors.removeFirst() }
        case .overlong: break
        case .ended(let status): exited(status)
        }
    }

    private func read(_ incoming: PiRpc.Incoming) {
        switch incoming {
        case .unreadable: break
        case .response(let id, _, let result):
            if let turn = prompts.removeValue(forKey: id) { return prompted(turn, result) }
            guard let waiter = waiters.removeValue(forKey: id) else { return }
            switch result {
            case .success(let value): waiter.resume(returning: value)
            case .failure(let failure):
                let words = failure.message.isEmpty ? "Pi refused." : failure.message
                waiter.resume(throwing: greeted || ChatProblem.signsIn(words) ? ChatEngineError.refused(words) : .unread(.refused))
            }
        case .dialog(let request): dialog(request)
        case .event(let type, let event): self.event(type, event)
        }
    }

    /// A prompt's answer. Pi runs an extension's command at once and starts no run for it, so its turn is over; a
    /// prompt it refused ends its turn with Pi's words.
    private func prompted(_ turn: String, _ result: Result<PiJSON, PiRpc.Failure>) {
        switch result {
        case .success(let value):
            // The run begins: its events say the rest, until it settles.
            if value["disposition"]?.string == "started" { running = true; return }
            guard !running else { return }
            if value["disposition"]?.string == "handled" { echoes = max(0, echoes - 1) }
            guard self.turn == turn, value["disposition"]?.string == "handled" else { return }
            // A command whose dialogs still wait ends with the last of them.
            if dialogs.isEmpty { close(.endTurn) } else { afterDialogs = true }
        case .failure(let failure):
            echoes = max(0, echoes - 1)
            if self.turn == turn, !running { close(.error(failure.message.isEmpty ? nil : failure.message)) }
        }
    }

    private func event(_ type: String, _ event: PiJSON) {
        switch type {
        case "agent_start":
            running = true
            stopped = nil
            if turn == nil { open() }
        case "agent_settled":
            running = false
            let stop: ChatTurn.Stop = event["aborted"]?.bool == true ? .cancelled : stopped ?? .endTurn
            stopped = nil
            if turn != nil { close(stop) }
        case "message_start":
            if event["message"]?["role"]?.string == "assistant" { blocks = [:] }
        case "message_update":
            update(event["assistantMessageEvent"])
        case "message_end":
            guard let message = event["message"] else { return }
            switch message["role"]?.string {
            case "assistant": replied(message)
            case "user": said(message)
            default: break
            }
        case "tool_execution_start":
            started(event)
        case "tool_execution_update":
            guard let id = event["toolCallId"]?.string, var tool = tools[id], !tool.done,
                  let text = PiRpc.output(event["partialResult"]), text.count > tool.output.count, text.hasPrefix(tool.output) else { return }
            let more = String(text.dropFirst(tool.output.count))
            tool.output = text
            tools[id] = tool
            emit(.toolOutputDelta(id: id, more), under: tool.parent)
        case "tool_execution_end":
            finished(event)
        case "compaction_start":
            compactionStarted(automatic: event["reason"]?.string != "manual")
        case "compaction_end":
            compactionEnded(event)
        case "auto_retry_start":
            let words = event["errorMessage"]?.string ?? "The model's server did not answer."
            let retry = ChatNote.Retry(attempt: event["attempt"]?.int ?? 1, attempts: event["maxAttempts"]?.int,
                                       delay: event["delayMs"]?.double.map { $0 / 1000 })
            emit(.notice(id: "\(tag)-retry-\(turns)", ChatNote(level: .warning, text: TurnError.describe(words) ?? words, retry: retry)))
        case "auto_retry_end":
            guard event["success"]?.bool == false else { return }
            let words = event["finalError"]?.string ?? "The model's server did not answer."
            emit(.notice(id: "\(tag)-retry-\(turns)", ChatNote(level: .error, text: TurnError.describe(words) ?? words)))
        case "session_info_changed":
            if let name = event["name"]?.string, !name.isEmpty { emit(.title(name)) }
        case "thinking_level_changed":
            guard let level = event["level"]?.string, level != effort else { return }
            effort = level
            if introduced, !quiet { emit(.session(id: nil, model: nil, permission: nil)) }
        case "extension_error":
            let words = event["error"]?.string ?? ""
            let file = event["extensionPath"]?.string.map { ($0 as NSString).lastPathComponent } ?? "An extension"
            emit(.notice(id: nil, ChatNote(level: .warning, text: "Pi's extension \(file) failed: \(words)")))
        // Pi's own steps, which the turn shows already.
        case "turn_start", "turn_end", "agent_end", "queue_update", "entry_appended": break
        default: emit(.unread(.init(.message, type)))
        }
    }

    /// A piece of the reply being written.
    private func update(_ piece: PiJSON?) {
        guard let piece, let type = piece["type"]?.string else { return }
        let index = piece["contentIndex"]?.int ?? 0
        if turn == nil { open() }
        switch type {
        case "text_start", "thinking_start":
            begin(index, thought: type == "thinking_start")
        case "text_delta", "thinking_delta":
            guard let delta = piece["delta"]?.string, !delta.isEmpty else { return }
            let thought = type == "thinking_delta"
            if blocks[index] == nil { begin(index, thought: thought) }
            guard case .text(let id, let kind, let text, false)? = blocks[index] else { return }
            blocks[index] = .text(id: id, thought: kind, text: text + delta, done: false)
            emit(kind ? .thinkingDelta(id: id, delta) : .textDelta(id: id, delta))
        case "text_end", "thinking_end":
            if blocks[index] == nil { begin(index, thought: type == "thinking_end") }
            guard case .text(let id, let kind, let text, false)? = blocks[index] else { return }
            let whole = piece["content"]?.string ?? text
            blocks[index] = .text(id: id, thought: kind, text: whole, done: true)
            emit(kind ? .thinking(id: id, text: whole, summary: nil) : .text(id: id, whole))
        case "toolcall_start":
            guard let id = piece["id"]?.string, !id.isEmpty else { return }
            blocks[index] = .call(id)
            let name = piece["toolName"]?.string ?? "tool"
            call(id, name: name, input: nil, parent: nil)
        case "toolcall_delta":
            guard case .call(let id)? = blocks[index], let delta = piece["delta"]?.string, !delta.isEmpty else { return }
            emit(.toolInputDelta(id: id, delta))
        case "toolcall_end":
            let whole = piece["toolCall"]
            var known: String?
            if case .call(let id)? = blocks[index] { known = id }
            guard let id = whole?["id"]?.string ?? known else { return }
            blocks[index] = .call(id)
            call(id, name: whole?["name"]?.string ?? tools[id]?.name ?? "tool", input: whole?["arguments"], parent: nil)
        case "start", "done", "error": break
        default: emit(.unread(.init(.content, type)))
        }
    }

    private func begin(_ index: Int, thought: Bool) {
        texts += 1
        blocks[index] = .text(id: "\(tag)-\(thought ? "thought" : "text")-\(texts)", thought: thought, text: "", done: false)
    }

    /// A tool call the reply makes, or more of one: its card, and once its input is whole, what an edit would change.
    private func call(_ id: String, name: String, input: PiJSON?, parent: String?) {
        let folder = begun?.folder ?? ""
        if tools[id] == nil {
            tools[id] = Tool(name: name, parent: parent)
            emit(.toolStarted(id: id, name: name, kind: PiRpc.kind(name), title: PiRpc.title(name, input: input, folder: folder)), under: parent)
        }
        guard let input, input != .null, tools[id]?.input == nil else { return }
        tools[id]?.input = input
        emit(.toolInput(id: id, input.text), under: parent)
        let title = PiRpc.title(name, input: input, folder: folder)
        if title != name { emit(.toolUpdated(id: id, ChatToolUpdate(title: title)), under: parent) }
        // What the file holds before a write, while Pi has not run it yet.
        if name == "write", let path = input["path"]?.string, let whole = PiRpc.file(path, folder: folder) {
            tools[id]?.existed = fm.fileExists(atPath: whole)
            if let size = (try? fm.attributesOfItem(atPath: whole))?[.size] as? Int, size <= Self.previousLimit,
               let data = fm.contents(atPath: whole) {
                tools[id]?.previous = String(data: data, encoding: .utf8)
            }
        }
        let diffs = PiRpc.diffs(name, input: input, folder: folder, previous: tools[id]?.previous, existed: tools[id]?.existed)
        if !diffs.isEmpty { emit(.toolUpdated(id: id, ChatToolUpdate(diffs: diffs)), under: parent) }
    }

    /// Pi runs a call: one it asks no one about runs at once, the others once the person has allowed them.
    private func started(_ event: PiJSON) {
        guard let id = event["toolCallId"]?.string, !id.isEmpty else { return }
        let name = event["toolName"]?.string ?? tools[id]?.name ?? "tool"
        let parent = event["parentToolCallId"]?.string
        if turn == nil { open() }
        call(id, name: name, input: event["args"], parent: tools[id]?.parent ?? parent)
        guard tools[id]?.started == false else { return }
        tools[id]?.started = true
        if !asks(name, input: tools[id]?.input) { emit(.toolUpdated(id: id, ChatToolUpdate(status: .running)), under: tools[id]?.parent) }
    }

    /// Whether the app's extension asks before the tool runs, as it decides it: for a call another tool makes too.
    private func asks(_ tool: String, input: PiJSON?) -> Bool {
        guard extensionFile != nil, mode != ChatPermission.bypass.rawValue, !Self.reading.contains(tool) else { return false }
        if Self.writing.contains(tool) {
            if mode == ChatPermission.plan.rawValue { return false }
            if mode == ChatPermission.acceptEdits.rawValue, PiChat.editsInside(input, folder: begun?.folder ?? "") { return false }
        }
        return !allowed.contains(tool)
    }

    private func finished(_ event: PiJSON) {
        guard let id = event["toolCallId"]?.string, !id.isEmpty else { return }
        if tools[id] == nil { started(event) }
        guard var tool = tools[id], !tool.done else { return }
        tool.done = true
        tools[id] = tool
        // A dialog about it that is still open was answered by Pi itself, after its timeout.
        for (card, dialog) in dialogs where dialog.call == id {
            dialogs[card] = nil
            emit(.approvalResolved(id: card, .cancelled))
        }
        let result = event["result"], failed = event["isError"]?.bool ?? false
        if !failed, PiRpc.kind(tool.name) == .edit {
            let folder = begun?.folder ?? ""
            let diffs = PiRpc.diffs(result: result?["details"], folder: folder)
                ?? PiRpc.diffs(tool.name, input: tool.input, folder: folder, previous: tool.previous, existed: tool.existed)
            if !diffs.isEmpty { emit(.toolUpdated(id: id, ChatToolUpdate(diffs: diffs)), under: tool.parent) }
        }
        emit(.toolFinished(id: id, output: PiRpc.output(result), failed: failed), under: tool.parent)
    }

    /// A reply is whole: a block it said nothing of while it was written is said now, and its tokens.
    private func replied(_ message: PiJSON) {
        if turn == nil { open() }
        for (index, block) in (message["content"]?.array ?? []).enumerated() {
            switch (block["type"]?.string, blocks[index]) {
            case ("text", nil), ("thinking", nil):
                let thought = block["type"]?.string == "thinking"
                guard let text = block[thought ? "thinking" : "text"]?.string, !text.isEmpty else { continue }
                begin(index, thought: thought)
                guard case .text(let id, _, _, _)? = blocks[index] else { continue }
                blocks[index] = .text(id: id, thought: thought, text: text, done: true)
                emit(thought ? .thinking(id: id, text: text, summary: nil) : .text(id: id, text))
            case (_, .text(let id, let thought, let text, false)?):
                blocks[index] = .text(id: id, thought: thought, text: text, done: true)
                emit(thought ? .thinking(id: id, text: text, summary: nil) : .text(id: id, text))
            case ("toolCall", nil):
                guard let id = block["id"]?.string, !id.isEmpty else { continue }
                blocks[index] = .call(id)
                call(id, name: block["name"]?.string ?? "tool", input: block["arguments"], parent: nil)
            case ("text", _), ("thinking", _), ("toolCall", _), ("image", _): continue
            case (let type, _): emit(.unread(.init(.content, type ?? "")))
            }
        }
        blocks = [:]
        if let stop = PiRpc.stop(message["stopReason"]?.string, error: message["errorMessage"]?.string) { stopped = stop }
        if let reply = PiRpc.usage(message["usage"], window: window) {
            usage = reply
            emit(.usage(usage))
        }
    }

    /// A message of the person's: the one the engine sent, which it has said, or one that came another way, as a
    /// follow-up an extension sent.
    private func said(_ message: PiJSON) {
        let text = PiRpc.text(message["content"], separator: "\n") ?? ""
        // One that was given while the run went on is with the model now.
        if let place = added.firstIndex(where: { $0.fields["message"]?.string == text }), turn != nil {
            let one = added.remove(at: place)
            emit(.user(id: one.id, one.message))
            return
        }
        if echoes > 0 { echoes -= 1; return }
        guard !text.isEmpty else { return }
        if turn == nil { open() }
        messages += 1
        emit(.user(id: "\(tag)-\(messages)", ChatUserMessage(text: text)))
    }

    private func compactionStarted(automatic: Bool) {
        if turn == nil {
            open()
            compactionTurn = true
        }
        compactions += 1
        let id = "\(tag)-compaction-\(compactions)"
        compaction = id
        emit(.compaction(id: id, ChatCompaction(automatic: automatic, before: nil, done: false)))
    }

    private func compactionEnded(_ event: PiJSON) {
        if compaction == nil { compactionStarted(automatic: event["reason"]?.string != "manual") }
        guard let id = compaction else { return }
        compaction = nil
        let before = event["result"]?["tokensBefore"]?.int, failed = event["aborted"]?.bool == true || event["errorMessage"]?.string?.isEmpty == false
        emit(.compaction(id: id, ChatCompaction(automatic: event["reason"]?.string != "manual", before: before, done: true, failed: failed)))
        if let after = event["result"]?["estimatedTokensAfter"]?.int {
            (usage.context, usage.prompt) = (after, nil)
            if usage.window == nil { usage.window = window }
            emit(.usage(usage))
        }
        if event["aborted"]?.bool != true, let words = event["errorMessage"]?.string, !words.isEmpty {
            emit(.notice(id: nil, ChatNote(level: .warning, text: words)))
        }
        if compactionTurn, !running, prompts.isEmpty { close(.endTurn) }
    }

    /// A dialog of an extension's: the app's own approval, a question of another one's, or something to say.
    private func dialog(_ request: PiJSON) {
        guard let pi = request["id"]?.string, let method = request["method"]?.string else { return }
        let title = request["title"]?.string ?? ""
        // One that was on its way as the person stopped the turn: nobody is asked, and Pi's stop waits for its answer.
        if let turn, turn == halted, ["select", "confirm", "input", "editor"].contains(method) {
            write(PiRpc.cancel(pi))
            return
        }
        switch method {
        case "select" where PiChat.approval(title) != nil:
            guard let asked = PiChat.approval(title) else { return }
            approve(pi, call: asked.call, tool: asked.tool.isEmpty ? tools[asked.call]?.name ?? "tool" : asked.tool, parent: asked.parent)
        case "select", "confirm", "input", "editor":
            var text = method == "confirm" ? request["message"]?.string ?? title : title
            if method == "editor", let prefill = request["prefill"]?.string, !prefill.isEmpty { text += "\n\n" + prefill }
            let choices: [ChatQuestion.Choice] = switch method {
            case "select": (request["options"]?.array ?? []).compactMap { $0.string.map { ChatQuestion.Choice(label: $0) } }
            case "confirm": [ChatQuestion.Choice(label: Self.yes), ChatQuestion.Choice(label: Self.no)]
            default: []
            }
            let header = method == "confirm" && !title.isEmpty && title != text ? title : nil
            if turn == nil {
                open()
                afterDialogs = !running && prompts.isEmpty
            }
            asking += 1
            let id = unique("question:" + pi)
            dialogs[id] = Dialog(request: pi, method: method, number: asking, choices: choices.map(\.label))
            emit(.question(id: id, ChatQuestion(parts: [ChatQuestion.Part(header: header, text: text.isEmpty ? "Pi asks" : text, choices: choices)])))
            expire(dialog: id, after: request["timeout"]?.double)
        case "notify":
            let level: ChatNote.Level = switch request["notifyType"]?.string {
            case "warning": .warning
            case "error": .error
            default: .info
            }
            if let words = request["message"]?.string, !words.isEmpty { emit(.notice(id: nil, ChatNote(level: level, text: words))) }
        // The terminal's footer, widgets, title and editor, which wait for no answer.
        case "setStatus", "setWidget", "setTitle", "set_editor_text": break
        default:
            // Pi waits for the answer to a dialog. One the app does not know is dismissed, which allows nothing.
            write(PiRpc.cancel(pi))
            emit(.unread(.init(.request, method)))
        }
    }

    /// The app's extension asks whether a call may run. One that another tool made is asked under that call, whose card
    /// names it as the asker.
    private func approve(_ request: String, call: String, tool: String, parent: String?) {
        if turn == nil { open() }
        let folder = begun?.folder ?? ""
        if tools[call] == nil { self.call(call, name: tool, input: nil, parent: parent) }
        let parent = tools[call]?.parent
        let input = tools[call]?.input
        // The card of a step in the app's browser says the step.
        let given = input.flatMap { ChatToolCall.object($0.text) }
        let step = ChatMCPTool.step(tool, input: given)
        if step != nil, connection?.unasked == true, ChatMCPTool.certain(tool, input: given), write(PiRpc.answer(request, value: ChatApprovalChoice.Kind.allowOnce.rawValue)) {
            if tools[call]?.done == false { emit(.toolUpdated(id: call, ChatToolUpdate(status: .running)), under: parent) }
            return
        }
        let (summary, detail) = PiRpc.describe(tool, input: input, folder: folder)
        let approval = ChatApproval(tool: call, kind: PiRpc.asked(tool), summary: step ?? summary, detail: detail,
                                    options: ChatApprovalChoice.options(PiChat.choices), choices: PiChat.choices)
        asking += 1
        let id = unique("approval:" + call)
        dialogs[id] = Dialog(request: request, method: "select", call: call, tool: tool, approval: approval, number: asking)
        emit(.approval(id: id, approval), under: parent)
    }

    /// A dialog with a timeout is answered by Pi itself once it is over.
    private func expire(dialog id: String, after milliseconds: Double?) {
        guard let milliseconds, milliseconds > 0 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(Int(milliseconds)))
            timedOut(id)
        }
    }
    private func timedOut(_ id: String) {
        guard let dialog = dialogs.removeValue(forKey: id) else { return }
        if dialog.approval != nil { emit(.approvalResolved(id: id, .cancelled)) } else { emit(.questionResolved(id: id, .cancelled)) }
        settleDialogs()
    }

    /// The turn that an extension's dialogs opened, with no run of Pi's in it, ends once they have been answered.
    private func settleDialogs(_ stop: ChatTurn.Stop = .endTurn) {
        guard afterDialogs, dialogs.isEmpty, !running, prompts.isEmpty, compaction == nil else { return }
        afterDialogs = false
        close(stop)
    }

    private func unique(_ id: String) -> String {
        var name = id, number = 2
        while given.contains(name) { name = "\(id)-\(number)"; number += 1 }
        given.insert(name)
        return name
    }

    // MARK: Turns

    /// Opens a turn of the app's, for the person's message or for what Pi does by itself.
    @discardableResult private func open() -> String {
        turns += 1
        let id = "\(tag)-turn-\(turns)"
        turn = id
        emit(.turnStarted(id: id))
        return id
    }

    private func close(_ stop: ChatTurn.Stop) {
        guard turn != nil else { return }
        // What the model hasn't read by the run's end goes back to the chat, and Pi keeps none of it for the next.
        if !added.isEmpty, stop != .cancelled { write(PiRpc.command(nextRequest(), "clear_queue")) }
        added = []
        turn = nil
        compactionTurn = false
        afterDialogs = false
        compaction = nil
        blocks = [:]
        // A call that never finished stays as it was said, and is not waited for.
        tools = [:]
        emit(.turnEnded(stop, usage: usage == ChatUsage() ? nil : usage))
    }

    private func exited(_ status: Int32) {
        guard !stopping, status != 0 else { return finish(error: nil) }
        if !errors.isEmpty { emit(.notice(id: nil, ChatNote(level: .error, text: errors.joined(separator: "\n")))) }
        finish(error: ChatStop.ended(status, harness: "Pi"))
    }

    private func finish(error: String?) {
        guard !ended else { return }
        ended = true
        reason = error
        let failure = error.map(ChatEngineError.refused) ?? ChatEngineError.notRunning
        for waiter in waiters.values { waiter.resume(throwing: failure) }
        waiters = [:]
        dialogs = [:]
        prompts = [:]
        turn = nil
        quiet = false
        emit(.ended(error: error))
        continuation.finish()
    }

    private func emit(_ event: ChatEvent, under parent: String? = nil) {
        if quiet, !Self.kept(event) { return }
        tally.withLock { $0 += 1 }
        continuation.yield(parent.map { .child(of: $0, event) } ?? event)
    }
    /// What a program started again on the same conversation still says: what it asks, and how it ends.
    private static func kept(_ event: ChatEvent) -> Bool {
        switch event {
        case .ended, .approval, .question, .notice: true
        default: false
        }
    }

    // MARK: Words

    static let yes = "Yes", no = "No"

    /// The person's message as `prompt`'s fields: its words, with each file it names as Pi's `@` reference, and its
    /// pictures. A picture the model can't see is a path in the words already (see `ChatUserMessage.parts`).
    static func prompt(_ message: ChatUserMessage, folder: String) throws -> [String: PiJSON] {
        var words: [String] = [], pictures: [PiJSON] = []
        for part in message.parts {
            switch part {
            case .text(let text): words.append(text)
            case .image(let path):
                if let picture = try ChatPicture.read(path) {
                    pictures.append(.object(["type": .string("image"), "data": .string(picture.data.base64EncodedString()),
                                             "mimeType": .string(picture.mediaType)]))
                } else {
                    words.append("@" + ClaudeStreamTools.relative(path, within: [folder]))
                }
            case .file(let path):
                words.append("@" + ClaudeStreamTools.relative(path, within: [folder]))
            }
        }
        let text = words.joined(separator: "\n")
        guard !text.isEmpty || !pictures.isEmpty else { throw ChatEngineError.refused("The message is empty.") }
        var fields: [String: PiJSON] = ["message": .string(text)]
        if !pictures.isEmpty { fields["images"] = .array(pictures) }
        return fields
    }

    static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
