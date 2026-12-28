import Foundation

/// A JSON value as Pi writes it.
typealias PiJSON = ClaudeStreamJSON

/// Pi's RPC mode, `pi --mode rpc` (docs/rpc.md, rpc-commands.md and json.md, Pi 1.10): JSON lines both ways. The app
/// sends commands, each with an id of its own (`{"id","type",…}`), and Pi answers each with a response of the same id
/// (`{"type":"response","command","success","data"|"error"}`). Between them Pi says what its session does in events,
/// the ones its JSON mode writes: `agent_start` … `agent_settled` around a run, `message_*` for each message, of which
/// an assistant's comes in pieces (`message_update`), `tool_execution_*` for each tool call, `compaction_*`,
/// `auto_retry_*`. Its extensions ask through dialogs (`extension_ui_request`), which the app answers with an
/// `extension_ui_response` of the same id; Pi itself asks nothing.
enum PiRpc {
    enum Incoming {
        case response(id: String, command: String, Result<PiJSON, Failure>)
        case event(String, PiJSON)
        /// A dialog of an extension's, or what one shows without asking (`notify`, `setStatus`, …).
        case dialog(PiJSON)
        case unreadable
    }
    struct Failure: Error, Equatable { var message: String }

    static func read(_ line: Data) -> Incoming {
        guard let value = try? JSONDecoder().decode(PiJSON.self, from: ChatJSON.mended(line)), let type = value["type"]?.string else { return .unreadable }
        switch type {
        case "response":
            guard let id = value["id"]?.string else { return .unreadable }
            let command = value["command"]?.string ?? ""
            if value["success"]?.bool == true { return .response(id: id, command: command, .success(value["data"] ?? .null)) }
            return .response(id: id, command: command, .failure(Failure(message: value["error"]?.string ?? "")))
        case "extension_ui_request":
            return .dialog(value)
        default:
            return .event(type, value)
        }
    }

    static func command(_ id: String, _ type: String, _ fields: [String: PiJSON] = [:]) -> Data {
        var members = fields
        members["id"] = .string(id)
        members["type"] = .string(type)
        return Data(PiJSON.object(members).text.utf8)
    }
    /// The answer to a dialog: a choice or words (select, input, editor), yes or no (confirm), or none.
    static func answer(_ dialog: String, value: String) -> Data { reply(dialog, ["value": .string(value)]) }
    static func answer(_ dialog: String, confirmed: Bool) -> Data { reply(dialog, ["confirmed": .bool(confirmed)]) }
    static func cancel(_ dialog: String) -> Data { reply(dialog, ["cancelled": .bool(true)]) }
    private static func reply(_ dialog: String, _ fields: [String: PiJSON]) -> Data {
        var members = fields
        members["type"] = .string("extension_ui_response")
        members["id"] = .string(dialog)
        return Data(PiJSON.object(members).text.utf8)
    }

    // MARK: Messages

