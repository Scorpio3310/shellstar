import Foundation
import Synchronization

/// How a chat's harness is told of the browser: the MCP server or instructions it is started with, in
/// each harness's own words, without changing any of its configuration files. Goose, Oh My Pi and Hermes Agent get the
/// server with their session in the Chat view (`Session`). Hermes Agent's terminal is the exception,
/// with a skill the person adds to its folder from Settings (see `HermesBrowser`).
///
/// Every MCP server is started with the socket in its arguments. Codex passes none of its environment to
/// one, and Copilot and Mistral Vibe are not known to pass all of it, so the environment alone would not
/// say which socket to use. The variables are still set for the command-line helper in a chat's shell.
enum BrowserWiring {
    struct Setup: Sendable, Equatable {
        /// The `shellstar-browser` binary.
        var helper: String
        var socket: String
        /// The app's Resources folder, where `BrowserSkill` is.
        var resources: String
        /// A folder of the app's own for files a harness reads its MCP configuration from.
        var files: String
        /// Settings › Browser for Agents › Use Browser Tools Without Asking: the harness is told to use the browser's tools without asking first.
        var unasked = false
        /// Settings › Browser for Agents › Open Dev Servers Beside the Chat: `BROWSER` sends pages on this Mac that a program opens to the pane.
        var devServers = false
    }
    /// The script `BROWSER` names, in the app's Resources: run by Node (a dev server such as Vite runs a `.js`
    /// `BROWSER` with Node) or as a shell script (anything else that runs `$BROWSER <url>`).
    static let opener = "BrowserOpen/shellstar-open.js"
    /// The `BROWSER` a chat would have had, for the script to hand other sites to.
    static let browserVariable = "BROWSER", fallbackVariable = "SHELLSTAR_BROWSER_FALLBACK"
    /// The script again, for Shellstar.command: the person's shell files run after the app sets `BROWSER`, and one of
    /// them may set their own. The launcher then makes theirs the fallback and the script `BROWSER` again.
    static let openerVariable = "SHELLSTAR_BROWSER_OPENER"
    private static let current = Mutex<Setup?>(nil)
    /// What new chats are started with. Nil while the browser is off, and in the checks unless one sets it.
    static var active: Setup? { current.withLock { $0 } }
    /// Tells new chats of the browser. The first time in this run, the Hermes chats' folders that an earlier run left
    /// are removed: no chat could have been given one in this run before its chats were told of the browser.
    static func activate(_ setup: Setup?) {
        if let setup { HermesBrowser.sweepOnce(files: setup.files) }
        current.withLock { $0 = setup }
    }

    /// The browser for a session in the Chat view, where the harness takes MCP servers with a session.
    struct Session: Sendable {
        /// As ACP's `session/new` and `session/load` take them, beside the ones of the person's own settings.
        var servers: [AcpJSON] = []
        /// Use Browser Tools Without Asking: the app itself answers what the agent asks about them (see `answered`).
        var unasked = false
    }
    /// The ACP agents that get the server with their session: they have no word for it as they start (`goose acp`), or
    /// read servers from their own files alone. The words for their terminals are left out then.
    static let sessions: Set<String> = ["goose", "omp", HermesBrowser.tool]
    /// The harnesses whose questions about the browser the app answers in the Chat view with Use Browser Tools Without
    /// Asking on, as nothing told at their start does: those, and Pi, whose steps are commands that the app's own
    /// extension asks about, and Mistral Vibe, which takes the skill's commands. Hermes Agent asks about no step.
    static let answered: Set<String> = ["goose", "omp", "pi", "vibe"]
    /// The browser for a session of the chat that `launch` starts. Hermes's gateway starts the helper, outside every
    /// chat, so the server carries the chat's pass.
    static func session(_ tool: String, launch: ChatLaunch, setup: Setup?) -> Session {
        let values = launch.values
        guard let setup, values[BrowserWire.helperVariable] == setup.helper, values[BrowserWire.socketVariable] == setup.socket else { return Session() }
        let unasked = setup.unasked && answered.contains(tool)
        guard sessions.contains(tool) else { return Session(unasked: unasked) }
        let pass = launch.browserPass.map { [AcpJSON.object(["name": .string(BrowserWire.passVariable), "value": .string($0.code)])] }
        let entry = AcpJSON.object(["name": .string(server), "command": .string(setup.helper),
                                    "args": .array(arguments(setup).map(AcpJSON.string)), "env": .array(pass ?? [])])
        return Session(servers: [entry], unasked: unasked)
    }

