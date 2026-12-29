import AppKit
import SwiftUI

/// What the menu bar offers beyond the standard items. `PickerState` decides when each one applies,
/// so the menus, the buttons and the keys cannot disagree.
enum Command: Int, CaseIterable {
    case newChat = 1, continueChat, resume, openFolder, terminal
    case changeModel, load, pin, showInFinder, editor, remove
    case find, sidebar, reload, settings
    case close, biggerText, smallerText, defaultText, nextChat, previousChat, keepAwake, statusBar
    case updateHarness, launchOptions, worktreeChat
    case newTab, reopenTab, previousTab, nextTab
    case chatView, nextNeeding, runCheck, keepTask
    case findNext, findPrevious
    case looseChat, goOn
    case commit, mergeBack, removeWorktree
    case changeRuns, changeHarness
    case runLater, sendLater
    case goTo
    case keepPrompt
    case goOnAlone
    case changeEffort

    var title: String {
        switch self {
        case .newChat: "New Chat"
        case .continueChat: "Continue Last Chat"
        case .resume: "Resume…"
        case .openFolder: "Open Folder…"
        case .terminal: "Open Terminal Menu"
        case .changeModel: "Manage Models…"
        case .changeRuns: "Model and Engine…"
        case .changeHarness: "Harness…"
        case .changeEffort: "Effort…"
        case .load: "Load Model"
        case .editor: "Open in Editor"
        case .pin: "Pin"
        case .showInFinder: "Show in Finder"
        case .remove: "Remove from History"
        case .find: "Find"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .sidebar: "Hide Sidebar"
        case .reload: "Reload"
        case .settings: "Settings…"
        case .close: "Close Window"
        case .biggerText: "Bigger"
        case .smallerText: "Smaller"
        case .defaultText: "Default Text Size"
        case .nextChat: "Show Next Chat"
        case .previousChat: "Show Previous Chat"
        case .keepAwake: "Keep Mac Awake"
        case .goOnAlone: AwayItem.title
        case .statusBar: "Hide Status Bar"
        case .updateHarness: "Update Harness…"
        case .launchOptions: "Launch Options…"
        case .worktreeChat: "New Chat in a New Worktree"
        case .newTab: "New Tab"
        case .reopenTab: "Reopen Closed Tab"
        case .previousTab: "Show Previous Tab"
        case .nextTab: "Show Next Tab"
        // Named after the other mode: the one the chat shown would move to. See `PickerState.title`.
        case .chatView: "Show in Chat View"
        case .nextNeeding: "Next Chat Needing You"
        case .runCheck: "Run Check"
        case .keepTask: OwnTurn.title
        case .looseChat: "New Chat Without a Project"
        case .goOn: GoOnButton.title
        case .commit: "Commit…"
        case .mergeBack: "Merge Back…"
        case .removeWorktree: "Remove Worktree…"
        case .runLater: "Run Later…"
        case .sendLater: "Run Later"
        case .goTo: "Go To…"
        // Named after what is there to keep. See `PickerState.title`.
        case .keepPrompt: "Keep Last Message as a Prompt…"
        }
    }
    /// Command shortcuts for the menu bar. The bare keys of the window are handled in `PickerState.key`.
    var shortcut: (key: String, modifiers: NSEvent.ModifierFlags)? {
        switch self {
        case .newChat: ("n", .command)
        case .continueChat: ("n", [.command, .shift])
        case .worktreeChat: ("n", [.command, .option])
        case .looseChat: ("n", [.command, .control])
        case .resume: ("o", [.command, .shift])
        case .openFolder: ("o", .command)
        // To a project, a chat or a command by a few letters of its name, as in most apps with many places.
        case .goTo: ("k", .command)
        // The whole list, as ⇧ with the browser's key gives the browser the whole area.
        case .changeModel: ("k", [.command, .option, .shift])
        // The panels of the field. Tab leads there only with macOS's Keyboard Navigation on.
        case .changeRuns: ("k", [.command, .option])
        case .changeHarness: ("k", [.command, .control])
        case .changeEffort: ("e", [.command, .option])
        case .load: ("l", .command)
        case .pin: ("d", .command)
        case .find: ("f", .command)
        case .findNext: ("g", .command)
        case .findPrevious: ("g", [.command, .shift])
        case .sidebar: ("s", [.command, .control])
        case .reload: ("r", .command)
        case .settings: (",", .command)
        // Closes the shown chat, and the window when a project is shown.
        case .close: ("w", .command)
        case .biggerText: ("+", .command)
        case .smallerText: ("-", .command)
        case .defaultText: ("0", .command)
        // Arrow keys, because the chats are a column, and because [ and ] need Option on many keyboards.
        case .nextChat: (String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option])
        case .previousChat: (String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option])
        // As in Finder and Safari.
        case .statusBar: ("/", .command)
        // The tabs of the browser beside the chat, as in Safari and Chrome. The arrows pair with the chats' ⌥⌘↑ and ⌥⌘↓.
        case .newTab: ("t", .command)
        case .reopenTab: ("t", [.command, .shift])
        case .previousTab: (String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .option])
        case .nextTab: (String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .option])
        // As VS Code and Cursor show and hide their terminal. Free in the menus, in the terminal, where the menu has a key
        // with Command first and only one it does not take goes on to a program that asked for such keys, and in macOS's
        // own shortcuts.
        case .chatView: ("j", .command)
        // A as in attention. With Option, as the other moves between chats.
        case .nextNeeding: ("a", [.command, .option])
        // Beside the Return that sends it.
        case .sendLater: ("\r", [.command, .option])
        case .terminal, .showInFinder, .editor, .remove, .keepAwake, .updateHarness, .launchOptions, .goOn,
             .commit, .mergeBack, .removeWorktree, .runCheck, .keepTask, .keepPrompt, .runLater, .goOnAlone: nil
        }
    }
}

