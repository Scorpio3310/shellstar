import CryptoKit
import Foundation

/// A chat in Chat mode: what the Chat view shows of its conversation, and what it can ask of it. One to a chat, for as
/// long as the chat is in Chat mode (see `ChatSurface`).
///
/// It owns the run's engine, a new one for each run, and adds up what the engine says in a `ChatTranscript`. The turns
/// from before the run come first: read from the harness's own records (`ChatHistory`), or left by an earlier run. A
/// chat from the last time the app ran shows those without starting anything, and its harness starts with the next
/// message. Codex says a conversation's past turns again as it goes on with it, and those then take the place of the
/// ones read from its records.
///
/// It tells its chat how the run goes in the terms of a chat in its terminal (`Update`): what the program does, why a
/// turn stopped, its tokens and its tool calls, as a harness's hooks would say them.
@MainActor @Observable
final class ChatSessionController {
    enum Phase: Equatable {
        /// No program runs: the turns from before show, and the harness starts with the next message.
        case resting
        case starting
        case running
        /// The program has gone. The error says why, when it went by itself.
        case ended(error: String?)
    }
    /// What the chat hears of the run.
    enum Update: Equatable {
        /// A program is about to start.
        case starting
        /// It runs, and has said so.
        case started
        /// The conversation's id, as the program says it.
        case session(String)
        /// What it does now, in the terms of a chat in its terminal, and why a turn that stopped did.
        case activity(ChatActivity, reason: String?)
        /// How a turn ended that was held back until the project's check was over, with what the check's loop came to where
        /// that says more than the turn's own end (`ChatChecker.call`).
        case checked(ChatActivity, reason: String?, ChatCall?)
        /// The check passed when the person ran it again: what was told of its failure is over.
        case mended
        /// Tokens and a tool call's end, as a harness's hooks report them, with the model's context window where known.
        case report(HookReport, window: Int?)
        /// It has gone. An error says why, when it went by itself.
        case ended(error: String?)
        /// The conversation's name, as the harness gave it or the person changed it.
        case title(String)
        /// A message the person sent, for a chat that has no name yet: it is called by its first line until the harness
        /// names it, as Claude Code, Codex, Pi, Qwen Code and Oh My Pi do not in the Chat view.
        case prompted(String)
        /// The conversation was compacted, and what it took before is no more: the count waits for the harness's next.
        case compacted
        /// The model has read what it was told of its circles: what it did before counts no more.
        case afresh
        /// The conversation that the harness had begun is given up, and the next message begins another.
        case forgotten
    }

    /// The harness, by the app's id for it.
    let harness: String
    let folder: String
    /// The model the next run starts on, and the one the program says it runs on.
    private(set) var model: String
    /// How far the harness may go without asking.
    private(set) var permission: ChatPermission
    /// The conversation, by the harness's id for it. Nil until a new one has one.
    private(set) var session: String?
    /// The harness has the conversation written down, and the next program goes on with it by its id. Claude Code says
    /// a new conversation's id as it starts but writes its transcript only with the first message, and refuses to go on
    /// with one it has not ("No conversation found with session ID"): for a chat that came to the Chat view before
    /// then, the next program begins the conversation under the same id, until a message has gone.
    @ObservationIgnored var recorded = true
    private(set) var phase = Phase.resting
    /// What kept the last run from starting, where starting it again cannot help until it is put right.
    private(set) var setup: ChatSetupProblem?
    /// The Chat view can't follow the harness: its card says so at the conversation's end (see ChatUnread.swift). Nil once
    /// another turn begins, or the harness turns out to go on.
    private(set) var unfollowed: ChatUnfollowed?
    /// Whether the run is still followed, judged from what the engine says.
    @ObservationIgnored private(set) var following = ChatFollowing()
    /// The wait after a reply that may have ended its turn in a way the app does not know, and how long it is.
    @ObservationIgnored private var lull: Task<Void, Never>?
    @ObservationIgnored private var told = false
    @ObservationIgnored var lullLimit = Duration.seconds(60)
    /// The app remembers a harness that was lost (`HarnessUnread`).
    @ObservationIgnored var lost: @MainActor (ChatUnread.Loss) -> Void = { _ in }
    /// The turns from before this run.
    private(set) var earlier: [ChatTurn] = [] { didSet { earlierWeight = .of(earlier, harness: harness) } }
    @ObservationIgnored private var earlierWeight = ContextWeight()
    /// The turns the column showed before the harness said them again as it went on (`ChatCapabilities.replays`): what
    /// it says again may leave out some of what they had (see `carried`).
    @ObservationIgnored private var shown: [ChatTurn] = []
    /// The turns the chat showed before it went to its terminal, until the records are read (see `keep`).
    @ObservationIgnored private var kept: [ChatTurn] = []
    /// The same, until the harness has said the turns again: its calls have the ids they had live, which the records
    /// may not (an ACP agent's), so what the column showed of them goes back over its own (see `replayed`).
    @ObservationIgnored private var shownLeft: [ChatTurn] = []
    /// What the column showed of the turns that ended other than whole, kept across a quit (`KeptTurn`): a reply stopped
    /// part way, an error, the times. Never shown alone, only put over the turns the records or the harness say, each
    /// time they say them.
    @ObservationIgnored private(set) var marks: [ChatTurn] = []
    /// The turn that the column marks as the last from an earlier start of the app ("Earlier, from the last session").
    /// What this run of the app adds stands below the mark, however often the harness starts again meanwhile.
    private(set) var seam: String?
    /// The earlier turns were read from the harness's records.
    private(set) var restored = false
    /// The last turn read from the records, while there is one.
    var restoredTurn: String? { restored ? earlier.last?.id : nil }
    /// The turn whose end the person has had in view, once it was over (`ChatBelow`). It stays that one when the chat comes back
    /// from its terminal, and when its harness says the turns again under other names.
    var endSeen: String?
    /// The same, and the last turn of the records, which is no news either.
    var knownEnd: String? { restoredTurn.flatMap { $0 == turns.last?.id ? $0 : nil } ?? endSeen }
    /// The last turn that ended in this run of the app, as its harness said it then and not again as it goes on. Aster acts out no
    /// other's end.
    private(set) var endedHere: String?
    /// The turn whose tick Aster has had before the person's eyes for long enough (`AsterTick`). Not the row's mark, which goes as
    /// soon as the app comes to the front.
    var tickSeen: AsterSeen?
    /// This run's.
    private(set) var transcript: ChatTranscript
    /// The harness's records have been read, or there was nothing to read.
    private(set) var loaded = false
    /// A line for the person over the conversation, such as what a move from the terminal costs. It goes once the next
    /// reply begins, or the turn after it has ended.
    private(set) var notice: String?
    /// The id of the last line that a commit or a merge left: that one has the next step.
    private(set) var gitLine: String?
    /// Why the chat did not do what the person last asked of it, for the line under the chat. It goes with its reason: once
    /// the chat does what is asked next, its harness starts, as when the folder is trusted, or the turn it was in the way
    /// of is over.
    private(set) var refusal: String?
    @ObservationIgnored private var beforeShell: String?
    /// What the person is writing. The browser's Point at Element adds to it, as it types into a terminal.
    var draft = "" {
        didSet {
            if draft.isEmpty { inserted = nil }
            guard !handing else { return }
            if draft.isEmpty { if !oldValue.isEmpty { ChatComposerKeys.emptied(of: oldValue) } } else { WritingField.show(self) }
        }
    }
    /// The kept prompt that was written into the field, as it was written. The `/` list stays closed over it.
    @ObservationIgnored var inserted: String?
    /// The draft begins with the `/name` that a kept prompt's own text begins with: it calls no prompt again, or one that names
    /// itself could never be sent.
    var quotes: Bool {
        guard let inserted, let own = ChatSlashMenu.split(inserted)?.name else { return false }
        return ChatSlashMenu.split(draft)?.name == own
    }
    @ObservationIgnored private var handing = false
    /// What is written goes to another conversation, which has the same field on the project's page: the words stay in it. Taken
    /// out of the field here, they would be gone from the other one too.
    func handOver() -> String {
        handing = true
        defer { draft = ""; handing = false }
        return draft
    }
    /// The files to send with it.
    var attachments: [ChatAttachment] = []
    /// The field that is open on a line in Review (ChatLineNote.swift).
    var noting: ChatNoting?
    /// A panel over the composer asked for from outside it, such as the model's from the small-context note: the
    /// composer opens it and puts the request away (`ChatComposer`).
    var requestedPanel: ChatPanel?
    /// Why something the person added could not be, under the attachments until the next is added (ChatAttachment.swift).
    var attachmentNote: String?
    /// Whether the model takes pictures, as the engine's model list says. Pictures go to one that does not as their paths.
    var vision = ChatVision.unknown
    /// What the person sent while a turn ran, oldest first: it goes once the turn has ended (see `queue`), and what waits
    /// for the engine once it is the chat's turn (see ChatTurns.swift).
    var queued: [ChatQueuedMessage] = [] {
        didSet {
            if queued.allSatisfy(\.kept) { waitsNoMore() }
            settleWay()
        }
    }
    /// The message that stands in the conversation and that the harness has not said yet, from Return on (ChatWay.swift).
    var way: ChatWay?
    /// What waits is on its road to the harness: the program starts for it, or it is about to (`proceed`). No second one goes beside it.
    @ObservationIgnored var proceeds = false
    @ObservationIgnored var booked = false
    /// The conversation is at something else that has the next turn: it goes back to an earlier message, or is compacted.
    @ObservationIgnored var aside = false
    /// The rows of the messages the person had back while they were on their way.
    @ObservationIgnored var givenBack: Set<String> = []
    /// What the engine said of the harness before the message was in its turn (`comesEarly`).
    @ObservationIgnored var early: [ChatEvent] = []
    /// What the queue waits for while another chat, or the benchmark, has the engine. Nil while it does not.
    var held: ChatHeld? {
        didSet {
            if held != oldValue { meter.stands(held) }
            if held == nil, oldValue != nil { way?.began = Date() }
        }
    }
    /// The chat's place in its engine's line. Nil for a chat whose messages never wait.
    @ObservationIgnored var line: ChatLinePlace?
    /// How long a command that waited has to begin a turn, before what stood behind it goes.
    @ObservationIgnored var commandLull = Duration.seconds(3)
    /// The message sent last, until the model has answered it or its turn has ended. A program that goes before then
    /// gives it back to the composer (see `giveBack`).
    @ObservationIgnored var unanswered: ChatUserMessage?
    /// The message that has left the composer or the queue and that the harness's side has not said yet. Undo's picture and
    /// the files' copies come first, and Codex says a message only once its server has named the turn: in between it would
    /// show nowhere. The column has it at its end (`said`).
    var underway: ChatUserMessage? {
        didSet {
            if underway != nil, oldValue == nil { underwayAt = Date() }
            if underway == nil { settleWay() }
        }
    }
    @ObservationIgnored private(set) var underwayAt = Date()
    /// The parts of the chat's changes the person took back, by `ChatRevert.key`: they are left out of its changes.
    /// The ones of files that the pictures have are `ChatTaken`'s.
    var reverted: Set<String> = [] { didSet { taken = ChatTaken(reverted) } }
    @ObservationIgnored private(set) var taken = ChatTaken()
    /// The list of the chat's changes as it was last made (`standing`).
    @ObservationIgnored var changeList: ChatListed?
    /// The files the person took changes back from since the last message, by their paths in the project: the next
    /// message tells the harness, which would otherwise go on from the files as it left them (see `ChatRevert.told`).
    var untold: [String] = []
    /// The servers that ended with its programs as something was switched on, and what that was. The harness is told with the
    /// next message (`EndedServers`).
    @ObservationIgnored var endedServers: (ports: [Int], what: String)?
    /// Which of the turns can be undone, and what their cards say of it (ChatUndo.swift).
    @ObservationIgnored let undo: ChatUndo
    /// The messages that are to be read after a step are on their way into the turn (ChatMidway.swift).
    @ObservationIgnored var giving: Task<Void, Never>?
    /// The message whose time the person is choosing: it stays here until they have.
    @ObservationIgnored var choosing: UUID?
    /// What the chat's commands change outside the project.
    @ObservationIgnored let outside: OutsideWatch
    /// A message that has left the field or the queue and is nowhere else yet, while the conversation goes back or its files are fetched: a quit
    /// in between keeps it.
    @ObservationIgnored var between: ChatQueuedMessage?
    /// A queued message the person chose to send now: it goes as soon as the turn it stopped has ended.
    var jumping: ChatQueuedMessage?
    /// The waiting messages that were read in the turn that runs, by the engine's ids: one may turn out not to have been (`unsaid`).
    @ObservationIgnored var readNow: [String: ChatQueuedMessage] = [:]
    /// The app is on its way out and has written down what waits here: nothing of it is given to the harness any more.
    @ObservationIgnored var leaving = false { didSet { if !leaving, oldValue { give() } } }
    /// A count of the messages the person sent themselves, from the composer or with Send Now: the column goes to its
    /// end for each. A turn that begins by itself, as a queued message's at a turn's end, leaves the column where the
    /// person reads, unless it keeps to its end.
    var sends = 0
    /// How many of those were a message that waited already, sent on with Send Anyway: no words of the person's own.
    @ObservationIgnored var passes = 0
    /// The chat is on its own (AwayRunner.swift). What has to be before its next message, and why it must not go, asked once its
    /// program is there; whether the queue stays after a turn that failed; and that the next message of the person's says that nobody
    /// can answer.
    @ObservationIgnored var mayStart: (@MainActor () async -> String?)?
    @ObservationIgnored var staysAfterFailure: (@MainActor () -> Bool)?
    @ObservationIgnored var tellsAlone = false
    /// The app stops the turn that runs to start it again: nothing of the queue goes, and nothing comes back to the composer.
    @ObservationIgnored private(set) var cutting = false
    /// The person's Stop ended the last turn, or came as it ended: nothing of the queue goes by itself then.
    @ObservationIgnored var wasStopped = false
    /// The queue was kept at the last turn's end, and waits for the app to have the chat go on.
    @ObservationIgnored var holdsBack = false
    /// The line of a time away before there is a turn to put it under (`note(away:)`).
    private(set) var awayLine: ChatNote?
    /// The first of the messages sent while the program started has gone, and its turn has not ended: the others wait
    /// for it in the queue (see `submit`).
    @ObservationIgnored var opening = false
    /// The reasoning efforts the engine offers for the model, least first, and the one chosen. Empty while it offers none.
    private(set) var efforts: [String] = []
    private(set) var effort: String?
    /// The panels of the field: the model's, with its engine and the efforts.
    let panels = ChoicePanels()
    /// What the harness says of its effort now (`ChatEffort.choices`).
    private(set) var effortStanding = ChatEffort.Standing()
    /// Whether a model thinks, as far as anything says: some harnesses' levels go by it (`ChatEffort.Owns`).
    @ObservationIgnored var thinks: @MainActor (_ model: String) -> Bool? = { _ in nil }
    /// The levels its harness has with the model, as far as that is certain before its program has said them.
    private var knownEfforts: [String]? { owns.levels(harness, model, thinks: thinks(model)) }
    /// It is known that there are none with this model.
    var lacksEfforts: Bool { efforts.isEmpty && (engine == nil || !offerSaid ? owns.lacks(harness, model, thinks: thinks(model)) : true) }
    /// The program that runs has said what it has.
    private(set) var offerSaid = false
    /// Before the program has said which efforts there are, also while it starts, they are the ones it said last where those hold
    /// for the model. Where nothing did, as in a chat from before the app kept them, the one it will begin with stands alone.
    var effortChoices: [ChatEffort.Choice] {
        let waits = efforts.isEmpty && (engine == nil || !offerSaid)
        if waits, let known = knownEfforts {
            return ChatEffort.choices(known, chosen: effort ?? owns.own(harness, model), standing: .init(own: owns.own(harness, model), returns: true))
        }
        if waits, let effort {
            return [ChatEffort.Choice(id: effort, title: ChatEffort.title(effort), on: true, usual: effort == effortStanding.own)]
        }
        return ChatEffort.choices(efforts, chosen: effort, standing: effortStanding)
    }
    /// Its program is on its way up and can't be asked for another one yet.
    var effortWaits: Bool { phase == .starting }
    /// What the harnesses said their own efforts are.
    private let owns: ChatEffort.Owns
    /// Ultracode as the harness says it now (`ChatEngine.ultracode`).
    private var ultracodeSaid: Bool?
    /// As it was turned on or off in this chat, in the menu or by a command. Each start of the program begins so. Nil: never.
    private(set) var ultracodeChosen: Bool?
    /// Whether it is on, for the panel and the button. Nil where it is not to be had, and until a program has said that it is: this
    /// chat's, or before that one runs an earlier one's with the model. A chat that will begin with it says so before, as after a quit.
    var ultracode: Bool? { ultracodeSaid ?? (engine != nil ? nil : ultracodeChosen == true ? true : owns.splits(harness, model) ? false : nil) }
    /// The modes the harness offers in its own words, and its models on the chat's engine, as the engine said them last
    /// (see ChatOptions.swift). No modes for a harness the app has its own words for.
    private(set) var modes: [ChatModeOption] = []
    private(set) var models: [ChatModelOption] = []
    /// What the harness can do here: as the app knows it until the program has said.
    private(set) var capabilities: ChatCapabilities
    /// What the Chat view has open: the tool call looked at, thinking, a turn's changes.
    var folds = ChatFolds()
    /// The commands the engine said last, kept from one run to the next.
    private(set) var listed: [ChatCommand]?
    /// The commands each harness said last in each folder, for a chat whose program has not run yet.
    static var remembered: [String: [ChatCommand]] = [:]
    /// What the app knows of a harness's commands without its program: Codex's are the app's own, and its prompt files; of
    /// the others the one that writes the project's instructions.
    static func offline(_ harness: String) -> [ChatCommand] {
        if harness == "codex" { return ChatCommand.codex + ChatCommand.codexPrompts(in: CodexAppServerEngine.prompts) }
        return ChatCommand.instructions[harness].map { [ChatCommand(name: "init", description: "Write \($0) for this project", kind: .prompt)] } ?? []
    }
    /// The run's hooks that wait for the person's trust before the harness runs them (`ChatEngine.hooksToReview`): the
    /// card over the composer asks. Nil while none wait, once the person has answered, and while no program runs.
    private(set) var hookTrust: ChatHookTrust?
    /// The folder waits for the person's trust before the harness starts in it here (see ChatFolderTrust.swift): the
    /// card over the composer asks, and nothing runs until Trust and Continue. Nil while nothing waits.
    private(set) var folderTrust: ChatFolderTrust?
    /// Says whether to ask about the folder before the harness starts, and keeps a yes: the app's (`ChatFolderGate`).
    /// Nil asks nothing, as for the checks' chats.
    @ObservationIgnored var gate: ChatFolderGate?
    /// A project's page holds the chat, which has not begun (see ProjectDraft.swift). What would start its program asks
    /// the page instead: nothing runs before the chat is in the window's list. Nil for every other chat.
    @ObservationIgnored var page: (@MainActor () -> Void)?
    /// What the chat can read while it is kept to its folder: a file from elsewhere is copied to where it can as its
    /// message goes (LooseFiles.swift). Nil copies nothing.
    @ObservationIgnored var keptTo: @MainActor () -> KeptFiles? = { nil }
    /// What a ref or a tab of the chat's browser is called on its page (`BrowserHub.name`).
    @ObservationIgnored var naming: @MainActor (_ ref: String) -> String? = { _ in nil }
    /// The copies made for the chat, by the files' own paths, and those the conversation has yet to tell of.
    @ObservationIgnored var copies: [String: LooseFiles.Copy] = [:]
    @ObservationIgnored var toldOf: [(name: String, copy: String)]?
    /// Why the program can't start as the chat is to run, asked before each start (`ChatModeHost.startRefusal`).
    @ObservationIgnored var startRefusal: (@MainActor () async -> String?)?
    /// What the harness fetches before it answers, in words, where it does, said once a start takes `fetchLull` (see `AcpHarness.fetching`).
    @ObservationIgnored var fetching: (@MainActor () -> String?)?
    @ObservationIgnored var fetchLull = AcpHarness.fetchLull
    @ObservationIgnored private(set) var fetchSaid: String?
    /// The run began a conversation, and goes on with none.
    @ObservationIgnored private(set) var startedNew = false
    /// When the turn that runs began, for the line under it. Nil while no turn runs.
    var turnBegan: Date?
    /// How long the model thought, by the thinking's id, for "Thought for 9 s". Thinking read from the records has none.
    var thought: [String: TimeInterval] = [:]
    /// When each thinking that still comes in began.
    @ObservationIgnored private var thinkingSince: [String: Date] = [:]
    /// How the turns go for a slow local model: their phases and figures (see ChatTurnMeter.swift).
    let meter = ChatTurnMeter()
    /// Asks the engine what it does while a turn waits, for why it was slow.
    @ObservationIgnored private(set) lazy var watch = ChatTurnWatch(meter)
    /// The checks on what a local model gets wrong (see ChatChecks.swift).
    @ObservationIgnored private var checks = ChatChecks()
    /// The project's check after each turn (see ChatChecker.swift). Nil where the app set none, as in the checks' chats.
    var checker: ChatChecker?
    /// Makes one, for a conversation that begins anew.
    @ObservationIgnored var checking: @MainActor () -> ChatChecker? = { nil }
    /// How the last turn ended, while that waits for its check to be over.
    @ObservationIgnored private var heldBack: (activity: ChatActivity, reason: String?)?
    /// The turn is over, and its end is not told yet: the project's check runs.
    var holdsEnd: Bool { heldBack != nil }
    /// When the person's messages and the model's words of this app's runs came, by their ids, and when each turn
    /// ended, by the turn's: for the time beside them. What was read from the records has none.
    var seen: [String: Date] = [:]
    /// How long each turn of this app's runs took, by its id.
    var took: [String: TimeInterval] = [:]
    /// How often the person was led to the card that asks them, by the bell or the chat's row: the column goes to it.
    private(set) var leads = 0
    func lead() { if question != nil { leads += 1 } }
    /// The card the person is asked with, by its item: the first where several wait, which has the keys.
    var question: String? { transcript.pendingApproval?.id ?? transcript.pendingQuestion?.id }
    /// The person's earlier message that is being written again in the composer: sending goes back to before it (see
    /// ChatRewind.swift).
    var editing: ChatEdit?
    /// The find bar over the conversation, and what it looks for.
    var find = ChatFind()
    /// Where a search inside the chats found the words: the column goes there once the turns are read, and forgets it.
    var sought: ChatSpot?
    /// The conversation was opened from such a search, to be read.
    var fromSearch = false
    /// What the person wrote beside an answer, by the approval's id: what to change in a plan.
    var feedback: [String: String] = [:]
    /// What is chosen and written on a question's card that waits, and the mode chosen on a plan's, by their ids. A look at
    /// another chat takes the cards away, and these stay, as the draft does (see `form(of:_:)`).
    var forms: [String: ChatAnswers] = [:]
    var starts: [String: ChatApproval.Option] = [:]
    /// How full the context was when the person put its strip away.
    var contextPutAway: Double?
    /// What the last engine could take back of the conversation, and before any ran, what the harness can.
    private(set) var rewinding: ChatRewinding