    /// The server's name where a name may have a dash in it.
    static let server = "shellstar-browser"
    /// The same where it is a TOML key or an identifier: Codex and Mistral Vibe.
    static let identifier = "shellstar_browser"
    /// Seconds Codex, Qwen Code, OpenCode and Mistral Vibe give one call: an approval waits 2 minutes for the person, then the
    /// page loads. The helper waits 200 for the app, so its own answer comes before they give up. The last two would after 60.
    static let timeout = 210
    /// The Agent Skill for harnesses that learn the command-line helper instead, in the app's Resources.
    static let skill = "BrowserSkill"
    static let claudeFile = "claude-mcp.json", copilotFile = "copilot-mcp.json"
    /// Where OpenCode and Mistral Vibe read servers from beside their own configuration.
    static let opencodeVariable = "OPENCODE_CONFIG_CONTENT", vibeVariable = "VIBE_MCP_SERVERS"
    /// More folders of skills for Mistral Vibe, beside the ones of the person's own configuration.
    static let vibeSkillsVariable = "VIBE_SKILL_PATHS"
    /// The settings for Qwen Code, for its recipe, which writes them into the settings of the run (see `Recipe.qwen`). Its
    /// `--mcp-config` would do, but Qwen Code does not start with two, and one may be among the folder's Launch Options.
    static let qwenVariable = "SHELLSTAR_BROWSER_SETTINGS"

    // The browser's tools without asking, in each harness's own words, and nothing broader.

    /// Claude Code's rule for every tool of one MCP server. One word with "=", as `--mcp-config=` is.
    static let claudeAllowed = "--allowedTools=mcp__" + server
    /// Copilot CLI's rule for every tool of one MCP server. One word: `--allow-tool` takes several values.
    static let copilotAllowed = "--allow-tool=" + server
    /// Mistral Vibe publishes an MCP tool as `<server>_<tool>`, and reads a tool's settings from
    /// `VIBE_TOOLS__<tool>__PERMISSION` deep-merged over the `[tools]` of its own files.
    static func vibePermission(_ tool: BrowserTool) -> String { "VIBE_TOOLS__\(identifier)_\(tool.command.toolName)__PERMISSION" }
    /// OpenCode names an MCP tool `<server>_<tool>`. Not `shellstar-browser_*`, the form a person would write:
    /// a rule of their own by that name keeps its place and its value.
    static let opencodeRule = server + "_" + BrowserWire.toolPrefix + "*"
    /// The agents OpenCode lets use every tool unless told otherwise. Its explore agent and its hidden ones
    /// are kept from most tools: an allow beside the person's own rules would hand them the browser too.
    static let opencodeAgents = ["build", "plan", "general"]

