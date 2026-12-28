import Foundation

// The Chat view's own words for what goes on in a chat, the same for every harness. An engine turns what its program
// says (Claude Code's stream-json, Codex's app-server messages) into `ChatEvent`s, and `ChatTranscript` keeps what they
// add up to. Nothing of either protocol is in here, so that another engine, such as one that speaks ACP, fits too.

/// How far a harness may go without asking. The set is open: an engine says these in its own program's words, and a
/// mode the app has no name for is kept as the program said it.
struct ChatPermission: RawRepresentable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    /// Asks before anything that changes the project or runs a command.
    static let ask = ChatPermission(rawValue: "ask")
    /// Changes files without asking, and asks for the rest.
    static let acceptEdits = ChatPermission(rawValue: "acceptEdits")
    /// Reads and plans, and changes nothing until the plan is accepted.
    static let plan = ChatPermission(rawValue: "plan")
    /// The harness decides for itself what needs asking.
    static let auto = ChatPermission(rawValue: "auto")
    /// Never asks.
    static let bypass = ChatPermission(rawValue: "bypass")
    /// Don't Ask in This Folder: the app's own mode, for a chat that is kept to its folder. The harness asks first, as in
    /// `ask`, and the app answers what can't leave the folder, each time once macOS has said that the fence holds. So
    /// no harness ever runs without asking for it, and where the fence is off the same chat asks the person.
    static let inFolder = ChatPermission(rawValue: "in-folder")
    /// What a harness is told of it.
    var told: ChatPermission { self == .inFolder ? .ask : self }
}

/// One chat as its program runs it.
struct ChatSession: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        /// The program has been started and has not said anything about itself yet.
        case starting
        /// It waits for the person's next message.
        case idle
        case working
        /// A turn cannot go on until the person answers an approval or a question.
        case waitingApproval, waitingQuestion
        /// The model's server did not answer, and the program tries again.
        case retrying
        /// The program has gone. `error` says why, when it ended in one.
        case ended(error: String?)
    }
    /// The harness's own id of the conversation, once it has said it. A chat is resumed by it.
    var id: String?
    /// The harness, by the app's id for it (see `Harness`).
    var harness: String
    /// The project folder.
    var folder: String
    var model: String
    var permission: ChatPermission
    var status: Status = .starting

    var ended: Bool { if case .ended = status { true } else { false } }
}

extension Int {
    /// A count of tokens that a file, an engine or a harness gave: never less than none, and no more than counts as one
    /// (`HookWire.mostTokens`), so that no sum of such counts can run over.
    var asTokens: Int { Swift.min(Swift.max(0, self), HookWire.mostTokens) }
}
/// Such a count, held to that however it is set.
@propertyWrapper struct ToldTokens: Equatable, Sendable {
    private var count: Int?
    init(wrappedValue: Int?) { count = wrappedValue?.asTokens }
    var wrappedValue: Int? {
        get { count }
        set { count = newValue?.asTokens }
    }
}

/// What a request to the model took, as the program says it. Fields the program does not give are nil.
struct ChatUsage: Equatable, Sendable {
    /// Tokens of the prompt that were read anew, and that came from the server's cache.
    @ToldTokens var input: Int? = nil
    @ToldTokens var cachedInput: Int? = nil
    @ToldTokens var output: Int? = nil
    /// What the conversation takes of the model's context window now, and the window itself.
    @ToldTokens var context: Int? = nil
    /// Of `context`, the newest request's whole prompt, where the harness says it apart from the reply. The same as `context` for one that
    /// leaves the reply out (`AcpHarness.countsPrompt`).
    @ToldTokens var prompt: Int? = nil
    @ToldTokens var window: Int? = nil
    /// What the program says the turn cost, in US dollars.
    var cost: Double?

    /// What two parts of a turn took together. The context is what the later one left.
    func and(_ later: ChatUsage) -> ChatUsage {
        func sum<Number: AdditiveArithmetic>(_ one: Number?, _ other: Number?) -> Number? { one.map { $0 + (other ?? .zero) } ?? other }
        return ChatUsage(input: sum(input, later.input), cachedInput: sum(cachedInput, later.cachedInput), output: sum(output, later.output),
                         context: later.context ?? context, prompt: later.context == nil ? prompt : later.prompt, window: later.window ?? window, cost: sum(cost, later.cost))
    }
}