    /// The chat that this controller is for listens here.
    @ObservationIgnored var heard: (Update) -> Void = { _ in }
    @ObservationIgnored private let make: @MainActor (ChatStart) throws -> any ChatEngine
    @ObservationIgnored private var engine: (any ChatEngine)?
    /// Whether the run's program has started: true once it has, false when it could not.
    @ObservationIgnored private var starting: Task<Bool, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// What has to be over before a program may start: the chat's terminal and what it ran, which wrote to the same
    /// conversation. Two programs on one conversation lose each other's messages.
    @ObservationIgnored private var hold: Task<Void, Never>?
    /// Keep to This Folder for the chat: the app fills it in (`PickerState.keeping`).
    @ObservationIgnored var keeping = ChatKeeping()
    /// What the fence kept each of this app's turns out of, by the turn's id.
    private(set) var keptOut: [String: [Fence.Refusal]] = [:]
    /// The program is being ended to start again (see `restart`). A message waits for the next one.
    @ObservationIgnored private var restarting: Task<Void, Never>?
    /// What the person queued goes on after that start, and not back into the composer: no turn was cut short for it.
    @ObservationIgnored private var keepsQueue = false
    /// What is to be done before the next message goes, once no turn runs: the program starts again with switches that waited
    /// for the reply's end (see `NetworkWait`). Messages of the queue wait for it too.
    @ObservationIgnored var beforeNext: (@MainActor () async -> Void)?
    /// Has the engine take up the chat's model where it runs another or none, as Splash may. Says why it could not. Nil on an engine that sees
    /// to that by itself (`ChatModeHost.model`).
    @ObservationIgnored var brings: (@MainActor () -> (@MainActor () async -> String?)?)?
    /// The conversation is being moved here from its terminal (see `arrive`). A message waits for its turns.
    @ObservationIgnored private var arriving: Task<Void, Never>?
    @ObservationIgnored private var left = false
    /// How long `end` waits for a program and what it says last. The program itself is killed after two seconds.
    @ObservationIgnored var patience = Duration.seconds(8)
    @ObservationIgnored private var runs = 0
    /// When the first of them began, and whether the conversation was cleared since: which of the turns that are read only then
    /// come before it (`late`).
    @ObservationIgnored private var firstRun: Date?
    @ObservationIgnored private var cleared = false
    /// Whether a program of the conversation has started since the app did. One whose every start failed has not.
    @ObservationIgnored private(set) var everStarted = false
    @ObservationIgnored private var state = ChatRunState()
    /// Pieces that have come and are not taken yet, with when they came, and the wait until they are (see `hear`).
    @ObservationIgnored private var waiting: [(event: ChatEvent, came: Date)] = []
    @ObservationIgnored private var taking: Task<Void, Never>?
    @ObservationIgnored private var takenAt = ContinuousClock.now
    /// The finished turns' blocks, for the column.
    @ObservationIgnored let blocks = ChatBlock.Kept()
    /// How tall the column's rows are, and which of them are built (ChatRows.swift).
    @ObservationIgnored private(set) var rows = ChatRowTable()
    /// Where the column stood as the chat went to its terminal: it opens there again (see `ChatLeft`).
    @ObservationIgnored var stood: ChatRowTable.Place?
    /// The matches of what find looks for, for the column.
    @ObservationIgnored let found = ChatFinding.Kept()
    /// Codex is saying the conversation's past turns again, which the chat has heard of already.
    @ObservationIgnored private var replaying = false
    /// What it has said of them so far. Nobody sees it come: the turns the column has stay as they are until all of it is there,
    /// and then it takes their place at once (`adopt`). Else a finished chat ran before the person's eyes from its first message
    /// on, with a Stop button, each time its harness started again.
    @ObservationIgnored private var again: ChatTranscript?
    @ObservationIgnored private var agentsAgain = ChatAgents()
    /// What the app itself wrote under the turns meanwhile, which goes under the ones said again too.
    @ObservationIgnored private var meanwhile: [ChatEvent] = []
    /// Shows what was said again where the program goes quiet before it is there, and the column has nothing else.
    @ObservationIgnored private var quietAgain: Task<Void, Never>?
    @ObservationIgnored var patienceAgain = Duration.seconds(2)
    /// The harness says the conversation again, and the column has nothing of it to show yet.
    private(set) var rereads = false
    /// Which of the turn's calls ran side by side.
    @ObservationIgnored private var order = StepOrder()
    /// It is at it: the turns here are not all of them yet.
    private(set) var repeating = false
    /// How many of the engine's events this run has taken in (`ChatEngine.eventCount`).
    @ObservationIgnored private var heardCount = 0
    /// The turns said again were matched with what the column and Undo know of them (`replayed`), with the ones the column showed
    /// before: once more, should one come after that.
    @ObservationIgnored private var matched: (shown: [ChatTurn], left: [ChatTurn])?
    @ObservationIgnored private var matching: Task<Void, Never>?
    /// The chat's changes as they were last known whole.
    @ObservationIgnored private var steady: ChatListed?
    /// The list for the strip: while the harness says the turns again, or Undo looks them up, the last one that was whole, so
    /// that no number of half the turns shows. Nil when there was none yet.
    var steadyChanges: ChatListed? {
        if repeating || transcript.openTurn == nil && undo.ending.isEmpty && !undo.known { return steady }
        steady = allChanges
        return steady
    }
    /// When the engine last said anything.
    @ObservationIgnored private(set) var heardAt = ContinuousClock.now
    /// What the counts since this chat is open here told of it, for the model `counting`.
    @ObservationIgnored private var ledger = ContextLedger()
    @ObservationIgnored private var counting = ""
    /// What of the context is not the conversation, since a request was first counted here (see `ContextBase`).
    var contextBase: ContextBase? {
        var base = ledger.base
        base?.model = counting
        return base
    }
    /// The harness has compacted the conversation, and nothing has counted it since.
    var awaitsCount: Bool { compacted && ledger.base != nil }
    /// Whether the model's thinking stays in a turn's next prompts, and in the next turns', as far as the counts told it.
    var thinkingStays: String { "\(ledger.staysInTurn.map { $0 ? "in the turn" : "not in the turn" } ?? "?"), \(ledger.staysAfter.map { $0 ? "after it" : "not after it" } ?? "?")" }
    /// What the model's thinking takes of the newest count, beside a system prompt and tools of `fixed`.
    func thinking(beside fixed: Int) -> Int { ledger.thinking(beside: fixed) }
    /// When the newest count came.
    @ObservationIgnored private(set) var countedAt: Date?
    /// The conversation as it was at the newest count, and of that what is not in the context any more, where the harness compacted and
    /// didn't say so.
    @ObservationIgnored private var newest: (weight: ContextWeight, message: String?)?
    @ObservationIgnored private var gone = ContextWeight()
    /// It was compacted, and no request has been counted since.
    private var compacted = false
    /// The conversation begins anew for a count: a compaction, or a cleared conversation. What was counted before says
    /// nothing of the messages after.
    @ObservationIgnored private(set) var contextEpoch = 0
    /// The ended runs' newest tokens, or the records'.
    @ObservationIgnored private var before: ChatUsage?
    @ObservationIgnored private var stopping = false
    /// The run's key for the fingerprints of its tool calls (see `HookStep`). It is never kept.
    @ObservationIgnored private var key = SymmetricKey(size: .bits256)
    /// The person said Not Now to the hooks: the card does not come back while the chat is in Chat mode.
    @ObservationIgnored private var hooksPutOff = false
    /// The harness's records were read and had nothing of the conversation, or there were none to read.
    @ObservationIgnored private(set) var unread = false
    /// Why another program writes the conversation by this id now, here or outside the app (see `OpenChats.writing`),
    /// asked before each message goes. Nil when nobody else does.
    @ObservationIgnored var writers: (@MainActor (_ session: String) -> String?)?
    /// The harness goes on with the conversation under another name of its own.
    @ObservationIgnored var movedOn: (@MainActor (_ from: String, _ to: String) -> Void)?

    init(harness: String, folder: String, model: String, permission: ChatPermission? = nil, session: String? = nil,
         copies: UndoKeeper = .shared, owns: ChatEffort.Owns = .shared, make: @escaping @MainActor (ChatStart) throws -> any ChatEngine) {
        self.harness = harness
        meter.clock.inOrder = harness == "claude"
        self.folder = folder
        self.model = model
        let permission = permission ?? Self.standard(harness)
        self.permission = permission
        self.session = session
        self.make = make
        self.owns = owns
        undo = ChatUndo(harness: harness, folder: folder, keeper: copies)
        undo.session = session
        outside = OutsideWatch(harness: harness, folder: folder)
        capabilities = .standard(harness)
        modes = Self.modes(harness)
        rewinding = ChatRewinding.standard(harness)
        transcript = ChatTranscript(session: ChatSession(id: session, harness: harness, folder: folder, model: model, permission: permission))
        undo.undone = { [weak self] in self?.checker?.undone() }
        outside.tell = { [weak self] in self?.undo.outside($0, missing: $1, in: $2) }
    }

