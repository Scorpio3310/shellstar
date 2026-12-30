import Foundation

/// The panes of the Settings window, in the sidebar's order.
enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general, engine, chats, appearance, harnesses
    case statusBar = "status-bar"
    case browser, about

    var id: Self { self }
    /// The name in the sidebar and over the pane. The agent-facing texts of the browser say
    /// "Settings › Browser for Agents", so that one keeps its long name.
    var title: String {
        switch self {
        case .general: "General"
        case .engine: "Engine"
        case .chats: "Chats"
        case .appearance: "Appearance"
        case .harnesses: "Harnesses"
        case .statusBar: "Status Bar"
        case .browser: "Browser for Agents"
        case .about: "About"
        }
    }
    /// The symbol on the pane's tile in the sidebar.
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .engine: "server.rack"
        case .chats: "bubble.left.fill"
        case .appearance: "paintpalette.fill"
        case .harnesses: "hammer.fill"
        case .statusBar: "rectangle.bottomthird.inset.filled"
        case .browser: "globe"
        case .about: "info"
        }
    }
}

/// The words of one row of the Settings window: a short title, one line on what a change does, and the longer
/// text that shows when the pointer rests on the row. The panes, the search, the checks and the check of the
/// docs all read them from here, so that they cannot disagree.
struct SettingText: Identifiable, Equatable, Sendable {
    /// The row's name. Where a row has a file of its own in the settings folder, it has that file's name.
    let id: String
    let pane: SettingsPane
    /// The title of the section it is in.
    let section: String
    let title: String
    /// What a change does, in one line.
    var detail: String
    var help = ""
    /// Other words a person might search for it by.
    var keywords: [String] = []

    /// Whether every word of a search is in the row's title, its line, its section's or pane's name, or its keywords.
    func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return false }
        let fields = [title, detail, section, pane.title] + keywords
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }
}

/// A group of rows under a small heading, with a footer where a rule needs explaining. `note` is a section that
/// explains rather than offers a choice: it has no rows.
struct SettingsSection: Identifiable, Equatable, Sendable {
    let pane: SettingsPane
    let title: String
    var footer = ""
    /// False where its rows speak for themselves between two others.
    var headed = true
    /// What stands over the rows, by the engine that new projects run on.
    var notes: [EngineKind: String] = [:]
    func note(on engine: EngineKind) -> String { notes[engine] ?? "" }
    var id: String { pane.rawValue + "/" + title }
    var rows: [SettingText] { SettingsCatalog.rows.filter { $0.pane == pane && $0.section == title } }
    /// Whether the pane shows the heading. One that only says again the pane's name, or the title of the one row
    /// under it, is left out, as System Settings leaves it out.
    var showsHeading: Bool {
        let rows = rows
        return headed && title != pane.title && !(rows.count == 1 && rows[0].title == title)
    }
}

enum SettingsCatalog {
    static let tagline = "Your coding agents, on your own Mac."
    /// The panes whose choices Reset to Defaults puts back: all but About.
    static let resetPanes = BrowserSettings.listed(SettingsPane.allCases.filter { $0 != .about }.map(\.title))

