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
/// - In the legacy `mode` of those agents, where a file has rules there: OpenCode merges a mode into its agent after
///   every other source, so its rules come after the agent's own. The app's go under keys that agents do not have,
///   `ed?t` and `ba?h`, and so come after them.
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
    /// The same tools' keys in a legacy `mode`, which OpenCode merges into the agent after the agent's own keys.
    static let modeTools: [(tool: String, key: String)] = [("edit", "ed?t"), ("bash", "ba?h")]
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

    /// Why a chat does not start when the person's shell files set the inline configuration to one the app cannot
    /// read. They run for each chat, after the app made its configuration: what they set is in effect from the next try.
    static let shellUnreadable = ChatSetupProblem(
        title: "OpenCode can’t start",
        words: "OPENCODE_CONFIG_CONTENT can’t be read: the shell’s startup files set it to a value that is not JSON or JSONC, "
            + "so Shellstar can’t make OpenCode ask before it edits files or runs commands.",
        advice: "Correct the variable where your shell sets it, such as ~/.zshrc or ~/.zprofile, or remove it there, then send the message again.")

    // MARK: After the person's shell files

    /// The app's own inline configuration for the chat, as it made it, beside OpenCode's variable. The person's shell
    /// files run after the app set both, and may set OpenCode's variable again: the helper then adds to theirs what
    /// the app's adds, and the app's rules after it (see `guarded`). OpenCode never sees this one.
    static let ownVariable = "SHELLSTAR_OPENCODE_CONFIG"
    /// OpenCode's variable for rules over the whole of its configuration, which it merges in after the inline one.
    static let permissionVariable = "OPENCODE_PERMISSION"
    /// What the helper says on the agent's output, where the app reads it in order, when it does not start the agent.
    static let refusalMark = "shellstar-setup: opencode-config"

    /// Whether a launch is the Chat view's OpenCode: its agent on pipes, whose first word is "acp".
    static func guards(_ tool: String, words: [String]) -> Bool { tool == "opencode" && words.first == "acp" }

    /// The environment the Chat view's OpenCode starts with, made in the app's helper just before it becomes the
    /// harness or the launcher that starts it: after the person's shell files ran, which can set any variable again.
    /// - The inline configuration in effect is theirs, with what the app's adds to it (its browser, its hooks' plugin,
    ///   the project's instructions), or the app's alone when they did not touch it.
    /// - `OPENCODE_PERMISSION`, which OpenCode would merge in after the app's rules, goes into the inline configuration
    ///   before them. OpenCode skips one that is not JSON, and so does this.
    /// - The app's rules are made again from that and from the files that the environment now names, so the
    ///   person's own and the app's both apply.
    /// Nil when the inline configuration in effect cannot be read: the chat does not start, as OpenCode would not ask.
    static func guarded(_ environment: [String: String], folder: String) -> [String: String]? {
        var values = environment
        func blank(_ text: String?) -> Bool { text?.allSatisfy(\.isWhitespace) ?? true }
        func members(_ text: String?) -> [Member]? {
            guard !blank(text), let text else { return [] }
            guard case .object(let members)? = parse(text) else { return nil }
            return members
        }
        let own = values.removeValue(forKey: ownVariable), current = values[BrowserWiring.opencodeVariable]
        guard var base = members(current) else { return nil }
        // Their shell files set it again, or took it away: theirs goes over the app's. The app's top-level rules were
        // made from what the app had, which theirs takes the place of, and are made again below from theirs.
        if let own, current != own, var mine = members(own).map(stripped) {
            mine[member: "permission"] = nil
            base = overlay(mine, base)
        }
        base = stripped(base)
        if let extra = values.removeValue(forKey: permissionVariable), !blank(extra), let rules = OrderedJSON.parse(extra) {
            base[member: "permission"] = merged(base[member: "permission"], rules)
        }
        guard let config = config(existing: OrderedJSON.object(base).text, files: files(folder: folder, environment: values)) else { return nil }
        values[BrowserWiring.opencodeVariable] = config
        return values
    }

    /// The helper's `--asks <program> [words…]`, for the Chat view's OpenCode on oMLX, which omlx-cli starts: it
    /// becomes the program with the environment of `guarded`, or does not start it.
    static func guarding(_ arguments: [String], environment: [String: String], folder: String) -> EngineRun.Step {
        guard let name = arguments.first, !name.isEmpty else { return .say("Usage: --asks <program> [arguments]", 2) }
        guard let program = EngineRun.find(name, in: environment) else { return .say("\(name) isn't on the PATH.", 127) }
        guard let values = guarded(environment, folder: folder) else { return refusal }
        return .become(program, Array(arguments.dropFirst()), values)
    }

    /// What the helper does in place of starting OpenCode with a configuration the app cannot read.
    static let refusal = EngineRun.Step.refuse(refusalMark, shellUnreadable.words)

    /// The person's configuration over the app's, as OpenCode merges two of its files: objects member by member, each
    /// keeping its place, anything else theirs, and the lists of plugins and of instructions joined, theirs first.
    static func overlay(_ mine: [Member], _ theirs: [Member]) -> [Member] {
        var result = mine
        for member in theirs {
            if ["plugin", "instructions"].contains(member.key), case .array(let first) = member.value,
               case .array(let added)? = result[member: member.key] {
                result[member: member.key] = .array(first + added.filter { !first.contains($0) })
            } else {
                result[member: member.key] = merged(result[member: member.key], member.value)
            }
        }
        return result
    }

    /// A configuration that a recipe wrote again over the guarded one (`written`, with its provider and its model), with
    /// the rules back as `guarded` has them. The recipe writes its keys sorted, which would put the app's rules before
    /// the person's, and OpenCode's last rule decides. Nil when either cannot be read.
    static func restored(_ written: String, rules guarded: String) -> String? {
        guard case .object(var config)? = parse(written), case .object(let rules)? = parse(guarded) else { return nil }
        for key in ["permission", "agent", "mode"] { config[member: key] = rules[member: key] }
        return OrderedJSON.object(config).text
    }

    /// A configuration without the app's rules, which `config` says again from the rules in effect. A `permission` left
    /// empty goes too, so that a file's one action for every tool is put first again.
    static func stripped(_ config: [Member]) -> [Member] {
        let keys = Set((tools + modeTools).map(\.key))
        func without(_ settings: inout [Member]) {
            guard case .object(var rules)? = settings[member: "permission"] else { return }
            rules.removeAll { keys.contains($0.key) }
            settings[member: "permission"] = rules.isEmpty ? nil : .object(rules)
        }
        var config = config
        without(&config)
        for section in ["agent", "mode"] {
            guard case .object(var list)? = config[member: section] else { continue }
            for index in list.indices {
                guard case .object(var settings) = list[index].value else { continue }
                without(&settings)
                list[index].value = .object(settings)
            }
            config[member: section] = .object(list)
        }
        return config
    }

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
        var modeList: [Member] = []
        switch config[member: "mode"] {
        case nil: break
        case .object(let members)?: modeList = members
        default: return nil
        }
        func readable(_ list: [Member]) -> Bool {
            list.allSatisfy { if case .object(let settings) = $0.value { decoded(settings[member: "permission"]) != nil } else { false } }
        }
        guard var top = decoded(config[member: "permission"]), readable(agentList), readable(modeList) else { return nil }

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
        // A mode with rules of its own comes into its agent after everything else, and its rules after the agent's.
        for (agent, names) in agents {
            guard let ruled = said.modes[agent] else { continue }
            var settings: [Member] = []
            if case .object(let members)? = modeList[member: agent] { settings = members }
            var permission = decoded(settings[member: "permission"]) ?? []
            if settings[member: "permission"] == nil, case .string(let action)? = filed.modes[agent] { permission = [.init("*", .string(action))] }
            for tool in names {
                guard let key = modeTools.first(where: { $0.tool == tool })?.key else { continue }
                permission.removeAll { $0.key == key }
                let list = native(agent, tool) + rules(decoded(said.top) ?? [], for: tool) + rules(decoded(said.own[agent]) ?? [], for: tool)
                    + rules(decoded(ruled) ?? [], for: tool)
                permission.append(.init(key, block(list)))
            }
            settings[member: "permission"] = .object(permission)
            modeList[member: agent] = .object(settings)
        }
        if !modeList.isEmpty { config[member: "mode"] = .object(modeList) }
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

    /// The top-level `permission` of configurations, that of each of `agents`, and that of each one's legacy `mode`,
    /// merged in order as OpenCode merges them: each as OpenCode reads it, and one action for every tool taking the
    /// place of what came before.
    static func gathered(_ sources: [OrderedJSON]) -> (top: OrderedJSON?, own: [String: OrderedJSON], modes: [String: OrderedJSON]) {
        func read(_ value: OrderedJSON?) -> OrderedJSON? {
            switch value {
            case .string?: value
            case .object?: decoded(value).map(OrderedJSON.object)
            default: nil
            }
        }
        var top: OrderedJSON?, own: [String: OrderedJSON] = [:], modes: [String: OrderedJSON] = [:]
        func each(_ section: OrderedJSON?, into found: inout [String: OrderedJSON]) {
            guard case .object(let list)? = section else { return }
            for (agent, _) in agents {
                if case .object(let settings)? = list[member: agent], let permission = read(settings[member: "permission"]) {
                    found[agent] = merged(found[agent], permission)
                }
            }
        }
        for case .object(let source) in sources {
            if let permission = read(source[member: "permission"]) { top = merged(top, permission) }
            each(source[member: "agent"], into: &own)
            each(source[member: "mode"], into: &modes)
        }
        return (top, own, modes)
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
