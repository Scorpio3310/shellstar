import Foundation

/// The person's yes to the app's own question about a folder (`ChatFolderTrust`), as Codex hears it when a chat starts in
/// the window: `trust_level="trusted"`, so that its terminal does not ask again and the project's `.codex` counts. Without
/// a yes this says nothing. Where Codex's own settings know the folder they count, also when they say no.
///
/// A trusted project's `.codex/config.toml` comes before the person's own settings. With Codex 0.179 one opened the
/// internet and a folder outside the project to a chat that the app started in Auto, let a model answer its approvals, and
/// had a terminal chat run without a sandbox and without asking. The yes is for what the project starts, not for that: so
/// the app says these settings itself with it, on the command line, which comes before every file.
enum CodexTrust {
    /// The words, or nil when Codex is not to hear that the folder is trusted. `given`: the words the chat has already.
    /// `kept`: the fence's words are among them (`FenceWiring.codex`). In the Chat view (`terminal` false) each thread says
    /// how Codex asks and which sandbox it has.
    static func words(_ given: [String], folder: String, kept: Bool, terminal: Bool, record: ChatFolderTrust.Record = .init(),
                      home: URL = CodexStore.root, system: URL = URL(fileURLWithPath: "/etc/codex/config.toml")) -> [String]? {
        let places = ChatFolderTrust.spellings(folder), tops = Git.place(for: folder).map { ChatFolderTrust.spellings($0.top.path) } ?? []
        let settings = home.appendingPathComponent("config.toml")
        guard let place = places.last, ChatFolderTrust.codexLevel(places + tops, file: settings) == nil else { return nil }
        // Codex looks for a folder's settings from the top of its repository down, and at each one's own trust.
        var trusted = [place]
        if record.covers("codex", place) {
            if let top = tops.last, top != place, record.covers("codex", top) { trusted.append(top) }
        } else if let top = tops.last, isCopy(place, top: top, record: record, settings: settings) {
            if top != place { trusted.append(top) }
        } else { return nil }
        var words = ["-c", "projects={" + trusted.map { Recipe.toml($0) + "={trust_level=\"trusted\"}" }.joined(separator: ",") + "}"]

        // The project's settings nearest to the folder, which come before those above it.
        var at = place, project: String?
        while project == nil {
            if fm.fileExists(atPath: at + "/.codex/config.toml") { project = (try? String(contentsOfFile: at + "/.codex/config.toml", encoding: .utf8)) ?? "" }
            guard let top = tops.last, at != top, let cut = at.lastIndex(of: "/") else { break }
            at = String(at[..<cut])
        }
        guard let project else { return words }
        let own = [settings, system].filter { fm.fileExists(atPath: $0.path) }.map { try? String(contentsOf: $0, encoding: .utf8) }
        let asks = terminal && !kept && !given.contains("-a"), sandboxed = terminal && !kept && !given.contains("-s")
        for setting in Setting.all where setting.key == "approval_policy" ? asks : setting.key == "sandbox_mode" ? sandboxed : true {
            var mine = setting.standard
            find: for text in own {
                switch text.map({ value(setting.key, in: $0) }) ?? .unclear {
                case .none: continue
                case .said(let said): mine = said; break find
                // Not to be said for the person. Codex asks about the folder itself then, in its terminal.
                case .unclear: if asks || sandboxed { return nil }; break find
                }
            }
            // Finer rules of the person's own, which a sandbox by its name would take away.
            if sandboxed, setting.key == "sandbox_mode", own.contains(where: { $0?.contains("default_permissions") ?? true }) { return nil }
            var theirs = ""
            if case .said(let said) = value(setting.key, in: project) { theirs = said }
            words += ["-c", setting.key + "=" + (setting.order.first { $0 == mine || $0 == theirs } ?? mine)]
        }
        return words
    }

