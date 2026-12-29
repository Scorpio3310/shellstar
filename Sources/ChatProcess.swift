import AppKit
import Synchronization

/// Where New Chat, Continue and Resume open a chat.
enum ChatPlace: String, CaseIterable {
    case window, terminal
    /// Apple's, by its whole name: "Terminal" alone is a chat's own terminal in the window.
    var name: String { self == .window ? "This Window" : "Terminal App" }
}

/// How a chat was started. The raw value is what the launcher script takes after `--native`.
enum ChatMode: String {
    case new, `continue`, resume
    /// Not a conversation: the harness's own update command, run where a chat runs so that it can be
    /// read and answered. Nothing starts a chat in this mode.
    case update
    /// What an open chat is called until the program in it gives its terminal a title.
    var label: String {
        switch self {
        case .new: "New chat"
        case .continue: "Continued chat"
        case .resume: "Resumed chat"
        case .update: "Update"
        }
    }
}

/// The shell that runs the launcher script. Terminal.app runs a `.command` file in an interactive
/// login shell, and `claude` is usually on the `PATH` only because of what that shell reads.
struct ChatShell: Equatable, Sendable {
    let path: String
    /// What makes it an interactive login shell. The checks leave these out, so that no one's own
    /// shell files are read.
    var flags = ["-l", "-i"]
    var name: String { (path as NSString).lastPathComponent }

    /// zsh, bash and fish are known to take these arguments. Anything else gives way to zsh.
    static func named(_ path: String?) -> ChatShell {
        guard let path, path.hasPrefix("/"), printable(path),
              ["zsh", "bash", "fish"].contains((path as NSString).lastPathComponent),
              fm.isExecutableFile(atPath: path) else { return ChatShell(path: "/bin/zsh") }
        return ChatShell(path: path)
    }
    /// The shell in the account record. `SHELL` is only what the app happened to be started from.
    static var account: ChatShell {
        named(getpwuid(getuid()).flatMap { $0.pointee.pw_shell }.map { String(cString: $0) })
    }
    /// The command is handed over as positional parameters and never pasted into a command string,
    /// so no character in a folder or model name means anything to the shell.
    func arguments(_ command: [String]) -> [String] {
        // fish has no `$0` to fill, and `--` ends its own options.
        name == "fish" ? flags + ["-c", "exec $argv", "--"] + command
            : flags + ["-c", "exec \"$@\"", name] + command
    }
}

enum ChatEnvironment {
    /// Variables that describe the terminal the app itself was started from. A chat in the window
    /// must not pass that identity on.
    static let foreign: Set<String> = Set([
        "TERM", "COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID", "TERMINFO", "TERMINFO_DIRS",
        "TERMCAP", "ITERM_SESSION_ID", "ITERM_PROFILE", "LC_TERMINAL", "LC_TERMINAL_VERSION", "VTE_VERSION",
        "WINDOWID", "TMUX", "TMUX_PANE", "STY", "COLUMNS", "LINES", "SHELLSTAR_EMBEDDED", "SHELLSTAR_PIPE_WORDS", "SHELLSTAR_PIPE_READY",
        "SHELLSTAR_MOVE_WORDS", OpenCodeSearch.variable, "SHELLSTAR_FIRST_MESSAGE", "SHELLSTAR_CHAT_ENGINE", Fence.Ask.variable, InstructionWiring.wordsVariable,
        // A chat gets the browser's values from this app's own browser, or none while it is off.
        "SHELLSTAR_BROWSER_SOCKET", "SHELLSTAR_BROWSER_HELPER", "SHELLSTAR_BROWSER_WORDS", "SHELLSTAR_BROWSER_PASS",
        "SHELLSTAR_BROWSER_PATH", BrowserWiring.qwenVariable,
        // And the hooks' from this app's own hook socket, or none.
        "SHELLSTAR_HOOK_SOCKET", "SHELLSTAR_HOOK_HELPER", "SHELLSTAR_HOOK_WORDS", "SHELLSTAR_HOOK_PRINT",
        // And the proxy's from this app's own watch, or none.
        "SHELLSTAR_NET_PROXY", "SHELLSTAR_NET_NO_PROXY", HarnessPort.variable,
        // And OpenCode's configuration of the Chat view from this app, for its own chats on pipes.
        OpenCodeRules.ownVariable, OpenCodeRules.asksVariable,
        // And the way to its engine from this app, or none.
        EngineDoor.variable, EngineDoor.folderVariable,
    ])
    // And Block Internet's profile and Quiet's switches, which a chat gets only when they are on for it.
    .union(NetworkQuiet.foreign)
    static let foreignPrefixes = ["KITTY_", "WEZTERM_", "GHOSTTY_", "ALACRITTY_", "WARP_", "KONSOLE_"]

