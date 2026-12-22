import SwiftUI

/// A folder the person has not said they trust yet, asked about before a harness starts in it in the Chat view.
///
/// In its terminal Claude Code asks "Trust this folder?" before a folder's own settings run anything: the hooks of its
/// `.claude/settings.json`, the servers of its `.mcp.json`. Copilot CLI asks "Do you trust the files in this folder?",
/// and Codex trusts a project only when told to. The way the Chat view starts each of them skips that question:
/// Claude Code's `-p` never asks and runs the folder's hooks and MCP servers at once; Codex's app-server trusts the
/// folder itself, and starts its MCP servers, when a thread starts with a sandbox that can write; Copilot's `--acp` runs
/// the hooks in `.github/hooks`. OpenCode and Oh My Pi have no such question at all, also not in their terminals, and
/// run the plugins and extensions a folder brings. Qwen Code asks only with its folder trust turned on, which it is not
/// unless the person did: rules in a folder's `.qwen/settings.json` `permissions.allow`, such as `run_shell_command`,
/// then run commands without asking, in the Chat view too. Oh My Pi's `.omp` settings can also choose the shell a command runs in (`shellPath`,
/// `shellCommandPrefix`), which the Chat view's settings for it (`omp-chat-config.yml`) leave as the person has them,
/// so any `.omp` folder is asked about. Checked in the VM with Claude Code 2.1.353, Codex 0.179.0, Copilot CLI 1.0.129, OpenCode
/// 1.19.6, Oh My Pi 19.7.0 and Qwen Code 0.30.3.
///
/// So the app asks first (`ChatFolderTrustCard`), and the harness starts only after Trust and Continue. A folder the
/// harness trusts already, where its own record says so, is not asked about: Claude Code's `hasTrustDialogAccepted` in
/// its `.claude.json`, for the folder or one above it; Codex's `trust_level` in its `config.toml`, for the folder or
/// the top of its repository, where a folder it was told not to trust stays untrusted without a question, as Codex
/// keeps it; Copilot's `trustedFolders` in its `config.json`, for the folder or one above it. A yes is kept in the app's
/// own record, not in the harness's files, which the harness rewrites as it runs: the harness still asks in its
/// terminal, as before. Codex does not, as each of its chats hears of the yes (see CodexTrust.swift).
/// Qwen Code with its folder trust on keeps its own check, and is not asked about. Mistral Vibe
/// and Pi keep their own checks in the way the app starts them, and load nothing of an untrusted folder; Goose and
/// Hermes load nothing that runs from a folder. None of those is asked about.
struct ChatFolderTrust: Equatable, Sendable {
    /// oMLX's name for the harness.
    var harness: String
    /// The folder the question is about, which a yes trusts with the folders in it: the chat's folder, or the top of its
    /// git repository for a harness that trusts that one (Claude Code, Codex, OpenCode). Never the person's home folder
    /// for a chat in a folder of it, also where the home folder is kept in git: a yes would cover everything there.
    var folder: String
    /// What in the folder can run code as the harness starts, by its path from `folder`, or its whole path when it is
    /// above that: `.claude/settings.json`, `.mcp.json`.
    var found: [String] = []

    /// The harnesses whose question is asked, and the ones of them that ask it in their terminals as well.
    static let asked: Set<String> = ["claude", "codex", "copilot", "opencode", "omp", "qwen"]
    static let askOwn: Set<String> = ["claude", "codex", "copilot"]

    // MARK: The card's words

    var name: String { Harness.named(harness).name }
    /// Why the card asks, in the two lines a banner has.
    var text: String {
        Self.askOwn.contains(harness)
            ? "\(name) asks this before it starts in a folder it does not trust yet: settings there can run code, or let "
                + "commands run without asking."
            : "Settings in a folder can run code, or let commands run without asking, as soon as \(name) starts. It does not "
                + "ask about that itself."
    }
    /// The files that can change what runs, under the card's text, where it is not cut short.
    var detail: String {
        let above = found.filter { $0.hasPrefix("/") || $0.hasPrefix("~") }, here = found.filter { !above.contains($0) }
        return (here.isEmpty ? "" : "In this folder: \(ChatFolderTrust.list(here)). ")
            + (above.isEmpty ? "" : "Above it, and used here too: \(ChatFolderTrust.list(above)). ")
            + "Trust it only if you know where it comes from."
    }
    /// Why a message did not go while the card asks.
    var waiting: String { "\(name) starts here once you trust the folder." }
    /// The files, as a sentence lists them: "a, b and c".
    static func list(_ files: [String]) -> String {
        guard let last = files.last else { return "" }
        return files.count == 1 ? last : files.dropLast().joined(separator: ", ") + " and " + last
    }