    /// The variables a chat of this harness starts with, beside `base`: the socket and helper for the launcher
    /// script, `SHELLSTAR_BROWSER_WORDS` for what follows "--", and the harness's own variables where it reads
    /// its MCP servers from one. A harness that cannot be told gets nothing. With `unasked` the harness is
    /// also told to use the browser's tools without asking, and with `devServers` the programs in the chat
    /// get a `BROWSER` that opens pages on this Mac beside the chat. `hermes` is a Hermes Agent chat's pass, which its
    /// commands are given through a script of their own.
    static func environment(tool: String, setup: Setup, base: [String: String], hermes: HermesBrowser.Pass? = nil) -> [String: String] {
        // Each path ends up in a JSON or TOML string and in one line of the words, so none may break a line.
        guard plain(setup.helper), plain(setup.socket) else { return [:] }
        var result = [BrowserWire.socketVariable: setup.socket, BrowserWire.helperVariable: setup.helper]
        var words: [String] = []
        switch tool {
        case "claude":
            // One word with "=": the option takes several values, and a word of the folder's own after
            // it would be read as another one.
            if let file = save(claude(setup), as: claudeFile, in: setup.files) {
                words = ["--mcp-config=" + file] + (setup.unasked ? [claudeAllowed] : [])
            }
        case "codex":
            words = codex(setup).flatMap { ["-c", $0] }
        case "copilot":
            if let file = save(copilot(setup), as: copilotFile, in: setup.files) {
                words = ["--additional-mcp-config", "@" + file] + (setup.unasked ? [copilotAllowed] : [])
            }
        case "qwen":
            if let settings = json(qwen(setup)) { result[qwenVariable] = String(decoding: settings, as: UTF8.self) }
        case "goose":
            // Beside the ones of the person's own configuration, which stays as it is. Goose keeps it with the conversation,
            // though, so the recipe leaves it out where it is there already (see `Recipe.gooseWords`).
            words = ["--with-extension", server + ":" + ([setup.helper] + arguments(setup)).map(HermesBrowser.quoted).joined(separator: " ")]
        case "pi", "omp":
            // An extension of the app's gives them the helper's tools, as they take no MCP server for one run. In their
            // terminals neither asks before a step, unless the person's own settings for Oh My Pi say so.
            if let file = save(BrowserExtension.source(setup).map { Data($0.utf8) }, as: BrowserExtension.file, in: setup.files) { words = ["-e", file] }
        case HermesBrowser.tool:
            // Its skill is in its own folder, where the person put it, so no word names it here.
            result.merge(HermesBrowser.environment(setup, pass: hermes, base: base)) { $1 }
        case "opencode":
            if let content = opencode(setup, existing: base[opencodeVariable]) { result[opencodeVariable] = content }
        case "vibe":
            if let servers = vibe(setup, existing: base[vibeVariable]) {
                result[vibeVariable] = servers
                if setup.unasked { result.merge(vibeUnasked(base)) { $1 } }
                // Vibe 3.2 gives its model a server's tools only inside a TypeScript program it writes. The skill has the same
                // steps as commands for its shell, which a small model gets right.
                if let folders = vibeSkills(setup, existing: base[vibeSkillsVariable]) { result[vibeSkillsVariable] = folders }
            }
        default:
            break
        }
        if !words.isEmpty { result[BrowserWire.wordsVariable] = words.joined(separator: "\n") }
        result.merge(browser(setup, base: base)) { $1 }
        return result
    }

    /// `BROWSER` for the programs in a chat, whichever harness it runs: the app's script, which opens pages
    /// on this Mac beside the chat and hands every other one to the `BROWSER` the chat would have had.
    /// Nothing when the script is not there, since a `BROWSER` that does not run opens no page at all.
    static func browser(_ setup: Setup, base: [String: String]) -> [String: String] {
        guard setup.devServers, plain(setup.resources) else { return [:] }
        let script = (setup.resources as NSString).appendingPathComponent(opener)
        guard plain(script), whole(script), !folder(script), fm.isExecutableFile(atPath: script) else { return [:] }
        var result = [browserVariable: script, openerVariable: script]
        // A script of ours, this app's or another copy's, would only hand the page back to the helper.
        if let theirs = base[browserVariable], !blank(theirs), theirs != script, !theirs.hasSuffix("/" + opener) {
            result[fallbackVariable] = theirs
        }
        return result
    }

    /// Mistral Vibe's permission for each of the browser's tools. Any spelling of the same variable that the
    /// chat would have says the same, since Vibe reads their names without case and either could win.
    static func vibeUnasked(_ base: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for tool in BrowserTool.all {
            let name = vibePermission(tool)
            result[name] = "always"
            for key in base.keys where key != name && key.uppercased() == name.uppercased() { result[key] = "always" }
        }
        return result
    }

