import Foundation

/// A project's standing instructions: what every agent should know about it, written once. The shared copy is the
/// folder's AGENTS.md, the one file that ten of the eleven harnesses read; Claude Code reads it beside its CLAUDE.md in
/// the chats the app starts (see `claudeBridge`), and OpenClaw reads its own workspace instead. Nothing here writes a
/// file of the folder: the Instructions sheet writes AGENTS.md when the person presses Save, and nothing else.
/// What each harness reads was measured on the installed versions: see the research, `project-instructions.md`.
enum ProjectInstructions {
    /// The harnesses the sheet lists, in its order, by oMLX's names for them.
    static let harnesses = ["claude", "codex", "opencode", "pi", "omp", "copilot", "qwen", "goose", "hermes", "vibe", "openclaw"]
    /// Those that take instructions for one run, for "Just for Me" (see `InstructionWiring`).
    static let personalHarnesses: Set<String> = ["claude", "codex", "opencode", "pi", "omp", "copilot", "qwen", "goose", "hermes"]
    /// Codex reads this much of a project's files and no more (`project_doc_max_bytes`).
    static let codexLimit = 32 * 1024
    /// The most of a file the app reads or a person writes in the sheet: far more than instructions should be.
    static let largest = 256 * 1024
    /// Claude Code reads AGENTS.md only where no CLAUDE file is, unless its built-in plugin is told to read both. This
    /// is in every `--settings` the app gives it. With CLAUDE.md that imports AGENTS.md, Claude Code reads it once.
    static var claudeBridge: [String: Any] { ["cc-plugin-agents-md@builtin": ["options": ["instructionFiles": "claude-md-and-agents-md"]]] }
    static let claudeBridgeJSON = #""pluginConfigs":{"cc-plugin-agents-md@builtin":{"options":{"instructionFiles":"claude-md-and-agents-md"}}}"#

    /// The folder whose instructions a chat's folder has: a worktree's are its repository's, at the same place in it. So are
    /// its check, whether its chats are kept to it, and the copies of files that they may read (`ChatCopies.place`). So the
    /// folder's word alone is not enough: a `.git` file that came with a download can name any repository on this Mac.
    static func owner(_ path: String) -> String {
        guard let place = Git.place(for: path) else { return path }
        let data = place.data.pathComponents
        // A worktree's data is in <repository>/.git/worktrees/<name>.
        guard data.count > 3, data[data.count - 2] == "worktrees", data[data.count - 3] == ".git", names(place.data, place.top) else { return path }
        let repository = NSString.path(withComponents: Array(data.dropLast(3)))
        // As git's place has it: without the /private that /tmp and /var are links into.
        let inside = String(URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path.dropFirst(place.top.path.count))
        return repository + inside
    }
    /// Whether git's data of a worktree names the folder back: its `gitdir` has the path of the folder's `.git`.
    private static func names(_ data: URL, _ top: URL) -> Bool {
        guard let said = try? String(contentsOf: data.appendingPathComponent("gitdir"), encoding: .utf8) else { return false }
        let back = said.trimmingCharacters(in: .whitespacesAndNewlines)
        return !back.isEmpty && Fence.real(back.hasPrefix("/") ? back : data.path + "/" + back) == Fence.real(top.path + "/.git")
    }

