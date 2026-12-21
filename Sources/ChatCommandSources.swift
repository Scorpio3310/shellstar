import Foundation

// Where each harness's commands come from, in ChatCommand's words: Claude Code's answer to `initialize` and its
// `system/init` lines, and for Codex, whose app server runs no commands at all, the app's own list of what it does
// with the server's requests, the skills `skills/list` names and the prompt files in `~/.codex/prompts`.

// MARK: Claude Code

extension ChatCommand {
    /// What Claude Code runs itself in `-p`, as typed: its local commands. The rest of its list goes to the model.
    static let claudeLocal: Set<String> = [
        "compact", "clear", "goal", "usage", "context", "loop", "reload-skills", "autocompact", "color", "config", "output-style",
        "effort", "fast", "focus", "mcp", "model", "reload-plugins", "rename", "recap", "list-agents", "auto-mode-setup",
    ]

    /// Claude Code's commands, from `initialize`'s `commands` and the skills `system/init` names. A name `system/init`
    /// has that `initialize` did not, as a skill added since and picked up with /reload-skills, comes with no words.
    static func claude(_ listed: [ClaudeStreamJSON], skills: [String] = [], named: [String] = []) -> [ChatCommand] {
        let skills = Set(skills)
        var list: [ChatCommand] = listed.compactMap { entry in
            guard let name = entry["name"]?.string, !name.isEmpty else { return nil }
            let builtIn = entry["builtin"]?.bool ?? false
            let words = entry["menuDescription"]?.string ?? entry["description"]?.string ?? ""
            // "(removed) Ask Claude to …": a command Claude Code keeps only to say it is gone.
            if words.hasPrefix("(removed)") { return nil }
            let kind: Kind = claudeLocal.contains(name) && builtIn ? .engine : skills.contains(name) ? .skill : .prompt
            let source: Source = switch entry["source"]?.string ?? "" {
            case "project", "projectSettings", "localSettings": .project
            case "user", "userSettings": .user
            case "plugin": .plugin
            case "policySettings", "managed": .system
            default: builtIn ? .builtIn : .user
            }
            return ChatCommand(name: name, description: words, argumentHint: entry["argumentHint"]?.string ?? "",
                               aliases: entry["aliases"]?.array?.compactMap(\.string) ?? [], kind: kind, source: source)
        }
        for name in named where !name.isEmpty && !list.contains(where: { $0.named(name) }) {
            list.append(ChatCommand(name: name, description: "", kind: skills.contains(name) ? .skill : .prompt, source: .user))
        }
        return list
    }
}

// MARK: Codex

extension ChatCommand {
    /// What the app does for Codex with its app server's requests, as the commands of Codex's terminal that do the same.
    static let codex: [ChatCommand] = [
        ChatCommand(name: "compact", description: "Summarize to free up context", kind: .engine),
        ChatCommand(name: "new", description: "Start a new thread", aliases: ["clear"], kind: .engine),
        ChatCommand(name: "init", description: "Write AGENTS.md for this project", kind: .prompt),
    ]

    /// What /init asks Codex to do, as its terminal's /init does.
    static let codexInit = """
        Create an AGENTS.md file at the root of this project: a short guide for coding agents that work here. Look at the \
        code first. Say how the project is laid out, how to build, test and run it, the conventions its code follows, and \
        what to watch out for. Keep it brief and specific to this project; if an AGENTS.md is there already, improve it.
        """