    /// How far a harness goes without asking until the person says otherwise: as each does in its terminal.
    static func standard(_ harness: String) -> ChatPermission { harness == "codex" ? .auto : .ask }
    /// The modes the harness offers in its own words, as far as the app knows them before its program has said: an ACP
    /// agent's, and Pi's, which the app's extension gives it. None for Claude Code and Codex, which the app has its own
    /// words for.
    static func modes(_ harness: String) -> [ChatModeOption] {
        harness == "pi" ? PiChat.modes : AcpHarness.modes(harness)
    }

    // MARK: What the Chat view shows

    /// Every turn of the conversation, the ones from before first. Each has an id of its own in the chat.
    var turns: [ChatTurn] { Self.joined(earlier, transcript.turns) }
    /// The turn that runs, by its id among them: one of the turns from before may have the id that the program gave it.
    var openTurn: String? { transcript.openTurn == nil ? nil : turns.last?.id }
    /// The same with the message that is on its way to the harness, or waits for it to start, as a turn of its own, where it will stand.
    var said: [ChatTurn] {
        turns + (ownTurn.map { [$0] } ?? [])
    }
    var items: [ChatItem] { turns.flatMap(\.items) }
    /// A new conversation: nothing was said in it, here or in its records.
    var fresh: Bool { !recorded && earlier.isEmpty && transcript.turns.isEmpty }
    /// Nothing but its first message, so its context has nothing to speak of until the first reply counts it. The bar's figures stay where they are.
    var unfilled: Bool { fresh || startedNew && earlier.isEmpty && transcript.turns.count == 1 && !compacted }
    var status: ChatSession.Status {
        switch phase {
        case .resting: .idle
        case .ended(let error): .ended(error: error)
        case .starting, .running: transcript.session.status
        }
    }
    var running: Bool { phase == .running }
    /// A program runs, or is on its way.
    var active: Bool { engine != nil }
    var pendingApproval: (id: String, approval: ChatApproval)? { transcript.pendingApproval }
    var pendingQuestion: (id: String, question: ChatQuestion)? { transcript.pendingQuestion }
    /// The newest request's tokens. The window an earlier run or the records said stands while this run has said none.
    var usage: ChatUsage? {
        guard var usage = transcript.usage else { return before }
        if usage.window == nil { usage.window = before?.window }
        return usage
    }
    /// What the conversation is made of since it began or was last compacted, for what fills the context.
    var weight: ContextWeight { weight(beside: ledger.base?.fixed ?? 0) }
    /// The same beside a system prompt and tools of `fixed`: with what a compaction kept from before, and the first message as long as it
    /// was counted, whatever the estimate of its text says.
    func weight(beside fixed: Int) -> ContextWeight {
        var all = (whole - gone).floored
        all.summary += ledger.kept(beside: fixed) * ContextReport.charactersPerToken
        all.user = max(all.user / 3, all.user + ledger.owed(beside: fixed) * ContextReport.charactersPerToken)
        return all
    }
    private var whole: ContextWeight { transcript.compactions > 0 ? transcript.weight : earlierWeight + transcript.weight }
    /// A request was counted: the first one tells the system prompt and the tools from the conversation, and the first after a
    /// compaction what that left of it (`ContextLedger`).
    private func counted(_ usage: ChatUsage, at date: Date) {
        guard let context = usage.context, context > 0 else { return }
        // What a harness says right after a compaction is what it thinks is left: Claude Code's and Goose's is without the system prompt, and Pi's is of no
        // request. The next request counts.
        if compacted, let base = ledger.base, context < base.fixed || harness == "pi" && usage.prompt == nil { return }
        countedAt = date
        if counting != model { (ledger, counting) = (ContextLedger(), model) }
        let last = ContextWeight.newest(transcript.turns, late: harness == "codex", harness: harness)
        // What came along with the messages matters only for telling the system prompt apart. Codex, OpenCode and Pi get a file's path alone.
        let known = ledger.base?.sure == true, pathsAlone = ["codex", "opencode", "pi"].contains(harness)
        let sent: [ChatUserMessage] = known ? [] : turns.flatMap(\.items).compactMap { if $0.parent == nil, case .user(let message) = $0.content { message } else { nil } }
        let blind = sent.contains { $0.attachments.contains { $0.kind != .element && !$0.blind && $0.length.characters == nil && !(pathsAlone && $0.kind == .file) } }
        // Its records say that it was compacted before this run.
        let before = !known && transcript.compactions == 0 && earlier.contains { $0.items.contains { if case .compaction(let compaction) = $0.content { compaction.came } else { false } } }
        func count() -> ContextLedger.Count {
            let all = (whole - gone).floored, tokens = ContextReport.tokens, texts = max(0, all.bytes - last.reply.bytes)
            return .init(context: context, prompt: usage.prompt, text: tokens(texts), reply: tokens(last.reply.bytes - last.reply.results), thought: tokens(last.reply.thinking),
                         turn: tokens(last.turn), past: tokens(max(0, all.thinking - last.turn - last.reply.thinking)), fresh: newest.map { $0.message != last.message } ?? false,
                         blind: blind, begins: sent.count == 1, alone: texts <= all.user, compacted: compacted || before)
        }
        var said = count()
        // Said beside a count without the reply it is the reply's own; a turn's sum, as Claude Code's at its end, says nothing of one.
        if usage.prompt == context, let output = usage.output { ledger.hear(output: output, of: said.reply, thought: said.thought) }
        guard compacted || !ledger.repeats(said) else { return }
        // Copilot CLI and Goose compact by themselves and don't say so: the conversation is then much smaller from one count to
        // the next, and what is in it is what came between the two, and what was kept of the rest.
        // Codex does say so, and sends less of long outputs than it shows.
        if !compacted, harness != "codex", let newest, ledger.fell(said) {
            (gone, compacted) = (newest.weight, true)
            said = count()
        }
        if compacted { ledger.restart() }
        ledger.take(said)
        newest = (whole, last.message)
        compacted = false
    }
    /// The `/` menu's commands: the harness's, as its engine said them last, with the app's own panels and what only
    /// the terminal has (see `ChatCommand.menu`). Before a program has run, the ones a chat of the same harness in the
    /// same folder had, or what the app knows without one.
    var commands: [ChatCommand] {
        // On a project's page there is no conversation yet for the app's panels to show, and no terminal to go to.
        let every = everyCommand
        return page == nil ? every : every.filter { [.engine, .prompt, .skill].contains($0.kind) }
    }
    var everyCommand: [ChatCommand] {
        let key = harness + "\u{0}" + folder
        if let listed { return ChatCommand.menu(engine: listed, harness: harness, can: capabilities) }
        if let kept = Self.remembered[key] { return ChatCommand.menu(engine: kept, harness: harness, can: capabilities) }
        let known = Self.offline(harness)
        Self.remembered[key] = known
        return ChatCommand.menu(engine: known, harness: harness, can: capabilities)
    }
    /// The last message the person sent in the conversation.
    var lastMessage: String? {
        for turn in turns.reversed() {
            for item in turn.items.reversed() where item.parent == nil {
                if case .user(let message) = item.content, !message.text.isEmpty { return message.text }
            }
        }
        return nil
    }
    /// ↑ in an empty composer: it is there again, to be sent as a new one. Its notes are chips again, and what the app put after it
    /// isn't the person's. False where nothing was sent.
    func writeLastAgain() -> Bool {
        guard let last = lastMessage.map({ ChatUndo.parted($0) }) else { return false }
        draft = last.text
        attachments = last.onLines.map { ChatAttachment($0) }
        return true
    }
    /// The engine, while its program runs: the panels ask it for what they show.
    var runningEngine: (any ChatEngine)? { phase == .running ? engine : nil }
    /// The person's message of the turn that runs, while nothing came of it yet but the message itself.
    var wordless: ChatUserMessage? {
        guard !replaying, let turn = transcript.openTurn, bare(turn), let asked = prompt(of: turn.id), !AwayWords.isOne(asked.text), !CheckMessage.isOne(asked.text) else { return nil }
        return asked
    }
    /// The model's newest plan.
    var plan: [ChatTodo]? {
        for turn in turns.reversed() {
            for item in turn.items.reversed() where item.parent == nil { if case .plan(let todos) = item.content { return todos } }
        }
        return nil
    }
    /// What the line under the chat says of the conversation, as it reads it from the records for a chat in its terminal.
    var facts: ChatFacts? {
        guard usage != nil || effort != nil else { return nil }
        return ChatFacts(model: transcript.session.model, effort: effort.map { effortStanding.now ?? $0 } ?? "", tokens: usage?.context ?? 0)
    }
    /// The turns that changed files, oldest first, with what each changed.
    var changes: [ChatChanges] {
        turns.compactMap { turn in
            let files = ChatChanges.of(turn, in: folder)
            return files.isEmpty ? nil : ChatChanges(turn: turn.id, files: files)
        }
    }
    /// What the newest turn changed: "This turn" in the Changes pane.
    var turnDiff: [DiffModel] { turns.last.map { ChatChanges.of($0, in: folder) } ?? [] }
    /// What the whole chat changed, file by file: "Whole chat".
    var chatDiff: [DiffModel] { ChatChanges.merged(turns.flatMap { ChatChanges.of($0, in: folder) }) }

    // MARK: What the Chat view asks

    /// Shows the turns read from the harness's records, before any run. A run that has begun meanwhile keeps its own
    /// turns, and the ones from before it come in before them.
    func load(_ history: ChatHistory?) {
        defer { loaded = true; kept = []; undo.open(turns); placeAwayLine() }
        unread = history == nil
        guard runs == 0 else { return late(history) }
        guard let history else {
            // Records the app does not read: the turns the chat showed before it went to its terminal, until the harness
            // says them again.
            if !kept.isEmpty { earlier = kept; restored = true }
            return sift(read: false)
        }
        earlier = carry(marks, into: carry(kept, into: history.turns))
        restored = !earlier.isEmpty
        if earlier.contains(where: { $0.items.contains(where: ChatAgentWords.starts) }) { hasAgents = true }
        // Back from its terminal, a chat has turns of this run of the app in its records too: the mark stays where it was (`carry`).
        if kept.isEmpty { seam = earlier.last?.id }
        if !kept.isEmpty { wentOn(from: kept, to: earlier) }
        before = history.usage
        // The conversation goes on in the mode and at the effort its records say it was last in, as in its terminal.
        if let mode = history.permission { follow(mode) }
        if let chosen = history.effort, !chosen.isEmpty {
            effort = chosen
            if engine == nil { effortStanding = ChatEffort.Standing(own: owns.own(harness, model)) }
        }
        sift(read: true)
    }
    /// Turns that were read only after a run had begun, as from long records on a busy Mac. Not those of a harness that
    /// says them again itself, nor of a conversation that was cleared since. The run goes on in its own mode and effort.
    private func late(_ history: ChatHistory?) {
        guard let history, let firstRun, !cleared, !capabilities.replays else { return }
        // The ones that stood here meanwhile are among them, and not this run's own.
        let own = earlier.filter { turn in !kept.contains { $0.id == turn.id } }
        let past = carry(marks, into: carry(kept, into: Self.past(history.turns, before: firstRun, own: Self.joined(own, transcript.turns))))
        guard !past.isEmpty else { return }
        earlier = Self.joined(past, own)
        restored = true
        seam = past.last?.id
        if before == nil { before = history.usage }
        sift(read: true)
    }
    /// The turns of the records from before a run that began at `run` and has said `own`. The records name the time of a turn
    /// only once it has ended: one without is the run's when its words are.
    static func past(_ said: [ChatTurn], before run: Date, own: [ChatTurn]) -> [ChatTurn] {
        func words(_ turn: ChatTurn) -> String? {
            for item in turn.items where item.parent == nil { if case .user(let message) = item.content { return message.text.trimmingCharacters(in: .whitespacesAndNewlines) } }
            return nil
        }
        var turns = Array(said.prefix { $0.began.map { $0 < run } ?? true }), mine = own.compactMap(words)
        while let last = turns.last, last.began == nil, let asked = words(last), let place = mine.lastIndex(of: asked) {
            turns.removeLast()
            mine.removeSubrange(place...)
        }
        return turns
    }
    /// What the column showed of the conversation before the chat went to its terminal, and when each part came. The
    /// records, or the harness as it goes on, say the turns again, and may leave out some of it (see `carried`).
    func keep(_ left: ChatLeft) {
        kept = left.turns
        shownLeft = left.turns
        // They stand in the column until the records are read, which may take a while: the terminal's program has to go first.
        if earlier.isEmpty { earlier = left.turns }
        if let rows = left.rows { self.rows = rows }
        folds = left.folds
        stood = left.stood
        seam = left.seam
        endSeen = left.endSeen
        marks = left.marks
        seen.merge(left.seen) { mine, _ in mine }
        took.merge(left.took) { mine, _ in mine }
        thought.merge(left.thought) { mine, _ in mine }
        meter.figures.merge(left.figures) { mine, _ in mine }
        ultracodeChosen = left.ultracode
    }

    /// The turns `said` again with what the column had `before` (see `carried`), and the times of the turns before for
    /// the ones in their place; else the times the records give.
    private func carry(_ before: [ChatTurn], into said: [ChatTurn]) -> [ChatTurn] {
        let (turns, places) = Self.carried(before, into: said)
        for (old, new) in places where old != new {
            if seen[new] == nil, let time = seen[old] { seen[new] = time }
            if took[new] == nil, let time = took[old] { took[new] = time }
        }
        for (old, new) in places where old != new { meter.figures[new] = meter.figures[new] ?? meter.figures[old] }
        checker?.renamed(places)
        if folds != ChatFolds() {
            let now = Dictionary(turns.map { ($0.id, $0) }) { first, _ in first }
            folds.rename(before.reduce(into: [:]) { names, old in
                if let turn = places[old.id].flatMap({ now[$0] }) { names.merge(Self.names(of: old, in: turn)) { first, _ in first } }
            })
        }
        if let named = seam.flatMap({ places[$0] }) { seam = named }
        if let named = endSeen.flatMap({ places[$0] }) { endSeen = named }
        for turn in turns {
            guard let began = turn.began, seen[turn.id] == nil else { continue }
            seen[turn.id] = began
            if let ended = turn.ended, ended > began { took[turn.id] = ended.timeIntervalSince(began) }
            let asked = turn.items.first { if $0.parent == nil, case .user = $0.content { true } else { false } }
            if let asked, seen[asked.id] == nil { seen[asked.id] = began }
        }
        return turns
    }

    /// What a turn and its items are called in the same turn said again: the first message there is the first here, and so on, for each
    /// sort of which there are as many.
    private static func names(of old: ChatTurn, in turn: ChatTurn) -> [String: String] {
        func sort(_ item: ChatItem) -> String {
            switch item.content {
            case .user: "user"
            case .assistant: "text"
            case .thinking: "thinking"
            case .tool: "call"
            default: "other"
            }
        }
        var names = [old.id: turn.id]
        let (mine, theirs) = (Dictionary(grouping: old.items, by: sort), Dictionary(grouping: turn.items, by: sort))
        for (sort, items) in mine where sort != "other" && theirs[sort]?.count == items.count {
            for (item, now) in zip(items, theirs[sort] ?? []) { names[item.id] = now.id }
        }
        return names
    }