    /// What `tool` makes of the folder's files. `readsClaude`: the person chose to have CLAUDE.md read in every harness
    /// that can (`InstructionWiring`), for a folder that has no AGENTS.md.
    static func reading(_ tool: String, _ files: InstructionFiles, readsClaude: Bool = false) -> InstructionReading {
        if tool == "openclaw" { return InstructionReading(.cannot, "Reads its own workspace only") }
        let agents = files.anyAgents, claude = files.anyClaude, bridged = readsClaude && claude && !agents
        if !agents && !claude && files.override == nil && files.hermes == nil { return InstructionReading(.none, "") }
        let overridden = InstructionReading(.misses, "Reads AGENTS.override.md in place of AGENTS.md")
        switch tool {
        case "claude":
            if agents && claude { return InstructionReading(.bridged, "CLAUDE.md, and AGENTS.md through \(appName)") }
            if agents { return InstructionReading(.reads, "AGENTS.md") }
            return claude ? InstructionReading(.reads, "CLAUDE.md") : InstructionReading(.none, "")
        case "codex":
            if files.override != nil { return overridden }
            if agents {
                return files.agentsBytes > codexLimit ? InstructionReading(.misses, "Reads only the first 32 KB")
                    : InstructionReading(.reads, "AGENTS.md")
            }
            if bridged { return InstructionReading(.bridged, "CLAUDE.md through \(appName)") }
            return claude ? InstructionReading(.misses, "Reads AGENTS.md only") : InstructionReading(.none, "")
        case "pi":
            if files.override != nil { return overridden }
            fallthrough
        case "opencode", "omp":
            if agents { return InstructionReading(.reads, "AGENTS.md") }
            return claude ? InstructionReading(.reads, "CLAUDE.md") : InstructionReading(.none, "")
        case "copilot":
            if agents && claude { return InstructionReading(.reads, "AGENTS.md and CLAUDE.md") }
            if agents { return InstructionReading(.reads, "AGENTS.md") }
            return claude ? InstructionReading(.reads, "CLAUDE.md") : InstructionReading(.none, "")
        case "qwen", "goose":
            if agents { return InstructionReading(.reads, tool == "goose" ? "AGENTS.md, with Developer on" : "AGENTS.md") }
            if bridged { return InstructionReading(.bridged, "CLAUDE.md through \(appName)") }
            return claude ? InstructionReading(.misses, tool == "qwen" ? "Reads QWEN.md and AGENTS.md" : "Reads AGENTS.md and .goosehints")
                : InstructionReading(.none, "")
        case "hermes":
            if let own = files.hermes {
                return InstructionReading(.misses, "Reads \(URL(fileURLWithPath: own).lastPathComponent) in place of the others")
            }
            if files.override != nil { return overridden }
            if agents { return InstructionReading(.reads, "AGENTS.md") }
            if files.claudeHere { return InstructionReading(.reads, "CLAUDE.md of this folder") }
            return claude ? InstructionReading(.misses, "Reads CLAUDE.md of this folder only") : InstructionReading(.none, "")
        case "vibe":
            if agents { return InstructionReading(.reads, "AGENTS.md, in a folder it trusts") }
            return claude ? InstructionReading(.misses, "Reads AGENTS.md only") : InstructionReading(.none, "")
        default:
            return InstructionReading(.none, "")
        }
    }

    /// What `tool` makes of the person's own instructions for a project.
    static func personal(_ tool: String) -> InstructionReading {
        personalHarnesses.contains(tool) ? InstructionReading(.bridged, "Given when the chat starts")
            : InstructionReading(.cannot, "Takes no instructions when it starts")
    }

    /// The harnesses that do not see what the folder's files say, by name.
    static func missing(_ files: InstructionFiles, readsClaude: Bool) -> [String] {
        harnesses.filter { reading($0, files, readsClaude: readsClaude).state == .misses }.map { Harness.named($0).name }
    }