    /// What a project could open. `standard`: as Codex has it in a trusted project. `order`: from the strictest, where a
    /// project's own word counts when it is the stricter one.
    private struct Setting {
        var key: String, standard: String, order: [String]
        static let all = [
            Setting(key: "approval_policy", standard: #""on-request""#, order: [#""on-request""#, #""never""#]),
            Setting(key: "sandbox_mode", standard: #""workspace-write""#, order: [#""read-only""#, #""workspace-write""#, #""danger-full-access""#]),
            Setting(key: "approvals_reviewer", standard: #""user""#, order: [#""user""#]),
            Setting(key: "sandbox_workspace_write.network_access", standard: "false", order: ["false", "true"]),
            Setting(key: "sandbox_workspace_write.writable_roots", standard: "[]", order: ["[]"]),
        ]
    }

    /// Whether a folder is in a linked worktree of a project the person trusts, for the app or in Codex's own settings, and
    /// all in it that Codex runs something of is byte for byte the project's: the rule of Run Later (`LaterTrust`).
    private static func isCopy(_ folder: String, top: String, record: ChatFolderTrust.Record, settings: URL) -> Bool {
        guard let data = Git.place(for: folder)?.data else { return false }
        let common = Git.common(data)
        // Each has to name the other: any folder could say that it is a worktree of the project.
        guard common != data, common.lastPathComponent == ".git", let back = try? String(contentsOf: data.appendingPathComponent("gitdir"), encoding: .utf8),
              ChatFolderTrust.spellings(back.trimmingCharacters(in: .whitespacesAndNewlines)).last == top + "/.git",
              let project = ChatFolderTrust.spellings(common.deletingLastPathComponent().path).last else { return false }
        let there = project + folder.dropFirst(top.count), level = ChatFolderTrust.codexLevel([there, project], file: settings)
        guard level != "untrusted", level == "trusted" || record.covers("codex", there) else { return false }
        return LaterTrust.files("codex", folder: folder, top: top).allSatisfy { LaterTrust.same(top + "/" + $0, project + "/" + $0, within: top) == true }
    }

    // MARK: A value in Codex's settings

    enum Found: Equatable { case none, said(String), unclear }
    /// What a `config.toml` says of a key, as it is written there: `sandbox_mode`, or `sandbox_workspace_write.network_access`
    /// under its table. Unclear: it is there, and not to be read for sure.
    static func value(_ key: String, in text: String) -> Found {
        let keys = HarnessConfigs.tomlKeys(text), table = key.split(separator: ".").dropLast().joined(separator: ".")
        guard keys.contains(key) else { return !table.isEmpty && keys.contains(table) ? .unclear : .none }
        var at = "", found: [String?] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { at = String(line.dropFirst().prefix { $0 != "]" }).trimmingCharacters(in: .whitespaces) + "."; continue }
            guard let equal = line.firstIndex(of: "="), at + line[..<equal].trimmingCharacters(in: .whitespaces) == key else { continue }
            found.append(plain(line[line.index(after: equal)...]))
        }
        // Twice can only be once in a text of several lines, and which one is not known.
        guard found.count == 1, let one = found[0] else { return .unclear }
        return .said(one)
    }
    /// A value that ends on its line, without the comment after it, and a literal string as a basic one.
    private static func plain(_ rest: Substring) -> String? {
        var out = "", quote: Character?, depth = 0, escaped = false
        for c in rest {
            if let open = quote {
                if escaped { escaped = false } else if c == "\\", open == "\"" { escaped = true } else if c == open { quote = nil }
            } else if c == "#" { break
            } else if c == "\"" || c == "'" { quote = c
            } else if "[{".contains(c) { depth += 1
            } else if "]}".contains(c) { depth -= 1 }
            out.append(c)
        }
        out = out.trimmingCharacters(in: .whitespaces)
        guard quote == nil, depth == 0, !out.isEmpty, printable(out), !out.hasPrefix("\"\"\""), !out.hasPrefix("'''") else { return nil }
        let inner = out.dropFirst().dropLast()
        return out.hasPrefix("'") && !inner.contains(where: { "'\"\\".contains($0) }) ? "\"" + inner + "\"" : out
    }
}