/// A file or picture sent with a message, an element of the browser's page the person pointed at, or a note on a line in
/// Review. How each engine sends it: `ChatInputPart` (ChatAttachment.swift).
struct ChatAttachment: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable { case image, file, element, note }
    /// The file that goes. A picture's may be a smaller copy of the person's (see `ChatAttachments.prepare`); an
    /// element's is its picture, cut from the page, or empty when there is none.
    var path: String
    var kind: Kind
    /// What the chip and the bubble call it when the file's own name would not do: "Pasted Image", or the name of the
    /// person's picture that `path` is a copy of.
    var name: String? = nil
    /// The element pointed at, for `.element`.
    var element: ChatElement? = nil
    /// The note, for `.note`. It is one only until its message goes, in the words of which it is then (`ChatLineNote.told`).
    var note: ChatLineNote? = nil
    /// The model can't see pictures: this one goes as its path, in words.
    var blind = false
    /// What is in the file, where the harness is handed that in the message's words (`ChatFileWords`). Only on its way there.
    var words: String? = nil
    /// How long that was, which stays.
    var length = ContextLength()

    var id: String { note.map { "note:" + $0.id.uuidString } ?? element.map { "element:\($0.line):" + path } ?? path }
    /// "shot.png", "Pasted Image", `button "Sign In"`, "cart.ts:39".
    var title: String { note?.title ?? element?.label ?? name ?? (path as NSString).lastPathComponent }
}
extension ChatAttachment {
    init(_ note: ChatLineNote) { self.init(path: "", kind: .note, note: note) }
}

/// An element of the browser's page that the person pointed at in the Chat view: the line Point at Element types into
/// a terminal, which is what the harness is told, and what its chip shows.
struct ChatElement: Equatable, Sendable {
    /// `[Browser: button "Sign In" [t1:e7] · #signin · localhost:5173/login]`, without the space a terminal gets after it.
    var line: String
    /// `button "Sign In"`.
    var label: String
    /// `localhost:5173`, or a file's name.
    var host: String
    /// `t1:e7`, for the browser's tools.
    var ref: String? = nil
    var selector: String? = nil
    /// `localhost:5173/login`, as the address field shows it.
    var page: String = ""
}

/// What the person wrote.
struct ChatUserMessage: Equatable, Sendable {
    var text: String
    var attachments: [ChatAttachment] = []
    /// It answered a question of the harness's in the person's own words (`ChatEngine.answer(_:saying:with:)`): the harness
    /// has it as the question's answer and as no message, so that it can't go back to before it.
    var answer = false
}

/// The model's words, whole or still coming.
struct ChatText: Equatable, Sendable {
    var text: String
    var streaming: Bool
}

/// What the model thought before it answered. Some programs send only a summary of it, some neither.
struct ChatThinking: Equatable, Sendable {
    var text: String
    var summary: String?
    var streaming: Bool
}

/// A place in a file that a tool call is about.
struct ChatLocation: Equatable, Sendable {
    var path: String
    var line: Int?
}

/// One call of a tool, from the moment the model starts to write it until its result is in.
struct ChatToolCall: Equatable, Sendable {
    /// What the call does, for its icon and for how it is shown. Each engine sorts its program's tools into these.
    enum Kind: String, Equatable, Sendable {
        case read, edit, execute, search, fetch, other
    }
    enum Status: Equatable, Sendable {
        /// Written, or still being written, and not running yet.
        case pending
        case running
        case done, failed
        /// It never finished: its turn was stopped or ended first.
        case cancelled
        /// Its turn has ended, and it runs on: a server, or a build that takes longer than the model waits for it.
        case runsOn
        /// It ran on when its program was last heard of, and nobody knows how it ended.
        case ranOn
    }
    /// How far its input has come. The input is the program's text and is read only when it is shown, so input that
    /// is not JSON, or JSON that was cut off, makes an incomplete call and never an error.
    enum Input: Equatable, Sendable {
        case streaming
        case whole
        /// The stream ended before the input did, or what came is not a JSON object.
        case incomplete
    }
    /// About the longest output that is kept whole. Of a longer one the start and the newest part stay, `cut` between.
    static let outputLimit = 1 << 20
    static let cut = "\n…\n"