    /// Lines, and the tokens they cost in every chat: about four characters a token.
    static func lines(_ text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .newlines)
        return trimmed.isEmpty ? 0 : trimmed.split(separator: "\n", omittingEmptySubsequences: false).count
    }
    static func tokens(_ text: String) -> Int {
        let count = text.utf8.count
        return count == 0 ? 0 : max(10, Int((Double(count) / 4 / 10).rounded()) * 10)
    }
    /// "15 lines", "1 line".
    static func lineCount(_ text: String) -> String {
        let n = lines(text)
        return n == 1 ? "1 line" : "\(n) lines"
    }

    /// What the CLAUDE.md at `claude` says after its text moved to AGENTS.md in `folder`: the import that has Claude
    /// Code read it there. Claude Code takes the path from the importing file's folder: "@../AGENTS.md" in
    /// `.claude/CLAUDE.md`.
    static func importLine(_ claude: String, folder: String) -> String {
        let from = URL(fileURLWithPath: claude).deletingLastPathComponent().standardizedFileURL.pathComponents
        let to = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL.pathComponents
        var same = 0
        while same < min(from.count, to.count), from[same] == to[same] { same += 1 }
        let path = Array(repeating: "..", count: from.count - same) + to[same...] + ["AGENTS.md"]
        return "@" + path.joined(separator: "/") + "\n"
    }
    /// Whether the CLAUDE.md at `claude` imports the AGENTS.md of `folder` on a line of its own, its path taken as
    /// Claude Code takes it (`ClaudeMemory.imports`).
    static func imports(_ text: String, from claude: String, folder: String) -> Bool {
        let agents = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("AGENTS.md").standardizedFileURL.path
        let here = URL(fileURLWithPath: claude).deletingLastPathComponent()
        return text.components(separatedBy: .newlines).contains { (line: String) -> Bool in
            let words = line.trimmingCharacters(in: .whitespaces)
            return words.hasPrefix("@") && !words.contains(" ")
                && ClaudeMemory.imports(in: words, from: here).contains { $0.standardizedFileURL.path == agents }
        }
    }

    /// Writes one of the folder's files, whole or not at all, keeping its permissions. Only the sheet's Save calls it.
    /// A link is written through: the file it leads to gets the text, and the link stays. A link that leads nowhere is
    /// not written.
    static func write(_ text: String, to path: String) throws {
        let target = try written(path)
        let mode = (try? fm.attributesOfItem(atPath: target))?[.posixPermissions] as? NSNumber
        try Data(text.utf8).write(to: URL(fileURLWithPath: target), options: .atomic)
        if let mode { try? fm.setAttributes([.posixPermissions: mode], ofItemAtPath: target) } else { FileMask.open(URL(fileURLWithPath: target)) }
    }
    /// The file a write of `path` goes to: the path, or the file a link there leads to.
    static func written(_ path: String) throws -> String {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK else { return path }
        guard let resolved = realpath(path, nil) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey:
                "\(URL(fileURLWithPath: path).lastPathComponent) is a link to a file that is not there."])
        }
        defer { free(resolved) }
        return String(cString: resolved)
    }
    /// Whether a file is there, by a link too: a regular file, and its size.
    static func regular(_ path: String) -> Int? {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Int(info.st_size)
    }
}

/// What a harness makes of a project's instructions.
enum InstructionState: Sendable, Equatable {
    /// It reads them itself.
    case reads
    /// The app gives them to it when a chat starts.
    case bridged
    /// It does not see what the files say, or not all of it.
    case misses
    /// Nothing can give them to it.
    case cannot
    /// There is nothing to read.
    case none
}

struct InstructionReading: Sendable, Equatable {
    var state: InstructionState
    /// Which file, or why not: "AGENTS.md, in a folder it trusts".
    var why: String
    init(_ state: InstructionState, _ why: String) { self.state = state; self.why = why }
}

/// The instruction files of a project, from the top of its repository down to its folder (only the folder itself when
/// it is in none), as the harnesses look for them.
struct InstructionFiles: Sendable, Equatable {
    var folder: String
    /// The folder's own AGENTS.md, what it says (as far as `ProjectInstructions.largest`) and its size.
    var agents: String?
    var agentsText = ""
    var agentsBytes = 0
    /// The folder's own CLAUDE.md, else its `.claude/CLAUDE.md`, and what it says.
    var claude: String?
    var claudeText = ""
    /// An AGENTS.md anywhere on the way; a CLAUDE.md, `.claude/CLAUDE.md` or `CLAUDE.local.md`.
    var anyAgents = false
    var anyClaude = false
    /// A CLAUDE.md in the folder itself, the only one Hermes Agent reads.
    var claudeHere = false
    /// An AGENTS.override.md on the way, which Codex, Pi and Hermes Agent read in place of AGENTS.md.
    var override: String?
    /// Hermes Agent's own `.hermes.md` or `HERMES.md`, which it reads in place of all the others.
    var hermes: String?
    /// What the CLAUDE files on the way say, from the top down: what Qwen Code and Goose are given when the person
    /// chose to have CLAUDE.md read in every harness.
    var claudeChain = ""

    var empty: Bool { !anyAgents && !anyClaude && override == nil && hermes == nil }
    /// A folder with CLAUDE.md and no AGENTS.md: the case the sheet offers its two ways out of.
    var claudeOnly: Bool { anyClaude && !anyAgents }

