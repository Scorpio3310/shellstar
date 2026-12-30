import AppKit
import SwiftUI

/// The hand-off to Terminal.app. The terminal inside the window is SwiftTerm, which has a `Terminal` of its own.
enum TerminalApp {
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    /// `first`: the first message of the chat, for the script (`ChatLaunch.firstVariable`).
    static func command(script: String, args: [String], config: String? = nil, first: String? = nil) -> String {
        // A fresh file for each request avoids races between two Finder drops.
        let invocation = ([script] + args).map(quoted).joined(separator: " ")
        // Terminal starts the menu with its own environment, not this app's: a folder named with
        // SHELLSTAR_CONFIG_DIR is handed on, so that the menu keeps the projects and choices the window keeps.
        let export = (config.map { "export SHELLSTAR_CONFIG_DIR=\(quoted($0))\n" } ?? "")
            + (first.map { "export \(ChatLaunch.firstVariable)=\(quoted($0))\n" } ?? "")
        return "#!/bin/bash\n/bin/rm -f -- \"$0\"\n\(export)exec \(invocation)\n"
    }
    /// The folder this app keeps its files in when SHELLSTAR_CONFIG_DIR names one, as `Store` reads it.
    static var configFolder: String? {
        ProcessInfo.processInfo.environment["SHELLSTAR_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
    }
    /// What `--snapshot` prints for the Terminal menu: one line per fact, a kind and then its values, with tabs between.
    /// `engine` is the engine that gave `result`: the saved models are that engine's.
    static func snapshot(_ result: Catalog, _ store: Store, engine: EngineKind = .standard, here: String? = nil, blocks: Bool = false) -> [String] {
        var lines = ["status\t\(result.state.rawValue)\t\(result.message)"]
        // Which engine the models are of, its name, and the engine of projects that have none of their own.
        lines.append(["engine", engine.rawValue, engine.name, store.engine.rawValue].joined(separator: "\t"))
        if !result.issue.isEmpty { lines.append("issue\t\(result.issue)") }
        // A models file that cannot be read counts as no choices, and the menu says so once, as the window does.
        let saved = store.savedModels(engine)
        if saved == nil { lines.append("notice\t" + Store.unreadable) }
        for model in result.models {
            let star = model.id == result.defaultID ? " · default" : ""
            let note = model.note.isEmpty ? "" : " · " + model.note
            let info = model.context + " · " + model.availability + note + star
            // The context window in tokens comes before the alias, which is the only field that may be empty.
            lines.append(["model",model.id,info,model.blocked ? "0":"1",model.limit.map(String.init) ?? "-",model.alias].joined(separator: "\t"))
        }
        for (path, id) in saved ?? [:] where printable(path) && printable(id) { lines.append("saved\t\(path)\t\(id)") }
        // Folders whose chats run on an engine of their own.
        for (path, kind) in store.engines() where printable(path) { lines.append("on\t\(path)\t\(kind.rawValue)") }
        // What the menu has to know of each harness: its name, what follows `--` to go on with the
        // newest conversation and to list the earlier ones, how it is installed, and what stands
        // before a conversation's id to open that one. A dash stands for "it has no such way",
        // because the menu's shell reads two tabs in a row as one.
        for harness in Harness.known {
            let words = [harness.continues, harness.resumes].map { $0.isEmpty ? "-" : $0.joined(separator: " ") }
            let opens = harness.opens.isEmpty ? "-" : harness.opens.joined(separator: " ")
            lines.append((["tool", harness.id, harness.name] + words + [harness.install.isEmpty ? "-" : harness.install, opens]).joined(separator: "\t"))
        }
        // What Settings asks of new chats that only the window's can have, for the menu to say so of its own.
        let network = NetworkPolicy.load(from: store)
        // `blocks`: the Keychain says it, whatever the file does.
        if network.blockNewChats || blocks { lines.append("net\tblock") }
        if network.quietNewChats { lines.append("net\tquiet") }
        if let here { lines.append("net\there\t\(here)") }
        // The harnesses oMLX has no integration for: on oMLX the menu starts them through this helper, not `omlx-cli`.
        for harness in Harness.known where !harness.integrated { lines.append("own\t\(harness.id)") }
        for (path, id) in store.harnesses() where printable(path) { lines.append("uses\t\(path)\t\(id)") }
        // The extra words of a folder and harness, one word a line and in the order they are passed:
        // `o` for oMLX's own, which go before `--`, and `h` for the harness's, which go after it. The
        // word is the last thing on its line, so it may be empty or hold blanks. A line of options
        // that cannot be read is left out whole: half of what someone typed is not what they meant.
        for (key, text) in store.launchOptions().sorted(by: { $0.key < $1.key }) {
            guard let cut = key.firstIndex(of: ":") else { continue }
            let tool = String(key[..<cut]), path = String(key[key.index(after: cut)...])
            guard Harness.valid(tool), path.hasPrefix("/"), printable(path),
                  let options = try? LaunchOptions.read(text, for: tool) else { continue }
            for word in options.launcher { lines.append("opt\t\(path)\t\(tool)\to\t\(word)") }
            for word in options.harness { lines.append("opt\t\(path)\t\(tool)\th\t\(word)") }
        }
        return lines
    }
    /// Waits for `open` to hand the request to Terminal, so it never runs on the main thread.
    /// Before the script's words: the next one is the first message of the chat (`ChatLaunch.first`), and none of them.
    static let firstMark = "--first-message"
    @concurrent static func open(_ args: [String] = []) async throws {
        let first = args.first == firstMark ? args.dropFirst().first : nil, args = first == nil ? args : Array(args.dropFirst(2))
        guard let script = Bundle.main.path(forResource: "Shellstar", ofType: "command"),
              fm.isExecutableFile(atPath: script) else { throw LauncherError.script }
        let url: URL
        let config = configFolder
        if args.isEmpty && config == nil {
            url = URL(fileURLWithPath: script)
        } else {
            guard args.allSatisfy(printable), config.map(printable) ?? true else { throw LauncherError.invalid }
            let temp = fm.temporaryDirectory.appendingPathComponent("Shellstar-\(UUID().uuidString).command")
            let bytes = Data(command(script: script, args: args, config: config, first: first).utf8)
            try bytes.write(to: temp, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
            url = temp
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", "Terminal", url.path]
        task.standardInput = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw LauncherError.terminal }
        } catch {
            if url.path != script { try? fm.removeItem(at: url) }
            throw error
        }
    }
}

#if !TESTING
@main
struct Launcher {
    @MainActor static func main() {
        FileMask.begin()
        let args = Array(CommandLine.arguments.dropFirst())
        // The worker of an update is a copy of this program that swaps the apps once this one has quit. It needs
        // nothing of the app: no window, no settings, no application object.
        if args.first == UpdateWorker.argument { exit(UpdateWorker.main(Array(args.dropFirst()))) }
        EndpointYes.vault = NetworkKeychain.endpoint
        guard let first = args.first, first.hasPrefix("--"), first != "--window" else {
            FileMask.close()
            let app = NSApplication.shared
            NetworkBook.vault = NetworkKeychain()
            ChatEffort.Owns.shared.defaults = .standard
            let delegate = AppDelegate(forceWindow: args.first == "--window")
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
            return
        }
        // Every start of a chat runs this. macOS asks the person nothing for it.
        (KeychainFile(path: "") as any KeychainPlace).silence()
        EndpointYes.patience = 3
        // The Chat view's OpenCode on oMLX, which omlx-cli starts: the helper makes it ask after the person's shell
        // files ran, then becomes omlx-cli. It needs nothing of the app's settings. See `OpenCodeRules.guarded`.
        if first == "--asks", args.count >= 2 {
            EngineRun.perform(OpenCodeRules.guarding(Array(args.dropFirst()), environment: env, folder: fm.currentDirectoryPath))
        }
        // A folder's line in the Terminal menu: its branch, and how many changes are not committed, or "-" when git must
        // not be asked there or is too slow. The window asks git the same way: see `Git.question`.
        if first == "--git", args.count == 2 {
            Task.detached {
                if let repository = Git.repository(args[1]) {
                    print(repository.branch + "\t" + (await Git.changes(args[1], patience: .seconds(1)).map(String.init) ?? "-"))
                }
                exit(0)
            }
            dispatchMain()
        }
        let store = Store()
        do {
            switch first {
            // Whether an earlier chat is to be kept off the internet, which no chat in Terminal can be: the harness, the
            // conversation or an empty word for the newest, and the folder.
            case "--offline" where args.count == 4:
                if store.keptOffline(args[1], args[2], folder: args[3]) { print("offline"); break }
                // The file is no proof of the contrary: a chat's programs can write in it. The Keychain has what the person blocked.
                Task.detached {
                    let said = await NetworkBook.holds(args[1], args[2], folder: args[3])
                    if said == true { print("offline") } else if said == nil, await NetworkBook.unread() { print("unread") }
                    exit(0)
                }
                dispatchMain()
            // The same for a new chat in a folder, whose project may have it so or have sites blocked.
            case "--offline" where args.count == 2:
                if NetworkBook.closes(args[1], store: store) { print("offline"); break }
                Task.detached {
                    let said = await NetworkBook.holdsNew(in: args[1])
                    if said == true { print("offline") } else if said == nil, await NetworkBook.unread() { print("unread") }
                    exit(0)
                }
                dispatchMain()
            // What the launcher script starts a harness under that is to be kept to its project, in words that each end in
            // a NUL byte. See `Fence.answer` and the script's `fence`. The other: whether a folder's chats are to be kept.
            case "--fence" where args.count == 2:
                let words = try Fence.answer(env, terminal: args[1])
                FileHandle.standardOutput.write(Data((words.joined(separator: "\0") + "\0").utf8))
            // Also an earlier chat's own, with the harness and the conversation as for --offline.
            case "--kept" where args.count == 2 || args.count == 4:
                if store.fence(for: args[1]).on || args.count == 4 && store.keptInFolder(args[2], args[3], folder: args[1]) { print("kept") }
            // The harness, and the engine whose models are asked for: without one, that of new projects.
            case "--snapshot" where args.count == 2 || args.count == 3:
                guard let kind = args.count == 3 ? EngineKind(rawValue: args[2]) : store.engine else { throw LauncherError.invalid }
                Task.detached {
                    // The menu waits for this, and not for a person whom macOS asks about the Keychain.
                    async let blocks = NetworkBook.holdsNewChats()
                    if kind == .endpoint { _ = await EndpointKeys.answer(EndpointSettings.read(store)?.account ?? "", within: .seconds(3)) }
                    let engine = Engines.make(kind, store: store)
                    for line in TerminalApp.snapshot(await engine.catalog(for: args[1]), store, engine: kind, here: NetEngine.own(engine), blocks: await blocks == true) { print(line) }
                    exit(0)
                }
                dispatchMain()
            // The helper standing in for omlx-cli for another engine: `start`, `launch list`, `launch …`. See `EngineRun`.
            case "--run" where args.count >= 3:
                // On oMLX only for a harness that oMLX has no integration for: `EngineRun` refuses the others.
                guard let kind = EngineKind(rawValue: args[1]) else { throw LauncherError.invalid }
                // Never the Keychain for the key, which macOS may ask about: the endpoint's comes from the app, for a chat of its own. See `HookAsk`.
                // oMLX's is in its own settings, which `omlx-cli` reads as well.
                EndpointYes.hand(env[EndpointYes.variable])
                let key = kind == .endpoint ? EngineRun.key(store: store, environment: env) : nil
                let engine = kind == .endpoint ? EndpointEngine.make(store: store, key: key ?? "") : Engines.make(kind, store: store)
                let rest = Array(args.dropFirst(2))
                Task.detached {
                    EngineRun.perform(await EngineRun.step(rest, engine: engine, store: store, environment: env, keyless: kind == .endpoint && key == nil))
                }
                dispatchMain()
            // Whether an earlier chat would leave this Mac for a computer where it hasn't been: the harness, the conversation or an empty word
            // for the newest, the folder, the engine and the model. And that the person said it may.
            case "--away" where args.count == 6, "--went" where args.count == 7:
                guard let kind = EngineKind(rawValue: args[4]) else { throw LauncherError.invalid }
                let engine = Engines.make(kind, store: store)
                if first == "--went" { try ChatHome.went(args[1], args[2], folder: args[3], on: engine, model: args[5], host: args[6], store: store); break }
                Task.detached {
                    if let host = await ChatHome.away(args[1], args[2], folder: args[3], on: engine, model: args[5], store: store) { print(host) }
                    exit(0)
                }
                dispatchMain()
            // The model is one of the folder's engine.
            case "--assign" where args.count == 3:
                try store.assign(args[1], model: args[2].isEmpty ? nil : args[2], engine: store.engine(for: args[1]))
            case "--harness" where args.count == 3:
                try store.assign(args[1], harness: args[2].isEmpty ? nil : args[2])
            case "--record" where args.count == 4:
                guard let time = Int(args[2]), let limit = Int(args[3]) else { throw LauncherError.invalid }
                try store.record(launch: args[1], time: time, shown: limit)
            case "--edit" where args.count == 3 && ["toggle","remove"].contains(args[1]):
                try store.edit(args[2], operation: args[1])
            case "--restore" where args.count == 4:
                guard let time = Int(args[2]), let index = Int(args[3]) else { throw LauncherError.invalid }
                try store.edit(args[1], operation: "restore", restore: (time,index))
            case "--interface" where args.count == 2 && ["window","terminal"].contains(args[1]):
                try store.setTerminal(args[1] == "terminal")
            case "--version": print("Shellstar \(version)")
            default: throw LauncherError.invalid
            }
        } catch {
            fputs("Launcher: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

#endif

/// A window that keeps its least size. SwiftUI, as it installs the split view and the toolbar after the window is made,
/// sets the window's least size again, down to nothing, and the window could then be dragged down to its buttons.
/// What is set below the floor is raised to it; a larger least size still goes. A frame saved smaller than the floor,
/// by a copy that let the window shrink, is brought back as large as the floor, under the same top left corner.
/// One that has a `width` keeps it as well, and only its height can be changed.
final class FlooredWindow: NSWindow {
    var floor: CGSize = .zero {
        didSet { contentMinSize = contentMinSize }
    }
    /// The one width of the window's content. Nil: as wide as the person makes it.
    var width: CGFloat? {
        didSet { (contentMinSize, contentMaxSize) = (contentMinSize, contentMaxSize) }
    }
    override var contentMinSize: NSSize {
        get { super.contentMinSize }
        set { super.contentMinSize = NSSize(width: width ?? max(newValue.width, floor.width), height: max(newValue.height, floor.height)) }
    }
    /// SwiftUI sets this one again too. With the least and the most width the same, AppKit offers no resizing at the sides, and
    /// neither zoom nor a tile of macOS makes the window wider.
    override var contentMaxSize: NSSize {
        get { super.contentMaxSize }
        set { super.contentMaxSize = NSSize(width: width ?? newValue.width, height: newValue.height) }
    }
    override var maxSize: NSSize {
        get { super.maxSize }
        set { super.maxSize = NSSize(width: width.map { frameRect(forContentRect: NSRect(x: 0, y: 0, width: $0, height: 0)).width } ?? newValue.width, height: newValue.height) }
    }
    override var minSize: NSSize {
        get { super.minSize }
        set {
            let least = frameRect(forContentRect: NSRect(origin: .zero, size: floor)).size
            super.minSize = NSSize(width: width == nil ? max(newValue.width, least.width) : least.width, height: max(newValue.height, least.height))
        }
    }
    @discardableResult
    override func setFrameAutosaveName(_ name: NSWindow.FrameAutosaveName) -> Bool {
        let kept = super.setFrameAutosaveName(name)
        if let width {
            // From a copy whose window could be made wider or narrower.
            let screens = NSScreen.screens.map(\.visibleFrame)
            func shared(_ screen: CGRect) -> CGFloat { let part = screen.intersection(frame); return part.isNull ? 0 : part.width * part.height }
            let held = Self.held(frame, width: frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: 0)).width,
                                 within: screens.max { shared($0) < shared($1) } ?? frame)
            if held != frame { setFrame(held, display: false) }
        }
        let least = frameRect(forContentRect: NSRect(origin: .zero, size: floor)).size
        if frame.width < least.width || frame.height < least.height {
            var grown = frame
            grown.size = NSSize(width: max(frame.width, least.width), height: max(frame.height, least.height))
            grown.origin.y = frame.maxY - grown.height
            setFrame(grown, display: false)
        }
        return kept
    }
    /// A saved frame in the one width: its height and its top left corner stay, and it moves only as far as it needs to be whole on
    /// the screen, as one whose left part was beyond the edge.
    static func held(_ frame: CGRect, width: CGFloat, within screen: CGRect) -> CGRect {
        let height = min(frame.height, screen.height)
        return CGRect(x: max(screen.minX, min(frame.minX, screen.maxX - width)), y: max(screen.minY, min(frame.maxY, screen.maxY) - height), width: width, height: height)
    }
}

@MainActor
enum LauncherWindow {
    static func make<Content: View>(root: Content, size: CGSize = LauncherLayout.standard, appearance: NSAppearance? = nil,
                     delegate: NSWindowDelegate? = nil, minimum: CGSize = LauncherLayout.minimum, oneWidth: Bool = false) -> NSWindow {
        let window = FlooredWindow(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                                   backing: .buffered, defer: false)
        window.floor = minimum
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        // Before the content: a window keeps the first undo manager it is asked for, and SwiftUI asks while
        // it is installed. A delegate set later is never asked, and Edit > Undo stays empty.
        window.delegate = delegate
        // Let SwiftUI install and coordinate the split view, title, and native toolbar.
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = []
        window.contentViewController = controller
        window.setContentSize(size)
        window.contentMinSize = minimum
        if oneWidth { window.width = size.width }
        return window
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    static let show = Notification.Name("local.shellstar.show-window")
    private let forceWindow: Bool
    private var opened = false
    private var window: NSWindow?
    /// The Settings window, once it has been asked for.
    private(set) var settings: NSWindow?
    /// The window of the First Steps, while they are open. A new one each time: it comes over the main window, wherever that is then.
    private(set) var steps: NSWindow?
    private var stepsCloser: FirstStepsCloser?
    /// The keyboard was last in the steps' window, not in the main one.
    private var stepsAhead = false
    /// The main window has come out of the Dock for the steps. AppKit puts it in front and gives it the keyboard as it arrives, after the
    /// steps have had both, and says that it is out long before. So all that is heard of either window has the steps take both again
    /// (`follow`), until the person presses something once it is there: from then on whichever window is wanted stays in front.
    private var stepsFollow = false {
        didSet {
            if stepsFollow, following == nil {
                following = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                    if let self, self.state.onScreen { self.stepsFollow = false }
                    return event
                }
            } else if !stepsFollow, let following {
                NSEvent.removeMonitor(following)
                self.following = nil
            }
        }
    }
    private var following: Any?
    /// The Software Update window, once there was something to show in it.
    private(set) var updateWindow: NSWindow?
    /// The Harness Benchmark window, once it has been asked for. A run goes on while it is closed.
    private(set) var benchmarkWindow: NSWindow?
    private var benchmarkModel: BenchWindowModel?
    /// The Network History window, once it has been asked for.
    private(set) var networkHistoryWindow: NSWindow?
    private var networkHistoryModel: NetworkHistoryModel?
    /// The Check Setup window, once it has been asked for.
    private(set) var checkSetupWindow: NSWindow?
    private(set) var checkSetupModel: CheckSetupModel?
    /// What Check Setup asks. The checks hand in their own.
    var checkProbes = CheckProbes()
    /// What the Network History window reads: the chats' network history on disk.
    var networkHistory: any NetworkHistoryReading = EmptyNetworkHistory()
    private var updateCloser: UpdateWindowCloser?
    /// When the notification about a new version was last clicked. macOS sends a reopen with the click, which would
    /// bring the main window over the update window that the click asked for.
    private var updateClicked: ContinuousClock.Instant?
    private var monitor: Any?
    private var claim: WindowClaim?
    /// Folders this copy was asked to open, for the copy that already has the window.
    private var asked: [String] = []
    private var watch: NSKeyValueObservation?
    private let state: PickerState
    /// Where the chats' hooks report to. Nil until the app has started, and when the socket could not.
    private var hooks: HookControl?
    private var networkWatch: NetworkWatch?
    /// macOS notifications about chats that wait. Nil outside the app's own bundle.
    private let notifier = ChatNotifier.make()
    /// Holds the Mac awake for the chats that ask for it.
    private let awake = KeepAwake()
    /// The app's item in the menu bar, once there is a window to bring back with it.
    private(set) var menuBar: MenuBarItem?
    /// The small window for a new chat that the shortcut opens over any app.
    private(set) lazy var quick: QuickChatWindow = {
        let quick = QuickChatWindow(state: state)
        quick.chat.summon = { [weak self] in self?.summon(nil) }
        return quick
    }()
    /// Where that item gets its place from. The checks hand in none.
    var menuBarPlace: @MainActor () -> MenuBarItem.Place? = { MenuBarItem.system() }
    /// How long quitting waits for a change that is still being saved. One save gives up on a held lock after two seconds.
    var grace = Duration.seconds(3)
    /// The wait in `leave` is over, so the quit that follows is not to wait again.
    private var waited = false
    /// Set while `leave` waits. Whoever asks for the window in that time takes it back.
    private var leaving = false
    /// Puts a window on screen, in front of the others. The checks replace it, because they must never show one.
    /// `launch` is the app's first window. Whoever started the app wants to see it, so it comes forward
    /// whatever is in front, also when a command-line program started it and no app gave way. Later the
    /// app only asks: a window that is called back must not take the keyboard from work in another app.
    var front: (_ window: NSWindow, _ launch: Bool) -> Void = { window, launch in
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        guard launch else { NSApp.activate(); return }
        NSApp.activate(ignoringOtherApps: true)
        // An app that has just become a regular one is not always heard at once.
        DispatchQueue.main.async { if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) } }
    }
    /// Puts a window up among the app's own without bringing the app forward or taking the keyboard: what the daily
    /// update check shows when it may not notify. The checks replace it, because they must never show one.
    var raise: (_ window: NSWindow) -> Void = { $0.orderFront(nil) }
    /// Whether a window is in the Dock. The checks say it of theirs, which are never on screen.
    var inDock: (_ window: NSWindow) -> Bool = { $0.isMiniaturized }
    /// Lets another copy come forward in this one's place. The checks replace it: there the other copy is the checks themselves.
    var yield: (_ other: NSRunningApplication) -> Void = { other in
        NSApp.yieldActivation(to: other)
        other.activate(from: .current)
    }
    /// Asks before a benchmark under way is cut off. The checks replace it, because they must never show an alert.
    var confirmBenchmark: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "Stop the benchmark and quit?"
        alert.informativeText = "The run under way is not scored. Resume, in the Harness Benchmark window, goes on with the next one."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    /// Asks before chats that run in the window are cut off. The checks replace it, because they must never show an alert.
    var confirm: (_ question: String) -> Bool = { question in
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "The chats stop now. What each has saved of its conversation can be resumed later."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
    init(forceWindow: Bool, state: PickerState = PickerState()) {
        self.forceWindow = forceWindow
        self.state = state
        super.init()
        state.onAppearanceChange = { NSApp.appearance = $0.style }
        state.openSettings = { [weak self] in self?.showSettings() }
        state.showFirstStepsAgain = { [weak self] in self?.repeatFirstSteps() }
        state.firstSteps.show = { [weak self] in self?.showSteps() }
        state.firstSteps.close = { [weak self] in self?.closeSteps() }
        state.firstSteps.leads = { [weak self] in self?.summon(nil) }
        state.firstSteps.keyed = { [weak self] in self?.stepsKeyed == true }
        state.openBenchmark = { [weak self] in self?.showBenchmark(nil) }
        state.openBenchmarkPreset = { [weak self] in self?.showBenchmark(preset: $0) }
        // From the start, also when nobody has looked at the benchmark's window yet.
        state.ownDesk = OwnDesk(model: { [weak self] in self?.benchmark() }, show: { [weak self] in self?.showBenchmark(nil) })
        state.openNetworkHistory = { [weak self] in self?.showNetworkHistory(chat: $0) }
        state.openCheckSetup = { [weak self] in self?.showCheckSetup(path: $0, tool: $1, chat: $2) }
        state.openGoTo = { [weak self] in self?.showGoTo($0) }
        state.quit = { [weak self] in self?.dismiss() }
        // A chat is looked at only while the window is on screen. Closed, the app waits in the menu bar,
        // and may well be the active app with nothing to show.
        state.terminals.effects.active = { [weak self] in NSApp.isActive && self?.window?.isVisible == true }
        state.closeWindow = { [weak self] in self?.window?.performClose(nil) }
        state.terminals.makeRoom = { [weak self] in self?.makeRoom() }
        state.terminals.effects.awake = { [awake] in awake.hold($0) }
        if let notifier {
            state.terminals.effects.prepare = { notifier.ask() }
            state.terminals.effects.notify = { notifier.post($0) }
            state.terminals.effects.withdraw = { notifier.withdraw($0) }
            notifier.open = { [weak self] in self?.reveal($0) }
            // Start oMLX or Ollama on the notice that it stopped responding. The window stays where it is.
            notifier.act = { [weak state] action in state?.startServer(action.engine) }
            notifier.openUpdate = { [weak self] in self?.updateNotificationClicked() }
            state.askNotifications = { [weak state] in
                Task { let leave = await notifier.request(); state?.notificationLeave = leave }
            }
            state.openNotificationSettings = {
                let id = Bundle.main.bundleIdentifier ?? ""
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + id) {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        let updates = state.updates
        updates.show = { [weak self] in self?.showUpdate(quietly: false) }
        updates.dismiss = { [weak self] in self?.updateWindow?.orderOut(nil) }
        // A daily check that finds something never takes the keyboard from a chat: it says so in a notification, as
        // macOS's own updates do, and where the app may not notify, its window comes up behind whatever is in front.
        updates.announce = { [weak self] release in
            guard let self else { return }
            guard let notifier = self.notifier else { self.showUpdate(quietly: true); return }
            Task { [weak self] in if await !notifier.announce(release) { self?.showUpdate(quietly: true) } }
        }
        // Not from inside the task that asks: a quit that waits for the chats runs the main run loop until they have
        // ended, and work for the main queue that is asked for from inside a block of it would wait behind that block.
        updates.quit = { [weak self] in
            guard let self else { return }
            self.perform(#selector(AppDelegate.quitToUpdate), with: nil, afterDelay: 0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if !TESTING
        // Before any chat starts, so that none of its programs starts unseen.
        ProcessKin.shared.start(before: state.store.leftRunning(), tell: { [store = state.store] left in try? store.record(leftRunning: left) })
        // The checks start the browser themselves, in folders of their own.
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/shellstar-browser").path
        state.browsers.start(store: state.store, helper: fm.isExecutableFile(atPath: helper) ? helper : nil,
                             resources: Bundle.main.resourcePath, chats: { [state] in state.terminals.chats })
        // Read when a chat prints an address, so that a port changed in the engine counts. Only the port is kept.
        state.browsers.modelPort = { [state] in state.engine.port() }
        state.browsers.held = { LocalNetworkAsk.holds($0, $1) }
        state.browsers.sees = { [state] chat in state.catalog.models.first { $0.id == chat.model }?.vision }
        hooks = HookControl.start(store: state.store, helper: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/shellstar-hook").path,
                                  chats: { [state] in state.terminals.chats }, network: state.network)
        // Each chat started from now on gets its own proxy while Watch Network Traffic is on.
        networkWatch = NetworkWatch.start(hub: state.network)
        Task.detached { EngineDoor.sweep() }
        networkHistory = HubNetworkHistory(hub: state.network)
        // The copies kept for Undo, and those of files that went with messages: at the start and once a day, what is too old
        // or too much goes.
        state.undoKeeper = .shared
        Task { await UndoKeeper.shared.resume() }
        Task(priority: .background) { [state] in
            while !Task.isCancelled {
                await UndoKeeper.shared.tidy()
                await state.sweepCopies()
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
        #endif
        if !opened { present() }
        #if !TESTING
        // Once the projects are known.
        state.takeBackMerges()
        #endif
    }
    /// The Terminal menu opens the app again when a session ends. A copy that is still running gets this
    /// and no arguments: its window comes forward, or is made, and shows what the session changed.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The reopen that comes with a click on the update notification: the click asked for the update window.
        if updateJustClicked, let updateWindow {
            updateClicked = nil
            front(updateWindow, false)
            return false
        }
        // The app is running already, so this is not a launch: the window is made, and only asks to come forward.
        if window == nil { present(force: true, launch: false) } else {
            let ahead = stepsAhead, docked = window.map(inDock) == true
            showWindow()
            // The main window would hide them: back from the Terminal app, with a harness that they asked for, one goes on with them.
            if ahead, let steps { front(steps, false); stepsFollow = docked }
        }
        return true
    }
    /// Hidden or behind another app, a chat that asks is still counted on the Dock icon.
    func applicationDidResignActive(_ notification: Notification) { stepsFollow = false; state.terminals.away() }
    func applicationDidBecomeActive(_ notification: Notification) {
        renew()
        // A program that had the shortcut may have quit meanwhile.
        state.shortcut.retry()
        // Leave to notify may have been given or taken in System Settings meanwhile: a window without a project says it as it is.
        if let notifier { Task { [state] in state.notificationLeave = await notifier.leave() } }
        // Coming forward for the click on the update notification, the app leaves that window in front.
        if updateJustClicked, let updateWindow, updateWindow.isVisible { front(updateWindow, false) }
    }
    /// Someone clicked the notification about a new version: its window comes forward. A notification left from
    /// before the app was last quit knows of a release that this run has not asked for yet, so that one checks again.
    func updateNotificationClicked() {
        updateClicked = .now
        if state.updates.release == nil { checkForUpdates(nil) } else { showUpdate(quietly: false) }
    }
    private var updateJustClicked: Bool { updateClicked.map { ContinuousClock.now - $0 < .seconds(2) } ?? false }
    /// The Terminal menu changes the same files while this window waits behind it.
    private func renew() {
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
            // A reopen may have asked for the window while Terminal was being opened. Then the app stays.
            do { try await TerminalApp.open(args); if window == nil, benchmarkAgreed() { leave() } }
            catch { state.notice = error.localizedDescription; present(force: true) }
        }
    }
    private func present(force: Bool = false, launch: Bool = true) {
        if window != nil { showWindow(); return }
        if !force && !forceWindow && state.store.terminal { sendToTerminal([]); return }
        guard let claim = WindowClaim.take(state.store) else { handOver(); return }
        self.claim = claim
        NSApp.setActivationPolicy(.regular)
        // One window is all there is, so the tab commands have nothing to do.
        NSWindow.allowsAutomaticWindowTabbing = false
        AsTyped.begin()
        let menus = MainMenu.make(target: self, action: #selector(run(_:)), recent: { [weak self] in self?.state })
        NSApp.mainMenu = menus.bar
        NSApp.servicesMenu = menus.services
        NSApp.windowsMenu = menus.windows
        NSApp.helpMenu = menus.help
        NSApp.appearance = Appearance.current.style
        // Somebody new gets the First Steps over it, and a rim of it is to be seen behind them.
        let size = state.bringsFirstSteps ? LauncherLayout.first(within: NSScreen.main?.visibleFrame) : LauncherLayout.standard
        let window = LauncherWindow.make(root: PickerView(state: state), size: size, delegate: self)
        window.center()
        // The window keeps its place and size between starts under this name.
        window.setFrameAutosaveName("ShellstarWindow")
        self.window = window
        // Open chats follow the app between light and dark, also the ones that are not shown.
        state.terminals.setTheme(.of(dark: TerminalTheme.isDark(NSApp.effectiveAppearance)))
        watch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in
                self?.state.terminals.setTheme(.of(dark: TerminalTheme.isDark(NSApp.effectiveAppearance)))
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // The agent's keys that come back from a page are nobody's here: `SyntheticInput` stops them.
            if SyntheticInput.made(event) { return event }
            if let self, self.asksHere(event.window), self.state.cancelsOutside(event) { return nil }
            guard let self, let main = self.window, let source = event.window else { return event }
            let steps = self.steps, over = steps?.attachedSheet
            // What is typed right after a click on a line in Review is for the field that comes there.
            if ChatNoteEarly.takes(event, in: source) { return nil }
            // Escape is the innermost popover's before it is a terminal's, a field's or the window's.
            if PopoverEscape.takes(event, in: source) { return nil }
            // And Return is a question's that stands over the window, unless one went on writing.
            if QuestionKeys.takes(event, in: source) { return nil }
            // The First Steps have keys of their own: their window, a panel in it, and their list of all models.
            if let steps, source === steps || source === over || source.parent === steps {
                if source.parent === steps { return self.state.runsKey(event.keyCode, in: source, for: self.state.steps) ? nil : event }
                if source === steps, over != nil { return event }
                return self.state.stepsKey(event, focus: KeyFocus(source.firstResponder), listed: source === over) ? nil : event
            }
            if source === main, main.attachedSheet == nil,
               self.state.terminals.intercept(event, responder: main.firstResponder) { return nil }
            // What is written goes to the field on show, not to the list beside it.
            if source === main, WritingField.takes(event, in: main, self.state) { return nil }
            // Once something in the panel of a project's page was clicked, its popover has the keyboard.
            if source.parent === main, !(source is GoToWindow), self.state.runsKey(event.keyCode, in: source) { return nil }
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
        // Once the window is there and nobody waits for it.
        Task { [weak self] in try? await Task.sleep(for: .seconds(3)); self?.goTo.prepare() }
        // Another copy that was asked to open gives way and posts this instead.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(summoned(_:)), name: Self.show, object: WindowClaim.key(state.store),
            suspensionBehavior: .deliverImmediately)
        front(window, launch)
        window.makeFirstResponder(nil)
        // The status bar reads the Mac's load only while some of the window can be seen: not while it
        // is in the Dock, behind other windows, on another space or on a display that sleeps.
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteOcclusion(); self?.follow() }
        }
        state.begin()
        giveKeyboard()
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.stepsFollow { return self.follow() }
                self.stepsAhead = false
                self.giveKeyboard()
            }
        }
        let menuBar = MenuBarItem(state: state, place: menuBarPlace)
        menuBar.actions = MenuBarItem.Actions(
            show: { [weak self] in self?.summon($0) },
            // For the First Steps, which would stand over the page, it is Later.
            newChat: { [weak self] in self?.summon(nil); self?.state.leaveFirstSteps(); self?.state.chatWithoutProject() },
            openFolder: { [weak self] in self?.summon(nil); self?.state.perform(.openFolder) },
            settings: { [weak self] in NSApp.activate(ignoringOtherApps: true); self?.showSettings() },
            // The question about running chats is an alert, and an alert of an app that is behind is not seen.
            quit: { NSApp.activate(ignoringOtherApps: true); NSApp.terminate(nil) },
            // Without the item nothing would say that the app is still there, so its window comes back.
            changed: { [weak self] on in if !on, self?.window?.isVisible == false { self?.showWindow() } })
        self.menuBar = menuBar
        menuBar.begin()
        #if !TESTING
        // Only the copy with the window looks for updates. The checks ask nothing of GitHub by themselves.
        state.updates.begin()
        // And only that one has the shortcut. The checks take none on the Mac they run on.
        HotKey.shared.pressed = { [weak self] in self?.quick.toggle() }
        state.shortcut.begin()
        #endif
    }
    private func noteOcclusion() {
        guard let window else { return }
        let seen = window.occlusionState.contains(.visible)
        if state.onScreen != seen { state.onScreen = seen }
    }
    /// Forward, with the lists as they are now: whoever asks for the window has often just changed them.
    /// `forward` is for a click in the menu bar: the window comes whatever app is in front.
    private func showWindow(forward: Bool = false) {
        guard let window else { return }
        leaving = false
        // The app was on its way out and stays. The chats it ended are offered again.
        state.thaw()
        state.attended = true
        front(window, forward)
        renew()
    }
    /// The menu bar item asks for the window, and for a chat in it when it names one.
    private func summon(_ chat: OpenChat.ID?) {
        if window == nil { present(force: true) } else { showWindow(forward: true) }
        if let chat { state.showChat(chat) }
    }
    /// Someone clicked the notification about a chat: the window comes forward and shows it.
    private func reveal(_ chat: OpenChat.ID) {
        if window == nil { present(force: true, launch: false) } else { showWindow() }
        if chat == PickerState.laterNotice { return state.show(.later) }
        state.showChat(chat)
    }
    @objc private func summoned(_ note: Notification) {
        showWindow()
        // Any process can post this, so the folders are only listed and selected. Starting a chat stays with
        // the person, and a chat that is shown keeps the window and the keyboard: what is being typed into it
        // must not turn into commands for the list.
        if let paths = note.userInfo?["folders"] as? [String], !paths.isEmpty {
            state.open(paths.map { URL(fileURLWithPath: $0) }, aside: true)
        }
    }
    /// Another copy already shows the window for these settings. Bring it forward and leave.
    private func handOver() {
        let store = state.store
        if let pid = WindowClaim.owner(store), let other = NSRunningApplication(processIdentifier: pid),
           other.bundleIdentifier == Bundle.main.bundleIdentifier {
            yield(other)
        }
        DistributedNotificationCenter.default().postNotificationName(
            Self.show, object: WindowClaim.key(store), userInfo: asked.isEmpty ? nil : ["folders": asked],
            deliverImmediately: true)
        leave()
    }
    /// Settings, made the first time it is asked for. It comes forward as a window that is called back does.
    private func showSettings() {
        // A font that was installed since the window was last opened is in the list.
        state.listFonts()
        let window = settings ?? SettingsWindow.make(state: state)
        settings = window
        state.readBenchmark()
        front(window, false)
    }
    /// The window of the First Steps, over the main one, or forward again. Where a main window has the whole screen they come over it.
    private func showSteps() {
        guard let main = window else { return }
        if let steps { return front(steps, false) }
        let closer = FirstStepsCloser(front: { [weak self] in self?.stepsAhead = true }, covered: { [weak self] in self?.follow() }, gone: { [weak self] in
            // Closed by hand it is Later. The window is let go of first, as the steps would close it once more.
            self?.steps = nil
            self?.stepsAhead = false
            self?.stepsFollow = false
            self?.state.leaveFirstSteps()
        })
        let steps = FirstStepsWindow.make(state: state, frame: stepsFrame(over: main), delegate: closer)
        (self.steps, stepsCloser, stepsAhead) = (steps, closer, true)
        front(steps, false)
        // As in the main window nothing has the keyboard at first: Return is the blue button's.
        steps.makeFirstResponder(nil)
    }
    private func stepsFrame(over main: NSWindow) -> CGRect {
        LauncherLayout.steps(over: main.frame, within: (main.screen ?? NSScreen.main)?.visibleFrame ?? main.frame)
    }
    /// The steps in front and with the keyboard again, once the turn is over in which the main window took them.
    private func follow() {
        guard stepsFollow else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, stepsFollow, let steps, !(steps.isKeyWindow && steps.occlusionState.contains(.visible)) else { return }
            front(steps, false)
        }
    }
    func windowDidDeminiaturize(_ notification: Notification) { if notification.object as? NSWindow === window { follow() } }
    /// Opens the steps, or something in them, over the main window, which comes first, also out of the Dock.
    private func overMain(_ open: () -> Void) {
        guard steps == nil else { return open() }
        let docked = window.map(inDock) == true
        summon(nil)
        open()
        stepsFollow = docked && steps != nil
    }
    /// The main window has gone into full screen, a space of its own, or has come back from it. The steps come along and stand over it, in
    /// its middle again, and the keyboard stays with whom it was.
    private func stepsComeAlong() {
        guard let main = window, let steps else { return }
        let ahead = stepsAhead
        steps.setFrame(stepsFrame(over: main), display: true)
        front(steps, false)
        if !ahead { main.makeKey() }
        stepsAhead = ahead
    }
    private func closeSteps() {
        guard let steps else { return }
        self.steps = nil
        FirstStepsWindow.close(steps)
    }
    /// The Software Update window, made the first time there is something to show. `quietly` puts it up without
    /// bringing the app forward, for a daily check that found a new version.
    private func showUpdate(quietly: Bool) {
        let window = updateWindow ?? {
            let closer = UpdateWindowCloser(updates: state.updates)
            updateCloser = closer
            return UpdateWindow.make(updates: state.updates, aster: { [state] in (state.aster, state.asterMoves) }, delegate: closer)
        }()
        updateWindow = window
        if quietly { raise(window) } else { front(window, false) }
    }
    /// Window › Harness Benchmark: its window, made the first time. What it runs lives as long as the app.
    @objc func showBenchmark(_ sender: Any?) {
        let model = benchmark()
        let window = benchmarkWindow ?? BenchWindow.make(model: model)
        benchmarkWindow = window
        model.reload()
        front(window, false)
    }
    /// File › Open Recent: the window comes forward with the folder's project selected and its page shown.
    @objc func openRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        if window == nil { present(force: true, launch: false) } else { showWindow(forward: true) }
        state.openRecent(path)
    }
    /// Window › Go To…, from whichever of the app's windows, also while this one is closed.
    private func showGoTo(_ words: String) {
        guard let window else { return }
        if goTo.shown { return goTo.close(back: true) }
        // From Settings or another window of the app's: that one has the keyboard again after Esc.
        let from = keyWindow()
        if from !== window { showWindow(forward: true) }
        goTo.open(words, over: window, from: from === window ? nil : from)
    }
    /// The panel of ⌘K.
    private(set) lazy var goTo = GoToPanel(state: state)
    /// Window › Network History…: what every chat sent and got, by harness, period and project.
    @objc func showNetworkHistory(_ sender: Any?) { showNetworkHistory(chat: nil) }
    /// The Network History window, made the first time: for one chat, from its row, or for every chat.
    func showNetworkHistory(chat: NetworkHistoryChat?) {
        let model = networkHistoryModel ?? NetworkHistoryModel(store: networkHistory)
        networkHistoryModel = model
        model.engine = NetEngine.outside(state.engine) == nil ? state.engine.name : ""
        model.show(chat)
        let window = networkHistoryWindow ?? NetworkHistoryWindow.make(model: model)
        networkHistoryWindow = window
        front(window, false)
    }
    /// Window › Check Setup…: the selected project, checked.
    /// After the launch the field of the project's page has the keyboard, as nothing else in the window does. SwiftUI gives
    /// a field none before the window is the key one, so this waits for that, and ends for good once somebody has it.
    private func giveKeyboard() {
        guard !keyboardGiven else { return }
        Task { [weak self] in
            for _ in 0 ..< 30 {
                guard let self, !keyboardGiven, let window, window.isKeyWindow else { return }
                guard window.firstResponder === window, state.screen == .projects, state.terminals.shown == nil else { keyboardGiven = true; return }
                if state.draft != nil, state.takesWords { state.drafts.focus = state.path }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
    private var keyboardGiven = false

    @objc func showCheckSetup(_ sender: Any?) { showCheckSetup(path: nil, tool: nil) }
    /// The Check Setup window, made the first time: for a project and harness, from a chat that stopped, or for the
    /// selected project.
    func showCheckSetup(path: String?, tool: String?, chat: CheckedChat? = nil) {
        let model = checkSetupModel ?? CheckSetupModel(state: state, probes: checkProbes)
        if checkSetupModel == nil {
            model.front = { [weak self] in
                guard let self else { return }
                if self.window == nil { self.present(force: true, launch: false) } else { self.showWindow(forward: true) }
            }
        }
        checkSetupModel = model
        model.show(path: path, tool: tool, chat: chat)
        let window = checkSetupWindow ?? CheckSetupWindow.make(model: model)
        checkSetupWindow = window
        front(window, false)
    }
    /// A question asked from a project's rows: the window, set up for it. While a run is under way, the window shows
    /// that run and keeps its choices.
    func showBenchmark(preset: BenchPreset) {
        let model = benchmark()
        if !model.coordinator.phase.busy { model.apply(preset) }
        showBenchmark(nil)
    }
    /// The benchmark's model and coordinator, made once. They ask oMLX and the harnesses as chats do.
    func benchmark() -> BenchWindowModel {
        if let benchmarkModel { return benchmarkModel }
        let state = state
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: BenchEngine.make(state.engine)), archive: BenchArchive(state.store))
        // Run Later too, between two of its tasks.
        coordinator.chatsBusy = { [weak state] in state.map { $0.terminals.chats.contains { $0.activity == .working } || $0.later.running } ?? false }
        coordinator.versions = { [weak state] id in await state?.benchmarkVersion(of: id) }
        // Their own tasks stay out of every run's reach, wherever they are: the project, the app's copies and results, and
        // what the harnesses wrote down of the chats.
        let own = BenchOwn()
        coordinator.places = { [weak state] tasks in
            guard let state else { return nil }
            let app = [homeURL.appendingPathComponent("Library/Application Support/Shellstar"), UndoKeeper.standard, state.store.dir.appendingPathComponent("benchmark")]
            return await OwnPlaces.find(tasks, store: own.root, projects: state.projects.map(\.path), app: app)
        }
        let model = BenchWindowModel(coordinator: coordinator, archive: coordinator.archive, suites: BenchSuite.available(), state: state, own: own)
        var line = state.engine.line
        // The engine is read again at each start: the project shown, its port or its tool may have changed since.
        model.refresh = { [weak state, weak coordinator] in
            guard let state, let coordinator else { return }
            coordinator.runner.engine = BenchEngine.make(state.engine)
            line = state.engine.line
        }
        // It goes first on its engine, to its end: the chats' messages wait for it (see ChatTurns.swift).
        state.terminals.turns.benchmark = { [weak state, weak coordinator, weak model] in
            guard let state, let coordinator, coordinator.phase.busy, let line else { return nil }
            return ChatTurns.Benchmark(line: line, left: coordinator.left(history: model?.history ?? [], speeds: state.speeds))
        }
        coordinator.chatWorks = { [weak state] in line.map { state?.terminals.turns.working($0) ?? false } ?? false }
        state.benchmarkRunning = { [weak coordinator] in
            guard let coordinator, coordinator.phase.busy, let id = coordinator.result?.id else { return [] }
            return [id]
        }
        benchmarkModel = model
        return model
    }
    /// Whether a benchmark is under way, which a quit has to end.
    private var benchmarking: Bool { benchmarkModel?.coordinator.phase.busy == true }
    /// Whether the app may end a benchmark under way: there is none, or the person agrees. Every way out asks it:
    /// Quit, closing the window, Escape and a launch into Terminal, when the app goes with them.
    private func benchmarkAgreed() -> Bool { !benchmarking || confirmBenchmark() }
    /// App menu › About Shellstar: AppKit's own panel, with the version that runs as Settings and the update window say it,
    /// 1.0.0 beta 1 rather than 1.0.0-beta.1.
    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: AppVersion.aboutPanel(state.updates.running))
    }
    /// Help › Shellstar Guide, Release Notes and Report an Issue…: the project's pages on GitHub, in the browser.
    @objc func openHelp(_ sender: NSMenuItem) {
        guard let link = HelpLink(rawValue: sender.tag) else { return }
        NSWorkspace.shared.open(link.url(version: state.updates.running))
    }
    /// App menu › Check for Updates…: the window comes at once and says what GitHub answers.
    @objc func checkForUpdates(_ sender: Any?) {
        showUpdate(quietly: false)
        Task { await state.updates.check(manual: true) }
    }
    /// Help › First Steps…, and Show Again… in Settings: their window comes over the main one, which is brought back where it is closed and
    /// goes on showing what it shows. Open already, theirs comes forward.
    @objc func showFirstSteps(_ sender: Any?) {
        overMain { state.openFirstSteps() }
    }
    private func repeatFirstSteps() {
        overMain { state.repeatFirstSteps() }
    }
    /// Install and Relaunch, once the new app is ready: the quit that Quit is, with its question about running chats.
    @objc func quitToUpdate() {
        NSApp.terminate(nil)
        // Still here: the quit was cancelled. The new app stays ready for another try.
        state.updates.quitCancelled()
    }
    /// Another window of the app that has the keyboard, such as Settings or About. Command-W closes that
    /// one, and not the chat in the window behind it. A sheet or an alert is not a window to close.
    static func aside(key: NSWindow?, main: NSWindow?) -> NSWindow? {
        guard let key, key !== main, key.sheetParent == nil, key.styleMask.contains(.closable) else { return nil }
        return key
    }
    /// Whether Find is for the Settings window's search: Settings has the keyboard, and no question is up over it.
    static func findsSettings(key: NSWindow?, settings: NSWindow?) -> Bool {
        guard let key, let settings else { return false }
        return key === settings && key.attachedSheet == nil
    }
    /// The windows from the one with the keyboard down to the First Steps, on which it hangs: a panel of theirs, their list of all models, or
    /// a question, also one over that list. Empty while the keyboard is in their own window or in another.
    private var overSteps: [NSWindow] { downToSteps(from: keyWindow()).dropLast() }
    private func downToSteps(from window: NSWindow?) -> [NSWindow] {
        guard let steps, let window else { return [] }
        let down = Array(sequence(first: window) { $0 === steps ? nil : $0.sheetParent ?? $0.parent })
        return down.last === steps ? down : []
    }
    /// Whether Escape in a window is for the question about another computer: over the First Steps it is theirs alone, and over the main
    /// window not theirs.
    func asksHere(_ window: NSWindow?) -> Bool {
        guard let asker = state.outsideRequest?.asker, asker != .settings else { return true }
        return (asker == .steps) != downToSteps(from: window).isEmpty
    }
    /// A sheet or a question among them is answered first: nothing acts in the main window behind it.
    private var stepsAsk: Bool { overSteps.contains { $0.sheetParent != nil } }
    private var stepsKeyed: Bool { !downToSteps(from: keyWindow()).isEmpty }
    /// The commands that work while the steps have the keyboard: each opens or shows something, or is for the whole app. What changes, moves,
    /// stops or answers the chat behind them is off. Those of `leading` show it in the main window, which comes forward with them.
    static let besideSteps: Set<Command> = leading.union([.openFolder, .goTo, .settings, .reload, .close, .biggerText, .smallerText, .defaultText])
    private static let leading: Set<Command> = [.newChat, .looseChat, .nextChat, .previousChat, .nextNeeding]
    /// The window with the keyboard. The checks name one, because their windows are never on screen.
    var keyWindow: () -> NSWindow? = { NSApp.keyWindow }
    @objc func run(_ sender: NSMenuItem) {
        guard let command = Command(rawValue: sender.tag), !stepsAsk else { return }
        // ⌘W in a panel of the First Steps closes the panel, as Escape does.
        if command == .close, !overSteps.isEmpty { state.firstSteps.panels.open = nil; return }
        let keyed = stepsKeyed
        if keyed, command == .chatView { return state.turnFirstPlace() }
        guard !keyed || Self.besideSteps.contains(command) else { return }
        if command == .close, let other = Self.aside(key: keyWindow(), main: window) { other.performClose(nil); return }
        // ⌘F in Settings goes to its own search field, not to the projects behind it.
        if command == .find, Self.findsSettings(key: keyWindow(), settings: settings) {
            state.settingsNavigation.searching = true
            return
        }
        // Its page is there to be written on: the window comes with it when it is closed, or behind another of the app's.
        if command == .looseChat || keyed && Self.leading.contains(command), state.enabled(command), let window, keyWindow() !== window { showWindow(forward: true) }
        if command == .goTo, window?.attachedSheet != nil { return }
        let asked = state.touched
        state.perform(command)
        // So does the main window with a folder that was opened over the steps, and not with a panel that was cancelled.
        if keyed, command == .openFolder, state.touched != asked { showWindow(forward: true) }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(showFirstSteps(_:)) { return state.firstStep != nil || state.opensFirstSteps }
        guard item.action == #selector(run(_:)), let command = Command(rawValue: item.tag) else { return true }
        if stepsAsk { return false }
        if stepsKeyed, command == .chatView {
            item.title = state.firstPlace == .chat ? "Show in Terminal" : command.title
            return state.turnsFirstPlace
        }
        if stepsKeyed, !Self.besideSteps.contains(command) { return false }
        if command == .close && (!overSteps.isEmpty || Self.aside(key: keyWindow(), main: window) != nil)
            || command == .find && Self.findsSettings(key: keyWindow(), settings: settings) {
            item.title = command.title
            return true
        }
        // It stands over the window, where a sheet or a question is answered first.
        if command == .goTo, window?.attachedSheet != nil { return false }
        item.title = state.title(command)
        item.state = state.checked(command) ? .on : .off
        // Why it is off, where that is not plain to see.
        if [.commit, .mergeBack, .removeWorktree].contains(command) { item.subtitle = state.reason(command) }
        return state.enabled(command)
    }
    /// The first chat needs more room than the list of projects. After that the size is the owner's.
    private func makeRoom() {
        let key = "madeRoomForChats"
        guard let window, !window.styleMask.contains(.fullScreen), !UserDefaults.standard.bool(forKey: key),
              let screen = window.screen ?? NSScreen.main else { return }
        UserDefaults.standard.set(true, forKey: key)
        let frame = LauncherLayout.roomy(window.frame, within: screen.visibleFrame)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    // MARK: Quitting

    /// Whether the app stays when its window goes: it has an item in the menu bar to come back from.
    private var lingers: Bool { state.menuBar && window != nil }
    /// A launch that went to Terminal leaves the launcher. With the item in the menu bar only the window goes, and the chats
    /// in it run on.
    private func dismiss() {
        if lingers { window?.close() } else if benchmarkAgreed() { leave() }
    }
    /// How the app ends itself: after a launch, when its window closes or another copy has one.
    /// The windows go at once. Chats in the window end with it, and a pin or a model that is still being
    /// saved gets a moment to land first.
    private func leave() {
        window?.orderOut(nil)
        steps?.orderOut(nil)
        settings?.orderOut(nil)
        updateWindow?.orderOut(nil)
        benchmarkWindow?.orderOut(nil)
        quick.close()
        leaving = true
        // What is open now is what the next start offers. It is noted before the chats end.
        state.freeze()
        // The chats go with the window, now and not a moment later: AppKit quits an app whose last window
        // has closed, and that quit must find no running chat to ask about a second time.
        state.terminals.endAll()
        state.splashDesk.quit()
        Task {
            await settle()
            // A reopen or another copy asked for the window meanwhile. It is back, and the app stays.
            guard leaving else { return }
            waited = true
            NSApp.terminate(nil)
        }
    }
    /// What has to be over before the app may go. No process that is still below a chat outlives the app:
    /// ending them takes two seconds at most. Then a change that is still being saved lands.
    private func settle() async {
        await state.terminals.closeAll()
        _ = await state.finished(within: grace)
        // A launch that was on its way when the app was asked to go has opened its chat meanwhile.
        await state.terminals.closeAll()
        // A turn that was at work has ended with its chat, and can be undone at the next start.
        await UndoKeeper.shared.settled()
        // What a chat had put into the background may run on: the app's next run names it.
        await Task.detached { ProcessKin.shared.report(all: true) }.value
    }
    /// Whether the app may go: no chat is running in the window, or the person agrees to end them.
    private func agreed() -> Bool { state.quitQuestion.map(confirm) ?? true }
    /// Quit from the menu, the Dock or a logout asks about running chats, then waits for the same things.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // "Later" keeps the main thread in a run loop until the reply. That suits a quit that came in as an
        // event, but not the one `leave` asks for from a task: the reply would wait behind that very task.
        // `leave` has asked nothing and waited for everything by then.
        if waited { return .terminateNow }
        guard agreed(), benchmarkAgreed() else { return .terminateCancel }
        state.freeze()
        guard state.busy || !state.terminals.chats.isEmpty || state.terminals.busy || UndoKeeper.shared.isEnding else { return .terminateNow }
        Task {
            await settle()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    /// Closing the window ends the app, so it asks what quitting asks. A yes goes on to `windowWillClose`.
    /// With the item in the menu bar nothing ends, and there is nothing to ask.
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender !== window || lingers || agreed() && benchmarkAgreed() }
    /// The app is its window. Settings or About left open alone would keep it running with nothing to launch from.
    /// With the item in the menu bar the app stays, the chats run on, and the window comes back from there.
    func windowWillClose(_ notification: Notification) {
        // The First Steps go with it, as with Later: the window comes back with their card.
        if notification.object as? NSWindow === window { state.leaveFirstSteps() }
        guard lingers else { leave(); return }
        state.attended = false
        state.terminals.away()
    }
    /// macOS brings a window back from full screen to the size the person last gave it, and not to one that it was given since, as for
    /// the browser beside a chat (`BrowserRoom`) or the first chat (`makeRoom`).
    private var beforeFullScreen: NSRect?
    func windowWillEnterFullScreen(_ notification: Notification) {
        if let window, notification.object as? NSWindow === window { beforeFullScreen = window.frame }
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        if let window, notification.object as? NSWindow === window { stepsComeAlong() }
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        defer { stepsComeAlong() }
        guard let before = beforeFullScreen else { return }
        beforeFullScreen = nil
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? before
        if let back = LauncherLayout.returned(window.frame, from: before, within: visible) { window.setFrame(back, display: true) }
    }
    /// Edit > Undo then names and restores a project that was removed from the list.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { state.undoManager }
    /// AppKit asks this too when the small window closes while this one is hidden or in the Dock, as it counts only windows
    /// that are in sight. This one is there all the same: only once it goes, with `leave`, does the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !lingers && (window == nil || leaving) }
    /// The chats are gone with the app, and so is what was said about them.
    func applicationWillTerminate(_ notification: Notification) {
        // After Install and Relaunch the worker takes over from here: it waits for this process to end.
        state.updates.terminating()
        notifier?.clear()
        state.browsers.stop()
        // Also where ⌘Q ended the app and no window was closed. The next start goes on from where a download was.
        state.splashDesk.quit()
        // A harness the benchmark started must not work on after the app.
        BenchProcess.endAll()
        hooks?.stop()
        networkWatch?.stop()
        // The conversation being read is finished or left out, and the next start goes on after it.
        state.inside.quit()
    }
}