    /// What the app has, without another terminal's identity and with this one's.
    static func make(_ base: [String: String], version: String, language: String = language()) -> [String: String] {
        var result = base.filter { key, _ in
            !foreign.contains(key) && !foreignPrefixes.contains(where: key.hasPrefix)
        }
        result["TERM"] = "xterm-256color"
        result["COLORTERM"] = "truecolor"
        result["TERM_PROGRAM"] = "Shellstar"
        result["TERM_PROGRAM_VERSION"] = version
        // Tells the launcher script that the app shows the end of the chat itself.
        result["SHELLSTAR_EMBEDDED"] = "1"
        // An app started from Finder has no locale, and without one the shell takes every accent for bytes.
        if (result["LANG"] ?? "").isEmpty && (result["LC_ALL"] ?? "").isEmpty { result["LANG"] = language }
        return result
    }
    /// The account's language when the system has a UTF-8 locale for it, as Terminal.app sets it.
    static func language(_ locale: Locale = .current) -> String {
        if let language = locale.language.languageCode?.identifier, let region = locale.region?.identifier {
            let name = "\(language)_\(region).UTF-8"
            if printable(name), !name.contains("/"), fm.fileExists(atPath: "/usr/share/locale/\(name)") { return name }
        }
        return "en_US.UTF-8"
    }
    /// `KEY=VALUE`, as `execve` takes it, in a fixed order.
    static func list(_ values: [String: String]) -> [String] {
        values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    }
}

/// What a chat in the window is started with. The app uses the script in its bundle, the account's
/// shell and its own environment. The checks hand in a stand-in script, a shell that reads no
/// one's files, and a throwaway home.
struct ChatSetup: Sendable {
    var script: @Sendable () -> String? = { Bundle.main.path(forResource: "Shellstar", ofType: "command") }
    var shell = ChatShell.account
    var environment = env
    /// What the chat is told the terminal's version is: the app's.
    var release = version
    /// Where the built-in browser is, read as each chat starts: nil while it is off.
    var browser: @Sendable () -> BrowserWiring.Setup? = { BrowserWiring.active }
    /// Where the hooks report to, read as each chat starts: nil while the hook socket does not listen.
    var hooks: @Sendable () -> HookWiring.Setup? = { HookWiring.active }
    /// Whether a chat with hooks gets a key for the fingerprints of its tool calls: Notice Stuck Chats.
    var steps: @Sendable () -> Bool = { HookWiring.steps }
    /// What gives the chat a proxy of its own, read as each chat starts: nil while the app does not watch.
    var network: @Sendable () -> NetworkWiring.Setup? = { NetworkWiring.active }
    /// What the chat gets for its project's instructions, read as each chat starts: the harness, the folder and the
    /// environment so far give the variables to add (see `InstructionWiring`).
    var instructions: @Sendable (String, String, [String: String]) -> [String: String] = {
        InstructionWiring.environment(tool: $0, path: $1, base: $2)
    }
    /// What gives a chat in the network's sandbox its own way to its engine: see `EngineDoor.open`.
    var door: @Sendable ((any Engine)?, String, @escaping @Sendable () -> Bool, @escaping @Sendable () -> LocalServices.Why) throws -> EngineDoor? = { try EngineDoor.open($0, tool: $1, blocked: $2, why: $3) }
    /// What oMLX said of a model's window, for OpenCode's limit of a reply there (see `OpenCodeLimit`).
    var window: @Sendable (String) -> OpenCodeLimit.Window? = { OpenCodeLimit.window(of: $0) }
    /// Where OpenCode finds what it searches with in a chat that can't fetch it (see `OpenCodeSearch.word`).
    var search: @Sendable () -> String? = { OpenCodeSearch.word() }
    /// Whether the chats of a folder are to be kept to it (Keep to This Folder), asked only of a launch that does not say
    /// (see `Fence.Word`).
    var kept: @Sendable (String) -> Bool = { Store().fence(for: $0).on }
}

private extension Fence.Word {
    var keeps: Bool { if case .kept = self { true } else { false } }
}