    static func scan(_ folder: String) -> InstructionFiles {
        var result = InstructionFiles(folder: folder)
        let here = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        // The folders on the way, from the top of the repository down.
        var way = [here]
        if let top = Git.place(for: folder)?.top.standardizedFileURL, here.path.hasPrefix(top.path) {
            var dir = here
            while dir.path != top.path && dir.path.count > top.path.count {
                dir = dir.deletingLastPathComponent()
                way.insert(dir, at: 0)
            }
        }
        for dir in way {
            // A file by a link counts as the file: `CLAUDE.md -> AGENTS.md` is a common way to share one.
            func file(_ name: String) -> String? {
                let path = dir.appendingPathComponent(name).path
                return ProjectInstructions.regular(path) != nil ? path : nil
            }
            if file("AGENTS.md") != nil { result.anyAgents = true }
            if let path = file("AGENTS.override.md") { result.override = path }
            for name in [".hermes.md", "HERMES.md"] { if let path = file(name), result.hermes == nil { result.hermes = path } }
            let claudes = ["CLAUDE.md", ".claude/CLAUDE.md", "CLAUDE.local.md"].compactMap(file)
            if !claudes.isEmpty { result.anyClaude = true }
            for path in claudes where !path.hasSuffix("CLAUDE.local.md") {
                let text = Self.text(path)
                if !text.isEmpty { result.claudeChain += (result.claudeChain.isEmpty ? "" : "\n\n") + text }
            }
        }
        let base = way.last!
        let agents = base.appendingPathComponent("AGENTS.md").path
        if let size = ProjectInstructions.regular(agents) {
            result.agents = agents
            result.agentsText = text(agents)
            result.agentsBytes = size
        }
        for name in ["CLAUDE.md", ".claude/CLAUDE.md"] {
            let path = base.appendingPathComponent(name).path
            guard ProjectInstructions.regular(path) != nil else { continue }
            if name == "CLAUDE.md" { result.claudeHere = true }
            if result.claude == nil { result.claude = path; result.claudeText = text(path) }
        }
        return result
    }

    /// A file's text, as far as `ProjectInstructions.largest`.
    static func text(_ path: String) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        return String(decoding: (try? handle.read(upToCount: ProjectInstructions.largest)) ?? Data(), as: UTF8.self)
    }
}

/// What a chat is given for its project's instructions when it starts, in the window's terminal and in the Chat view:
/// the person's own ("Just for Me"), and for a folder with CLAUDE.md alone, when the person chose it, CLAUDE.md for the
/// harnesses that do not read it. The words go after "--" by way of `wordsVariable`, as Quiet's do; the rest is in the
/// harness's own variables, added to any the person set. Nothing of the folder's is written.
enum InstructionWiring {
    /// The harness's words, separated by `separator`, so that a word may hold lines: the launcher script's
    /// `instruction_words`.
    static let wordsVariable = "SHELLSTAR_INSTRUCTION_WORDS"
    static let separator = "\u{1E}"

    struct Plan: Equatable, Sendable {
        var words: [String] = []
        var environment: [String: String] = [:]
    }