    /// Every section, in the order of its pane.
    static let sections: [SettingsSection] = [
        SettingsSection(pane: .general, title: "General"),
        SettingsSection(pane: .general, title: "Startup", footer: "In the Terminal menu, press comma to come back to the window."),
        SettingsSection(pane: .general, title: "Menu Bar", footer: "Without it, closing the window ends the chats and quits \(appName)."),
        SettingsSection(pane: .general, title: ShortcutRow.text.section),
        SettingsSection(pane: .engine, title: "Engine", footer: "Each engine keeps its own model for each project."),
        SettingsSection(pane: .engine, title: "Custom Endpoint",
                        footer: "An address on another computer asks first: chats on it leave this Mac."),
        // No heading over the first rows, and no footer under Waiting Chats, which would say of Notice Stuck Chats what is
        // true of notifications only (the notifications row's help says it).
        SettingsSection(pane: .chats, title: "Chats"),
        SettingsSection(pane: .chats, title: "Waiting Chats"),
        SettingsSection(pane: .chats, title: "Undo"),
        SettingsSection(pane: .chats, title: "Search"),
        SettingsSection(pane: .chats, title: "Network", footer: "For chats in \(appName)'s window, not those in the Terminal app."),
        SettingsSection(pane: .appearance, title: "Appearance"),
        SettingsSection(pane: .appearance, title: ReadingSettings.section),
        SettingsSection(pane: .appearance, title: "Text", headed: false),
        SettingsSection(pane: .appearance, title: AsterSettings.section),
        SettingsSection(pane: .harnesses, title: "New Projects", footer: "The Terminal menu uses the same choice."),
        SettingsSection(pane: .harnesses, title: "Updates",
                        footer: "Nothing is installed until you choose Update."),
        SettingsSection(pane: .harnesses, title: "Harness Benchmark"),
        SettingsSection(pane: .harnesses, title: "Context Window",
                        notes: [.omlx: "oMLX manages context automatically. Claude Code uses the smallest limit across the selected models. An estimate can change after loading.",
                                .ollama: "Ollama cuts a prompt that is longer than its context window without saying so. Start Ollama gives it 64K, unless you set it yourself. An Ollama that you started keeps its own.",
                                .splash: "Splash gives a model as long a context window as this Mac's memory holds, and reckons it anew at each start. A harness is told the one that it got.",
                                .endpoint: "Your server sets each model's context window, and a harness is told the one that the server names. Where it names none, check it in the server."]),
        SettingsSection(pane: .statusBar, title: "Status Bar"),
        SettingsSection(pane: .statusBar, title: "Items",
                        footer: "Right-click the bar for the same choices. A narrow window leaves out the least telling first."),
        SettingsSection(pane: .browser, title: "Browser"),
        SettingsSection(pane: .browser, title: "Sites", footer: BrowserSettings.explanation),
        SettingsSection(pane: .about, title: "Software Update",
                        footer: "The request names the repository and \(appName)'s version, and nothing else. Nothing is installed until you choose Install and Relaunch."),
        SettingsSection(pane: .about, title: "Settings"),
    ]

    /// A line at the foot of a pane, for what is chosen elsewhere.
    static let hints: [SettingsPane: String] = [
        .engine: "To choose for one project, open its page and click the harness or the model in the field. The list of models has those of every engine.",
        .chats: "To keep the Mac awake for one chat: File › Keep Mac Awake.",
        .harnesses: "To choose for one project, open its page and click the harness or the model in the field. The list of models has those of every engine. Its launch options: Project › Launch Options…",
    ]

    /// Every row, in the order of its pane.
    static let rows: [SettingText] = before + between + looks + StatusItem.Kind.allCases.map(itemRow) + after

