import Foundation

/// OpenCode's rules for the Chat view, in the configuration its program gets inline (`OPENCODE_CONFIG_CONTENT`, which
/// OpenCode reads after its files). The composer's mode says that Build asks before it edits files or runs commands,
/// and Plan before commands. OpenCode's own defaults let every agent do both without asking.
///
/// How OpenCode reads rules: as one list, where the last rule that matches a tool and its pattern decides. The list
/// is its defaults, then an agent's built-in rules, then the top-level `permission` of every file and of the inline
/// configuration merged into one, then the agent's own `permission`. A merge keeps a rule from the files in its place,
/// so the app's rules go under keys of their own, `edi?` and `bas?`. OpenCode matches these as `edit` and `bash`: "?"
/// is one character, and no tool of OpenCode's has another four-letter name that starts so. A new key comes after all
/// of the person's keys, and so it decides.
///
/// Each of the app's rules says "ask" for every pattern, or "deny" where the person's last such rule refuses, then
/// repeats the person's rules that come after it. A refusal stays a refusal, a command they let run stays let, and
/// everything else asks. The rules of an agent's Markdown file are not read: a refusal there for Build asks instead.
/// - At the top level, for every agent. This covers the project's and the person's own agents, unless an agent's
///   own rule says otherwise.
/// - At the agent's level, for Build, General and Plan, whose asking the mode promises. Plan's and Explore's
///   refusal of edits, which a top-level rule would come after, is said again at their level.
enum OpenCodeRules {
    typealias Member = OrderedJSON.Member

    /// One rule of OpenCode's: what it does with a tool's pattern.
    struct Rule: Equatable, Sendable {
        var pattern: String
        var action: String
        init(_ pattern: String, _ action: String) { self.pattern = pattern; self.action = action }
    }

    /// The tools that ask: every tool that writes is `edit` to OpenCode, and a command is `bash`. Each with its key.
    static let tools: [(tool: String, key: String)] = [("edit", "edi?"), ("bash", "bas?")]
    /// The agents whose rules are said at their own level too, with the tools of each.
    static let agents: [(agent: String, tools: [String])] = [("build", ["edit", "bash"]), ("general", ["edit", "bash"]),
                                                             ("plan", ["edit", "bash"]), ("explore", ["edit"])]
    /// An agent's built-in rules for a tool, before the top level: Plan edits only its plans, Explore nothing.
    static func native(_ agent: String, _ tool: String) -> [Rule] {
        switch (agent, tool) {
        case ("plan", "edit"): [Rule("*", "deny"), Rule(".opencode/plans/*.md", "allow"), Rule("*/opencode/plans/*.md", "allow")]
        case ("explore", "edit"): [Rule("*", "deny")]
        default: []
        }
    }
    /// The tools OpenCode's schema names, in its order: a `permission` it reads has them first, then the rest as written.
    static let declared = ["read", "edit", "glob", "grep", "list", "bash", "task", "external_directory", "todowrite", "question",
                           "webfetch", "websearch", "lsp", "doom_loop", "skill"]

    /// Why a chat with a configuration the app cannot read does not start: Shellstar reads its environment as it opens,
    /// so the variable is put right where Shellstar gets it, and Shellstar opened again.
    static let unreadable = ChatSetupProblem(
        title: "OpenCode can’t start",
        words: "OPENCODE_CONFIG_CONTENT can’t be read: Shellstar was opened with a value that is not JSON or JSONC, so it "
            + "can’t make OpenCode ask before it edits files or runs commands.",
        advice: "Correct the variable or remove it where Shellstar gets it, then quit Shellstar and open it again.")

