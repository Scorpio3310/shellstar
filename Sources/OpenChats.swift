import AppKit
import SwiftTerm

/// What a notification about a waiting chat says, or about an engine and memory while chats run (see `ChatWatch`).
struct ChatNotice: Equatable, Sendable {
    let id: OpenChat.ID
    /// The notification's title: the project's name, or what happened when the notice is the watch's.
    let project: String
    let call: ChatCall
    /// Whether it arrives with a sound. A bell does not, and neither does a second word from a chat that waits already.
    let sound: Bool
    /// What it offers besides bringing the window: only the watch's notice that an engine stopped has anything.
    var action: NoticeAction? = nil
    /// The line under the title, when the program's own words fill the body.
    var subtitle: String { call.text.isEmpty ? "" : call.headline }
    var body: String { call.line }
}

/// A button on a notification, by its name for macOS.
enum NoticeAction: String, CaseIterable, Sendable {
    /// Starts oMLX, or Ollama, as Start in the window does.
    case startOMLX = "start-omlx"
    case startOllama = "start-ollama"
    /// The button that starts an engine of this kind. Nil for one the app cannot start.
    static func start(_ engine: EngineKind) -> NoticeAction? {
        switch engine {
        case .omlx: .startOMLX
        case .ollama: .startOllama
        // Splash starts with a model, which the next message has it do.
        case .splash, .endpoint: nil
        }
    }
    var engine: EngineKind { self == .startOllama ? .ollama : .omlx }
    var title: String { "Start \(engine.name)" }
}

/// What open chats do outside the window. It is handed in, so that the checks neither beep, nor
/// bounce the Dock icon, nor post notifications, nor depend on whether the test binary is the active app.
struct ChatEffects {
    var active: @MainActor () -> Bool = { NSApp?.isActive ?? false }
    var bounce: @MainActor () -> Void = { NSApp?.requestUserAttention(.informationalRequest) }
    var badge: @MainActor (Int) -> Void = { NSApp?.dockTile.badgeLabel = $0 > 0 ? "\($0)" : nil }
    var bell: @MainActor (LocalProcessTerminalView) -> Void = { $0.playDefaultBell() }
    /// Asks macOS once whether the app may show notifications. Called when there is a chat to wait for.
    var prepare: @MainActor () -> Void = {}
    /// Shows a notification, in the place of an earlier one about the same chat.
    var notify: @MainActor (ChatNotice) -> Void = { _ in }
    /// Takes back the notification about a chat that has been looked at or closed.
    var withdraw: @MainActor (OpenChat.ID) -> Void = { _ in }
    /// Holds the Mac awake or lets it sleep again, and answers whether it is held now.
    var awake: @MainActor (Bool) -> Bool = { $0 }
}