    /// The program's own name for the tool: "Bash", "commandExecution".
    var name: String
    var kind: Kind
    /// One line about what it does: the command, the file.
    var title: String
    /// The input as the program sent it, JSON text in every protocol the app speaks.
    var input: String
    var inputState: Input
    var status: Status
    var output = ""
    /// Whether `output` lost its middle to `outputLimit`.
    private(set) var outputCut = false
    /// How much of the start of an output that was cut is kept, in bytes of UTF-8.
    private var kept = 0
    var diffs: [DiffModel] = []
    var locations: [ChatLocation] = []
    /// What the browser's refs and tabs in its input are called on the page: `e16` is "Add Notebook to Cart". The model
    /// works with the refs, which say nothing to a person.
    var names: [String: String] = [:]
    /// A call that failed because it was refused: the person said no, or the mode did. It reads "Denied", in quiet
    /// ink, and not "Failed".
    var denied = false
    /// The person has stopped it: however it ends now, it reads "Stopped".
    var stopped = false
    /// It never ran: the question whether it may was still open when its turn ended, as at a quit or with Stop. It reads "Not run".
    var unanswered = false
    /// What such a call says in the place of the harness's own error.
    static let neverAnswered = "This did not run. Its question was still open when the turn ended."

    init(name: String, kind: Kind, title: String, input: String = "", inputState: Input = .streaming, status: Status = .pending) {
        self.name = name; self.kind = kind; self.title = title
        self.input = input; self.inputState = inputState; self.status = status
    }

    /// The input as a JSON object, once it is whole. It is read each time it is asked for.
    var arguments: [String: Any]? {
        inputState == .whole ? Self.object(input) : nil
    }
    static func object(_ input: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: ChatJSON.mended(input))) as? [String: Any]
    }
    /// Whether text is a whole JSON object, which is what every tool call's input is.
    static func whole(_ input: String) -> Bool {
        (try? JSONSerialization.jsonObject(with: ChatJSON.mended(input))) is [String: Any]
    }
    /// The input is all there: whole, or incomplete when it is not a JSON object.
    mutating func settleInput() {
        inputState = Self.whole(input) ? .whole : .incomplete
    }
    /// Adds to the output, and keeps its start and its newest part once it grows well past `outputLimit`.
    mutating func append(output more: String) {
        output += more
        if !outputCut, more.contains("untrusted-content"), ChatBrowserReply.belongs(to: self) { output = ChatBrowserReply.plain(output) }
        trimOutput()
    }
    /// Takes the whole output, the browser's as a person reads it.
    mutating func take(output whole: String) {
        output = ChatBrowserReply.belongs(to: self) ? ChatBrowserReply.plain(whole) : whole
        trimOutput()
    }
    /// Cuts the output when it has grown half as long again as `outputLimit`, so that output that keeps coming is
    /// cut once in a while rather than at every piece.
    mutating func trimOutput() {
        let bytes = output.utf8, half = Self.outputLimit / 2
        guard bytes.count > Self.outputLimit + half else { return }
        if !outputCut {
            var end = bytes.index(bytes.startIndex, offsetBy: half)
            while end.samePosition(in: output.unicodeScalars) == nil { end = bytes.index(before: end) }
            kept = bytes.distance(from: bytes.startIndex, to: end)
        }
        let head = bytes.index(bytes.startIndex, offsetBy: kept)
        var start = bytes.index(bytes.endIndex, offsetBy: -half)
        while start.samePosition(in: output.unicodeScalars) == nil { start = bytes.index(after: start) }
        output = String(output.unicodeScalars[..<head]) + Self.cut + String(output.unicodeScalars[start...])
        outputCut = true
    }
}