    /// The inline configuration with the app's rules. It is made from the one the launch has (nil when none) and from
    /// OpenCode's files, as `files` reads them. Nil when the launch's cannot be read as OpenCode reads it: the chat
    /// does not start, as OpenCode would not ask.
    static func config(existing: String?, files: [OrderedJSON]) -> String? {
        var config: [Member] = []
        if let existing, !existing.allSatisfy(\.isWhitespace) {
            guard case .object(let members)? = parse(existing) else { return nil }
            config = members
        }
        var agentList: [Member] = []
        switch config[member: "agent"] {
        case nil: break
        case .object(let members)?: agentList = members
        default: return nil
        }
        guard var top = decoded(config[member: "permission"]),
              agentList.allSatisfy({ if case .object(let settings) = $0.value { decoded(settings[member: "permission"]) != nil } else { false } })
        else { return nil }

        // What the files say, and with the launch's configuration, merged as OpenCode merges them.
        let filed = gathered(files), said = gathered(files + [.object(config)])
        // An object of the app's in place of a file's one action for every tool would drop that action: it goes first.
        if config[member: "permission"] == nil, case .string(let action)? = filed.top { top = [.init("*", .string(action))] }
        for (tool, key) in tools {
            top.removeAll { $0.key == key }
            top.append(.init(key, block(rules(decoded(said.top) ?? [], for: tool))))
        }
        config[member: "permission"] = .object(top)
        for (agent, names) in agents {
            var settings: [Member] = []
            if case .object(let members)? = agentList[member: agent] { settings = members }
            var permission = decoded(settings[member: "permission"]) ?? []
            if settings[member: "permission"] == nil, case .string(let action)? = filed.own[agent] { permission = [.init("*", .string(action))] }
            for tool in names {
                guard let key = tools.first(where: { $0.tool == tool })?.key else { continue }
                permission.removeAll { $0.key == key }
                let list = native(agent, tool) + rules(decoded(said.top) ?? [], for: tool) + rules(decoded(said.own[agent]) ?? [], for: tool)
                permission.append(.init(key, block(list)))
            }
            settings[member: "permission"] = .object(permission)
            agentList[member: agent] = .object(settings)
        }
        config[member: "agent"] = .object(agentList)
        return OrderedJSON.object(config).text
    }

    /// The app's rules for a tool, after the rules in effect (`list`, in OpenCode's order). Every pattern asks, unless
    /// the last rule for every pattern refuses. Then come the rules written after that one: none before it decides
    /// anything, as it matches every pattern.
    static func block(_ list: [Rule]) -> OrderedJSON {
        let last = list.lastIndex { $0.pattern == "*" }
        var members: [Member] = [.init("*", .string(last.map { list[$0].action == "deny" ? "deny" : "ask" } ?? "ask"))]
        for rule in last.map({ Array(list[($0 + 1)...]) }) ?? list where rule.pattern != "*" {
            members[member: rule.pattern] = .string(["allow", "ask", "deny"].contains(rule.action) ? rule.action : "ask")
        }
        return .object(members)
    }

    /// A tool's rules in a `permission` as OpenCode reads it, in order: those of every key that matches the tool.
    static func rules(_ permission: [Member], for tool: String) -> [Rule] {
        permission.flatMap { member -> [Rule] in
            guard matches(tool, member.key) else { return [] }
            switch member.value {
            case .string(let action): return [Rule("*", action)]
            case .object(let patterns): return patterns.compactMap { if case .string(let action) = $0.value { Rule($0.key, action) } else { nil } }
            default: return []
            }
        }
    }