/// The chats that run in the window, and which of them the detail area shows.
/// `PickerState` owns one and decides when its commands apply.
@MainActor @Observable
final class OpenChats {
    private(set) var chats: [OpenChat] = []
    /// The chat in the detail area. Nil while a project is shown.
    private(set) var shownID: OpenChat.ID?
    private(set) var fontSize = TerminalFont.standard
    /// The family of the terminals' font. Empty for the system's monospaced font.
    private(set) var fontFamily = TerminalFont.system
    var font: NSFont { TerminalFont.font(fontSize, family: fontFamily) }
    private(set) var theme = TerminalTheme.light
    /// A chat's turn stopped because its engine did not answer.
    @ObservationIgnored var unanswered: (OpenChat) -> Void = { _ in }
    /// Counts the requests to put the keyboard into the shown chat's terminal. The window watches it.
    private(set) var focusRequests = 0
    @ObservationIgnored private var focusHandled = 0
    @ObservationIgnored private var reported = 0
    /// Whether the Mac is held awake for a chat.
    @ObservationIgnored private(set) var awake = false
    @ObservationIgnored var effects = ChatEffects()
    /// Whether a waiting chat also shows a macOS notification. The mark and the Dock badge do not depend on it.
    @ObservationIgnored private(set) var notifies = true
    /// Notice Stuck Chats: whether the chats say when they may be going in circles.
    @ObservationIgnored private(set) var noticesStuck = true
    /// Called before the first chat is shown, so that the window can make room for a terminal.
    @ObservationIgnored var makeRoom: () -> Void = {}
    /// A page on this Mac that a chat's program printed, or that the person clicked in the terminal. True: it
    /// opened in the chat's browser, and the terminal does nothing more with it.
    @ObservationIgnored var devServer: (OpenChat, URL, DevServerSource) -> Bool = { _, _, _ in false }
    /// A file whose path the person clicked in a chat's terminal, and its line where one was named (see
    /// `TerminalGate.opensFile`). True: it was opened.
    @ObservationIgnored var opensFile: (OpenChat, URL, Int?) -> Bool = { _, _, _ in false }
    /// A chat's program has ended, and its terminal still has what it said last.
    @ObservationIgnored var over: (OpenChat) -> Void = { _ in }
    /// The chats whose program is being ended for a switch (see `halt`).
    @ObservationIgnored private var halting: Set<OpenChat.ID> = []
    /// The person pressed Return in a chat's terminal: they wrote to its program.
    @ObservationIgnored var submitted: (OpenChat) -> Void = { _ in }
    /// A chat's turn ended, well or not. The files in its folder may have changed, and its conversation is saved.
    @ObservationIgnored var turned: (OpenChat) -> Void = { _ in }
    /// A chat's hooks counted another request (see `OpenChat.counted`).
    @ObservationIgnored var counted: (OpenChat) -> Void = { _ in }
    /// What a chat in Chat mode needs of the app: each chat gets it as it is listed.
    @ObservationIgnored var chatMode = ChatModeHost()
    /// Since when each chat has needed the person.
    @ObservationIgnored let waits = ChatWaits()
    /// The chats on one engine take turns.
    @ObservationIgnored let turns = ChatTurns()
    /// The engine a chat's model runs on. Nil for one that needs none here: an update, or a model on another computer.
    @ObservationIgnored var engine: @MainActor (OpenChat) -> (any Engine)? = { $0.mode == .update ? nil : $0.engine }
    /// Processes of closed chats that are still being ended. Quitting waits for them.
    @ObservationIgnored private var ending: [Task<Void, Never>] = []
    /// How Claude Code's newest turn in a chat ended, from its transcript: given the chat's shell, its folder and the
    /// conversation last known to run in it. The checks hand in their own.
    @ObservationIgnored var turnEnd: @Sendable (_ leader: ProcessEntry?, _ folder: String, _ session: String?) -> TurnEnd = { _, _, _ in .replied }
    /// How long after a turn's end its record is looked for. Claude Code writes it a moment after it says so.
    @ObservationIgnored var settling = Duration.milliseconds(300)
    /// The app is on its way out: the chats that end now were ended by it, and nobody is told.
    @ObservationIgnored var leaving = false
    /// A program outside the app's chats that has a harness's conversation open, by its process id, given the app's own
    /// processes (see `ChatWriters.outside`). It is asked as a chat opens a conversation. The checks look at no process
    /// of the Mac's (SHELLSTAR_OTHER_WRITERS=none), and hand in their own.
    @ObservationIgnored var outside: (_ harness: String, _ session: String, _ own: Set<pid_t>) -> pid_t? = {
        env["SHELLSTAR_OTHER_WRITERS"] == "none" ? nil : ChatWriters.outside($0, session: $1, own: $2)
    }

    init() {
        turns.facts = { [weak self] in self?.facts() ?? [] }
        turns.shown = { [weak self] in self?.shownID }
        waits.follow(self)
    }
    /// How the chats are at this moment, for the engines' lines. A turn whose end the app may have missed holds nobody.
    private func facts() -> [ChatTurns.Fact] {
        chats.map { chat in
            var fact = ChatTurns.Fact(id: chat.id, name: chat.name, folder: chat.folder, engine: engine(chat))
            if chat.running, chat.conversation?.unfollowed == nil {
                // By the turn itself where the app has it: a row that says Working when nothing is would keep the others waiting.
                switch chat.conversation?.status {
                case .working, .retrying: fact.state = .working
                case .waitingApproval, .waitingQuestion: fact.state = .asking
                // Its check runs, and what fails goes back to the model at once.
                case .idle: if chat.activity == .working, chat.conversation?.holdsEnd == true { fact.state = .working }
                case .starting, .ended: break
                case nil:
                    switch chat.activity {
                    case .working: fact.state = .working
                    case .waiting: fact.state = .asking
                    default: break
                    }
                }
            }
            // Its model is on its way for a message that goes then.
            if chat.loads { (fact.state, fact.sign) = (.working, .now) }
            fact.terminal = chat.conversation == nil
            if !chat.loads { fact.sign = chat.conversation.map { Date() - ($0.heardAt.duration(to: .now) / .seconds(1)) } ?? chat.spoke }
            fact.title = { SidebarWords.own(chat) }
            fact.later = chat.unattended
            return fact
        }
    }