/// Which chat a run belongs to, once its proxy has been told: that is after the run was made.
private final class ChatOf: Sendable {
    private struct Weak: Sendable { weak var network: ChatNetwork? }
    private let state = Mutex(Weak())
    var network: ChatNetwork? {
        get { state.withLock { $0.network } }
        set { state.withLock { $0.network = newValue } }
    }
    var id: UUID? { network?.chat }
}

/// Everything that is needed to start one chat, checked before anything runs.
struct ChatLaunch: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    let environment: [String]
    /// The project folder, which the tool is started in.
    let directory: String
    /// Where the shell and the launcher script start: the home folder, as in Terminal. Only the tool enters the
    /// project, and the script sees to it that omlx-cli, which becomes the tool there, takes no code from the folder
    /// (`clear_of_project`). So nothing in a project folder runs before the tool asks whether to trust it.
    let start: String
    /// A Hermes Agent chat's pass for the browser, whose folder is written already. The chat keeps it while it runs.
    var browserPass: HermesBrowser.Pass? = nil
    /// The chat's own proxy, listening already. The chat keeps it while it runs.
    var network: ChatNetwork? = nil
    /// The chat's own way to its engine, open already. The chat keeps it while it runs.
    var door: EngineDoor? = nil
    /// The words of a move from the Chat view that the harness starts with (see `moveWordsVariable`).
    var moveWords: [String] = []
    /// Whether the harness is to run in the fence of Keep to This Folder.
    var kept: Bool { environment.contains { $0.hasPrefix(Fence.Ask.variable + "=") } }

    /// The checks are the ones the hand-off to Terminal makes, and the ones the script makes itself.
    /// `tool` is the harness. One that cannot be asked for `mode`, or for one conversation by its id, starts nothing.
    /// `engine` is the chat's: what goes to it is the local model's, and passes around the chat's proxy.
    /// `switches`: Block Internet and Quiet. A chat that is to be blocked and cannot be is not started.
    /// `fence`: Keep to This Folder. A launch that does not say it starts nothing in a project whose chats are to be kept.
    /// `terminal`: the chat is shown in its terminal, not in the Chat view.
    /// The words for the harness of a chat that moved from the Chat view to its terminal, one a line: its mode and
    /// effort there (see `ChatSurface.terminalWords`). The launcher script puts them after its own.
    static let moveWordsVariable = "SHELLSTAR_MOVE_WORDS"
    /// The first message of a new conversation that begins in a terminal: what stands before it (`Harness.first`) on the
    /// first line, and the message as it was written after that. It is of this start alone, unlike `moveWords`.
    static let firstVariable = "SHELLSTAR_FIRST_MESSAGE"
    /// The engine the chat runs on, for the launcher script, which goes by the folder's own otherwise: a chat stays on its
    /// engine when its project takes another, and goes on on another one alone (`PickerState.move`).
    static let engineVariable = "SHELLSTAR_CHAT_ENGINE"
    /// The longest one, in bytes. macOS gives a program 1 MB for its words and its environment together, and the message
    /// passes through both.
    static let longestFirst = 100_000
    /// The variable's value. Nil for a harness that takes no message, and for one that can't be a word of a command.
    static func first(_ message: String, for tool: String) -> String? {
        let way = Harness.named(tool).first
        guard !way.isEmpty, !message.isEmpty, message.utf8.count <= longestFirst, !message.unicodeScalars.contains("\0") else { return nil }
        // Pi takes a word that begins with "@" for a file's name, whatever follows it, and stops when there is none.
        return way + "\n" + (tool == "pi" && message.hasPrefix("@") ? " " : "") + message
    }

    static func make(mode: ChatMode, path: String, model: String, tool: String = Harness.standard, session: String? = nil,
                     engine: (any Engine)? = nil, switches: NetSwitches = NetSwitches(), words: [String] = [],
                     first: String? = nil, fence: Fence.Word = .unsaid, terminal: Bool = false, setup: ChatSetup = ChatSetup()) throws -> ChatLaunch {
        if fence == .unsaid, setup.kept(path) { throw Fence.Refused(errorDescription: "This chat was to be kept to its folder, and its start did not say so. Nothing was started.") }
        guard let script = setup.script(), script.hasPrefix("/"), printable(script), !folder(script),
              fm.isExecutableFile(atPath: script) else { throw LauncherError.script }
        guard path.hasPrefix("/"), printable(path), printable(model), !model.hasPrefix("-"), Harness.valid(tool),
              Harness.named(tool).arguments(mode, session: session) != nil else { throw LauncherError.invalid }
        guard folder(path) else { throw LauncherError.missing }
        guard words.allSatisfy(printable) else { throw LauncherError.invalid }
        let command = [script, "--native", mode.rawValue, path, model, tool] + (session.map { [$0] } ?? [])
        var values = ChatEnvironment.make(setup.environment, version: setup.release)
        let browsing = setup.browser(), hooking = setup.hooks()
        // Before the instructions, which tell the model of it, and the hooks, whose settings for Claude Code turn its own
        // sandbox off.
        // The fence's words, and those of the person's trust in the folder, are of this start alone: `moveWords`, which the
        // chat's next start has again, stay as they were given. Codex's sandbox must never be off in a chat that is not kept.
        // The port of the harness's own server, which the chats that are held have shut.
        let run = UUID()
        let port = HarnessPort.harnesses.contains(tool) ? HarnessPort.take() : nil
        if let port { values[HarnessPort.variable] = String(port) }
        values[engineVariable] = engine?.kind.rawValue
        // The app starts Splash with the chat's model, and its end is the server's. The helper waits for it.
        values[SplashEngine.keptVariable] = engine?.kind == .splash ? "1" : nil
        values[EndpointYes.variable] = (engine as? EndpointEngine).flatMap { $0.settings.allowed ? $0.settings.origin : nil }
        // One that is held in the network's sandbox reaches its model by a door of its own, and the engine not at all.
        let watch = setup.network(), told = switches, whose = ChatOf()
        // Codex, kept to its folder, has no internet there, and so no search of the model's server either.
        let sealed = fence.keeps && Fence.harnesses[tool]?.offline == true
        let door = try switches.enclosed || sealed ? setup.door(engine, tool, { whose.id.flatMap { id in watch?.blocked(id) } ?? told.blocked }, {
            sealed ? .folder : (whose.id.flatMap { id in watch?.rules(id) } ?? told.rules).sites.isEmpty ? .network : .sites
        }) : nil
        if let door { values.merge(door.environment) { $1 } }
        // What of this Mac's ports the chat always reaches: that one, and its engine's or its door's.
        let place = engine.flatMap(NetEngine.of), own = Set([port, door?.port ?? place.flatMap { ChatNetwork.here($0.host) ? $0.port : nil }].compactMap { $0 })
        let home = values["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? homeURL.path
        var said = words, kept = false
        if case .kept(var ask) = fence {
            ask.sockets = [hooking?.socket, browsing?.socket].compactMap { $0 }
            ask.offline = switches.enclosed
            if let session { ask.session = session }
            ask.shut = LocalServices.shut(tool: tool, home: home, own: own, closed: ask.offline || Fence.harnesses[tool]?.offline == true)
            ask.run = run.uuidString
            values[Fence.Ask.variable] = ask.words
            said = FenceWiring.words(tool, words, folder: path, hooked: hooking != nil, terminal: terminal)
            kept = true
        } else if tool == "codex" {
            said += CodexTrust.words(words, folder: path, kept: false, terminal: terminal) ?? []
        }
        guard said.allSatisfy(printable) else { throw LauncherError.invalid }
        if !said.isEmpty { values[moveWordsVariable] = said.joined(separator: "\n") }
        if let first {
            // Not started without what the person wrote: it would be gone.
            guard mode == .new, let value = Self.first(first, for: tool) else { throw LauncherError.invalid }
            values[firstVariable] = value
        }
        // The app's sockets stay within reach of a chat with Block Internet.
        let fenced = try NetworkBlock.environment(tool: tool, switches: switches, sockets: [hooking?.socket, browsing?.socket].compactMap { $0 },
                                                  folder: path, home: home, temporary: values["TMPDIR"], own: own, tag: run.uuidString)
        var pass: HermesBrowser.Pass?
        if let browser = browsing {
            // A Hermes chat's own pass, new for each run of a chat.
            pass = tool == HermesBrowser.tool ? HermesBrowser.pass(in: browser.files) : nil
            let wired = BrowserWiring.environment(tool: tool, setup: browser, base: values, hermes: pass)
            values.merge(wired) { $1 }
            if let made = pass, wired[HermesBrowser.pathVariable] != made.folder { HermesBrowser.discard(made); pass = nil }
        }
        // After the browser's: OpenCode's inline configuration then has both.
        if let hooks = hooking {
            let wired = HookWiring.environment(tool: tool, setup: hooks, base: values, kept: kept, blocked: switches.blocked,
                                               terminal: terminal && !(tool == "opencode" && OpenCodePackage.strands(folder: path, base: values)))
            values.merge(wired) { $1 }
            // Notice Stuck Chats: a key of this run's own for the fingerprints of its tool calls. The app does not keep it.
            if wired[HookWire.helperVariable] != nil, HookWiring.harnesses.contains(tool), setup.steps() {
                values[HookPrint.keyVariable] = HookPrint.newKey()
            }
        }
        // After the hooks': OpenCode's inline configuration then has their plugin and the instructions.
        values.merge(setup.instructions(tool, path, switches.blocked ? values.merging([NetworkBlock.toldVariable: "1"]) { $1 } : values)) { $1 }
        if tool == "opencode" { values.merge(OpenCodePackage.environment(folder: path, base: values)) { $1 } }
        // One that can't fetch ripgrep, or put it where it looks for it.
        if tool == "opencode", switches.blocked || kept { values[OpenCodeSearch.variable] = setup.search() }
        // On oMLX, whose launcher starts OpenCode with a limit that leaves a small window no room. The recipe names it elsewhere.
        if tool == "opencode", engine?.kind == .omlx, door == nil,
           let content = OpenCodeLimit.content(model: model, window: setup.window(model), existing: values[BrowserWiring.opencodeVariable],
                                               project: OpenCodeLimit.project(path), files: OpenCodeRules.files(folder: path, environment: values)) {
            values[BrowserWiring.opencodeVariable] = content
        }
        values.merge(fenced) { $1 }
        // Last: the chat's proxy. The launcher script puts its variables back just before the harness starts.
        let network = NetworkWiring.make(watch, tool: tool, folder: path, model: model, engine: engine, door: door,
                                         sealed: kept && Fence.harnesses[tool]?.offline == true, kept: kept, own: own, home: home, run: run)
        if let network { values.merge(network.environment()) { $1 } }
        whose.network = network
        let begins = values["HOME"].flatMap { $0.hasPrefix("/") && folder($0) ? $0 : nil } ?? "/"
        return ChatLaunch(executable: setup.shell.path, arguments: setup.shell.arguments(command),
                          environment: ChatEnvironment.list(values), directory: path, start: begins, browserPass: pass, network: network, door: door,
                          moveWords: words)
    }
    /// A harness's own update command, in the shell a chat starts in: that shell's `PATH` is where the
    /// program is. It runs in the home folder, since an update is about the program and not about a
    /// project. `path` only says which project's row the run is listed under.
    static func update(_ harness: Harness, path: String, setup: ChatSetup = ChatSetup()) throws -> ChatLaunch {
        guard Harness.valid(harness.id), !harness.update.isEmpty,
              harness.update.allSatisfy({ !$0.isEmpty && printable($0) && !$0.hasPrefix("/") }),
              harness.update[0].unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" || $0 == "_" }),
              path.hasPrefix("/"), printable(path) else { throw LauncherError.invalid }
        guard folder(path) else { throw LauncherError.missing }
        var values = ChatEnvironment.make(setup.environment, version: setup.release)
        // The app's word to its launcher script, which has no part in this.
        values["SHELLSTAR_EMBEDDED"] = nil
        let home = values["HOME"].flatMap { $0.hasPrefix("/") && folder($0) ? $0 : nil } ?? "/"
        return ChatLaunch(executable: setup.shell.path, arguments: setup.shell.arguments(harness.update),
                          environment: ChatEnvironment.list(values), directory: path, start: home)
    }
}

