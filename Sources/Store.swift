import Foundation

let env = ProcessInfo.processInfo.environment
/// The shared file manager is safe to use from any thread, but its type is not Sendable, so it is not stored.
var fm: FileManager { .default }
let home = env["HOME"] ?? NSHomeDirectory()
let homeURL = URL(fileURLWithPath: home, isDirectory: true)
/// Info.plist is the one place the version is written. Test binaries run outside a bundle.
let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
let appName = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "Shellstar"

func printable(_ text: String) -> Bool {
    !text.isEmpty && text.rangeOfCharacter(from: .controlCharacters) == nil
}
/// A title as `TerminalText.plain` leaves one: printable but for the joiners that emoji and some scripts need in
/// ordinary words (U+200C, U+200D), so a title with 👩‍💻 or in Persian is a title. Only titles: a folder, a branch, a
/// model or a host keeps the stricter `printable`.
func printableTitle(_ text: String) -> Bool {
    !text.isEmpty && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) && !joiners.contains($0.value) }
}
private let joiners: Set<UInt32> = [0x200C, 0x200D]
func folder(_ path: String) -> Bool {
    var dir: ObjCBool = false
    return fm.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
}
func shortened(_ path: String) -> String {
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}
/// The folder a dropped or opened item stands for: the folder itself, the one around a file,
/// or the target of a Finder alias. A package such as an app counts as a file, as it does in Finder.
func projectFolder(_ item: URL) -> String? { itemFolder(item).flatMap { printable($0) ? $0 : nil } }
/// The same without the check of the name, so that a refusal can say whether the folder is gone
/// or only has a name the shared lists cannot hold.
func itemFolder(_ item: URL) -> String? {
    guard item.isFileURL, var url = (item as NSURL).filePathURL else { return nil }
    // A symlink already works as a path and keeps the name its owner gave it. Only an alias file needs resolving.
    if let kind = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey]),
       kind.isAliasFile == true, kind.isSymbolicLink != true {
        guard let target = try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]) else { return nil }
        url = target
    }
    guard fm.fileExists(atPath: url.path) else { return nil }
    let package = (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
    let path = folder(url.path) && !package ? url.path : url.deletingLastPathComponent().path
    return folder(path) ? path : nil
}

enum LauncherError: String, LocalizedError {
    case invalid = "Invalid folder or model name."
    case locked = "Launcher settings are in use. Try again in a moment."
    case missing = "This folder is unavailable. Check your drive."
    case unlistable = "This folder's name has a tab, line break or other invisible character. Rename it to use it here."
    case terminal = "Could not open the Terminal app."
    case script = "Launcher script is missing. Rebuild the app."
    var errorDescription: String? { rawValue }
}

struct Project: Identifiable, Equatable {
    let path: String
    var time: Int = 0
    var pinned = false
    var id: String { path }
    var name: String { path == home ? "~" : URL(fileURLWithPath: path).lastPathComponent }
}

/// What is kept of a chat that was open in the window, so that the next start can offer it again:
/// where it ran, with what, and which conversation it was when its harness says.
struct KeptChat: Codable, Equatable, Sendable {
    var folder: String
    var harness: String
    var model: String
    /// The conversation, by its harness's own name for it. Nil when that is not known.
    var session: String?
    /// The engine of a chat in the Chat view that runs on another one than its project ("ollama"). Nil: the project's.
    var engine: String? = nil
    /// Where the chat showed its conversation. Nil is its terminal, as for a chat kept before there was a Chat view.
    var surface: ChatSurface? = nil
    /// What its composer in the Chat view held: the words not sent yet and the queued messages.
    var composer: KeptComposer? = nil
    /// What the chat was called, by its harness or by its first message.
    var title: String? = nil
    /// The mode it was in in the Chat view, by the harness's id for it ("auto-edit", "acceptEdits").
    var mode: String? = nil
    /// Ultracode, where the person turned it on or off in this chat (`ChatEngine.ultracode`). No record of the harness's has it.
    var ultracode: Bool? = nil
    /// What its column showed that the harness's records may not keep: a reply stopped part way, an error.
    var turns: [KeptTurn]? = nil
    /// Block Internet and Quiet, where the chat has them of its own (`OwnSwitches`). Nil: as Settings says for new chats.
    var blocked: Bool? = nil
    var quiet: Bool? = nil
    /// Keep to This Folder, switched on for this chat alone. Nil: as its project says.
    var kept: Bool? = nil
    /// The sites blocked for it, and the local network when that is off for it (see `NetRules`).
    var sites: [String]? = nil
    var lan: Bool? = nil
    /// An older version left it, and whether Block Internet was on in it is not known: the person has not answered yet.
    var older: Bool? = nil

    /// A name that can be handed to a harness on its command line: letters, digits, hyphens and underscores.
    static func named(_ session: String) -> Bool {
        !session.isEmpty && session.count <= 100 && session.first != "-" && session.unicodeScalars.allSatisfy {
            ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" || $0 == "_"
        }
    }
    /// Whether everything in it is something the launcher could have written.
    var sound: Bool {
        folder.hasPrefix("/") && printable(folder) && Harness.valid(harness)
            && (model.isEmpty || printable(model) && !model.hasPrefix("-")) && model.count <= 300
            && (session.map(KeptChat.named) ?? true)
            // One whose harness had not begun its conversation yet is kept for the message that waited for it.
            && (surface != .chat || ChatSurface.offered(harness) && (session != nil || composer?.queued.isEmpty == false))
            && (composer?.sound ?? true)
            && (title.map { printableTitle($0) && $0.count <= 300 } ?? true)
            && (mode.map { printable($0) && $0.count <= 200 && !$0.hasPrefix("-") } ?? true)
            && (turns.map { $0.count <= KeptTurn.most && $0.allSatisfy(\.sound) } ?? true)
    }
    /// The chat with what is wrong in its name and composer left out rather than the chat: a title the app could not
    /// have written loses the chat its conversation, its draft and its mode otherwise (code review 2).
    var mended: KeptChat {
        var chat = self
        if let title, !(printableTitle(title) && title.count <= 300) {
            let plain = TerminalText.plain(title, limit: 300)
            chat.title = plain.isEmpty ? nil : plain
        }
        if chat.composer?.sound == false { chat.composer = ChatLineNote.lacks("whole") ? nil : chat.composer?.mended }
        if chat.engine.flatMap(EngineKind.init(rawValue:)) == nil { chat.engine = nil }
        if let turns = chat.turns, !(turns.count <= KeptTurn.most && turns.allSatisfy(\.sound)) { chat.turns = Array(turns.filter(\.sound).suffix(KeptTurn.most)) }
        return chat
    }
}

/// A conversation the app began or went on with in the Chat view. Two harnesses' own lists leave them out: Claude Code's
/// lists only the chats begun in its terminal, not one its program had on pipes (`-p`), and Codex's only the threads of
/// its terminal (`source = 'cli'`), not those of its app-server. The others' lists have them, Qwen Code's and Oh My Pi's
/// too (QA round 5), and an entry for one of those is the listed chat, not a second row (see `PickerState.merged`). So the
/// app keeps its own record of them, for the project page's list and for Continue. Only what a list shows is kept: no
/// words of the conversation but its title.
struct ViewChat: Codable, Equatable, Sendable {
    var folder: String
    var harness: String
    /// The conversation, by its harness's own name for it.
    var session: String
    var title: String
    /// When it was last at work here.
    var time: Date
    /// The model it last ran on here, which it goes on with. Nil in a record from before it was kept.
    var model: String? = nil
    /// What the system prompt and the tools take of its context with that model, once a request near its beginning was counted
    /// here (`ContextBase`): gone on with later, the chat has no count of its beginning any more.
    var system: Int? = nil

