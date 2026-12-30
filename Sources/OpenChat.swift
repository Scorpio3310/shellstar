import AppKit
import SwiftTerm

/// A chat that runs in the window. It owns its terminal view and the process in it, and both live
/// until the chat is closed: the window only borrows the view to show it. (A "session" is a saved
/// transcript, see `Sessions`.)
@MainActor @Observable
final class OpenChat: Identifiable, LocalProcessTerminalViewDelegate {
    enum Phase: Equatable {
        /// Waiting for its place in the window, so that the program starts at the size it will have.
        case starting
        case running
        /// The exit status, or nil when a signal ended it or it never started.
        case ended(Int32?)
    }
    nonisolated let id = UUID()
    let folder: String
    let name: String
    private(set) var model: String
    /// The harness that runs in it, by oMLX's name for it.
    private(set) var tool: String
    var harness: Harness { Harness.named(tool) }
    private(set) var mode: ChatMode
    /// The engine its conversation runs on, as it was when the chat started. The watch asks it whether it answers
    /// (see `ChatWatch`). Nil for a harness's update, which needs none, and for a row from the last run until it goes on.
    private(set) var engine: (any Engine)?
    private(set) var phase = Phase.starting {
        didSet {
            if phase == .starting { halted = false }
            if phase == .running, let engine { ran = (engine, model) }
        }
    }
    /// The engine and the model that a program of this row last ran on. Nil where none has run: `engine` alone may be one that it is only
    /// to go on on.
    @ObservationIgnored private(set) var ran: (engine: any Engine, model: String)?
    /// The app stopped this run itself (`OpenChats.halt`), as for Block Internet: it did not stop by itself, whatever the
    /// signal that ended it says.
    var halted = false
    /// What the program called its terminal (OSC 0 and 2), cleaned up. Empty until it does.
    private(set) var title = ""
    /// What the conversation it went on with is called in its harness's records, when it was chosen from the list.
    private(set) var topic = ""
    /// A bell or a notification arrived while nobody was looking.
    var attention = false
    /// Why it asked for attention. Nil while it has no mark.
    var call: ChatCall?
    /// Why its program's last turn stopped, while the program still runs and has not gone on since. Unlike the mark,
    /// this stays when the chat is looked at: the bar over its terminal offers what can help.
    private(set) var trouble: ChatCall?
    /// The conversation takes most of its model's context window, as the line under the chat or the harness's hooks
    /// last said it.
    var crowded = false
    /// The context window of the model the chat runs on, where the engine says: as it was when the chat started, and
    /// as the line under the chat last found it. The hooks' counts are held against it.
    @ObservationIgnored var limit: Int?
    /// When its program last said something of itself, through the terminal or its hooks (see `ChatTurns`).
    @ObservationIgnored private(set) var spoke = Date.distantPast
    /// The chat moves to its other mode once the reply that is being written has ended (see `PickerState.requestMove`).
    var movesLater = false
    /// It starts again by itself, with switches that waited for its reply's end, while the person is elsewhere: they stay there.
    @ObservationIgnored var aside = false
    /// What waits for that end.
    @ObservationIgnored var leaving: Task<Void, Never>?
    /// Another chat of its harness has started in its folder since this run began, or ran there as it did: the folder's
    /// newest conversation may be that one's (see `OpenChats.mix`).
    @ObservationIgnored var mixed = false
    /// The person has pressed Return in this run's terminal.
    @ObservationIgnored private(set) var wrote = false
    /// When its terminal's program started.
    @ObservationIgnored private(set) var began: Date?
    /// Its program has said in this run that it works on a turn.
    @ObservationIgnored private(set) var worked = false
    /// It began a new conversation in this run, and nobody knows which: perhaps none yet.
    var unknown: Bool { mode == .new && session == nil && !dormant }
    /// What the terminal was called before its program took the name away, as Codex and OpenCode do while they quit.
    @ObservationIgnored private var called = ""
    /// The Mac is not to fall asleep while this chat runs. `OpenChats.keepAwake` sets it, and it stays
    /// with the chat when the chat ends, for the next run in the same row.
    var keepsAwake = false
    /// What the program says it is doing, when it says so: through the terminal, as Claude Code, Codex, Pi, Hermes
    /// and Mistral Vibe do, or through its hooks, as Copilot CLI and OpenCode do. The others ring the bell or post a
    /// notification when they want the person, and say nothing in between.
    private(set) var activity: ChatActivity?
    /// What the harness's hooks have said about the chat's tokens. Nil until they say anything.
    private(set) var usage: HookUsage?
    /// What the chat may be going in circles with, while its program is at work (see `StuckWatch`): the bar over its
    /// terminal and its row say it. Nil while nothing is found, once the person put it away, and with Notice Stuck
    /// Chats off.
    private(set) var stuck: StuckFinding?
    @ObservationIgnored private var watch = StuckWatch()
    /// What a task of Run Later and a chat on its own end by, whether or not the person has Notice Stuck Chats on (`StuckFinding.ends`).
    var circles: StuckFinding? { watch.ending }
    /// The chat is on its own (Go On Without Me): the Mac stays awake for it, and it calls nobody until that is over. It is the
    /// person's all the same, and isn't put behind their others on the engine, as a task of Run Later is.
    var away: AwayRunner?
    /// The mode it was in before that, for as long as it is on its own. The stricter of that and the one it is in is kept with it
    /// (`PickerState.stricter`): no quit and no crash leaves one that asks less than either. Once that is over the one its composer shows is.
    var modeBefore: ChatPermission?
    /// The mode that it is on its way back to. Until it is there it asks first, and says so.
    @ObservationIgnored private(set) var returning: ChatPermission?
    @ObservationIgnored private var returns: Task<Void, Never>?
    /// The person chose a mode since its last time away began: Put Back leaves that one.
    @ObservationIgnored var choseMode = false
    /// A task of Run Later that is at work: nobody waits for it, so it calls nobody. The list says in the morning how it went.
    @ObservationIgnored var unattended = false
    /// Splash takes up its model for a message that waits for that: it has its turn on the engine meanwhile.
    var loads = false
    /// Where Splash was as the chat's program started, which knows it by that address.
    @ObservationIgnored var splashPort: Int?
    /// The context window that its program was told as it started, where its server may have another by now: one of Splash's gets its window as
    /// it starts. The program goes by this one until it starts again.
    var told: Int?
    /// Notice Stuck Chats. `OpenChats` sets it.
    @ObservationIgnored var noticesStuck = true {
        didSet { if noticesStuck != oldValue { refreshStuck() } }
    }
    /// Why the newest turn stopped, as a harness's hooks said it. Claude Code's comes from its transcript instead.
    @ObservationIgnored private(set) var turnReason: String?
    /// What the project's check came to, while the end of its turn is told.
    @ObservationIgnored private(set) var verdict: ChatCall?
    /// The trouble in the chat's row, where it is the check's.
    @ObservationIgnored private var unchecked: ChatCall?
    /// When the hook that last said what the chat does was started (mach absolute time). A harness may start its
    /// hooks for two events at once, and their reports then race: one started earlier says something older.
    @ObservationIgnored private var hookStarted: UInt64 = 0
    /// The program has reported through the terminal (OSC 7501). Codex, Pi, Hermes and Mistral Vibe do, as Claude
    /// Code does, and their reports come in step with what the terminal shows, so they say what the chat does.
    @ObservationIgnored private var speaks = false
    /// What the harness's hooks said it waits for, while it speaks for itself. Codex says that it waits for an
    /// approval, but not for which.
    @ObservationIgnored private var hookCall: ChatCall?
    /// A bell or notification that the person heard while looking at the chat, from a program that says nothing about
    /// itself and so never says that it stopped waiting. It counts until they press Return in the chat, or have been
    /// reminded of it once.
    @ObservationIgnored private var rung: ChatCall?
    /// Why nothing could be started, when nothing could.
    private(set) var failure = ""
    /// The conversation that runs in it, by its harness's own name for it, once that is known. It is
    /// what Resume under the ended chat goes on with, and what is kept for the next start.
    private(set) var session: String?
    /// Listed again from the last time the app ran. Nothing has run in this row since.
    private(set) var dormant = false
    /// The terminal. A run of the chat has one view from start to end, whatever the window shows meanwhile.
    private(set) var view: LocalProcessTerminalView