/// Text that a program in the terminal chose: a window title, a notification. It is shown as plain
/// text and never interpreted.
enum TerminalText {
    /// How many combining marks one character keeps.
    static let marks = 4
    /// One line without control or formatting characters, cut to `limit` characters.
    static func plain(_ text: String, limit: Int = 80) -> String {
        var result = "", count = 0, space = false, marks = 0
        // A title of any length costs no more than this to clean.
        for scalar in text.unicodeScalars.prefix(limit * 16 + 256) {
            let category = scalar.properties.generalCategory
            // A letter may carry a few marks. Hundreds of them make a tower that is drawn over the rows around it.
            if [.nonspacingMark, .spacingMark, .enclosingMark].contains(category) {
                marks += 1
                if marks > TerminalText.marks { continue }
            } else { marks = 0 }
            switch category {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                space = !result.isEmpty
                continue
            // Direction overrides and other invisible marks could make a title read as something else.
            // The joiners stay: the one inside an emoji, and the two that some scripts write words with.
            case .format where scalar.value != 0x200D && scalar.value != 0x200C: continue
            case .privateUse, .surrogate, .unassigned: continue
            default: break
            }
            if space { result.append(" "); space = false }
            result.unicodeScalars.append(scalar)
            count += 1
            if count >= limit * 8 { break }
        }
        guard result.count > limit else { return result }
        return String(result.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

extension TerminalText {
    /// A line a program wrote to its standard error, as plain text: its escape sequences (colours, the cursor's and the
    /// mouse's modes, titles) and other control and invisible characters out, cut to `limit`. The launcher's banner is
    /// coloured, and a start that failed showed its codes over the card (QA round 6, S6). Empty when nothing of it is text.
    static func output(_ line: String, limit: Int = 500) -> String {
        let bare = DevServerWatch.plain(line).unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .format: scalar.value == 0x200D || scalar.value == 0x200C
            case .privateUse, .surrogate, .unassigned: false
            default: true
            }
        }
        let text = String(String.UnicodeScalarView(bare)).trimmingCharacters(in: .whitespaces)
        return text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }
}

/// What a program says when it asks for attention with a notification escape. Like a title, the
/// text is the program's own and is only ever shown as plain text.
enum TerminalNote {
    static let limit = 160
    /// OSC 9 carries a body alone. OSC 777 carries a title as well, which is usually the program's name.
    static func text(title: String, body: String) -> String {
        let body = TerminalText.plain(body, limit: limit)
        return body.isEmpty ? TerminalText.plain(title, limit: limit) : body
    }
    /// OSC 99, as kitty defines it: `metadata ; text`. A notification comes in parts. The title and
    /// the body are text, and a part is the title unless it says otherwise. Encoded text is left alone, and is empty here.
    /// Nil for what is no notification: a part without text, and the other parts, such as the question whether a terminal
    /// shows notifications at all, which OpenCode asks as it starts.
    static func kitty(_ payload: [UInt8]) -> String? {
        guard let cut = payload.firstIndex(of: 0x3B) else { return nil }
        let fields = String(decoding: payload[..<cut], as: UTF8.self).split(separator: ":")
        let part = fields.first { $0.hasPrefix("p=") } ?? "p=title"
        guard ["p=title", "p=body"].contains(part), cut + 1 < payload.endIndex else { return nil }
        guard !fields.contains("e=1") else { return "" }
        return TerminalText.plain(String(decoding: payload[(cut + 1)...].prefix(4096), as: UTF8.self), limit: limit)
    }
}

/// Why a chat asks for the person, in words for a notification and for the chat's row.
struct ChatCall: Equatable, Sendable {
    /// What happened.
    var headline = ChatCall.waiting
    /// What the program said about it, cleaned up. Empty when it only rang the bell.
    var text = ""
    /// The chat stopped by itself: a turn that ended in an error, or a program that quit with one or was
    /// killed. It needs the person as a waiting chat does, and says why rather than what it waits for.
    var stopped = false
    /// The chat may be going in circles (see `StuckWatch`). It needs the person as a waiting chat does.
    var stuck = false
    /// The headline begins with a command, which is written as it is typed wherever a line begins with it.
    var command = false
    /// Whose words the headlines are in, until a chat says which program runs in it.
    static let program = "Claude Code"
    private static let waits = " is waiting for you"
    static let waiting = program + waits
    static let done = ChatCall(headline: program + " is done")
    /// A turn that ended in an error, when nothing says which.
    static let failed = ChatCall(headline: program + " stopped with an error", stopped: true)
    /// A turn that ended in an error, with the error's own first line.
    static func stopped(_ reason: String) -> ChatCall { ChatCall(headline: program + " stopped", text: reason, stopped: true) }
    /// A turn or a start that failed because the harness is not signed in (`ChatProblem.signsIn`), with its words.
    static func signIn(_ reason: String) -> ChatCall { ChatCall(headline: program + " needs you to sign in", text: reason, stopped: true) }
    /// How a turn ended, once the newest record has been read: the error it ended in, if any.
    static func turn(failed: Bool, reason: String?) -> ChatCall {
        if let reason, !reason.isEmpty { return ChatProblem.signsIn(reason) ? signIn(reason) : stopped(reason) }
        return failed ? .failed : .done
    }
    /// One line that says the most: the program's own words when it gave any, and for a stop, why. The mark beside
    /// it says that it is a stop.
    var line: String { text.isEmpty ? headline : text }
    /// A bell says nothing more than that something happened.
    var plain: Bool { text.isEmpty && headline.hasSuffix(ChatCall.waits) }
    /// The turn's engine did not answer.
    var unanswered: Bool { stopped && TurnError.cause(of: text) == .connection }
    /// The same call, with the chat's engine by its name in what stopped it (see `TurnError.named`).
    func on(_ engine: String?) -> ChatCall {
        guard stopped else { return self }
        var next = self
        next.text = TurnError.named(text, engine: engine)
        return next
    }
    /// The same call, said of the program that runs in the chat.
    func said(of name: String) -> ChatCall {
        guard name != ChatCall.program, headline.hasPrefix(ChatCall.program) else { return self }
        return ChatCall(headline: name + headline.dropFirst(ChatCall.program.count), text: text, stopped: stopped, stuck: stuck)
    }
}

/// What a program reports about itself through the terminal (OSC 7501, the program status protocol).
/// Claude Code says when it works, when it has finished, and when it waits for an answer.
enum ChatActivity: Equatable, Sendable {
    /// `failed` is the protocol's `error`: the program says that what it did ended in one.
    case idle, working, done, failed
    /// It cannot go on without the person: a permission, a question, a sign-in.
    case waiting(ChatCall)