    /// The turns `said` again, by the records or by the harness as it goes on, with what the column showed `before`
    /// that they leave out: a reply the person stopped, which some harnesses do not keep (Codex, Oh My Pi and Copilot
    /// CLI), and how a turn ended where it was stopped or failed. Turns are the same by the person's message that begins
    /// them, in order. A turn shown before that is not said again stays out, and the ones said after the last shown,
    /// as from the chat's terminal, are as they are. Returns the turns, and for each turn shown before, and the person's
    /// message that begins it, the id of the one in its place.
    static func carried(_ before: [ChatTurn], into said: [ChatTurn]) -> (turns: [ChatTurn], places: [String: String]) {
        guard !before.isEmpty, !said.isEmpty else { return (said, [:]) }
        func asking(_ turn: ChatTurn) -> ChatItem? {
            turn.items.first { if $0.parent == nil, case .user = $0.content { true } else { false } }
        }
        func prompt(_ turn: ChatTurn) -> String? {
            guard case .user(let message)? = asking(turn)?.content else { return nil }
            return message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var turns = said, places: [String: String] = [:], next = 0
        for old in before {
            guard next < turns.count, let asked = prompt(old),
                  let index = turns[next...].firstIndex(where: { prompt($0) == asked }) else { continue }
            next = index + 1
            places[old.id] = turns[index].id
            var turn = turns[index]
            let others = Set(turns.enumerated().lazy.filter { $0.offset != index }.flatMap(\.element.items).map(\.id))
            if let stop = old.stop, stop != .endTurn, turn.stop == nil || turn.stop == .endTurn { turn.stop = stop }
            // The reply stopped part way, which the harness did not keep. Words alone, as a quit keeps them (`KeptTurn`),
            // go after what the records say of the turn; a turn shown whole is put back as it was, under its new id,
            // unless its items' ids are taken by others.
            if old.stop == .cancelled, ChatCopy.reply(old) != nil, ChatCopy.reply(turn) == nil {
                let words = old.items.filter { item in
                    switch item.content {
                    case .user, .assistant, .thinking: true
                    default: false
                    }
                }
                if words.count == old.items.count || old.id.hasPrefix("kept-") {
                    let taken = others.union(turn.items.map(\.id))
                    turn.items += words.filter { if case .user = $0.content { false } else { true } }
                        .map { taken.contains($0.id) ? ChatItem(id: "kept-" + $0.id, content: $0.content, parent: $0.parent) : $0 }
                } else if !old.items.contains(where: { others.contains($0.id) }) {
                    turn.items = old.items
                }
            }
            carryCalls(from: old, into: &turn, others: others)
            // The lines that a commit or a merge left are the app's own: no record has them.
            let taken = others.union(turn.items.map(\.id))
            turn.items += old.items.filter { if case .notice(let note) = $0.content { note.lasts && !taken.contains($0.id) } else { false } }
            if turn.began == nil { turn.began = old.began; turn.ended = old.ended }
            if let before = asking(old)?.id, let now = asking(turn)?.id { places[before] = now }
            turns[index] = turn
        }
        return (turns, places)
    }

    /// What the column showed of a turn's calls that the records or the harness say otherwise or not at all: a call the
    /// person stopped or denied, which comes back failed, as Goose's does; what a file it wrote whole held before, or that
    /// it was new; and the note of how the person answered a call's question ("Allowed once", "Denied"), which no harness
    /// keeps. A call is the same one by its id, else the
    /// next one of the same kind and title.
    private static func carryCalls(from old: ChatTurn, into turn: inout ChatTurn, others: Set<String>) {
        func calls(_ items: [ChatItem]) -> [(id: String, call: ChatToolCall)] {
            items.compactMap { if case .tool(let call) = $0.content { ($0.id, call) } else { nil } }
        }
        let now = calls(turn.items)
        var same: [String: String] = [:], used = Set<String>()
        for (id, call) in calls(old.items) {
            // The records of an ACP agent name a call by the agent's id for it, after their own tag (`AcpHistory.Builder`).
            if let match = now.first(where: { ($0.id == id || $0.id.hasSuffix("-tool-" + id)) && !used.contains($0.id) }) {
                same[id] = match.id
            } else if let match = now.first(where: { !used.contains($0.id) && same[$0.id] == nil && $0.call.kind == call.kind && $0.call.title == call.title }) {
                same[id] = match.id
            } else { continue }
            used.insert(same[id]!)
        }
        for (id, call) in calls(old.items) {
            // A denied call that is said again as one that was stopped, as Qwen Code's "was canceled by the user" reads; and one that never
            // ran, which a record may have as denied: a program that ends says no to what is open.
            guard let place = same[id], call.status == .cancelled || call.denied,
                  let index = turn.items.firstIndex(where: { $0.id == place }), case .tool(var told) = turn.items[index].content,
                  told.status == .failed || (call.denied || call.unanswered) && told.status == .cancelled, !told.denied || call.unanswered else { continue }
            if told.denied { told.take(output: ChatToolCall.neverAnswered) }
            told.status = call.status
            told.denied = call.denied
            told.unanswered = call.unanswered
            turn.items[index].content = .tool(told)
        }
        // What a file held before it was written whole is known only as it is written: said again, it reads as written over.
        for (id, call) in calls(old.items) {
            guard let place = same[id], let index = turn.items.firstIndex(where: { $0.id == place }), case .tool(var told) = turn.items[index].content,
                  told.diffs.count == call.diffs.count, zip(told.diffs, call.diffs).contains(where: { $0.knownBetter(by: $1) }) else { continue }
            told.diffs = zip(told.diffs, call.diffs).map { $0.knownBetter(by: $1) ? $1 : $0 }
            turn.items[index].content = .tool(told)
        }
        let taken = others.union(turn.items.map(\.id))
        for item in old.items {
            guard case .approval(var approval) = item.content, approval.resolution != nil, let tool = approval.tool, let place = same[tool],
                  !turn.items.contains(where: { if case .approval(let there) = $0.content { there.tool == place } else { false } }),
                  !taken.contains(item.id), let index = turn.items.firstIndex(where: { $0.id == place }) else { continue }
            approval.tool = place
            // After the call, and after what came of it, as the column placed it (`ChatBlock.placed`).
            turn.items.insert(ChatItem(id: item.id, content: .approval(approval), parent: turn.items[index].parent), at: index + 1)
        }
    }

    /// The harness has said the turns again as it went on: what the column showed before that they leave out is put
    /// back (see `carried`).
    private func replayed() {
        adopt()
        // Under other ids, maybe: what can be undone is found among them again.
        defer {
            undo.arrange(self.turns)
            repeating = false
            placeAwayLine()
        }
        let (shown, shownLeft) = matched ?? (shown, shownLeft)
        if matched == nil { (self.shown, self.shownLeft) = ([], []) } else if transcript.openTurn != nil { return }
        matched = (shown, shownLeft)
        guard !transcript.turns.isEmpty else { return }
        defer { sift(read: true) }
        guard !shown.isEmpty || !marks.isEmpty || !shownLeft.isEmpty else { return }
        // The column's own turns from before the terminal first: the harness says its calls under the ids they had
        // live, which the records may not keep (QA round 6, S1).
        let turns = carry(marks, into: carry(shown, into: carry(shownLeft, into: transcript.turns)))
        if turns != transcript.turns { transcript.carry(turns) }
        if !shownLeft.isEmpty { wentOn(from: shown.isEmpty ? shownLeft : shown, to: self.turns) }
    }
    /// The person went on with the conversation in its terminal: back in the Chat view the column goes to the newest of it, as after a
    /// message sent here, wherever it stood before.
    private func wentOn(from before: [ChatTurn], to now: [ChatTurn]) {
        guard now.count(where: Self.prompted) > before.count(where: Self.prompted) else { return }
        stood = nil
        sends += 1
    }

    /// Takes in an event of the turns said again, out of sight. Returns whether that was all there was to do with it.
    private func rehearse(_ event: ChatEvent) -> Bool {
        again?.apply(event)
        _ = agentsAgain.hear(event)
        quietAgain?.cancel()
        switch event {
        // About the program and not about a turn: heard as ever.
        case .session, .commands, .title, .ended, .cleared, .unsaid, .unread, .unfollowed, .work: return false
        default: break
        }
        if case .user(let id, _) = event, !queued.isEmpty { read(id) }
        // A program that says it all and is never there: it shows all the same, where nothing else does.
        guard earlier.isEmpty, again?.openTurn == nil else { return true }
        quietAgain = Task { [weak self, patienceAgain, run = runs] in
            try? await Task.sleep(for: patienceAgain)
            guard !Task.isCancelled, let self, run == runs, again != nil else { return }
            adopt()
            repeating = true
        }
        return true
    }
    /// Whether the event asks the person something now. What was asked in an earlier run has its answer.
    private static func asks(_ event: ChatEvent) -> Bool {
        switch event {
        case .child(_, let inner): asks(inner)
        case .approval(_, let approval): approval.pending
        case .question(_, let question): question.pending
        default: false
        }
    }
    /// What the harness has said again takes the place of the turns the column had, all at once.
    private func adopt() {
        guard var said = again else { return }
        dropAgain(clears: false)
        if !said.turns.isEmpty, !earlier.isEmpty { (shown, earlier) = (earlier, []) }
        for event in meanwhile { said.apply(event) }
        meanwhile = []
        transcript = said
        agents = agentsAgain
        if !agents.all.isEmpty { hasAgents = true }
    }
    private func dropAgain(clears: Bool = true) {
        quietAgain?.cancel()
        (again, quietAgain) = (nil, nil)
        if rereads { rereads = false }
        if clears { meanwhile = [] }
    }
    /// The run is over before it had said all of it: the column keeps what it has, else it shows what came.
    private func cutAgain() { if earlier.isEmpty { adopt() } else { dropAgain() } }
    /// A line of the app's own in the conversation.
    private func write(_ event: ChatEvent) {
        transcript.apply(event)
        if again != nil { meanwhile.append(event) }
    }

    /// The conversation has a new name, as the person gave it: the chat's row says it.
    func named(_ title: String) {
        write(.title(title))
        if let named = transcript.title { heard(.title(named)) }
    }
    /// Does what the person asks of the chat, and says under it why where it does not. Returns whether it did.
    @discardableResult func asked(_ work: () async throws -> Void) async -> Bool {
        do { try await work() } catch {
            // Under the message that stays in the conversation its card says it, and what the person took back needs no words.
            if error is ChatTakenBack || way?.failed != nil && queued.contains(where: { $0.id == way?.one.id }) { refusal = nil } else { refuse(chatWords(error)) }
            return false
        }
        refusal = nil
        return true
    }
    func refuse(_ words: String) { refusal = words }
    /// The person committed or merged what the chat did: a quiet line after its last turn, with the next step.
    func note(_ line: GitLine) {
        let id = "git-" + UUID().uuidString
        gitLine = id
        write(.notice(id: id, ChatNote(level: .info, text: line.text, git: line)))
    }
    /// How long the chat was on its own, and why it stopped: a quiet line after its last turn. Where the turns are not here yet, as in a chat
    /// from the last time the app ran, it waits for them.
    func note(away record: AwayRecord, _ words: String) {
        let note = ChatNote(level: .info, text: words, away: record)
        guard !transcript.turns.isEmpty || loaded && !earlier.isEmpty else { return awayLine = note }
        awayLine = nil
        let id = "away-" + record.id.uuidString
        if !transcript.turns.isEmpty { write(.notice(id: id, note)) } else if !earlier[earlier.count - 1].items.contains(where: { $0.id == id }) {
            earlier[earlier.count - 1].items.append(ChatItem(id: id, content: .notice(note)))
        }
    }
    private func placeAwayLine() {
        if let note = awayLine, let record = note.away { self.note(away: record, note.text) }
    }
    /// The app's own answer to a command: a quiet line in the conversation, and the column goes there.
    func tell(_ words: String) {
        write(.notice(id: "app-" + UUID().uuidString, ChatNote(level: .info, text: words)))
        sends += 1
    }
    /// Says `text` over the conversation until the next turn has ended.
    func note(_ text: String?) { notice = text }
    /// The shell that starts the harness takes its time over the person's startup files (`slow`), or is done with them:
    /// a line says so meanwhile, and the one it took the place of comes back.
    func shell(slow: Bool) {
        if slow, phase == .starting {
            if notice != Self.shellSlow { beforeShell = notice }
            notice = Self.shellSlow
        } else if !slow, notice == Self.shellSlow {
            notice = beforeShell
            beforeShell = nil
        }
    }
    static let shellSlow = "Your shell is still running its startup files. The chat starts when they are done."
    /// The next program waits for `task`.
    func hold(until task: Task<Void, Never>) { hold = task }
    /// The conversation is on its way here from its terminal. A message sent before `task` is over starts nothing: the
    /// turns so far are not read yet, nor is it known whether there are any.
    func arrive(_ task: Task<Void, Never>) { arriving = task }
    /// The chat has closed or gone to its terminal. Nothing starts here any more, also not for a message that waited.
    func leave() {
        left = true
        heard = { _ in }
        checker?.close()
    }

    /// A conversation from the last time the app ran whose turns no records the app reads show, as an ACP agent's: only
    /// its program says them again as it goes on with it (`ChatCapabilities.replays`, `session/load`). Nothing has run
    /// since, and the chat shows nothing until it does (see `wake`).
    var asleep: Bool {
        phase == .resting && engine == nil && loaded && unread && earlier.isEmpty && transcript.turns.isEmpty && recorded
            && session != nil && capabilities.replays
    }
    /// Begins the program of a conversation that is `asleep`, once its chat is shown, to have it say the turns so far.
    /// Nothing is sent: the chat waits for the person's message as before, with its program running.
    func wake() {
        guard asleep else { return }
        begin()
    }

    /// Starts the harness on the conversation, resumed by its id when it has one. Nothing happens while a run is on.
    func begin() {
        guard engine == nil, !left else { return }
        if let page { return page() }
        // A folder the person has not trusted yet: the card asks first, and nothing of it runs before the answer. Asked at
        // every start, as a folder that brought nothing to run at the first can bring a plugin by the next.
        if let asked = gate?.ask(harness, folder) {
            folderTrust = asked
            return
        }
        folderTrust = nil
        refusal = nil
        runs += 1
        firstRun = firstRun ?? Date()
        opening = false
        nextMode = nil
        // A message the last run had has the conversation written down.
        if !recorded, transcript.turns.contains(where: Self.prompted) { recorded = true }
        let run = runs, start = ChatStart(folder: folder, model: model, permission: permission.told, resume: recorded ? session : nil,
                                          effort: effort, named: recorded ? nil : session, trusted: gate != nil,
                                          ultracode: ultracodeChosen)
        startedNew = start.resume == nil
        early = []
        // An ended run's turns stay, before the next run's.
        if !transcript.turns.isEmpty { earlier = Self.joined(earlier, transcript.turns) }
        if let usage = transcript.usage { before = usage }
        meter.starts(Harness.named(harness).name, with: before?.context)
        transcript = ChatTranscript(session: ChatSession(id: session, harness: harness, folder: folder, model: model, permission: permission.told))
        state = ChatRunState()
        turnBegan = nil
        thinkingSince = [:]
        stopping = false
        heardAt = ContinuousClock.now
        key = SymmetricKey(size: .bits256)
        phase = .starting
        cutting = false
        setup = nil
        unfollowed = nil
        following = ChatFollowing()
        heard(.starting)
        let made: any ChatEngine
        do { made = try make(start) } catch { failed(error, run: run); return }
        engine = made
        offerSaid = false
        // A harness that says its past turns again as it goes on with a conversation has them take the place of these.
        replaying = made.capabilities.replays && start.resume != nil
        (heardCount, matched, matching, repeating) = (0, nil, nil, false)
        dropAgain()
        if replaying { (again, agentsAgain, rereads) = (transcript, agents, earlier.isEmpty) }
        offered(by: made, said: false)
        rewinding = made.rewinding
        let events = made.events, hold = hold
        listening = Task { [weak self] in
            for await event in events { self?.hear(event, run: run) }
            self?.takeWaiting(run)
            self?.over(run)
        }
        if let fetching {
            Task { [weak self, fetchLull] in
                try? await Task.sleep(for: fetchLull)
                guard let self, run == self.runs, self.phase == .starting, let words = fetching() else { return }
                (self.fetchSaid, self.notice) = (words, words)
            }
        }
        starting = Task { [weak self] in
            await hold?.value
            do {
                if let ask = self?.startRefusal, let words = await ask() { throw ChatEngineError.refused(words) }
                try await made.start(start)
                // It takes messages once it has said that it is there, and until then each can be had back.
                try await made.greeted()
                self?.started(run)
                self?.reviewHooks(made, run: run)
                // The turns said again as it went on are heard out, and what they leave out of the ones shown is put back.
                if let self, self.replaying, run == self.runs {
                    await self.takenIn(made, run)
                    if self.replaying, run == self.runs { self.replayed() }
                }
                return true
            } catch {
                // What a harness that was lost said before it was is in the card's details.
                // And why one went as it started, which it says before that it has gone.
                switch error as? ChatEngineError {
                case .unread, .notRunning: await self?.settled()
                default: break
                }
                self?.failed(error, run: run)
                return false
            }
        }
    }

    /// Sends the person's message. A chat with nothing running starts its harness first. While another chat has the engine
    /// the message goes into the queue instead, and by itself once it is the chat's turn (see `mayGo`).
    func send(_ text: String, attachments: [ChatAttachment] = []) async throws {
        // One at a time: behind the one that has the next turn it waits for that turn's end, whoever sends it (`proceed`).
        if transcript.openTurn == nil, nextTaken || way?.failed != nil {
            try barred(attachments)
            return waitsBehind(ChatQueuedMessage(text: text, attachments: attachments))
        }
        try await deliver(text, attachments: attachments)
    }
    /// The same for the one that has the next turn.
    func deliver(_ text: String, attachments: [ChatAttachment]) async throws {
        if way == nil { stand(ChatQueuedMessage(text: text, attachments: attachments), fresh: false) }
        underway = Self.outgoing(text, attachments, folder: folder)
        let row = way?.row
        try await standing(row) { try await go(text, attachments: attachments, row) }
    }
    /// A note that came too early for its place (`placeEarly`).
    func put(note event: ChatEvent) { transcript.apply(event) }
    /// What is sent stands in the conversation meanwhile, in its `row`. One that the harness did not start for stays there, and one whose program
    /// was started again before it had it goes to the next.
    private func standing(_ row: String?, _ work: () async throws -> Void) async throws {
        for left in (0 ..< 4).reversed() {
            // The run it goes to: the one that is there, or the next.
            let run = engine == nil ? runs + 1 : runs
            do { return try await work() } catch {
                // The person has it back, and whatever came of it after that is no news to them.
                if error is ChatTakenBack || tookBack(row) { return }
                if left > 0, error as? ChatEngineError == .notRunning, way?.failed == nil, restarting != nil || engine != nil && runs > run { continue }
                stumbled(over: error)
                underway = nil
                throw error
            }
        }
    }
    /// The harness is given it now. From here on Stop ends its turn as it begins.
    private func hand(_ row: String?, _ over: () async throws -> Void) async throws {
        try heeded(row)
        if way?.row == row { way?.handed = true }
        do { try await over() } catch {
            if way?.row == row { way?.handed = false }
            throw error
        }
    }
    private func go(_ text: String, attachments: [ChatAttachment], _ row: String?) async throws {
        // Its engine may have to take up another model first, which would end another chat's reply: so its turn comes before that.
        if transcript.openTurn == nil, brings?() != nil, !mayGo(text, attachments) { underway = nil; return }
        let engine = try await ready()
        try heeded(row)
        // It waits in the queue, which shows it.
        guard mayGo(text, attachments) else { underway = nil; return }
        wrote(text)
        // What was stopped for a start is over with the next message, also where no start came.
        if transcript.openTurn == nil { watch.goes(); cutting = false }
        let files = untold, servers = endedServers
        do {
            // What comes from elsewhere is copied in first, so that the picture before the turn has it: it is not the turn's work.
            let one = await outgoing(text, attachments), given = Self.seen(await filled(try await brought(one.files)), by: sight)
            try heeded(row)
            if underway != nil { underway = ChatUserMessage(text: one.text, attachments: one.files) }
            try await pictured(ChatUndo.parted(one.text).asked) {
                // What was undone until now: an undo made while the picture is taken is told with the next message.
                let undone = undo.untold
                var words = ChatUndo.told(ChatRevert.told(one.text, files: files), undone: undone.undone, redone: undone.redone)
                if let servers { words = EndedServers.told(words, servers.ports, for: servers.what) }
                // Once, with the first message that goes while nobody is there.
                if tellsAlone, !CheckMessage.isOne(text), !AwayWords.isOne(text), words.contains(LaterTask.alone) == false { words = AwayWords.told(words) }
                try await hand(row) { try await engine.send(ChatUserMessage(text: words, attachments: given)) }
                undo.told(undone.ids)
            }
        } catch {
            line?.leave()
            meter.gaveUp()
            throw error
        }
        if !CheckMessage.isOne(text) { tellsAlone = false }
        holdsBack = false
        untold.removeAll { files.contains($0) }
        if servers != nil { endedServers = nil }
        unanswered = ChatUserMessage(text: text, attachments: attachments)
        // The program was lost as the message went to it.
        if self.engine == nil, unfollowed != nil { giveBack() }
        if transcript.title == nil { heard(.prompted(ChatLineNote.asked(text, attachments))) }
    }
    /// Undo's picture of the project goes before what may begin a turn, and holds it up for a second at the most.
    private func pictured(_ text: String, _ go: () async throws -> Void) async throws {
        let ticket = undo.before(text)
        await undo.wait(ticket)
        do { try await go() } catch { undo.drop(ticket); throw error }
        undo.sent(ticket)
    }
    /// What goes to the harness is the person's, and what they say ends the check that runs and begins the count of its tries
    /// afresh. Not for a failure that the check sends back, also when it stood in the queue before.
    func wrote(_ text: String) {
        guard !CheckMessage.isOne(text), !AwayWords.isOne(text) else { return }
        checker?.personSent()
        checkSettled(nil)
    }
    /// What of the person's stands in the way of a message that the check would send by itself.
    func holdsCheck(stuck: Bool) -> CheckLoop.Hold? {
        if !queued.isEmpty || jumping != nil || nextTaken { return .queued }
        if busy { return .background }
        if stuck { return .stuck }
        if editing != nil || !attachments.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .typing }
        return nil
    }
    /// Sends a failure back, as any message goes: while another chat has the engine it stands in the queue. Only to the
    /// program that runs, as a check starts no harness, unless the person `asked`.
    func sendCheck(_ text: String, asked: Bool) async -> Bool {
        guard asked || phase == .running, !busy, !nextTaken, queued.isEmpty, jumping == nil else { return false }
        do { try await send(text) } catch { return false }
        return true
    }
    func checkPassed() { heard(.mended) }
    /// The end of a turn that waited for its check is told now.
    func checkSettled(_ end: CheckLoop.End?) {
        guard let said = heldBack else { return }
        heldBack = nil
        heard(.checked(said.activity, reason: said.reason, end.flatMap { checker?.call($0) }))
    }
    /// The project's check after a turn that has just ended. True while its end is not to be told yet. `waits`: a message of
    /// the person's goes now.
    private func check(after turn: ChatTurn, _ stop: ChatTurn.Stop, waits: Bool) -> Bool {
        guard let checker else { return false }
        return checker.turnEnded(.init(id: turn.id, stop: stop, plan: permission == .plan, waits: waits, background: awaited != turn.id && Self.leavesWork(turn))) { [weak self] in
            await self?.changed(in: turn) ?? []
        }
    }
    /// What a turn changed: as the pictures before it and after it say, also what a command changed, and what is never copied;
    /// without pictures as the harness said it.
    private func changed(in turn: ChatTurn) async -> [String] {
        switch await undo.result(of: turn.id) {
        case .success(nil): return []
        case .success(let kept?):
            let files = if case .success(let all) = await undo.files(of: turn.id) { all } else { kept.files }
            return files.map(\.shown) + kept.aside.map(\.shown)
        case .failure: return ChatChanges.of(turn, in: folder).map(\.path)
        }
    }
    /// The turn that stayed open for its agents (`ChatEvent.crew`): with it, they are done.
    @ObservationIgnored private var awaited: String?
    /// An agent that the turn set to work in the background still changes files. The harness goes on by itself once it is
    /// done, and the check follows that turn. A command in the background is most often a server, and is no reason to wait.
    static func leavesWork(_ turn: ChatTurn) -> Bool {
        turn.items.contains {
            guard $0.parent == nil, case .tool(let call) = $0.content else { return false }
            return call.kind != .execute && call.arguments?["run_in_background"] as? Bool == true
        }
    }

