import AppKit
import SwiftUI

enum Terminal {
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    static func command(script: String, args: [String]) -> String {
        // A fresh file for each request avoids races between two Finder drops.
        let invocation = ([script] + args).map(quoted).joined(separator: " ")
        return "#!/bin/bash\n/bin/rm -f -- \"$0\"\nexec \(invocation)\n"
    }
    static func open(_ args: [String] = []) throws {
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
    static func main() {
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
                    for model in result.models {
                        let star = model.id == result.defaultID ? " · default" : ""
                        let note = model.note.isEmpty ? "" : " · " + model.note
                        let info = model.context + " · " + model.availability + note + star
                        print(["model",model.id,info,model.blocked ? "0":"1",model.alias].joined(separator: "\t"))
                    }
                    do {
                        for (path, id) in try store.assignments() where printable(path) && printable(id) {
                            print("saved\t\(path)\t\(id)")
                        }
                    } catch { fputs("Could not read project models.\n", stderr); exit(1) }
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
                     appearance: NSAppearance? = Appearance.current.style) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Claude × oMLX"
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
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let forceWindow: Bool
    private var opened = false
    private var window: NSWindow?
    private var monitor: Any?
    private let state = PickerState()
    init(forceWindow: Bool) { self.forceWindow = forceWindow }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !opened { present() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window { window.makeKeyAndOrderFront(nil) }
        return true
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, url.isFileURL else { return }
        let path = folder(url.path) ? url.path : url.deletingLastPathComponent().path
        opened = true
        if state.store.terminal { sendToTerminal([path]) }
        else {
            present()
            state.choose(path, launch: true)
        }
    }
    private func sendToTerminal(_ args: [String]) {
        do { try Terminal.open(args); NSApp.terminate(nil) }
        catch { state.notice = error.localizedDescription; present(force: true) }
    }
    private func present(force: Bool = false) {
        if !force && !forceWindow && state.store.terminal { sendToTerminal([]); return }
        if let window { window.makeKeyAndOrderFront(nil); return }
        NSApp.setActivationPolicy(.regular)
        let main = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu()
        main.addItem(appItem)
        appItem.submenu = appMenu
        let preferences = appMenu.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",")
        preferences.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Claude oMLX", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenuItem(), editMenu = NSMenu(title: "Edit")
        main.addItem(edit); edit.submenu = editMenu
        for (name,key,action) in [("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            editMenu.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
        }
        NSApp.mainMenu = main
        let window = LauncherWindow.make(root: PickerView(state: state))
        window.delegate = self
        window.center()
        // A new name lets the taller default apply once now that recent chats are listed.
        window.setFrameAutosaveName("ClaudeOMLXChats")
        self.window = window
        state.onAppearanceChange = { [weak window] value in window?.appearance = value.style }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let main = self.window, let source = event.window else { return event }
            if self.state.screen == .projects {
                guard source === main, main.attachedSheet == nil else { return event }
            } else {
                guard source === main.attachedSheet else { return event }
            }
            return self.state.key(event) ? nil : event
        }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
        state.begin()
    }
    @objc func settings() { if state.screen == .projects { state.show(.preferences) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
