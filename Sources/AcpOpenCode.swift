import Foundation

/// OpenCode's rules for the Chat view, in the configuration its program gets inline (`OPENCODE_CONFIG_CONTENT`, which
/// OpenCode reads after its files). The composer's mode says that Build asks before it edits files or runs commands,
/// and Plan before commands. OpenCode's own defaults let every agent use every tool without asking.
///
/// How OpenCode reads rules: as one list, where the last rule that matches a tool and its pattern decides. The list
/// is its defaults, then an agent's built-in rules, then the top-level rules of every file and of the inline
/// configuration, then the agent's own. Version 1 (1.19.6) merges the files' objects, where a key keeps its place, so the
/// app's rules go under keys of their own, which come after all of the person's. Version 2 (2.6.6) puts one file's list after
/// the other's, the inline one last, and reads version 1's `permission` too, with `bash` as `shell` and `task` as `subagent`.
///
/// Nothing is left to the names the app knows: OpenCode 2 ran every command unasked while the app's rule was for `bash`.
/// So the app's rules decide for every agent and every tool, in this order:
/// 1. For every tool, whatever it is called (`every`): ask, or refuse where the agent or the person's last such rule does.
/// 2. The person's rules for tools the app does not know, such as an MCP server's.
/// 3. The tools the app knows (`tools`). Those that change files or run commands ask for every pattern, unless the person's
///    last rule for every pattern refuses, and then come the person's narrower rules: a refusal stays a refusal, and a
///    command they let run stays let. Those that fetch a page or search the web ask unless the person's rules let them. The
///    others, which read or look up in the project, are as OpenCode and the person have them.
/// 4. An agent that only ever works for another one (`children`) can't ask: OpenCode 1 says its question to nobody over ACP, and
///    it stands still for ever. Where it would ask it is refused, with a word to the model on what to do (`refused`): the main
///    agent then does that step, and asks. What the person's rules let it do it does.
/// They stand at the top level, for an agent the app has not found, and at the level of each agent it knows: OpenCode's own,
/// and the project's and the person's, from their files and their Markdown (`agents(in:)`). An agent that the person let
/// run every command asks too, as Build hands it work. An agent with rules in a legacy `mode`, which version 1 merges in
/// after every other source, has the app's there.
enum OpenCodeRules {
    typealias Member = OrderedJSON.Member

    /// One rule of OpenCode's: what it does with a tool's pattern.
    struct Rule: Equatable, Sendable {
        var pattern: String
        var action: String
        init(_ pattern: String, _ action: String) { self.pattern = pattern; self.action = action }
    }
    /// A rule with the tool it is for, a name or a pattern of names.
    struct Said: Equatable, Sendable {
        var tool: String
        var rule: Rule
    }

    /// The app's key for every tool. The person's own is "*", which keeps its place among their keys.
    static let every = "**"
    /// The app's key for the tools that `name` matches: no tool has a space in its name, and a pattern that ends in " *"
    /// also matches what has nothing after its space, in both versions. So it is the same tools under a key of the app's.
    static func key(_ name: String) -> String { name + " *" }
    static func isKey(_ key: String) -> Bool { key == every || key.hasSuffix(" *") }
    /// Whether a rule's name is for every tool.
    static func all(_ tool: String) -> Bool { !tool.isEmpty && tool.allSatisfy { $0 == "*" || $0 == "?" } }

    /// A tool the app knows, by its names in both versions, the ones that rules are asked for first.
    struct Tool: Sendable {
        var keys: [String]
        /// More names of it, in the person's rules.
        var also: [String] = []
        /// It changes files or runs commands: every pattern asks.
        var asks = false
    }
    /// Every tool that writes is `edit` to OpenCode, and a command `bash`, or `shell` in version 2, whose `execute` runs the
    /// model's own code.
    static let tools: [Tool] = [
        Tool(keys: ["edit"], also: ["write", "patch", "apply_patch", "multiedit"], asks: true),
        Tool(keys: ["bash", "shell"], asks: true), Tool(keys: ["execute"], asks: true),
        Tool(keys: ["read"]), Tool(keys: ["glob"]), Tool(keys: ["grep"]), Tool(keys: ["list"]), Tool(keys: ["external_directory"]),
        Tool(keys: ["webfetch"]), Tool(keys: ["websearch"]), Tool(keys: ["codesearch"]), Tool(keys: ["lsp"]), Tool(keys: ["skill"]),
        Tool(keys: ["todoread"]), Tool(keys: ["todowrite"]), Tool(keys: ["question"]), Tool(keys: ["task", "subagent"]),
        Tool(keys: ["doom_loop"]), Tool(keys: ["plan_enter"]), Tool(keys: ["plan_exit"]),
    ]
    /// OpenCode's own agents that a chat uses, and its hidden ones, which use no tool.
    static let agents = ["build", "general", "plan", "explore"], hidden = ["title", "summary"]
    /// Those of them that only another agent starts.
    static let children: Set<String> = ["general", "explore"]
    /// A pattern that no command and no path is, for the model to read: OpenCode names the rules beside a refusal. It is the last
    /// rule, too: a tool whose last one refuses every pattern is not offered at all, and the model would not know why.
    static let refused = "Shellstar: a subagent has no way to ask the person here. Leave this step out and say in your report what is left to do. The main agent can ask"