    // MARK: Whether to ask

    /// Where the harnesses keep what they trust.
    struct Homes {
        /// Claude Code's `.claude.json`, in `CLAUDE_CONFIG_DIR` when that is set.
        var claude: URL
        /// Codex's folder, `CODEX_HOME` or `~/.codex`, with its `config.toml`.
        var codex: URL
        /// Copilot CLI's folder, `COPILOT_HOME` or `~/.copilot`, with its `config.json`.
        var copilot: URL
        /// Qwen Code's folder, `QWEN_HOME` or `~/.qwen`, with its `settings.json`.
        var qwen: URL
        /// The person's home folder. What lies in it, and not in a folder of it, is the person's own.
        var person = home

        @MainActor static var standard: Homes {
            func folder(_ name: String, else standard: String) -> URL {
                let custom = env[name].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
                return custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL.appendingPathComponent(standard, isDirectory: true)
            }
            return Homes(claude: ContextFiles.claudeFile, codex: CodexStore.root, copilot: folder("COPILOT_HOME", else: ".copilot"),
                         qwen: folder("QWEN_HOME", else: ".qwen"))
        }
    }

    /// The folders the person trusted in the Chat view, for each harness. A folder covers the folders in it.
    struct Record {
        var defaults: UserDefaults = .standard
        static let key = "ChatTrustedFolders"

        func folders(_ harness: String) -> [String] {
            (defaults.dictionary(forKey: Self.key)?[harness] as? [String]) ?? []
        }
        /// Whether a yes covers the folder, by where it really is: a link the person trusted may point elsewhere by now.
        func covers(_ harness: String, _ folder: String) -> Bool {
            guard let real = ChatFolderTrust.spellings(folder).last else { return false }
            return folders(harness).contains { ChatFolderTrust.within(real, $0) }
        }
        func keep(_ trust: ChatFolderTrust) {
            var all = defaults.dictionary(forKey: Self.key) ?? [:]
            var kept = (all[trust.harness] as? [String]) ?? []
            for place in ChatFolderTrust.spellings(trust.folder) where !kept.contains(place) { kept.append(place) }
            all[trust.harness] = kept
            defaults.set(all, forKey: Self.key)
        }
    }

    /// What to ask before the harness starts in the folder in the Chat view. Nil when nothing is asked: the harness or
    /// the app's record trusts the folder, the harness keeps its own check there, or nothing in the folder runs code.
    @MainActor static func needed(harness: String, folder: String, homes: Homes = .standard, record: Record = Record()) -> ChatFolderTrust? {
        guard asked.contains(harness), !folder.isEmpty else { return nil }
        let places = spellings(folder)
        let top = Git.place(for: folder)?.top.path
        let tops = top.map(spellings) ?? []
        let person = spellings(homes.person)
        let whole = tops.contains { top in person.contains { within($0, top) } }
        let question = harness == "copilot" || harness == "omp" || whole ? folder : top ?? folder
        if record.covers(harness, folder) { return nil }
        switch harness {
        case "claude":
            if claudeTrusts(places, file: homes.claude) { return nil }
        case "codex":
            // Trusted, or told not to be: Codex loads nothing of an untrusted project, and keeps it so.
            if codexLevel(places + tops, file: homes.codex.appendingPathComponent("config.toml")) != nil { return nil }
        case "copilot":
            if copilotTrusts(places, home: homes.copilot) { return nil }
        case "qwen":
            // With its folder trust on, Qwen Code loads nothing of a folder it was not told to trust, and asks itself.
            if qwenChecks(home: homes.qwen) { return nil }
        default:
            break
        }
        let seen = found(harness, folder: folder, top: top, from: question, person: person)
        // A harness that never asks itself is asked about only for a folder that brings something to run.
        if !askOwn.contains(harness), seen.isEmpty { return nil }
        return ChatFolderTrust(harness: harness, folder: question, found: seen)
    }

    /// Claude Code trusts a folder whose own entry in its `.claude.json`, or one above it, has `hasTrustDialogAccepted`.
    static func claudeTrusts(_ places: [String], file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let projects = object["projects"] as? [String: Any] else { return false }
        let trusted = projects.compactMap { path, entry in
            ((entry as? [String: Any])?["hasTrustDialogAccepted"] as? Bool) == true ? path : nil
        }
        return places.contains { place in trusted.contains { within(place, $0) } }
    }