/// What changes of a tool call an engine passes on once the call has started. A nil field leaves that part as it is.
struct ChatToolUpdate: Equatable, Sendable {
    /// The tool that a call through another one is for, once that is known (Qwen Code's "tool_call").
    var name: String?
    var title: String?
    var kind: ChatToolCall.Kind?
    var status: ChatToolCall.Status?
    var diffs: [DiffModel]?
    var locations: [ChatLocation]?
    var denied: Bool?
    var stopped: Bool?
    var unanswered: Bool?
    /// When it began by the harness's own clock, where that says it: its word may come much later (`OutsideWatch`).
    var began: Date?
}

/// One step of the model's plan, from Claude Code's to-do list or Codex's plan.
struct ChatTodo: Equatable, Sendable {
    enum Status: Equatable, Sendable { case pending, active, done }
    var text: String
    var status: Status
}

/// Which agent asks, where the call that a question stands under doesn't tell.
enum ChatAsker: Equatable, Sendable {
    /// By its id in the chat's list (`ChatAgent`).
    case agent(String)
    /// One of the agents, and it isn't sure which.
    case unknown
}

/// The program asks whether it may do something.
struct ChatApproval: Equatable, Sendable {
    enum Option: String, Equatable, Sendable {
        /// This once.
        case once
        /// For as long as this chat runs.
        case session
        /// From now on: Claude Code keeps the rule in the project's `.claude/settings.local.json`, Codex in
        /// `~/.codex/rules/default.rules`, for every project.
        case always
        case deny
    }
    enum Resolution: Equatable, Sendable {
        case chosen(Option)
        /// Nobody answered: the turn was stopped, or the program went, first.
        case cancelled
    }
    /// The tool call it is about, when there is one.
    var tool: String?
    var kind: ChatToolCall.Kind
    /// One line about what it would do: "Run npm test", "Edit src/app.ts".
    var summary: String
    /// More of it, such as the whole command or the program's reason for asking.
    var detail: String?
    /// What the person can answer, in the order they are offered. Each program allows its own.
    var options: [Option] = [.once, .session, .deny]
    var resolution: Resolution?
    /// The harness's own ways of answering, with its words for them, where it has them (see `ChatApprovalChoice`).
    /// `options` are then the app's options they stand for.
    var choices: [ChatApprovalChoice] = []
    /// The one of `choices` the person took, by its id.
    var picked: String?
    /// The plan the model asks to start on, in Markdown, as Claude Code's ExitPlanMode asks. The card shows the plan,
    /// and its answers are a plan's: `session` starts on it accepting edits, `once` starts asking before edits, and
    /// `deny` keeps planning, with what the person wrote (see `ChatEngine.respond(to:with:saying:)`).
    var plan: String? = nil
    /// It asks to start, and no plan came with it. Claude Code sends what its own file of the plan holds, and nothing where
    /// that was not written or can't be read.
    var planless: Bool { plan.map { $0.allSatisfy(\.isWhitespace) } ?? false }
    /// What an answer that is remembered saves or lets through, in the harness's own words, one for each rule: Claude
    /// Code's `Bash(npm run:*)`, the words a command starts with for Codex. Empty where the harness says none.
    var rules: [String] = []
    /// The app allowed it by itself, as the chat is kept to its folder and in Don't Ask in This Folder.
    var unasked = false
    /// It is about a command that runs already, or has run and is to run once more.
    var runs = false
    /// It does nothing but set agents to work, whose own calls are asked about as any other: a workflow of Claude Code's.
    var starts = false
    var asker: ChatAsker?

    var pending: Bool { resolution == nil }
}

/// The program asks the person something, with answers to choose from or room for their own.
struct ChatQuestion: Equatable, Sendable {
    struct Choice: Equatable, Sendable {
        var label: String
        var detail: String?
    }
    /// One question of several asked together.
    struct Part: Equatable, Sendable {
        /// A word or two that stands for it.
        var header: String?
        var text: String
        var choices: [Choice] = []
        /// Whether more than one choice can be taken.
        var multiple = false
    }
    enum Resolution: Equatable, Sendable {
        /// What was answered to each part, in the order of `parts`: labels of choices, or the person's own words.
        case answered([[String]])
        /// The person wrote a reply of their own in the composer instead, which comes after it as their message. `with`:
        /// what they had ticked in each part, which went along.
        case said(with: [[String]])
        case cancelled
    }
    var parts: [Part]
    var resolution: Resolution?
    var asker: ChatAsker?