    /// Where OpenCode keeps what its agents may reach outside the project without asking.
    struct Places: Sendable {
        var home: String, config: String, data: String, temporary: String

        init(_ environment: [String: String]) {
            func given(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
            func join(_ folder: String, _ name: String) -> String { (folder as NSString).appendingPathComponent(name) }
            home = given("HOME") ?? NSHomeDirectory()
            config = join(given("XDG_CONFIG_HOME") ?? join(home, ".config"), "opencode")
            data = join(given("XDG_DATA_HOME") ?? join(home, ".local/share"), "opencode")
            temporary = join(given("TMPDIR") ?? NSTemporaryDirectory(), "opencode")
        }
        /// The person's skills, the long outputs OpenCode puts aside for the model, and its folder for passing things.
        var open: [String] {
            [data + "/tool-output/*", temporary + "/*", config + "/skill/*", config + "/skills/*", home + "/.claude/skills/*", home + "/.agents/skills/*"]
        }
        /// A pattern of paths with the home folder as OpenCode writes it out, which version 2 does only under the tool's own name.
        func full(_ pattern: String) -> String {
            for name in ["~", "$HOME"] {
                if pattern == name { return home }
                if pattern.hasPrefix(name + "/") { return home + pattern.dropFirst(name.count) }
            }
            return pattern
        }
    }

    /// An agent's built-in rules for a tool the app knows, by its first name: what both versions have, and the stricter where
    /// they differ. Nil stands for the top level.
    static func native(_ agent: String?, _ tool: String, _ places: Places) -> [Rule] {
        let allow = [Rule("*", "allow")], deny = [Rule("*", "deny")]
        switch tool {
        case "edit":
            switch agent {
            case "plan": return deny + [".opencode/plans/*.md", "*/opencode/plans/*.md", places.home + "/.opencode/plan/*"].map { Rule($0, "allow") }
            case "explore": return deny
            default: return []
            }
        case "bash", "execute": return []
        case "read": return allow + [Rule("*.env", "ask"), Rule("*.env.*", "ask"), Rule("*.env.example", "allow")]
        case "external_directory":
            let plans = agent == "plan" ? [places.data + "/plans/*", places.home + "/.opencode/plan/*"] : []
            return [Rule("*", "ask")] + (places.open + plans).map { Rule($0, "allow") }
        case "doom_loop": return [Rule("*", "ask")]
        case "plan_enter": return agent == "build" ? allow : deny
        case "plan_exit": return agent == "plan" ? allow : deny
        case "question": return ["general", "explore"].contains(agent) ? deny : allow
        case "todowrite": return ["general", "explore"].contains(agent) ? deny : allow
        case "task": return agent == "explore" ? deny : allow + (agent == "plan" ? [Rule("general", "deny")] : [])
        case "glob", "grep", "list": return allow
        // What leaves the Mac asks: in version 2 a program of the model's fetches by this rule, and it can send as well.
        case "webfetch", "websearch", "codesearch": return [Rule("*", "ask")]
        default: return agent == "explore" ? deny : allow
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
    /// Set for an OpenCode whose subagents may ask, for the helper, which doesn't know the version. Version 2 was not tried.
    static let asksVariable = "SHELLSTAR_OPENCODE_CHILDREN_ASK"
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
    /// - `OPENCODE_SERVER_PASSWORD` is a word made anew for each start. Version 1's agent works through a server of its own on
    ///   127.0.0.1, which without one runs a command for any program that asks it, unasked and outside that one's sandbox.
    ///   It is in the environment alone, as OpenCode reads it nowhere else. Version 2 makes one itself.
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
        let asks = values.removeValue(forKey: asksVariable) != nil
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
        guard let config = config(existing: OrderedJSON.object(base).text, files: files(folder: folder, environment: values), environment: values, childrenAsk: asks)
        else { return nil }
        values[BrowserWiring.opencodeVariable] = config
        values[passwordVariable] = word()
        return values
    }

    static let passwordVariable = "OPENCODE_SERVER_PASSWORD"
    /// 32 random bytes in hex.
    private static func word() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< 4).map { _ in String(format: "%016llx", generator.next() as UInt64) }.joined()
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