    private static let before: [SettingText] = [
        SettingText(id: "first-steps", pane: .general, section: "General", title: "First Steps",
                    detail: "The model, the harness and how it looks, one step at a time.",
                    help: "Opens the steps of a first start again, in a window of their own, with what is set now shown as chosen. Nothing is changed that you don't change there, and chats that run go on.",
                    keywords: ["onboarding", "welcome", "tutorial", "introduction", "tour", "first start", "set up"]),
        SettingText(id: "interface", pane: .general, section: "Startup", title: "Start With",
                    detail: "What opens when \(appName) starts. Both share your projects.",
                    help: "What opens when the app starts: this window, or the same list as a menu in the Terminal app. The two share recent projects, pins and model choices. Press comma in the Terminal menu to switch back.",
                    keywords: ["launcher", "Terminal menu", "project window", "launch", "login"]),
        SettingText(id: "menu-bar", pane: .general, section: "Menu Bar", title: "Show in Menu Bar",
                    detail: "Shows chats at work. Closing the window then keeps them running.",
                    help: "Keeps \(appName) in the menu bar, where it shows whether a chat is working and how many wait for you. Closing the window then leaves the chats running, and Quit ends them.",
                    keywords: ["Dock", "status item", "background", "close window", "quit"]),
        ShortcutRow.text,

        SettingText(id: Store.engine, pane: .engine, section: "Engine", title: "Default Engine",
                    detail: "What runs the models of a new project. A project can choose its own.",
                    help: "oMLX, Ollama, or a server at an address of your choice. A project runs on this engine until you choose another on its page. The Terminal menu uses the same choice.",
                    keywords: ["oMLX", "Ollama", "Splash", "llama-server", "LM Studio", "server", "backend", "inference", "provider"]),
        SettingText(id: Store.turns, pane: .engine, section: "Engine", title: "Chats Take Turns",
                    detail: "Chats on this engine answer one after another: two at once are slower.",
                    help: "Two chats at once are slower, each of them, and need more memory. So while one chat's model works, a message in another chat on the same engine waits over its field and goes by itself when it is its turn. Send Anyway sends it at once. A chat that asks you something holds nobody. llama-server says how many it answers at once, and that many go. Switch it off if your engine serves several at once well. The choice is the engine's named above.",
                    keywords: ["wait", "queue", "parallel", "one at a time", "concurrent", "GPU", "memory", "slow", "Send Anyway"]),
        SettingText(id: EndpointSettings.file, pane: .engine, section: "Custom Endpoint", title: "Address",
                    detail: "A server with OpenAI's model list, such as llama-server or LM Studio.",
                    help: "The address of a server that lists its models at /v1/models: llama-server, LM Studio, mlx-lm, vLLM, Jan, LocalAI and the like. \(appName) asks it which ways of asking it answers, and offers the harnesses those serve. One on another computer is used only once you agree that chats then leave this Mac.",
                    keywords: ["URL", "llama.cpp", "llama-server", "LM Studio", "mlx-lm", "vLLM", "Jan", "LocalAI", "OpenAI", "remote", "host", "port"]),
        SettingText(id: "endpoint-key", pane: .engine, section: "Custom Endpoint", title: "API Key",
                    detail: "Optional. Kept in the Keychain, for this address alone.",
                    help: "Sent to the endpoint with each request, and to the harnesses of chats in this window. Claude Code, Pi, Oh My Pi and Mistral Vibe ask \(appName) for it as they start; Codex, OpenCode, Qwen Code and Goose get it in their environment, where any program of your account can read it. Copilot CLI, which takes a key only from its own file, is not offered on an endpoint with a key. It is kept in the Keychain under the endpoint's address, never in the settings folder, and a new address starts without one.",
                    keywords: ["token", "secret", "Keychain", "bearer", "password"]),

        SettingText(id: "chats", pane: .chats, section: "Chats", title: "Open Chats In",
                    detail: "Where every chat runs: in this window, or in the Terminal app.",
                    help: "This Window runs the chat beside the project list. Terminal App hands the chat to Apple's Terminal and quits.",
                    keywords: ["Terminal.app", "built-in terminal", "window"]),
        SettingText(id: "new-chats", pane: .chats, section: "Chats", title: "Open New Chats In",
                    detail: "Where a new chat here begins: in the Chat view or its terminal.",
                    help: "Chat View begins a new chat as a conversation, with the harness's hooks, the browser and Network as in its terminal. Every harness but OpenClaw has a Chat view; OpenClaw begins in its terminal. Hold ⌥ as you start a chat to begin it in the other place. Chat | Terminal in the toolbar moves it later. Continue and Resume open a chat in its terminal, unless the conversation was in the Chat view: then they open it there.",
                    keywords: ["Chat View", "conversation", "terminal", "default", "option", "new chat"]),
        ClaudeKeeping.row,
    ]
    private static let between: [SettingText] = [
        SettingText(id: "restore-chats", pane: .general, section: "Startup", title: "Reopen Chats After Quitting",
                    detail: "Lists open chats again at the next start. None runs by itself.",
                    help: "Chats that are open when \(appName) quits are listed again at its next start. Nothing runs until you continue one, and where the harness keeps records, the same conversation goes on.",
                    keywords: ["restore", "resume", "relaunch", "session"]),
        SettingText(id: "stuck-chats", pane: .chats, section: "Waiting Chats", title: "Notice Stuck Chats",
                    detail: "Says when a chat repeats a failing step or one reply takes minutes.",
                    help: "Says when a chat repeats a failing step, edits the same file in vain or writes one reply for minutes. A bar over the chat offers to interrupt it, and a chat you aren't looking at is marked and notified as a waiting one is. Only fingerprints of tool calls are compared, never what they say.",
                    keywords: ["stuck", "loop", "circles", "repeat", "failing", "retry", "interrupt", "fingerprint", "hang"]),
        SettingText(id: "notifications", pane: .chats, section: "Waiting Chats", title: "Notify When a Chat Is Waiting",
                    detail: "A notification when a chat you aren't looking at needs you.",
                    help: "Shows a notification when the harness asks for permission, has a question, has finished, has stopped with an error or may be stuck in a chat that you are not looking at, and when the engine of a running chat stops responding or the Mac's memory is critical while chats run. The mark in the sidebar and the number on the Dock icon show either way.",
                    keywords: ["alert", "banner", "bell", "badge", "Dock", "permission", "error", "stopped", "oMLX", "Ollama", "engine", "memory"]),
        UndoCopiesLine.words,
        SettingText(id: "search-inside-chats", pane: .chats, section: "Search", title: "Search Inside Chats",
                    detail: "Keeps an index of what was said, on this Mac only.",
                    help: "The sidebar's search then finds words in the chats of your projects too, in every harness but OpenClaw. The index is a second copy of what you and the models wrote, which only your account can read. What looks like a key is left out, and so are tools' output and thinking. A chat that goes from its harness's records goes from the index. Delete Index… removes all of it and switches this off.",
                    keywords: ["find", "index", "said", "words", "full text", "conversation", "delete", "remove", "privacy", "disk"]),
        SettingText(id: "network-watch", pane: .chats, section: "Network", title: "Watch Network Traffic",
                    detail: "Shows where each new chat's programs connect, and how much they send.",
                    help: "Each new chat in this window gets a proxy of its own on this Mac, which sees the host each of its programs connects to, which program it was, and the bytes each way. It never sees inside an encrypted connection. Connections that go around the proxy, such as those to the local model, are seen too. Chats that run keep what they started with.",
                    keywords: ["proxy", "traffic", "connections", "hosts", "telemetry", "privacy", "online", "offline", "bytes"]),
        SettingText(id: "network-history", pane: .chats, section: "Network", title: "Keep Network History",
                    detail: "Keeps hosts, bytes and times for 30 days. Never contents.",
                    help: "Keeps each watched chat's connections on this Mac: its project, harness, model and engine, and for each connection the host, address, port, programs, cause, bytes and times. Never what was sent or received, no headers and no paths. Connections are kept 30 days and day totals 12 months, in at most 50 MB. Clear… removes all of it; running chats go on being watched.",
                    keywords: ["history", "log", "record", "privacy", "disk", "network.sqlite", "clear", "delete", "remove", "wipe"]),
        SettingText(id: "network-quiet", pane: .chats, section: "Network", title: "Skip Statistics and Updates",
                    detail: "New chats ask their harness not to send statistics or seek updates.",
                    help: "The harness of a new chat is told, through its own switches, not to send usage statistics and not to look for updates, where it has such switches. No file of the harness's is changed. Each chat's Network page switches it, from the next message on. It is for chats in this window: one that opens in the Terminal app starts without it.",
                    keywords: ["telemetry", "statistics", "updates", "analytics", "privacy", "quiet", "opt out"]),
        SettingText(id: "network-block", pane: .chats, section: "Network", title: "Block Internet in New Chats",
                    detail: "What new chats run reaches only this Mac and the local model.",
                    help: "New chats start with Block Internet: the harness and the programs it starts reach only this Mac and the chat's local model, and every other connection of theirs is refused at once. Each chat's Network page switches it, from the next message on. Hermes Agent runs its tools in a gateway outside the chat. That is blocked too, and its chats don't start while one runs that isn't. OpenClaw can't be blocked, so none of its chats starts while this is on. Nor can a chat in the Terminal app: with Open Chats In set to Terminal App, no new chat starts either.",
                    keywords: ["offline", "block", "internet", "sandbox", "air gap", "privacy", "firewall"]),

        SettingText(id: "harness", pane: .harnesses, section: "New Projects", title: "Default Harness",
                    detail: "What a new project starts with. A project can choose its own.",
                    help: "What a project starts with until you choose a harness for it. A project's own choice is on its page.",
                    keywords: ["Claude Code", "Codex", "OpenCode", "tool", "agent"]),
        SettingText(id: "harness-updates", pane: .harnesses, section: "Updates", title: "Check for Harness Updates",
                    detail: "Once a day, asks npm if your harness has a newer version.",
                    help: "Once a day, asks the npm registry which version of your project's harness is the newest, and says so in the project when yours is older. Hermes Agent, Mistral Vibe and Goose are not on npm, so nothing is said of theirs. The request names the package and nothing else. Nothing is installed until you choose Update.",
                    keywords: ["npm", "registry", "version", "upgrade", "privacy"]),
        SettingText(id: "benchmark", pane: .harnesses, section: "Harness Benchmark", title: "Harness Benchmark",
                    detail: "Runs harnesses on coding tasks with one model, and compares them.",
                    help: "Runs each harness on the same coding tasks with the same model, one at a time, in a sandbox, and compares what each solved, its time, tokens and tool errors. Runs stay on this Mac. Each works in a copy of its task in ~/Library/Caches/\(appName)/Benchmark: how long those stay, and Delete Run Folders, are in the benchmark's window. Window › Harness Benchmark opens it too.",
                    keywords: ["benchmark", "compare", "test", "eval", "score", "speed", "tokens", "Claude Code", "OpenCode", "Pi",
                               "run folders", "cache", "disk", "space", "delete", "clean"]),

        SettingText(id: "status-bar", pane: .statusBar, section: "Status Bar", title: "Show Status Bar Under a Chat",
                    detail: "One line of facts under a running chat. ⌘/ shows or hides it.",
                    help: "One line under a running chat: what the chat runs on, how fast its engine works and how busy the Mac is. Right-click it to choose what it shows.",
                    keywords: ["facts", "line", "hide"]),
    ]