    /// Whether everything in it is something the app could have written.
    var sound: Bool {
        folder.hasPrefix("/") && printable(folder) && ChatSurface.offered(harness) && KeptChat.named(session)
            && printableTitle(title) && title.count <= 300
            && (model.map { $0.isEmpty || printable($0) && !$0.hasPrefix("-") && $0.count <= 300 } ?? true)
    }
    /// The same conversation.
    func same(_ other: ViewChat) -> Bool { harness == other.harness && session == other.session }
}

/// One entry of the record as it is read: nil when it is not one the app could have written. A title it could not
/// have written is cleaned, not the entry dropped.
private struct ViewChatEntry: Decodable {
    var chat: ViewChat?
    init(from decoder: any Decoder) throws {
        chat = try? ViewChat(from: decoder)
        if let title = chat?.title, !printableTitle(title) || title.count > 300 {
            let plain = TerminalText.plain(title, limit: 300)
            chat?.title = plain.isEmpty ? "Untitled chat" : plain
        }
        if let model = chat?.model, !model.isEmpty, !printable(model) || model.hasPrefix("-") || model.count > 300 { chat?.model = nil }
    }
}

/// Block Internet and Quiet as a chat has them of its own: with one it ran with, or that the person switched for it. Nil
/// for one that nothing was said of, which starts as Settings says for new chats. And Keep to This Folder, where the person
/// switched it on for this chat alone: only that is kept, as a chat it was switched off for goes back to what its project
/// says, the stricter way.
struct OwnSwitches: Codable, Equatable, Sendable {
    var blocked: Bool? = nil
    var quiet: Bool? = nil
    var kept: Bool? = nil
    var sites: [String]? = nil
    var lan: Bool? = nil
    /// Of the chat's list, the sites that are on, and those that stand as its project has them (see `ChatSites`). Anybody
    /// can write in this record, so none of them opens anything.
    var on: [String]? = nil
    var given: [String]? = nil
    var isEmpty: Bool { blocked == nil && quiet == nil && kept == nil && sites == nil && lan == nil && on == nil }
    /// With what is not said taken from `other`.
    func filled(_ other: NetSwitches) -> NetSwitches {
        var made = NetSwitches(rules: rules).closed(with: other)
        (made.blocked, made.quiet) = (blocked ?? other.blocked, quiet ?? other.quiet)
        // A yes is here only where it is known to be the person's (`PickerState.held`).
        if lan == true, made.blocked, other.rules.lan != false { made.rules.lan = true }
        return made
    }
}

/// The app's record of one conversation's own switches, by which it has them again wherever it is opened: from its row, from
/// the project's list, in its terminal or in the Chat view. In `chat-switches.json`.
struct ChatSwitches: Codable, Equatable, Sendable {
    var harness: String
    /// The conversation, by its harness's own name for it.
    var session: String
    var folder: String
    /// Empty for one that ran with this version and has none of its own: it is known, and nobody is asked about it
    /// (`Store.chatSwitchesSince`).
    var own: OwnSwitches
    var time: Date

    var sound: Bool { Harness.valid(harness) && KeptChat.named(session) && folder.hasPrefix("/") && printable(folder) }
    static func key(_ harness: String, _ session: String) -> String { harness + "\u{0}" + session }
    var key: String { Self.key(harness, session) }
}

/// Whether a harness still has a conversation that the record has, as its records say it.
enum ViewChatPresence: Sendable, Equatable {
    case there
    /// Its records say it is not there: its file is not in the folder that holds the others, or a database that was read
    /// has no row of it. Only where that folder is known, is there and was looked into: what is forgotten for this word is
    /// lost for good.
    case gone
    /// It could not be told: the harness's folder or database is not where the app looks, or it could not be read.
    case unknown

    static func of(_ record: ViewChat) -> ViewChatPresence {
        of(record, places: Places())
    }
    /// Where each harness keeps its conversations. The checks give folders of their own.
    struct Places: Sendable {
        var claude = Sessions.root
        var codex = CodexStore.root
        /// Nil: where Pi keeps them now, its one folder for all of them too (`PiStore.single`).
        var pi: URL? = nil
        var acp = AcpHistory.Places()
    }
    static func of(_ record: ViewChat, places: Places) -> ViewChatPresence {
        let session = record.session
        /// `own`: the places in it where the record would be. `named`: they have their names from the project's folder.
        func file(_ there: Bool, root: URL, own: [URL] = [], named: Bool = false) -> ViewChatPresence {
            if there { return .there }
            guard fm.fileExists(atPath: root.path), !([root] + own).contains(where: Histories.shut), !named || Histories.leads(record.folder) else { return .unknown }
            return .gone
        }
        func row(_ database: URL, _ tables: String...) -> ViewChatPresence {
            let found: Bool? = Usage.consult(database) { database in
                let there = tables.filter { Histories.columns(of: $0, in: database).contains("id") }
                    .map { Histories.rows(database, "SELECT 1 FROM \($0) WHERE id = ?1", [session]) { _ in true }.map { !$0.isEmpty } }
                if there.contains(true) { return true }
                return there.isEmpty || there.contains(nil) ? nil : false
            }
            return found.map { $0 ? .there : .gone } ?? .unknown
        }
        switch record.harness {
        case "claude":
            return file(LiveSession.transcript(LiveSession.Entry(id: session, folder: record.folder), in: places.claude) != nil, root: places.claude,
                        own: Sessions.folders(for: record.folder, in: places.claude), named: true)
        case "codex":
            return file(CodexStore.rollout(of: session, in: places.codex) != nil, root: places.codex.appendingPathComponent("sessions"))
        case "pi":
            return file(PiStore.pi.file(of: session, folder: record.folder, in: places.pi) != nil, root: places.pi ?? PiStore.pi.single ?? PiStore.pi.root,
                        own: PiStore.pi.places(record.folder, in: places.pi, home: home).map(\.url), named: true)
        case "omp":
            // One of a kept chat is where the fence keeps them (`Fence.chats`).
            if Fence.began(session, harness: "omp", in: record.folder) == true { return .there }
            return file(PiStore.omp.file(of: session, folder: record.folder, in: places.acp.omp) != nil, root: places.acp.omp,
                        own: PiStore.omp.places(record.folder, in: places.acp.omp, home: home).map(\.url), named: true)
        case "copilot":
            return file(fm.fileExists(atPath: places.acp.copilot.appendingPathComponent(session).path), root: places.acp.copilot)
        case "vibe":
            // A folder without its CURRENT file was never saved (see `VibeStore`).
            let unified = places.acp.vibe.appendingPathComponent("unified")
            return file(fm.fileExists(atPath: unified.appendingPathComponent(session).appendingPathComponent("CURRENT").path), root: unified)
        case "qwen":
            let projects = places.acp.qwen.appendingPathComponent("projects")
            let name = session + ".jsonl"
            let folders = (try? fm.contentsOfDirectory(atPath: projects.path)) ?? []
            return file(folders.contains { fm.fileExists(atPath: projects.appendingPathComponent("\($0)/chats/\(name)").path) }, root: projects,
                        own: folders.map { projects.appendingPathComponent($0 + "/chats") })
        case "opencode":
            // A kept chat's is in a database that is found by the project's folder.
            if Fence.began(session, harness: "opencode", in: record.folder) == true { return .there }
            let found = row(places.acp.opencode, "session_v2", "session")
            return found == .gone && !Histories.leads(record.folder) ? .unknown : found
        case "hermes": return row(places.acp.hermes, "sessions")
        case "goose": return row(places.acp.goose, "sessions")
        default: return .unknown
        }
    }
}