    var shown: OpenChat? { chats.first { $0.id == shownID } }
    /// Chats with a process, or about to have one.
    var live: [OpenChat] { chats.filter { !$0.over } }
    var attention: Int { chats.count(where: \.attention) }
    /// Whether processes of chats that were closed are still being ended.
    var busy: Bool { !ending.isEmpty }
    /// What to ask before the app quits. Nil when no chat would be cut off.
    var quitQuestion: String? {
        switch live.count {
        case 0: nil
        case 1: "Quit and end 1 running chat?"
        case let count: "Quit and end \(count) running chats?"
        }
    }

    /// Opens a chat and shows it. Its process starts when the window has placed the terminal, or after
    /// a moment when the window never does.
    @discardableResult
    func open(_ launch: ChatLaunch, mode: ChatMode, model: String, tool: String = Harness.standard, session: String? = nil,
              engine: (any Engine)? = nil) -> OpenChat {
        let chat = OpenChat(launch, mode: mode, model: model, tool: tool, session: session, engine: engine, font: font, theme: theme)
        add(chat)
        show(chat, focus: true)
        startSoon(chat)
        return chat
    }
    /// Gives a chat what it needs of the app for its Chat view: as it is listed, and before that to one a project's page
    /// holds.
    func host(_ chat: OpenChat) {
        var host = chatMode
        if host.retire == nil { host.retire = { [weak self] in await self?.end($0)?.value } }
        if host.release == nil { host.release = { [weak self] in await self?.end(OpenChat.Retired(conversation: $0))?.value } }
        if host.writing == nil {
            host.writing = { [weak self] chat, id in self?.writing(id, tool: chat.tool, harness: chat.harness.name, for: chat) }
        }
        if host.turns == nil { host.turns = turns }
        chat.chatMode = host
    }
    /// Lists a chat without showing it.
    func add(_ chat: OpenChat) {
        host(chat)
        chat.signalled = { [weak self] in self?.signalled($0, $1) }
        chat.calmed = { [weak self] in self?.calmed($0) }
        chat.stuckChanged = { [weak self] in self?.stuckChanged($0, fresh: $1) }
        chat.noticesStuck = noticesStuck
        chat.finished = { [weak self] in self?.finished($0, failed: $1) }
        chat.interrupted = { [weak self] in self?.turned($0) }
        chat.ended = { [weak self] in self?.ended($0) }
        chat.bell = effects.bell
        chat.devServer = { [weak self] in self?.devServer($0, $1, $2) ?? false }
        chat.opensFile = { [weak self] in self?.opensFile($0, $1, $2) ?? false }
        chat.submitted = { [weak self] in self?.submitted($0) }
        chat.counted = { [weak self] in self?.counted($0) }
        if chats.isEmpty { makeRoom() }
        if !chat.dormant { mix(chat) }
        chats.append(chat)
        // A row from the last run has nothing to wait for yet.
        if notifies && !chat.dormant { effects.prepare() }
        report()
    }
    /// A program starts in `chat`. From now on the newest conversation of its harness in the folder may be this chat's for
    /// every other chat there, and the other way round for the ones that run: nothing may take it for their own.
    private func mix(_ chat: OpenChat) {
        guard chat.mode != .update else { return }
        for other in beside(chat) {
            other.mixed = true
            if !other.over { chat.mixed = true }
        }
    }
    /// The other chats of its harness in its folder.
    func beside(_ chat: OpenChat) -> [OpenChat] {
        chats.filter { $0 !== chat && $0.tool == chat.tool && $0.folder == chat.folder && $0.mode != .update }
    }
    /// Notice Stuck Chats, on or off. Off takes away what the chats show of it.
    func setNoticesStuck(_ on: Bool) {
        guard noticesStuck != on else { return }
        noticesStuck = on
        for chat in chats { chat.noticesStuck = on }
    }
    /// Turns notifications on or off. Off takes back the ones that are showing.
    func setNotifies(_ on: Bool) {
        guard notifies != on else { return }
        notifies = on
        if on {
            if !chats.isEmpty { effects.prepare() }
        } else {
            for chat in chats where chat.attention { effects.withdraw(chat.id) }
        }
    }
    /// Runs an ended chat again in the same row and the same place in the window. A program that still runs there is
    /// ended first: the new one starts once it has gone, as it may write to the same conversation.
    func restart(_ chat: OpenChat, _ launch: ChatLaunch, mode: ChatMode, model: String, tool: String = Harness.standard,
                 session: String? = nil, engine: (any Engine)? = nil) {
        settle(chat)
        if let ending = end(chat.restart(launch, mode: mode, model: model, tool: tool, session: session, engine: engine, font: font, theme: theme)) {
            chat.hold(until: ending)
        }
        mix(chat)
        if notifies { effects.prepare() }
        // One that moves once its reply has ended leaves the person where they are by then.
        if chat.moving == nil && !chat.aside || shownID == chat.id { show(chat, focus: true) }
        startSoon(chat)
    }
    /// Lists the chats of the last run again, under the ones that are open. None of them is shown
    /// and nothing is started: each waits until it is asked to go on. `listed` hears of each before anything can start.
    /// `engine`: what a chat ran on that wasn't its project's.
    func restore(_ kept: [KeptChat], engine: (KeptChat) -> (any Engine)? = { _ in nil }, listed: (OpenChat, KeptChat) -> Void = { _, _ in }) {
        for item in kept.prefix(Store.mostChats) {
            let chat = OpenChat.kept(item, engine: engine(item), font: font, theme: theme)
            add(chat)
            listed(chat, item)
            // One that was in the Chat view shows its conversation there again.
            if item.surface == .chat {
                chat.restInChat()
                // What its composer held, as it was left.
                if let composer = item.composer, let conversation = chat.conversation { composer.restore(into: conversation) }
            }
        }
    }
    /// Starts a run that no window gives a size in time. This run and no later one: another that took the row meanwhile has a
    /// terminal and a moment of its own, and would begin before it has its size.
    private func startSoon(_ chat: OpenChat) {
        Task { [weak chat, weak view = chat.view] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let chat, let view, chat.view === view else { return }
            chat.begin()
        }
    }
    func show(_ chat: OpenChat?, focus: Bool = false) {
        let left = shown
        shownID = chat?.id
        if focus && chat != nil { focusRequests += 1 }
        if let left, left !== chat { remind(left) }
        seen()
    }
    /// The shown chat has been looked at, as far as anyone is looking.
    func seen() {
        if let shown, shown.attention, effects.active() { settle(shown) }
        report()
    }
    /// The person looks away from the shown chat: the app is no longer the active one, or its window has closed.
    func away() {
        if let shown { remind(shown) }
    }
    /// A chat that still waits for what the person saw it ask keeps a mark while they look elsewhere: the bell and the
    /// Dock's number, without a sound, a bounce or a notification, as they have heard it once already.
    private func remind(_ chat: OpenChat) {
        guard !chat.attention, let call = chat.reminder() else { return }
        chat.attention = true
        chat.call = call
        report()
    }
    /// The chat has been looked at or is going: its mark and its notification go.
    private func settle(_ chat: OpenChat) {
        guard chat.attention else { return }
        chat.attention = false
        chat.call = nil
        effects.withdraw(chat.id)
    }
    private func calmed(_ chat: OpenChat) {
        settle(chat)
        report()
    }
    /// A chat may be going in circles: one that nobody is looking at is marked and the person told, as for a chat that
    /// waits. What is no longer found takes its mark away again.
    private func stuckChanged(_ chat: OpenChat, fresh: Bool) {
        if let finding = chat.stuck {
            guard fresh else { return }
            signalled(chat, ChatCall(headline: chat.harness.name + " may be stuck", text: StuckWords.notice(finding), stuck: true))
        } else if chat.attention, chat.call?.stuck == true {
            settle(chat)
            report()
        }
    }
    /// A chat that nobody is looking at asked for attention. The first call marks it, bounces the Dock
    /// icon and notifies. While it waits, a later call that says more replaces what the notification says.
    private func signalled(_ chat: OpenChat, _ call: ChatCall) {
        guard chats.contains(where: { $0 === chat }), !chat.unattended, chat.away == nil || !AwayRule.silent.holds else { return }
        defer { if call.unanswered { unanswered(chat) } }
        guard chat.id != shownID || !effects.active() else { chat.heard(call); return }
        let first = !chat.attention
        guard first || (!call.plain && call != chat.call) else { return }
        chat.attention = true
        chat.call = call
        if first {
            effects.bounce()
            report()
        }
        // A bell has made its own sound, and one is enough.
        if notifies { effects.notify(ChatNotice(id: chat.id, project: chat.name, call: call, sound: first && !call.plain)) }
    }
    /// A chat's program ended by itself. One that quit with an error or was killed needs the person, as a chat that
    /// waits does: the same mark, Dock number, sound and notification.
    private func ended(_ chat: OpenChat) {
        over(chat)
        if !leaving, !halting.contains(chat.id), let call = chat.stop { signalled(chat, call) }
        report()
    }
    /// A turn ended, well or in an error. Claude Code says only that it has finished, also when oMLX refused the
    /// prompt or the connection went, so its transcript is asked whether the newest record is an error.
    private func finished(_ chat: OpenChat, failed: Bool) {
        turned(chat)
        let count = chat.reports
        guard chat.tool == Harness.standard, chat.conversation == nil else {
            // A harness's hooks say why, where they do, and in Chat mode the harness's own events. They may say that a
            // turn failed when the program says only that it is done.
            chat.conclude(chat.verdict ?? ChatCall.turn(failed: failed || chat.turnReason != nil, reason: chat.turnReason), after: count)
            return
        }
        let read = turnEnd, wait = settling, leader = chat.process, folder = chat.folder, session = chat.session
        Task { [weak chat] in
            var end = TurnEnd.unknown
            // A record that is not there yet is looked for once more.
            for delay in [wait, wait * 4] where end == .unknown {
                try? await Task.sleep(for: delay)
                guard let chat, chat.reports == count else { return }
                end = await Task.detached { read(leader, folder, session) }.value
            }
            let reason = if case .failed(let reason) = end { reason } else { nil as String? }
            chat?.conclude(ChatCall.turn(failed: failed, reason: reason), after: count)
        }
    }
    /// The Dock badge counts the chats that need attention, and the Mac stays awake while a chat that
    /// asked for it runs. Each is touched only when it changes.
    private func report() {
        let count = attention
        if count != reported {
            reported = count
            effects.badge(count)
        }
        let wanted = chats.contains { $0.wakeful || $0.away != nil }
        guard wanted != awake else { return }
        awake = effects.awake(wanted)
        // macOS refused. The chats say so by not showing the mark, and the next try is the person's.
        if wanted && !awake { for chat in chats { chat.keepsAwake = false } }
    }
    /// Keeps the Mac awake for as long as this chat runs, or stops doing so.
    func keepAwake(_ chat: OpenChat, _ on: Bool) {
        guard chats.contains(where: { $0 === chat }), chat.keepsAwake != on else { return }
        chat.keepsAwake = on
        report()
    }