    /// What the chat's environment gets, beside `base`, for `tool` in `path`. Reads the folder's files and the app's
    /// own choices for it.
    static func environment(tool: String, path: String, base: [String: String], store: Store = Store()) -> [String: String] {
        let owner = ProjectInstructions.owner(path)
        let files = InstructionFiles.scan(path)
        var personal = store.personalInstructions(owner), file = personal.isEmpty ? nil : store.personalFile(owner).path
        // One whose internet is blocked, what it starts without for that, after the person's own words.
        if base[NetworkBlock.toldVariable] != nil, let said = NetworkBlock.said[tool] { personal = [personal, said].filter { !$0.isEmpty }.joined(separator: "\n\n") }
        // A chat that is kept to its folder is told what is closed to it, after those.
        if let ask = Fence.Ask.of(base) {
            personal = [personal, Fence.words(ask)].filter { !$0.isEmpty }.joined(separator: "\n\n")
            // Two take them from a file, which has to have both. Without it they are told nothing of the fence.
            if tool == "opencode" || tool == "copilot" { file = store.keptInstructions(owner, clean(personal)) ?? file }
        }
        // Codex's own, from the configuration of the Codex the chat starts, which the app's word would take the place of.
        let codexHome = base["CODEX_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil } ?? CodexStore.root
        let codexOwn = tool == "codex" && !personal.isEmpty ? codexInstructions(codexHome.appendingPathComponent("config.toml")) : nil
        let plan = plan(tool: tool, files: files, readsClaude: store.readsClaudeEverywhere(owner), personal: personal,
                        personalFile: file, base: base, codexOwn: codexOwn)
        var result = plan.environment
        if !plan.words.isEmpty { result[wordsVariable] = plan.words.joined(separator: separator) }
        return result
    }

    /// The person's own instructions for a folder's project, as a harness is given them: for an engine that starts its
    /// agent without the launcher's words (an ACP agent's session, say) to send as its system prompt. Empty when none.
    static func personal(for path: String, store: Store = Store()) -> String {
        clean(store.personalInstructions(ProjectInstructions.owner(path)))
    }

    /// The words and variables for one chat. `personalFile` holds `personal`, as the store keeps it. `codexOwn`: the
    /// `developer_instructions` of the person's own Codex configuration, which a word of the app's takes the place of.
    static func plan(tool: String, files: InstructionFiles, readsClaude: Bool, personal: String, personalFile: String?,
                     base: [String: String], codexOwn: String? = nil) -> Plan {
        var plan = Plan()
        let mine = clean(personal)
        let bridged = readsClaude && files.claudeOnly
        let claude = bridged ? clean(files.claudeChain) : ""
        func joined(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n") }
        // As one word with "=" where the harness's parser takes it: text may begin with "-", as a list does.
        switch tool {
        case "claude", "omp":
            if !mine.isEmpty { plan.words = ["--append-system-prompt=" + mine] }
        case "pi":
            // Pi takes the word after the option as it is; a line before a "-" keeps any parser from reading it as one.
            if !mine.isEmpty { plan.words = ["--append-system-prompt", mine.hasPrefix("-") ? "\n" + mine : mine] }
        case "codex":
            if bridged { plan.words += ["-c", #"project_doc_fallback_filenames=["CLAUDE.md"]"#] }
            if !mine.isEmpty { plan.words += ["-c", "developer_instructions=" + Recipe.toml(joined(codexOwn, mine))] }
        case "qwen":
            let text = joined(claude, mine)
            if !text.isEmpty { plan.words = ["--append-system-prompt=" + text] }
        case "goose":
            let text = joined(claude, mine)
            if !text.isEmpty { plan.words = ["--system=" + text] }
        case "opencode":
            if !mine.isEmpty, let personalFile, let content = opencode(file: personalFile, existing: base[BrowserWiring.opencodeVariable]) {
                plan.environment[BrowserWiring.opencodeVariable] = content
            }
        case "copilot":
            if !mine.isEmpty, let personalFile {
                let folder = (personalFile as NSString).deletingLastPathComponent
                let theirs = base["COPILOT_CUSTOM_INSTRUCTIONS_DIRS"] ?? ""
                plan.environment["COPILOT_CUSTOM_INSTRUCTIONS_DIRS"] = theirs.isEmpty ? folder : theirs + "," + folder
            }
        case "hermes":
            if !mine.isEmpty { plan.environment["HERMES_EPHEMERAL_SYSTEM_PROMPT"] = joined(base["HERMES_EPHEMERAL_SYSTEM_PROMPT"], mine) }
        default:
            break
        }
        return plan
    }

    /// Text that can be a word for the launcher script: no control characters but tabs and line ends, none of
    /// `separator`, and no more than `ProjectInstructions.largest`.
    static func clean(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\t" || scalar.properties.generalCategory != .control { result.unicodeScalars.append(scalar) }
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.utf8.count > ProjectInstructions.largest ? String(decoding: Data(result.utf8.prefix(ProjectInstructions.largest)), as: UTF8.self) : result
    }

    /// OpenCode's inline configuration with the file among its `instructions`, beside what is there.
    static func opencode(file: String, existing: String?) -> String? {
        var config: [OrderedJSON.Member] = []
        if let existing, !existing.allSatisfy(\.isWhitespace) {
            // With comments and trailing commas too, as OpenCode reads it.
            guard case .object(let members)? = OpenCodeRules.parse(existing) else { return nil }
            config = members
        }
        var list: [OrderedJSON] = []
        if let known = config[member: "instructions"] {
            guard case .array(let items) = known else { return nil }
            list = items
        }
        if !list.contains(.string(file)) { list.append(.string(file)) }
        config[member: "instructions"] = .array(list)
        return OrderedJSON.object(config).text
    }

    /// `developer_instructions` from the person's Codex configuration, at its top level: a basic, literal or
    /// multi-line string. Nil when there is none or it cannot be read.
    static func codexInstructions(_ file: URL = CodexStore.root.appendingPathComponent("config.toml")) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return codexInstructions(text: text)
    }
    static func codexInstructions(text: String) -> String? {
        // TOML takes both line ends, and to Swift the longer one is a character of its own.
        var rest = Substring(text.replacingOccurrences(of: "\r\n", with: "\n"))
        while true {
            rest = rest.drop(while: \.isWhitespace)
            // Tables come after the top level.
            guard let first = rest.first, first != "[" else { return nil }
            if first == "#" { rest = rest.drop { $0 != "\n" }; continue }
            var key: Substring
            if first == "\"" || first == "'" {
                guard let end = closing(String(first), in: rest.dropFirst()) else { return nil }
                key = rest[rest.index(after: rest.startIndex) ..< rest.index(before: end)]
                rest = rest[end...]
            } else {
                key = rest.prefix { $0 != "=" && $0 != "\n" }
                rest = rest.dropFirst(key.count)
                while key.last?.isWhitespace == true { key.removeLast() }
            }
            rest = rest.drop { $0 == " " || $0 == "\t" }
            // A key in parts goes on after its quoted one, and is none of ours.
            if rest.first == "." { key = ""; rest = rest.drop { $0 != "=" && $0 != "\n" } }
            guard rest.first == "=" else { return nil }
            rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
            if key == "developer_instructions" { return string(rest) }
            rest = after(rest)
        }
    }
    /// What comes after a value: the next lines, past the line ends, brackets and quotes in it.
    private static func after(_ value: Substring) -> Substring {
        var rest = value, depth = 0
        while let first = rest.first {
            switch first {
            case "\"", "'":
                let quote = [String(repeating: first, count: 3), String(first)].first { rest.hasPrefix($0) } ?? String(first)
                guard let end = closing(quote, in: rest.dropFirst(quote.count)) else { return "" }
                rest = rest[end...]
                continue
            case "#":
                rest = rest.drop { $0 != "\n" }
                continue
            case "[", "{": depth += 1
            case "]", "}": depth -= 1
            case "\n" where depth <= 0: return rest.dropFirst()
            default: break
            }
            rest = rest.dropFirst()
        }
        return ""
    }
    /// The place after the next `quote`. In double quotes a backslash takes the character after it along.
    private static func closing(_ quote: String, in text: Substring) -> Substring.Index? {
        var rest = text
        while !rest.isEmpty {
            if rest.hasPrefix(quote) { return rest.index(rest.startIndex, offsetBy: quote.count) }
            rest = rest.dropFirst(quote.first == "\"" && rest.first == "\\" ? 2 : 1)
        }
        return nil
    }
    private static func string(_ text: Substring) -> String? {
        for quote in [#"""""#, "'''"] where text.hasPrefix(quote) {
            var body = text.dropFirst(3)
            if body.hasPrefix("\n") { body = body.dropFirst() }
            guard let end = body.range(of: quote) else { return nil }
            let raw = String(body[..<end.lowerBound])
            return quote == "'''" ? raw : unescape(raw)
        }
        if text.hasPrefix("'") {
            let body = text.dropFirst()
            return body.firstIndex(of: "'").map { String(body[..<$0]) }
        }
        guard text.hasPrefix("\"") else { return nil }
        var result = "", escaped = false
        for character in text.dropFirst() {
            if escaped { result.append("\\"); result.append(character); escaped = false; continue }
            if character == "\\" { escaped = true; continue }
            if character == "\"" { return unescape(result) }
            if character == "\n" { return nil }
            result.append(character)
        }
        return nil
    }
    private static func unescape(_ text: String) -> String {
        var result = "", escaped = false
        for character in text {
            if escaped {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                case "\"": result.append("\"")
                case "\\": result.append("\\")
                default: result.append("\\"); result.append(character)
                }
                escaped = false
            } else if character == "\\" { escaped = true } else { result.append(character) }
        }
        return result
    }
}