    /// A configuration without the app's rules, which `config` says again from the rules in effect. A `permission` or an
    /// agent left empty goes too.
    static func stripped(_ config: [Member]) -> [Member] {
        func without(_ settings: inout [Member]) {
            guard case .object(var rules)? = settings[member: "permission"] else { return }
            rules.removeAll { isKey($0.key) }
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
            list.removeAll { $0.value == .object([]) }
            config[member: section] = list.isEmpty ? nil : .object(list)
        }
        return config
    }

    /// The inline configuration with the app's rules. It is made from the one the launch has (nil when none) and from
    /// OpenCode's files, as `files` reads them. Nil when the launch's cannot be read as OpenCode reads it: the chat
    /// does not start, as OpenCode would not ask.
    static func config(existing: String?, files: [OrderedJSON], environment: [String: String] = [:], childrenAsk: Bool = false) -> String? {
        var config: [Member] = []
        if let existing, !existing.allSatisfy(\.isWhitespace) {
            guard case .object(let members)? = parse(existing) else { return nil }
            config = members
        }
        var lists: [String: [Member]] = [:]
        for section in ["agent", "mode"] {
            switch config[member: section] {
            case nil: lists[section] = []
            case .object(let members)?:
                guard members.allSatisfy({ if case .object(let settings) = $0.value { decoded(settings[member: "permission"]) != nil } else { false } })
                else { return nil }
                lists[section] = members
            default: return nil
            }
        }
        guard var top = decoded(config[member: "permission"]) else { return nil }

        let places = Places(environment), said = gathered(files + [.object(config)])
        func adding(_ rules: [Member], to permission: inout [Member]) {
            permission.removeAll { isKey($0.key) }
            permission += rules
        }
        adding(rules(nil, said.top, places), to: &top)
        config[member: "permission"] = .object(top)
        for agent in agents + said.names.filter({ !agents.contains($0) && !hidden.contains($0) }) + hidden where !said.off.contains(agent) {
            // A mode with rules of its own comes into its agent after everything else, and its rules after the agent's.
            let section = said.modes[agent] == nil ? "agent" : "mode"
            var settings: [Member] = []
            if case .object(let members)? = lists[section]?[member: agent] { settings = members }
            var permission = decoded(settings[member: "permission"]) ?? []
            let own = hidden.contains(agent) ? [.init(every, .string("deny"))]
                : rules(agent, said.top + (said.own[agent] ?? []) + (said.modes[agent] ?? []), places)
            adding(childrenAsk || !said.children.contains(agent) ? own : own.map(refusing), to: &permission)
            settings[member: "permission"] = .object(permission)
            lists[section]?[member: agent] = .object(settings)
        }
        for section in ["agent", "mode"] { if let list = lists[section], !list.isEmpty { config[member: section] = .object(list) } }
        return OrderedJSON.object(config).text
    }

    /// The app's rules for an agent, or for the top level, where `said` are the person's in effect, in OpenCode's order.
    static func rules(_ agent: String?, _ said: [Said], _ places: Places) -> [Member] {
        // For every tool. What the person lets every tool do is not for one that nobody has seen: it asks.
        let general = said.filter { all($0.tool) }.map(\.rule)
        let last = said.lastIndex { all($0.tool) && $0.rule.pattern == "*" }
        let base = last.map { said[$0].rule.action == "deny" ? "deny" : "ask" } ?? (agent == "explore" ? "deny" : "ask")
        let refused = general.suffix(from: (general.lastIndex { $0.pattern == "*" } ?? -1) + 1).filter { $0.action != "allow" }
        var made: [Member] = [.init(every, block([Rule("*", base)] + refused))]
        // The person's for tools the app does not know, which come after that one of theirs.
        let names = Set(tools.flatMap { $0.keys + $0.also })
        for one in last.map({ Array(said[($0 + 1)...]) }) ?? said where !all(one.tool) && !names.contains(one.tool) && !isKey(one.tool) {
            var patterns: [Member] = []
            if case .object(let members)? = made[member: key(one.tool)] { patterns = members }
            // The last rule decides: said again, a pattern goes to the end.
            patterns.removeAll { $0.key == one.rule.pattern }
            patterns.append(.init(one.rule.pattern, .string(known(one.rule.action))))
            made[member: key(one.tool)] = .object(patterns)
        }
        for tool in tools {
            let theirs = said.filter { one in !isKey(one.tool) && (tool.keys + tool.also).contains { matches($0, one.tool) } }.map(\.rule)
            let paths = ["edit", "read", "external_directory"].contains(tool.keys[0])
            let list = (native(agent, tool.keys[0], places) + theirs).map { paths ? Rule(places.full($0.pattern), $0.action) : $0 }
            for name in tool.keys { made.append(.init(key(name), tool.asks ? block(list) : kept(list))) }
        }
        return made
    }