    /// The chat is on its own from now on, or no longer. Returns whether the Mac is held awake.
    func leaveAlone(_ chat: OpenChat, _ away: AwayRunner?) -> Bool {
        guard away == nil || chats.contains(where: { $0 === chat }) else { return false }
        chat.away = away
        report()
        return awake
    }
    /// The one call of a chat that was on its own: as from any chat, so not while the person looks at it.
    func call(_ chat: OpenChat, _ call: ChatCall) { signalled(chat, call) }

    /// Ends what runs in a chat in its terminal, and everything it started, also what left it for the background. The row
    /// stays as an ended one, with what its terminal says. Nobody is called for it: the person asked for this.
    func halt(_ chat: OpenChat) async {
        chat.stay()
        guard chat.conversation == nil, !chat.cancelHeld(), let leader = chat.process else { return }
        halting.insert(chat.id)
        defer { halting.remove(chat.id) }
        chat.halted = true
        // Asked before the tree goes, and once more after it, for what lost its parent only with it.
        async let before: Void = Self.sweep(chat.id)
        await ProcessTree.end(ProcessTree.targets(for: leader))
        await before
        await Self.sweep(chat.id)
        // The terminal hears of it a moment later.
        let clock = ContinuousClock(), limit = clock.now + .seconds(3)
        while !chat.over, chat.process == leader, clock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
    }
    /// Asks what a chat left in the background to end, for a switch that is to hold for all of it. What serves others too, or
    /// is not clear, stays, and the window names it; so does what needs longer than a moment, which has ten seconds in all.
    /// `before`: only what had started by then, in microseconds as macOS keeps it, when the chat goes on by now.
    @concurrent nonisolated static func sweep(_ chat: UUID, before: Int64 = .max, kin: ProcessKin = .shared) async {
        let own = kin.strays(of: chat).filter { $0.kind == .own && $0.entry.started < before }
        guard !own.isEmpty else { return }
        let going = Task { await ProcessKin.end(own) }
        let clock = ContinuousClock(), limit = clock.now + .seconds(2)
        while clock.now < limit, own.contains(where: { ProcessTree.alive($0.entry) }) { try? await Task.sleep(for: .milliseconds(50)) }
        _ = going
    }
    /// Closes a chat for good: its terminal goes, and so does everything it started that is still below it.
    func close(_ chat: OpenChat) {
        guard let index = chats.firstIndex(where: { $0 === chat }) else { return }
        chats.remove(at: index)
        if shownID == chat.id { shownID = nil }
        settle(chat)
        end(chat.discard())
        report()
    }
    @discardableResult
    private func end(_ retired: OpenChat.Retired) -> Task<Void, Never>? {
        guard !retired.targets.isEmpty || retired.conversation != nil else { return nil }
        retired.conversation?.checker?.close()
        let task = Task {
            await retired.conversation?.end()
            if !retired.targets.isEmpty { _ = await ProcessTree.end(retired.targets) }
            await OpenChats.collected(retired.view)
        }
        ending.append(task)
        Task {
            await task.value
            ending.removeAll { $0 == task }
        }
        return task
    }
    /// Keeps a closed chat's terminal until SwiftTerm has collected its shell and closed the
    /// pseudo-terminal, which it does a moment after the shell has ended. See `OpenChat.Retired`.
    private static func collected(_ view: LocalProcessTerminalView?) async {
        guard let view else { return }
        let clock = ContinuousClock(), limit = clock.now + .seconds(1)
        while (view.process.running || view.process.windingDown) && clock.now < limit {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
    /// Closes every chat at once. Their processes are ended in the background, and `closeAll` waits for that.
    func endAll() { for chat in chats { close(chat) } }
    /// Ends every chat and returns when no process of theirs is left. The app quits after this.
    /// Two callers may wait at once: quitting while a closed window is still being cleared up.
    func closeAll() async {
        endAll()
        while let task = ending.first {
            await task.value
            ending.removeAll { $0 == task }
        }
    }
    func focus() { if shown != nil { focusRequests += 1 } }
    /// True once for each request to put the keyboard into the terminal of `chat`. The window asks when it draws. The
    /// terminal of the chat before it may be drawn once more first, and must not take the request with it as it goes.
    func takeFocusRequest(for chat: OpenChat) -> Bool {
        guard focusHandled != focusRequests, shownID == chat.id else { return false }
        focusHandled = focusRequests
        return true
    }

    func setFontSize(_ size: Int) {
        fontSize = TerminalFont.clamped(size)
        applyFont()
    }
    func setFontFamily(_ family: String) {
        fontFamily = family
        applyFont()
    }
    private func applyFont() {
        let font = font
        for chat in chats { chat.setFont(font) }
    }
    func setTheme(_ next: TerminalTheme) {
        guard theme != next else { return }
        theme = next
        for chat in chats { chat.setTheme(next) }
    }
    /// The find bar that SwiftTerm brings, and its next and previous match. It takes its order from a menu item's tag.
    func find(_ action: NSFindPanelAction = .showFindPanel) {
        // A chat in the Chat view looks through its conversation.
        if let shown, shown.surface == .chat, let conversation = shown.conversation {
            switch action {
            case .next: conversation.find.steps += 1
            case .previous: conversation.find.steps -= 1
            default: conversation.find.open()
            }
            return
        }
        guard let view = shown?.view else { return }
        let item = NSMenuItem()
        item.tag = Int(action.rawValue)
        view.performFindPanelAction(item)
        if action == .showFindPanel { Self.once(in: view) }
    }
    /// SwiftTerm's search field says each letter twice: as changed text, which finds, and as its action, which is Find
    /// Next. A word that was typed ended at its second match. Return and the arrows do not go through the action.
    private static func once(in view: NSView) {
        for part in view.subviews {
            if let field = part as? NSSearchField {
                field.sendsSearchStringImmediately = false
                field.sendsWholeSearchString = true
            } else { once(in: part) }
        }
    }
    /// Keys that the app answers before the terminal sees them.
    func intercept(_ event: NSEvent, responder: NSResponder?) -> Bool {
        guard let shown, responder === shown.view else { return false }
        return shown.intercept(event)
    }
}