    var pending: Bool { resolution == nil }
}

/// Something the program or the app says about the chat rather than in it.
struct ChatNote: Equatable, Sendable {
    enum Level: Equatable, Sendable { case info, warning, error }
    /// A request that failed and is tried again.
    struct Retry: Equatable, Sendable {
        var attempt: Int
        var attempts: Int?
        /// Seconds until the next try.
        var delay: Double?
        /// When a usage limit that stops the requests ends.
        var resets: Date?
    }
    var level: Level
    var text: String
    var retry: Retry?
    /// A commit or a merge that the person made of the chat's work, with the next step.
    var git: GitLine?
    /// How long the chat was on its own, and why it stopped (`AwayWords.line`).
    var away: AwayRecord?
    /// The call of a command that still runs though its turn was stopped: the note has a Stop for it.
    var running: String?

    /// The app's own line of what was done with the chat. No record of a harness has it, so it is carried along.
    var lasts: Bool { git != nil || away != nil }

    /// It only tells, and needs nothing of the person: a mode that counts from the next message, a request that was tried again. In
    /// the middle of the work it goes with the steps. What is wrong, or asks for something, has a row of its own.
    var tells: Bool { running == nil && !lasts && (retry != nil && level != .error || level == .info && !text.contains("\n")) }
}

/// The program made the conversation shorter to fit the model's context window.
struct ChatCompaction: Equatable, Sendable {
    /// It did so by itself, rather than because the person asked.
    var automatic: Bool
    /// What the conversation took before, in tokens, when the program says it.
    var before: Int?
    var done: Bool
    /// It came to nothing: the conversation is as it was.
    var failed = false
    var came: Bool { done && !failed }
}

/// One entry of a turn.
struct ChatItem: Identifiable, Equatable, Sendable {
    enum Content: Equatable, Sendable {
        case user(ChatUserMessage)
        case assistant(ChatText)
        case thinking(ChatThinking)
        case tool(ChatToolCall)
        case plan([ChatTodo])
        case approval(ChatApproval)
        case question(ChatQuestion)
        case notice(ChatNote)
        case compaction(ChatCompaction)
    }
    /// The program's own id for it, or one the engine made. Unique in the chat.
    let id: String
    var content: Content
    /// The tool call of the agent that this came from, for what a subagent does inside the main conversation.
    var parent: String?
}

/// From one message of the person's to the end of what the program did about it.
struct ChatTurn: Identifiable, Equatable, Sendable {
    enum Stop: Equatable, Sendable {
        /// The model finished its answer.
        case endTurn
        /// The person stopped it, or the program went before it ended.
        case cancelled
        /// The answer reached the longest the model may write.
        case maxTokens
        case refusal
        /// It ended in an error, with the program's words for it when it gave any.
        case error(String?)
    }
    let id: String
    var items: [ChatItem] = []
    /// Nil while the turn runs.
    var stop: Stop?
    var usage: ChatUsage?
    /// What the turn changed in the project, file by file, when the program says it as a whole (Codex does).
    var diffs: [DiffModel] = []
    /// When it began and ended, where the harness's records say (`ChatEvent.time`): the row under a reply read from them
    /// shows it. This app's runs keep their own times (`ChatSessionController.seen`).
    var began: Date?
    var ended: Date?

    var open: Bool { stop == nil }
}

/// What an engine says has happened. `ChatTranscript.apply(_:)` adds each to what the chat shows.
///
/// Items are named by id. An event about an id the transcript does not have yet starts that item, so an engine never
/// has to announce one first, and an event about an id that is another kind of item is passed over.
enum ChatEvent: Equatable, Sendable {
    /// What the program says of itself as it starts, or later: the conversation's id, its model, its permission mode.
    /// A nil field leaves that as it was.
    case session(id: String?, model: String?, permission: ChatPermission?)
    /// The program has gone. `error` says why, when it ended in one.
    case ended(error: String?)