    /// The words of a message's content: its text, or its text blocks one after the other.
    static func text(_ content: PiJSON?, separator: String = "") -> String? {
        if let text = content?.string { return text }
        let texts = (content?.array ?? []).compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }
        return texts.isEmpty ? nil : texts.joined(separator: separator)
    }

    /// A reply's tokens: what it read anew, from the cache and wrote, of the model's window.
    static func usage(_ value: PiJSON?, window: Int?) -> ChatUsage? {
        guard let value, let input = value["input"]?.int else { return nil }
        let output = value["output"]?.int ?? 0, read = value["cacheRead"]?.int ?? 0, written = value["cacheWrite"]?.int ?? 0
        // A provider that says nothing until the reply has ended says zeros meanwhile.
        guard input + output + read + written > 0 else { return nil }
        let cost = value["cost"]?["total"]?.double ?? 0
        return ChatUsage(input: input + written, cachedInput: read, output: output, context: input + read + written + output, prompt: input + read + written,
                         window: window, cost: cost > 0 ? cost : nil)
    }

    /// How an assistant's message ended, when that ends the run: "toolUse" goes on with the tools' results.
    static func stop(_ reason: String?, error: String?) -> ChatTurn.Stop? {
        switch reason {
        case "stop": .endTurn
        case "length": .maxTokens
        case "aborted": .cancelled
        case "error": .error(error.flatMap { $0.isEmpty ? nil : $0 })
        default: nil
        }
    }

    // MARK: Tools

    /// Pi's tools (read, bash, edit, write, grep, find, ls) and the ones of its extensions, by what they do.
    static func kind(_ tool: String) -> ChatToolCall.Kind {
        let name = tool.lowercased()
        switch name {
        case "bash", "shell", "exec", "terminal", "run": return .execute
        case "read", "read_file", "view", "cat": return .read
        case "edit", "write", "multi_edit", "multiedit", "apply_patch", "patch", "write_file", "edit_file": return .edit
        case "grep", "find", "ls", "glob", "rg", "search", "list": return .search
        case "fetch", "web_fetch", "webfetch", "web_search", "websearch", "browse": return .fetch
        default: break
        }
        if name.contains("search") || name.contains("grep") { return .search }
        if name.contains("fetch") || name.contains("browser") || name.contains("web") { return .fetch }
        if name.contains("write") || name.contains("edit") { return .edit }
        if name.contains("read") { return .read }
        if name.contains("bash") || name.contains("shell") || name.contains("exec") { return .execute }
        return .other
    }

    /// What the question about a call is headed by. A step in the app's browser fetches no page: it is asked about as in
    /// every other harness, "Allow this?", over the step's own words.
    static func asked(_ tool: String) -> ChatToolCall.Kind { ChatMCPTool.step(tool, input: [:]) == nil ? kind(tool) : .other }

    /// One line about a call: the command, the file, the pattern and where.
    static func title(_ tool: String, input: PiJSON?, folder: String) -> String {
        func field(_ key: String) -> String? { input?[key]?.string.flatMap { $0.isEmpty ? nil : $0 } }
        func place(_ key: String) -> String? { field(key).map { ClaudeStreamTools.relative($0, within: [folder]) } }
        let words: String? = switch tool {
        case "bash": field("command")
        case "read", "edit", "write": place("path")
        case "grep", "find": field("pattern").map { pattern in place("path").map { "\(pattern) in \($0)" } ?? pattern }
        case "ls": place("path") ?? "."
        default: field("url") ?? field("query") ?? field("command") ?? place("path")
        }
        let line = TerminalText.plain(words ?? "", limit: 200)
        if !line.isEmpty { return line }
        let parts = tool.components(separatedBy: "__")
        if parts.count >= 3, parts[0] == "mcp" { return "\(parts[2...].joined(separator: "__")) (\(parts[1]))" }
        return tool
    }

    /// One line about what an approval would let Pi do, and the whole command.
    static func describe(_ tool: String, input: PiJSON?, folder: String) -> (summary: String, detail: String?) {
        let title = self.title(tool, input: input, folder: folder)
        switch kind(tool) {
        case .execute: return ("Run " + title, input?["command"]?.string)
        case .edit: return ((tool == "write" ? "Write " : "Edit ") + title, nil)
        case .fetch: return ("Fetch " + title, nil)
        default: return (title == tool ? "Use \(tool)" : "\(tool): \(title)", nil)
        }
    }

    /// The file a call's path names, as Pi takes it (1.10.0, `dist/utils/paths.js`): odd spaces read as plain ones, an
    /// "@" before it dropped, "~" for the home folder, a file:// address by its path, and relative to the chat's
    /// folder. Nil for a relative path with no folder, and for an address Pi can't read.
    static func file(_ path: String, folder: String, home: String = NSHomeDirectory()) -> String? {
        var given = ""
        for scalar in path.unicodeScalars { given.unicodeScalars.append(oddSpace(scalar) ? " " : scalar) }
        if given.hasPrefix("@") { given.removeFirst() }
        if given == "~" || given.hasPrefix("~/") {
            given = home + given.dropFirst()
        } else if given.hasPrefix("file://") {
            guard let url = URL(string: given), ["", "localhost"].contains(url.host() ?? ""), url.path.hasPrefix("/") else { return nil }
            given = url.path
        }
        guard !given.isEmpty, given.hasPrefix("/") || folder.hasPrefix("/") else { return nil }
        return given.hasPrefix("/") ? given : (folder as NSString).appendingPathComponent(given)
    }

    /// The spaces that Pi reads as plain ones in a path (`UNICODE_SPACES`).
    static func oddSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xA0, 0x2000 ... 0x200A, 0x202F, 0x205F, 0x3000: true
        default: false
        }
    }

    /// What an edit or a write is to change, from its input, before it runs: each of an edit's replacements, or the
    /// file it writes against what the file held. Pi 1.10's edit takes a list of them, earlier ones one pair.
    /// `existed`: whether the file a write names was there as the call began, nil when that is not known; a write over
    /// one whose text is not known (too large, not UTF-8) is no new file.
    static func diffs(_ tool: String, input: PiJSON?, folder: String, previous: String? = nil, existed: Bool? = nil) -> [DiffModel] {
        guard let path = input?["path"]?.string, !path.isEmpty else { return [] }
        let shown = ClaudeStreamTools.relative(path, within: [folder])
        switch tool {
        case "write":
            guard let content = input?["content"]?.string else { return [] }
            return [DiffModel.writing(content, path: shown, previous: previous, existed: existed)]
        case "edit":
            var pairs = (input?["edits"]?.array ?? []).compactMap { edit -> (String, String)? in
                guard let old = edit["oldText"]?.string, let new = edit["newText"]?.string else { return nil }
                return (old, new)
            }
            if pairs.isEmpty, let old = input?["oldText"]?.string, let new = input?["newText"]?.string { pairs = [(old, new)] }
            guard !pairs.isEmpty else { return [] }
            var model = DiffModel(path: shown, numbered: false)
            for (old, new) in pairs { model.hunks += DiffModel.replacing(old, with: new, path: shown).hunks }
            return [model]
        default:
            return []
        }
    }

    /// What an edit changed, from its result: the unified patch Pi writes beside its own numbered diff, with the
    /// file's own line numbers. Nil without one.
    static func diffs(result details: PiJSON?, folder: String) -> [DiffModel]? {
        guard let patch = details?["patch"]?.string, !patch.isEmpty else { return nil }
        let models = DiffModel.parse(patch).map { model -> DiffModel in
            var model = model
            model.path = ClaudeStreamTools.relative(model.path, within: [folder])
            model.oldPath = model.oldPath.map { ClaudeStreamTools.relative($0, within: [folder]) }
            if model.oldPath == model.path { model.oldPath = nil }
            return model
        }
        return models.isEmpty ? nil : models
    }

    /// A tool's result as the card shows it: its text.
    static func output(_ result: PiJSON?) -> String? {
        text(result?["content"], separator: "\n")
    }

    // MARK: Commands

    /// The commands of Pi's terminal that its RPC does not list (dist/core/slash-commands.js, Pi 1.10), as the Chat view
    /// takes them: the ones the engine does with Pi's own requests, the app's panels for others, and the rest only in
    /// the terminal. /thinking is the composer's effort, /new and /quit the app's own.
    static let builtIns: [ChatCommand] = [
        ChatCommand(name: "compact", description: "Manually compact the session context", argumentHint: "[instructions]", kind: .engine),
        ChatCommand(name: "model", description: "Select model", kind: .app(.model)),
        // Pi's /name and /session are the app's Rename and Status panels, which the menu lists under its own names.
        ChatCommand(name: "rename", description: "Set session display name", argumentHint: "[name]", aliases: ["name"], kind: .app(.rename)),
        ChatCommand(name: "status", description: "Show session info and stats", aliases: ["session"], kind: .app(.status)),
        ChatCommand(name: "resume", description: "Resume another session", kind: .app(.resume)),
        ChatCommand(name: "export", description: "Export session to HTML", kind: .engine),
        ChatCommand(name: "tree", description: "Navigate session tree (switch branches)", kind: .terminal),
        ChatCommand(name: "fork", description: "Create a new fork from a previous user message", kind: .terminal),
        ChatCommand(name: "clone", description: "Duplicate the current session at the current position", kind: .terminal),
        ChatCommand(name: "settings", description: "Open settings menu", kind: .terminal),
        ChatCommand(name: "scoped-models", description: "Enable/disable models for Ctrl+P cycling", kind: .terminal),
        ChatCommand(name: "copy", description: "Copy last agent message to clipboard", kind: .terminal),
        ChatCommand(name: "share", description: "Share session via a Radius artifact or a GitHub gist", kind: .terminal),
        ChatCommand(name: "import", description: "Import a JSONL session, preserving its ID and working directory", kind: .terminal),
        ChatCommand(name: "login", description: "Configure provider authentication", argumentHint: "<provider>", kind: .terminal),
        ChatCommand(name: "logout", description: "Remove provider authentication", kind: .terminal),
        ChatCommand(name: "reload", description: "Reload keybindings, extensions, skills, prompts, themes, and context files", kind: .terminal),
        ChatCommand(name: "trust", description: "Save project trust decision for future sessions", kind: .terminal),
        ChatCommand(name: "hotkeys", description: "Show all keyboard shortcuts", kind: .terminal),
        ChatCommand(name: "changelog", description: "Show changelog entries", kind: .terminal),
        ChatCommand(name: "bug", description: "Report a bug to the Pi developers", argumentHint: "<description>", kind: .terminal),
    ]

    /// The commands `get_commands` lists, after the built-ins: its extensions' commands, which Pi runs itself, prompt
    /// templates and skills (`skill:<name>`), which it expands into a prompt. The app's own extension's is left out.
    static func commands(_ list: PiJSON?) -> [ChatCommand] {
        var commands = builtIns, seen = Set(builtIns.map(\.name))
        for item in list?.array ?? [] {
            guard let name = item["name"]?.string, !name.isEmpty, name != PiChat.modeCommand, seen.insert(name).inserted else { continue }
            let info = item["sourceInfo"]
            let source: ChatCommand.Source = info?["source"]?.string == "builtin" ? .builtIn
                : info?["scope"]?.string == "project" ? .project : info?["scope"]?.string == "user" ? .user : .plugin
            let kind: ChatCommand.Kind = switch item["source"]?.string {
            case "prompt": .prompt
            case "skill": .skill
            default: .engine
            }
            let path = info?["path"]?.string.flatMap { $0.hasPrefix("/") ? $0 : nil }
            commands.append(ChatCommand(name: name, description: item["description"]?.string ?? "", kind: kind, source: source, path: path))
        }
        return commands
    }
}

