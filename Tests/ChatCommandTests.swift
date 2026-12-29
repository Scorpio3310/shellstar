import Foundation
import Synchronization
import SwiftUI

/// Claude Code's answer to `initialize` and the skills of its `system/init`, as recorded from 2.1.353 (session.jsonl).
func recordedClaudeCommands() -> (commands: [ClaudeStreamJSON], skills: [String]) {
    let text = (try? String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/session.jsonl", encoding: .utf8)) ?? ""
    var commands: [ClaudeStreamJSON] = [], skills: [String] = []
    for line in text.split(separator: "\n") where line.hasPrefix("< ") {
        guard let value = ClaudeStreamJSON.parse(line.dropFirst(2)) else { continue }
        if commands.isEmpty, let listed = value["response"]?["response"]?["commands"]?.array { commands = listed }
        if skills.isEmpty, value["subtype"]?.string == "init", let named = value["skills"]?.array { skills = named.compactMap(\.string) }
    }
    return (commands, skills)
}

extension Tests {
    /// The composer's `/` menu: the commands each engine offers, how the menu finds and runs them, and the app's own
    /// panels for the ones a harness has only in its terminal. SHELLSTAR_TEST_ONLY=chatcommands runs these alone.
    static func chatCommands(_ root: URL) async throws {
        chatCommandLines()
        chatCommandTranscript()
        try await chatCommandDefaultRun()
        chatCommandClaude()
        chatCommandCodex(root)
        chatCommandMenu()
        try await chatCommandClaudeEngine()
        try await chatCommandCodexEngine(root)
        try await chatCommandController()
        await chatMentions(root)
        chatCommandCapabilities()
        await chatComposerMenuKeys(root)
        try await chatQueue(root)
        try await chatEarly(root)
        try await chatForms(root)
        try await chatSteer()
        try await chatMidway()
        try await chatOwnWords()
        try await chatCommandWays(root)
        try await chatModelItems()
        try await chatChoices(root)
        try await chatLooks(root)
        try await modelPanel(root)              // ModelPanelTests.swift
        await chatContextNoteChoice(root)
    }

    /// The line a command makes for the harness, with what follows its name, trimmed.
    static func chatCommandLines() {
        let compact = ChatCommand(name: "compact", description: "Free up context", argumentHint: "<instructions>", kind: .engine)
        check(compact.line() == "/compact", "a command without arguments is its name after a slash")
        check(compact.line("  keep the tests \n") == "/compact keep the tests", "what follows the name is trimmed and goes after a space")
        check(compact.id == "compact", "a command is known by its name")
    }

    /// The transcript keeps the newest list an engine said, whole, and a subagent's list is not the chat's.
    static func chatCommandTranscript() {
        var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/Users/person/project", model: "m", permission: .ask))
        check(chat.commands.isEmpty, "a chat has no commands until its engine says them")
        let first = [ChatCommand(name: "compact", description: "", kind: .engine),
                     ChatCommand(name: "greet", description: "", kind: .skill, source: .project)]
        chat.apply(.commands(first))
        check(chat.commands == first, "the engine's list is the chat's")
        chat.apply(.child(of: "agent", .commands([])))
        check(chat.commands == first, "a subagent's list does not replace the chat's")
        chat.apply(.commands([first[1]]))
        check(chat.commands.map(\.name) == ["greet"], "a new list replaces the one before, whole")
        check(chat.title == nil, "a conversation has no name until the harness gives it one")
        chat.apply(.title("  Fix the cart total \n"))
        chat.apply(.title(" "))
        chat.apply(.child(of: "agent", .title("Explore")))
        check(chat.title == "Fix the cart total", "the harness's name for the conversation, trimmed; an empty one or a subagent's changes nothing")
    }

    /// An engine that does nothing of its own with commands sends them as a message that begins with them, as the
    /// harness's terminal takes them.
    static func chatCommandDefaultRun() async throws {
        let engine = FakeChatEngine()
        check(engine.commands.isEmpty, "an engine says no commands unless it has some")
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "m", permission: .ask))
        try await engine.run(ChatCommand(name: "hello", description: "", argumentHint: "[name]", kind: .prompt), arguments: "someone")
        check(await engine.asked.last == "send /hello someone", "a command goes to the harness as its line: \(await engine.asked)")
        await engine.stop()
    }
}

extension Tests {
    // MARK: Where the commands come from