    @ObservationIgnored private var launch: ChatLaunch?
    /// What the row ran before this run, while it is still being ended: the run starts once that has gone, since two
    /// programs on one conversation lose each other's messages (see `hold(until:)`).
    @ObservationIgnored private var holding: Task<Void, Never>?
    @ObservationIgnored private var holds = 0
    /// `begin` was asked for while the run waited.
    @ObservationIgnored private var beginsHeld = false
    /// The words that started this run's harness in the mode and at the effort the chat had in the Chat view, when the
    /// run began with a move from there (see `ChatSurface.terminalWords`). Resume starts it with them again.
    @ObservationIgnored private(set) var moveWords: [String] = []
    /// A Hermes Agent chat's pass for the browser, for this run. Its folder goes when the run ends.
    var browserPass: HermesBrowser.Pass? { shellPass ?? piped?.browserPass }
    @ObservationIgnored private var shellPass: HermesBrowser.Pass?
    /// The pass this conversation had in the Chat view, once it goes on in the terminal. Hermes's gateway keeps the MCP
    /// server that the conversation got there, and that server says this pass for as long as the gateway runs.
    var formerPass: String? { viewPass.flatMap { $0.session == session ? $0.code : nil } }
    @ObservationIgnored private var viewPass: (session: String, code: String)?
    /// The run's own proxy, which watches its connections. It stops when the run ends.
    var network: ChatNetwork? { shellNetwork ?? piped?.network }
    @ObservationIgnored private var shellNetwork: ChatNetwork?
    /// The chat's own way to its engine while its programs run: see `EngineDoor`.
    var door: EngineDoor? { shellDoor ?? piped?.door }
    @ObservationIgnored private var shellDoor: EngineDoor?
    @ObservationIgnored private var leader: ProcessEntry?
    /// Keep to This Folder for the run that goes on, or the last one. Nil before any.
    var fence: ChatFence?
    /// What the person chose of it for this chat alone, in its mode menu. Nil: as its project says.
    var fenceChoice: Fence.Setting?
    /// What the engine of its Chat view was made with.
    @ObservationIgnored var madeWith: NetSwitches?
    /// The engine that start is made for.
    @ObservationIgnored var madeOn: (any Engine)?
    /// The next run starts without it, and only that one: the card of a chat that could not be kept.
    @ObservationIgnored var unfencedOnce = false
    /// How the program on pipes ended, until the next one starts.
    var pipeStatus: Int32? { piped?.status }
    /// The run's program in the Chat view, on pipes, with its proxy and pass (see `ChatPipeRun`).
    @ObservationIgnored private var piped: ChatPipeRun?
    /// The chat's shell while it runs in its terminal, or in the Chat view the program on pipes. Everything the chat
    /// started descends from it: the hooks, the browser's helper and the proxy know the chat by it.
    var process: ProcessEntry? { leader ?? piped?.leader }
    /// What an ended run left running, such as a server that the tool started in the background.
    @ObservationIgnored private var leftovers: [ProcessEntry] = []
    /// Stands between the terminal and the clipboard. The view does not keep it alive.
    @ObservationIgnored private var gate: TerminalGate?
    @ObservationIgnored private var observation: TerminalOscObservation?
    /// A bell, a notification escape or a status report says that the chat wants the person.
    @ObservationIgnored var signalled: (OpenChat, ChatCall) -> Void = { _, _ in }
    /// The program went back to work by itself, so it no longer waits for anyone.
    @ObservationIgnored var calmed: (OpenChat) -> Void = { _ in }
    /// What the chat may be going in circles with changed. True: something the person has not been told of in this turn.
    @ObservationIgnored var stuckChanged: (OpenChat, Bool) -> Void = { _, _ in }
    /// The program says that it has finished what it was asked, or that it stopped in an error. What to tell the
    /// person depends on how the turn ended, which only the conversation's own record says. True: an error.
    @ObservationIgnored var finished: (OpenChat, Bool) -> Void = { _, _ in }
    /// The person stopped the turn.
    @ObservationIgnored var interrupted: (OpenChat) -> Void = { _ in }
    /// Counts what the program has reported about itself. A word about a turn that comes late is dropped when the
    /// program has said something since.
    @ObservationIgnored private(set) var reports = 0
    @ObservationIgnored var ended: (OpenChat) -> Void = { _ in }
    @ObservationIgnored var bell: (LocalProcessTerminalView) -> Void = { $0.playDefaultBell() }
    /// A page on this Mac that the chat's program printed, or that the person clicked in the terminal.
    @ObservationIgnored var devServer: (OpenChat, URL, DevServerSource) -> Bool = { _, _, _ in false }
    /// A file whose path the person clicked in the terminal (see `OpenChats.opensFile`).
    @ObservationIgnored var opensFile: (OpenChat, URL, Int?) -> Bool = { _, _, _ in false }
    /// The person pressed Return in the chat's terminal, which sends what they wrote to the program. Only the key
    /// counts: SwiftTerm hands what is typed and pasted to the program directly, past `TerminalGate`, which sees only
    /// the terminal's own replies and mouse reports.
    @ObservationIgnored var submitted: (OpenChat) -> Void = { _ in }
    /// The harness's hooks or Claude Code's status line counted another request: what fills the context changed.
    @ObservationIgnored var counted: (OpenChat) -> Void = { _ in }
    /// What the chat runs is being told to go on after Ctrl+Z (see `goOn`).
    @ObservationIgnored private var continuing: Task<Void, Never>?
    /// The addresses this chat's terminal has shown already, so that each is offered once.
    @ObservationIgnored let servers = DevServerWatch()