    /// How it looks: the pane Appearance.
    private static let looks: [SettingText] = [
        SettingText(id: "appearance", pane: .appearance, section: "Appearance", title: "Appearance",
                    detail: "Light or dark for the window and its chats.",
                    help: "System follows macOS. Light and Dark keep the window and every chat, in the Chat view or its terminal, in that appearance.",
                    keywords: ["dark mode", "light mode", "theme", "colour", "color", "terminal", "general"]),
        ReadingSettings.row,
        SettingText(id: "font-size", pane: .appearance, section: "Text", title: "Text Size",
                    detail: "Every chat's text. ⌘+ and ⌘− change it too.",
                    help: "The size of the text in every chat, in its terminal and in the Chat view. The terminal's goes from \(TerminalFont.sizes.lowerBound) to \(TerminalFont.sizes.upperBound) points. View › Bigger, Smaller and Default Text Size change it too.",
                    keywords: ["bigger", "smaller", "zoom", "points", "font size", "style", "terminal", "chats"]),
        SettingText(id: "font-family", pane: .appearance, section: "Text", title: "Terminal Font",
                    detail: "Fixed-width fonts only.",
                    help: "The font of the built-in terminal, for every chat. Only fonts whose letters are all one width are listed. The Chat view has the system's own.",
                    keywords: ["typeface", "monospaced", "fixed-width", "Menlo", "style"]),
    ] + AsterSettings.rows