/// The View menu's Show Browser and Hide Browser, for the chat that is shown. The item asks the window's state
/// itself, by the same rules as the side pane's signs.
@MainActor final class BrowserMenu: NSObject, NSMenuItemValidation {
    static let shortcut = (key: "b", modifiers: NSEvent.ModifierFlags([.command, .option]))
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    /// The state of the app's one window, found through what it shows. None while the First Steps have the keyboard: what these menus change
    /// is beside the chat behind them.
    static func window() -> PickerState? {
        let state = NSApp?.windows.lazy.compactMap { ($0.contentViewController as? NSHostingController<PickerView>)?.rootView.state }.first
        return state?.firstSteps.keyed() == true ? nil : state
    }
    @objc func toggle(_ sender: NSMenuItem) {
        guard let state = state(), state.browserEnabled else { return }
        state.toggleBrowser()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = state()
        item.title = state?.browserTitle ?? "Show Browser"
        return state?.browserEnabled == true
    }
}

/// The View menu's Show Side Pane and Hide Side Pane, for the chat that is shown: what the button at the bar's end does. Its key
/// is the one macOS gives a pane at a window's end (SwiftUI's `InspectorCommands`), as ⌃⌘S is the sidebar's.
@MainActor final class SidePaneMenu: NSObject, NSMenuItemValidation {
    static let shortcut = (key: "i", modifiers: NSEvent.ModifierFlags([.command, .control]))
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func toggleSidePane(_ sender: NSMenuItem) {
        guard let state = state(), state.networkEnabled else { return }
        state.toggleSidePane()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = state()
        item.title = state?.sidePaneTitle ?? "Show Side Pane"
        return state?.networkEnabled == true
    }
}

/// The View menu's Show Network and Hide Network, for the chat that is shown: its connections in the pane beside the
/// terminal, as the side pane's Network page shows them.
@MainActor final class NetworkMenu: NSObject, NSMenuItemValidation {
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func toggleNetwork(_ sender: NSMenuItem) {
        guard let state = state(), state.networkEnabled else { return }
        state.toggleNetwork()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = state()
        item.title = state?.networkTitle ?? "Show Network"
        return state?.networkEnabled == true
    }
}

/// The View menu's Show Agents and Hide Agents, for the chat that is shown: what its agents do, in the pane beside it. Off in a chat
/// without agents.
@MainActor final class AgentsMenu: NSObject, NSMenuItemValidation {
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func toggleAgents(_ sender: NSMenuItem) {
        guard let state = state(), state.agentsEnabled else { return }
        state.toggleAgents()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = state()
        item.title = state?.agentsTitle ?? "Show Agents"
        return state?.agentsEnabled == true
    }
}

/// The View menu's Expand Browser and Show Chat Beside Browser, for the chat that is shown: its browser takes the
/// chat's whole area, or shares it with the terminal again.
@MainActor final class BrowserExpandMenu: NSObject, NSMenuItemValidation {
    static let shortcut = (key: "b", modifiers: NSEvent.ModifierFlags([.command, .option, .shift]))
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func expand(_ sender: NSMenuItem) {
        guard let state = state(), state.expandEnabled else { return }
        state.toggleExpanded()
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let state = state()
        item.title = state?.expandTitle ?? "Expand Browser"
        return state?.expandEnabled == true
    }
}