    /// Gives the harness one of its commands, or one of the app's that its engine does with a request of its program's
    /// (see `ChatEngine.run`). A chat with nothing running starts its harness first. It waits for the engine as a message does.
    /// `mine`: it has the next turn, and comes from the queue (`proceed`).
    func run(_ command: ChatCommand, arguments: String = "", mine: Bool = false) async throws {
        let line = command.line(arguments), one = ChatQueuedMessage(text: line, command: command)
        let first = !mine && transcript.openTurn == nil
        if first {
            if nextTaken || way?.failed != nil { return waitsBehind(one) }
            // It takes the next turn as a message does, stands in the conversation meanwhile, and can be had back until it goes. Not one of the
            // harness's own that it does at once: that is no message, and would only come and go there.
            if runningEngine == nil || command.kind != .engine || brings?() != nil {
                if held == nil { stand(one, fresh: runningEngine == nil) }
                queued.insert(one, at: 0)
                return try await proceed(person: true, command: one.id)
            }
            aside = true
        }
        defer {
            if first {
                aside = false
                if !queued.allSatisfy(\.kept) { afterCommand() }
            }
        }
        let row = way?.row
        try await standing(row) {
            let engine = try await ready()
            try heeded(row)
            guard mayGo(line, command: true) else { underway = nil; return }
            wrote(line)
            try await pictured(line) { try await hand(row) { try await engine.run(command, arguments: arguments) } }
        }
        lulls(row)
    }
    /// A command that begins no turn is not said by the harness either: after a while its place is free, and what waits behind it goes.
    private func lulls(_ row: String?) {
        guard underway != nil else { return }
        Task { [weak self, commandLull] in
            try? await Task.sleep(for: commandLull)
            guard let self, self.way?.row == row, self.underway != nil, self.transcript.openTurn == nil else { return }
            self.underway = nil
            if self.held == nil, !self.queued.allSatisfy(\.kept) { self.goOn() }
        }
    }
    /// The engine, once its program has started and taken what it says as it starts. A chat with nothing running
    /// starts its harness.
    func ready() async throws -> any ChatEngine {
        // Not for what goes into a turn that runs.
        if transcript.openTurn == nil, let beforeNext { await beforeNext() }
        if transcript.openTurn == nil, let bring = brings?(), let why = await bring() { throw ChatEngineError.refused(why) }
        if let restarting { await restarting.value }
        if let arriving { await arriving.value }
        if engine == nil { begin() }
        if engine == nil, let folderTrust { throw ChatEngineError.refused(folderTrust.waiting) }
        guard let engine, let starting else { throw ChatEngineError.notRunning }
        guard await starting.value, self.engine === engine else {
            // It was started again meanwhile, as for a switch of the chat's: that one is waited for.
            if restarting != nil || self.engine != nil && self.engine !== engine { return try await ready() }
            throw ChatEngineError.notRunning
        }
        try unshared()
        // While nobody is there: not before macOS has said that what was switched on holds for this very program.
        if transcript.openTurn == nil, let mayStart, let why = await mayStart() { throw ChatEngineError.refused(why) }
        guard self.engine === engine else { throw ChatEngineError.notRunning }
        // Codex says the past turns all at once as it starts. They are heard out before the message goes, and what it
        // says from then on is this run's own.
        if replaying {
            await takenIn(engine, runs)
            replayed()
        }
        replaying = false
        matched = nil
        return engine
    }
    /// The harness compacts the conversation when asked: it says it does (`ChatCapabilities.compacts`), or it offers a
    /// compact command of its own, as an ACP agent may.
    var compacts: Bool { capabilities.compacts || transcript.commands.contains { $0.name == "compact" } }
    /// A turn is at work, or waits for the person: what is asked now would go into it.
    var busy: Bool {
        switch status {
        case .working, .waitingApproval, .waitingQuestion, .retrying: true
        case .starting, .idle, .ended: false
        }
    }
    /// Compact, from the context's popover or the strip over the composer: the harness compacts the conversation.
    /// A chat with nothing running starts its harness first, as a message does. Not while a turn is at work.
    /// `mine`: it has the next turn. Else it takes it, and what is written meanwhile waits for its end.
    func compact(mine: Bool = false) async throws {
        guard compacts else { throw ChatEngineError.unsupported("compact the conversation in the Chat view") }
        guard !busy, mine || !nextTaken else { throw ChatEngineError.refused("Compact works when the chat is idle.") }
        if !mine { aside = true }
        defer {
            if !mine {
                aside = false
                if !queued.allSatisfy(\.kept) { afterCommand() }
            }
        }
        let row = way?.row, engine = try await ready()
        // The person has it back.
        guard !tookBack(row) else { return }
        // It waits in the queue, which shows it.
        guard mayGo("/compact", command: true) else { underway = nil; return }
        // The harness's own compact command, as it said it; else the engine's way (Claude Code's /compact as a message).
        let command = transcript.commands.first { $0.name == "compact" }
        do {
            try await pictured("/compact") {
                try await hand(row) { if let command { try await engine.run(command, arguments: "") } else { try await engine.compact() } }
            }
        } catch is ChatTakenBack { return }
        lulls(row)
    }
    /// Throws why the conversation does not take what is asked now: another program opened it after this chat did, in
    /// another chat here or outside the app, and two programs writing one conversation lose each other's messages. It
    /// is asked again before each message, and costs a look at the process list.
    private func unshared() throws {
        if let id = session, let writer = writers?(id) { throw ChatEngineError.refused(writer) }
    }

    /// Trust and Continue on the card over the composer: the harness trusts the hooks as its own review does, and runs
    /// them from the next turn on.
    func trustHooks() async throws {
        guard let hookTrust else { return }
        let engine = try live()
        try await engine.trustHooks(hookTrust.hooks)
        if self.engine === engine { self.hookTrust = nil }
    }
    /// Not Now: the hooks stay untrusted and do not run, and the card goes for as long as the chat is in Chat mode. The
    /// harness asks again when it starts in its terminal.
    func putOffHooks() {
        hooksPutOff = true
        hookTrust = nil
    }
    /// Whether the folder waits for the person's trust, asked before anything is started: the card shows then.
    func asksTrust() -> Bool {
        guard let asked = gate?.ask(harness, folder) else { return false }
        folderTrust = asked
        return true
    }
    /// Trust and Continue on the folder's card: the yes is kept, and the harness starts.
    func trustFolder() {
        guard let folderTrust else { return }
        gate?.keep(folderTrust)
        self.folderTrust = nil
        begin()
    }
    /// Not Now: nothing starts, and the card goes until the chat starts its harness again, as the next message does.
    func putOffFolder() {
        folderTrust = nil
    }
    /// Asks the engine, once its program runs, which hooks wait for trust.
    private func reviewHooks(_ engine: any ChatEngine, run: Int) {
        guard !hooksPutOff else { return }
        Task { [weak self] in
            let waiting = await engine.hooksToReview()
            guard let self, run == self.runs, self.engine === engine, !self.hooksPutOff else { return }
            self.hookTrust = waiting.isEmpty ? nil : ChatHookTrust(hooks: waiting)
        }
    }

