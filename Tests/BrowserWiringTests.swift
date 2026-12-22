import Foundation

extension Tests {
    static func browserWiring(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("wiring")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Every character a path can have that JSON, TOML or a shell would read as something: blanks,
        // both quotes, a backslash, a dollar, accents and an emoji.
        let odd = root.appendingPathComponent(#"Brskalnik 'č' "q" \ $HOME 😀"#)
        let app = odd.appendingPathComponent("Shellstar.app/Contents")
        try fm.createDirectory(at: app.appendingPathComponent("Resources"), withIntermediateDirectories: true)
        let setup = BrowserWiring.Setup(helper: app.appendingPathComponent("Helpers/shellstar-browser").path,
                                        socket: odd.appendingPathComponent("config/browser.sock").path,
                                        resources: app.appendingPathComponent("Resources").path,
                                        files: odd.appendingPathComponent("config/browser").path)
        let arguments = ["--mcp", "--socket", setup.socket]
        func words(_ values: [String: String]) -> [String]? {
            values[BrowserWire.wordsVariable].map { $0.components(separatedBy: "\n") }
        }
        func mode(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path))?[.posixPermissions] as? Int }
        func inode(_ path: String) -> Int? { (try? fm.attributesOfItem(atPath: path))?[.systemFileNumber] as? Int }
        func object(_ path: String) -> NSDictionary? {
            fm.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSDictionary }
        }
        func parsed(_ text: String?) -> Any? { text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } }
        let both = [BrowserWire.socketVariable: setup.socket, BrowserWire.helperVariable: setup.helper]

        // MARK: The variables every chat gets

        let previous = BrowserWiring.active
        BrowserWiring.activate(setup)
        let activated = BrowserWiring.active
        BrowserWiring.activate(nil)
        let deactivated = BrowserWiring.active
        BrowserWiring.activate(previous)
        check(activated == setup && deactivated == nil, "What new chats are started with is set and taken back")
        for tool in ["openclaw", "newcomer"] {
            check(BrowserWiring.environment(tool: tool, setup: setup, base: [:], hermes: HermesBrowser.pass(in: setup.files)) == both,
                  "\(tool) gets the socket and the helper, and nothing it would have to understand")
        }
        var broken = setup
        broken.helper = "shellstar-browser"
        var unlined = setup
        unlined.socket += "\nmore"
        var marked = setup
        marked.helper += "\u{7}"
        check([broken, unlined, marked].allSatisfy { bad in
                  ["claude", "codex", "copilot", "opencode", "vibe", "pi", "hermes"].allSatisfy {
                      BrowserWiring.environment(tool: $0, setup: bad, base: [:], hermes: HermesBrowser.pass(in: bad.files)).isEmpty } },
              "A helper that is not an absolute path, or a path with a line break or control character in it, tells no harness anything")

        // MARK: Claude Code

        let claude = BrowserWiring.environment(tool: "claude", setup: setup, base: [:])
        let claudeFile = (setup.files as NSString).appendingPathComponent("claude-mcp.json")
        check(claude.count == 3 && claude[BrowserWire.socketVariable] == setup.socket && claude[BrowserWire.helperVariable] == setup.helper
              && words(claude) == ["--mcp-config=" + claudeFile],
              "Claude Code is given its MCP file as one word, so that a word of the folder's own after it is not read as another file")
        check(mode(setup.files) == 0o700 && mode(claudeFile) == 0o600,
              "The folder for the files is made for this account alone, and the file is readable by it alone")
        check(object(claudeFile) == ["mcpServers": ["shellstar-browser": ["type": "stdio", "command": setup.helper, "args": arguments, "alwaysLoad": true]]],
              "The file names the helper, started as an MCP server on the app's socket, with every odd character of the paths intact")
        check(!(words(claude) ?? []).contains { $0.hasPrefix("--settings") || $0.hasPrefix("--disallowedTools") || $0.hasPrefix("--disallowed-tools") },
              "Claude Code is never given --settings or --disallowedTools, so oMLX still adds its own defaults")
        let first = inode(claudeFile)
        _ = BrowserWiring.environment(tool: "claude", setup: setup, base: [:])
        check(first != nil && inode(claudeFile) == first, "A file that already says the same is not written again")
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: claudeFile)
        _ = BrowserWiring.environment(tool: "claude", setup: setup, base: [:])
        check(mode(claudeFile) == 0o600 && inode(claudeFile) != first, "A file others could read is written again, for this account alone")
        var moved = setup
        moved.socket = odd.appendingPathComponent("other.sock").path
        let renewed = BrowserWiring.environment(tool: "claude", setup: moved, base: [:])
        check(words(renewed) == ["--mcp-config=" + claudeFile]
              && (object(claudeFile)?["mcpServers"] as? NSDictionary)?["shellstar-browser"] as? NSDictionary
                  == ["type": "stdio", "command": setup.helper, "args": ["--mcp", "--socket", moved.socket], "alwaysLoad": true],
              "A file that says something else is written again")
        let elsewhere = root.appendingPathComponent("elsewhere.json")
        try Data("theirs".utf8).write(to: elsewhere)
        try fm.removeItem(atPath: claudeFile)
        try fm.createSymbolicLink(atPath: claudeFile, withDestinationPath: elsewhere.path)
        _ = BrowserWiring.environment(tool: "claude", setup: setup, base: [:])
        check((try? fm.destinationOfSymbolicLink(atPath: claudeFile)) == nil && object(claudeFile) != nil
              && (try? String(contentsOf: elsewhere, encoding: .utf8)) == "theirs",
              "A link in the file's place is replaced, and what it pointed at is left alone")
        let noFolder = root.appendingPathComponent("plain file")
        try Data().write(to: noFolder)
        var unwritable = setup
        unwritable.files = noFolder.path
        var relative = setup
        relative.files = "config/browser"
        check(BrowserWiring.environment(tool: "claude", setup: unwritable, base: [:]) == both
              && BrowserWiring.environment(tool: "copilot", setup: unwritable, base: [:]) == both
              && BrowserWiring.environment(tool: "claude", setup: relative, base: [:]) == both
              && !fm.fileExists(atPath: "config/browser"),
              "Where the file cannot be written, the harness is not told of it: it would not start at all")

        // MARK: Codex

        let simple = BrowserWiring.Setup(helper: "/A/shellstar-browser", socket: "/S/browser.sock", resources: "/R",
                                         files: root.appendingPathComponent("simple").path)
        check(words(BrowserWiring.environment(tool: "codex", setup: simple, base: [:])) == [
                  "-c", #"mcp_servers.shellstar_browser.command="/A/shellstar-browser""#,
                  "-c", #"mcp_servers.shellstar_browser.args=["--mcp","--socket","/S/browser.sock"]"#,
                  "-c", "mcp_servers.shellstar_browser.tool_timeout_sec=210"],
              "Codex is given the server as -c overrides, with the socket in its arguments and time for a wait or an approval")
        check(!fm.fileExists(atPath: simple.files), "Codex needs no file")
        _ = BrowserWiring.environment(tool: "claude", setup: simple, base: [:])
        _ = BrowserWiring.environment(tool: "copilot", setup: simple, base: [:])
        let named = #""shellstar-browser":{"args":["--mcp","--socket","/S/browser.sock"],"command":"/A/shellstar-browser""#
        check(fm.contents(atPath: simple.files + "/claude-mcp.json") == Data(#"{"mcpServers":{"shellstar-browser":{"alwaysLoad":true,"args":["--mcp","--socket","/S/browser.sock"],"command":"/A/shellstar-browser","type":"stdio"}}}"#.utf8)
              && fm.contents(atPath: simple.files + "/copilot-mcp.json") == Data(#"{"mcpServers":{\#(named),"tools":["*"],"type":"local"}}}"#.utf8)
              && BrowserWiring.environment(tool: "opencode", setup: simple, base: [:])[BrowserWiring.opencodeVariable]
                  == #"{"mcp":{"shellstar-browser":{"command":["/A/shellstar-browser","--mcp","--socket","/S/browser.sock"],"enabled":true,"timeout":210000,"type":"local"}}}"#
              && BrowserWiring.environment(tool: "vibe", setup: simple, base: [:])[BrowserWiring.vibeVariable]
                  == #"[{"args":["--mcp","--socket","/S/browser.sock"],"command":"/A/shellstar-browser","name":"shellstar_browser","tool_timeout_sec":210,"transport":"stdio"}]"#,
              "Claude Code, Copilot CLI, OpenCode and Mistral Vibe are given the server in plain JSON, the same text every time")
        let codex = BrowserWiring.environment(tool: "codex", setup: setup, base: [:])
        let overrides = words(codex) ?? []
        check(codex.count == 3 && overrides.count == 6 && stride(from: 0, to: 6, by: 2).allSatisfy { overrides[$0] == "-c" }
              && overrides[1].hasPrefix("mcp_servers.shellstar_browser.command=")
              && untoml(String(overrides[1].dropFirst("mcp_servers.shellstar_browser.command=".count))) == setup.helper
              && overrides[3].hasPrefix("mcp_servers.shellstar_browser.args=")
              && tomlList(String(overrides[3].dropFirst("mcp_servers.shellstar_browser.args=".count))) == arguments,
              "Codex reads the paths back as they are, quotes, backslashes, accents and emoji included")
        let tricky = ["", "plain", #"say "hi""#, #"back\slash\"#, "line\nbreak\ttab\r", "\u{1}\u{1F}\u{7F}", "Črna mapa 😀 👩‍💻", "\\" + "u0041 is not an escape"]
        check(BrowserWiring.toml(#"a"b\c č 😀"#) == #""a\"b\\c č 😀""# && BrowserWiring.toml("\u{7F}\u{1}\n") == #""\u007F\u0001\n""#
              && tricky.allSatisfy { untoml(BrowserWiring.toml($0)) == $0 },
              "A TOML string escapes the quote, the backslash and control characters, and keeps everything else")

        // MARK: Copilot CLI

        let copilot = BrowserWiring.environment(tool: "copilot", setup: setup, base: [:])
        let copilotFile = (setup.files as NSString).appendingPathComponent("copilot-mcp.json")
        check(copilot.count == 3 && words(copilot) == ["--additional-mcp-config", "@" + copilotFile] && mode(copilotFile) == 0o600
              && object(copilotFile) == ["mcpServers": ["shellstar-browser": ["type": "local", "command": setup.helper, "args": arguments, "tools": ["*"]]]],
              "Copilot CLI is given a file of its own, in the form of its MCP configuration, with every tool offered")

        // MARK: Pi

        let skill = app.appendingPathComponent("Resources/BrowserSkill")
        try fm.createDirectory(at: skill, withIntermediateDirectories: true)
        try Data("---\nname: shellstar-browser\n---\n".utf8).write(to: skill.appendingPathComponent("SKILL.md"))
        let pi = BrowserWiring.environment(tool: "pi", setup: setup, base: [:]), extended = (setup.files as NSString).appendingPathComponent(BrowserExtension.file)
        let source = (try? String(contentsOfFile: extended, encoding: .utf8)) ?? ""
        check(pi.count == 3 && words(pi) == ["-e", extended] && mode(extended) == 0o600, "Pi is given an extension of the app's, which registers the helper's tools")
        let startWords = source.components(separatedBy: "const server = ").last?.components(separatedBy: ", own = ").first
        check(parsed(startWords) as? NSArray == [setup.helper] + arguments as NSArray && source.contains(#"own = "shellstar_", first = "browser_open";"#)
              && source.contains(#""tools/call""#) && source.contains("210000") && !source.contains("\\#("),
              "It starts the helper as an MCP client does, with its path in a JavaScript text, and takes the tools and their words from it")
        check(BrowserWiring.environment(tool: "pi", setup: unwritable, base: [:]) == both, "Where it cannot be written Pi is told of nothing, as it would not start")
        // The skill's head is YAML. A plain value with ": " or " #" in it is no value at all, and Pi leaves the skill out.
        let head = try String(contentsOfFile: "BrowserSkill/SKILL.md", encoding: .utf8).components(separatedBy: "\n---\n").first ?? ""
        let fields = Array(head.components(separatedBy: "\n").dropFirst())
        let unplain = fields.filter { field in
            guard let colon = field.range(of: ": ") else { return true }
            let value = field[colon.upperBound...]
            if value.first == "\"" || value.first == "'" { return false }
            return value.contains(": ") || value.contains(" #") || value.first.map { "-?:,[]{}#&*!|>%@`".contains($0) } ?? true
        }
        check(head.hasPrefix("---\n") && fields.map { String($0.prefix { $0 != ":" }) } == ["name", "description"] && unplain.isEmpty,
              "The skill's head is YAML that Pi can read, its name and description plain values: \(unplain)")

        // MARK: OpenCode

        let server: NSDictionary = ["type": "local", "command": [setup.helper] + arguments, "enabled": true, "timeout": 210_000]
        func opencode(_ existing: String?) -> [String: String] {
            BrowserWiring.environment(tool: "opencode", setup: setup, base: existing.map { [BrowserWiring.opencodeVariable: $0] } ?? [:])
        }
        let fresh = opencode(nil)
        check(fresh.count == 3 && words(fresh) == nil && parsed(fresh[BrowserWiring.opencodeVariable]) as? NSDictionary == ["mcp": ["shellstar-browser": server]],
              "OpenCode is given the server in its inline configuration and no words")
        let theirs = #"{"$schema":"https://opencode.ai/config.json","model":"omlx/Qwen","share":false,"limit":1.5,"#
            + #""mcp":{"other":{"type":"remote","url":"http://127.0.0.1:9/mcp"},"shellstar-browser":{"type":"local","command":["/old"]}}}"#
        let merged = parsed(opencode(theirs)[BrowserWiring.opencodeVariable]) as? NSDictionary
        check(merged == ["$schema": "https://opencode.ai/config.json", "model": "omlx/Qwen", "share": false, "limit": 1.5,
                         "mcp": ["other": ["type": "remote", "url": "http://127.0.0.1:9/mcp"], "shellstar-browser": server]]
              && (merged?["share"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true,
              "OpenCode's own inline configuration is kept, with its servers, and an older entry of this one is replaced")
        check(["", "  \n"].allSatisfy { parsed(opencode($0)[BrowserWiring.opencodeVariable]) as? NSDictionary == ["mcp": ["shellstar-browser": server]] },
              "An empty inline configuration counts as none")
        check([#"{"mcp":"#, "[1]", #"{"mcp":[]}"#, #"{"mcp":"x"}"#, "nope", "// comment\n[1]"].allSatisfy { opencode($0) == both },
              "An inline configuration that is no JSON object, or whose servers are not one, is left alone and nothing is added")
        check(parsed(opencode("// the person's own\n{\"model\": \"omlx/Qwen\", /* theirs */ \"mcp\": {},}")[BrowserWiring.opencodeVariable]) as? NSDictionary
                == ["model": "omlx/Qwen", "mcp": ["shellstar-browser": server]],
              "OpenCode's JSONC, with comments and trailing commas, is read as OpenCode reads it, and the server is added")

        // MARK: Mistral Vibe

        let entry: NSDictionary = ["name": "shellstar_browser", "transport": "stdio", "command": setup.helper, "args": arguments, "tool_timeout_sec": 210]
        func vibe(_ existing: String?) -> [String: String] {
            BrowserWiring.environment(tool: "vibe", setup: setup, base: existing.map { [BrowserWiring.vibeVariable: $0] } ?? [:])
        }
        let alone = vibe(nil)
        let skills = (setup.files as NSString).appendingPathComponent("skills")
        check(alone.count == 4 && words(alone) == nil && parsed(alone[BrowserWiring.vibeVariable]) as? NSArray == [entry]
              && parsed(alone[BrowserWiring.vibeSkillsVariable]) as? NSArray == [skills]
              && fm.contents(atPath: skills + "/shellstar-browser/SKILL.md") == fm.contents(atPath: setup.resources + "/BrowserSkill/SKILL.md"),
              "Mistral Vibe is given a list with the server and no words, and the skill in a folder by its name")
        func folders(_ existing: String?) -> Any? {
            parsed(BrowserWiring.environment(tool: "vibe", setup: setup, base: existing.map { [BrowserWiring.vibeSkillsVariable: $0] } ?? [:])[BrowserWiring.vibeSkillsVariable])
        }
        check(folders(#"["~/mine"]"#) as? NSArray == ["~/mine", skills] && folders(alone[BrowserWiring.vibeSkillsVariable]) as? NSArray == [skills] && folders(" ") as? NSArray == [skills]
              && folders("{}") == nil && folders("~/mine") == nil,
              "Folders of skills it has already are kept, and a value that is no list is left alone")
        let list = #"[{"name":"fetch","transport":"stdio","command":"uvx","args":["mcp-server-fetch"]},{"name":"shellstar_browser","command":"/old"},7]"#
        check(parsed(vibe(list)[BrowserWiring.vibeVariable]) as? NSArray
                  == [["name": "fetch", "transport": "stdio", "command": "uvx", "args": ["mcp-server-fetch"]], 7, entry],
              "A list Vibe already has is kept, and an older entry of the same name is replaced")
        check(["{}", "[", #""x""#].allSatisfy { vibe($0) == both } && parsed(vibe(" ")[BrowserWiring.vibeVariable]) as? NSArray == [entry],
              "A value that is no JSON list is left alone and nothing is added, and an empty one counts as none")

        // MARK: Qwen Code, Goose, Oh My Pi

        let qwen = BrowserWiring.environment(tool: "qwen", setup: setup, base: [:])
        check(qwen.count == 3 && words(qwen) == nil && (parsed(qwen[BrowserWiring.qwenVariable]) as? NSDictionary)
                  == ["mcpServers": ["shellstar-browser": ["command": setup.helper, "args": arguments, "alwaysLoadTools": true, "timeout": 210_000] as [String: Any]]],
              "Qwen Code's server is for its recipe, which writes the run's settings, with its tools in every request")
        check(ChatEnvironment.foreign.contains(BrowserWiring.qwenVariable), "A chat started from a chat has none from there")
        let goose = BrowserWiring.environment(tool: "goose", setup: simple, base: [:]), ompWords = words(BrowserWiring.environment(tool: "omp", setup: simple, base: [:]))
        check(words(goose) == ["--with-extension", "shellstar-browser:'/A/shellstar-browser' '--mcp' '--socket' '/S/browser.sock'"]
              && words(BrowserWiring.environment(tool: "goose", setup: setup, base: [:]))?.count == 2,
              "Goose's terminal is given an extension for its session, named, with every word of its command quoted")
        check(ompWords == words(BrowserWiring.environment(tool: "pi", setup: simple, base: [:])), "Oh My Pi is given the same extension")
        try browserWiringSessions(root, setup: setup)

        // MARK: Each word on a line of its own

        for tool in ["claude", "codex", "copilot", "pi", "goose", "omp"] {
            let lines = words(BrowserWiring.environment(tool: tool, setup: setup, base: [:])) ?? []
            check(!lines.isEmpty && lines.allSatisfy { !$0.isEmpty && printable($0) },
                  "\(tool)'s words are one a line, none of them empty, with no character that could break one")
        }

        browserWiringUnasked(setup: setup, simple: simple, unwritable: unwritable)
        try browserWiringOpener(root)
        browserWiringJSON()

        // MARK: Chats that start at the same time

        let together = BrowserWiring.Setup(helper: setup.helper, socket: setup.socket, resources: setup.resources,
                                           files: root.appendingPathComponent("together").path)
        let answers = await withTaskGroup(of: [String: String].self) { group in
            for index in 0 ..< 24 {
                group.addTask { BrowserWiring.environment(tool: index.isMultiple(of: 2) ? "claude" : "copilot", setup: together, base: [:]) }
            }
            var all: [[String: String]] = []
            for await answer in group { all.append(answer) }
            return all
        }
        check(answers.count == 24 && Set(answers).count == 2
              && (try? fm.contentsOfDirectory(atPath: together.files).sorted()) == ["claude-mcp.json", "copilot-mcp.json"]
              && object(together.files + "/claude-mcp.json") != nil && object(together.files + "/copilot-mcp.json") != nil,
              "Chats that start at once all get the same file, whole, and no half-written file is left behind")

        // MARK: What a chat is started with

        let script = root.appendingPathComponent("stub.command")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let project = root.appendingPathComponent("Projekt Čaj")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        var chat = ChatSetup()
        chat.script = { script.path }
        chat.shell = ChatShell(path: "/bin/sh", flags: [])
        chat.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", BrowserWiring.opencodeVariable: "{broken"]
        chat.browser = { setup }
        func started(_ tool: String, _ mode: ChatMode = .new, with other: ChatSetup? = nil) throws -> [String: String] {
            let launch = try ChatLaunch.make(mode: mode, path: project.path, model: large, tool: tool, setup: other ?? chat)
            return Dictionary(launch.environment.map { line in
                let cut = line.firstIndex(of: "=")!
                return (String(line[..<cut]), String(line[line.index(after: cut)...]))
            }) { $1 }
        }
        let launched = try started("claude", .continue)
        check(launched[BrowserWire.socketVariable] == setup.socket && launched[BrowserWire.helperVariable] == setup.helper
              && launched[BrowserWire.wordsVariable] == "--mcp-config=" + claudeFile && launched["SHELLSTAR_EMBEDDED"] == "1",
              "A chat in the window starts with the browser's variables beside the app's word to its script")
        let inline = try started("opencode")
        check(inline[BrowserWiring.opencodeVariable] == "{broken" && inline[BrowserWire.wordsVariable] == nil
              && inline[BrowserWire.socketVariable] == setup.socket,
              "An inline configuration of OpenCode's that cannot be read reaches the chat as it was")
        var off = chat
        off.browser = { nil }
        let without = try started("claude", with: off)
        check(without[BrowserWire.socketVariable] == nil && without[BrowserWire.helperVariable] == nil && without[BrowserWire.wordsVariable] == nil,
              "While the browser is off a chat starts without any of its variables")

        // The settings, as the hub fills them in, reach a chat as it starts.
        let resources = root.appendingPathComponent("Plain/Shellstar.app/Contents/Resources")
        let opener = resources.appendingPathComponent(BrowserWiring.opener)
        try fm.createDirectory(at: opener.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: opener)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: opener.path)
        var settings = setup
        settings.resources = resources.path
        settings.unasked = true
        settings.devServers = true
        let chosen = settings
        var asking = chat
        asking.environment["BROWSER"] = "w3m"
        asking.browser = { chosen }
        let trusted = try started("claude", with: asking)
        check(trusted[BrowserWire.wordsVariable] == "--mcp-config=\(claudeFile)\n--allowedTools=mcp__shellstar-browser"
              && trusted[BrowserWiring.browserVariable] == opener.path && trusted[BrowserWiring.fallbackVariable] == "w3m",
              "A chat started with both settings on allows the browser's tools and sends pages through the app's script, with the BROWSER it had behind it")
        asking.browser = { nil }
        let plainChat = try started("codex", with: asking)
        check(plainChat["BROWSER"] == "w3m" && plainChat[BrowserWiring.fallbackVariable] == nil,
              "While the browser is off a chat keeps the BROWSER it had")
    }

    /// The browser's tools without asking, in each harness's own words.
    /// The browser for a session in the Chat view: Goose, Oh My Pi and Hermes Agent get the server with it (`BrowserWiring.Session`).
    private static func browserWiringSessions(_ root: URL, setup: BrowserWiring.Setup) throws {
        let script = root.appendingPathComponent("session.command"), project = root.appendingPathComponent("session")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        func launch(_ tool: String, _ browser: BrowserWiring.Setup?) throws -> ChatLaunch {
            var chat = ChatSetup()
            chat.script = { script.path }
            chat.shell = ChatShell(path: "/bin/sh", flags: [])
            chat.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
            chat.browser = { browser }
            return try ChatLaunch.make(mode: .new, path: project.path, model: "M", tool: tool, setup: chat)
        }
        func entry(_ env: [Any]) -> NSDictionary {
            ["name": "shellstar-browser", "command": setup.helper, "args": ["--mcp", "--socket", setup.socket], "env": env]
        }
        func said(_ session: BrowserWiring.Session) -> [NSDictionary] {
            session.servers.compactMap { try? JSONSerialization.jsonObject(with: Data($0.text.utf8)) as? NSDictionary }
        }
        var trusting = setup
        trusting.unasked = true
        for tool in ["goose"] {
            let made = try launch(tool, setup), session = BrowserWiring.session(tool, launch: made, setup: setup)
            check(said(session) == [entry([])] && !session.unasked && BrowserWiring.session(tool, launch: made, setup: trusting).unasked,
                  "\(tool)'s session gets the server, and the app answers for it only with Use Browser Tools Without Asking on")
            check(made.values[BrowserWire.wordsVariable] != nil && made.without(BrowserWire.wordsVariable).values[BrowserWire.wordsVariable] == nil
                  && made.without(BrowserWire.wordsVariable).values.count == made.values.count - 1, "\(tool)'s words for its terminal are left out then, and nothing else is")
        }
        let first = try launch("hermes", trusting), second = try launch("hermes", trusting)
        defer { for made in [first, second] { if let pass = made.browserPass { HermesBrowser.discard(pass) } } }
        let one = BrowserWiring.session("hermes", launch: first, setup: trusting), two = BrowserWiring.session("hermes", launch: second, setup: trusting)
        check(said(one) == [entry([["name": "SHELLSTAR_BROWSER_PASS", "value": first.browserPass?.code ?? ""]])]
              && first.browserPass != nil && first.browserPass?.code != second.browserPass?.code && said(one) != said(two) && !one.unasked,
              "Each Hermes chat's session gets a server with the chat's own pass, which its gateway starts outside every chat")
        for tool in ["claude", "codex", "opencode", "copilot", "vibe", "pi", "omp", "qwen"] {
            let made = try launch(tool, trusting), session = BrowserWiring.session(tool, launch: made, setup: trusting)
            check(session.servers.isEmpty && session.unasked == ["vibe", "pi", "omp"].contains(tool) && !BrowserWiring.session(tool, launch: made, setup: setup).unasked,
                  "\(tool) is told as it starts, and its session of nothing more")
        }
        let untold = try launch("goose", nil)
        check(BrowserWiring.session("goose", launch: untold, setup: nil).servers.isEmpty && BrowserWiring.session("goose", launch: untold, setup: setup).servers.isEmpty,
              "While the browser is off, or was as the chat's launch was made, no session gets it")
        check(BrowserWiring.answered.isSubset(of: BrowserWiring.sessions.union(["pi", "omp", "vibe"])), "The app answers only for harnesses whose steps it can tell")
    }

    private static func browserWiringUnasked(setup: BrowserWiring.Setup, simple: BrowserWiring.Setup, unwritable: BrowserWiring.Setup) {
        func words(_ values: [String: String]) -> [String]? {
            values[BrowserWire.wordsVariable].map { $0.components(separatedBy: "\n") }
        }
        func parsed(_ text: String?) -> Any? { text.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } }
        let both = [BrowserWire.socketVariable: setup.socket, BrowserWire.helperVariable: setup.helper]
        let claudeFile = (setup.files as NSString).appendingPathComponent("claude-mcp.json")
        let copilotFile = (setup.files as NSString).appendingPathComponent("copilot-mcp.json")
        var trusting = setup
        trusting.unasked = true
        var trustingSimple = simple
        trustingSimple.unasked = true
        let tools = ["claude", "codex", "copilot", "opencode", "vibe", "pi", "hermes", "openclaw", "newcomer", "qwen", "goose", "omp"]
        func on(_ tool: String, _ base: [String: String] = [:]) -> [String: String] {
            BrowserWiring.environment(tool: tool, setup: trusting, base: base)
        }
        func off(_ tool: String, _ base: [String: String] = [:]) -> [String: String] {
            BrowserWiring.environment(tool: tool, setup: setup, base: base)
        }

        check(words(on("claude")) == ["--mcp-config=" + claudeFile, "--allowedTools=mcp__shellstar-browser"]
              && words(off("claude")) == ["--mcp-config=" + claudeFile],
              "Claude Code is allowed every tool of the browser's server, as one word after its MCP file, only with the setting on")
        check(words(BrowserWiring.environment(tool: "codex", setup: trustingSimple, base: [:])) == [
                  "-c", #"mcp_servers.shellstar_browser.command="/A/shellstar-browser""#,
                  "-c", #"mcp_servers.shellstar_browser.args=["--mcp","--socket","/S/browser.sock"]"#,
                  "-c", "mcp_servers.shellstar_browser.tool_timeout_sec=210",
                  "-c", #"mcp_servers.shellstar_browser.default_tools_approval_mode="approve""#]
              && words(off("codex"))?.count == 6,
              "Codex approves the tools of the browser's server alone, and only with the setting on")
        check(words(on("copilot")) == ["--additional-mcp-config", "@" + copilotFile, "--allow-tool=shellstar-browser"]
              && words(off("copilot")) == ["--additional-mcp-config", "@" + copilotFile],
              "Copilot CLI is allowed every tool of the browser's server, as one word after its MCP file")
        check(["pi", "omp", "goose", "hermes", "openclaw", "newcomer"].allSatisfy { on($0) == off($0) },
              "Pi, Oh My Pi and Goose, for which the app answers in the Chat view, Hermes Agent, which does not ask, and those without the browser get nothing more")
        func settings(_ values: [String: String]) -> NSDictionary? { parsed(values[BrowserWiring.qwenVariable]) as? NSDictionary }
        check((settings(on("qwen"))?["permissions"] as? NSDictionary) == ["allow": ["mcp__shellstar-browser"]] && settings(off("qwen"))?["permissions"] == nil
              && settings(on("qwen"))?["mcpServers"] as? NSDictionary == settings(off("qwen"))?["mcpServers"] as? NSDictionary,
              "Qwen Code allows the browser's server alone by a rule, only with the setting on, and does not trust it, which its Auto mode would judge")
        var trustingUnwritable = unwritable
        trustingUnwritable.unasked = true
        check(BrowserWiring.environment(tool: "claude", setup: trustingUnwritable, base: [:]) == both
              && BrowserWiring.environment(tool: "copilot", setup: trustingUnwritable, base: [:]) == both,
              "Where the server cannot be given, no allow for it is given either")
        let broad = ["--settings", "--disallowedTools", "--disallowed-tools", "--permission-mode", "--dangerously", "--allow-all",
                     "--yolo", "--allow-url", "--allow-tool=*", "--allowedTools=*", "-a", "--ask-for-approval", "--full-auto"]
        check(tools.allSatisfy { tool in (words(on(tool)) ?? []).allSatisfy { word in !broad.contains { word.hasPrefix($0) } } }
              && (words(on("codex")) ?? []).allSatisfy { !$0.contains("approval_policy") && !$0.contains("sandbox") },
              "No harness is allowed more than the browser's tools, and Claude Code still gets no --settings or --disallowedTools")
        // Every other value is what the chat had before.
        check(tools.allSatisfy { tool in
                  let more = on(tool), less = off(tool)
                  return less.allSatisfy { key, value in
                      key == BrowserWire.wordsVariable ? (words(more) ?? []).starts(with: words(less) ?? [])
                          : key == BrowserWiring.opencodeVariable ? (parsed(more[key]) as? NSDictionary)?["mcp"] as? NSDictionary
                              == (parsed(value) as? NSDictionary)?["mcp"] as? NSDictionary
                          // Qwen Code's setting stands beside its server, which is checked above.
                          : key == BrowserWiring.qwenVariable ? (parsed(more[key]) as? NSDictionary)?["mcpServers"] as? NSDictionary == (parsed(value) as? NSDictionary)?["mcpServers"] as? NSDictionary
                          : more[key] == value
                  }
              },
              "With the setting on every harness keeps all it was given before, and its words come first as they did")

        // MARK: Mistral Vibe

        let names = BrowserTool.all.map { "VIBE_TOOLS__shellstar_browser_\($0.command.toolName)__PERMISSION" }
        let vibe = on("vibe")
        check(names.contains("VIBE_TOOLS__shellstar_browser_browser_open__PERMISSION") && Set(names).count == BrowserTool.all.count
              && vibe.count == 4 + names.count && names.allSatisfy { vibe[$0] == "always" }
              && vibe[BrowserWiring.vibeVariable] == off("vibe")[BrowserWiring.vibeVariable] && words(vibe) == nil,
              "Mistral Vibe is told each of the browser's tools by the name it gives it, one variable each, beside the same servers")
        let servers = #"[{"name":"fetch","transport":"stdio","command":"uvx","args":["mcp-server-fetch"]}]"#
        let own = ["VIBE_TOOLS__BASH__PERMISSION": "always", "VIBE_TOOLS": #"{"read_file":{"permission":"ask"}}"#,
                   "VIBE_TOOLS__SHELLSTAR_BROWSER_BROWSER_CLICK__PERMISSION": "ask", BrowserWiring.vibeVariable: servers]
        let mine = on("vibe", own)
        let chat = own.merging(mine) { $1 }
        check(mine["VIBE_TOOLS__BASH__PERMISSION"] == nil && mine["VIBE_TOOLS"] == nil
              && chat["VIBE_TOOLS__BASH__PERMISSION"] == "always" && chat["VIBE_TOOLS"] == own["VIBE_TOOLS"]
              && chat["VIBE_TOOLS__SHELLSTAR_BROWSER_BROWSER_CLICK__PERMISSION"] == "always" && names.allSatisfy { chat[$0] == "always" }
              && (parsed(chat[BrowserWiring.vibeVariable]) as? NSArray)?.count == 2,
              "The person's own Vibe settings for other tools are left as they are, and their own spelling of a browser tool's says the same")
        check(on("vibe", [BrowserWiring.vibeVariable: "{}"]) == both,
              "A Vibe that is not given the server is not given its tools' permissions either")

        // MARK: OpenCode

        func opencode(_ existing: String?, _ unasked: Bool = true) -> String? {
            var wiring = simple
            wiring.unasked = unasked
            return BrowserWiring.environment(tool: "opencode", setup: wiring, base: existing.map { [BrowserWiring.opencodeVariable: $0] } ?? [:])[BrowserWiring.opencodeVariable]
        }
        let server = #""mcp":{"shellstar-browser":{"command":["/A/shellstar-browser","--mcp","--socket","/S/browser.sock"],"enabled":true,"timeout":210000,"type":"local"}}"#
        let allow = #"{"permission":{"shellstar-browser_browser_*":"allow"}}"#
        check(opencode(nil) == "{\(server),\"agent\":{\"build\":\(allow),\"plan\":\(allow),\"general\":\(allow)}}"
              && opencode(nil, false) == "{\(server)}",
              "OpenCode's build, plan and general agents allow the browser's tools, and no other agent is touched")
        let rules = #"{"model":"omlx/Qwen","permission":{"bash":"allow","*":"ask","shellstar-browser_*":"ask"},"#
            + #""agent":{"build":{"model":"omlx/Big","permission":{"shellstar-browser_browser_*":"deny","edit":"ask","*":"ask"}},"#
            + #""plan":{"permission":"ask"},"general":{"disable":true},"explore":{"permission":{"*":"deny"}},"review":{"permission":{"*":"ask"}}},"#
            + #""limit":1.5e3}"#
        check(opencode(rules) == #"{"model":"omlx/Qwen","permission":{"bash":"allow","*":"ask","shellstar-browser_*":"ask"},"#
                  + #""agent":{"build":{"model":"omlx/Big","permission":{"edit":"ask","*":"ask","shellstar-browser_browser_*":"allow"}},"#
                  + #""plan":{"permission":{"*":"ask","shellstar-browser_browser_*":"allow"}},"#
                  + #""general":{"disable":true,"permission":{"shellstar-browser_browser_*":"allow"}},"#
                  + #""explore":{"permission":{"*":"deny"}},"review":{"permission":{"*":"ask"}}},"limit":1.5e3,"# + server + "}",
              "The person's own OpenCode rules keep their order and their values, and the browser's allow comes last in each of the three agents")
        check(opencode(rules, false) == String(rules.dropLast()) + "," + server + "}",
              "Without the setting the person's inline configuration is kept exactly as it was written, with the server added")
        check(opencode(#"{"agent":"x"}"#) == #"{"agent":"x","# + server + "}"
              && opencode(#"{"agent":{"build":"x","plan":{"permission":7}}}"#)
                  == #"{"agent":{"build":"x","plan":{"permission":7},"general":\#(allow)},"# + server + "}",
              "Agents or rules of a form OpenCode would not take are left as they are, and the server is still added")
        check([#"{"mcp":"#, "[1]", #"{"mcp":[]}"#, "// comment\n[1]", #"{"a":1,,}"#].allSatisfy { opencode($0) == nil },
              "An inline configuration that is no JSON object, or whose servers are not one, is still left alone")
        check(opencode("// comment\n{}") == opencode(nil) && opencode(#"{"a":1,}"#, false) == #"{"a":1,"# + server + "}",
              "OpenCode's JSONC is read as OpenCode reads it, and written again as JSON with the server")
    }

    /// `BROWSER` for the programs in a chat.
    private static func browserWiringOpener(_ root: URL) throws {
        let app = root.appendingPathComponent("Opener/Shellstar.app/Contents")
        let resources = app.appendingPathComponent("Resources")
        let script = resources.appendingPathComponent(BrowserWiring.opener)
        let setup = BrowserWiring.Setup(helper: app.appendingPathComponent("Helpers/shellstar-browser").path,
                                        socket: root.appendingPathComponent("Opener/browser.sock").path,
                                        resources: resources.path, files: root.appendingPathComponent("Opener/files").path)
        var opening = setup
        opening.devServers = true
        let tools = ["claude", "codex", "copilot", "opencode", "vibe", "pi", "hermes", "openclaw", "newcomer"]
        func same() -> Bool {
            tools.allSatisfy { BrowserWiring.environment(tool: $0, setup: opening, base: [:]) == BrowserWiring.environment(tool: $0, setup: setup, base: [:]) }
        }
        check(same(), "Without the app's script no chat is given a BROWSER, which would open nothing")
        try fm.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: script.path)
        check(same(), "A script that cannot be run is not given")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        check(tools.allSatisfy { tool in
                  let more = BrowserWiring.environment(tool: tool, setup: opening, base: [:])
                  let less = BrowserWiring.environment(tool: tool, setup: setup, base: [:])
                  return more[BrowserWiring.browserVariable] == script.path && more[BrowserWiring.openerVariable] == script.path
                      && more[BrowserWiring.fallbackVariable] == nil
                      && more.filter { $0.key != BrowserWiring.browserVariable && $0.key != BrowserWiring.openerVariable } == less
              },
              "Every harness's chat gets the app's script as BROWSER, and again for the launcher, beside all it had before, and no fallback when it had no BROWSER")
        check(tools.allSatisfy { BrowserWiring.environment(tool: $0, setup: setup, base: ["BROWSER": "w3m"])[BrowserWiring.browserVariable] == nil },
              "With the setting off no BROWSER is given, and the chat keeps its own")
        let fallbacks: [(String, String?)] = [("w3m", "w3m"), ("open -a Firefox %s", "open -a Firefox %s"), (script.path, nil),
                                              ("/Applications/Shellstar.app/Contents/Resources/BrowserOpen/shellstar-open.js", nil), (" ", nil), ("", nil)]
        check(fallbacks.allSatisfy { theirs, fallback in
                  let values = BrowserWiring.environment(tool: "codex", setup: opening, base: ["BROWSER": theirs])
                  return values[BrowserWiring.browserVariable] == script.path && values[BrowserWiring.fallbackVariable] == fallback
              },
              "The BROWSER the chat would have had is handed on as the fallback, unless it is empty or a script of Shellstar's, which would send the page back")
        var relative = opening
        relative.resources = "Shellstar.app/Contents/Resources"
        var unlined = opening
        unlined.resources += "\n"
        check([relative, unlined].allSatisfy { bad in BrowserWiring.environment(tool: "codex", setup: bad, base: ["BROWSER": "w3m"]).keys
                  .allSatisfy { $0 != BrowserWiring.browserVariable && $0 != BrowserWiring.fallbackVariable && $0 != BrowserWiring.openerVariable } },
              "A Resources path that is not absolute, or breaks a line, gives neither BROWSER nor the fallback")
        // A path a program would cut into words, and a folder where the script should be.
        for (name, isFolder) in [("Opener Spaced", false), ("Opener:Colon", false), ("Opener$Dollar", false), ("Opener'Quote", false), ("OpenerFolder", true)] {
            let other = root.appendingPathComponent(name + "/Shellstar.app/Contents/Resources")
            let file = other.appendingPathComponent(BrowserWiring.opener)
            if isFolder {
                try fm.createDirectory(at: file, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: file)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
            var elsewhere = opening
            elsewhere.resources = other.path
            check(BrowserWiring.environment(tool: "vibe", setup: elsewhere, base: ["BROWSER": "w3m"])[BrowserWiring.browserVariable] == nil,
                  "A script at \(name) is not given: a program that splits BROWSER as a shell or Python does would run nothing")
        }
    }

    /// The JSON that keeps the order it was written in.
    private static func browserWiringJSON() {
        let written = #"{"s":"é 😀 \n \" \\ \/ \u0001 Črna","n":[0,-1.25e-3,12345678901234567890,1E+2,true,false,null],"#
            + #""a":1,"b":2,"a":3,"e":{},"l":[ ], "z" : { "y" : [ 1 , 2 ] } }"#
        check(OrderedJSON.parse(written)?.text == #"{"s":"é 😀 \n \" \\ / \u0001 Črna","n":[0,-1.25e-3,12345678901234567890,1E+2,true,false,null],"#
                  + #""a":3,"b":2,"e":{},"l":[],"z":{"y":[1,2]}}"#,
              "JSON keeps the order of its members, numbers as written and every character, and a key written twice its first place and last value")
        let single = #"{"s":"é 😀 \n \" \\ \/ \u0001 Črna","n":[0,-1.25e-3,12345678901234567890,1E+2,true,false,null],"z":{"y":[1,2]}}"#
        check(OrderedJSON.parse(single).flatMap { try? JSONSerialization.jsonObject(with: Data($0.text.utf8)) } as? NSDictionary
                  == (try? JSONSerialization.jsonObject(with: Data(single.utf8))) as? NSDictionary,
              "What is written again reads the same to JSONSerialization")
        let refused = [#"{"a":1,}"#, #"{"a":01}"#, #"{"a":"\ud800"}"#, #"{"a":"\udc00"}"#, "{\"a\":\"tab\there\"}", #"{"a":1}x"#,
                       #"{"a":.5}"#, #"{"a":-}"#, #"{"a":1.}"#, #"{"a":tru}"#, #"{'a':1}"#, #"{"a" 1}"#, #"{"a":"\x"}"#, #"{"a":"\u12G4"}"#,
                       #"{"a":"open"#, "", "/* c */ {}", String(repeating: "[", count: 300) + String(repeating: "]", count: 300)]
        check(refused.allSatisfy { OrderedJSON.parse($0) == nil },
              "Anything but strict JSON is refused, as JSONSerialization refuses it, and so is a nesting deeper than any configuration")
        check(OrderedJSON.parse(String(repeating: "[", count: 150) + String(repeating: "]", count: 150)) != nil
              && OrderedJSON.parse(" 7 ") == .literal("7") && OrderedJSON.parse(#""x""#) == .string("x"),
              "A nesting of what a configuration has, and a value alone, are read")
    }

    /// A TOML basic string read back, strictly: nil for anything a TOML reader would refuse.
    private static func untoml(_ text: String) -> String? {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count >= 2, scalars.first == "\"", scalars.last == "\"" else { return nil }
        var result = String.UnicodeScalarView(), index = 1
        while index < scalars.count - 1 {
            let scalar = scalars[index]
            guard scalar != "\"", scalar.value >= 0x20 || scalar == "\t", scalar.value != 0x7F else { return nil }
            guard scalar == "\\" else { result.append(scalar); index += 1; continue }
            guard index + 1 < scalars.count - 1 else { return nil }
            index += 2
            switch scalars[index - 1] {
            case "\"": result.append("\"")
            case "\\": result.append("\\")
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "r": result.append("\r")
            case "b": result.append("\u{8}")
            case "f": result.append("\u{C}")
            case "u":
                guard index + 4 <= scalars.count - 1,
                      let value = UInt32(String(String.UnicodeScalarView(scalars[index ..< index + 4])), radix: 16),
                      let decoded = Unicode.Scalar(value) else { return nil }
                result.append(decoded)
                index += 4
            default: return nil
            }
        }
        return String(result)
    }
    /// A TOML array of basic strings read back.
    private static func tomlList(_ text: String) -> [String]? {
        let scalars = Array(text.unicodeScalars)
        guard scalars.first == "[", scalars.last == "]" else { return nil }
        var result: [String] = [], index = 1
        while index < scalars.count - 1 {
            guard scalars[index] == "\"" else { return nil }
            var end = index + 1
            while end < scalars.count - 1, scalars[end] != "\"" { end += scalars[end] == "\\" ? 2 : 1 }
            guard end < scalars.count - 1, let value = untoml(String(String.UnicodeScalarView(scalars[index ... end]))) else { return nil }
            result.append(value)
            index = end + 1
            if scalars[index] == "," { index += 1 } else if index != scalars.count - 1 { return nil }
        }
        return result
    }
}