/// File › Open Recent: every folder the history remembers, newest first, the pinned ones too, by name with the path in
/// the tooltip. Choosing one selects it in the window and shows its page. The sidebar lists only the newest few of the
/// projects without chats, so this is the way to the others besides the search. There is no Clear Menu: Remove from
/// History in a project's menu takes one away.
@MainActor final class OpenRecentMenu: NSObject, NSMenuDelegate {
    static let title = "Open Recent"
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in Self.items(state()) { menu.addItem(item) }
    }
    /// The items for the window's state. A folder whose name another one has too says its path under its name.
    static func items(_ state: PickerState?) -> [NSMenuItem] {
        // The chats without a project are always in the sidebar, and no folder the person opened.
        let folders = state?.recentFolders.filter { !LooseChats.is($0.path) } ?? []
        guard let state, !folders.isEmpty else {
            let none = NSMenuItem(title: "No Recent Folders", action: nil, keyEquivalent: "")
            none.isEnabled = false
            return [none]
        }
        var names: [String: Int] = [:]
        for folder in folders { names[folder.name, default: 0] += 1 }
        return folders.map { folder in
            // Found the way Check for Updates is: up from the window with the keyboard to the app's delegate.
            let item = NSMenuItem(title: folder.name, action: #selector(AppDelegate.openRecent(_:)), keyEquivalent: "")
            item.representedObject = folder.path
            item.toolTip = shortened(folder.path)
            if names[folder.name, default: 0] > 1 { item.subtitle = shortened(folder.path) }
            item.image = NSImage(systemSymbolName: state.available(folder.path) ? "folder" : "externaldrive.badge.exclamationmark",
                                 accessibilityDescription: nil)
            // A question about ending a chat is answered first, as for the other commands.
            item.isEnabled = state.closeRequest == nil
            return item
        }
    }
}

/// The menu's keys that come first in the page, before a web app can keep them: Point at Element, Expand Browser and
/// the tabs'.
/// None of them is the person's step in the page, so they do not take the browser over.
@MainActor enum BrowserMenus {
    static var keys: [(key: String, modifiers: NSEvent.ModifierFlags)] {
        [BrowserPickMenu.shortcut, BrowserExpandMenu.shortcut] + [Command.newTab, .reopenTab, .previousTab, .nextTab, .close].compactMap(\.shortcut)
    }
    /// Whether a key is one of them, Caps Lock or not.
    static func first(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        return keys.contains { $0.modifiers == flags && $0.key == key }
    }
}

@MainActor
enum MainMenu {
    /// Every `Command` item sends `action` to `target` with the command as its tag. Show Browser asks `browser`
    /// for the window's state, and Open Recent asks `recent`, which has it also while the window is closed.
    static func make(target: AnyObject, action: Selector, browser: @escaping @MainActor () -> PickerState? = BrowserMenu.window,
                     recent: (@MainActor () -> PickerState?)? = nil)
        -> (bar: NSMenu, services: NSMenu, windows: NSMenu, help: NSMenu) {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        func add(_ commands: Command..., to menu: NSMenu) {
            for command in commands {
                let item = menu.addItem(withTitle: command.title, action: action, keyEquivalent: command.shortcut?.key ?? "")
                item.keyEquivalentModifierMask = command.shortcut?.modifiers ?? []
                item.target = target
                item.tag = command.rawValue
            }
        }
        func standard(_ title: String, _ selector: Selector, _ key: String = "",
                      _ modifiers: NSEvent.ModifierFlags = .command, to menu: NSMenu) {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: key).keyEquivalentModifierMask = modifiers
        }