    /// Stops the turn where it stands, to start its program again: what waits stays in the queue, and nothing is told as stopped by the
    /// person. Returns once it has ended, or after `limit`.
    func cut(within limit: Duration = .seconds(20)) async {
        guard let engine, transcript.openTurn != nil else { return }
        cutting = true
        transcript.stop()
        await engine.interrupt()
        let clock = ContinuousClock(), end = clock.now + limit
        while transcript.openTurn != nil, self.engine === engine, clock.now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }
    /// What waits stays in the queue until the person sends it, also what the engine's line would have sent.
    func keepQueue() {
        cutting = false
        for index in queued.indices { queued[index].kept = true }
        // It waits over the composer for its Send, as nothing goes on by itself.
        if onItsWay, underway == nil { way = nil }
        holdsBack = false
        guard held != nil else { return }
        held = nil
        line?.giveUp()
    }
    /// The app doesn't have the chat go on after all, as whoever is there does that: what it held back in the queue has Send beside it.
    func letGo() {
        cutting = false
        if transcript.openTurn == nil, holdsBack { keepQueue() }
    }
    /// Stops the turn that runs. The program stays, for the next message. What waits for the engine goes back into the
    /// composer.
    func stop() async {
        if held != nil { return unqueue() }
        if takeBack() { return }
        if engine != nil {
            transcript.stop()
            halt()
        }
        await engine?.interrupt()
    }
    /// The person stopped the turn, and it hasn't ended yet, since when: a harness may take a while to end what runs, above all with agents
    /// at work. The chat says "Stopping" from the press on, its clocks stand still and its Stop is off, whatever the harness says meanwhile.
    private(set) var halted: Date?
    /// It takes long: Stop can be pressed again.
    private(set) var haltsAgain = false
    static var haltPatience = Duration.seconds(30)
    private func halt() {
        guard transcript.openTurn != nil else { return }
        let since = halted ?? Date()
        (halted, haltsAgain) = (since, false)
        Task { [weak self] in
            try? await Task.sleep(for: Self.haltPatience)
            if let self, self.halted == since { self.haltsAgain = true }
        }
    }
    /// Stop does nothing now: it was heard.
    var stopRests: Bool { halted != nil && !haltsAgain || way?.halted == true }
    /// Takes a question back whose harness takes no words for an answer: its turn stops, and what the person wrote goes next.
    func takeBack(question id: String, with ticked: [[String]]) async {
        transcript.apply(.questionResolved(id: id, .said(with: ticked)))
        await stop()
    }
    /// Stop on the note about a command that outlived its turn.
    func end(command id: String) async { _ = await engine?.end(command: id) }
    func approve(_ id: String, _ option: ChatApproval.Option = .once) async throws { try await live().respond(to: id, with: option) }
    /// Answers an approval with one of its choices (`ChatApproval.offered`), by the choice's id.
    func approve(_ id: String, choosing choice: String) async throws { try await live().respond(to: id, choosing: choice) }
    func deny(_ id: String) async throws { try await live().respond(to: id, with: .deny) }
    /// An answer with the person's words beside it, such as a plan's Keep Planning with what to change.
    /// Returns whether the harness heard the words.
    @discardableResult
    func respond(_ id: String, _ option: ChatApproval.Option, saying words: String) async throws -> Bool {
        try await live().respond(to: id, with: option, saying: words)
    }
    /// Forgets the item `id` and everything after it, from this run's turns and the ones before, as the harness did
    /// when it went back to before the person's message.
    func forget(from id: String) {
        defer { undo.forget(but: turns); outside.forget(but: Set(turns.map(\.id))) }
        meter.forget()
        if transcript.item(id) != nil {
            transcript.forget(from: id)
            return
        }
        guard let turn = earlier.firstIndex(where: { $0.items.contains { $0.id == id } }) else { return }
        var kept = Array(earlier[..<turn]), cut = earlier[turn]
        if let item = cut.items.firstIndex(where: { $0.id == id }), item > 0 {
            cut.items.removeSubrange(item...)
            kept.append(cut)
        }
        earlier = kept
        // It went back to before the mark: what is left is all from before.
        if !earlier.contains(where: { $0.id == seam }) { seam = seam == nil ? nil : earlier.last?.id }
        transcript.forget(from: nil)
    }
    func answer(_ id: String, with answers: [[String]]) async throws { try await live().answer(id, with: answers) }
    /// The model, for the program that runs and for the next one.
    func setModel(_ next: String) async throws {
        // The harness may say the new one before it answers.
        let old = model
        if let engine {
            try await engine.setModel(next)
            offered(by: engine)
        }
        meter.change(.model, from: old, to: next)
        model = next
    }
    /// The reasoning effort for the next turns, while the program runs. Nil, or the harness's own level by its name, is the
    /// harness's own again: the chat then starts without one, as before any was chosen.
    func setEffort(_ next: String?) async throws {
        // A chat that has not begun, on a project's page or after a quit, begins with it.
        if engine == nil, knownEfforts != nil {
            let chosen = next == owns.own(harness, model) ? nil : next
            meter.change(.effort, from: effort, to: chosen)
            effort = chosen
            return
        }
        let engine = try live(), chosen = next == effortStanding.own ? nil : next, said = engine.effortStanding
        // One that says no level of its own in this chat, and has no other way back to it, is asked for it by its name.
        try await engine.setEffort(chosen == nil && said.own == nil && !said.returns ? next : chosen)
        // Back at its own, it says which that is, or that it says none: what was kept may be out of date.
        if chosen == nil, said.own == nil, said.returns { owns.keep(nil, harness, model) }
        meter.change(.effort, from: effort, to: chosen)
        effort = chosen
        offered(by: engine)
    }
    /// Ultracode on or off, for the program that runs and for each one after it.
    func setUltracode(_ on: Bool) async throws {
        if let engine {
            try await engine.setUltracode(on)
            ultracodeChosen = on
            offered(by: engine)
        } else if ultracodeSaid != nil { ultracodeSaid = on }
        ultracodeChosen = on
    }
    /// How far the harness may go without asking, for the program that runs and for the next one.
    func setPermission(_ next: ChatPermission) async throws {
        if next == .inFolder, !keeping.on() { throw ChatEngineError.refused("Don’t Ask in This Folder needs Keep to This Folder.") }
        if let engine {
            if await engine.startsAgain(for: next.told) {
                guard !busy else {
                    throw ChatEngineError.refused("\(ChatPermissionMode.named(next, harness: harness).title) starts Claude Code again. Wait for the turn to end, or stop it, then choose it again.")
                }
                (permission, nextMode) = (next, nil)
                // What was kept in the queue waits there for the person's word, also over this start.
                await restart(keepsQueue: queued.contains(where: \.kept) && queued.allSatisfy(\.kept))
                return
            }
            try await engine.setPermission(next.told)
        }
        (permission, nextMode) = (next, nil)
        if next == .inFolder { answerWaiting() }
    }
    /// The harness, or its records, say the mode it is in. Asking first is what it was told of Don't Ask in This Folder,
    /// which stays; any other is the harness's own change.
    private func follow(_ mode: ChatPermission) {
        // The app has said how the next start begins: what the program before it still says of its own mode came too late.
        if nextMode != nil, AwayRule.next.holds { return }
        if permission == .inFolder, mode == .ask || modes.contains(where: { $0.id == mode.rawValue && $0.nearest == .ask }) { return }
        permission = mode
    }

    // MARK: Don't Ask in This Folder

    /// The app allows what the harness asks, once: an edit, a command, a read or a search, in a chat that is kept to its
    /// folder and in the mode for it. Only when macOS says at this very moment that the harness's own process is kept, and
    /// nothing of the chat runs outside (`PickerState.holds`). Else the card asks the person, as it would without the mode.
    private func allows(_ approval: ChatApproval) -> Bool {
        permission == .inFolder && !replaying && approval.pending && approval.options.contains(.once)
            && Fence.answersWithoutAsking(approval) && keeping.proves()
    }
    /// The event as the conversation takes it. An approval the app allows comes in as answered, so that nobody is called
    /// for it, and the harness gets the answer; should that not reach it, the card asks after all. In a kept chat no answer
    /// is offered that is remembered for the project: the harness's settings there are shut.
    private func answering(_ event: ChatEvent, run: Int) -> ChatEvent {
        switch event {
        case .child(let parent, let inner):
            return .child(of: parent, answering(inner, run: run))
        // An agent's engine says an approval once more as its answer goes, with the choice that was taken: that asks nothing.
        // One that the app allowed stays allowed by the app. Asked again, the engine would not know it, and its card came back.
        case .approval(let id, var approval) where approval.picked != nil:
            if case .approval(let there)? = transcript.item(id)?.content { (approval.resolution, approval.unasked) = (there.resolution, there.unasked) }
            return .approval(id: id, approval)
        case .approval(let id, var approval) where approval.pending:
            if approval.plan == nil, approval.choices.isEmpty, keeping.on() { approval.options.removeAll { $0 == .always } }
            guard allows(approval) else { return .approval(id: id, approval) }
            allow(id, approval, run: run)
            approval.resolution = .chosen(.once)
            approval.unasked = true
            return .approval(id: id, approval)
        default:
            return event
        }
    }
    /// Don't Ask in This Folder from the next start on, which is told to ask first (`ChatPermission.told`). Only for a start that is to be
    /// kept: until macOS says that it is, every card asks the person all the same (`allows`).
    func unaskFromNextStart() { begins(in: .inFolder) }
    /// The mode that the next start begins in, while the program from before is still there.
    @ObservationIgnored private var nextMode: ChatPermission?
    /// Keep to This Folder was switched off: the chat asks again, and does not stop asking by itself when it is on again.
    func asksAgain() { if permission == .inFolder { (permission, nextMode) = (.ask, nil) } }
    private func allow(_ id: String, _ approval: ChatApproval, run: Int) {
        guard let engine else { return }
        Task { [weak self] in
            do { try await engine.respond(to: id, with: .once) } catch {
                guard let self, run == self.runs, self.engine === engine else { return }
                self.transcript.apply(.approval(id: id, approval))
                if let said = self.state.next(self.transcript) { self.heard(.activity(said.activity, reason: said.reason)) }
            }
        }
    }
    /// The card that waits, once the person has chosen the mode: it is answered as the next ones are.
    private func answerWaiting() {
        guard let (id, approval) = pendingApproval, allows(approval) else { return }
        var answered = approval
        answered.resolution = .chosen(.once)
        answered.unasked = true
        allow(id, approval, run: runs)
        transcript.apply(.approval(id: id, answered))
        if let said = state.next(transcript) { heard(.activity(said.activity, reason: said.reason)) }
    }
    /// What the turn was kept out of, under its end. macOS's log is a moment behind, so it is asked again shortly after.
    private func noteKeptOut(_ turn: String) {
        func add() {
            let places = keeping.refused()
            guard !places.isEmpty else { return }
            keptOut[turn] = (keptOut[turn] ?? []) + places.filter { !(keptOut[turn] ?? []).contains($0) }
        }
        add()
        Task { try? await Task.sleep(for: .milliseconds(1500)); if transcript.openTurn == nil { add() } }
    }
    /// One of the modes the harness offers in its own words (`modes`), by its id: the chat's permission from then on.
    func setMode(_ id: String) async throws {
        if let engine { try await engine.setMode(id) }
        (permission, nextMode) = (ChatPermission(rawValue: id), nil)
    }
    /// A mode of the app's or of the harness's own, by whichever way it is set.
    func go(to mode: ChatPermission) async throws {
        if modes.contains(where: { $0.id == mode.rawValue }) { try await setMode(mode.rawValue) } else { try await setPermission(mode) }
    }
    /// The mode that the start which is about to come begins in.
    func begins(in mode: ChatPermission) { (permission, nextMode) = (mode, engine == nil ? nil : mode) }
    /// It is in the mode that asks first, by the app's name for it or the harness's.
    var asksFirst: Bool { permission.told == .ask || modes.contains { $0.id == permission.rawValue && $0.nearest == .ask } }
    /// The mode of a chat that has not begun: nothing runs, so nothing is asked.
    func take(mode: ChatPermission) {
        guard engine == nil else { return }
        permission = mode
    }
    /// The same for the effort and Ultracode, as far as the model of this one takes them.
    func take(effort next: String?, ultracode on: Bool?) {
        guard engine == nil else { return }
        if let next, knownEfforts?.contains(next) == true { effort = next }
        if on == true, owns.splits(harness, model) { ultracodeChosen = true }
    }
    /// The modes for the composer's menu: the harness's own, or the app's words for its modes.
    var permissionModes: [ChatPermissionMode] {
        var all = modes.isEmpty ? ChatPermissionMode.modes(harness) : modes.map(ChatPermissionMode.init)
        // Don't Ask in This Folder, after the modes that ask. Not for a harness that no fence can hold.
        guard Fence.harnesses[harness] != nil else { return all }
        let asking = [ChatPermission.ask, .acceptEdits] + modes.filter { $0.nearest == .ask || $0.nearest == .acceptEdits }.map(\.permission)
        if harness == "codex", keeping.on(), let never = all.firstIndex(where: { $0.permission == .bypass }) {
            all[never].note = "Full Access: " + ChatPermissionMode.never.lowercased()
        }
        all.insert(.inFolder(held: false), at: (all.lastIndex { asking.contains($0.permission) } ?? -1) + 1)
        return all
    }
    /// The mode the chat is in, for the menu's label.
    var permissionMode: ChatPermissionMode {
        let held = keeping.held()
        // Where the fence doesn't hold it asks, and says why. Before the harness has spoken nothing is known of it.
        let asks = permission == .inFolder && (running || keeping.loose() > 0) ? keeping.why() : nil
        if permission == .inFolder, keeping.on() { return .inFolder(held: held, asks: asks) }
        var mode = Self.mode(permission.told, in: modes, harness: harness)
        mode.asks = asks
        if held { mode.mark = Fence.lockMark }
        return mode
    }
    /// The mode of a harness with modes of its own for one of the app's, as its engine puts it in: the one by that id,
    /// else the one nearest to it. A new chat is in the app's Ask First until its program says, which is Qwen Code's
    /// Default and OpenCode's Build, never Claude Code's words.
    static func mode(_ permission: ChatPermission, in modes: [ChatModeOption], harness: String) -> ChatPermissionMode {
        (modes.first { $0.id == permission.rawValue } ?? modes.first { $0.nearest == permission }).map(ChatPermissionMode.init)
            ?? ChatPermissionMode.named(permission, harness: harness)
    }
    /// Ends the program and everything it started, and returns once it has gone. The turns stay.
    func end() async {
        guard let engine else { return }
        let run = runs
        stopping = true
        let listening = listening
        // Once the program has gone, what it said last is on its way. One that does not go, and a stream that never
        // ends, keep nobody waiting: neither a move to the terminal, nor a quit.
        let ending = Task {
            await engine.stop()
            await listening?.value
        }
        _ = await ending.finishes(within: patience)
        // The run is over then, whatever its stream did, and the next one may begin.
        over(run)
    }
    /// Ends the program that runs and starts the next one on the same conversation once it has gone, for what a
    /// program takes only as it starts: Block Internet and Quiet, which the next engine is made with, or another model.
    /// With nothing running nothing starts, and the next message starts the program with them. Nothing starts either
    /// when `gone` says the chat has left Chat mode meanwhile. `keepsQueue`: no turn runs, so what is queued goes on after
    /// the start.
    func restart(model next: String? = nil, keepsQueue: Bool = false, unless gone: @MainActor () -> Bool = { false }) async {
        if let next {
            meter.change(.model, from: model, to: next)
            model = next
        }
        guard engine != nil else { return }
        self.keepsQueue = keepsQueue
        defer { self.keepsQueue = false }
        let ending = Task { await end() }
        restarting = ending
        await ending.value
        if restarting == ending { restarting = nil }
        // A message sent meanwhile has started the next program already.
        guard engine == nil, !gone() else { return }
        begin()
    }