/// What the app adds to Pi in the Chat view: an extension that asks the person before Pi runs a command or changes a
/// file, as the chat's mode says, through the dialogs of Pi's RPC (`extension_ui_request`), which the engine shows as
/// approvals. Pi asks nothing itself, in its terminal or here. The mode is the extension's: it begins in Ask First and
/// takes the chat's with `/shellstar-mode <mode>`, which Pi runs at once, even during a turn, and keeps in no record.
enum PiChat {
    /// The file the extension is written to, in the app's folder of wiring files.
    static let file = "pi-chat.js"
    static let modeCommand = "shellstar-mode"
    /// What the title of the extension's own dialog begins with: the rest is the call's id and tool, as JSON.
    static let approvalTitle = "shellstar-approval "
    /// Why a chat that should ask does not start when Pi runs without the extension: nothing would ask.
    static func missing(_ mode: String) -> ChatSetupProblem {
        ChatSetupProblem(
            title: "Pi can’t start in \(PiChat.modes.first { $0.id == mode }?.name ?? "its mode")",
            words: "Pi started without Shellstar’s extension, which asks before commands and changes in the Chat view, so nothing would ask.",
            advice: "Update Pi and send the message again, open the conversation in Pi’s terminal, or start the chat in Never Ask.")
    }
    /// The answers its dialog offers, by their ids (ACP's kinds of answer).
    static let choices: [ChatApprovalChoice] = [
        ChatApprovalChoice(id: ChatApprovalChoice.Kind.allowOnce.rawValue, label: nil, kind: .allowOnce, option: .once),
        // The app's words for it say what it lets through: every command, for bash (`ChatApprovalWords.what`).
        ChatApprovalChoice(id: ChatApprovalChoice.Kind.allowAlways.rawValue, label: nil, kind: .allowAlways, option: .session),
        ChatApprovalChoice(id: ChatApprovalChoice.Kind.rejectOnce.rawValue, label: nil, kind: .rejectOnce, option: .deny),
    ]