        let app = menu(appName), services = NSMenu(title: "Services")
        // The app delegate's, as Check for Updates… is: AppKit's panel, with the version said in words.
        standard("About \(appName)", #selector(AppDelegate.showAbout(_:)), to: app)
        // Found the way AppKit finds a target it is not given: up from the window with the keyboard to the app's delegate.
        standard(SoftwareUpdate.menuTitle, #selector(AppDelegate.checkForUpdates(_:)), to: app)
        app.addItem(.separator())
        add(.settings, to: app)
        app.addItem(.separator())
        app.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = services
        app.addItem(.separator())
        standard("Hide \(appName)", #selector(NSApplication.hide(_:)), "h", to: app)
        standard("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], to: app)
        standard("Show All", #selector(NSApplication.unhideAllApplications(_:)), to: app)
        app.addItem(.separator())
        standard("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q", to: app)

        let file = menu("File")
        add(.newChat, .worktreeChat, .looseChat, .continueChat, .resume, to: file)
        file.addItem(.separator())
        add(.openFolder, to: file)
        // Every folder in the history, also those the sidebar leaves out. Its items are made each time it opens.
        let folders = NSMenu(title: OpenRecentMenu.title)
        let recents = OpenRecentMenu(state: recent ?? browser)
        folders.delegate = recents
        folders.autoenablesItems = false
        let opening = file.addItem(withTitle: OpenRecentMenu.title, action: nil, keyEquivalent: "")
        opening.submenu = folders
        // A menu holds its delegate weakly. The item keeps it.
        opening.representedObject = recents
        add(.terminal, to: file)
        file.addItem(.separator())
        // The list of tasks for the night. A new chat's Send button and the Chat menu put one on it.
        add(.runLater, to: file)
        // For the chat that is shown, with a checkmark while it is on.
        add(.keepAwake, to: file)
        file.addItem(.separator())
        // The browser beside the chat shown.
        add(.newTab, .reopenTab, to: file)
        file.addItem(.separator())
        add(.close, to: file)

        let edit = menu("Edit")
        standard("Undo", Selector(("undo:")), "z", to: edit)
        standard("Redo", Selector(("redo:")), "z", [.command, .shift], to: edit)
        edit.addItem(.separator())
        standard("Cut", #selector(NSText.cut(_:)), "x", to: edit)
        standard("Copy", #selector(NSText.copy(_:)), "c", to: edit)
        standard("Paste", #selector(NSText.paste(_:)), "v", to: edit)
        standard("Select All", #selector(NSText.selectAll(_:)), "a", to: edit)
        edit.addItem(.separator())
        add(.find, .findNext, .findPrevious, to: edit)

        let view = menu("View")
        // The chat shown in its terminal or in the Chat view, as Chat | Terminal in the toolbar moves it, which a narrow
        // toolbar has no room for.
        add(.chatView, to: view)
        view.addItem(.separator())
        // The line of facts under a chat's terminal, and the browser beside it.
        add(.sidebar, to: view)
        // The pane at the other side, whichever page it has.
        let siding = SidePaneMenu(state: browser)
        let side = view.addItem(withTitle: "Show Side Pane", action: #selector(SidePaneMenu.toggleSidePane(_:)), keyEquivalent: SidePaneMenu.shortcut.key)
        side.keyEquivalentModifierMask = SidePaneMenu.shortcut.modifiers
        side.target = siding
        side.representedObject = siding
        add(.statusBar, to: view)
        let browsing = BrowserMenu(state: browser)
        let item = view.addItem(withTitle: "Show Browser", action: #selector(BrowserMenu.toggle(_:)),
                                keyEquivalent: BrowserMenu.shortcut.key)
        item.keyEquivalentModifierMask = BrowserMenu.shortcut.modifiers
        // A menu item holds its target weakly. This keeps it.
        item.target = browsing
        item.representedObject = browsing
        // The browser alone in the chat's area, and back beside the terminal.
        let expanding = BrowserExpandMenu(state: browser)
        let expand = view.addItem(withTitle: "Expand Browser", action: #selector(BrowserExpandMenu.expand(_:)),
                                  keyEquivalent: BrowserExpandMenu.shortcut.key)
        expand.keyEquivalentModifierMask = BrowserExpandMenu.shortcut.modifiers
        expand.target = expanding
        expand.representedObject = expanding
        // In the browser beside the chat shown: an element the person points at is told to its agent.
        let pointing = BrowserPickMenu(state: browser)
        let point = view.addItem(withTitle: BrowserPickMenu.title, action: #selector(BrowserPickMenu.point(_:)),
                                 keyEquivalent: BrowserPickMenu.shortcut.key)
        point.keyEquivalentModifierMask = BrowserPickMenu.shortcut.modifiers
        point.target = pointing
        point.representedObject = pointing
        // What the shown chat's project's browser keeps, cleared after the popover's question. No key: it is rare,
        // and signs the person out.
        let clearing = BrowserDataMenu(state: browser)
        let clear = view.addItem(withTitle: BrowserDataMenu.title, action: #selector(BrowserDataMenu.clear(_:)), keyEquivalent: "")
        clear.target = clearing
        clear.representedObject = clearing
        // The page the pane shows, in the person's own browser.
        let outside = BrowserOutsideMenu(state: browser)
        let leaving = view.addItem(withTitle: BrowserOutside.title, action: #selector(BrowserOutsideMenu.openOutside(_:)), keyEquivalent: "")
        leaving.target = outside
        leaving.representedObject = outside
        // The chat's connections, in the browser's place.
        let networking = NetworkMenu(state: browser)
        let network = view.addItem(withTitle: "Show Network", action: #selector(NetworkMenu.toggleNetwork(_:)), keyEquivalent: "")
        network.target = networking
        network.representedObject = networking
        // What the chat's agents do, in the same place.
        let working = AgentsMenu(state: browser)
        let agents = view.addItem(withTitle: "Show Agents", action: #selector(AgentsMenu.toggleAgents(_:)), keyEquivalent: "")
        agents.target = working
        agents.representedObject = working
        standard("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], to: view)
        view.addItem(.separator())
        // The text of the built-in terminal.
        add(.biggerText, .smallerText, .defaultText, to: view)
        view.addItem(.separator())
        add(.reload, to: view)

        let project = menu("Project")
        add(.changeHarness, .changeRuns, .changeEffort, .changeModel, .load, .launchOptions, to: project)
        project.addItem(.separator())
        // Named after the shown project's harness.
        add(.updateHarness, to: project)
        project.addItem(.separator())
        add(.pin, .showInFinder, .editor, to: project)
        project.addItem(.separator())
        add(.remove, to: project)

        // What comes of the chat that is shown: its changes into the project, and a chat without a project into one.
        let chat = menu("Chat")
        add(.sendLater, .goOnAlone, to: chat)
        chat.addItem(.separator())
        add(.commit, .mergeBack, .removeWorktree, to: chat)
        chat.addItem(.separator())
        add(.runCheck, .keepTask, .keepPrompt, to: chat)
        chat.addItem(.separator())
        add(.goOn, to: chat)

        let windows = menu("Window")
        standard("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", to: windows)
        standard("Zoom", #selector(NSWindow.performZoom(_:)), to: windows)
        windows.addItem(.separator())
        add(.goTo, .nextChat, .previousChat, .nextNeeding, to: windows)
        add(.nextTab, .previousTab, to: windows)
        windows.addItem(.separator())
        // A window of its own, found the way Check for Updates is: up from the key window to the app's delegate.
        standard(BenchWindow.title, #selector(AppDelegate.showBenchmark(_:)), BenchWindow.shortcut.key, BenchWindow.shortcut.modifiers,
                 to: windows)
        standard(NetworkHistoryWindow.menuTitle, #selector(AppDelegate.showNetworkHistory(_:)), to: windows)
        standard(CheckSetupWindow.menuTitle, #selector(AppDelegate.showCheckSetup(_:)), CheckSetupWindow.shortcut.key,
                 CheckSetupWindow.shortcut.modifiers, to: windows)
        windows.addItem(.separator())
        standard("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), to: windows)

        // The project's pages on GitHub, which the app delegate opens in the browser. macOS puts its search over them.
        let help = menu("Help")
        help.addItem(withTitle: "First Steps…", action: #selector(AppDelegate.showFirstSteps(_:)), keyEquivalent: "")
        for link in HelpLink.allCases {
            if link == .releaseNotes { help.addItem(.separator()) }
            help.addItem(withTitle: link.title, action: #selector(AppDelegate.openHelp(_:)), keyEquivalent: "").tag = link.rawValue
        }
        return (bar, services, windows, help)
    }
}

/// Help's items: the guide, the notes of the version that runs, and a new issue, on the app's repository on GitHub.
enum HelpLink: Int, CaseIterable {
    case guide, releaseNotes, issue

    var title: String {
        switch self {
        case .guide: "\(appName) Guide"
        case .releaseNotes: "Release Notes"
        case .issue: "Report an Issue…"
        }
    }
    /// The notes of `version`'s release, and the releases page for a build that is no release, as a "dev" one.
    func url(version: String) -> URL {
        let repository = "https://github.com/" + UpdateFeed.repository
        switch self {
        case .guide: return URL(string: repository + "/blob/main/docs/guide.md")!
        case .releaseNotes:
            guard AppVersion(version) != nil else { return UpdateFeed.page }
            return URL(string: repository + "/releases/tag/v" + version) ?? UpdateFeed.page
        case .issue: return URL(string: repository + "/issues/new")!
        }
    }
}