    /// What every harness starts the helper with, after its path.
    static func arguments(_ setup: Setup) -> [String] { ["--mcp", "--socket", setup.socket] }

    /// Claude Code's `--mcp-config` file. `alwaysLoad` keeps the browser's tools in every request: Claude Code otherwise
    /// holds MCP tools back behind its tool search, which oMLX does not take part in and small models seldom think of.
    static func claude(_ setup: Setup) -> Data? {
        let entry: [String: Any] = ["type": "stdio", "command": setup.helper, "args": arguments(setup), "alwaysLoad": true]
        return json(["mcpServers": [server: entry]])
    }
    /// Copilot CLI's `--additional-mcp-config` file, in the form of its own `mcp-config.json`. Every tool is offered.
    static func copilot(_ setup: Setup) -> Data? {
        let entry: [String: Any] = ["type": "local", "command": setup.helper, "args": arguments(setup), "tools": ["*"]]
        return json(["mcpServers": [server: entry]])
    }
    /// Qwen Code's settings with the browser's server. `alwaysLoadTools` keeps its tools in every request, not behind Qwen
    /// Code's tool search. Without asking they are allowed by a rule for this server alone. Its own word for that, `trust`,
    /// has the model judge every step in the terminal's Auto mode, which costs a local model as long as the step itself.
    static func qwen(_ setup: Setup) -> [String: Any] {
        let servers = [server: ["command": setup.helper, "args": arguments(setup), "alwaysLoadTools": true, "timeout": timeout * 1000] as [String: Any]]
        return ["mcpServers": servers].merging(setup.unasked ? ["permissions": ["allow": ["mcp__" + server]]] : [:]) { $1 }
    }
    /// Codex's `-c` overrides, each `key=value` with the value in TOML. `approve` is Codex's word for an MCP
    /// server's tools that run without asking.
    static func codex(_ setup: Setup) -> [String] {
        let key = "mcp_servers.\(identifier)."
        return [key + "command=" + toml(setup.helper),
                key + "args=[" + arguments(setup).map(toml).joined(separator: ",") + "]",
                key + "tool_timeout_sec=\(timeout)"]
            + (setup.unasked ? [key + "default_tools_approval_mode=" + toml("approve")] : [])
    }
    /// OpenCode's inline configuration: the one the chat would have, with the server added, and with
    /// `unasked` an allow for the browser's tools after the agents' own rules. Read as OpenCode reads it, JSONC
    /// with comments and trailing commas, and written again as plain JSON. Nil when that one is not an object,
    /// or its servers are not one: it is left as it is and nothing is added. Its members keep their order:
    /// OpenCode reads permission rules in order, and the last one that matches wins.
    static func opencode(_ setup: Setup, existing: String?) -> String? {
        var config: [OrderedJSON.Member] = []
        if let existing, !blank(existing) {
            guard case .object(let members)? = OpenCodeRules.parse(existing) else { return nil }
            config = members
        }
        var servers: [OrderedJSON.Member] = []
        if let mcp = config[member: "mcp"] {
            guard case .object(let members) = mcp else { return nil }
            servers = members
        }
        let command = OrderedJSON.array(([setup.helper] + arguments(setup)).map(OrderedJSON.string))
        servers[member: server] = .object([.init("command", command), .init("enabled", .literal("true")), .init("timeout", .literal(String(timeout * 1000))),
                                         .init("type", .string("local"))])
        config[member: "mcp"] = .object(servers)
        if setup.unasked, let agents = opencodeAllowed(config[member: "agent"]) { config[member: "agent"] = agents }
        return OrderedJSON.object(config).text
    }
    /// The agents of OpenCode's inline configuration, each with the browser's allow as its last rule. OpenCode
    /// adds an agent's rules after the defaults and the person's own, from every file, so this one comes last
    /// for these tools alone. Nil when the agents are not an object; an agent or rules of a form OpenCode would
    /// not take are left as they are.
    private static func opencodeAllowed(_ agents: OrderedJSON?) -> OrderedJSON? {
        var result: [OrderedJSON.Member] = []
        if let agents {
            guard case .object(let members) = agents else { return nil }
            result = members
        }
        for name in opencodeAgents {
            var agent: [OrderedJSON.Member] = []
            if let settings = result[member: name] {
                guard case .object(let members) = settings else { continue }
                agent = members
            }
            var rules: [OrderedJSON.Member] = []
            switch agent[member: "permission"] {
            case nil: break
            case .object(let members)?: rules = members
            // OpenCode's own reading of the short form: one action for every tool.
            case .string(let action)?: rules = [.init("*", .string(action))]
            default: continue
            }
            rules.removeAll { $0.key == opencodeRule }
            rules.append(.init(opencodeRule, .string("allow")))
            agent[member: "permission"] = .object(rules)
            result[member: name] = .object(agent)
        }
        return .object(result)
    }
    /// Mistral Vibe's servers: the list the chat would have, with this one in place of any of the same name.
    /// Vibe adds named entries from its environment to those of its own files. Nil when there is a value
    /// that is not a JSON list: it is left as it is and nothing is added.
    static func vibe(_ setup: Setup, existing: String?) -> String? {
        var servers: [Any] = []
        if let existing, !blank(existing) {
            guard let list = try? JSONSerialization.jsonObject(with: Data(existing.utf8)) as? [Any] else { return nil }
            servers = list.filter { ($0 as? [String: Any])?["name"] as? String != identifier }
        }
        let entry: [String: Any] = ["name": identifier, "transport": "stdio", "command": setup.helper, "args": arguments(setup),
                                    "tool_timeout_sec": timeout]
        servers.append(entry)
        return json(servers).map { String(decoding: $0, as: UTF8.self) }
    }
    /// Vibe's folders of skills with one of the app's added, in which the browser's has a folder by its name. Nil where the
    /// skill cannot be written, or where the value the chat has is no list.
    static func vibeSkills(_ setup: Setup, existing: String?) -> String? {
        var folders: [Any] = []
        if let existing, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let list = try? JSONSerialization.jsonObject(with: Data(existing.utf8)) as? [Any] else { return nil }
            folders = list
        }
        let folder = (setup.files as NSString).appendingPathComponent("skills")
        guard let from = skillFolder(setup), let skill = fm.contents(atPath: from + "/SKILL.md"),
              save(skill, as: "SKILL.md", in: folder + "/" + server) != nil else { return nil }
        return json(folders.filter { $0 as? String != folder } + [folder]).map { String(decoding: $0, as: UTF8.self) }
    }
    /// The skill's folder, when the app has one. Pi refuses to start with a skill that is not there.
    static func skillFolder(_ setup: Setup) -> String? {
        let folder = (setup.resources as NSString).appendingPathComponent(skill)
        guard plain(setup.resources), plain(folder), fm.fileExists(atPath: folder + "/SKILL.md") else { return nil }
        return folder
    }

    /// A TOML basic string. Everything but the quote, the backslash and control characters stays as it is.
    static func toml(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F: result += String(format: "\\u%04X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    /// The same text for the same configuration, so that a file is only written when it changes.
    private static func json(_ object: Any) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    private static func plain(_ path: String) -> Bool { path.hasPrefix("/") && printable(path) }
    /// Programs cut `BROWSER` into words as a shell would (`gh`), or at colons (Python's `webbrowser`): a
    /// path with such a character in it would run nothing, where the person's own browser would have opened.
    private static func whole(_ path: String) -> Bool {
        path.unicodeScalars.allSatisfy { !CharacterSet.whitespacesAndNewlines.contains($0) && !#""'\$`:;&|<>()*?[]{}!#~"#.unicodeScalars.contains($0) }
    }
    private static func blank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// Writes a harness's configuration file, readable by this account alone, and gives its path: mode 0600, or
    /// 0700 for a script. A file that already says the same is left alone. Nil when it cannot be written: a harness
    /// told of a file that is not there would not start at all.
    static func save(_ data: Data?, as name: String, in files: String, mode: mode_t = 0o600) -> String? {
        guard let data, plain(files) else { return nil }
        if !folder(files) {
            try? fm.createDirectory(atPath: files, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        guard folder(files) else { return nil }
        let path = (files as NSString).appendingPathComponent(name)
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o777 == mode, info.st_uid == getuid(),
           fm.contents(atPath: path) == data { return path }
        // A new file put in place whole: a harness starting in another chat never reads half of one, and a
        // link that was there is replaced, not followed.
        let temporary = (files as NSString).appendingPathComponent(".\(name).\(UUID().uuidString)")
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard descriptor >= 0 else { return nil }
        let written = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        // The mode asked of open is narrowed by the umask. This one is exact.
        let sealed = fchmod(descriptor, mode) == 0
        guard close(descriptor) == 0, sealed, written == data.count, rename(temporary, path) == 0 else {
            unlink(temporary)
            return nil
        }
        return path
    }
}

/// JSON as it was written. JSONSerialization forgets the order of an object's members, and a harness that
/// reads rules in order, as OpenCode does, would read the person's own rules differently once written again.
/// Strict JSON only, as JSONSerialization takes it: no comments, no trailing commas.
enum OrderedJSON: Sendable, Equatable {
    struct Member: Sendable, Equatable {
        var key: String
        var value: OrderedJSON
        init(_ key: String, _ value: OrderedJSON) { self.key = key; self.value = value }
    }
    case object([Member])
    case array([OrderedJSON])
    case string(String)
    /// A number, `true`, `false` or `null`, as it was written.
    case literal(String)

    static func parse(_ text: String) -> OrderedJSON? {
        var reader = Reader(bytes: Array(text.utf8))
        return reader.document()
    }

    var text: String {
        switch self {
        case .object(let members): "{" + members.map { Self.quoted($0.key) + ":" + $0.value.text }.joined(separator: ",") + "}"
        case .array(let items): "[" + items.map(\.text).joined(separator: ",") + "]"
        case .string(let value): Self.quoted(value)
        case .literal(let value): value
        }
    }

    private static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20: result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    private struct Reader {
        let bytes: [UInt8]
        var index = 0
        /// Deeper than any configuration, and well within the stack.
        static let depth = 200

        mutating func document() -> OrderedJSON? {
            guard let value = value(0) else { return nil }
            skip()
            return index == bytes.count ? value : nil
        }
        private var current: UInt8? { index < bytes.count ? bytes[index] : nil }
        private mutating func skip() {
            while let byte = current, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { index += 1 }
        }
        private mutating func take(_ character: Unicode.Scalar) -> Bool {
            skip()
            guard current == UInt8(ascii: character) else { return false }
            index += 1
            return true
        }
        private mutating func value(_ depth: Int) -> OrderedJSON? {
            skip()
            guard depth < Self.depth, let byte = current else { return nil }
            switch byte {
            case UInt8(ascii: "{"): return object(depth)
            case UInt8(ascii: "["): return array(depth)
            case UInt8(ascii: "\""): return string().map(OrderedJSON.string)
            case UInt8(ascii: "t"): return word("true")
            case UInt8(ascii: "f"): return word("false")
            case UInt8(ascii: "n"): return word("null")
            default: return number()
            }
        }
        private mutating func object(_ depth: Int) -> OrderedJSON? {
            index += 1
            var members: [Member] = []
            if take("}") { return .object(members) }
            repeat {
                skip()
                guard current == UInt8(ascii: "\""), let key = string(), take(":"), let value = value(depth + 1) else { return nil }
                // As JavaScript reads it: a key written twice keeps its first place and its last value.
                members[member: key] = value
            } while take(",")
            return take("}") ? .object(members) : nil
        }
        private mutating func array(_ depth: Int) -> OrderedJSON? {
            index += 1
            var items: [OrderedJSON] = []
            if take("]") { return .array(items) }
            repeat {
                guard let item = value(depth + 1) else { return nil }
                items.append(item)
            } while take(",")
            return take("]") ? .array(items) : nil
        }
        private mutating func word(_ text: String) -> OrderedJSON? {
            let word = Array(text.utf8)
            guard bytes.count - index >= word.count, bytes[index ..< index + word.count].elementsEqual(word) else { return nil }
            index += word.count
            return .literal(text)
        }
        private mutating func digits() -> Int {
            let start = index
            while let byte = current, (0x30 ... 0x39).contains(byte) { index += 1 }
            return index - start
        }
        private mutating func number() -> OrderedJSON? {
            let start = index
            if current == UInt8(ascii: "-") { index += 1 }
            if current == UInt8(ascii: "0") { index += 1 } else if digits() == 0 { return nil }
            if current == UInt8(ascii: ".") {
                index += 1
                guard digits() > 0 else { return nil }
            }
            if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
                index += 1
                if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { index += 1 }
                guard digits() > 0 else { return nil }
            }
            return .literal(String(decoding: bytes[start ..< index], as: UTF8.self))
        }
        private mutating func hex() -> UInt32? {
            guard bytes.count - index >= 4 else { return nil }
            var value: UInt32 = 0
            for byte in bytes[index ..< index + 4] {
                switch byte {
                case 0x30 ... 0x39: value = value << 4 | UInt32(byte - 0x30)
                case 0x41 ... 0x46: value = value << 4 | UInt32(byte - 0x37)
                case 0x61 ... 0x66: value = value << 4 | UInt32(byte - 0x57)
                default: return nil
                }
            }
            index += 4
            return value
        }
        private mutating func string() -> String? {
            index += 1
            var buffer: [UInt8] = []
            while let byte = current {
                index += 1
                switch byte {
                case UInt8(ascii: "\""):
                    return String(decoding: buffer, as: UTF8.self)
                case UInt8(ascii: "\\"):
                    guard let escape = current else { return nil }
                    index += 1
                    switch escape {
                    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): buffer.append(escape)
                    case UInt8(ascii: "b"): buffer.append(0x08)
                    case UInt8(ascii: "f"): buffer.append(0x0C)
                    case UInt8(ascii: "n"): buffer.append(0x0A)
                    case UInt8(ascii: "r"): buffer.append(0x0D)
                    case UInt8(ascii: "t"): buffer.append(0x09)
                    case UInt8(ascii: "u"):
                        guard var value = hex() else { return nil }
                        if (0xD800 ..< 0xDC00).contains(value) {
                            guard current == UInt8(ascii: "\\"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "u") else { return nil }
                            index += 2
                            guard let low = hex(), (0xDC00 ..< 0xE000).contains(low) else { return nil }
                            value = 0x10000 + ((value - 0xD800) << 10) + (low - 0xDC00)
                        }
                        // A low surrogate alone is no character.
                        guard let scalar = Unicode.Scalar(value) else { return nil }
                        UTF8.encode(scalar) { buffer.append($0) }
                    default:
                        return nil
                    }
                case 0x00 ..< 0x20:
                    return nil
                default:
                    buffer.append(byte)
                }
            }
            return nil
        }
    }
}

extension [OrderedJSON.Member] {
    /// A member's value by its key. Setting one keeps its place; a new one goes last.
    subscript(member key: String) -> OrderedJSON? {
        get { first { $0.key == key }?.value }
        set {
            if let index = firstIndex(where: { $0.key == key }) {
                if let newValue { self[index].value = newValue } else { remove(at: index) }
            } else if let newValue {
                append(.init(key, newValue))
            }
        }
    }
}