/// One entry of the kept list as it is read: nil when it is not a chat the launcher could have written, so that the
/// others are read all the same.
private struct KeptChatEntry: Decodable {
    var chat: KeptChat?
    init(from decoder: any Decoder) throws { chat = try? KeptChat(from: decoder) }
}

/// Keep v2's plain-text history. New data never goes into a project or oMLX.
struct Store {
    /// oMLX's models per folder. The file keeps the name and the form it had before there were other engines,
    /// so that nothing of an earlier version's choices moves, and an earlier version still reads them.
    static let models = "project-models.json"
    /// The models per folder of each engine. Each engine has its own file beside oMLX's: a model of one
    /// means nothing to another, and switching engines and back keeps every choice.
    static func models(_ engine: EngineKind) -> String {
        engine == .omlx ? models : "project-models-\(engine.rawValue).json"
    }
    /// The engine a project uses until one is chosen for it. No file is oMLX.
    static let engine = "engine"
    /// The engine per folder, for projects that have one of their own, kept as the harnesses are.
    static let engines = "project-engines.json"
    /// The harness per folder, kept the same way as the models.
    static let harnesses = "project-harnesses.json"
    /// What the registry last said of each harness: its newest version and the time of the answer.
    static let versions = "harness-versions.json"
    /// The extra words a folder starts a harness with, kept the same way as the models. There is one
    /// entry per harness and folder: an option of one harness means nothing to another.
    static let options = "project-options.json"
    /// The chats that were open in the window when it was last looked at. See `KeptChat`.
    static let chats = "open-chats.json"
    /// A list of them that could not be read, put aside rather than written over: the newest such list.
    static let chatsUnread = "open-chats-unread.json"
    /// No more of them than this are kept or offered again.
    static let mostChats = 24
    /// The most bytes the list is written in. What the composers held goes first, the largest first, to stay within it.
    static let chatsWritten = 4 << 20
    /// The most bytes of a list that are read, well above what is written: a list written is always read back.
    static let chatsRead = 32 << 20
    /// The Chat view's conversations, newest first. See `ViewChat`.
    static let viewChats = "chat-view-chats.json"
    /// What is being written on the projects' pages. See `KeptDraft`.
    static let drafts = "project-drafts.json"
    /// A record that could not be read, put aside rather than written over.
    static let viewChatsUnread = "chat-view-chats-unread.json"
    /// No more of them than this are kept, the newest: a few hundred bytes each.
    static let mostViewChats = 400
    /// The most bytes of the record that are read, well above what the most of them take.
    static let viewChatsRead = 4 << 20
    /// The conversations' own Block Internet and Quiet, newest first. See `ChatSwitches`.
    static let chatSwitches = "chat-switches.json"
    /// What chats left running in the background, by number and start, for the app's next run (see `ProcessKin`).
    static let leftRunning = "left-running.json"
    /// A record that could not be read, put aside. While it is there, a conversation the record does not have starts with
    /// Block Internet: it may have been one that was to be kept off the internet.
    static let chatSwitchesUnread = "chat-switches-unread.json"
    /// When this version first ran over the chats of an older one that kept no switches, for a person who had used Block
    /// Internet: in seconds since 1970. A conversation last at work before then, which the record does not have, may have
    /// been one to keep off the internet, and the person is asked once (`PickerState.olderChat`).
    static let chatSwitchesSince = "chat-switches-since"
    /// No more of them than this are kept, the newest: a hundred bytes and some each.
    static let mostChatSwitches = 5_000
    /// Which facts the status bar shows, and in what order. See `statusItems`.
    static let statusItems = "status-bar-items"
    /// Whether GitHub is asked once a day for a newer Shellstar: `on` or `off`, as the other switches are.
    static let appUpdates = "app-updates"
    /// Which releases the app's own updates take: `stable` or `beta`. No file is Stable.
    static let updateChannel = "update-channel"
    /// What the app's own update check keeps between starts: when GitHub last answered, and the version
    /// the person chose to skip. A record of what happened, not a choice, so the window does not watch it.
    static let appUpdate = "app-update.json"
    /// How long the Harness Benchmark keeps its run folders. See `benchmarkKeeping`.
    static let benchmarkKeep = "benchmark-keep"
    /// Said once when the models file cannot be read: by the window, and by `--snapshot` for the Terminal menu.
    static let unreadable = "Could not read the saved models. Choose a model again. The old file will be kept."
    let dir: URL
    /// How long a change waits for the lock that the Terminal menu's helper also takes.
    let patience: Duration
    init(_ url: URL? = nil, patience: Duration = .seconds(2)) {
        // An empty SHELLSTAR_CONFIG_DIR means the usual folder, as it does to the Terminal menu and the browser's helper.
        dir = url ?? env["SHELLSTAR_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? homeURL.appendingPathComponent(".config/shellstar")
        self.patience = patience
    }
    func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
    private func read(_ name: String) throws -> String {
        do { return try String(contentsOf: file(name), encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return "" }
    }
    private func write(_ value: String, _ name: String) throws {
        try Data(value.utf8).write(to: file(name), options: .atomic)
    }
    /// Blocks for up to `patience`, then gives up. Call it away from the main thread.
    func locked(_ changes: () throws -> Void) throws {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(file("state.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LauncherError.locked }
        defer { close(fd) }
        let deadline = ContinuousClock.now + patience
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard [EWOULDBLOCK, EINTR].contains(errno), ContinuousClock.now < deadline else { throw LauncherError.locked }
            usleep(20_000)
        }
        defer { flock(fd, LOCK_UN) }
        try changes()
    }
    /// Changes when this or another process rewrites one of the shared files.
    var signature: [Date?] {
        (["recent-folders", "pinned-folders", Store.harnesses, Store.options, "config", "interface", "chats", "notifications",
          "font-size", "font-family", "status-bar", Store.statusItems, "menu-bar", "harness", "harness-updates", "restore-chats", "stuck-chats", AsterSettings.shows, AsterSettings.agents, AsterSettings.moves, ReadingSettings.file, ReadingSettings.inks, ThemeFolder.chosen, Store.turns,
          Store.appUpdates, Store.updateChannel, Store.engine, Store.engines, EndpointSettings.file, Store.benchmarkKeep, Store.fence, ProjectChecks.file] + EngineKind.allCases.map(Store.models)).map {
            (try? fm.attributesOfItem(atPath: file($0).path))?[.modificationDate] as? Date
        } + themes.files().map { Date(timeIntervalSince1970: Double($0.mark.changed) + Double($0.mark.nanoseconds) / 1e9) }
    }
    // Read only literal values from the original config. Do not execute it in the GUI.
    var config: [String: String] {
        var result: [String: String] = [:]
        for line in ((try? read("config")) ?? "").split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, ["MODEL","TOOL","OMLX_CLI","EDITOR_APP"].contains(pair[0]) else { continue }
            var value = String(pair[1])
            // The Terminal menu runs this file as shell. A plain value may be quoted either way there,
            // and single quotes keep `$HOME` as it is written.
            let literal = value.hasPrefix("'") && value.hasSuffix("'")
            if literal || value.hasPrefix("\"") && value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
            result[String(pair[0])] = literal ? value : value.replacingOccurrences(of: "$HOME/", with: home + "/")
        }
        return result
    }
    /// The harness a project uses until one is chosen for it: the one chosen in the window, else `TOOL`
    /// from the config. A name oMLX could not take counts as none.
    var tool: String {
        let chosen = ((try? read("harness")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Harness.valid(chosen) ? chosen : config["TOOL"].flatMap { Harness.valid($0) ? $0 : nil } ?? Harness.standard
    }
    /// Whether nothing says which harness is meant: none is chosen for new projects, in the config or for one of them.
    var choosesNoHarness: Bool {
        !fm.fileExists(atPath: file("harness").path) && config["TOOL"] == nil && harnesses().isEmpty
    }
    func setTool(_ id: String) throws {
        guard Harness.valid(id) else { throw LauncherError.invalid }
        try locked { try write(id + "\n", "harness") }
    }
    /// Back to `TOOL` from the config, or Claude Code: the choice made in the window goes.
    func forgetTool() throws {
        try locked {
            if fm.fileExists(atPath: file("harness").path) { try fm.removeItem(at: file("harness")) }
        }
    }
    var terminal: Bool { (try? read("interface").trimmingCharacters(in: .whitespacesAndNewlines)) == "terminal" }
    func setTerminal(_ enabled: Bool) throws {
        try locked { try write(enabled ? "terminal\n" : "window\n", "interface") }
    }
    /// Where chats open. In the window, unless the file says otherwise.
    var chatPlace: ChatPlace {
        ChatPlace(rawValue: ((try? read("chats")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .window
    }
    func setChatPlace(_ place: ChatPlace) throws {
        try locked { try write(place.rawValue + "\n", "chats") }
    }
    /// Where a new chat of a harness with a Chat view begins: in the Chat view, unless the file says `terminal`.
    /// Without the file, `SHELLSTAR_NEW_CHATS` says it: the checks, most of which were written for chats in their
    /// terminals, begin them there.
    var newChats: ChatSurface {
        let word = ((try? read("new-chats")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatSurface(rawValue: word.isEmpty ? env["SHELLSTAR_NEW_CHATS"] ?? "" : word) ?? .chat
    }
    func setNewChats(_ surface: ChatSurface) throws {
        try locked { try write(surface.rawValue + "\n", "new-chats") }
    }
    /// Whether a chat that waits for an answer shows a macOS notification. It does, unless the file says off.
    var notifications: Bool {
        ((try? read("notifications")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setNotifications(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", "notifications") }
    }
    /// Whether chats say when they may be going in circles: Notice Stuck Chats. They do, unless the file says off.
    var noticesStuck: Bool {
        ((try? read("stuck-chats")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setNoticesStuck(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", "stuck-chats") }
    }
    /// Whether the person lets Claude Code go on deleting old chats: Don't Keep in the sheet of Keep Chats. No file is a question
    /// that hasn't been answered.
    var letsClaudeChatsGo: Bool { fm.fileExists(atPath: file("claude-chats-let-go").path) }
    func setLetsClaudeChatsGo(_ on: Bool) throws {
        guard on != letsClaudeChatsGo else { return }
        try locked { if on { try write("on\n", "claude-chats-let-go") } else { try fm.removeItem(at: file("claude-chats-let-go")) } }
    }
    /// Whether Aster stands over the composer in the Chat view, whether a small star stands there for each agent, and whether it
    /// moves. All of it is so, unless the file says off.
    var aster: Bool { aster(AsterSettings.shows) }
    var asterAgents: Bool { aster(AsterSettings.agents) }
    var asterMoves: Bool { aster(AsterSettings.moves) }
    private func aster(_ file: String) -> Bool {
        ((try? read(file)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setAster(_ on: Bool, _ file: String = AsterSettings.shows) throws {
        try locked { try write(on ? "on\n" : "off\n", file) }
    }
    /// How the model's words are set in the Chat view. Plain, unless the file names another style.
    var reading: ChatReading {
        ChatReading(rawValue: ((try? read(ReadingSettings.file)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .plain
    }
    func setReading(_ reading: ChatReading) throws {
        try locked { try write(reading.rawValue + "\n", ReadingSettings.file) }
    }
    /// The colours of Your Own: Colour's at first, and Plain's where the file can't be read.
    var readingInks: ChatInks {
        guard fm.fileExists(atPath: file(ReadingSettings.inks).path) else { return .standard }
        return ChatInks(text: (try? read(ReadingSettings.inks)) ?? "")
    }
    func setReadingInks(_ inks: ChatInks) throws {
        try locked { try write(inks.text, ReadingSettings.inks) }
    }
    /// The engines whose chats don't take turns, a name a line: Chats Take Turns, switched off for them.
    static let turns = "turns-off"
    var turnless: Set<EngineKind> {
        Set(((try? read(Store.turns)) ?? "").split(whereSeparator: \.isWhitespace).compactMap { EngineKind(rawValue: String($0)) })
    }
    func setTurnless(_ engines: Set<EngineKind>) throws {
        try locked { try write(EngineKind.allCases.filter(engines.contains).map { $0.rawValue + "\n" }.joined(), Store.turns) }
    }
    /// Whether copies of what each turn changed are kept, by which it can be undone: Keep Copies for Undo. They are,
    /// unless the file says off.
    var undoKept: Bool {
        ((try? read("undo-copies")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setUndoKept(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", "undo-copies") }
    }
    /// The size of the text in the built-in terminal, in points.
    var fontSize: Int {
        Int(((try? read("font-size")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            .map(TerminalFont.clamped) ?? TerminalFont.standard
    }
    func setFontSize(_ size: Int) throws {
        try locked { try write("\(TerminalFont.clamped(size))\n", "font-size") }
    }
    /// The family of the built-in terminal's font. Empty means the system's monospaced font.
    /// Whether the family is installed is for whoever draws with it to find out.
    var fontFamily: String {
        let name = ((try? read("font-family")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Store.familyName(name) ? name : TerminalFont.system
    }
    static func familyName(_ name: String) -> Bool { printable(name) && name.count <= 100 }
    func setFontFamily(_ family: String) throws {
        try locked { try write((Store.familyName(family) ? family : TerminalFont.system) + "\n", "font-family") }
    }
    /// Whether the line of facts under a chat's terminal shows. It does, unless the file says off.
    var statusBar: Bool {
        ((try? read("status-bar")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setStatusBar(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", "status-bar") }
    }
    /// What the status bar shows, in its order: one name a line, as `StatusItem.Kind` names them.
    /// Without the file, everything. A name the app does not know is passed over, so a file from a later
    /// version still reads. An empty file shows nothing.
    var statusItems: [StatusItem.Kind] {
        guard let text = try? String(contentsOf: file(Store.statusItems), encoding: .utf8) else { return StatusItem.Kind.standard }
        return StatusItem.Kind.read(text)
    }
    func setStatusItems(_ kinds: [StatusItem.Kind]) throws {
        try locked { try write(StatusItem.Kind.written(kinds), Store.statusItems) }
    }
    /// Whether the app has an item in the menu bar and stays there when its window is closed. It does,
    /// unless the file says off.
    var menuBar: Bool {
        ((try? read("menu-bar")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setMenuBar(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", "menu-bar") }
    }
    /// The shortcut for a new chat from any app. None without the file, or with one the app could not have written.
    var shortcut: QuickShortcut? { QuickShortcut(written: (try? read("shortcut")) ?? "") }
    func setShortcut(_ shortcut: QuickShortcut?) throws {
        // None stays no file: nothing is made for it.
        guard shortcut != nil || fm.fileExists(atPath: file("shortcut").path) else { return }
        try locked {
            if let shortcut { try write(shortcut.written + "\n", "shortcut") } else { try fm.removeItem(at: file("shortcut")) }
        }
    }
    /// Whether the chats that are open when the app quits are listed again at its next start. They are,
    /// unless the file says off.
    var restoresChats: Bool {
        ((try? read("restore-chats")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setRestoresChats(_ on: Bool) throws {
        try locked {
            try write(on ? "on\n" : "off\n", "restore-chats")
            // What was kept until now is not offered when this is turned on again some day.
            if !on { for name in [Store.chats, Store.drafts] { try? fm.removeItem(at: file(name)) } }
        }
    }
    /// The chats that were open, in the order of their rows. Each entry that the launcher could not have written is
    /// passed over, and what a composer held that it could not have written is left out of its chat. A file that cannot
    /// be read at all counts as no chats, and is put aside (`chatsUnread`), so that the next list does not take its place.
    func openChats() -> [KeptChat] {
        let url = file(Store.chats)
        guard fm.fileExists(atPath: url.path) else { return [] }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        guard size <= Store.chatsRead, let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([KeptChatEntry].self, from: data) else {
            try? locked {
                guard fm.fileExists(atPath: url.path) else { return }
                try? fm.removeItem(at: file(Store.chatsUnread))
                try fm.moveItem(at: url, to: file(Store.chatsUnread))
            }
            return []
        }
        let chats = list.compactMap { entry -> KeptChat? in
            guard let chat = entry.chat?.mended else { return nil }
            return chat.sound ? chat : nil
        }
        return Array(chats.prefix(Store.mostChats))
    }
    /// The name under which a record that can't be read is put aside: `away-unread.json`.
    static func unread(_ name: String) -> String { String(name.dropLast(5)) + "-unread.json" }
    /// Puts such a record there, so that the next one doesn't take its place: the newest of them.
    func putAside(_ name: String) {
        let url = file(name), aside = file(Store.unread(name))
        try? locked {
            guard fm.fileExists(atPath: url.path) else { return }
            try? fm.removeItem(at: aside)
            try fm.moveItem(at: url, to: aside)
        }
    }
    /// What was being written on the projects' pages when the app quit. An entry the app could not have written is passed over, and a
    /// file that can't be read at all is put aside.
    func drafts() -> [KeptDraft] {
        let url = file(Store.drafts)
        guard fm.fileExists(atPath: url.path) else { return [] }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Store.chatsRead,
              let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([KeptPart<KeptDraft>].self, from: data) else {
            putAside(Store.drafts)
            return []
        }
        return Array(list.compactMap { $0.part?.mended }.filter(\.sound).prefix(KeptDraft.most))
    }
    /// Writes the list, within `chatsWritten` bytes: the longest go first until it fits.
    func keep(drafts list: [KeptDraft]) throws {
        guard list.allSatisfy(\.sound) else { throw LauncherError.invalid }
        try locked {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var list = Array(list.prefix(KeptDraft.most)), data = try encoder.encode(list)
            while data.count > Store.chatsWritten, let longest = list.indices.max(by: { list[$0].composer.draft.text.utf8.count < list[$1].composer.draft.text.utf8.count }) {
                list.remove(at: longest)
                data = try encoder.encode(list)
            }
            guard !list.isEmpty else {
                if fm.fileExists(atPath: file(Store.drafts).path) { try fm.removeItem(at: file(Store.drafts)) }
                return
            }
            try data.write(to: file(Store.drafts), options: .atomic)
        }
    }
    /// The Chat view's conversations, newest first. Each entry the app could not have written is passed over; a file that
    /// cannot be read at all counts as none, and is put aside (`viewChatsUnread`) rather than written over.
    func viewChats() -> [ViewChat] {
        let url = file(Store.viewChats)
        guard fm.fileExists(atPath: url.path) else { return [] }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard size <= Store.viewChatsRead, let data = try? Data(contentsOf: url),
              let list = try? decoder.decode([ViewChatEntry].self, from: data) else {
            try? locked {
                guard fm.fileExists(atPath: url.path) else { return }
                try? fm.removeItem(at: file(Store.viewChatsUnread))
                try fm.moveItem(at: url, to: file(Store.viewChatsUnread))
            }
            return []
        }
        return Array(list.compactMap { $0.chat?.sound == true ? $0.chat : nil }.sorted { $0.time > $1.time }.prefix(Store.mostViewChats))
    }
    /// Writes the record: the newest `mostViewChats` of it.
    func record(viewChats: [ViewChat]) throws {
        guard viewChats.allSatisfy(\.sound) else { throw LauncherError.invalid }
        try locked {
            guard !viewChats.isEmpty else {
                if fm.fileExists(atPath: file(Store.viewChats).path) { try fm.removeItem(at: file(Store.viewChats)) }
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let list = Array(viewChats.sorted { $0.time > $1.time }.prefix(Store.mostViewChats))
            try encoder.encode(list).write(to: file(Store.viewChats), options: .atomic)
        }
    }
    /// What the chats of the app's last run left running. None from a file that can't be read.
    func leftRunning() -> [ProcessLeft] {
        (try? JSONDecoder().decode([ProcessLeft].self, from: Data(contentsOf: file(Store.leftRunning))))?.filter { $0.folder.hasPrefix("/") && printable($0.folder) } ?? []
    }
    func record(leftRunning: [ProcessLeft]) throws {
        try locked {
            guard !leftRunning.isEmpty else {
                if fm.fileExists(atPath: file(Store.leftRunning).path) { try fm.removeItem(at: file(Store.leftRunning)) }
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(leftRunning).write(to: file(Store.leftRunning), options: .atomic)
        }
    }
    /// The conversations' own switches, and whether that is all the app has written: false once a record could not be read,
    /// or has an entry the app could not have written. Such a record is put aside.
    func chatSwitches() -> (list: [ChatSwitches], whole: Bool) {
        let url = file(Store.chatSwitches), aside = file(Store.chatSwitchesUnread)
        let whole = !fm.fileExists(atPath: aside.path)
        guard fm.fileExists(atPath: url.path) else { return ([], whole) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let list = try? decoder.decode([ChatSwitches].self, from: data), list.allSatisfy(\.sound) {
            return (list, whole)
        }
        try? locked {
            guard fm.fileExists(atPath: url.path) else { return }
            try? fm.removeItem(at: aside)
            try fm.moveItem(at: url, to: aside)
        }
        return ([], false)
    }
    /// Whether a conversation is to be kept off the internet, for the Terminal menu, whose chats can't be: the one named, or
    /// without a name the newest of the harness in a folder that has a switch of its own.
    func keptOffline(_ harness: String, _ session: String, folder: String) -> Bool {
        let read = chatSwitches()
        let own = Self.own(harness, session, folder: folder, in: read.list)
        return own.map { $0.blocked == true || !$0.rules.isEmpty } ?? !read.whole
    }
    /// The same of Keep to This Folder, switched on for the chat alone.
    func keptInFolder(_ harness: String, _ session: String, folder: String) -> Bool {
        Self.own(harness, session, folder: folder, in: chatSwitches().list)?.kept == true
    }
    private static func own(_ harness: String, _ session: String, folder: String, in list: [ChatSwitches]) -> OwnSwitches? {
        session.isEmpty ? list.filter { $0.harness == harness && $0.folder == folder }.max { $0.time < $1.time }?.own
            : list.first { $0.harness == harness && $0.session == session }?.own
    }
    /// Writes the record: the newest `mostChatSwitches` of it.
    func olderChats() -> Date? {
        let url = file(Store.chatSwitchesSince)
        guard fm.fileExists(atPath: url.path) else { return nil }
        // One that can't be read is one that is there: every conversation without a record is asked about.
        let said = (try? String(contentsOf: url, encoding: .utf8)).flatMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return said.map { Date(timeIntervalSince1970: $0) } ?? .distantFuture
    }
    func note(olderChats date: Date) throws {
        try locked { try String(Int(date.timeIntervalSince1970.rounded(.up))).write(to: file(Store.chatSwitchesSince), atomically: true, encoding: .utf8) }
    }
    func record(chatSwitches: [ChatSwitches]) throws {
        guard chatSwitches.allSatisfy(\.sound) else { throw LauncherError.invalid }
        try locked {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let list = Array(chatSwitches.sorted { $0.time > $1.time }.prefix(Store.mostChatSwitches))
            try encoder.encode(list).write(to: file(Store.chatSwitches), options: .atomic)
        }
    }
    /// The copy of the projects' network settings (see `NetworkBook`). Nil takes it away.
    func keep(networkSites data: Data?) throws {
        try locked {
            let place = file(NetworkBook.file)
            if let data { try data.write(to: place, options: .atomic) }
            else if fm.fileExists(atPath: place.path) { try fm.removeItem(at: place) }
        }
    }
    /// Writes the list, within `chatsWritten` bytes: what the composers held is left out, the largest first, until
    /// it fits.
    func keep(chats: [KeptChat]) throws {
        guard chats.allSatisfy(\.sound) else { throw LauncherError.invalid }
        try locked {
            guard !chats.isEmpty else {
                if fm.fileExists(atPath: file(Store.chats).path) { try fm.removeItem(at: file(Store.chats)) }
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            var list = Array(chats.prefix(Store.mostChats))
            var data = try encoder.encode(list)
            // Over the size, the turns kept go first, then what the composers held, the largest first.
            if data.count > Store.chatsWritten {
                for index in list.indices where data.count > Store.chatsWritten && list[index].turns != nil {
                    list[index].turns = nil
                    data = try encoder.encode(list)
                }
            }
            if data.count > Store.chatsWritten {
                let sizes = list.map { chat in chat.composer.flatMap { try? encoder.encode($0).count } ?? 0 }
                for index in list.indices.sorted(by: { sizes[$0] > sizes[$1] }) where data.count > Store.chatsWritten && sizes[index] > 0 {
                    list[index].composer = nil
                    data = try encoder.encode(list)
                }
            }
            try data.write(to: file(Store.chats), options: .atomic)
        }
    }
    /// Whether the registry is asked now and then which version of a harness is the newest. It is,
    /// unless the file says off.
    var harnessUpdates: Bool {
        ((try? read("harness-updates")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setHarnessUpdates(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", "harness-updates") }
    }
    /// How long the Harness Benchmark keeps each run's copy of its task. A week, unless the file says otherwise.
    var benchmarkKeeping: BenchSandbox.Keeping {
        BenchSandbox.Keeping(rawValue: ((try? read(Store.benchmarkKeep)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .week
    }
    func setBenchmarkKeeping(_ keeping: BenchSandbox.Keeping) throws {
        try locked { try write(keeping.rawValue + "\n", Store.benchmarkKeep) }
    }
    /// The newest version of each harness as the registry last said, and when it was asked.
    func newestVersions() -> [String: (version: String, asked: Int)] {
        var result: [String: (version: String, asked: Int)] = [:]
        for (id, value) in choices(Store.versions) ?? [:] {
            let words = value.split(separator: " ")
            guard Harness.valid(id), words.count == 2, HarnessVersion.plain(String(words[0])),
                  let asked = Int(words[1]), asked > 0 else { continue }
            result[id] = (String(words[0]), asked)
        }
        return result
    }
    func note(newest version: String, of harness: String, at time: Int) throws {
        guard Harness.valid(harness), HarnessVersion.plain(version), time > 0 else { throw LauncherError.invalid }
        try choose(harness, "\(version) \(time)", in: Store.versions)
    }
    /// Whether GitHub is asked once a day for a newer Shellstar. It is, unless the file says off.
    var appUpdates: Bool {
        ((try? read(Store.appUpdates)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) != "off"
    }
    func setAppUpdates(_ on: Bool) throws {
        try locked { try write(on ? "on\n" : "off\n", Store.appUpdates) }
    }
    /// Which releases the app's own updates take. Stable, unless the file names another channel.
    var updateChannel: UpdateChannel {
        UpdateChannel(rawValue: ((try? read(Store.updateChannel)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .stable
    }
    func setUpdateChannel(_ channel: UpdateChannel) throws {
        try locked { try write(channel.rawValue + "\n", Store.updateChannel) }
    }
    /// When GitHub last answered the app's update check, and the version to pass over. A file that cannot
    /// be read counts as nothing kept, and so does a value in it that the app could not have written.
    func appUpdateRecord() -> AppUpdateRecord {
        guard let data = try? Data(contentsOf: file(Store.appUpdate)), data.count <= 4096,
              let record = try? JSONDecoder().decode(AppUpdateRecord.self, from: data) else { return AppUpdateRecord() }
        return record.sound
    }
    /// Notes that GitHub answered at this time.
    func note(appChecked time: Int) throws {
        guard time > 0 else { throw LauncherError.invalid }
        try changeAppUpdateRecord { $0.checked = time }
    }
    /// The version to pass over from now on, or none.
    func skip(appVersion version: String?) throws {
        guard version.map({ AppVersion($0) != nil }) ?? true else { throw LauncherError.invalid }
        try changeAppUpdateRecord { $0.skipped = version }
    }
    private func changeAppUpdateRecord(_ change: (inout AppUpdateRecord) -> Void) throws {
        try locked {
            var record = appUpdateRecord()
            change(&record)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(record).write(to: file(Store.appUpdate), options: .atomic)
        }
    }
    /// One choice per folder, or nil when the file is there but cannot be read or parsed.
    private func choices(_ name: String) -> [String: String]? {
        guard let data = try? Data(contentsOf: file(name)) else {
            return (try? fm.attributesOfItem(atPath: file(name).path)) == nil ? [:] : nil
        }
        if data.isEmpty { return [:] }
        return try? JSONDecoder().decode([String:String].self, from: data)
    }
    private func choose(_ path: String, _ value: String?, in name: String) throws {
        try locked {
            var values: [String: String] = [:]
            if let known = choices(name) { values = known } else {
                // Whatever is in there may be the only copy. Set it aside before a new file takes its place.
                let stamp = Int(Date().timeIntervalSince1970), stem = String(name.dropLast(5))
                var copy = file("\(stem).damaged-\(stamp).json"), n = 1
                while fm.fileExists(atPath: copy.path) { n += 1; copy = file("\(stem).damaged-\(stamp)-\(n).json") }
                try fm.moveItem(at: file(name), to: copy)
            }
            values[path] = value
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(values).write(to: file(name), options: .atomic)
        }
    }
    /// The model per folder on one engine, or nil when the file is there but cannot be read or parsed.
    func savedModels(_ engine: EngineKind = .omlx) -> [String: String]? { choices(Store.models(engine)) }
    /// A damaged file counts as empty, so that it costs the saved choices and not the whole launcher.
    func assignments(_ engine: EngineKind = .omlx) -> [String: String] { savedModels(engine) ?? [:] }
    func assign(_ path: String, model: String?, engine: EngineKind = .omlx) throws {
        guard path.hasPrefix("/"), printable(path),
              model.map({ printable($0) && !$0.hasPrefix("-") }) ?? true else { throw LauncherError.invalid }
        try choose(path, model, in: Store.models(engine))
    }
    /// The engine of projects that have none of their own. A file that does not name one is oMLX.
    var engine: EngineKind {
        EngineKind(rawValue: ((try? read(Store.engine)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? .standard
    }
    /// Whether a model was ever chosen in this app, for any folder on any engine. A file that can't be read counts as a yes.
    var hadModel: Bool { !(config["MODEL"] ?? "").isEmpty || EngineKind.allCases.contains { savedModels($0)?.isEmpty != true } }
    /// Whether nothing says which engine is meant: none is chosen for new projects or for one of them, and no model was
    /// chosen on oMLX, which is the engine of all who chose none.
    var choosesNoEngine: Bool {
        !fm.fileExists(atPath: file(Store.engine).path) && engines().isEmpty && assignments().isEmpty && (config["MODEL"] ?? "").isEmpty
    }
    /// oMLX is written as no file at all, which is what every earlier version had.
    func setEngine(_ kind: EngineKind) throws {
        try locked {
            if kind == .standard {
                if fm.fileExists(atPath: file(Store.engine).path) { try fm.removeItem(at: file(Store.engine)) }
            } else {
                try write(kind.rawValue + "\n", Store.engine)
            }
        }
    }
    /// The custom endpoint's address and what it was found to be, or none. Never its key, which the Keychain keeps.
    func saveEndpoint(_ settings: EndpointSettings?) throws {
        try locked {
            let place = file(EndpointSettings.file)
            guard let settings else {
                if fm.fileExists(atPath: place.path) { try fm.removeItem(at: place) }
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try (try encoder.encode(settings) + Data("\n".utf8)).write(to: place, options: .atomic)
        }
    }
    /// The engine per folder. A file that cannot be read, and a name in it that the app does not know, count as no
    /// choice: the project then runs on the engine of new projects.
    func engines() -> [String: EngineKind] { (choices(Store.engines) ?? [:]).compactMapValues(EngineKind.init(rawValue:)) }
    /// The engine one folder's chats run on: its own, or that of new projects.
    func engine(for path: String) -> EngineKind { engines()[path] ?? engine }
    func assign(_ path: String, engine: EngineKind?) throws {
        guard path.hasPrefix("/"), printable(path) else { throw LauncherError.invalid }
        try choose(path, engine?.rawValue, in: Store.engines)
    }
    /// The harness per folder. A file that cannot be read, and a name in it that oMLX could not take,
    /// count as no choice: the project then uses the one from the config.
    func harnesses() -> [String: String] { (choices(Store.harnesses) ?? [:]).filter { Harness.valid($0.value) } }
    func assign(_ path: String, harness: String?) throws {
        guard path.hasPrefix("/"), printable(path), harness.map(Harness.valid) ?? true else { throw LauncherError.invalid }
        try choose(path, harness, in: Store.harnesses)
    }
    /// The checks after each turn, by project (see ProjectCheck.swift). None of a file that can't be read, and nothing runs.
    func checks() -> [String: ProjectCheck] { ProjectChecks.read(file(ProjectChecks.file)) ?? [:] }
    func check(for path: String) -> ProjectCheck? { ProjectChecks.check(for: path, in: checks()) }
    /// Nil takes the project's check out of the file.
    func assign(_ path: String, check: ProjectCheck?) throws {
        guard path.hasPrefix("/"), printable(path) else { throw LauncherError.invalid }
        try locked { try ProjectChecks.write(check, for: path, in: file(ProjectChecks.file)) }
    }
    /// What an entry of the options file is called: the harness, a colon, the folder. A harness's name
    /// has no colon in it, so the first one ends it.
    static func optionsKey(_ path: String, _ harness: String) -> String { harness + ":" + path }
    /// The extra words per harness and folder, as they were typed. A file that cannot be read, and a
    /// line in it that cannot be kept, count as none.
    func launchOptions() -> [String: String] { (choices(Store.options) ?? [:]).filter { LaunchOptions.plain($0.value) } }
    func assign(_ path: String, options: String?, harness: String) throws {
        guard path.hasPrefix("/"), printable(path), Harness.valid(harness),
              options.map(LaunchOptions.plain) ?? true else { throw LauncherError.invalid }
        try choose(Store.optionsKey(path, harness), options, in: Store.options)
    }
    /// The folders whose CLAUDE.md every harness that can is given, as the Instructions sheet chose it for a folder
    /// without AGENTS.md (see `InstructionWiring`): "claude-md". None: each harness reads what it reads.
    static let instructions = "project-instructions.json"
    func readsClaudeEverywhere(_ path: String) -> Bool { choices(Store.instructions)?[path] == "claude-md" }
    func assign(_ path: String, readsClaude: Bool) throws {
        guard path.hasPrefix("/"), printable(path) else { throw LauncherError.invalid }
        try choose(path, readsClaude ? "claude-md" : nil, in: Store.instructions)
    }
    /// Keep to This Folder, per repository. Nil when the file is there but cannot be read or parsed: the caller then
    /// keeps every chat to its folder, still asking, and says so, rather than trust a file it cannot read.
    static let fence = "project-fence.json"
    func fenceSettings() -> [String: Fence.Setting]? {
        guard let data = try? Data(contentsOf: file(Store.fence)) else {
            return (try? fm.attributesOfItem(atPath: file(Store.fence).path)) == nil ? [:] : nil
        }
        if data.isEmpty { return [:] }
        return try? JSONDecoder().decode([String: Fence.Setting].self, from: data)
    }
    /// The entry for every folder without one of its own. Only there once a file could not be read: what the others were
    /// set to is not known then, so they stay kept until the person says otherwise.
    static let fenceOthers = "*"
    /// A folder's repository, where it truly is: git names a worktree's that way, and a project's own path may go by a link.
    static func fenceKey(_ path: String) -> String {
        Fence.real(ProjectInstructions.owner(URL(fileURLWithPath: Fence.real(path)).standardizedFileURL.path))
    }
    /// One folder's setting, by its repository, so a linked worktree is kept as its project is: Off for a folder with no
    /// entry, and on and asking when the file cannot be read.
    func fence(for path: String) -> Fence.Setting {
        guard let known = fenceSettings() else { return .fallback }
        return known[Store.fenceKey(path)] ?? known[Store.fenceOthers] ?? Fence.Setting(on: keepsLoose(path))
    }
    /// The chats without a project are kept to their folder until the person says otherwise: it starts empty, so nothing
    /// is lost by it. Not where that would keep a chat from starting: with a harness that has files of its own to set up
    /// first, or that can't be kept, and where chats open in Terminal.
    private func keepsLoose(_ path: String) -> Bool {
        LooseChats.is(path) && chatPlace == .window && Fence.availability(harnesses()[path] ?? tool).ok
    }
    func setFence(_ path: String, _ setting: Fence.Setting?) throws {
        guard path.hasPrefix("/"), printable(path), (setting?.also ?? []).allSatisfy({ $0.hasPrefix("/") && printable($0) }) else { throw LauncherError.invalid }
        try locked {
            var values: [String: Fence.Setting] = [:]
            if let known = fenceSettings() { values = known } else {
                // Whatever is in there may be the only copy. Set it aside before a new file takes its place.
                let stamp = Int(Date().timeIntervalSince1970)
                var copy = file("project-fence.damaged-\(stamp).json"), n = 1
                while fm.fileExists(atPath: copy.path) { n += 1; copy = file("project-fence.damaged-\(stamp)-\(n).json") }
                try fm.moveItem(at: file(Store.fence), to: copy)
                values[Store.fenceOthers] = .fallback
            }
            let setting = setting ?? Fence.Setting(on: false)
            values[Store.fenceKey(path)] = setting.on || !setting.also.isEmpty || values[Store.fenceOthers] != nil || LooseChats.is(path) ? setting : nil
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(values).write(to: file(Store.fence), options: .atomic)
        }
    }
    /// A project's instructions for the person alone ("Just for Me"), kept here and never in the folder: an AGENTS.md
    /// in a folder of its own per project, which Copilot CLI reads as it is and the other harnesses are given.
    func personalFile(_ path: String) -> URL {
        dir.appendingPathComponent("instructions").appendingPathComponent(Recipe.digest(path)).appendingPathComponent("AGENTS.md")
    }
    /// The same with what a kept chat is told of its fence (`Fence.words`), written as such a chat starts, beside the
    /// person's own. Nil when it can't be.
    func keptInstructions(_ path: String, _ text: String) -> String? {
        BrowserWiring.save(Data((text + "\n").utf8), as: "AGENTS.md", in: personalFile(path).deletingLastPathComponent().appendingPathComponent("kept").path)
    }
    func personalInstructions(_ path: String) -> String {
        (try? String(contentsOf: personalFile(path), encoding: .utf8)) ?? ""
    }
    /// Empty text takes the app's copy away.
    func assign(_ path: String, personal text: String) throws {
        guard path.hasPrefix("/"), printable(path) else { throw LauncherError.invalid }
        let file = personalFile(path), folder = file.deletingLastPathComponent()
        try locked {
            if text.allSatisfy(\.isWhitespace) {
                if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
            } else {
                try Recipe.write(Data(text.utf8), to: file)
                // Which project it is, for whoever looks in the folder.
                try Data((path + "\n").utf8).write(to: folder.appendingPathComponent("project"), options: .atomic)
            }
        }
    }
    private func history() throws -> [Project] {
        var seen = Set<String>()
        return try read("recent-folders").split(separator: "\n").compactMap { row in
            let pair = row.split(separator: "\t", maxSplits: 1)
            guard let last = pair.last else { return nil }
            var path = String(last)
            if path != "/", path.hasSuffix("/") { path.removeLast() }
            guard path.hasPrefix("/"), printable(path), seen.insert(path).inserted else { return nil }
            return Project(path: path, time: pair.count == 2 ? Int(pair[0]) ?? 0 : 0)
        }
    }
    private func pins() throws -> [String] {
        var seen = Set<String>()
        return try read("pinned-folders").split(separator: "\n").map(String.init)
            .filter { $0.hasPrefix("/") && printable($0) && seen.insert($0).inserted }
    }
    /// The projects whose chats are folded away in the window's sidebar, one path a line. Only the window reads it.
    static let foldedFolders = "folded-folders"
    func folded() -> Set<String> {
        Set(((try? read(Store.foldedFolders)) ?? "").split(separator: "\n").map(String.init).filter { $0.hasPrefix("/") && printable($0) })
    }
    func setFolded(_ paths: [String]) throws {
        let kept = paths.filter { $0.hasPrefix("/") && printable($0) }
        try locked {
            if kept.isEmpty {
                if fm.fileExists(atPath: file(Store.foldedFolders).path) { try fm.removeItem(at: file(Store.foldedFolders)) }
            } else {
                try write(kept.map { $0 + "\n" }.joined(), Store.foldedFolders)
            }
        }
    }
    func projects() throws -> [Project] {
        let recents = try history(), pinned = try pins()
        let stamps = Dictionary(uniqueKeysWithValues: recents.map { ($0.path, $0.time) })
        let keys = Set(pinned)
        return pinned.map { Project(path: $0, time: stamps[$0] ?? 0, pinned: true) }
            + recents.filter { !keys.contains($0.path) }
    }
    private func save(_ items: [Project]) throws {
        try write(items.map { "\($0.time)\t\($0.path)\n" }.joined(), "recent-folders")
    }
    /// How many folders are remembered besides the pinned ones. The Terminal menu shows fewer (`MAX_RECENTS`): it is a list to look
    /// through, and the window's Go To… and Show All have every project's chats.
    static let mostFolders = 200
    /// A launch, as the launcher script says it, with how many folders its own menu shows.
    func record(launch path: String, time: Int, shown: Int) throws { try record(path, time: time, limit: max(shown, Store.mostFolders)) }
    func record(_ path: String, time: Int, limit: Int) throws {
        guard printable(path), path.hasPrefix("/") else { throw LauncherError.invalid }
        try locked {
            let items = try history(), pinned = Set(try pins())
            let stamp = max(time, items.first(where: { $0.path == path })?.time ?? 0)
            var remaining = limit
            let combined = [Project(path: path, time: stamp)] + items.filter { $0.path != path }
            try save(combined.sorted { $0.time > $1.time }.filter {
                if pinned.contains($0.path) { return true }
                remaining -= 1
                return remaining >= 0
            })
        }
    }
    /// Folders that were opened and have no chat yet: after all others, as nothing was started in them. What is there already stays as it is.
    func list(_ paths: [String]) throws {
        let paths = paths.filter { printable($0) && $0.hasPrefix("/") }
        try locked {
            let items = try history(), known = Set(items.map(\.path) + (try pins())), fresh = paths.filter { !known.contains($0) }
            guard !fresh.isEmpty else { return }
            try save((items + fresh.map { Project(path: $0) }).suffix(Store.mostFolders))
        }
    }
    func edit(_ path: String, operation: String, restore: (Int, Int)? = nil) throws {
        guard printable(path), path.hasPrefix("/") else { throw LauncherError.invalid }
        try locked {
            var pinned = try pins()
            let old = pinned
            pinned.removeAll { $0 == path }
            if operation == "toggle" && old == pinned { pinned.append(path) }
            if operation == "remove" { try save(history().filter { $0.path != path }) }
            if let (stamp, index) = restore {
                var items = try history()
                if !items.contains(where: { $0.path == path }) {
                    items.append(Project(path: path, time: stamp))
                    try save(items.sorted { $0.time > $1.time })
                }
                if index >= 0 { pinned.insert(path, at: min(index, pinned.count)) }
            }
            if old != pinned { try write(pinned.map { $0 + "\n" }.joined(), "pinned-folders") }
        }
    }
}

/// One window per settings folder. The kernel drops the lock when the process ends,
/// so a crash leaves no stale claim behind.
final class WindowClaim {
    private static let name = "window.lock"
    private let fd: Int32
    private init(_ fd: Int32) { self.fd = fd }
    deinit { if fd >= 0 { close(fd) } }

    /// Nil when another process already shows the window for these settings.
    static func take(_ store: Store) -> WindowClaim? {
        try? fm.createDirectory(at: store.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // O_CLOEXEC keeps the lock out of the processes this app starts, such as the oMLX server.
        let fd = open(store.file(name).path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // A folder that cannot hold a lock must not keep the window from opening.
        guard fd >= 0 else { return WindowClaim(-1) }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK else { return WindowClaim(fd) }
            close(fd)
            return nil
        }
        let pid = Array("\(getpid())\n".utf8)
        if ftruncate(fd, 0) == 0 { _ = pwrite(fd, pid, pid.count, 0) }
        return WindowClaim(fd)
    }
    /// What the copy with the window listens for and a copy that gave way posts. Both name the settings
    /// folder by its real path: one of them may have reached it through a symlink, and would not be heard.
    static func key(_ store: Store) -> String {
        guard let real = realpath(store.dir.path, nil) else { return store.dir.path }
        defer { free(real) }
        return String(cString: real)
    }
    /// The process that holds the claim, as far as it has said.
    static func owner(_ store: Store) -> pid_t? {
        (try? String(contentsOf: store.file(name), encoding: .utf8))
            .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}