    /// Claude Code's commands as 2.1.353 answered `initialize`: what it runs itself, what goes to the model as a skill
    /// or a prompt, and the ones it keeps only to say they are gone.
    static func chatCommandClaude() {
        let recorded = recordedClaudeCommands()
        check(recorded.commands.count == 44 && recorded.skills.count == 16, "The recording has Claude Code's 44 commands and 16 skills")
        let list = ChatCommand.claude(recorded.commands, skills: recorded.skills)
        func named(_ name: String) -> ChatCommand? { list.first { $0.name == name } }
        check(list.count == 43 && named("agents") == nil, "A command Claude Code says is removed is left out: \(list.count)")
        check(named("compact")?.kind == .engine && named("compact")?.argumentHint == "<optional custom summarization instructions>"
              && named("clear")?.aliases == ["reset", "new"] && named("clear")?.kind == .engine && named("rename")?.kind == .engine,
              "What Claude Code runs itself is the engine's, with its argument hint and aliases")
        check(named("code-review")?.kind == .skill && named("code-review")?.aliases == ["review"] && named("dataviz")?.kind == .skill
              && named("dataviz")?.description == "Bundled command 3, in short.",
              "A skill goes to the model as a skill, said in the menu's shorter words")
        check(named("init")?.kind == .prompt && named("security-review")?.kind == .prompt && named("init")?.source == .builtIn,
              "A built-in that writes a prompt is a prompt")
        let more = ChatCommand.claude([ClaudeStreamJSON.parse(#"{"name":"hello","description":"Say hello","argumentHint":"[name]","builtin":false,"source":"projectSettings"}"#)!],
                                      skills: ["greet"], named: ["hello", "greet"])
        check(more.map(\.name) == ["hello", "greet"] && more[0].source == .project && more[0].kind == .prompt && more[1].kind == .skill,
              "A project's own command is the project's, and a skill only the init line names comes after the rest")
    }

    /// Codex's commands: the app's fixed list, the skills `skills/list` names and the person's prompt files, filled
    /// in as Codex's terminal fills them.
    static func chatCommandCodex(_ root: URL) {
        let answer = codexJSON(#"{"data":[{"cwd":"/Users/person/project","errors":[],"skills":[{"name":"greet","description":"Greets the person","path":"/Users/person/.codex/skills/greet/SKILL.md","scope":"user","enabled":true,"pluginId":null},{"name":"tidy","description":"Tidies the project","interface":{"shortDescription":"Tidy up"},"path":"/Users/person/project/.agents/skills/tidy/SKILL.md","scope":"repo","enabled":true},{"name":"imagegen","description":"Make an image","path":"/x/SKILL.md","scope":"system","enabled":true},{"name":"off","description":"","path":"/y","scope":"user","enabled":false}]}]}"#)
        let skills = ChatCommand.codexSkills(answer)
        check(skills.map(\.name) == ["tidy", "greet", "imagegen"] && skills.map(\.source) == [.project, .user, .system]
              && skills[0].description == "Tidy up" && skills[0].path == "/Users/person/project/.agents/skills/tidy/SKILL.md" && skills.allSatisfy { $0.kind == .skill },
              "Codex's skills, enabled ones, the project's first, each with its path for the skill input: \(skills.map(\.name))")

        let prompts = root.appendingPathComponent("codex-prompts")
        try? FileManager.default.createDirectory(at: prompts, withIntermediateDirectories: true)
        try? "---\ndescription: \"Say hello\"\nargument-hint: NAME=\n---\nSay hello to $NAME and $1, about $ARGUMENTS. It costs $$5.\n"
            .write(to: prompts.appendingPathComponent("hello.md"), atomically: true, encoding: .utf8)
        try? "Review $FILE for $FOCUS\n".write(to: prompts.appendingPathComponent("look.md"), atomically: true, encoding: .utf8)
        try? "not a prompt".write(to: prompts.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let found = ChatCommand.codexPrompts(in: prompts)
        check(found.map(\.name) == ["prompts:hello", "prompts:look"] && found[0].description == "Say hello" && found[0].argumentHint == "NAME="
              && found[1].argumentHint == "FILE= FOCUS=" && found[1].description == "Review $FILE for $FOCUS" && found.allSatisfy { $0.kind == .prompt },
              "Prompt files are /prompts:<name>, with their front matter's words, or their placeholders and first line")
        let body = ChatCommand.body((try? String(contentsOf: prompts.appendingPathComponent("hello.md"), encoding: .utf8)) ?? "")
        check(ChatCommand.expand(prompt: body, arguments: #"NAME=Ana Bo "the cart""#) == "Say hello to Ana and Bo, about Bo the cart. It costs $5.",
              "A prompt's placeholders are filled as Codex fills them: named, by number, all, and $$: \(ChatCommand.expand(prompt: body, arguments: #"NAME=Ana Bo "the cart""#))")
        check(ChatCommand.expand(prompt: "Fix $1 then $2 ($UNKNOWN)", arguments: "a") == "Fix a then  ($UNKNOWN)",
              "A number with no word is left empty, and a name with no value stays as it is")
        check(ChatCommand.words(#"one "two three" '' four"#) == ["one", "two three", "", "four"], "Words split as a shell splits them")
    }

    // MARK: The menu

    static func chatCommandMenu() {
        let recorded = recordedClaudeCommands()
        let claude = ChatCommand.menu(engine: ChatCommand.claude(recorded.commands, skills: recorded.skills), harness: "claude")
        func named(_ name: String) -> ChatCommand? { claude.first { $0.name == name } }
        check(named("model")?.kind == .app(.model) && named("mcp")?.kind == .app(.mcp) && named("context")?.kind == .app(.usage)
              && named("permissions")?.kind == .app(.permissions) && named("resume")?.kind == .app(.resume) && named("rename")?.kind == .app(.rename),
              "The app's panels take the place of Claude Code's commands that do the same")
        check(named("usage")?.kind == .engine && named("compact")?.kind == .engine && named("review") == nil,
              "What Claude Code answers itself stays its own, and /review stays code-review's alias")
        check(["heapdump", "workflow-launch-exec", "__remote-workflow", "agents"].allSatisfy { named($0) == nil },
              "Claude Code's internal commands are not in the menu")
        check(named("memory")?.kind == .terminal && named("login")?.kind == .terminal && named("release-notes")?.tag == .terminal,
              "What only Claude Code's terminal has is in the menu, and moves the chat there")
        check(Set(claude.map(\.name)).count == claude.count, "Each command is in the menu once")

        let all = ChatSlashMenu(commands: claude, query: "")
        check(all.sections.map(\.title) == ["Conversation", "Settings", "Skills and commands", "In Terminal"]
              && all.sections[0].rows.prefix(2).map(\.command.name) == ["compact", "clear"]
              && all.sections[1].rows.prefix(4).map(\.command.name) == ["model", "permissions", "mcp", "skills"]
              && all.sections[2].note == "built-in" && all.rows.count == claude.count,
              "With nothing typed the menu lists every command in its group, in the mock's order: \(all.sections.map { "\($0.title) \($0.rows.prefix(4).map(\.command.name))" })")
        let typed = ChatSlashMenu(commands: claude, query: "re")
        let names = typed.rows.map(\.command.name)
        check(typed.sections.count == 1 && typed.sections[0].title == "Matches" && typed.sections[0].note == "\(names.count) of \(claude.count)"
              && names.first.map { $0.hasPrefix("re") } == true && names.last.map { named($0)?.kind == .terminal } == true,
              "Typed, the menu is one list of matches, names that begin with it first and the terminal's last: \(names)")
        let review = typed.rows.first { $0.command.name == "code-review" }
        check(review?.alias == "review" && typed.rows.first { $0.command.name == "rename" }?.matched == [0, 1]
              && typed.rows.first { $0.command.name == "security-review" }?.matched == [9, 10],
              "An alias that matched is said, and the matched letters of a name are marked")
        check(ChatSlashMenu(commands: claude, query: "cmpct").rows.first?.command.name == "compact"
              && ChatSlashMenu(commands: claude, query: "zzz").rows.isEmpty, "Letters in order find a name, and nothing matches nothing")
        check(ChatSlashMenu.query("/") == "" && ChatSlashMenu.query("/re") == "re" && ChatSlashMenu.query("/rename x") == nil
              && ChatSlashMenu.query("hello") == nil && ChatSlashMenu.query("//x") == nil,
              "The menu shows while a slash and a word are typed, and not once words follow")
        check(ChatSlashMenu.split("/rename  Cart fix ")! == ("rename", "Cart fix") && ChatSlashMenu.split("/compact")! == ("compact", "")
              && ChatSlashMenu.split("compact") == nil && ChatSlashMenu.split("/") == nil, "A typed command splits into its name and words")
        check(named("code-review")?.shortHint == "[low|…|max]" && named("compact")?.shortHint == "" && named("loop")?.shortHint == "[interval]"
              && named("rename")?.shortHint == "[name]" && named("compact")?.tooltip.contains("<optional custom summarization instructions>") == true,
              "A hint is written in brackets, a list of choices shortened; one too long for the row is in its tooltip, never cut")
        let codexMenu = ChatCommand.menu(engine: ChatCommand.codex, harness: "codex")
        // The app's panels, what only the terminal has, and the built-ins it has words of its own for.
        func ours(_ command: ChatCommand) -> Bool {
            if case .app = command.kind { return true }
            return command.kind == .terminal || command.source == .builtIn && ChatCommand.own(command.name, harness: "claude") != nil
        }
        let described = (claude + codexMenu).filter(ours)
        let long = described.filter { $0.description.count > ChatCommand.shortest }.map { "/\($0.name): \($0.description)" }
        check(long.isEmpty && named("clear")?.description == "Start a new conversation" && named("recap")?.description == "A one-line recap of the session"
              && codexMenu.first { $0.name == "init" }?.description == "Write AGENTS.md for this project" && named("init")?.description == "Write CLAUDE.md for this project",
              "The harnesses' own commands are said in the app's words, \(ChatCommand.shortest) characters at most: \(long)")
        let files = ["claude": "CLAUDE.md", "codex": "AGENTS.md", "opencode": "AGENTS.md", "omp": "AGENTS.md", "qwen": "QWEN.md",
                     "copilot": "copilot-instructions.md"]
        check(files.allSatisfy { ChatCommand.own("init", harness: $0.key)?.contains($0.value) == true } && ChatCommand.own("init", harness: "hermes") == nil
              && ChatCommand.instructions == files && files.keys.allSatisfy { ChatCommand.own("init", harness: $0)!.count <= ChatCommand.shortest },
              "/init names the file that the harness writes, and says the harness's own words where that is not known")
        check(ChatCommand(name: "batch", description: "", argumentHint: "<instruction>", kind: .prompt).needsArguments && named("rename")?.needsArguments == false
              && named("compact")?.argumentHint.hasPrefix("<optional") == true && named("compact")?.needsArguments == false && named("effort")?.needsArguments == false,
              "A hint in angle brackets needs words, unless it says that they are optional: \(named("compact")?.argumentHint ?? "-")")
        check(ChatComposerKeys.moved(0, by: -1, count: 5) == 4 && ChatComposerKeys.moved(4, by: 1, count: 5) == 0 && ChatComposerKeys.moved(2, by: 1, count: 0) == 0,
              "The arrows go round the list")

        let codex = ChatCommand.menu(engine: ChatCommand.codex + [ChatCommand(name: "tidy", description: "", kind: .skill, source: .project)], harness: "codex")
        let codexAll = ChatSlashMenu(commands: codex, query: "")
        check(codexAll.sections[0].rows.prefix(3).map(\.command.name) == ["compact", "new", "resume"]
              && codex.first { $0.name == "review" }?.kind == .app(.review) && codex.first { $0.name == "permissions" }?.aliases == ["approvals"]
              && codex.first { $0.name == "new" }?.aliases == ["clear"] && codex.first { $0.name == "diff" }?.kind == .terminal,
              "Codex's menu: its terminal's commands as the app does them, Review as a panel, and what only its terminal has: \(codexAll.sections[0].rows.map(\.command.name))")
    }

    // MARK: The engines

    /// Claude Code's engine says the commands as `initialize` lists them, a new conversation after /clear, and the
    /// name it gives the conversation; the panels' requests go as Claude Code's own.
    static func chatCommandClaudeEngine() async throws {
        let link = CommandLink()
        let engine = ClaudeStreamEngine(patience: .seconds(2)) { _, _ in link.claude }
        let events = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "m", permission: .ask))
        guard let initialize = await link.request("initialize") else { return check(false, "Claude Code is asked to initialize") }
        let recorded = recordedClaudeCommands()
        link.play(ClaudeStreamJSON.object(["type": .string("control_response"), "response": .object([
            "subtype": .string("success"), "request_id": .string(initialize), "response": .object(["commands": .array(recorded.commands)])])]).text)
        check(await events.wait { $0.contains { if case .commands(let list) = $0 { list.count == 43 } else { false } } },
              "The engine says Claude Code's commands once it has answered initialize")
        check(engine.commands.first { $0.name == "code-review" }?.kind == .prompt, "Before the init line, a skill is not known as one")
        link.play(#"{"type":"system","subtype":"init","session_id":"aaaaaaaa-1111-4111-8111-111111111111","model":"m","cwd":"/Users/person/project","tools":[],"mcp_servers":[],"permissionMode":"default","slash_commands":["compact"],"skills":["code-review"]}"#)
        check(await events.wait { _ in engine.commands.first { $0.name == "code-review" }?.kind == .skill }, "The init line's skills are skills")
        let said = events.all.filter { if case .commands = $0 { true } else { false } }.count
        link.play(#"{"type":"system","subtype":"init","session_id":"aaaaaaaa-1111-4111-8111-111111111111","model":"m","cwd":"/Users/person/project","tools":[],"mcp_servers":[],"permissionMode":"default","slash_commands":["compact"],"skills":["code-review"]}"#)
        try? await Task.sleep(for: .milliseconds(100))
        check(events.all.filter { if case .commands = $0 { true } else { false } }.count == said, "The same list is not said again with every turn")

        link.play(#"{"type":"system","subtype":"session_title_changed","title":"Probe chat","session_id":"aaaaaaaa-1111-4111-8111-111111111111"}"#)
        link.play(#"{"type":"conversation_reset","new_conversation_id":"bbbbbbbb-2222-4222-8222-222222222222","trigger":"clear","session_id":"aaaaaaaa-1111-4111-8111-111111111111"}"#)
        check(await events.wait { $0.contains { if case .cleared(session: "bbbbbbbb-2222-4222-8222-222222222222") = $0 { true } else { false } } }
              && events.all.contains { if case .title("Probe chat") = $0 { true } else { false } },
              "Claude Code's conversation_reset is a new conversation, and session_title_changed the conversation's name")

        let asking = Task { try await engine.control("mcp_status") }
        guard let status = await link.request("mcp_status") else { return check(false, "The MCP panel asks mcp_status") }
        link.play(ClaudeStreamJSON.object(["type": .string("control_response"), "response": .object(["subtype": .string("success"), "request_id": .string(status),
            "response": ClaudeStreamJSON.parse(#"{"mcpServers":[{"name":"nowhere","status":"failed","error":"Connection closed","config":{"type":"stdio","command":"/usr/bin/false","args":[]},"scope":"project"},{"name":"docs","status":"connected","config":{"url":"http://localhost:9"},"scope":"user","tools":[{"name":"a"},{"name":"b"}]}]}"#)!])]).text)
        let servers = ChatServer.claude(try await asking.value)
        check(servers.map(\.name) == ["nowhere", "docs"] && servers[0].detail == "Connection closed" && servers[0].state == "Failed"
              && servers[1].state == "2 tools" && servers[1].detail == "user · http://localhost:9",
              "mcp_status's servers, each with how it is doing: \(servers.map { "\($0.state) \($0.detail)" })")
        let toggling = Task { try await engine.control("mcp_toggle", ["serverName": .string("docs"), "enabled": .bool(false)]) }
        guard let toggle = await link.request("mcp_toggle") else { return check(false, "A server is turned off with mcp_toggle") }
        check(link.written.last { $0["request_id"]?.string == toggle }?["request"] == ClaudeStreamJSON.parse(#"{"subtype":"mcp_toggle","serverName":"docs","enabled":false}"#),
              "mcp_toggle names the server and whether it is on")
        link.play(#"{"type":"control_response","response":{"subtype":"error","request_id":"\#(toggle)","error":"No such server"}}"#)
        do { _ = try await toggling.value; check(false, "Claude Code's refusal is the panel's error") }
        catch { check(error as? ChatEngineError == .refused("No such server"), "Claude Code's refusal is the panel's error") }

        let settings = ClaudeStreamJSON.parse(#"{"effective":{"permissions":{"allow":["Bash(npm test:*)"],"deny":["Read(./secret.txt)"]}},"sources":[{"source":"projectSettings","settings":{"permissions":{"allow":["Bash(npm test:*)"],"deny":["Read(./secret.txt)"]}}},{"source":"userSettings","settings":{"permissions":{"allow":["WebFetch(domain:svelte.dev)"],"ask":["Bash(git push:*)"]}}}]}"#)
        let rules = ChatRules.claude(settings, folder: "/Users/person/project")
        check(rules.rules(.allow).map(\.rule) == ["Bash(npm test:*)", "WebFetch(domain:svelte.dev)"] && rules.rules(.allow).map(\.place) == ["This project", "You · all projects"]
              && rules.rules(.ask).map(\.rule) == ["Bash(git push:*)"] && rules.rules(.deny).first?.file == "/Users/person/project/.claude/settings.json",
              "get_settings' rules, each with where it is kept: \(rules.rules.map { "\($0.kind) \($0.rule) \($0.place)" })")
        await engine.stop()
    }

    /// Codex's engine does its terminal's commands with the app server's requests: /compact, /new, a skill, a prompt
    /// file, Rename and Review, and lists the project's skills when the menu asks.
    static func chatCommandCodexEngine(_ root: URL) async throws {
        let home = root.appendingPathComponent("codex-home")
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("prompts"), withIntermediateDirectories: true)
        try "Say hello to $NAME.\n".write(to: home.appendingPathComponent("prompts/hello.md"), atomically: true, encoding: .utf8)
        let before = ProcessInfo.processInfo.environment["CODEX_HOME"]
        setenv("CODEX_HOME", home.path, 1)
        defer { if let before { setenv("CODEX_HOME", before, 1) } else { unsetenv("CODEX_HOME") } }

        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10", fresh = "019b3c2e-aaaa-7a52-9d0e-3c5a1f2b7e10"
        let opened = try String(contentsOfFile: "Tests/Fixtures/codex-app-server/session.jsonl", encoding: .utf8)
            .split(separator: "\n").first { $0.hasPrefix(#"< {"id":2,"result":{"thread""#) }.map { String($0.dropFirst(2)) } ?? ""
        func turn(_ id: String, _ status: String) -> String {
            #"{"id":"\#(id)","items":[],"status":"\#(status)","error":null,"startedAt":1797300010,"completedAt":null,"durationMs":null,"rootTurnId":null,"clientTurnId":null}"#
        }
        func item(_ method: String, _ turnID: String, _ item: String, on: String = thread) -> CodexScript.Step {
            .server(#"{"method":"\#(method)","params":{"threadId":"\#(on)","turnId":"\#(turnID)","item":\#(item)}}"#)
        }
        let steps: [CodexScript.Step] = try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"skills/list","params":{}}"#),
            .server(#"{"id":3,"result":{"data":[{"cwd":"/Users/person/project","errors":[],"skills":[{"name":"tidy","description":"Tidies the project","path":"/Users/person/project/.agents/skills/tidy/SKILL.md","scope":"repo","enabled":true}]}]}}"#),
            .app(#"{"id":4,"method":"thread/compact/start","params":{}}"#),
            .server(#"{"id":4,"result":{}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(thread)","turn":\#(turn("t-compact", "inProgress"))}}"#),
            item("item/started", "t-compact", #"{"type":"contextCompaction","id":"c-1"}"#),
            item("item/completed", "t-compact", #"{"type":"contextCompaction","id":"c-1"}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":\#(turn("t-compact", "completed"))}}"#),
            .app(#"{"id":5,"method":"thread/name/set","params":{}}"#),
            .server(#"{"id":5,"result":{}}"#),
            .server(#"{"method":"thread/name/updated","params":{"threadId":"\#(thread)","threadName":"Cart fix"}}"#),
            .app(#"{"id":6,"method":"turn/start","params":{}}"#),
            .server(#"{"id":6,"result":{"turn":\#(turn("t-skill", "inProgress"))}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":\#(turn("t-skill", "completed"))}}"#),
            .app(#"{"id":7,"method":"turn/start","params":{}}"#),
            .server(#"{"id":7,"result":{"turn":\#(turn("t-prompt", "inProgress"))}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":\#(turn("t-prompt", "completed"))}}"#),
            .app(#"{"id":8,"method":"review/start","params":{}}"#),
            .server(#"{"id":8,"result":{"turn":\#(turn("t-review", "inProgress")),"reviewThreadId":"\#(thread)"}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(thread)","turn":\#(turn("t-review", "inProgress"))}}"#),
            item("item/completed", "t-review", #"{"type":"enteredReviewMode","id":"r-1","review":"current changes"}"#),
            item("item/completed", "t-review", #"{"type":"exitedReviewMode","id":"r-2","review":"No issues found."}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":\#(turn("t-review", "completed"))}}"#),
            .app(#"{"id":9,"method":"thread/start","params":{}}"#),
            .server(opened.replacingOccurrences(of: thread, with: fresh).replacingOccurrences(of: #"{"id":2,"#, with: #"{"id":9,"#)),
        ]
        let script = CodexScript(steps)
        let engine = CodexAppServerEngine(messages: "message", patience: .seconds(2)) { _, _ in script.connection }
        let events = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "Qwen4-35B-A3B", permission: .auto))
        check(engine.commands.map(\.name) == ["compact", "new", "init", "prompts:hello"], "Codex's commands are the app's and the prompt files, before its skills are asked for: \(engine.commands.map(\.name))")
        await engine.listSkills()
        check(engine.commands.map(\.name) == ["compact", "new", "init", "tidy", "prompts:hello"], "The project's skills come once the menu asks for them")

        func wrote(_ method: String) -> CodexAppServer.JSON? {
            script.log.compactMap { try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data($0.utf8)) }.last { $0["method"]?.string == method }?["params"]
        }
        func command(_ name: String) -> ChatCommand { engine.commands.first { $0.name == name } ?? ChatCommand(name: name, description: "", kind: .engine) }
        try await engine.run(command("compact"), arguments: "")
        check(wrote("thread/compact/start") == codexJSON(#"{"threadId":"\#(thread)"}"#), "/compact is thread/compact/start")
        check(await events.wait { $0.contains { if case .compaction(_, let compaction) = $0 { compaction.done && !compaction.automatic } else { false } } },
              "The compaction /compact asked for is not an automatic one")
        try await engine.rename("Cart fix")
        let named = await events.wait { $0.contains { if case .title("Cart fix") = $0 { true } else { false } } }
        check(wrote("thread/name/set") == codexJSON(#"{"threadId":"\#(thread)","name":"Cart fix"}"#) && named,
              "Rename is thread/name/set, and the name Codex says back is the conversation's")
        try await engine.run(command("tidy"), arguments: "now")
        check(wrote("turn/start")?["input"] == codexJSON(#"[{"type":"text","text":"$tidy now","text_elements":[]},{"type":"skill","name":"tidy","path":"/Users/person/project/.agents/skills/tidy/SKILL.md"}]"#)
              || wrote("turn/start")?["input"]?.array?.last == codexJSON(#"{"type":"skill","name":"tidy","path":"/Users/person/project/.agents/skills/tidy/SKILL.md"}"#),
              "A skill goes as Codex's terminal sends it: its name in the words, and a skill input: \(String(describing: wrote("turn/start")?["input"]))")
        try await engine.run(command("prompts:hello"), arguments: "NAME=Ana")
        check(wrote("turn/start")?["input"]?.array?.first?["text"]?.string == "Say hello to Ana.", "A prompt file goes filled in: \(String(describing: wrote("turn/start")?["input"]))")
        try await engine.review(ChatReviewPanel.target(.uncommitted, ""))
        check(wrote("review/start") == codexJSON(#"{"threadId":"\#(thread)","target":{"type":"uncommittedChanges"}}"#), "Review is review/start on the uncommitted changes")
        check(await events.wait { $0.contains { if case .text("r-2", "No issues found.") = $0 { true } else { false } } }
              && events.all.contains { if case .notice("r-1", let note) = $0 { note.text == "Reviewing current changes" } else { false } },
              "The review says what it reviews, and its findings are the reply")
        try await engine.run(command("new"), arguments: "")
        let begun = await events.wait { all in
            all.contains { if case .cleared(let id) = $0 { id == fresh } else { false } } && all.contains { if case .session(let id, _, _) = $0 { id == fresh } else { false } }
        }
        check(wrote("thread/start")?["cwd"]?.string == "/Users/person/project" && begun,
              "/new starts a thread in the same folder, and the chat goes on in it")
        check(script.mismatches.isEmpty && script.done, "Codex was asked what the session has, in order: \(script.mismatches.prefix(2))")
        await engine.stop()
    }

    /// The controller keeps the engine's commands from one run to the next, follows a new conversation and its name,
    /// and runs a command through the engine.
    static func chatCommandController() async throws {
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/Users/person/menu-project", model: "m") { _ in fake }
        var heard: [ChatSessionController.Update] = []
        conversation.heard = { heard.append($0) }
        check(conversation.commands.contains { $0.name == "model" } && !conversation.commands.contains { $0.name == "compact" },
              "Before Claude Code has run, the menu has the app's own commands")
        try await conversation.send("Hello")
        let list = [ChatCommand(name: "compact", description: "Free up context", kind: .engine), ChatCommand(name: "greet", description: "", kind: .skill, source: .project)]
        await fake.say(.commands(list))
        await fake.say(.title("Cart fix"))
        let gotList = await commandSoon { conversation.commands.contains { $0.name == "greet" } }
        check(gotList && conversation.lastMessage == "Hello", "The engine's commands are the menu's, and the last message is the one sent")
        check(await commandSoon { heard.contains { $0 == .title("Cart fix") } }, "The harness's name for the conversation goes to the chat's row")
        try await conversation.run(list[0], arguments: "keep the tests")
        check(await commandSoon { await fake.asked.last == "send /compact keep the tests" }, "A command runs through the engine")
        await fake.say(.cleared(session: "bbbbbbbb-2222-4222-8222-222222222222"))
        check(await commandSoon { conversation.turns.isEmpty && conversation.session == "bbbbbbbb-2222-4222-8222-222222222222" }
              && heard.contains { $0 == .session("bbbbbbbb-2222-4222-8222-222222222222") } && !conversation.recorded,
              "After /clear the conversation is a new one: its turns are gone, and the chat follows its id")
        await conversation.end()
        let next = ChatSessionController(harness: "claude", folder: "/Users/person/menu-project", model: "m") { _ in FakeChatEngine() }
        check(next.commands.contains { $0.name == "greet" }, "A new chat in the same folder has the commands Claude Code said last")
        let codex = ChatSessionController(harness: "codex", folder: "/Users/person/elsewhere", model: "m") { _ in FakeChatEngine(harness: "codex") }
        check(codex.commands.contains { $0.name == "compact" && $0.kind == .engine } && codex.commands.contains { $0.name == "review" },
              "Codex's menu is there before Codex runs")
    }
}

/// Whether `done` holds within `limit`, asked again and again.
@MainActor func commandSoon(_ limit: Duration = .seconds(3), _ done: () async -> Bool) async -> Bool {
    let clock = ContinuousClock(), end = clock.now + limit
    while clock.now < end {
        if await done() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await done()
}

/// A JSON value of Codex's, from its text.
func codexJSON(_ text: String) -> CodexAppServer.JSON? { try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(text.utf8)) }

/// Claude Code as the command checks play it: the lines given to the engine, and what it writes.
final class CommandLink: Sendable {
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation
    private let sent = Mutex<[Data]>([])
    init() { (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self) }
    var claude: ClaudeStreamLink {
        ClaudeStreamLink(output: output, send: { [self] data in sent.withLock { $0.append(data) }; return true }, interrupt: { true },
                         stop: { [self] in continuation.yield(.ended(0)); continuation.finish() })
    }
    var written: [ClaudeStreamJSON] { sent.withLock { $0 }.compactMap { ClaudeStreamJSON.parse(String(decoding: $0, as: UTF8.self)) } }
    func play(_ line: String) { continuation.yield(.line(Data(line.utf8))) }
    /// The id of the newest control request of this subtype, once the engine has written it.
    func request(_ subtype: String) async -> String? {
        for _ in 0..<500 {
            if let found = written.last(where: { $0["type"]?.string == "control_request" && $0["request"]?["subtype"]?.string == subtype }) {
                return found["request_id"]?.string
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return nil
    }
}

/// An engine's events as they come.
final class EventLog: Sendable {
    private let events = Mutex<[ChatEvent]>([])
    init(_ stream: AsyncStream<ChatEvent>) {
        Task.detached { [self] in for await event in stream { events.withLock { $0.append(event) } } }
    }
    var all: [ChatEvent] { events.withLock { $0 } }
    func wait(_ limit: Duration = .seconds(3), until enough: @Sendable ([ChatEvent]) -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            if enough(all) { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return enough(all)
    }
}

// MARK: Pictures

extension Tests {
    /// The `/` menu as the mock has it, light and dark: Claude Code's full list over the composer, a filter, Codex's
    /// list, and the panels. SHELLSTAR_RENDER_ONLY=slash draws only these.
    static func renderSlash(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.recent = [large: Speed(generation: 47, prompt: 1180)]
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.appearsActive, true))
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        // What the models can do, for the composer's badges: as oMLX says it of a model that thinks and calls tools and
        // of one that sees. Put back as it was at the end.
        let before = state.catalog.models
        defer { state.catalog.models = before }
        for index in state.catalog.models.indices {
            state.catalog.models[index].traits = state.catalog.models[index].id == large
                ? ModelTraits(vision: false, tools: true, thinking: true) : ModelTraits(vision: true, tools: true)
        }
        let recorded = recordedClaudeCommands()
        let project = [ChatCommand(name: "hello", description: "Say hello to the project", argumentHint: "[name]", kind: .prompt, source: .project),
                       ChatCommand(name: "greet", description: "Greets the person in the project’s style", kind: .skill, source: .project)]
        func chat(_ harness: String, commands: [ChatCommand]) -> (OpenChat, ChatSessionController) {
            let engine = FakeChatEngine(harness: harness)
            let chat = OpenChat.still(folder: folder, model: large, tool: harness, mode: .resume, phase: .running, title: "Find out why the total ignores WELCOME20",
                                      engine: state.engine)
            chat.note(session: harness == "codex" ? "0a9b8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d" : "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
            terminals.add(chat)
            let conversation = ChatSessionController(harness: harness, folder: folder, model: large, permission: .acceptEdits,
                                                     session: chat.session) { _ in engine }
            chat.enterChat(conversation, resting: false)
            conversation.load(nil)
            Task { try? await conversation.send("Find out why the total ignores WELCOME20 and fix it.") }
            spin { conversation.status == .working }
            Task {
                await engine.say(.commands(commands))
                await engine.say(.text(id: "text-1", "The discount is applied to the subtotal in euros, but the cart keeps prices in cents. The cart shows the old total."))
                await engine.say(.turnEnded(.endTurn, usage: nil))
            }
            spin { conversation.status == .idle && !conversation.commands.isEmpty && conversation.items.count >= 2 }
            return (chat, conversation)
        }

        let (claude, cart) = chat("claude", commands: project + ChatCommand.claude(recorded.commands, skills: recorded.skills))
        state.show(claude)
        cart.draft = "/"
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let menu = ChatSlashMenu(commands: cart.commands, query: "")
        check(menu.sections.first?.rows.first?.command.name == "compact" && menu.rows.count > 40,
              "Typing / over a Claude Code chat lists its commands, /compact first · " + suffix)
        try render(window, "Slash-Claude-" + suffix, Self.chatViewSize)
        cart.draft = "/re"
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "Slash-Filter-" + suffix, Self.chatViewSize)
        // The @ list over the same chat: the project's files, the changed ones first, then a filter.
        makeMentionProject(folder)
        Task { _ = await ChatFileIndex.of(folder) }
        spin { ChatFileIndex.of(cached: folder) != nil }
        cart.draft = "Look at @"
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        try render(window, "Mention-" + suffix, Self.chatViewSize)
        cart.draft = "Look at @cart"
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "Mention-Filter-" + suffix, Self.chatViewSize)
        cart.draft = "Compare @src/cart.js with @src/checkout/total.js and tell me why the totals differ."
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        // Each mention shows once, in the text: no chip repeats it (QA round 3, L6).
        try render(window, "Mention-Inline-" + suffix, Self.chatViewSize)
        // Messages queued while a turn runs, each with Edit, Send Now and Remove, and a handle to move it.
        cart.draft = ""
        cart.queued = [ChatQueuedMessage(text: "Then check it on a phone-sized window too."),
                       ChatQueuedMessage(text: "And run the cart tests once more.")]
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "Queue-" + suffix, Self.chatViewSize)
        cart.queued = []
        terminals.close(claude)

        // Messages while a turn runs, each with its own time, and one that the model has read on the way.
        let (vibe, export) = chat("vibe", commands: [ChatCommand(name: "compact", description: "Compact the conversation", kind: .engine)])
        state.show(vibe)
        Task { try? await export.send("Rebuild the export so that it writes CSV and JSON, and test it.") }
        spin { export.status == .working }
        guard let engine = export.runningEngine as? FakeChatEngine else { return check(false, "The chat has its engine") }
        Task {
            await engine.say(.toolStarted(id: "csv", name: "bash", kind: .execute, title: "npm test -- csv"), .toolFinished(id: "csv", output: "12 passed", failed: false))
            await engine.say(.user(id: "dates", ChatUserMessage(text: ChatMidway.told("Dates should be in ISO format, please."))))
            await engine.say(.text(id: "text-2", "Dates go out as `2026-12-28` in both formats. I change the CSV first and then go on with JSON."))
            await engine.say(.toolStarted(id: "all", name: "bash", kind: .execute, title: "npm test"), .toolUpdated(id: "all", ChatToolUpdate(status: .running)))
        }
        spin { export.transcript.item("all") != nil }
        export.queued = [ChatQueuedMessage(text: "At the end send 2 subagents to check everything again", when: .step), ChatQueuedMessage(text: "Then write the release notes"), ChatQueuedMessage(text: "/compact")]
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        check(export.queued.map { export.time(of: $0)?.words } == ["Read after this step", "Sent when Mistral Vibe finishes", "Runs when Mistral Vibe finishes"], "Each message says when it is read · " + suffix)
        try render(window, "Queue-Running-" + suffix, Self.chatViewSize)
        export.queued.removeLast(2)
        export.draft = "And keep the old file names"
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "Queue-Add-" + suffix, Self.chatViewSize)
        export.queued = []
        terminals.close(vibe)

        let skills = [ChatCommand(name: "greet", description: "Greets the person in the project’s style", kind: .skill, source: .project, path: "/p/greet"),
                      ChatCommand(name: "imagegen", description: "Make an image", kind: .skill, source: .system, path: "/s/imagegen")]
        let (codex, codexChat) = chat("codex", commands: ChatCommand.codex + skills
                                      + [ChatCommand(name: "prompts:hello", description: "Say hello", argumentHint: "NAME=", kind: .prompt, source: .user)])
        state.show(codex)
        codexChat.draft = "/"
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "Slash-Codex-" + suffix, Self.chatViewSize)
        codexChat.draft = ""

        // The panels on their own, over the page.
        func panel(_ view: some View, _ name: String, height: CGFloat) throws {
            try render(AnyView(view.padding(24).frame(width: 488, height: height, alignment: .top).background(ChatColumn.page)), name + "-" + suffix,
                       CGSize(width: 488, height: height))
        }
        let rules = ChatRules(rules: [.init(kind: .allow, rule: "Bash(npm test:*)", place: "This project · local"),
                                      .init(kind: .allow, rule: "WebFetch(domain:svelte.dev)", place: "You · all projects"),
                                      .init(kind: .ask, rule: "Bash(git push:*)", place: "This project"),
                                      .init(kind: .deny, rule: "Read(./.env)", place: "You · all projects")],
                              from: "From the settings files", file: folder + "/.claude/settings.local.json")
        try panel(ChatPermissionsPanel(state: state, conversation: codexChat, rules: rules, close: {}), "Slash-Permissions", height: 420)
        let servers = [ChatServer(name: "svelte-docs", status: "connected", detail: "user · http://localhost:7333", tools: 4),
                       ChatServer(name: "figma", status: "needs-auth", detail: "project · figma-mcp"),
                       ChatServer(name: "nowhere", status: "failed", detail: "Connection closed")]
        try panel(ChatServersPanel(state: state, chat: codex, conversation: codexChat, servers: servers, close: {}), "Slash-MCP", height: 330)
        try panel(ChatSkillsPanel(conversation: codexChat, insert: { _ in }, close: {}), "Slash-Skills", height: 300)
        try panel(ChatReviewPanel(state: state, conversation: codexChat, close: {}), "Slash-Review", height: 300)
        try panel(ChatStatusPanel(state: state, chat: codex, conversation: codexChat, close: {}), "Slash-Status", height: 420)
        try panel(ChatModelPanel(state: state, chat: codex, conversation: codexChat, close: {}), "Slash-Model", height: 300)
        terminals.close(codex)
    }
}

// MARK: Keys in the real composer

extension Tests {
    /// The `/` menu's and the `@` list's keys, typed into the real composer in a window that is never shown.
    static func chatComposerMenuKeys(_ root: URL) async {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("composer-menu-keys")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = root.appendingPathComponent("menu-keys-project").path
        try? FileManager.default.createDirectory(atPath: folder + "/src", withIntermediateDirectories: true)
        for file in ["src/cart.js", "src/checkout.js", "README.md"] { FileManager.default.createFile(atPath: folder + "/" + file, contents: Data("x".utf8)) }
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        terminals.add(chat)
        ChatSessionController.remembered["claude\u{0}" + folder] = [
            ChatCommand(name: "compact", description: "Free up context", argumentHint: "<instructions>", kind: .engine),
            ChatCommand(name: "hello", description: "Say hello", kind: .prompt, source: .project),
        ]
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: chat.session) { _ in fake }
        chat.enterChat(conversation, resting: true)
        conversation.load(nil)
        state.show(chat)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let composer = NSHostingView(rootView: ChatComposer(state: state, chat: chat, conversation: conversation))
        composer.frame = NSRect(x: 0, y: 0, width: 720, height: 160)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        content.addSubview(composer)
        window.contentView = content
        func editable(_ view: NSView) -> [NSView] {
            let mine: [NSView] = (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? (view as? NSTextView).map { $0.isEditable ? [$0] : [] } ?? []
            return mine + view.subviews.flatMap(editable)
        }
        let end = Date().addingTimeInterval(2)
        while editable(composer).isEmpty, Date() < end {
            composer.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard let field = editable(composer).first else { return check(false, "The composer has a text field") }
        func key(_ characters: String, _ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let up = key("\u{F700}", 126), down = key("\u{F701}", 125), tab = key("\t", 48), escape = key("\u{1B}", 53), enter = key("\r", 36)
        // The field the composer has now: SwiftUI can make it anew as what is over it changes.
        func press(_ event: NSEvent) async {
            composer.layoutSubtreeIfNeeded()
            window.makeFirstResponder(editable(composer).first ?? field)
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(150))
        }
        func typed(_ text: String) async {
            conversation.draft = text
            try? await Task.sleep(for: .milliseconds(150))
        }
        func sent() async -> [String] { await fake.asked.filter { $0.hasPrefix("send") } }

        // The model's menu and /model leave out a cloud model where Block Internet is on: the engine would send its
        // prompts out all the same, and a change there needs no new start that could refuse it.
        func model(_ id: String, remote: String? = nil) -> Model {
            Model(id: id, alias: "", loaded: false, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, remote: remote)
        }
        state.catalog = Catalog(state: .ready, models: [model(large), model("minimax-m3:cloud", remote: "ollama.com")])
        let open = ChatModelMenu.models(state, chat).map(\.id)
        state.network.set(chat.id, NetSwitches(blocked: true))
        let fenced = ChatModelMenu.models(state, chat).map(\.id)
        state.network.set(chat.id, NetSwitches())
        check(open == [large, "minimax-m3:cloud"] && fenced == [large],
              "With Block Internet on, the chat is offered this Mac's models only: \(open), \(fenced)")
        // Most harnesses are started with the chat's model alone and list that one: the menu has the engine's others too, which
        // the harness then starts again on. A list of another engine's models is not the chat's.
        let alone = FakeChatEngine(models: [ChatModelOption(id: "shellstar/" + large, name: large, engineModel: large)])
        let ready = ChatSessionController(harness: "goose", folder: folder, model: large, session: nil) { _ in alone }
        let goose = OpenChat.still(folder: folder, model: large, tool: "goose", mode: .new, phase: .running, activity: .idle, engine: engine)
        goose.enterChat(ready, resting: true)
        _ = try? await ready.ready()
        let choices = ChatModelMenu.models(state, goose).map(\.id)
        let elsewhere = OpenChat.still(folder: folder, model: large, tool: "goose", mode: .new, phase: .running, activity: .idle,
                                       engine: FakeEngine(kind: .endpoint, answer: { _ in Catalog(state: .offline) }))
        check(ready.models.map(\.engineModel) == [large] && choices == [large, "minimax-m3:cloud"] && ChatModelMenu.models(state, elsewhere).isEmpty
              && ChatModelMenu.unlisted(state, elsewhere, [])?.hasPrefix("Asking ") == true && ChatModelMenu.unlisted(state, goose, [])?.hasSuffix("lists no models") == true,
              "The model menu has the engine's models, not only the one the harness was started with, and none of another engine's: \(choices)")
        state.catalog = Catalog(state: .timeout)

        // An agent may have a model by its alias, also in a chat whose engine is not the one the window lists.
        let aliasing = PickerState(store: Store(root.appendingPathComponent("aliases")), handoff: { _ in }, chats: { _ in [] }, fetch: { asked, _ in
            guard asked.kind == .omlx else { return Catalog(state: .ready) }
            return Catalog(state: .ready, models: [Model(id: "canned-two", alias: "second-model", loaded: false, loading: false, favorite: false, limit: nil,
                                                         reason: "", blocked: false, estimated: false, remote: nil)])
        }, services: inert, engines: { _, _ in FakeEngine(kind: .endpoint, answer: { _ in Catalog(state: .ready) }) })
        let names = await aliasing.aliases(on: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .offline) }), for: "copilot")
        let own = await aliasing.aliases(on: aliasing.engine, for: "copilot")
        check(names == ["second-model": "canned-two"] && own.isEmpty, "The aliases are the chat's own engine's: \(names) \(own)")

        // / lists the commands; the arrows go through them, round from the first to the last, and Tab takes the name.
        let rows = ChatSlashMenu(commands: conversation.commands, query: "").rows.map(\.command.name)
        await typed("/")
        await press(down)
        await press(tab)
        check(conversation.draft == "/" + rows[1] + " ", "Down chooses the second command and Tab puts its name in the field: \(conversation.draft)")
        await typed("/")
        await press(up)
        await press(tab)
        check(conversation.draft == "/" + rows[rows.count - 1] + " ", "Up from the first goes round to the last: \(conversation.draft)")
        // A draft that waited in the field, as after a move to the terminal and back, goes on at its end: AppKit chooses all
        // of it as the field gets the keys, and the next letter took its place.
        window.makeFirstResponder(nil)
        await typed("Half a thought")
        let keys = ChatComposerKeys.writing
        ChatComposerKeys.writing = { window.firstResponder as? NSTextView }
        composer.layoutSubtreeIfNeeded()
        window.makeFirstResponder(editable(composer).first ?? field)
        let after = NSRange(location: 14, length: 0)
        let placed = await commandSoon { (window.firstResponder as? NSTextView)?.selectedRange() == after }
        check(placed, "The cursor stands after the draft: \(String(describing: (window.firstResponder as? NSTextView)?.selectedRange()))")
        ChatComposerKeys.writing = keys

        // While an input method composes, the arrows, Tab and Return are its own (review of 21 December: Low 10).
        let usual = ChatComposerKeys.writing
        ChatComposerKeys.writing = { window.firstResponder as? NSTextView }
        await typed("/")
        composer.layoutSubtreeIfNeeded()
        window.makeFirstResponder(editable(composer).first ?? field)
        let marked = NSRange(location: NSNotFound, length: 0)
        (window.firstResponder as? NSTextView)?.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: marked)
        let composes = ChatComposerKeys.composing()
        window.sendEvent(key("\t", 48))
        try? await Task.sleep(for: .milliseconds(150))
        check(composes && !conversation.draft.hasPrefix("/" + rows[0]), "Tab while an input method composes chooses no command: \(composes), \(conversation.draft)")
        (window.firstResponder as? NSTextView)?.unmarkText()
        ChatComposerKeys.writing = usual

        // Return runs the first match; a command that needs words goes in the field for them.
        await typed("/hel")
        await press(enter)
        let hello = await commandSoon { await sent() == ["send /hello"] }
        check(hello && conversation.draft.isEmpty, "Return runs the command that matches: \(await sent())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // A command that fails gives its words back, before what was written since (review of 21 December: Low 6).
        let writers = conversation.writers
        conversation.writers = { _ in "The conversation is open in another chat." }
        await typed("/hello")
        composer.layoutSubtreeIfNeeded()
        window.makeFirstResponder(editable(composer).first ?? field)
        window.sendEvent(key("\r", 36))
        conversation.draft = "And then this"
        let returned = await commandSoon { conversation.draft == "/hello\n\nAnd then this" }
        check(returned && conversation.refusal == "The conversation is open in another chat." && state.notice.isEmpty && ChatDetail.asks(state, chat),
              "A command that fails goes back in the field, and the words written since stay: \(conversation.draft), \(conversation.refusal ?? "-")")
        conversation.writers = writers
        await typed("/comp")
        await press(enter)
        let waiting = await sent().count == 1
        check(conversation.draft == "/compact " && waiting, "A command that needs words waits for them in the field: \(conversation.draft)")
        await typed("/compact keep the tests")
        await press(enter)
        let compact = await commandSoon { await sent().last == "send /compact keep the tests" }
        check(compact, "Return with the words runs the command with them: \(await sent())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // Escape closes the list: Return then sends what is typed, as it is.
        await typed("/hel")
        await press(escape)
        await press(enter)
        let plain = await commandSoon { await sent().last == "send /hel" }
        check(plain, "After Escape the list is closed, and Return sends the text as it is: \(await sent())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // An app command with words does what it says: /rename names the chat.
        await typed("/rename Cart fix")
        await press(enter)
        let renamed = await commandSoon { conversation.transcript.title == "Cart fix" }
        check(renamed && conversation.draft.isEmpty, "/rename with a name renames the conversation")

        // Up in an empty field writes the last message again, as Edit on it does, where the harness can go back: the
        // field has it, and Escape leaves it as it was.
        await typed("")
        await press(up)
        let editing = await commandSoon { conversation.editing != nil }
        check(editing && conversation.draft == "/hel" && conversation.editing?.text == "/hel",
              "Up in an empty field edits the last message: \(conversation.draft), \(String(describing: conversation.editing?.message))")
        await press(escape)
        let first = "\(conversation.draft.debugDescription) \(conversation.editing != nil)"
        // A new event: SwiftUI takes the same one only once.
        await press(key("\u{1B}", 53))
        check(conversation.editing == nil && conversation.draft.isEmpty,
              "Escape closes the menu, then leaves the message as it was: after one \(first), after two \(conversation.draft.debugDescription) \(conversation.editing != nil)")
        // Edit clicked on the message, with the keys elsewhere: the field takes them.
        window.makeFirstResponder(nil)
        if let last = conversation.messages.last { conversation.edit(last.item.id) }
        let focused = await commandSoon {
            window.firstResponder.map { responder in editable(composer).contains { $0 === responder || ($0 as? NSTextField)?.currentEditor() === responder } } ?? false
        }
        check(conversation.editing != nil && focused, "Edit on a message puts the keys in the composer: \(String(describing: window.firstResponder))")
        conversation.cancelEdit()

        // @ lists the project's files; Return puts the chosen one in the text.
        await typed("Look at @cart")
        let listed = await commandSoon { await ChatFileIndex.of(folder).paths.contains("src/cart.js") }
        try? await Task.sleep(for: .milliseconds(200))
        await press(enter)
        check(listed && conversation.draft == "Look at @src/cart.js ", "Return puts the file the list found in the text: \(conversation.draft)")
        await typed("Look at @src/cart.js and @")
        try? await Task.sleep(for: .milliseconds(200))
        await press(escape)
        await press(enter)
        let together = await commandSoon { await sent().last == "send Look at @src/cart.js and @" }
        check(together, "Escape closes the @ list, and Return sends: \(await sent())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        await typed("Ask @nobody")
        await press(enter)
        let handle = await commandSoon { await sent().last == "send Ask @nobody" }
        check(handle, "An @ that matches no file shows no list, and Return sends: \(await sent())")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }

        // A picture still being made ready goes with the message: Return waits for it (review of 21 December: Medium 5).
        let count = await sent().count
        let picture = ChatAttachment(path: folder + "/shot.png", kind: .image)
        await typed("What is in this picture?")
        ChatAdding.add(to: conversation) { try? await Task.sleep(for: .milliseconds(500)); conversation.add([picture]) }
        await press(enter)
        let early = await sent().count
        check(early == count && conversation.draft == "What is in this picture?", "Return waits for a picture that is on its way: \(await sent())")
        let went = await commandSoon { await sent().last == "send What is in this picture?" && conversation.attachments.isEmpty }
        _ = await commandSoon { conversation.messages.count > count }
        var carried: [ChatAttachment] = []
        if case .user(let message)? = conversation.messages.last?.item.content { carried = message.attachments }
        check(went && carried == [picture], "and the message goes with it, once: \(await sent()), \(carried.map(\.title))")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        // One that could not be added keeps the message in the composer, which says why.
        await typed("And in this one?")
        ChatAdding.add(to: conversation) { try? await Task.sleep(for: .milliseconds(300)); conversation.add([], refused: ["shot.png is not a picture."]) }
        await press(enter)
        _ = await commandSoon { !ChatAdding.busy(conversation) }
        try? await Task.sleep(for: .milliseconds(150))
        let kept = await sent().count == count + 1
        check(kept && conversation.draft == "And in this one?" && conversation.attachmentNote != nil,
              "Without the picture the message stays in the composer: \(await sent())")
        conversation.attachmentNote = nil

        await typed("Ask @nobody")
        await press(enter)
        // While a turn runs nothing can be written again: Up brings back the last message's words.
        _ = await commandSoon { conversation.status == .working }
        await typed("")
        await press(up)
        check(conversation.editing == nil && conversation.draft == "Ask @nobody", "Up while a turn runs brings back the last message's words: \(conversation.draft)")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        window.contentView = nil
        terminals.close(chat)
        ChatSessionController.remembered["claude\u{0}" + folder] = nil
    }
}

extension Tests {
    /// The app's panels for a harness are the ones it can use: an ACP agent's modes are its own, and Pi's are those of
    /// the app's extension for it (PiChat).
    static func chatCommandCapabilities() {
        func names(_ harness: String, skills: Bool = false) -> [String] { ChatCommand.app(harness, skills: skills).map(\.name) }
        check(names("claude") == ["model", "effort", "permissions", "mcp", "skills", "status", "context", "resume", "rename"]
              && names("codex").first == "review", "Claude Code and Codex have every panel, and Codex has Review")
        check(names("pi") == ["model", "effort", "permissions", "status", "context", "resume", "rename"] && names("goose") == ["model", "effort", "permissions", "status", "context", "rename"]
              && names("qwen", skills: true).contains("skills") && !names("qwen").contains("mcp"),
              "Another harness has the panels it can use: \(names("pi")) \(names("goose"))")
        let qwen = ChatSessionController(harness: "qwen", folder: "/Users/person/project", model: "m", permission: ChatPermission(rawValue: "auto-edit")) { _ in FakeChatEngine(harness: "qwen") }
        // Beside them the app's own mode for a chat that is kept to its folder (see FenceWiringTests.swift).
        func own(_ chat: ChatSessionController) -> [ChatPermissionMode] { chat.permissionModes.filter { $0.permission != .inFolder } }
        check(own(qwen).map(\.permission.rawValue) == AcpHarness.modes("qwen").map(\.id) && !own(qwen).isEmpty
              && qwen.permissionMode.permission.rawValue == "auto-edit",
              "An ACP agent's composer menu has its own modes: \(qwen.permissionModes.map(\.title))")
        let claude = ChatSessionController(harness: "claude", folder: "/Users/person/project", model: "m") { _ in FakeChatEngine() }
        check(own(claude) == ChatPermissionMode.modes("claude"), "Claude Code's menu has the app's words for its modes")
    }
}

/// A small shop's files in a repository, with two of them changed, for the pictures of the @ list.
func makeMentionProject(_ folder: String) {
    let fm = FileManager.default
    guard !fm.fileExists(atPath: folder + "/src/cart.js") else { return }
    for file in ["src/cart.js", "src/cart.test.js", "src/checkout/total.js", "src/checkout/total.test.js", "src/discounts.js",
                 "public/index.html", "README.md", "package.json"] {
        try? fm.createDirectory(atPath: (folder + "/" + file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        fm.createFile(atPath: folder + "/" + file, contents: Data("// \(file)\n".utf8))
    }
    guard let git = Git.tool() else { return }
    func run(_ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: git)
        process.arguments = ["-C", folder, "-c", "user.name=someone", "-c", "user.email=someone@example.com"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
    run(["init", "-q"])
    run(["add", "."])
    run(["commit", "-q", "-m", "start"])
    for file in ["src/cart.js", "src/discounts.js"] { fm.createFile(atPath: folder + "/" + file, contents: Data("// changed\n".utf8)) }
}

extension Tests {
    /// The small-context note over the composer has Choose Model…: it asks for the model's panel through the
    /// controller (`requestedPanel`), and the composer opens it as `/model` does.
    static func chatContextNoteChoice(_ root: URL) async {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("context-note-choice")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = root.appendingPathComponent("context-note-project").path
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        try? await Task.sleep(for: .milliseconds(100))
        state.catalog.models = [
            Model(id: "Qwen3-4B-8K", alias: "", loaded: true, loading: false, favorite: false, limit: 8192, reason: "", blocked: false, estimated: false),
            Model(id: "Qwen3-32B", alias: "", loaded: false, loading: false, favorite: false, limit: 128 * 1024, reason: "", blocked: false,
                  estimated: false),
        ]
        let chat = OpenChat.still(folder: folder, model: "Qwen3-4B-8K", tool: "codex", mode: .new, phase: .running, title: "New chat",
                                  engine: state.engine)
        state.terminals.add(chat)
        let fake = FakeChatEngine(harness: "codex")
        let conversation = ChatSessionController(harness: "codex", folder: folder, model: "Qwen3-4B-8K", permission: .ask) { _ in fake }
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
        state.show(chat)
        defer { state.terminals.close(chat) }
        guard state.contextShortfall(of: chat) != nil else { return check(false, "An 8K model is too small for Codex to start") }

        // SwiftUI builds its tree of elements once something asks for it, as VoiceOver does.
        let enhanced = "AXEnhancedUserInterface"
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: enhanced)
        defer { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: false), with: enhanced) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: VStack(spacing: 0) {
            Spacer()
            ChatComposer(state: state, chat: chat, conversation: conversation)
        }.frame(width: 720, height: 560))
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))
        func elements(_ item: Any, depth: Int = 0) -> [NSObject] {
            guard depth < 60, let object = item as? NSObject else { return [] }
            let node = unsafeBitCast(object, to: CommandAccessibility.self)
            let children = object.responds(to: #selector(CommandAccessibility.accessibilityChildren)) ? node.accessibilityChildren?() ?? [] : []
            return [object] + children.flatMap { elements($0, depth: depth + 1) }
        }
        func labels() -> [String] {
            elements(window).map { object in
                let node = unsafeBitCast(object, to: CommandAccessibility.self)
                let label = object.responds(to: #selector(CommandAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? nil : nil
                let value = object.responds(to: #selector(CommandAccessibility.accessibilityValue)) ? node.accessibilityValue?() ?? nil : nil
                return [label, value as? String].compactMap { $0 }.joined(separator: " ")
            }.filter { !$0.isEmpty }
        }
        let actions = elements(window).flatMap { object in
            object.responds(to: #selector(CommandAccessibility.accessibilityCustomActions))
                ? unsafeBitCast(object, to: CommandAccessibility.self).accessibilityCustomActions?() ?? [] : []
        }
        let choose = actions.first { $0.name == "Choose Model…" }
        check(choose != nil && actions.contains { $0.name == "Dismiss" } && !labels().contains { $0.contains("For the next message") },
              "The small-context note has Choose Model… beside Dismiss, and no panel shows yet: \(actions.map(\.name))")
        _ = choose?.handler?()
        let opened = await commandSoon {
            window.contentView?.layoutSubtreeIfNeeded()
            return conversation.requestedPanel == nil && labels().contains { $0.contains("For the next message") }
        }
        let shown = labels()
        check(opened && shown.contains { $0.contains("Qwen3-32B") },
              "Choose Model… opens the model's panel over the composer, with the engine's models: \(shown.filter { $0.contains("Qwen") })")
        // The request is for any panel and from anywhere: one made while the composer shows opens it too.
        conversation.requestedPanel = .status
        let status = await commandSoon {
            window.contentView?.layoutSubtreeIfNeeded()
            return conversation.requestedPanel == nil && !labels().contains { $0.contains("For the next message") }
        }
        check(status, "A panel asked for through the controller replaces the one that shows")
    }
}

/// What the checks ask of an element of the accessibility tree that SwiftUI builds.
@objc private protocol CommandAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityCustomActions() -> [NSAccessibilityCustomAction]?
}