    /// One report, as the terminal hands it over. `state` and `kind` are the protocol's own words.
    struct Report: Equatable, Sendable {
        var id = ""
        var state: String
        var kind: String?
        var message: String?
    }
    /// A program may report on several things it runs, such as agents. A chat waits when any of
    /// them does, works when any of them does, and otherwise is what the program itself says.
    static func of(_ reports: [Report]) -> ChatActivity? {
        if let blocked = reports.first(where: { $0.state == "blocked" && $0.id.isEmpty })
            ?? reports.first(where: { $0.state == "blocked" }) {
            return .waiting(call(kind: blocked.kind, message: blocked.message))
        }
        if reports.contains(where: { $0.state == "working" }) { return .working }
        switch (reports.first(where: \.id.isEmpty) ?? reports.first)?.state {
        case "idle": return .idle
        case "done": return .done
        case "error": return .failed
        default: return nil
        }
    }
    /// Why a turn stopped, in the words of the report that said so, as the app says a server's error. Nil when it gave none.
    static func reason(_ reports: [Report]) -> String? {
        guard let failed = reports.first(where: { $0.state == "error" && $0.id.isEmpty }) ?? reports.first(where: { $0.state == "error" }),
              let message = failed.message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return TurnError.describe(message) ?? TerminalText.plain(message, limit: TurnError.limit)
    }
    /// Claude Code's own words stay as they are: "approve Bash: …", "answer: …".
    static func call(kind: String?, message: String?) -> ChatCall {
        let text = TerminalText.plain(message ?? "", limit: TerminalNote.limit)
        switch kind {
        case "permission": return ChatCall(headline: ChatCall.program + " asks for permission", text: text)
        case "question": return ChatCall(headline: ChatCall.program + " has a question", text: text)
        case "auth": return ChatCall(headline: ChatCall.program + " needs you to sign in", text: text)
        default: return ChatCall(text: text)
        }
    }
}

/// Files and folders dropped on the terminal are typed as paths, written as Terminal.app writes them.
enum DroppedPaths {
    private static let plain = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+=:,./-")
    /// A backslash goes before every ASCII character that a shell could read as something else.
    static func quoted(_ path: String) -> String {
        var result = ""
        for scalar in path.unicodeScalars {
            if scalar.isASCII && !plain.contains(scalar) { result.append("\\") }
            result.unicodeScalars.append(scalar)
        }
        return result
    }
    /// A name that can be typed as it is. A control character or a line break would be acted on by
    /// the terminal, and a mark that turns the direction of the text makes a path read as another one.
    /// Other invisible characters are part of ordinary names, such as the joiner inside an emoji.
    static func typable(_ path: String) -> Bool {
        !path.isEmpty && !path.unicodeScalars.contains {
            [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) || $0.properties.isBidiControl
        }
    }
    /// The paths with a space after each, so that the next word can follow. A name that cannot be
    /// typed safely is left out.
    static func text(_ urls: [URL]) -> String {
        urls.filter(\.isFileURL).map(\.path).filter(typable).map { quoted($0) + " " }.joined()
    }
}

enum TerminalKeys {
    /// Shift+Return is a new line in Claude Code's prompt. A program that has switched on the kitty
    /// keyboard protocol is told about the Shift key by the terminal. For any other, the app sends a
    /// line feed, which Claude Code takes as a new line in every terminal.
    static func lineFeed(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, enhanced: Bool, composing: Bool) -> Bool {
        [36, 76].contains(keyCode) && !enhanced && !composing
            && modifiers.intersection([.shift, .control, .option, .command]) == .shift
    }
    /// Return, or Enter on the keypad, alone: the key that sends what the person wrote to the program. With Shift,
    /// Option or Control it makes a new line in the harnesses' prompts instead, and while an input method composes
    /// it is the input method's. The key is what counts, not the bytes: a program with the kitty keyboard protocol
    /// gets `ESC [13u` for it, and the bytes that do reach a program also come from pastes and the terminal's replies.
    static func submits(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        [36, 76].contains(keyCode) && !composing && modifiers.intersection([.shift, .control, .option, .command]).isEmpty
    }
}

/// The keys that SwiftTerm keeps for itself, or that need more than being passed on.
extension TerminalKeys {
    /// ⌥⌘O. SwiftTerm makes Option its Meta key with it and shows nothing of that: on a Slovenian keyboard and many
    /// others @ [ ] { } \ | could not be typed any more, until the same keys were pressed again. The chat keeps it.
    static func switchesOption(_ characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.isSuperset(of: [.option, .command]) && characters?.lowercased() == "o"
    }
    /// Ctrl+Tab, with Shift or without.
    static func tabs(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        keyCode == 48 && modifiers.intersection([.control, .option, .command]) == .control
    }
    /// Ctrl+Z, by its letter: Z is elsewhere on a QWERTZ keyboard.
    static func suspends(_ characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.intersection([.shift, .control, .option, .command]) == .control && characters?.lowercased() == "z"
    }
}

/// What a program leaves switched on when it is killed, and what switches it off again. The text in
/// the terminal stays, so that the chat can be read, selected and copied under the bar that says it ended.
enum TerminalReset {
    /// Mouse reporting and its encodings, focus reports and bracketed paste.
    static let modes = [9, 1000, 1002, 1003, 1004, 1005, 1006, 1015, 1016, 2004]
    /// What to feed the terminal. `alternate`: the program was on the other screen, which has no scrollback.
    static func sequence(alternate: Bool) -> String {
        let csi = "\u{1B}["
        // A synchronized update that was never closed holds the display, so it is closed first.
        var parts = [csi + "?2026l"]
        // The kitty keyboard protocol is kept for each screen. Taking back more than was asked for clears it.
        if alternate { parts += [csi + "<99u", csi + "?1049l"] }
        parts.append(csi + "<99u")
        parts += modes.map { csi + "?\($0)l" }
        parts.append(csi + "?25h")
        return parts.joined()
    }
}

enum TerminalFont {
    static let sizes = 10 ... 24
    static let standard = 13
    /// The family that stands for the system's monospaced font. The settings file is empty then.
    static let system = ""
    static func clamped(_ size: Int) -> Int { min(max(size, sizes.lowerBound), sizes.upperBound) }
    /// The font of a family at a size. A family that is not installed, or whose letters are not all
    /// one width, gives way to the system's monospaced font: a terminal is a grid.
    static func font(_ size: Int, family: String = system) -> NSFont {
        let points = CGFloat(clamped(size))
        return named(family, points) ?? .monospacedSystemFont(ofSize: points, weight: .regular)
    }
    private static func named(_ family: String, _ points: CGFloat) -> NSFont? {
        guard !family.isEmpty, !family.hasPrefix("."),
              let font = NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: family]), size: points),
              // Asked for a family it does not have, the system answers with another font.
              font.familyName?.caseInsensitiveCompare(family) == .orderedSame, fixed(font) else { return nil }
        return font
    }
    /// Whether a font has Latin letters that are all one width. Some fonts made for terminals do not say
    /// that they are fixed pitch, and some that say so hold only symbols, so the letters themselves are asked.
    static func fixed(_ font: NSFont) -> Bool {
        let characters = Array("iM0 ".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count) else { return false }
        var advances = [CGSize](repeating: .zero, count: glyphs.count)
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
        return advances[0].width > 0 && advances.allSatisfy { abs($0.width - advances[0].width) < 0.01 }
    }
    /// Whether a family can be the terminal's font on this Mac. The system's own always can.
    static func usable(_ family: String) -> Bool { family == system || named(family, CGFloat(standard)) != nil }
    /// The installed families a terminal can use, in the order of their names.
    static func families() -> [String] {
        (CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).filter { named($0, CGFloat(standard)) != nil }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}