    private static let after: [SettingText] = [
        SettingText(id: "browser", pane: .browser, section: "Browser", title: "Let Agents Use a Browser",
                    detail: "Gives each chat a browser beside it, for its agent.",
                    help: "Gives each chat in this window a browser beside the chat, in the Chat view or its terminal, which the agent opens, reads and uses through tools while you watch. Take Over hands it to you. Off, no new chat is told of it.",
                    keywords: ["web", "pages", "agent", "MCP"]),
        SettingText(id: "browser-scripts", pane: .browser, section: "Browser", title: "Allow Scripts in Pages",
                    detail: "Lets agents run JavaScript of their own, beyond clicking and typing.",
                    help: "Lets agents run JavaScript of their own in the pages they open. Without it they can still read pages, click and type.",
                    keywords: ["JavaScript", "JS", "eval"]),
        SettingText(id: "browser-unasked", pane: .browser, section: "Browser", title: BrowserSettings.unaskedTitle,
                    detail: "New chats don't ask before each browser step. Open chats still do.",
                    help: BrowserSettings.unaskedHelp, keywords: ["approve", "permission", "prompt", "ask"]),
        SettingText(id: "browser-dev-servers", pane: .browser, section: "Browser", title: BrowserSettings.devServersTitle,
                    detail: "Local pages a chat's program opens go beside it, not to your browser.",
                    help: BrowserSettings.devServersHelp, keywords: ["localhost", "Vite", "BROWSER", "preview"]),
        SettingText(id: "browser-ask-take-over", pane: .browser, section: "Browser", title: BrowserSettings.askBeforeTakeOverTitle,
                    detail: "While the agent works, a click or key in its page asks first.",
                    help: BrowserSettings.askBeforeTakeOverHelp, keywords: ["Take Over", "pause", "click", "interrupt", "Hand Back"]),
        SettingText(id: "browser-hermes", pane: .browser, section: "Browser", title: BrowserSettings.hermesTitle,
                    detail: BrowserSettings.hermesDetail,
                    help: BrowserSettings.hermesHelp, keywords: ["Hermes", "skill", "shellstar-browser", "~/.hermes", "profile"]),
        SettingText(id: "browser-any-site", pane: .browser, section: "Sites", title: BrowserSettings.anySiteTitle,
                    detail: "Agents open sites beyond this Mac without asking you first.",
                    help: BrowserSettings.anySiteHelp,
                    keywords: ["sites", "allow", "ask", "any site", "Always Allow", "permission", "prompt", "question", "web", "domains"]),
        SettingText(id: "allowed-sites", pane: .browser, section: "Sites", title: "Allowed Sites",
                    detail: "Sites you allowed always, in any project.",
                    help: "Agents open these sites without asking. Forget Allowed Sites… makes them ask again.",
                    keywords: ["Always Allow", "always for", "forget", "permission", "domains"]),
        SettingText(id: "website-data", pane: .browser, section: "Sites", title: "Website Data",
                    detail: "The cookies, storage and cache each project's browser keeps.",
                    help: WebsiteDataControl.help,
                    keywords: ["cookies", "cache", "clear cache", "local storage", "session storage", "IndexedDB", "service worker", "sign out",
                               "privacy", "remove", "delete", "clear", "wipe", "Safari", "Manage Website Data", "Clear Website Data", "disk", "space"]),

        SettingText(id: Store.appUpdates, pane: .about, section: "Software Update", title: "Check for Updates Automatically",
                    detail: "Once a day, asks GitHub if a newer \(appName) is out.",
                    help: "Once a day, asks GitHub whether a newer version of \(appName) has been released, and offers it in a window when one has. The request names the repository and \(appName)'s version, and nothing else. Nothing is installed until you choose Install and Relaunch.",
                    keywords: ["update", "upgrade", "version", "new", "GitHub", "release", "privacy"]),
        SettingText(id: Store.updateChannel, pane: .about, section: "Software Update", title: "Update Channel",
                    detail: "Stable gets final versions. Beta gets betas too.",
                    help: "Stable gets only final versions of \(appName). Beta gets alphas, betas and release candidates as well, before they are final, and the final versions too. A copy that is itself a beta gets beta versions whatever this says. A change counts from the next check, and Check Now uses it at once.",
                    keywords: ["update", "beta", "prerelease", "release candidate", "alpha", "stable", "channel", "version"]),
        SettingText(id: "check-updates", pane: .about, section: "Software Update", title: "Latest Version",
                    detail: "Asks GitHub now whether a newer \(appName) is out.",
                    help: "Asks GitHub now, whether or not the daily check is on. When a newer version is out, a window shows what is new in it and offers to install it. \(appName) › Check for Updates… does the same.",
                    keywords: ["update", "upgrade", "version", "new", "GitHub", "release", "Check Now", "Check for Updates"]),

        SettingText(id: "settings-folder", pane: .about, section: "Settings", title: "Settings Folder",
                    detail: "The Terminal menu reads it too.",
                    help: "Where \(appName) keeps these choices and your projects, pins and models. SHELLSTAR_CONFIG_DIR names another folder.",
                    keywords: ["config", "files", "SHELLSTAR_CONFIG_DIR", "Finder", "path"]),
        SettingText(id: "reset", pane: .about, section: "Settings", title: "Reset to Defaults",
                    detail: "Every choice here back as it was at first. Projects and sites stay.",
                    help: "The choices in \(resetPanes) go back to how they were at first, and so does Update Channel. The index of Search Inside Chats is deleted. The theme chosen for Your Own is as Colour again, and its file as it was is kept in the folder \(ThemeFolder.aside). Projects, pins, recent chats, models, each project's engine, harness and launch options, the custom endpoint, allowed sites and open chats stay.",
                    keywords: ["defaults", "restore", "factory"]),
    ]