    private init(folder: String, launch: ChatLaunch?, mode: ChatMode, model: String, tool: String, engine: (any Engine)?, font: NSFont,
                 theme: TerminalTheme) {
        self.folder = folder
        name = Project(path: folder).name
        self.model = model
        self.tool = tool
        self.mode = mode
        self.engine = engine
        self.launch = launch
        moveWords = launch?.moveWords ?? []
        shellPass = launch?.browserPass
        shellNetwork = launch?.network
        shellDoor = launch?.door
        view = OpenChat.makeView(font: font, folder: folder)
        adopt(view, theme: theme)
    }
    convenience init(_ launch: ChatLaunch, mode: ChatMode, model: String, tool: String = Harness.standard, session: String? = nil,
                     engine: (any Engine)? = nil, font: NSFont, theme: TerminalTheme) {
        self.init(folder: launch.directory, launch: launch, mode: mode, model: model, tool: tool, engine: engine, font: font, theme: theme)
        self.session = session
    }
    /// A chat from the last time the app ran: a row and an empty terminal, with no program behind
    /// them. It stays that way until someone asks for it to go on.
    /// `engine`: the one it ran on, where that is not its project's.
    static func kept(_ item: KeptChat, engine: (any Engine)? = nil, font: NSFont, theme: TerminalTheme) -> OpenChat {
        let chat = OpenChat(folder: item.folder, launch: nil, mode: item.session == nil ? .continue : .resume, model: item.model,
                            tool: item.harness, engine: engine, font: font, theme: theme)
        chat.phase = .ended(nil)
        chat.dormant = true
        chat.session = item.session
        if item.surface != .chat { chat.heldComposer = item.composer?.words }
        // What it was called, and the mode it was in in the Chat view, which only some harnesses' records say.
        if let title = item.title { chat.name(topic: title) }
        // And what its column showed that the harness's records may not keep (`KeptTurn`).
        if let session = item.session, item.mode != nil || item.ultracode != nil || !(item.turns ?? []).isEmpty {
            chat.leftChatView = ChatLeft(session: session, permission: item.mode.map(ChatPermission.init(rawValue:)),
                                         marks: KeptTurn.turns(item.turns ?? []), ultracode: item.ultracode)
        }
        // The terminal would be blank otherwise, and a blank terminal looks like a fault.
        chat.view.feed(text: "\r\n  \u{1B}[2mThis chat was open when \(appName) last quit.\r\n"
                       + "  Nothing runs here until you continue it or start a new one.\u{1B}[0m\r\n")
        return chat
    }
    /// A new chat that begins in the Chat view, with no terminal first (see `beginInChat`).
    static func conversing(folder: String, model: String, tool: String, engine: (any Engine)?, font: NSFont,
                           theme: TerminalTheme) -> OpenChat {
        OpenChat(folder: folder, launch: nil, mode: .new, model: model, tool: tool, engine: engine, font: font, theme: theme)
    }
    /// What the conversation is called, as far as its harness's records say. Until a program in the
    /// row gives its terminal a title of its own.
    func retitle(_ text: String) {
        guard dormant, title.isEmpty else { return }
        title = TerminalText.plain(text)
    }
    /// The conversation chosen from the list is called this. The row shows it while the program's own title says less.
    func name(topic text: String) {
        topic = TerminalText.plain(text)
    }
    /// A message's first line with words in it, as a chat's name.
    static func firstLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }
    /// The conversation that runs here turned out to be this one.
    func note(session id: String) {
        guard !over, KeptChat.named(id), session != id else { return }
        session = id
    }
    /// Which conversation it was, told only as its program quit.
    func learned(session id: String) {
        guard over, session == nil, KeptChat.named(id) else { return }
        session = id
    }
    /// A chat in a given state with no program behind it and none to come. The pictures of the
    /// window that the checks draw are made from these.
    static func still(folder: String, model: String, tool: String = Harness.standard, mode: ChatMode = .new, phase: Phase, title: String = "",
                      attention: Bool = false, call: ChatCall? = nil, activity: ChatActivity? = nil, trouble: ChatCall? = nil,
                      engine: (any Engine)? = nil, session: String? = nil) -> OpenChat {
        let chat = OpenChat(folder: folder, launch: nil, mode: mode, model: model, tool: tool, engine: engine,
                            font: TerminalFont.font(TerminalFont.standard), theme: .light)
        chat.phase = phase
        chat.title = TerminalText.plain(title)
        chat.attention = attention
        chat.call = call
        chat.activity = activity
        chat.trouble = trouble
        chat.session = session
        return chat
    }

    /// The launcher script's exit status when it could start nothing.
    static let unstarted: Int32 = 78
    var running: Bool { phase == .running }
    var over: Bool { if case .ended = phase { true } else { false } }
    /// What to tell the person about how the run ended by itself. Nil while it runs, when it ended well or by a key
    /// the person pressed, and for a row from the last run. A run that the app ended never gets this far: closing a
    /// chat or quitting takes its terminal down first. One that the app stopped, to go on with other switches, has none too.
    var stop: ChatCall? {
        guard case .ended(let code) = phase, !dormant, !halted else { return nil }
        return ChatStop.call(code: code, failure: failure, harness: harness.name, update: mode == .update)
    }
    /// The second line of the chat's row. A chat that waits says what it waits for, and one that stopped says why.
    /// A full context is said while nothing else is going on.
    var subtitle: String {
        if attention {
            if call?.stuck == true, let stuck { return StuckWords.line(stuck) }
            return (call ?? ChatCall().said(of: harness.name)).line
        }
        // Seen, but not over: the bar over its terminal still says why, and so does its row.
        if running, let trouble { return trouble.line }
        if let held = conversation?.held { return held.line }
        if let stuck { return StuckWords.line(stuck) }
        if crowded && running && activity != .working { return OpenChat.crowdedLine }
        if !title.isEmpty && !OpenChat.namesOnly(name, title) { return title }
        if !topic.isEmpty { return topic }
        if dormant && !title.isEmpty { return title }
        if dormant { return "\(harness.name) chat" }
        return mode == .update ? (over ? "\(harness.name) update" : "Updating \(harness.name)") : mode.label
    }
    /// What the bar under an ended chat says.
    var outcome: String {
        guard case .ended(let code) = phase else { return "" }
        if !failure.isEmpty { return failure }
        if dormant { return "Open when \(appName) last quit" }
        if mode == .update {
            switch code {
            case 0: return "\(harness.name) update finished"
            // The shell found no such program, or was not allowed to run it.
            case let code? where [126, 127].contains(code): return "The update could not be started (code \(code))"
            case let code?: return "The update ended with an error (code \(code))"
            case nil: return "The update was stopped"
            }
        }
        switch code {
        case 0: return "Chat ended"
        // The launcher script started nothing, and has said why in the terminal.
        case OpenChat.unstarted: return "The chat could not be started"
        // The shell found nothing to run, or was not allowed to run it.
        case let code? where [126, 127].contains(code): return "The chat could not be started (code \(code))"
        // The words of the row and the notification: "Pi stopped (SIGKILL)", "Codex stopped (exit code 1)".
        default: return ChatStop.call(code: code, harness: harness.name)?.headline ?? "Chat ended"
        }
    }
    static let crowdedLine = "Context almost full"
    /// What runs in it, for a tooltip: the model, or for an update run the harness.
    var about: String { model.isEmpty ? harness.name : model }
    /// Whether a terminal's title says no more than the folder's name, as Pi's "π - shellstar" does. The row names
    /// the folder already, so it shows what the chat is instead.
    static func namesOnly(_ folder: String, _ title: String) -> Bool {
        guard !folder.isEmpty, let range = title.range(of: folder) else { return false }
        var rest = title
        rest.removeSubrange(range)
        return rest.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count <= 2
    }
    var status: String {
        stopped ? "Stopped" : attention ? "Needs attention" : dormant ? "Not running" : over ? "Ended"
            : conversation?.folderTrust != nil ? "Waiting for you" : phase == .starting ? "Starting"
            : asks ? "Waiting" : conversation?.held?.line ?? (stuck != nil ? "May be stuck" : activity == .working ? "Working" : "Running")
    }
    /// Its program says that it waits for the person.
    private var asks: Bool { if case .waiting = activity { true } else { false } }
    /// What the chat still waits for, after the person has seen it ask: what its program says it waits for, or for a
    /// program that says nothing about itself, the bell or notification they heard while looking at it.
    var waiting: ChatCall? {
        guard running else { return nil }
        guard let activity else { return rung }
        if case .waiting(let call) = activity { return call.said(of: harness.name) }
        return nil
    }
    /// What to remind the person of as they look away from the chat. A program that says what it does is taken at its
    /// word each time. A bell is reminded of once: nothing says whether it was answered.
    func reminder() -> ChatCall? {
        defer { rung = nil }
        return waiting
    }
    /// It stopped by itself: its turn ended in an error and nobody has looked since, its program runs on after such
    /// a turn and has not gone back to work, or its program is gone after it quit with an error or was killed.
    var stopped: Bool { (attention && call?.stopped == true) || (running && trouble != nil) || stop != nil }
    /// Whether this chat is what keeps the Mac awake right now.
    var wakeful: Bool { keepsAwake && !over }

    private static func makeView(font: NSFont, folder: String) -> LocalProcessTerminalView {
        // The size is a stand-in until the window gives the view its place.
        let view = ChatTerminal(frame: NSRect(x: 0, y: 0, width: 800, height: 500), font: font, options: TerminalOptions(scrollback: 10_000, ansi256PaletteStrategy: .xterm))
        view.folder = folder
        view.glyphFallbackProvider = TerminalGlyphs.shared
        // Option makes @ [ ] { } \ | on a Slovenian keyboard and many others, so it types and is not Meta.
        // Option with an arrow stays Meta: Claude Code moves by word with it.
        view.optionAsMetaKey = false
        view.optionAsMetaKeyForFunctionalKeys = true
        // A program picks its colours for a dark terminal or a light one without knowing which this is.
        // Text that would be too faint on this background is drawn just dark or light enough to read.
        view.minimumContrastRatio = 4.5
        return view
    }
    private func adopt(_ view: LocalProcessTerminalView, theme: TerminalTheme) {
        view.processDelegate = self
        // Left to itself, SwiftTerm lets whatever is printed read and replace the clipboard.
        gate = TerminalGate(view)
        view.terminalDelegate = gate
        gate?.opensLink = { [weak self] url in
            guard let self else { return false }
            return self.devServer(self, url, .link)
        }
        gate?.opensFile = { [weak self] link in
            guard let self, let found = ChatTerminal.file(link, folder: self.folder) else { return false }
            return self.opensFile(self, found.url, found.line)
        }
        gate?.printed = { [weak self] view, start, end in
            guard let self, view === self.view else { return }
            self.servers.watch(view, from: start, to: end) { [weak self] url, announced in
                guard let self else { return }
                _ = self.devServer(self, url, announced ? .printed : .mentioned)
            }
        }
        theme.apply(to: view)
        // OSC 9 and 777 arrive as `notificationPosted`. OSC 99 has no callback of its own.
        // The handler runs on a queue of SwiftTerm's, so it only passes the word on.
        observation = view.observeOscEvents(codes: [99]) { [weak self] event in
            guard let text = TerminalNote.kitty(event.payload) else { return }
            Task { @MainActor in self?.signal(ChatCall(text: text)) }
        }
    }

    /// Starts the process. The window calls this once the view has its size. A second call does nothing. While what
    /// ran in the row before is still being ended, the process starts once that has gone.
    func begin() {
        guard phase == .starting, let launch else { return }
        guard holding == nil else { beginsHeld = true; return }
        self.launch = nil
        // The fork passes on every descriptor that is not close-on-exec: none of a Chat view's pipes, which would stay open.
        let command = FileMask.handing([launch.executable] + launch.arguments)
        ChatPipe.forking {
            view.startProcess(executable: command[0], args: Array(command.dropFirst()),
                              environment: launch.environment, currentDirectory: launch.start)
        }
        let pid = view.process.shellPid
        guard view.process.running, pid > 1 else { fail(); return }
        leader = ProcessTree.entry(pid)
        began = Date()
        if let leader {
            shellNetwork?.begin(chat: id, leader: leader)
            ProcessKin.shared.follow(leader, chat: id, folder: folder, mark: shellNetwork?.mark, kept: launch.kept)
        }
        phase = .running
    }
    private func fail() {
        guard !over else { return }
        dropPass()
        endNetwork()
        failure = "The shell could not be started"
        phase = .ended(nil)
        ended(self)
    }
    /// What a terminal that was taken down leaves to do.
    struct Retired {
        /// The processes that have to end with it.
        var targets = ProcessTree.Targets()
        /// The terminal itself, when its program was running. It has to stay until the processes have
        /// ended: SwiftTerm reads what a program prints for as long as its view lives, and closes the
        /// pseudo-terminal once it has collected the shell. A view that goes first leaves the
        /// pseudo-terminal open with nobody reading, and macOS holds a process that exits with output
        /// unread there, where no signal reaches it.
        var view: LocalProcessTerminalView?
        /// The chat in Chat mode: its program has to end with it as well.
        var conversation: ChatSessionController?
    }

    /// Starts the chat again in the same place, with a new terminal. Returns what the run before
    /// left behind, for the caller to end.
    func restart(_ launch: ChatLaunch, mode: ChatMode, model: String, tool: String = Harness.standard, session: String? = nil,
                 engine: (any Engine)? = nil, font: NSFont, theme: TerminalTheme) -> Retired {
        let old = discard()
        mixed = false
        wrote = false
        worked = false
        called = ""
        // Another run, and perhaps another conversation: what the last one was is known only when the launch names it.
        self.session = session
        dormant = false
        self.launch = launch
        moveWords = launch.moveWords
        shellPass = launch.browserPass
        shellNetwork = launch.network
        shellDoor = launch.door
        self.mode = mode
        self.model = model
        self.tool = tool
        self.engine = engine
        title = ""
        topic = ""
        failure = ""
        attention = false
        call = nil
        trouble = nil
        crowded = false
        limit = nil
        activity = nil
        usage = nil
        stuck = nil
        watch = StuckWatch()
        turnReason = nil
        hookStarted = 0
        speaks = false
        hookCall = nil
        rung = nil
        // A word about the last run's turn that is still on its way is not this run's.
        reports &+= 1
        phase = .starting
        view = OpenChat.makeView(font: font, folder: folder)
        adopt(view, theme: theme)
        return old
    }
    /// The run waits for `ending`, and for what it waited for already: what ran in the row before, being ended.
    func hold(until ending: Task<Void, Never>) {
        let before = holding
        let both = before == nil ? ending : Task { await before?.value; await ending.value }
        holds &+= 1
        let held = holds
        holding = both
        Task { [weak self] in
            await both.value
            guard let self, self.holds == held else { return }
            self.holding = nil
            guard self.beginsHeld else { return }
            self.beginsHeld = false
            self.begin()
        }
    }
    /// What waits to begin once the run before has gone doesn't any more: the chat is over instead, and stays in its row.
    /// Returns whether there was such a run.
    func cancelHeld() -> Bool {
        guard conversation == nil, phase == .starting, leader == nil else { return false }
        holds &+= 1
        beginsHeld = false
        launch = nil
        dropPass()
        endNetwork()
        phase = .ended(nil)
        return true
    }
    /// Takes the terminal down for good and returns what is left to do about it.
    /// The chat itself is done after this, unless `restart` gives it a new run.
    func discard() -> Retired {
        stay()
        let conversation = leaveChat()
        var targets = ProcessTree.Targets(leftovers: leftovers)
        // Running when last heard of. SwiftTerm may still be reading the terminal, or closing it.
        let live = phase == .running
        if let leader, live {
            let found = ProcessTree.targets(for: leader)
            targets.leaders = found.leaders
            targets.leftovers += found.leftovers
        }
        launch = nil
        dropPass()
        endNetwork()
        leader = nil
        leftovers = []
        if !over { phase = .ended(nil) }
        activity = nil
        observation?.cancel()
        observation = nil
        view.processDelegate = nil
        view.removeFromSuperview()
        _ = view.updateUiClosed()
        return Retired(targets: targets, view: live ? view : nil, conversation: conversation)
    }

    /// The run's pass names no chat once the run has ended: its script and folder go.
    private func dropPass() {
        guard let pass = shellPass else { return }
        shellPass = nil
        HermesBrowser.discard(pass)
    }
    /// The run's proxy stops with the run, and every connection through it is closed.
    private func endNetwork() {
        shellNetwork?.end()
        shellNetwork = nil
        shellDoor?.leave()
        shellDoor = nil
        fence?.end()
    }

    // MARK: Chat mode

    /// The chat's conversation in Chat mode, without a terminal (see `ChatSurface`). Nil while it is in its terminal.
    private(set) var conversation: ChatSessionController?
    /// What Chat mode needs of the app. `OpenChats` sets it.
    @ObservationIgnored var chatMode = ChatModeHost()
    var surface: ChatSurface { conversation == nil ? .terminal : .chat }
    /// The mode the chat is being moved to, while what ran in the other is being ended. Another move, Resume and New
    /// Chat wait until it is over (see `switchToChat`), and the window says that the chat is moving.
    var moving: ChatSurface?
    /// The copies made of files that were dropped on its terminal, by the files' own paths.
    @ObservationIgnored private var copies: [String: LooseFiles.Copy] = [:]
    /// The conversation that last moved from the Chat view to the terminal, and what it had there (see `ChatLeft`).
    @ObservationIgnored var leftChatView: ChatLeft?
    /// What the composer held when the chat went to its terminal, which has no place for it: words not sent, files and
    /// queued messages. They are the person's, whichever conversation the terminal goes on to, and are there again when
    /// the chat comes back. A quit keeps them with the chat (`KeptChat.composer`).
    @ObservationIgnored var heldComposer: KeptComposer?
    /// Whether its composer holds words, files or messages that weren't sent.
    var holdsUnsent: Bool { (surface == .chat ? KeptComposer(conversation, sent: false)?.words : heldComposer?.words) != nil }

    /// Puts the chat in Chat mode, once `discard` has taken its terminal down. A chat from the last run stays as it is,
    /// with nothing running, until a message is sent; another is about to start its run.
    func enterChat(_ controller: ChatSessionController, resting: Bool) {
        conversation = controller
        if let id = controller.session, KeptChat.named(id) { session = id }
        failure = ""
        trouble = nil
        crowded = false
        limit = nil
        activity = nil
        usage = nil
        stuck = nil
        watch = StuckWatch()
        turnReason = nil
        hookStarted = 0
        speaks = false
        hookCall = nil
        rung = nil
        reports &+= 1
        if !resting {
            dormant = false
            phase = .starting
        }
        controller.heard = { [weak self, weak controller] update in
            guard let self, let controller, self.conversation === controller else { return }
            self.heard(update)
        }
        controller.undo.leaves = { [weak self] since in
            guard let (id, leader, tool) = await MainActor.run(body: { self.map { ($0.id, $0.process, $0.tool) } }) else { return [] }
            return await Task.detached(priority: .utility) { LeftAtWork.names(chat: id, leader: leader, tool: tool, since: since) }.value
        }
    }
    /// A new run of the chat's program on pipes, for the engine of the next run in Chat mode to start (see
    /// `ChatPipeRun`). The run before is over by then: its program has gone.
    func pipeRun() -> ChatPipeRun {
        endPipeRun()
        let run = ChatPipeRun(chat: id) { [weak self] waits in
            Task { @MainActor in self?.conversation?.shell(slow: waits) }
        }
        piped = run
        return run
    }
    /// The run's program on pipes has gone, or is about to: what knew the chat by it lets go.
    private func endPipeRun() {
        piped?.end()
        piped = nil
        fence?.end()
    }
    /// Takes the chat out of Chat mode, and returns what ran it, for the caller to end. The chat has ended, unless it
    /// goes on in its terminal: then it is about to run there.
    func leaveChat(for next: ChatSurface? = nil) -> ChatSessionController? {
        guard let controller = conversation else { return nil }
        // What waits is written down here and not given to the harness on the way.
        controller.leaving = true
        // Before the program ends: a turn that is cut short gives its queue back to the composer as one message.
        if next == .terminal { heldComposer = KeptComposer(controller)?.forTerminal }
        conversation = nil
        controller.leave()
        if let id = controller.session, let pass = piped?.browserPass { viewPass = (id, pass.code) }
        endPipeRun()
        if let id = controller.session, KeptChat.named(id) { session = id }
        activity = nil
        trouble = nil
        if next != nil { phase = .starting } else if !over { phase = .ended(0) }
        refreshStuck()
        return controller
    }
    /// What ran in the Chat view has gone, and the terminal's run may take its place. Until that begins the chat is over.
    func leftChat() { phase = .ended(0) }
    /// The same engine, made anew once the person agreed to where it is. Nothing runs on it before that.
    func renew(engine next: any Engine) { engine = next }
    /// Starts the program in Chat mode again on the same conversation, once the one that runs has gone: after Block
    /// Internet or Quiet was switched, which its next engine is made with, or on another model, which the chat runs on
    /// from then on. A chat whose program does not run takes them with its next message.
    /// `keepsQueue`: no reply was cut off, and what is queued goes on after the start.
    func restartChat(model next: String? = nil, engine runs: (any Engine)? = nil, keepsQueue: Bool = false) async {
        guard let controller = conversation else { return }
        stay()
        if let next {
            model = next
            if let runs { engine = runs }
        }
        // The chat may be closed meanwhile, or moved to its terminal: nothing starts then.
        await controller.restart(model: next, keepsQueue: keepsQueue) { [weak self] in self?.conversation !== controller }
    }
    /// The mode from before a time away comes back: once that is over, its turn stopped, and once no card waits. What it asked while nobody
    /// was there is the person's to answer, and not a mode's.
    func goBack(to mode: ChatPermission) {
        stopGoingBack()
        returning = mode
        returns = Task { [weak self, weak conversation] in
            while !Task.isCancelled {
                if !AwayRule.over.holds, self?.away != nil { break }
                for await waits in Observations({ [weak self, weak conversation] in
                    self?.away != nil || AwayRule.card.holds && (conversation?.pendingApproval != nil || conversation?.pendingQuestion != nil)
                }) where !waits { break }
                guard !Task.isCancelled, let self, let conversation, self.conversation === conversation, conversation.asksFirst, mode != .inFolder || conversation.keeping.on() else { break }
                // Claude Code takes one that never asks only between two turns.
                do { try await conversation.go(to: mode); break } catch { try? await Task.sleep(for: .seconds(2)) }
            }
            if !Task.isCancelled { self?.returning = nil }
        }
    }
    /// A mode that is chosen by hand stays, and the one from before doesn't come after it. Returns the one that was on its way.
    @discardableResult func stopGoingBack() -> ChatPermission? {
        defer { (returns, returning) = (nil, nil) }
        returns?.cancel()
        return returning
    }
    /// How the run in Chat mode goes, said as the terminal and the hooks say it for a chat in its terminal.
    private func heard(_ update: ChatSessionController.Update) {
        switch update {
        case .starting:
            dormant = false
            failure = ""
            trouble = nil
            turnReason = nil
            activity = nil
            reports &+= 1
            phase = .starting
        case .started:
            if phase == .starting { phase = .running }
        case .session(let id):
            if KeptChat.named(id) { session = id }
        case .forgotten: session = nil
        case .title(let words):
            // As the harness named the conversation, or the person renamed it: the row says it.
            name(topic: words)
        case .prompted(let words):
            // Called by what it was first asked, until the harness names it.
            if SidebarWords.given(self) == nil, let line = Self.firstLine(words) { name(topic: line) }
        case .activity(let next, let reason):
            guard running else { return }
            turnReason = reason
            move(to: next)
            announceServers()
        case .mended:
            // Only what the check said. A turn that failed for itself is still a turn that failed.
            if let unchecked, trouble == unchecked { trouble = nil }
            unchecked = nil
        case .checked(let next, let reason, let call):
            guard running else { return }
            turnReason = reason
            verdict = call
            move(to: next)
            verdict = nil
            unchecked = call?.stopped == true ? trouble : nil
            announceServers()
        case .report(let report, let window):
            if let window { limit = window }
            hookReported(report)
            if report.step != nil { announceServers() }
        case .compacted:
            // The count from before the compaction goes, with the row's warning, until the harness counts again.
            if usage?.context ?? 0 > 0 { usage?.context = 0 }
            if crowded { crowded = false }
            counted(self)
        case .afresh:
            startsAfresh()
        case .ended(let error):
            endPipeRun()
            guard !over else { return }
            activity = nil
            trouble = nil
            failure = error.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 } ?? ""
            phase = .ended(error == nil ? 0 : nil)
            refreshStuck()
            ended(self)
        }
    }

    func setFont(_ font: NSFont) { view.font = font }
    func setTheme(_ theme: TerminalTheme) { theme.apply(to: view) }
    /// Types dropped files and folders as paths, through the paste path and its safety rules. In the Chat view they
    /// go with the next message instead, pictures as pictures (ChatAttachment.swift). A chat that is kept to its folder gets
    /// the paths of copies of what it can't read (LooseFiles.swift).
    func drop(_ urls: [URL]) -> Bool {
        let text = DroppedPaths.text(urls)
        guard !text.isEmpty, running else { return false }
        if let conversation { ChatAdding.add(to: conversation) { await conversation.attach(urls) }; return true }
        guard let kept = chatMode.keptTo?(self), urls.contains(where: { kept.shuts($0.path) }) else {
            view.pasteText(text)
            return true
        }
        let shown = view, known = copies
        Task { [weak self] in
            let given = await LooseFiles.given(urls, for: kept, known: known)
            guard let self, self.view === shown, self.running else { return }
            self.copies.merge(given.copies) { $1 }
            let text = DroppedPaths.text(given.urls)
            if !text.isEmpty { shown.pasteText(text) }
            if let words = given.words { self.chatMode.says?(words) }
        }
        return true
    }
    /// Types text into the chat's input as a paste does, for the person to send or change: what they pointed at in
    /// the browser. False when the chat has no program to take it.
    func insert(_ text: String) -> Bool {
        guard !text.isEmpty, running else { return false }
        servers.typed(text)
        if let conversation { conversation.draft += text; return true }
        view.pasteText(text)
        return true
    }
    /// Whether Compact can be offered: the program still runs after a turn that stopped, and the launcher knows
    /// its command for certain.
    var compacts: Bool { running && conversation == nil && trouble != nil && !harness.compact.isEmpty }
    /// Types the harness's own command that shortens the conversation, as if from the keyboard, for the person to
    /// send with Return. The bar over the terminal goes: what it offered has been taken up.
    func compact() -> Bool {
        guard compacts else { return false }
        view.send(txt: harness.compact)
        trouble = nil
        return true
    }
    /// The person put the bar over the terminal away.
    func dismissTrouble() { trouble = nil }
    /// Shift+Return for a program that has not asked the terminal to report the Shift key. Return itself stays the
    /// program's, and `submitted` hears of it first.
    func intercept(_ event: NSEvent) -> Bool {
        if TerminalKeys.switchesOption(event.charactersIgnoringModifiers, modifiers: event.modifierFlags) { return true }
        guard running else { return false }
        // AppKit moves the keyboard to the sidebar with it, where the next letters are the app's own commands.
        if TerminalKeys.tabs(keyCode: event.keyCode, modifiers: event.modifierFlags) {
            view.keyDown(with: event)
            return true
        }
        if TerminalKeys.suspends(event.charactersIgnoringModifiers, modifiers: event.modifierFlags) { goOn() }
        // The person types in the chat: what the model did in this turn so far is no longer its own doing alone.
        if !event.modifierFlags.contains(.command) {
            watch.begin(at: Date())
            refreshStuck()
            if let characters = event.characters { servers.typed(characters) }
        } else if event.modifierFlags.intersection([.command, .control, .option]) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v", let text = NSPasteboard.general.string(forType: .string) {
            // ⌘V: what it pastes is the person's as much as what they type.
            servers.typed(String(text.suffix(DevServerWatch.mostTyped)))
        }
        let composing = view.hasMarkedText()
        if TerminalKeys.submits(keyCode: event.keyCode, modifiers: event.modifierFlags, composing: composing) {
            // The person has answered what the bell was for, as far as the app can tell.
            rung = nil
            wrote = true
            submitted(self)
            return false
        }
        guard TerminalKeys.lineFeed(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                    enhanced: !view.keyboardEnhancementFlags.isEmpty, composing: composing) else { return false }
        view.send([0x0A])
        return true
    }
    /// Ctrl+Z has a harness put its screen away and wait for `fg` in the shell above it. There is none here, and the
    /// chat stood still and took no key. What runs in the terminal is told to go on, as `fg` would: a few times, as a
    /// harness takes a moment to put its screen away, and hears it only then. One that did not stop takes no notice.
    private func goOn() {
        guard let leader else { return }
        continuing?.cancel()
        continuing = Task { [weak self] in
            for wait in [300, 700, 1500] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard !Task.isCancelled, let self, self.running, self.leader == leader else { return }
                await ProcessTree.goOn(leader)
            }
        }
    }
    /// The words are Claude Code's until here, where the chat knows which program it runs.
    private func signal(_ call: ChatCall = ChatCall()) { signalled(self, call.said(of: harness.name)) }
    /// The person was looking at the chat when it called, so it was not marked. A program that says nothing about
    /// itself is taken to wait for what it rang for.
    func heard(_ call: ChatCall) {
        if activity == nil { rung = call }
    }
    /// How a turn ended, once `finished` has found out: said as the chat's own program, unless the program has
    /// reported something since, or the run is over.
    func conclude(_ call: ChatCall, after count: Int) {
        guard running, count == reports else { return }
        let call = call.on(engine?.name)
        trouble = call.stopped ? call.said(of: harness.name) : nil
        signal(call)
    }

    // MARK: A chat that may be going in circles

    /// What the engine says of the replies the chat's model is writing (see `StuckWatch.sample`).
    func heard(replies: [EngineReply]?, at time: Date = Date()) {
        guard running else { return }
        // Several agents write by turns, and the engine says of none how long it has: together they would read as one long reply.
        let long = conversation?.transcript.crew == nil ? replies : replies?.filter { $0.seconds != nil }
        watch.sample(long, model: model, at: time)
        refreshStuck()
    }
    /// How many turns of this run are over: what the agent did in the browser before counts no more either.
    @ObservationIgnored private(set) var turnsOver = 0
    /// The agent's same click or key in the browser again and again, with nothing seen of it, as the hub counts them. Nil once it did
    /// something else there.
    func stands(_ still: BrowserHub.Still?) {
        guard running else { return }
        watch.stand(still.map { ($0.step.key == nil ? $0.step.name : $0.step.key ?? "", $0.times, $0.step.key != nil) })
        refreshStuck()
    }
    /// The chat is on its own and is told that it goes in circles: only what it does from here on counts, in the browser too.
    func startsAfresh() {
        watch.begin(at: Date())
        turnsOver += 1
        refreshStuck()
    }
    /// The person put the bar away.
    func dismissStuck() {
        watch.dismiss()
        refreshStuck()
    }
    /// What the bar and the row show: what the watch found, while the program is at work.
    private func refreshStuck() {
        let next = noticesStuck && running && activity == .working ? watch.shown : nil
        guard next != stuck else { return }
        stuck = next
        let fresh = next.map { watch.tell($0) } ?? false
        stuckChanged(self, fresh)
    }
    /// Whether Interrupt can be offered: the harness has a key that stops its turn and leaves it running, or it is in
    /// Chat mode, where its engine can.
    var interrupts: Bool { running && (conversation != nil || StuckKeys.escapes(tool) != nil) }
    /// Whether Interrupt and Ask Why can be offered: the harness says when its turn is over, and there is a step to ask about.
    var asksWhy: Bool { interrupts && conversation == nil && StuckKeys.answers(tool) && stuck.flatMap(StuckWords.question) != nil }
    /// In the Chat view: the question about what it repeats. It is read after the step under way, and where the turn takes none now,
    /// it is stopped for it, as Send Now does.
    func askWhy() {
        guard let conversation, let finding = stuck, let question = StuckWords.question(finding) else { return }
        _ = watch.tell(finding)
        dismissStuck()
        Task { await conversation.sendAtOnce(question) }
    }
    /// Presses the harness's own key that stops its turn, as the person would. In Chat mode the engine stops it.
    func interrupt() {
        // Whoever presses Stop is there.
        away?.back(stopped: true)
        if let conversation {
            if !over || conversation.onItsWay, !conversation.stopRests { Task { await conversation.stop() } }
            return
        }
        guard interrupts, let presses = StuckKeys.escapes(tool) else { return }
        let shown = view
        shown.send(escape)
        guard presses > 1 else { return }
        Task { [weak self] in
            for _ in 1 ..< presses {
                // Two presses at once would read as one key with Option held.
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, self.view === shown, self.running else { return }
                shown.send(self.escape)
            }
        }
    }
    /// Stops the turn, waits until the harness says it is over, then types the question about what it repeated and
    /// sends it. Nothing is typed when the harness does not say so within a while, or asks something instead.
    func interruptAndAsk() {
        guard asksWhy, let finding = stuck, let question = StuckWords.question(finding) else { return }
        _ = watch.tell(finding)
        interrupt()
        let shown = view
        Task { [weak self] in
            var over = false
            for _ in 0 ..< 75 where !over {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, self.view === shown, self.running else { return }
                over = self.activity.map(OpenChat.turnOver.contains) ?? false
            }
            guard over else { return }
            // The harness puts its prompt back a moment after it says so.
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.view === shown, self.running, self.activity.map(OpenChat.turnOver.contains) ?? false else { return }
            shown.pasteText(question)
            try? await Task.sleep(for: .milliseconds(300))
            guard self.view === shown, self.running else { return }
            shown.send(self.enter)
            // The question starts a turn of its own.
            self.watch.begin(at: Date())
            self.refreshStuck()
        }
    }
    /// What a program says once its turn is over: finished, stopped, or interrupted.
    private static let turnOver: [ChatActivity] = [.done, .failed, .idle]
    private var escape: [UInt8] { StuckKeys.escape(enhanced: !view.keyboardEnhancementFlags.isEmpty) }
    private var enter: [UInt8] { StuckKeys.enter(allKeys: view.keyboardEnhancementFlags.contains(.reportAllKeys)) }

    // MARK: LocalProcessTerminalViewDelegate. SwiftTerm calls these on the main actor.

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard source === view else { return }
        let clean = TerminalText.plain(title)
        if clean.isEmpty, !self.title.isEmpty { called = self.title }
        if self.title != clean { self.title = clean }
    }
    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard source === view, phase == .running else { return }
        // The shell has just been collected, so its number still names its group and its session.
        if let leader { leftovers = ProcessTree.left(by: leader, in: ProcessTree.table()) }
        leader = nil
        dropPass()
        endNetwork()
        // A program that was killed has put nothing back, and the terminal stays to be read.
        view.feed(text: TerminalReset.sequence(alternate: view.terminalInputStateSnapshot()?.isAlternateBuffer ?? false))
        activity = nil
        trouble = nil
        // The row goes on being called what its conversation was, for as long as Resume is offered under it.
        if title.isEmpty { title = called }
        phase = .ended(exitCode)
        refreshStuck()
        ended(self)
    }
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        guard source === view else { return }
        fail()
    }
    func bellRang(source: LocalProcessTerminalView, style: BellStyle) {
        guard source === view else { return }
        if style.playsSound { bell(source) }
        signal()
    }
    func notificationPosted(source: LocalProcessTerminalView, title: String, body: String) {
        guard source === view else { return }
        signal(ChatCall(text: TerminalNote.text(title: title, body: body)))
    }
    /// The program reports what it is doing. Waiting for an answer, finishing and stopping in an error are worth
    /// telling the person. Going back to work takes the mark away again: nothing is waiting any more.
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {
        guard source === view, running else { return }
        speaks = true
        spoke = Date()
        let reports = records.map {
            ChatActivity.Report(id: $0.id, state: $0.state.rawValue, kind: $0.kind?.rawValue, message: $0.message ?? $0.title)
        }
        var next = ChatActivity.of(reports)
        // An error's own words, where the program gives them, say why the turn stopped until a hook says more.
        if next == .failed, let said = ChatActivity.reason(reports), turnReason?.isEmpty ?? true { turnReason = said }
        if case .waiting(let call) = next {
            if HookWiring.namesMore(tool, than: call.text), let hookCall, hookCall.headline == call.headline { next = .waiting(hookCall) }
        } else {
            hookCall = nil
        }
        move(to: next)
    }
    /// What the harness's hooks say (see `HookWiring`): the tokens, and for a harness that says nothing through the
    /// terminal, what it is doing, which then counts as Claude Code's own reports do. `started` is when the hook
    /// that sent it began: a report that comes after a newer one has said what the chat does is late, and its state
    /// is left out.
    /// A report of the harness's hooks, which the hook socket found to be this chat's. In the Chat view the engine's own
    /// events say what the program does, its tokens and its tool calls' ends, as they come: the hooks would say each
    /// again, in rows, badges, notifications and Notice Stuck Chats. Only what a tool call was for goes on from there,
    /// to the Network view (see `HookControl`).
    func hooked(_ report: HookReport, started: UInt64) {
        guard conversation == nil else { return }
        hookReported(report, started: started)
    }
    func hookReported(_ report: HookReport, started: UInt64? = nil) {
        guard running else { return }
        spoke = Date()
        if let step = report.step {
            watch.record(step, at: Date())
            refreshStuck()
        }
        let counted = (usage ?? HookUsage()).adding(report)
        if counted.known && counted != usage { usage = counted }
        if report.context != nil { self.counted(self) }
        // A chat that is not shown says that its context is almost full as well, and stops saying it after a compact.
        if report.context != nil, limit != nil {
            let full = StatusItem.crowded(tokens: counted.context, limit: limit)
            if crowded != full { crowded = full }
        }
        guard HookWiring.reportsState(tool), let state = report.state else { return }
        if let started {
            guard started >= hookStarted else { return }
            hookStarted = started
        }
        let word = switch state {
        case .waiting: "blocked"
        case .failed: "error"
        default: state.rawValue
        }
        let said = ChatActivity.of([ChatActivity.Report(state: word, kind: report.kind, message: report.text)])
        // A server's error in the app's own words where it knows them, as for Claude Code: the memory guard, a lost connection.
        let reason = state == .failed ? report.text.map { TurnError.describe($0) ?? $0 } ?? "" : nil
        guard speaks else {
            turnReason = reason
            // A hook that says the question shows now, after one that said it may come: the chat already waits for it.
            if report.asks == true, case .waiting(let shown) = activity, case .waiting(let call) = said, shown.headline == call.headline {
                return
            }
            move(to: said)
            return
        }
        // The program shows its question, as its hook for that says: the chat waits, whatever the terminal said, in
        // the words a hook gave for the same request before, which are the app's own.
        if report.asks == true, case .waiting(let call) = said {
            let asked = hookCall.flatMap { $0.headline == call.headline ? $0 : nil } ?? call
            hookCall = asked
            if case .waiting(let shown) = activity, !shown.text.isEmpty || asked.text.isEmpty { return }
            move(to: .waiting(asked))
            return
        }
        // The program says itself what it does. Its hooks add only what it leaves out: what it waits for, and why
        // a turn failed. Codex runs a request's hook beside the turn, so the failure may come after the turn's end.
        switch said {
        case .waiting(let call) where !call.text.isEmpty:
            hookCall = call
            if case .waiting(let shown) = activity, HookWiring.namesMore(tool, than: shown.text), shown.headline == call.headline { move(to: said) }
        case .failed:
            turnReason = reason
            // The program may have said that the turn ended, done or failed, before its hook said why.
            if activity == .done || activity == .failed && (trouble?.text ?? "").isEmpty {
                conclude(ChatCall.turn(failed: true, reason: turnReason), after: reports)
            }
        case .working:
            turnReason = nil
            // A tool ran or a prompt was sent: what a hook said it may wait for is over. Copilot CLI asks its hook
            // about a tool it then approves on its own, and says nothing through the terminal in between.
            hookCall = nil
        default: break
        }
    }
    private func move(to next: ChatActivity?) {
        if next == .working { worked = true }
        guard next != activity else { return }
        let before = activity
        activity = next
        reports &+= 1
        // The turn is over: finished, stopped, or interrupted. What it repeated counts no more.
        if let next, OpenChat.turnOver.contains(next) {
            watch.begin(at: Date())
            turnsOver += 1
        }
        defer { refreshStuck() }
        // A program that is at work again, or asks something, has got past the stop. A new turn has no reason yet.
        if case .working = next { trouble = nil; turnReason = nil }
        if case .waiting = next { trouble = nil }
        switch next {
        case .waiting(let call): signal(call)
        // A turn that the model's server refused ends as any other does. Whether it did is in the transcript.
        // A harness that tells only through its hooks may try again after an error, and a turn that then ends well
        // takes the stop back.
        case .done where before == .working || before == .failed && !speaks: finished(self, false)
        case .failed: finished(self, true)
        // The person stopped it. There is nothing to tell them, but it may have changed files all the same.
        case .idle where before.map { OpenChat.turnOver.contains($0) } == false: interrupted(self)
        case .working: calmed(self)
        default: break
        }
    }
}

/// What a conversation had in the Chat view as it moved to its terminal, for when it comes back: the mode it was in; the
/// changes the person took back in its Review sheet, with the files the harness is still to be told of, which stay taken
/// back; and the turns as the column showed them, with when each part came, which go in where the records or the
/// harness say less of them (`ChatSessionController.carried`). A chat from the last time the app ran has its mode, and
/// of its turns only what a quit keeps (`marks`, see `KeptTurn`).
struct ChatLeft {
    var session: String
    var permission: ChatPermission?
    var marks: [ChatTurn] = []
    var reverted: Set<String> = []
    var untold: [String] = []
    var turns: [ChatTurn] = []
    var seen: [String: Date] = [:]
    var took: [String: TimeInterval] = [:]
    var thought: [String: TimeInterval] = [:]
    var figures: [String: ChatTurnFigures] = [:]
    var ultracode: Bool? = nil
    /// How the column stood: its rows with their heights, what the person had opened in it, where they were in it, and the turn
    /// whose end they had seen.
    var rows: ChatRowTable? = nil
    var folds = ChatFolds()
    var stood: ChatRowTable.Place? = nil
    var seam: String? = nil
    var endSeen: String? = nil
}