    /// A turn begins. Items that come while no turn is open begin one of their own.
    case turnStarted(id: String)
    case turnEnded(ChatTurn.Stop, usage: ChatUsage?)
    /// The turn's own reply is over, and the agents it set to work go on in the background: the turn stays open until they
    /// are done, and this says how they are. Nil once the main conversation is at work again.
    case crew(ChatCrew?)
    /// How one agent that the model set to work gets on, whole, each time something of it is new. Nothing for its words as they
    /// come: they are its own.
    case agent(ChatAgent)
    /// When the records say a step of the newest turn was: it began at the first, and ended at the last.
    case time(Date)
    /// The latest usage, while a turn runs or after it.
    case usage(ChatUsage)
    /// What the open turn has changed in the project, as a whole. It replaces what was said before.
    case turnDiff([DiffModel])

    /// The person's message, as the app sent it or the program repeated it. The same id again replaces it.
    case user(id: String, ChatUserMessage)
    /// The model didn't get that message after all, as its harness says only now: it leaves the chat and waits again. `kept`: it
    /// waits for the person, as it was given twice or nothing says whether it arrived; `why` tells which.
    case unsaid(id: String, kept: Bool, why: String?)
    /// More of the model's answer, added to the open item. An item that is whole already takes no more.
    case textDelta(id: String, String)
    /// The model's answer whole, which replaces what the pieces added up to.
    case text(id: String, String)
    case thinkingDelta(id: String, String)
    case thinkingSummaryDelta(id: String, String)
    /// Thinking whole. A nil summary leaves the one that came in pieces.
    case thinking(id: String, text: String, summary: String?)
    /// The model's message has ended. Whatever of it is still coming in never will: its text stops, and a tool call
    /// whose input is still open is an incomplete one.
    case messageStopped

    /// The model has begun to write a tool call. Again with the same id, it only renames it.
    case toolStarted(id: String, name: String, kind: ChatToolCall.Kind, title: String)
    case toolInputDelta(id: String, String)
    /// The input is all there: `input` whole, or nil for what came in pieces.
    case toolInput(id: String, String?)
    case toolUpdated(id: String, ChatToolUpdate)
    case toolOutputDelta(id: String, String)
    /// The call's result. A nil output keeps what came in pieces.
    case toolFinished(id: String, output: String?, failed: Bool)

    /// The plan as it is now. The same id again replaces it.
    case plan(id: String, [ChatTodo])
    case approval(id: String, ChatApproval)
    case approvalResolved(id: String, ChatApproval.Resolution)
    case question(id: String, ChatQuestion)
    case questionResolved(id: String, ChatQuestion.Resolution)
    /// Something to tell the person. A note with `retry` says that the program waits to try again. Without an id the
    /// transcript makes one.
    case notice(id: String?, ChatNote)
    case compaction(id: String, ChatCompaction)
    /// An event of a subagent's, which belongs to the tool call `parent` that started it.
    indirect case child(of: String, ChatEvent)
    /// What an agent does in a conversation of its own, by the harness's id of the agent. The chat's column has no part in it: it is for
    /// the page that shows the agent (`AgentWork`).
    indirect case work(of: String, ChatEvent)
    /// The commands the harness offers now, all of them: the list replaces the one said before.
    case commands([ChatCommand])
    /// The conversation's name, as the harness gave it or the person changed it.
    case title(String)
    /// The harness began a new conversation in the same program, as Claude Code does for /clear and Codex for a new
    /// thread: what came before is no longer the conversation. Its id, when the harness says it here.
    case cleared(session: String?)
    /// The harness said something the app does not know, by its name alone (see `ChatUnread`). Nothing shows of it.
    case unread(ChatUnread.Name)
    /// The Chat view can't follow the harness: it did not take the app's first request, where the engine learns of that
    /// only after its start has returned, as Claude Code's does.
    case unfollowed(ChatUnread.Loss)

    /// A piece of something that streams, of which many come one after another: words, thinking, a call's input or its
    /// output.
    var piece: Bool {
        switch self {
        case .textDelta, .thinkingDelta, .thinkingSummaryDelta, .toolInputDelta, .toolOutputDelta: true
        case .child(_, let inner), .work(_, let inner): inner.piece
        default: false
        }
    }
}