    /// The row of one of the status bar's facts, in the words of the bar's own menu. The menu puts the Mac's memory
    /// under This Mac; in one list beside Model Memory it says whose it is.
    private static func itemRow(_ kind: StatusItem.Kind) -> SettingText {
        SettingText(id: itemID(kind), pane: .statusBar, section: "Items", title: kind == .memory ? "Mac Memory" : kind.title,
                    detail: itemDetail(kind), help: kind.help, keywords: itemKeywords(kind))
    }
    static func itemID(_ kind: StatusItem.Kind) -> String { "status-item-" + kind.rawValue }
    /// The fact a row of the status bar's items is for. Nil for every other row.
    static func item(_ id: String) -> StatusItem.Kind? {
        guard id.hasPrefix("status-item-") else { return nil }
        return StatusItem.Kind(rawValue: String(id.dropFirst("status-item-".count)))
    }
    private static func itemDetail(_ kind: StatusItem.Kind) -> String {
        switch kind {
        case .model: "The model that gave the newest reply."
        case .effort: "The effort of the newest reply, in a terminal. The field names it."
        case .context: "Tokens the conversation takes, of the model's context window."
        case .speed: "Tokens generated a second, live while the model writes."
        case .prefill: "Prompt tokens read a second, live while the engine reads them."
        case .modelMemory: "The memory the model takes, or its whole server on this Mac."
        case .cpu: "How busy this Mac's processors are."
        case .gpu: "How busy this Mac's graphics processor is."
        case .memory: "This Mac's memory in use, of all it has."
        }
    }
    private static func itemKeywords(_ kind: StatusItem.Kind) -> [String] {
        switch kind {
        case .model: ["name", "/model"]
        case .effort: ["reasoning", "thinking", "/effort"]
        case .context: ["tokens", "context window"]
        case .speed: ["tok/s", "tokens per second", "generation"]
        case .prefill: ["prefill", "prompt", "tok/s", "prompt processing"]
        case .modelMemory: ["RAM", "loaded"]
        case .cpu: ["processor", "load"]
        case .gpu: ["graphics", "load"]
        case .memory: ["MEM", "RAM", "pressure", "swap"]
        }
    }

