import AppKit
import SwiftUI

/// The hand-off to Terminal.app. The terminal inside the window is SwiftTerm, which has a `Terminal` of its own.
enum TerminalApp {
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    static func command(script: String, args: [String]) -> String {
        // A fresh file for each request avoids races between two Finder drops.
        let invocation = ([script] + args).map(quoted).joined(separator: " ")
        return "#!/bin/bash\n/bin/rm -f -- \"$0\"\nexec \(invocation)\n"
    }
    /// Waits for `open` to hand the request to Terminal, so it never runs on the main thread.
    @concurrent static func open(_ args: [String] = []) async throws {
        guard let script = Bundle.main.path(forResource: "Claude-oMLX", ofType: "command"),
              fm.isExecutableFile(atPath: script) else { throw LauncherError.script }
        let url: URL
        if args.isEmpty {
            url = URL(fileURLWithPath: script)
        } else {
            guard args.allSatisfy(printable) else { throw LauncherError.invalid }
            let temp = fm.temporaryDirectory.appendingPathComponent("Claude-oMLX-\(UUID().uuidString).command")
            let bytes = Data(command(script: script, args: args).utf8)
            try bytes.write(to: temp, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
            url = temp
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", "Terminal", url.path]
        do {
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw LauncherError.terminal }
        } catch {
            if !args.isEmpty { try? fm.removeItem(at: url) }
            throw error
        }
    }
}

#if !TESTING
@main
struct Launcher {
    @MainActor static func main() {
        umask(0o077)
        let args = Array(CommandLine.arguments.dropFirst())
        let store = Store()
        guard let first = args.first, first.hasPrefix("--"), first != "--window" else {
            let app = NSApplication.shared
            let delegate = AppDelegate(forceWindow: args.first == "--window")
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
            return
        }
        do {
            switch first {
            case "--snapshot" where args.count == 2:
                Task.detached {
                    let result = await Catalog.fetch(args[1])
                    print("status\t\(result.state.rawValue)\t\(result.message)")
                    if !result.issue.isEmpty { print("issue\t\(result.issue)") }
                    for model in result.models {
                        let star = model.id == result.defaultID ? " · default" : ""
                        let note = model.note.isEmpty ? "" : " · " + model.note
                        let info = model.context + " · " + model.availability + note + star
                        print(["model",model.id,info,model.blocked ? "0":"1",model.alias].joined(separator: "\t"))
                    }
                    for (path, id) in store.assignments() where printable(path) && printable(id) {
                        print("saved\t\(path)\t\(id)")
                    }
                    exit(0)
                }
                dispatchMain()
            case "--assign" where args.count == 3:
                try store.assign(args[1], model: args[2].isEmpty ? nil : args[2])
            case "--record" where args.count == 4:
                guard let time = Int(args[2]), let limit = Int(args[3]) else { throw LauncherError.invalid }
                try store.record(args[1], time: time, limit: limit)
            case "--edit" where args.count == 3 && ["toggle","remove"].contains(args[1]):
                try store.edit(args[2], operation: args[1])
            case "--restore" where args.count == 4:
                guard let time = Int(args[2]), let index = Int(args[3]) else { throw LauncherError.invalid }
                try store.edit(args[1], operation: "restore", restore: (time,index))
            case "--interface" where args.count == 2 && ["window","terminal"].contains(args[1]):
                try store.setTerminal(args[1] == "terminal")
            case "--version": print("Claude × oMLX \(version)")
            default: throw LauncherError.invalid
            }
        } catch {
            fputs("Launcher: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

#endif

@MainActor
enum LauncherWindow {
    static func make<Content: View>(root: Content, size: CGSize = LauncherLayout.standard,
                     appearance: NSAppearance? = nil) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        // Let SwiftUI install and coordinate the split view, title, and native toolbar.
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = []
        window.contentViewController = controller
        window.setContentSize(size)
        window.contentMinSize = LauncherLayout.minimum
        return window
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private static let show = Notification.Name("local.omlx-claude-launcher.show-window")
    private let forceWindow: Bool
    private var opened = false
    private var window: NSWindow?
    private var settings: NSWindow?
    private var monitor: Any?
    private var claim: WindowClaim?
    /// Folders this copy was asked to open, for the copy that already has the window.
    private var asked: [String] = []
    private var watch: NSKeyValueObservation?
    private var quitting = false
    private let state = PickerState(quit: { NSApp.terminate(nil) })
    init(forceWindow: Bool) { self.forceWindow = forceWindow }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !opened { present() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window != nil { showWindow() }
        return true
    }
    /// The Terminal menu changes the same files while this window waits behind it.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard window != nil else { return }
        // Whoever comes back to the app sees the chat that is shown.
        state.terminals.seen()
        state.reload()
        Task { await state.refresh() }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        opened = true
        // The Terminal menu takes one folder. An open window takes them all.
        if window == nil, state.store.terminal, let path = urls.lazy.compactMap(projectFolder).first {
            sendToTerminal([path])
        } else {
            asked = urls.compactMap(projectFolder)
            present()
            if window != nil { state.open(urls, launch: true) }
        }
    }
    private func sendToTerminal(_ args: [String]) {
        Task {
            do { try await TerminalApp.open(args); NSApp.terminate(nil) }
            catch { state.notice = error.localizedDescription; present(force: true) }
        }
    }
    private func present(force: Bool = false) {
        if window != nil { showWindow(); return }
        if !force && !forceWindow && state.store.terminal { sendToTerminal([]); return }
        guard let claim = WindowClaim.take(state.store) else { handOver(); return }
        self.claim = claim
        NSApp.setActivationPolicy(.regular)
        // One window is all there is, so the tab commands have nothing to do.
        NSWindow.allowsAutomaticWindowTabbing = false
        let menus = MainMenu.make(target: self, action: #selector(run(_:)))
        NSApp.mainMenu = menus.bar
        NSApp.servicesMenu = menus.services
        NSApp.windowsMenu = menus.windows
        NSApp.helpMenu = menus.help
        NSApp.appearance = Appearance.current.style
        let window = LauncherWindow.make(root: PickerView(state: state))
        window.delegate = self
        window.center()
        // A new name lets the taller default apply once now that recent chats are listed.
        window.setFrameAutosaveName("ClaudeOMLXChats")
        self.window = window
        state.onAppearanceChange = { NSApp.appearance = $0.style }
        state.openSettings = { [weak self] in self?.showSettings() }
        state.closeWindow = { [weak self] in self?.window?.performClose(nil) }
        state.terminals.makeRoom = { [weak self] in self?.makeRoom() }
        // Open chats follow the app between light and dark, also the ones that are not shown.
        state.terminals.setTheme(.of(dark: TerminalTheme.isDark(NSApp.effectiveAppearance)))
        watch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                self?.state.terminals.setTheme(.of(dark: TerminalTheme.isDark(NSApp.effectiveAppearance)))
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let main = self.window, let source = event.window else { return event }
            if source === main, main.attachedSheet == nil,
               self.state.terminals.intercept(event, responder: main.firstResponder) { return nil }
            // Settings and panels keep their own keys. A sheet takes them while it is up.
            if self.state.screen == .projects {
                guard source === main, main.attachedSheet == nil else { return event }
            } else {
                guard source === main.attachedSheet else { return event }
            }
            let handled = self.state.key(event, focus: KeyFocus(source.firstResponder),
                                         voiceOver: NSWorkspace.shared.isVoiceOverEnabled)
            return handled ? nil : event
        }
        // Another copy that was asked to open gives way and posts this instead.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(summoned(_:)), name: Self.show, object: state.store.dir.path,
            suspensionBehavior: .deliverImmediately)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        NSApp.activate()
        state.begin()
    }
    private func showWindow() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    @objc private func summoned(_ note: Notification) {
        showWindow()
        // Any process can post this, so the folders are only listed and selected. Starting a chat stays with the person.
        if let paths = note.userInfo?["folders"] as? [String], !paths.isEmpty {
            state.open(paths.map { URL(fileURLWithPath: $0) })
        }
    }
    /// Another copy already shows the window for these settings. Bring it forward and leave.
    private func handOver() {
        let store = state.store
        if let pid = WindowClaim.owner(store), let other = NSRunningApplication(processIdentifier: pid),
           other.bundleIdentifier == Bundle.main.bundleIdentifier {
            NSApp.yieldActivation(to: other)
            other.activate(from: .current)
        }
        DistributedNotificationCenter.default().postNotificationName(
            Self.show, object: store.dir.path, userInfo: asked.isEmpty ? nil : ["folders": asked], deliverImmediately: true)
        NSApp.terminate(nil)
    }
    private func showSettings() {
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(state: state)))
            // No minimize or zoom: the window fits its one pane, and Command-Comma brings it back.
            window.styleMask = [.titled, .closable]
            window.title = "\(appName) Settings"
            window.isReleasedWhenClosed = false
            // The hosting controller reports its size only after the first layout, which is too late to centre by.
            window.setContentSize(LauncherLayout.settings)
            window.center()
            settings = window
        }
        settings?.makeKeyAndOrderFront(nil)
    }
    @objc func run(_ sender: NSMenuItem) {
        if let command = Command(rawValue: sender.tag) { state.perform(command) }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(run(_:)), let command = Command(rawValue: item.tag) else { return true }
        item.title = state.title(command)
        return state.enabled(command)
    }
    /// The first chat needs more room than the list of projects. After that the size is the owner's.
    private func makeRoom() {
        let key = "ClaudeOMLXMadeRoomForChats"
        guard let window, !window.styleMask.contains(.fullScreen), !UserDefaults.standard.bool(forKey: key),
              let screen = window.screen ?? NSScreen.main else { return }
        UserDefaults.standard.set(true, forKey: key)
        let frame = LauncherLayout.roomy(window.frame, within: screen.visibleFrame)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    /// Quit, the window's close button and Escape all end here, so that running chats are asked about once.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitting { return .terminateLater }
        let chats = state.terminals
        if let question = chats.quitQuestion {
            let alert = NSAlert()
            alert.messageText = question
            alert.informativeText = "Claude Code stops now. Every conversation is saved and can be resumed later."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        guard !chats.chats.isEmpty || chats.busy else { return .terminateNow }
        // No process that a chat started may outlive the app. Ending them takes two seconds at most.
        quitting = true
        Task {
            await chats.closeAll()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    /// Closing the window quits the app, so it asks the same question as quitting does.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window, !state.terminals.chats.isEmpty || state.terminals.busy else { return true }
        NSApp.terminate(nil)
        return false
    }
    /// The app is its window. Settings or About left open alone would keep it running with nothing to launch from.
    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }
    /// Edit > Undo then names and restores a project that was removed from the list.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { state.undoManager }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