    /// What Codex's `config.toml` says of the first of these folders it names: `trusted` or `untrusted`. Nil when it
    /// names none of them.
    static func codexLevel(_ places: [String], file: URL) -> String? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let levels = codexLevels(String(decoding: data, as: UTF8.self))
        return places.lazy.compactMap { levels[$0] }.first
    }
    /// The `trust_level` of each `[projects."<folder>"]` table, as Codex writes them.
    static func codexLevels(_ text: String) -> [String: String] {
        var levels: [String: String] = [:]
        var table: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                table = nil
                guard !line.hasPrefix("[["), line.hasPrefix("[projects.") else { continue }
                var rest = Substring(line.dropFirst("[projects.".count))
                guard let key = tomlString(&rest), rest.trimmingCharacters(in: .whitespaces).hasPrefix("]") else { continue }
                table = key
                continue
            }
            guard let table, line.hasPrefix("trust_level") else { continue }
            var rest = Substring(line.dropFirst("trust_level".count)).drop { $0 == " " || $0 == "\t" }
            guard rest.first == "=" else { continue }
            rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
            if let level = tomlString(&rest) { levels[table] = level }
        }
        return levels
    }
    /// A TOML string at the start of `text`, basic or literal, and `text` after it.
    private static func tomlString(_ text: inout Substring) -> String? {
        guard let quote = text.first, quote == "\"" || quote == "'" else { return nil }
        var out = "", index = text.index(after: text.startIndex)
        while index < text.endIndex {
            let c = text[index]
            if c == quote {
                text = text[text.index(after: index)...]
                return out
            }
            if quote == "\"", c == "\\" {
                index = text.index(after: index)
                guard index < text.endIndex else { return nil }
                switch text[index] {
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "u", "U":
                    let length = text[index] == "u" ? 4 : 8
                    let start = text.index(after: index)
                    guard let end = text.index(start, offsetBy: length, limitedBy: text.endIndex),
                          let value = UInt32(text[start ..< end], radix: 16), let scalar = Unicode.Scalar(value) else { return nil }
                    out.unicodeScalars.append(scalar)
                    index = text.index(before: end)
                default: return nil
                }
            } else {
                out.append(c)
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// Copilot CLI trusts a folder its `config.json` lists in `trustedFolders`, or one in a folder it lists. The file
    /// begins with comments.
    static func copilotTrusts(_ places: [String], home: URL) -> Bool {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("config.json")),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any],
              let trusted = object["trustedFolders"] as? [String] else { return false }
        return places.contains { place in trusted.contains { within(place, $0) } }
    }

    /// Qwen Code's folder trust is on in its settings (`security.folderTrust.enabled`).
    static func qwenChecks(home: URL) -> Bool {
        guard let data = try? Data(contentsOf: home.appendingPathComponent("settings.json")),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any],
              let trust = (object["security"] as? [String: Any])?["folderTrust"] as? [String: Any] else { return false }
        return trust["enabled"] as? Bool == true
    }

    /// The files of a project that the harness runs something of as it starts, by their paths in it (see `found`).
    static func names(_ harness: String) -> [String] {
        switch harness {
        case "claude": [".claude/settings.json", ".claude/settings.local.json", ".mcp.json", ".claude/skills"]
        case "codex": [".codex/config.toml", ".codex/rules"]
        case "copilot": [".github/hooks", ".github/copilot/settings.json", ".github/copilot/settings.local.json", ".mcp.json",
                         ".vscode/mcp.json", ".github/skills", ".claude/skills"]
        case "opencode": ["opencode.json", "opencode.jsonc", ".opencode/opencode.json", ".opencode/opencode.jsonc", ".opencode/plugin",
                          ".opencode/plugins", ".opencode/tool", ".opencode/tools"]
        case "omp": [".omp/config.yml", ".omp/config.yaml", ".omp/settings.json", ".omp/mcp.json", ".omp/extensions", ".omp/hooks",
                     ".omp/tools", ".omp/plugins", ".mcp.json"]
        case "qwen": [".qwen/settings.json"]
        default: []
        }
    }

    /// The files in the folder, and in the folders between it and the top of its repository, that the harness runs
    /// something of as it starts, or that let commands run without asking: settings with hooks, rules and modes, MCP
    /// servers, plugins and extensions, and skills, whose allowed tools run without asking while they are used. A
    /// harness's own folder whose other files the app does not know is named as a whole.
    ///
    /// Outside a repository OpenCode goes on up to the top of the disk, and uses what it finds in any folder on the way
    /// (its `project.ts` takes `/` for the project; so does `OpenCodeRules.files`): a downloaded folder's `opencode.json`
    /// is used by a chat in a folder of it. The person's home folder is theirs, and is left out.
    static func found(_ harness: String, folder: String, top: String?, from base: String, person: [String] = []) -> [String] {
        let names = Self.names(harness)
        let whole: String? = switch harness {
        case "opencode": ".opencode"
        case "omp": ".omp"
        default: nil
        }
        let own = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        var places = [own]
        if let top = top ?? (harness == "opencode" ? "/" : nil) {
            let up = URL(fileURLWithPath: top, isDirectory: true).standardizedFileURL.path
            while let last = places.last, last.path != up, within(last.path, up) {
                places.append(last.deletingLastPathComponent().standardizedFileURL)
            }
        }
        if top == nil { places.removeAll { person.contains($0.path) && $0 != own } }
        let start = URL(fileURLWithPath: base, isDirectory: true).standardizedFileURL.path
        var seen: [String] = []
        func shown(_ path: String) -> String { path.hasPrefix(start + "/") ? String(path.dropFirst(start.count + 1)) : shortened(path) }
        for place in places.reversed() {
            var here: [String] = []
            for name in names where fm.fileExists(atPath: place.appendingPathComponent(name).path) { here.append(name) }
            var isFolder: ObjCBool = false
            if let whole, !here.contains(where: { $0.hasPrefix(whole + "/") }),
               fm.fileExists(atPath: place.appendingPathComponent(whole).path, isDirectory: &isFolder), isFolder.boolValue {
                here.append(whole)
            }
            for name in here {
                let path = shown(place.appendingPathComponent(name).path)
                if !seen.contains(path) { seen.append(path) }
            }
        }
        return seen
    }

    /// The ways a folder is written: as given, and with its links resolved, as a program's working folder says it.
    static func spellings(_ folder: String) -> [String] {
        let given = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL.path
        let real = URL(fileURLWithPath: given, isDirectory: true).resolvingSymlinksInPath().path
        return real == given ? [given] : [given, real]
    }
    /// The folder is `outer` or one in it.
    static func within(_ folder: String, _ outer: String) -> Bool {
        let outer = outer.count > 1 && outer.hasSuffix("/") ? String(outer.dropLast()) : outer
        return folder == outer || folder.hasPrefix(outer == "/" ? "/" : outer + "/")
    }
}