    /// Returns once all that the engine has said by now is taken in, however long that takes on a busy Mac or in a long
    /// conversation. A harness says the turns so far again before its start returns, so they are all among it then.
    private func takenIn(_ engine: any ChatEngine, _ run: Int) async {
        guard let said = engine.eventCount else { return await settled() }
        while run == runs, heardCount < said, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        takeWaiting(run)
    }
    /// A turn from before that came only after the others were matched: all of them are again, which changes nothing for those.
    private func matchAgain(_ run: Int) {
        guard matching == nil else { return }
        matching = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard let self, run == runs else { return }
            matching = nil
            guard replaying, let engine else { return }
            await takenIn(engine, run)
            if replaying, run == runs { replayed() }
        }
    }

    /// Returns once the engine has said nothing for a moment, or after a second. The moment counts from now at the
    /// earliest: what the engine said as its start returned may not have been taken yet.
    private func settled() async {
        let clock = ContinuousClock(), now = clock.now, limit = now + .seconds(1)
        while clock.now < limit, clock.now - max(heardAt, now) < .milliseconds(50) { try? await Task.sleep(for: .milliseconds(10)) }
        takeWaiting(runs)
    }

    /// What the engine offers now: efforts, modes, models and what it can do. Once the program has `said` what it has,
    /// an effort it does not offer is forgotten. A harness that says no modes of its own keeps the ones the app knew
    /// it by.
    private func offered(by engine: any ChatEngine, said: Bool = true) {
        if said { offerSaid = true }
        efforts = engine.efforts
        var standing = engine.effortStanding
        // Claude Code says its level a moment after the levels. Until then it is the one that it said last, as before the start.
        if harness == "claude", standing == .init(), let own = owns.own(harness, model) { standing = .init(now: effort ?? own, own: own, returns: true) }
        if let own = standing.own { owns.keep(own, harness, model) } else if (standing.now ?? effort) != nil { standing.own = owns.own(harness, model) }
        effortStanding = standing
        if said, !efforts.isEmpty { owns.keep(levels: efforts, harness, model, thinks: thinks(model)) }
        if engine.ultracode != nil { owns.keepSplits(harness, model) }
        if said, let effort, !efforts.contains(effort) { self.effort = nil }
        ultracodeSaid = engine.ultracode
        // Turned on or off by a command, or on by the person's settings: the chat stays so.
        if let on = ultracodeSaid, on != (ultracodeChosen ?? false) { ultracodeChosen = on }
        if !engine.modes.isEmpty { modes = engine.modes }
        models = engine.models
        capabilities = engine.capabilities
    }

    private func live() throws -> any ChatEngine {
        guard let engine, phase == .running else { throw ChatEngineError.notRunning }
        return engine
    }

    // MARK: What the engine says

    /// The least time between two pieces of what streams in that show by themselves. Each has the column laid out again,
    /// a fast model writes 80 or more in a second, and nobody reads them one by one.
    static let pace = Duration.milliseconds(40)

    /// Takes what the engine says as it comes. Pieces that follow one another faster than `pace` are taken together, and
    /// anything else at once, after the pieces before it.
    private func hear(_ event: ChatEvent, run: Int) {
        heardAt = ContinuousClock.now
        if run == runs { heardCount += 1 }
        // Nothing shows of what the app does not know, however much of it comes.
        if case .unread(let name) = event {
            takeWaiting(run)
            guard run == runs else { return }
            following.heard(name)
            return awaitEnd(run)
        }
        guard event.piece, run == runs, heardAt - takenAt < Self.pace else {
            takeWaiting(run)
            take(event, run: run)
            return
        }
        waiting.append((event, Date()))
        guard taking == nil else { return }
        taking = Task { [weak self, due = takenAt + Self.pace] in
            try? await Task.sleep(until: due, clock: .continuous)
            if !Task.isCancelled { self?.takeWaiting(run) }
        }
    }
    private func takeWaiting(_ run: Int) {
        taking?.cancel()
        taking = nil
        takenAt = ContinuousClock.now
        let pieces = waiting
        waiting = []
        for (event, came) in pieces { take(event, run: run, came: came) }
    }

    /// The agents of the whole chat, also of the runs before this one. It is written only as one of them has news, so what shows
    /// them is not drawn again for each word of the reply.
    private(set) var agents = ChatAgents()
    /// What each agent did in a conversation of its own, by the harness's ids, where its engine says it (`ChatEvent.work`).
    private(set) var works: [String: ChatTranscript] = [:]
    /// The conversation set agents to work, in this run or before.
    private(set) var hasAgents = false
    /// Shows what an agent did, as its page has it (`AgentWork`): this conversation has no program and only reads.
    func reads(_ transcript: ChatTranscript) {
        if self.transcript != transcript { self.transcript = transcript }
        if !loaded { loaded = true }
    }
    private func hear(_ event: ChatEvent) {
        var next = agents
        if next.hear(event) { agents = next }
        if !next.all.isEmpty, !hasAgents { hasAgents = true }
        if case .cleared = event { (hasAgents, works) = (false, [:]) }
        meter.agents(transcript.crew != nil || agents.all.contains(where: \.live))
    }
    /// Agents at work that stand in the open turn, in a frame there.
    var framed: Bool {
        guard let turn = transcript.openTurn else { return false }
        let calls = Set(agents.all.lazy.filter(\.live).map(\.call))
        return !calls.isEmpty && turn.items.contains { calls.contains($0.id) }
    }

    /// A step has ended, a subagent's too, that may have changed files without saying which: Undo looks at the folder. So it does while
    /// one runs that takes long.
    private func glance(after event: ChatEvent) {
        var event = event
        while case .child(_, let inner) = event { event = inner }
        let id: String
        switch event {
        case .toolStarted(let call, _, let kind, _):
            // One that goes on for minutes is looked at meanwhile.
            if [.execute, .other].contains(kind) {
                undo.watch(while: { [weak self] in
                    guard case .tool(let step)? = self?.transcript.item(call)?.content else { return false }
                    return [.pending, .running, .runsOn].contains(step.status)
                }) { [weak self] in self?.turns.last }
            }
            return
        case .toolFinished(let call, _, _): id = call
        case .toolUpdated(let call, let update) where update.status.map { [.done, .failed, .runsOn].contains($0) } == true: id = call
        default: return
        }
        guard case .tool(let call)? = transcript.item(id)?.content, [.execute, .edit, .other].contains(call.kind) else { return }
        undo.glance { [weak self] in self?.turns.last }
    }

    /// The browser's refs in a call by the names on the page, from the moment its input is there: the agent looked at the page
    /// before it, so the browser knows them, and once a click has led elsewhere it does not any more.
    private func name(_ event: ChatEvent) {
        var event = event
        if case .child(_, let inner) = event { event = inner }
        let id: String
        switch event {
        case .toolStarted(let call, _, _, _), .toolInput(let call, _), .toolUpdated(let call, _): id = call
        default: return
        }
        guard case .tool(let call)? = transcript.item(id)?.content, call.status == .pending || call.status == .running else { return }
        let names = ChatMCPTool.refs(call, folder: folder).filter { call.names[$0] == nil }.reduce(into: [String: String]()) { $0[$1] = naming($1) }
        if !names.isEmpty { transcript.name(id, names) }
    }
    /// A question about a step in the browser by the same names, wherever it is asked: on its card, in the sidebar, in a
    /// notification. Only where it is asked in the app's own words for that step.
    private func named(_ event: ChatEvent) -> ChatEvent {
        guard case .approval(let id, var approval) = event, let tool = approval.tool, case .tool(let call)? = transcript.item(tool)?.content, !call.names.isEmpty,
              approval.summary == ChatMCPTool.step(call.name, input: call.arguments),
              let said = ChatMCPTool.step(call.name, input: call.arguments, names: call.names) else { return event }
        approval.summary = said
        return .approval(id: id, approval)
    }

    private func take(_ event: ChatEvent, run: Int, came: Date = Date()) {
        guard run == runs else { return }
        if case .work(let agent, let inner) = event {
            works[agent, default: ChatTranscript(session: ChatSession(harness: harness, folder: folder, model: model, permission: permission))].apply(inner)
            meter.clock.take(inner, at: came)
            // What its commands change outside the project is the chat's work, too. The pictures have what they change inside.
            if !replaying { outside.hear(event, in: openTurn) { id in if case .tool(let call)? = works[agent]?.item(id)?.content { call } else { nil } } }
            return
        }
        var holds = false
        // What asks the person now can't wait for the rest: all of it shows, as it comes.
        if again != nil {
            if Self.asks(event) {
                adopt()
                repeating = true
            } else if rehearse(event) { return }
        }
        // Codex goes on with a conversation by saying its turns again: they replace the ones read from its records.
        if replaying, case .turnStarted = event, !earlier.isEmpty {
            shown = earlier
            earlier = []
        }
        if replaying {
            switch event {
            case .turnStarted, .turnEnded, .user: if matched == nil { repeating = true } else { matchAgain(run) }
            default: break
            }
        }
        let event = named(answering(event, run: run))
        if !replaying, comesEarly(event) { return }
        transcript.apply(event)
        if case .user(let id, _) = event, !queued.isEmpty { read(id) }
        if case .unsaid(let id, let kept, let why) = event { unsaid(id, kept: kept, why: why) }
        if !replaying {
            switch event {
            case .usage, .turnEnded(_, .some): if let usage = transcript.usage { counted(usage, at: came) }
            default: break
            }
        }
        hear(event)
        if !replaying { name(event) }
        if !replaying { follow(event, run: run) }
        if !replaying { glance(after: event) }
        if !replaying { outside.hear(event, in: openTurn) { [transcript] id in if case .tool(let call)? = transcript.item(id)?.content { call } else { nil } } }
        if !replaying, case .user = event, underway != nil, !early.isEmpty { placeEarly(under: true) }
        // Under the message whose files were copied in, once: which name each has there.
        if !replaying, case .user = event, let told = toldOf {
            toldOf = nil
            transcript.apply(.notice(id: nil, ChatNote(level: .info, text: LooseFiles.words(told))))
        }
        time(event, at: came)
        if case .user(let id, _) = event, underway != nil, !replaying { landed(as: id) }
        if !replaying {
            stamp(event)
            // Who writes, for the count of what comes; the model may be named only as the program starts.
            if !event.piece { meter.writer = (harness, model) }
            meter.take(event, turn: transcript.openTurn?.id, at: came)
            if !event.piece || meter.losses.answered?.absent == true { watch.follow() }
            for (id, note) in checks.notes(after: event, in: transcript) { transcript.apply(.notice(id: id, note)) }
        }
        if unanswered != nil, !replaying, Self.replies(event) || Self.ends(event) { unanswered = nil }
        let pressed = halted != nil
        if pressed, transcript.openTurn == nil { halted = nil }
        // Stop was pressed while it was on its way: its turn ends as it begins.
        if way?.halted == true, transcript.openTurn != nil, !replaying {
            way?.halted = false
            Task { await stop() }
        }
        if underway != nil, !replaying, Self.ends(event) || { if case .user = event { true } else { false } }() { underway = nil }
        // The line over the conversation is about the wait for the next reply: it goes once the reply begins.
        if notice != nil, !replaying, transcript.openTurn != nil, Self.replies(event) { notice = nil }
        switch event {
        case .session(let id, let named, let mode):
            meter.started(at: came)
            if let id, KeptChat.named(id), id != session {
                let before = session
                session = id
                undo.session = id
                heard(.session(id))
                if let before { movedOn?(before, id) }
            }
            if let named, !named.isEmpty { model = named }
            if let mode { follow(mode) }
            // The engine knows the model's efforts, its modes and its models once the program has said what it has.
            if let engine { offered(by: engine) }
            started(run)
        case .usage(let usage):
            report(usage, request: true)
        case .crew:
            awaited = transcript.openTurn?.id
        case .turnStarted where !replaying:
            wasStopped = false
            undo.began()
            // The lock is looked at again with each turn.
            keeping.proves()
        case .turnEnded(let stop, let usage):
            if let usage { report(usage, request: false) }
            // By now it has said all that it has: no levels with this model, so that a page says that and not that it isn't known.
            // Not as an earlier chat is read again, which some do before they say their levels.
            if !replaying, let engine, engine.efforts.isEmpty, ChatCapabilities.standard(harness).effort, case .endTurn = stop { owns.keep(levels: [], harness, model) }
            if !replaying, notice != nil { notice = nil }
            if !replaying, refusal != nil { refusal = nil }
            if !replaying {
                endedHere = transcript.turns.last?.id
                // Before a queued message goes, which gets a picture of its own.
                if let turn = turns.last {
                    undo.ended(turn)
                    holds = check(after: turn, stop, waits: jumping != nil || !queued.allSatisfy(\.kept))
                }
                keeping.proves()
                if let turn = transcript.turns.last?.id { noteKeptOut(turn) }
                turnOver(stop, pressed: pressed)
            }
        case .ended:
            over(run)
            return
        case .unfollowed(let loss):
            lose(loss)
            // The program goes on in a way nobody sees: it ends, as a closed chat's does.
            if !loss.passing { Task { await end() } }
            return
        case .commands(let list):
            listed = list
            Self.remembered[harness + "\u{0}" + folder] = list
        case .title:
            if let named = transcript.title { heard(.title(named)) }
        case .compaction(_, let compaction):
            // The transcript has dropped the count from before it (see `ChatTranscript`); a size that came with it is
            // reported as any other.
            if compaction.came, !replaying {
                (compacted, newest, gone) = (true, nil, ContextWeight())
                contextEpoch += 1
            }
            if compaction.came, !replaying, transcript.usage?.context == nil { heard(.compacted) }
        case .cleared(let id):
            // A new conversation in the same program: the turns from before go, and the chat follows its id.
            cleared = true
            earlier = []
            before = nil
            (ledger, countedAt, compacted, newest, gone) = (ContextLedger(), nil, false, nil, ContextWeight())
            contextEpoch += 1
            folds = ChatFolds()
            thought = [:]
            thinkingSince = [:]
            notice = nil
            refusal = nil
            if harness == "claude" { recorded = false }
            if let id, KeptChat.named(id), id != session {
                session = id
                heard(.session(id))
            }
            undo.cleared(session)
            checker?.close()
            checker = checking()
        default:
            break
        }
        step(event)
        guard !replaying, let said = state.next(transcript) else { return }
        // The turn is over and its check is not: the chat is still at work, and says how it ended once that is known.
        heldBack = holds ? said : nil
        guard !holds else { return }
        heard(.activity(said.activity, reason: said.reason))
    }

    /// Whether the person said something in the turn.
    static func prompted(_ turn: ChatTurn) -> Bool {
        turn.items.contains { if case .user = $0.content { true } else { false } }
    }

    /// Whether the event is the model's reply under way: its words, its thinking or a tool call.
    static func replies(_ event: ChatEvent) -> Bool {
        switch event {
        case .textDelta, .text, .thinkingDelta, .thinkingSummaryDelta, .thinking, .toolStarted: true
        case .child(_, let inner): replies(inner)
        default: false
        }
    }

    /// Whether the event ends a turn.
    static func ends(_ event: ChatEvent) -> Bool { if case .turnEnded = event { true } else { false } }

    /// Notes when a turn began and how long the model thought, as the events come.
    private func time(_ event: ChatEvent, at now: Date) {
        if transcript.openTurn == nil {
            if turnBegan != nil { turnBegan = nil }
        } else if turnBegan == nil {
            // Of a message of the person's from Return on: the line under it counts on.
            turnBegan = way?.began ?? now
        }
        var inner = event
        while case .child(_, let next) = inner { inner = next }
        switch inner {
        case .thinkingDelta(let id, _), .thinkingSummaryDelta(let id, _):
            if thinkingSince[id] == nil, thought[id] == nil { thinkingSince[id] = now }
        default:
            break
        }
        for (id, since) in thinkingSince {
            guard case .thinking(let thinking)? = transcript.item(id)?.content, thinking.streaming else {
                thinkingSince[id] = nil
                thought[id] = now.timeIntervalSince(since)
                continue
            }
        }
    }

    /// The program has started.
    private func started(_ run: Int) {
        guard run == runs, phase == .starting else { return }
        fetched()
        everStarted = true
        // Asked before the harness is said to run: the field said for a moment that macOS doesn't say that the chat is kept, and grew by a line.
        if keeping.on() { keeping.proves() }
        phase = .running
        // Begun by another way than its card: that it didn't start is no longer so. The message waits over the composer, with Send beside it.
        if way?.failed != nil { way = nil }
        heard(.started)
    }
    private func fetched() {
        if fetchSaid != nil, notice == fetchSaid { notice = nil }
        fetchSaid = nil
    }
    /// The program has gone: it said so, or its stream ended.
    private func over(_ run: Int) {
        guard run == runs else { return }
        if case .ended = phase { return }
        takeWaiting(run)
        cutAgain()
        repeating = false
        var error: String?
        if case .ended(let said) = transcript.session.status { error = said.map(named) }
        if stopping { error = nil }
        if !stopping, setup == nil, let problem = keeping.stopped() { setup = problem; error = problem.words }
        engine = nil
        starting = nil
        listening = nil
        turnBegan = nil
        hookTrust = nil
        phase = .ended(error: error)
        undo.over(turns)
        checker?.lost()
        heldBack = nil
        let lost = error != nil || unfollowed != nil || !stopping
        halted = nil
        // A message sent with Send Now, whose turn was still being stopped, comes back with the queue. It went with a
        // later turn otherwise, by itself.
        if let message = jumping { queued.insert(message, at: 0) }
        jumping = nil
        // Also after an end without an error, as long as the app did not ask for it: the message had no answer.
        line?.leave()
        // One that the harness keeps itself may be in its conversation already: its records say so as it goes on (`sift`).
        if capabilities.adding == .given {
            for place in queued.indices where queued[place].given?.isEmpty == false {
                queued[place].left = .init(queued[place], in: transcript.turns.suffix(1))
                (queued[place].given, queued[place].when, queued[place].kept, queued[place].doubted) = (nil, .end, true, true)
            }
        }
        // The one that stands in the conversation stays there, with why, also where the harness had it and went before a word: it is nowhere else.
        // What was to go goes to the next program, where this one only starts again.
        let words = error ?? Self.wentAway(harness), stands = lost && restarting == nil && (stumbled(words) || standsAlone(words)), goes = restarting != nil && onItsWay
        if !goes || unanswered != nil { underway = nil }
        // What waits for the engine waits on while the program only starts again.
        if restarting == nil || held == nil && !keepsQueue {
            // The message that had no answer comes back before the queue, where the composer holds nothing.
            if lost, !queued.isEmpty, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, attachments.isEmpty, let message = unanswered {
                queued.insert(ChatQueuedMessage(text: message.text, attachments: message.attachments), at: 0)
                unanswered = nil
            }
            if !stands, !goes { unqueue() }
        }
        if !lost { unanswered = nil } else if !stands { giveBack() }
        settleLoss()
        heard(.ended(error: error))
    }

    /// "It didn’t answer", with the harness by its name: the engine says it only of itself.
    private func named(_ said: String) -> String {
        said == ChatEngineError.unread(.silent).errorDescription ? ChatProblem.silence(Harness.named(harness).name) : said
    }
    /// What is said of a program that went without a word of its own.
    static func wentAway(_ harness: String) -> String { Harness.named(harness).name + " stopped." }
    /// The card of a start that failed is done with: the person goes on, or has the message back.
    func lostNoMore() {
        if case .ended = phase { phase = .resting }
        (setup, unfollowed, refusal) = (nil, nil, nil)
    }
    /// The next run begins a conversation of its own, though this one had begun one. A harness that is given its conversation's id
    /// gets another.
    func begins() {
        recorded = false
        session = ChatSurface.named.contains(harness) ? UUID().uuidString.lowercased() : nil
        undo.session = session
        heard(session.map { .session($0) } ?? .forgotten)
    }

    /// The program could not be made or started. Whatever it still says is of a run that is over.
    private func failed(_ error: any Error, run: Int) {
        guard run == runs else { return }
        fetched()
        takeWaiting(run)
        cutAgain()
        if case ChatEngineError.setup(let problem) = error { setup = problem }
        if case ChatEngineError.unread(let loss) = error {
            // One that said nothing answered in no way at all. The app counts it all the same: after two such chats new ones begin in the terminal.
            if loss == .silent { lost(loss) } else {
                lose(loss)
                settleLoss()
            }
        }
        // The engine has said why already, as it went.
        if case .ended = phase { return }
        // What the app itself ended as it started did not fail.
        if stopping { return over(run) }
        if setup == nil, let problem = keeping.stopped() { setup = problem }
        let words = setup?.fence != nil ? setup!.words : named((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        let dropped = engine
        runs += 1
        engine = nil
        starting = nil
        listening = nil
        transcript.apply(.ended(error: words))
        phase = .ended(error: words)
        undo.over(turns)
        if way?.fresh == true { stumbled(words) }
        giveBack()
        heard(.ended(error: words))
        if let dropped { Task { await dropped.stop() } }
    }

    /// Judges from an event whether the harness is still followed. The card of a loss goes once the harness goes on.
    private func follow(_ event: ChatEvent, run: Int) {
        let loss = following.take(event)
        if let shown = unfollowed?.loss {
            switch event {
            // The engine opens a turn for the person's message, also of a program that did not take its first request.
            case .turnStarted: if shown == .wordless || shown == .endless { settleLoss(); unfollowed = nil }
            // The turn went on after all, or ended as any other.
            case .turnEnded(let stop, _): if shown.passing, stop != .cancelled { unfollowed = nil } else { settleLoss() }
            default: if shown == .endless, !following.mayBeOver { unfollowed = nil }
            }
        }
        if let loss {
            lose(loss)
            settleLoss()
        }
        awaitEnd(run)
    }
    /// A reply after which something unknown came, and then nothing for `lullLimit`: the harness may have ended the turn in
    /// a way the app does not know. The card says so, and nothing is stopped: a local model can take minutes to write
    /// what comes next. When the turn goes on, the card goes.
    private func awaitEnd(_ run: Int) {
        if let lull { lull.cancel(); self.lull = nil }
        guard following.mayBeOver, unfollowed == nil, phase == .running, !replaying else { return }
        lull = Task { [weak self, lullLimit] in
            try? await Task.sleep(for: lullLimit)
            guard !Task.isCancelled, let self, run == self.runs, self.phase == .running, self.following.mayBeOver else { return }
            self.lose(.endless)
        }
    }
    private func lose(_ loss: ChatUnread.Loss) {
        unfollowed = ChatUnfollowed(loss: loss, unread: following.unread)
        told = false
    }
    /// The app is told of a loss once, and of one the harness may still get over only once it did not.
    private func settleLoss() {
        guard let unfollowed, !told else { return }
        told = true
        lost(unfollowed.loss)
    }

    /// A request's tokens are added up over the chat; a turn's say only how full the context is.
    private func report(_ usage: ChatUsage, request: Bool) {
        guard !replaying else { return }
        let read = usage.input.map { $0 + (usage.cachedInput ?? 0) } ?? usage.cachedInput
        let report = HookReport(context: usage.context, input: request ? read : nil, output: request ? usage.output : nil)
        guard !report.empty else { return }
        heard(.report(report, window: usage.window))
    }

    /// The end of a tool call, in fingerprints, for Notice Stuck Chats: as a harness's hook says it after the tool ran.
    /// A call that the person stopped did not fail, and is left out.
    /// `agent`: the call of the subagent that did it, whose steps are counted by themselves. Of a call that ends without that word
    /// the conversation knows whose it is, as with the ones that Mistral Vibe's subagents ask about. One that is known by its
    /// question alone (`AcpEngine.settle`) is nobody's.
    private func step(_ event: ChatEvent, by agent: String? = nil) {
        guard !replaying else { return }
        switch event {
        case .child(let parent, let inner):
            step(inner, by: parent)
        case .turnStarted:
            order = StepOrder()
        case .toolStarted(let id, _, _, _):
            order.begins(id)
        case .toolUpdated(let id, let update) where update.status == .done:
            step(id, nil, failed: false, by: agent, known: false)
        case .toolFinished(let id, let output, let failed):
            if failed, output?.hasPrefix("[Request interrupted by user") == true { return }
            step(id, output, failed: failed, by: agent, known: true)
        default:
            break
        }
    }
    private func step(_ id: String, _ output: String?, failed: Bool, by agent: String?, known: Bool) {
        guard let item = transcript.item(id), case .tool(let call) = item.content else { return }
        // Copilot CLI counts a command that ended with an error as done, and says its exit code in the text.
        let failed = failed || harness == "copilot" && (output.flatMap(HookEvents.exitCode) ?? 0) != 0
        // Copilot CLI and Hermes Agent say no tool's name over ACP, and the call is called by its line: "npm test", "terminal: npm test".
        let name = HookEvents.token(call.name, limit: 64) ?? call.name.range(of: ": ").flatMap { HookEvents.token(String(call.name[..<$0.lowerBound]), limit: 64) } ?? call.kind.rawValue
        // Oh My Pi has one call for all the agents it starts at once, which ends again as each of them does.
        if known, order.again(id), ChatToolWords.delegates.contains(name) { return }
        // Hermes Agent says no input either, and what a call does in its line alone: "npm test", "echo new + 2 commands".
        let untold = call.input.isEmpty, line = untold && ChatToolWords.runs(call) && !ChatToolWords.delegates.contains(name) ? ChatShellWords.bare(call.title, tool: name) : nil
        // Codex names an edit's file alone, and says what changed in it beside: two edits of one file are not the same call.
        // Of an edit made without asking it says only the file, and the same words at each end: each is another one, and what fails is counted by the file.
        let blind = untold && call.kind == .edit && call.diffs.isEmpty, file = blind ? ChatShellWords.bare(call.title, tool: name) : nil
        let changed = (untold ? "\n" + call.title : "") + (blind ? "\n" + id : "") + (call.kind == .edit ? call.diffs.map { diff in "\n" + diff.path + diff.hunks.flatMap(\.lines).filter { $0.kind != .context }.map { "\n\($0.kind)" + $0.text }.joined() }.joined() : "")
        guard var step = HookEvents.step(name: name, input: line.map { ["command": $0] as Any } ?? file.map { ["path": $0] as Any } ?? call.input, more: changed, failed: failed, error: failed ? output : nil,
                                         answer: output ?? call.output, exact: !ChatMCPTool.steps(call).isEmpty, key: key)
        else { return }
        if call.kind == .edit || line?.range(of: #" \+ \d+ commands?$"#, options: .regularExpression) != nil { step.changes = true }
        step.agent = (agent ?? item.parent).map { HookPrint.of($0, key: key) }
        if !known { step.loose = true } else if order.ends(id, as: (step.agent ?? "") + (step.file ?? step.call)) { step.beside = true }
        heard(.report(HookReport(step: step), window: nil))
    }

    /// `next` after `before`, a turn whose id is taken renamed, so that each turn of the chat has an id of its own.
    /// Items too: the Chat view tells them apart by their ids, and a program started again counts its own from the
    /// start, as `note-1`. One of `before` whose id comes again in `next` is renamed, as are the items it is the parent
    /// of: `next`'s keep the program's ids, by which it is answered.
    static func joined(_ before: [ChatTurn], _ next: [ChatTurn]) -> [ChatTurn] {
        guard !before.isEmpty else { return next }
        var taken = Set(before.map(\.id)), all = distinct(before, from: next)
        for turn in next {
            var id = turn.id, number = 2
            while taken.contains(id) {
                id = "\(turn.id)-\(number)"
                number += 1
            }
            taken.insert(id)
            all.append(id == turn.id ? turn : ChatTurn(id: id, items: turn.items, stop: turn.stop, usage: turn.usage, diffs: turn.diffs,
                                                       began: turn.began, ended: turn.ended))
        }
        return all
    }
    /// `before` with each item whose id is one of `next`'s renamed.
    private static func distinct(_ before: [ChatTurn], from next: [ChatTurn]) -> [ChatTurn] {
        let coming = Set(next.lazy.flatMap(\.items).map(\.id))
        guard !coming.isEmpty, before.contains(where: { $0.items.contains { coming.contains($0.id) } }) else { return before }
        var used = coming.union(before.lazy.flatMap(\.items).map(\.id)), renamed: [String: String] = [:]
        for turn in before {
            for item in turn.items where coming.contains(item.id) && renamed[item.id] == nil {
                var number = 2
                while used.contains("\(item.id)-\(number)") { number += 1 }
                renamed[item.id] = "\(item.id)-\(number)"
                used.insert("\(item.id)-\(number)")
            }
        }
        return before.map { turn in
            guard turn.items.contains(where: { renamed[$0.id] != nil || $0.parent.flatMap { renamed[$0] } != nil }) else { return turn }
            var changed = turn
            changed.items = turn.items.map { item in
                ChatItem(id: renamed[item.id] ?? item.id, content: item.content, parent: item.parent.map { renamed[$0] ?? $0 })
            }
            return changed
        }
    }
}

/// The files one turn changed, for the Chat view's Changes pane.
struct ChatChanges: Equatable, Sendable {
    /// The turn, by its id.
    var turn: String
    /// What it did to each file, in the order it first changed them.
    var files: [DiffModel]

    /// What a turn changed: the whole of it where the harness says so (Codex does), else what each edit that was made
    /// changed. An edit that was refused or stopped changed nothing.
    static func of(_ turn: ChatTurn) -> [DiffModel] {
        if !turn.diffs.isEmpty { return merged(turn.diffs) }
        var diffs: [DiffModel] = []
        for item in turn.items { if case .tool(let call) = item.content, call.status == .done { diffs += call.diffs } }
        return merged(diffs)
    }
    /// What a turn changed that the person reviews: all of it but the harness's own files, such as the plan Claude Code
    /// writes in plan mode. A file outside the project stays, and says so (`outside`): a write there is the one to see.
    static func of(_ turn: ChatTurn, in folder: String) -> [DiffModel] {
        of(turn).filter { !own($0.path, folder: folder) }
    }
    /// Where Claude Code keeps the plans its tools write: `plans` in its folder, which is `CLAUDE_CONFIG_DIR`, else
    /// `.claude` in `$HOME`, as for its transcripts (`Sessions.root`). A chat's Claude Code runs with the app's
    /// environment, and the app sets neither for it, endpoint chats too; `$HOME` may be another than the account's.
    static func plans(_ environment: [String: String] = env) -> String {
        let custom = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        let home = environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory()
        return plain(custom ?? home + "/.claude") + "/plans"
    }
    /// Whether a changed file is one of the harness's own (see `of(_:in:)`), in `plans`, by its path as written, its
    /// "." and ".." taken out: a path that goes out of the folder again with ".." is not.
    static func own(_ path: String, folder: String, plans: String = plans()) -> Bool {
        plain(absolute(path, folder: folder)).hasPrefix(plain(plans) + "/")
    }
    /// Whether a changed file is outside the chat's folder, where Review does not take changes back. Both are compared
    /// as the disk has them: a relative path from the folder, "." and ".." taken out, links followed, and /tmp and
    /// /private/tmp the same. Without a folder, nothing is.
    static func outside(_ path: String, folder: String) -> Bool {
        guard !folder.isEmpty else { return false }
        return !within(resolved(absolute(path, folder: folder)), resolved(folder))
    }
    /// Whether `path` is `root` or in it, both as `resolved` gives them.
    static func within(_ path: String, _ root: String) -> Bool {
        root == "/" || path == root || path.hasPrefix(root + "/")
    }
    /// A path from the root: "~" expanded, to `$HOME` as the harness has it, and a relative one from the folder.
    static func absolute(_ path: String, folder: String) -> String {
        let expanded = path == "~" || path.hasPrefix("~/") ? home + path.dropFirst() : (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? expanded : folder + "/" + expanded
    }
    /// A file's own place: the links on the way to it are followed, and not one that it is itself.
    static func placed(_ path: String, folder: String) -> String {
        let whole = absolute(path, folder: folder) as NSString
        return resolved(whole.deletingLastPathComponent) + "/" + whole.lastPathComponent
    }
    /// A path as the disk has it: the links of the part of it that is there followed, as `realpath` does, and the rest,
    /// a file not made yet or one deleted, added with its "." and ".." taken out; without the "/private" that /tmp and
    /// /var are links into, which `realpath` puts in.
    static func resolved(_ path: String) -> String {
        let parts = path.split(separator: "/").map(String.init)
        for count in stride(from: parts.count, through: 0, by: -1) {
            guard let real = realpath("/" + parts.prefix(count).joined(separator: "/"), nil) else { continue }
            defer { free(real) }
            return plain(([String(cString: real)] + parts.dropFirst(count)).joined(separator: "/"))
        }
        return plain(path)
    }
    /// A path with its "." and ".." taken out, as written, without asking the disk; and without the "/private" that
    /// /tmp and /var are links into.
    static func plain(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        if parts.first == "private", parts.count > 1, ["tmp", "var", "etc"].contains(parts[1]) { parts.removeFirst() }
        return "/" + parts.joined(separator: "/")
    }
    /// Changes put together by file, a file's hunks one after another as they were made. A file that moved goes by
    /// its new name.
    static func merged(_ diffs: [DiffModel]) -> [DiffModel] {
        var files: [DiffModel] = [], places: [String: Int] = [:]
        for diff in diffs {
            guard let index = places[diff.path] ?? diff.oldPath.flatMap({ places[$0] }) else {
                places[diff.path] = files.count
                files.append(diff)
                continue
            }
            if diff.path != files[index].path { places[diff.path] = index }
            files[index] = join(files[index], diff)
        }
        return files
    }
    /// A file's change with the next one after it.
    static func join(_ file: DiffModel, _ diff: DiffModel) -> DiffModel {
        var file = file
        file.hunks += diff.hunks
        file.numbered = file.numbered && diff.numbered
        file.binary = file.binary || diff.binary
        // Written over whole once, what it held before that is not known.
        file.overwritten = file.overwritten || diff.overwritten
        file.deleted = diff.deleted
        if diff.path != file.path {
            file.oldPath = file.oldPath ?? file.path
            file.path = diff.path
        }
        return file
    }
}

extension Task where Success == Void, Failure == Never {
    /// Whether it is over within `limit`. It goes on after that, and nobody waits for it: a task group would, as a task
    /// that waits for another's end does not stop waiting when it is cancelled.
    func finishes(within limit: Duration) async -> Bool {
        let (first, say) = AsyncStream.makeStream(of: Bool.self)
        let timer = Task<Void, Never> {
            try? await Task<Never, Never>.sleep(for: limit)
            say.yield(false)
        }
        _ = Task<Void, Never> {
            await value
            say.yield(true)
        }
        defer { timer.cancel() }
        return await first.first { _ in true } ?? false
    }
}