    /// The skills `skills/list` names, enabled ones only: the project's first, then the person's, then Codex's own.
    static func codexSkills(_ answer: CodexAppServer.JSON?) -> [ChatCommand] {
        var list: [ChatCommand] = []
        for entry in answer?["data"]?.array ?? [] {
            for skill in entry["skills"]?.array ?? [] where skill["enabled"]?.bool ?? true {
                guard let name = skill["name"]?.string, !name.isEmpty, !list.contains(where: { $0.name == name }) else { continue }
                let short = skill["interface"]?["shortDescription"]?.string ?? skill["shortDescription"]?.string
                let source: Source = switch skill["scope"]?.string ?? "" {
                case "repo": .project
                case "user": .user
                case "system", "admin": .system
                default: skill["pluginId"]?.string == nil ? .user : .plugin
                }
                list.append(ChatCommand(name: name, description: short ?? skill["description"]?.string ?? "", kind: .skill,
                                        source: source, path: skill["path"]?.string))
            }
        }
        let order: [Source] = [.project, .user, .plugin, .system, .builtIn]
        return list.enumerated().sorted {
            let a = order.firstIndex(of: $0.element.source) ?? 0, b = order.firstIndex(of: $1.element.source) ?? 0
            return a != b ? a < b : $0.offset < $1.offset
        }.map(\.element)
    }

    /// The prompt files in a folder, as Codex's terminal lists them: `/prompts:<file name>`, with the description and
    /// argument hint of the file's front matter.
    static func codexPrompts(in folder: URL) -> [ChatCommand] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let front = Self.frontMatter(text)
            let name = file.deletingPathExtension().lastPathComponent
            let body = Self.body(text)
            let first = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return ChatCommand(name: "prompts:" + name, description: front["description"] ?? first,
                               argumentHint: front["argument-hint"] ?? Self.placeholders(body).map { $0 + "=" }.joined(separator: " "),
                               kind: .prompt, source: .user, path: file.path)
        }
    }

    /// The keys of a file's YAML front matter, as single lines.
    static func frontMatter(_ text: String) -> [String: String] {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [:] }
        var found: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.trimmingCharacters(in: .whitespaces) == "---" { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" { value = String(value.dropFirst().dropLast()) }
            found[key] = value
        }
        return found
    }

    /// A file's text after its front matter.
    static func body(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return text }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The named placeholders of a prompt, `$FILE` and the like, in the order they first come: not `$1` to `$9` nor
    /// `$ARGUMENTS`.
    static func placeholders(_ text: String) -> [String] {
        var names: [String] = []
        let pattern = /\$([A-Z][A-Z0-9_]*)/
        for match in text.matches(of: pattern) {
            let name = String(match.1)
            if name != "ARGUMENTS", !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// A Codex prompt with what follows its name in place of its placeholders, as Codex's terminal fills them: `$1` to
    /// `$9` with the words in turn, `$ARGUMENTS` with all of them, `$NAME` with a `NAME=value` among them, and `$$` as `$`.
    static func expand(prompt text: String, arguments: String) -> String {
        let words = Self.words(arguments)
        var named: [String: String] = [:], positional: [String] = []
        for word in words {
            if let equals = word.firstIndex(of: "="), word[..<equals].allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }),
               word.first?.isUppercase == true {
                named[String(word[..<equals])] = String(word[word.index(after: equals)...])
            } else {
                positional.append(word)
            }
        }
        var out = "", index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "$", let next = text.index(index, offsetBy: 1, limitedBy: text.endIndex), next < text.endIndex else {
                out.append(character)
                index = text.index(after: index)
                continue
            }
            let following = text[next]
            if following == "$" {
                out.append("$")
                index = text.index(after: next)
            } else if let digit = following.wholeNumberValue, digit >= 1 {
                out += digit <= positional.count ? positional[digit - 1] : ""
                index = text.index(after: next)
            } else if following.isUppercase {
                var end = next
                while end < text.endIndex, text[end].isUppercase || text[end].isNumber || text[end] == "_" { end = text.index(after: end) }
                let name = String(text[next..<end])
                if name == "ARGUMENTS" {
                    out += positional.joined(separator: " ")
                } else if let value = named[name] {
                    out += value
                } else {
                    out += "$" + name
                }
                index = end
            } else {
                out.append(character)
                index = next
            }
        }
        return out
    }

    /// Words as a shell splits them, quotes kept together.
    static func words(_ text: String) -> [String] {
        var words: [String] = [], current = "", quote: Character?, any = false
        for character in text {
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                any = true
            } else if character.isWhitespace {
                if !current.isEmpty || any { words.append(current) }
                current = ""
                any = false
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty || any { words.append(current) }
        return words
    }
}