    static func sections(in pane: SettingsPane) -> [SettingsSection] { sections.filter { $0.pane == pane } }
    static func rows(in pane: SettingsPane) -> [SettingText] { rows.filter { $0.pane == pane } }
    /// The row with this name. Every name the app uses is in the table.
    static func row(_ id: String) -> SettingText {
        guard let row = rows.first(where: { $0.id == id }) else { preconditionFailure("No setting named \(id)") }
        return row
    }

    /// The rows a search finds, by pane, in the order of the sidebar and of each pane. Empty for an empty search.
    static func search(_ query: String) -> [(pane: SettingsPane, rows: [SettingText])] {
        let found = rows.filter { $0.matches(query) }
        return SettingsPane.allCases.compactMap { pane in
            let mine = found.filter { $0.pane == pane }
            return mine.isEmpty ? nil : (pane, mine)
        }
    }

    /// The "Settings › …" in a text that do not name a pane, or a row of the pane they name. What follows a row,
    /// such as "› Terminal", is the value chosen there. System Settings and Terminal's own settings are not these.
    static func unknownMentions(in text: String) -> [String] {
        let marker = "Settings › "
        var wrong: [String] = [], rest = text[...]
        while let found = rest.range(of: marker) {
            let before = rest[..<found.lowerBound], after = rest[found.upperBound...]
            rest = after
            if before.hasSuffix("System ") || before.hasSuffix("Terminal › ") { continue }
            guard let pane = SettingsPane.allCases.filter({ names(after, $0.title) }).max(by: { $0.title.count < $1.title.count }) else {
                wrong.append(marker + after.prefix(40))
                continue
            }
            let tail = after.dropFirst(pane.title.count)
            guard tail.hasPrefix(" › ") else { continue }
            let row = tail.dropFirst(3)
            if !rows(in: pane).contains(where: { names(row, $0.title) }) { wrong.append(marker + after.prefix(60)) }
        }
        return wrong
    }
    /// Whether a text starts with a name as a whole: "General" is not the start of "Generally", and "Terminal" is
    /// not the start of "Terminal Font", where a capital after the space carries the name on.
    private static func names(_ text: Substring, _ title: String) -> Bool {
        guard text.hasPrefix(title) else { return false }
        let next = text.dropFirst(title.count)
        guard let first = next.first else { return true }
        return !first.isLetter && !first.isNumber && !(first == " " && next.dropFirst().first?.isUppercase == true)
    }
}