/// What the Chat view needs of the app to ask about a folder: whether to (`ChatFolderTrust.needed`), and where a yes is
/// kept (`ChatFolderTrust.Record`). A chat without one asks nothing, as the checks' chats do.
struct ChatFolderGate {
    var ask: @MainActor (_ harness: String, _ folder: String) -> ChatFolderTrust?
    var keep: @MainActor (ChatFolderTrust) -> Void

    /// The app's: the harnesses' own records and the app's. The checks' program runs outside the app's bundle, with the
    /// person's own home, and has none: its checks give the chats a gate of their own, on folders of their own.
    @MainActor static var standard: ChatFolderGate? {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return nil }
        return ChatFolderGate(ask: { LooseChats.asked(ChatFolderTrust.needed(harness: $0, folder: $1), in: $1) }, keep: { ChatFolderTrust.Record().keep($0) })
    }
}

/// "Trust this folder?", the folder, and what in it can run code, wherever it is asked.
struct ChatFolderQuestion<Answers: View>: View {
    let trust: ChatFolderTrust
    @ViewBuilder let answers: Answers
    var body: some View {
        ChatBanner(symbol: "lock.shield", title: "Trust this folder?", text: trust.text, tone: .asking) { answers } detail: {
            VStack(alignment: .leading, spacing: 4) {
                Text(trust.detail)
                    .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(shortened(trust.folder))
                    .font(.caption.monospaced()).foregroundStyle(ChatInk.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
        }
    }
}

/// Over the Chat view's composer while the harness waits for the person to trust the folder
/// (`ChatSessionController.folderTrust`): "Trust this folder?", the folder, what in it can run code, Not Now and Trust
/// and Continue. Nothing runs before the answer.
struct ChatFolderTrustCard: View {
    let conversation: ChatSessionController

    var body: some View {
        if let trust = conversation.folderTrust {
            ChatFolderQuestion(trust: trust) {
                Button("Not Now") { conversation.putOffFolder() }
                    .help("Nothing starts. The card asks again with your next message.")
                ChatMainButton(title: "Trust and Continue", conversation: conversation) { conversation.trustFolder() }
                    .help("Trusts this folder for \(trust.name) in the Chat view, and starts it")
            }
        }
    }
}