    /// OpenCode's wildcards: "*" for anything, "?" for one character, and a pattern that ends in " *" also matches
    /// what has nothing after its space.
    static func matches(_ text: String, _ pattern: String) -> Bool {
        var expression = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*").replacingOccurrences(of: "\\?", with: ".")
        if expression.hasSuffix(" .*") { expression = String(expression.dropLast(3)) + "( .*)?" }
        guard let regex = try? NSRegularExpression(pattern: "^" + expression + "$", options: .dotMatchesLineSeparators) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// A `permission` as OpenCode reads it: the short form is one action for every tool, and the tools its schema names
    /// come first. Empty for none, nil for one OpenCode would not take.
    static func decoded(_ value: OrderedJSON?) -> [Member]? {
        switch value {
        case nil: return []
        case .string(let action)?: return [.init("*", .string(action))]
        case .object(let members)?:
            return declared.compactMap { name in members.first { $0.key == name } } + members.filter { !declared.contains($0.key) }
        default: return nil
        }
    }

    /// The top-level `permission` of configurations, and that of each of `agents`, merged in order as OpenCode merges
    /// them: each as OpenCode reads it, and one action for every tool taking the place of what came before.
    static func gathered(_ sources: [OrderedJSON]) -> (top: OrderedJSON?, own: [String: OrderedJSON]) {
        func read(_ value: OrderedJSON?) -> OrderedJSON? {
            switch value {
            case .string?: value
            case .object?: decoded(value).map(OrderedJSON.object)
            default: nil
            }
        }
        var top: OrderedJSON?, own: [String: OrderedJSON] = [:]
        for case .object(let source) in sources {
            if let permission = read(source[member: "permission"]) { top = merged(top, permission) }
            guard case .object(let list)? = source[member: "agent"] else { continue }
            for (agent, _) in agents {
                if case .object(let settings)? = list[member: agent], let permission = read(settings[member: "permission"]) {
                    own[agent] = merged(own[agent], permission)
                }
            }
        }
        return (top, own)
    }

    /// Two configurations merged as OpenCode merges its files: objects member by member, each keeping its place, and
    /// anything else replaced by the later one.
    static func merged(_ base: OrderedJSON?, _ over: OrderedJSON) -> OrderedJSON {
        guard case .object(var members)? = base, case .object(let more) = over else { return over }
        for member in more { members[member: member.key] = merged(members[member: member.key], member.value) }
        return .object(members)
    }

    /// The files OpenCode reads its configuration from for a chat in `folder`, as objects, in the order it reads them.
    /// The order is the person's own files, `OPENCODE_CONFIG`, the project's from the top of its git repository (or
    /// of the disk) down to the folder, then those in the `.opencode` folders. Files that cannot be read are left
    /// out: OpenCode would not start with one.
    static func files(folder: String, environment: [String: String]) -> [OrderedJSON] {
        let fm = FileManager.default
        func given(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
        func join(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }
        let home = given("HOME") ?? NSHomeDirectory()
        let own = join(given("XDG_CONFIG_HOME") ?? join(home, ".config"), "opencode")
        var paths = ["config.json", "opencode.json", "opencode.jsonc"].map { join(own, $0) }
        if let named = given("OPENCODE_CONFIG") { paths.append(named) }
        var folders: [String] = []
        var place = URL(fileURLWithPath: folder).standardizedFileURL.path
        while true {
            folders.append(place)
            if place == "/" || fm.fileExists(atPath: join(place, ".git")) { break }
            place = (place as NSString).deletingLastPathComponent
        }
        for name in ["opencode.jsonc", "opencode.json"] { paths += folders.reversed().map { join($0, name) } }
        var hidden = folders.map { join($0, ".opencode") } + [join(home, ".opencode")]
        if let named = given("OPENCODE_CONFIG_DIR") { hidden.append(named) }
        for place in hidden { paths += ["opencode.json", "opencode.jsonc"].map { join(place, $0) } }
        return paths.compactMap { path in
            guard let attributes = try? fm.attributesOfItem(atPath: path), attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? Int ?? 0) < 1 << 20, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
            return parse(text)
        }
    }

    /// JSON with comments and trailing commas (JSONC), as OpenCode takes it in its files and its variable.
    static func parse(_ text: String) -> OrderedJSON? {
        let text = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        return OrderedJSON.parse(text) ?? OrderedJSON.parse(plain(text))
    }

    /// The text without its comments and its trailing commas, outside strings.
    static func plain(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var kept: [Unicode.Scalar] = [], index = 0, quoted = false
        while index < scalars.count {
            let scalar = scalars[index], next = index + 1 < scalars.count ? scalars[index + 1] : nil
            if quoted {
                kept.append(scalar)
                if scalar == "\\", let next { kept.append(next); index += 2; continue }
                if scalar == "\"" { quoted = false }
                index += 1
            } else if scalar == "\"" {
                quoted = true; kept.append(scalar); index += 1
            } else if scalar == "/", next == "/" {
                while index < scalars.count, scalars[index] != "\n" { index += 1 }
            } else if scalar == "/", next == "*" {
                index += 2
                while index < scalars.count, !(scalars[index] == "*" && index + 1 < scalars.count && scalars[index + 1] == "/") { index += 1 }
                index += 2
                kept.append(" ")
            } else {
                kept.append(scalar); index += 1
            }
        }
        // A comma with only space before the end of its object or list.
        var result: [Unicode.Scalar] = []
        quoted = false
        for (position, scalar) in kept.enumerated() {
            if quoted {
                if scalar == "\"", !escaped(kept, position) { quoted = false }
            } else if scalar == "\"" {
                quoted = true
            } else if scalar == ",", let after = kept[(position + 1)...].first(where: { !$0.properties.isWhitespace }), after == "}" || after == "]" {
                continue
            }
            result.append(scalar)
        }
        var string = String.UnicodeScalarView()
        string.append(contentsOf: result)
        return String(string)
    }

    /// Whether the quote at `position` follows an odd number of backslashes.
    private static func escaped(_ scalars: [Unicode.Scalar], _ position: Int) -> Bool {
        var count = 0, index = position - 1
        while index >= 0, scalars[index] == "\\" { count += 1; index -= 1 }
        return count % 2 == 1
    }
}