    /// Whether an agent that another one starts asks where a rule says so: one that can be the main one too. Version 1 passes its
    /// question on to nobody. False for one that nobody has described: OpenCode starts none.
    static func asks(_ agent: String, folder: String, environment: [String: String] = env) -> Bool {
        guard !children.contains(agent) else { return false }
        let said = gathered(files(folder: folder, environment: environment))
        return said.names.contains(agent) && !said.children.contains(agent)
    }

    /// A rule for an agent that can't ask: refused where it would.
    private static func refusing(_ rule: Member) -> Member {
        guard case .object(let patterns) = rule.value else { return rule.value == .string("ask") ? Member(rule.key, .object([.init("*", .string("deny")), .init(refused, .string("deny"))])) : rule }
        guard patterns.contains(where: { $0.value == .string("ask") }) else { return rule }
        return Member(rule.key, .object(patterns.map { $0.value == .string("ask") ? Member($0.key, .string("deny")) : $0 } + [.init(refused, .string("deny"))]))
    }

    private static func known(_ action: String) -> String { ["allow", "ask", "deny"].contains(action) ? action : "ask" }

    /// The app's rules for a tool that asks, after the rules in effect (`list`, in OpenCode's order). Every pattern asks,
    /// unless the last rule for every pattern refuses. Then come the rules written after that one: none before it decides
    /// anything, as it matches every pattern.
    static func block(_ list: [Rule]) -> OrderedJSON {
        let last = list.lastIndex { $0.pattern == "*" }
        return patterns(last.map { list[$0].action == "deny" ? "deny" : "ask" } ?? "ask", last.map { Array(list[($0 + 1)...]) } ?? list)
    }
    /// The rules in effect for a tool that need not ask, as they are.
    static func kept(_ list: [Rule]) -> OrderedJSON {
        let last = list.lastIndex { $0.pattern == "*" }
        return patterns(last.map { known(list[$0].action) } ?? "ask", last.map { Array(list[($0 + 1)...]) } ?? list)
    }
    private static func patterns(_ action: String, _ narrower: [Rule]) -> OrderedJSON {
        var members: [Member] = [.init("*", .string(action))]
        for rule in narrower where rule.pattern != "*" {
            members.removeAll { $0.key == rule.pattern }
            members.append(.init(rule.pattern, .string(known(rule.action))))
        }
        return .object(members)
    }

    /// A `permission` as OpenCode reads it, one rule after the other.
    static func said(_ permission: [Member]) -> [Said] {
        permission.flatMap { member -> [Said] in
            switch member.value {
            case .string(let action): return [Said(tool: member.key, rule: Rule("*", action))]
            case .object(let patterns): return patterns.compactMap { if case .string(let action) = $0.value { Said(tool: member.key, rule: Rule($0.key, action)) } else { nil } }
            default: return []
            }
        }
    }
    /// A tool's rules in a `permission` as OpenCode reads it, in order: those of every key that matches the tool.
    static func rules(_ permission: [Member], for tool: String) -> [Rule] { said(permission).filter { matches(tool, $0.tool) }.map(\.rule) }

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