    /// The modes the extension knows, in the menu's order, with the app's mode each comes nearest to.
    static let modes: [ChatModeOption] = [
        ChatModeOption(id: ChatPermission.ask.rawValue, name: "Ask First", description: "Asks before each command and each change of a file", nearest: .ask),
        ChatModeOption(id: ChatPermission.acceptEdits.rawValue, name: "Accept Edits", description: "Changes files in the folder without asking, asks before each command", nearest: .acceptEdits),
        ChatModeOption(id: ChatPermission.plan.rawValue, name: "Read Only", description: "Changes no files, asks before each command", nearest: .plan),
        ChatModeOption(id: ChatPermission.bypass.rawValue, name: "Never Ask", description: "Pi's own way: never asks before it acts", nearest: .bypass),
    ]

    /// The extension's mode for one of the app's: its own, or the nearest it has. Auto asks only before commands.
    static func mode(_ permission: ChatPermission) -> String {
        if modes.contains(where: { $0.id == permission.rawValue }) { return permission.rawValue }
        return permission == .auto ? ChatPermission.acceptEdits.rawValue : ChatPermission.ask.rawValue
    }

    /// The call an approval of the extension's is about, from its dialog's title, and the call that made it when another
    /// tool did (a codemode script's, an extension's subagent). Nil for a dialog of another one.
    static func approval(_ title: String?) -> (call: String, tool: String, parent: String?)? {
        guard let title, title.hasPrefix(approvalTitle), let value = PiJSON.parse(title.dropFirst(approvalTitle.count)),
              let call = value["id"]?.string, !call.isEmpty else { return nil }
        return (call, value["tool"]?.string ?? "", value["parent"]?.string.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Whether Accept Edits lets an edit or write of `input` through without asking, as the extension decides it: the
    /// file, with links followed, is in the chat's folder and none of what runs later there (`kept`). A path as Pi takes
    /// it: an "@" before it dropped, "~" for the home folder, relative to the folder. One that Pi reads in a way of its
    /// own is asked about, wherever it leads (`peculiar`).
    static func editsInside(_ input: PiJSON?, folder: String, home: String = NSHomeDirectory()) -> Bool {
        guard let given = input?["path"]?.string, !peculiar(given), folder.hasPrefix("/"),
              let whole = PiRpc.file(given, folder: folder, home: home) else { return false }
        let file = real(lexical(whole)), top = real(lexical(folder))
        guard file.hasPrefix(top + "/") else { return false }
        let inner = "/" + file.dropFirst(top.count + 1).uppercased().lowercased() + "/"
        return !kept.contains { inner.range(of: "/\($0)/", options: .literal) != nil }
    }
    /// What in a project runs later, or says what may run without asking, so that Accept Edits asks before a change to
    /// it, in any folder of the project: git's hooks, the harnesses' own settings, extensions and skills, among them all
    /// that a folder is not trusted for (`ChatFolderTrust.found`), and an editor's tasks. In small letters: the disk
    /// takes `.GIT` for it, and `ſ` for an s, which only the way over the capitals shows.
    static let kept = [".git", ".husky", ".pi", ".claude", ".codex", ".opencode", ".omp", ".qwen", ".vibe", ".goose", ".hermes", ".agents",
                       ".github/hooks", ".github/copilot", ".github/skills", ".vscode", ".mcp.json", "opencode.json", "opencode.jsonc"]
    /// A path that begins with a scheme, as `file://` does, which Pi follows out of the folder while it looks like a name
    /// in it, or that has a space in it Pi reads as another. The extension has the same rule (`peculiar` there).
    static func peculiar(_ path: String) -> Bool {
        path.range(of: "^@?[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil || path.unicodeScalars.contains(where: PiRpc.oddSpace)
    }
    /// A path with its "." and ".." taken away, as Node's `path.resolve` does, without looking at the disk.
    private static func lexical(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }
    /// The path with its links followed: the whole of it where it exists, else its nearest folder that does, a link
    /// to nowhere by where it points.
    private static func real(_ path: String, depth: Int = 0) -> String {
        if let resolved = realpath(path, nil) { defer { free(resolved) }; return String(cString: resolved) }
        let up = (path as NSString).deletingLastPathComponent
        guard up != path, depth < 40 else { return path }
        if let target = try? fm.destinationOfSymbolicLink(atPath: path) {
            return real(lexical(target.hasPrefix("/") ? target : (up as NSString).appendingPathComponent(target)), depth: depth + 1)
        }
        return (real(up, depth: depth + 1) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// What the extension tells Pi of a call that does not run, because nobody answered or because the person said no. Pi
    /// keeps the words as the call's result.
    static let unanswered = "Stopped before it was allowed.", denied = "The person did not allow this."
    static let source = #"""
    // Shellstar's extension for Pi in its Chat view. Before Pi runs a command or changes a file, it asks you in the Chat
    // view, as the chat's mode says: Ask First asks before both, Accept Edits only before commands and changes outside
    // the chat's folder (or to git's hooks and the harnesses' settings in it), Read Only lets Pi read and asks before
    // commands but changes no file, and Never Ask is Pi's own way. Calls that another tool makes (a codemode script's,
    // a subagent's) are asked about the same way. Only the question goes to Shellstar, on this Mac, and your answer
    // comes back the same way. Pi's terminal does not load it.
    const fs = require("fs"), os = require("os"), path = require("path")
    // A path with its links followed: the whole of it where it exists, else its nearest folder that does, a link to
    // nowhere by where it points.
    function real(file, depth = 0) {
      try { return fs.realpathSync.native(file) } catch {}
      const up = path.dirname(file)
      if (up === file || depth > 40) return file
      try {
        if (fs.lstatSync(file).isSymbolicLink()) return real(path.resolve(up, fs.readlinkSync(file)), depth + 1)
      } catch {}
      return path.join(real(up, depth + 1), path.basename(file))
    }
    // A path Pi reads in a way of its own: one that begins with a scheme (file:// leads out of the folder while it looks
    // like a name in it), or with a space in it that Pi takes for another. It is asked about, wherever it leads.
    const peculiar = /^@?[a-z][a-z0-9+.-]*:|[\u00A0\u2000-\u200A\u202F\u205F\u3000]/i
    // What runs later in a project, or says what may run without asking: a change to it is asked about as well.
    const kept = [\#(kept.map { "\"\($0)\"" }.joined(separator: ", "))]
    // Whether an edit or write changes a file in the chat's folder that is none of those: the path as Pi takes it, with
    // an "@" before it dropped and "~" for the home folder.
    function inside(input, cwd) {
      let given = input && typeof input.path === "string" ? input.path : ""
      if (!given || !cwd || peculiar.test(given)) return false
      if (given.startsWith("@")) given = given.slice(1)
      if (given === "~" || given.startsWith("~/")) given = os.homedir() + given.slice(1)
      const rel = path.relative(real(path.resolve(cwd)), real(path.resolve(cwd, given)))
      if (!rel || rel === ".." || rel.startsWith(".." + path.sep) || path.isAbsolute(rel)) return false
      const inner = "/" + rel.split(path.sep).join("/").toUpperCase().toLowerCase() + "/"
      return !kept.some((name) => inner.includes("/" + name + "/"))
    }
    module.exports = function (pi) {
      const modes = ["ask", "acceptEdits", "plan", "bypass"]
      let mode = "ask"
      // Tools the person allowed for the rest of the chat.
      const allowed = new Set()
      const reading = new Set(["read", "grep", "find", "ls"])
      const writing = new Set(["edit", "write"])
      pi.registerCommand("shellstar-mode", {
        description: "Shellstar: the Chat view's mode",
        handler: async (args) => {
          const next = String(args || "").trim()
          if (modes.includes(next)) mode = next
        },
      })
      pi.on("tool_call", async (event, ctx) => {
        if (mode === "bypass") return
        const name = event.toolName
        if (reading.has(name)) return
        if (writing.has(name) && mode === "plan") return { block: true, reason: "The chat is in Read Only: Pi changes no files in it." }
        if (writing.has(name) && mode === "acceptEdits" && inside(event.input, ctx.cwd)) return
        if (allowed.has(name)) return
        // Nothing can be asked: the call does not run.
        if (!ctx.hasUI || ctx.mode !== "rpc") return { block: true, reason: "Shellstar could not ask about this." }
        const asked = { id: event.toolCallId, tool: name }
        if (event.parentToolCallId) asked.parent = event.parentToolCallId
        const choice = await ctx.ui.select("shellstar-approval " + JSON.stringify(asked), ["allow_once", "allow_always", "reject_once"])
        if (choice === "allow_always") { allowed.add(name); return }
        if (choice === "allow_once") return
        // No answer: the person stopped the turn while it asked.
        if (choice === undefined) return { block: true, reason: "\#(unanswered)" }
        return { block: true, reason: "\#(denied)" }
      })
    }

    """#
}
