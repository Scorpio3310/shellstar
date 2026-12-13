import AppKit
import SwiftTerm

/// What open chats do outside the window. It is handed in, so that the checks neither beep, nor
/// bounce the Dock icon, nor depend on whether the test binary is the active app.
struct ChatEffects {
    var active: @MainActor () -> Bool = { NSApp?.isActive ?? false }
    var bounce: @MainActor () -> Void = { NSApp?.requestUserAttention(.informationalRequest) }
    var badge: @MainActor (Int) -> Void = { NSApp?.dockTile.badgeLabel = $0 > 0 ? "\($0)" : nil }
    var bell: @MainActor (LocalProcessTerminalView) -> Void = { $0.playDefaultBell() }
}

/// The chats that run in the window, and which of them the detail area shows.
/// `PickerState` owns one and decides when its commands apply.
@MainActor @Observable
final class OpenChats {
    private(set) var chats: [OpenChat] = []
    /// The chat in the detail area. Nil while a project is shown.
    private(set) var shownID: OpenChat.ID?
    private(set) var fontSize = TerminalFont.standard
    private(set) var theme = TerminalTheme.light
    /// Counts the requests to put the keyboard into the shown chat's terminal. The window watches it.
    private(set) var focusRequests = 0
    @ObservationIgnored private var focusHandled = 0
    @ObservationIgnored private var reported = 0
    @ObservationIgnored var effects = ChatEffects()
    /// Called before the first chat is shown, so that the window can make room for a terminal.
    @ObservationIgnored var makeRoom: () -> Void = {}
    /// Processes of closed chats that are still being ended. Quitting waits for them.
    @ObservationIgnored private var ending: [Task<Void, Never>] = []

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
    func open(_ launch: ChatLaunch, mode: ChatMode, model: String) -> OpenChat {
        let chat = OpenChat(launch, mode: mode, model: model, fontSize: fontSize, theme: theme)
        add(chat)
        show(chat, focus: true)
        startSoon(chat)
        return chat
    }
    /// Lists a chat without showing it.
    func add(_ chat: OpenChat) {
        chat.signalled = { [weak self] in self?.signalled($0) }
        chat.ended = { [weak self] _ in self?.report() }
        chat.bell = effects.bell
        if chats.isEmpty { makeRoom() }
        chats.append(chat)
        report()
    }
    /// Runs an ended chat again in the same row and the same place in the window.
    func restart(_ chat: OpenChat, _ launch: ChatLaunch, mode: ChatMode, model: String) {
        end(chat.restart(launch, mode: mode, model: model, fontSize: fontSize, theme: theme))
        show(chat, focus: true)
        startSoon(chat)
    }
    private func startSoon(_ chat: OpenChat) {
        Task { [weak chat] in
            try? await Task.sleep(for: .milliseconds(400))
            chat?.begin()
        }
    }
    func show(_ chat: OpenChat?, focus: Bool = false) {
        shownID = chat?.id
        if focus && chat != nil { focusRequests += 1 }
        seen()
    }
    /// The shown chat has been looked at, as far as anyone is looking.
    func seen() {
        if let shown, shown.attention, effects.active() { shown.attention = false }
        report()
    }
    private func signalled(_ chat: OpenChat) {
        guard chats.contains(where: { $0 === chat }), !chat.attention,
              chat.id != shownID || !effects.active() else { return }
        chat.attention = true
        effects.bounce()
        report()
    }
    /// The Dock badge counts the chats that need attention. It is touched only when that number changes.
    private func report() {
        let count = attention
        guard count != reported else { return }
        reported = count
        effects.badge(count)
    }

    /// Closes a chat for good: its terminal goes, and so does everything it started.
    func close(_ chat: OpenChat) {
        guard let index = chats.firstIndex(where: { $0 === chat }) else { return }
        chats.remove(at: index)
        if shownID == chat.id { shownID = nil }
        end(chat.discard())
        report()
    }
    private func end(_ retired: OpenChat.Retired) {
        guard !retired.targets.isEmpty else { return }
        let task = Task {
            _ = await ProcessTree.end(retired.targets)
            await OpenChats.collected(retired.view)
        }
        ending.append(task)
        Task {
            await task.value
            ending.removeAll { $0 == task }
        }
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
    /// True once for each request to put the keyboard into the terminal. The window asks when it draws.
    func takeFocusRequest() -> Bool {
        guard focusHandled != focusRequests else { return false }
        focusHandled = focusRequests
        return true
    }

    func setFontSize(_ size: Int) {
        fontSize = TerminalFont.clamped(size)
        for chat in chats { chat.setFont(fontSize) }
    }
    func setTheme(_ next: TerminalTheme) {
        guard theme != next else { return }
        theme = next
        for chat in chats { chat.setTheme(next) }
    }
    /// The find bar that SwiftTerm brings. It takes its order from a menu item's tag.
    func find() {
        guard let view = shown?.view else { return }
        let item = NSMenuItem()
        item.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        view.performFindPanelAction(item)
    }
    /// Keys that the app answers before the terminal sees them.
    func intercept(_ event: NSEvent, responder: NSResponder?) -> Bool {
        guard let shown, responder === shown.view else { return false }
        return shown.intercept(event)
    }
}