    /// What configurations say, in order: the rules of the top level, of each agent, and of each agent's legacy `mode`; the
    /// agents they name, and the ones they turn off.
    struct Gathered {
        var top: [Said] = [], own: [String: [Said]] = [:], modes: [String: [Said]] = [:], names: [String] = [], off: Set<String> = []
        /// Those that only another agent starts, as the last word on each says (`mode`).
        var children = OpenCodeRules.children
    }
    /// The rules in both versions' forms: version 1's `permission`, merged over the files as it merges them, each as it
    /// reads it, one action for every tool taking the place of what came before; its older `tools`, a list of what is on and
    /// off; and version 2's `permissions`, a list of rules, with its `agents` for `agent`.
    static func gathered(_ sources: [OrderedJSON]) -> Gathered {
        /// Version 1's rules of a place in the configuration, merged so far, and version 2's.
        struct Rules { var first: OrderedJSON?, second: [Said] = [] }
        func read(_ settings: [Member], into rules: inout Rules) {
            var before: [Member] = []
            if case .object(let list)? = settings[member: "tools"] {
                for tool in list {
                    guard case .literal(let on) = tool.value, on == "true" || on == "false" else { continue }
                    // One that is on may be used; that is no word that it need not ask.
                    let passes = tools.contains { !$0.asks && ($0.keys + $0.also).contains(tool.key) }
                    before.append(.init(tool.key, .string(on == "false" ? "deny" : passes ? "allow" : "ask")))
                }
            }
            switch settings[member: "permission"] {
            case .string(let action)?: rules.first = .string(action)
            case .object?:
                if let members = decoded(settings[member: "permission"]) { rules.first = merged(rules.first, merged(.object(before), .object(members))) }
            default: if !before.isEmpty { rules.first = merged(rules.first, .object(before)) }
            }
            guard case .array(let list)? = settings[member: "permissions"] else { return }
            for case .object(let rule) in list {
                guard case .string(let tool)? = rule[member: "action"], case .string(let effect)? = rule[member: "effect"] else { continue }
                var pattern = "*"
                if case .string(let resource)? = rule[member: "resource"] { pattern = resource }
                rules.second.append(Said(tool: tool, rule: Rule(pattern, effect)))
            }
        }
        func list(_ rules: Rules) -> [Said] { said(decoded(rules.first) ?? []) + rules.second }

        var result = Gathered(), top = Rules(), own: [String: Rules] = [:], modes: [String: Rules] = [:]
        for case .object(let source) in sources {
            read(source, into: &top)
            for section in ["agent", "mode", "agents"] {
                guard case .object(let named)? = source[member: section] else { continue }
                for agent in named {
                    guard case .object(let settings) = agent.value else { continue }
                    if !result.names.contains(agent.key) { result.names.append(agent.key) }
                    if section != "mode", case .string(let mode)? = settings[member: "mode"] {
                        if mode == "subagent" { result.children.insert(agent.key) } else { result.children.remove(agent.key) }
                    }
                    for word in ["disable", "disabled"] {
                        if settings[member: word] == .literal("true") { result.off.insert(agent.key) }
                        if settings[member: word] == .literal("false") { result.off.remove(agent.key) }
                    }
                    if section == "mode" {
                        guard ["permission", "permissions", "tools"].contains(where: { settings[member: $0] != nil }) else { continue }
                        read(settings, into: &modes[agent.key, default: Rules()])
                    } else {
                        read(settings, into: &own[agent.key, default: Rules()])
                    }
                }
            }
        }
        result.top = list(top)
        result.own = own.mapValues(list)
        result.modes = modes.mapValues(list)
        return result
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
        let places = Places(environment), home = places.home, own = places.config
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
        func read(_ path: String) -> String? {
            guard let attributes = try? fm.attributesOfItem(atPath: path), attributes[.type] as? FileAttributeType == .typeRegular,
                  (attributes[.size] as? Int ?? 0) < 1 << 20 else { return nil }
            return try? String(contentsOfFile: path, encoding: .utf8)
        }
        return paths.compactMap { read($0).flatMap(parse) } + ([own] + hidden).flatMap { agents(in: $0, read: read) }
    }

    /// The agents of a configuration folder's Markdown files, each as a configuration of its own: `agent/`, `agents/`,
    /// `mode/` and `modes/`, with what stands at the head of the file. One named in the head has that name.
    static func agents(in folder: String, read: (String) -> String?) -> [OrderedJSON] {
        ["agent", "agents", "mode", "modes"].flatMap { kind -> [OrderedJSON] in
            let place = (folder as NSString).appendingPathComponent(kind)
            let files = (try? FileManager.default.subpathsOfDirectory(atPath: place)) ?? []
            return files.filter { $0.hasSuffix(".md") }.sorted().prefix(500).compactMap { file in
                guard let text = read((place as NSString).appendingPathComponent(file)) else { return nil }
                let head = OpenCodeHead.members(text) ?? []
                var name = String(file.dropLast(3))
                if case .string(let own)? = head[member: "name"], !own.isEmpty { name = own }
                let rules = ["permission", "permissions", "tools", "disable", "disabled", "mode"].compactMap { key in head[member: key].map { Member(key, $0) } }
                return .object([.init("agent", .object([.init(name, .object(rules))]))])
            }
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
