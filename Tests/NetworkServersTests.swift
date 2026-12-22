import Foundation

// The names of MCP servers for the Network page, from a harness's own settings, made up here. The person's own files are
// never read by a check.
extension Tests {
    static func networkServers(_ base: URL) async throws {
        let root = base.appendingPathComponent("network-servers"), project = root.appendingPathComponent("coffee-store"), codex = root.appendingPathComponent("codex")
        for folder in [project, codex, project.appendingPathComponent(".codex")] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func write(_ text: String, _ file: URL) throws { try text.write(to: file, atomically: true, encoding: .utf8) }
        let claude = root.appendingPathComponent("claude.json")
        func read(_ tool: String) -> [NetToolServer] { NetToolServer.read(tool, folder: project.path, claude: claude, codex: codex) }
        check(read("claude").isEmpty && read("codex").isEmpty && read("pi").isEmpty, "Without settings nothing is named")
        try write(#"{"oauthAccount":{"x":1},"mcpServers":{"figma":{"type":"http","url":"https://MCP.figma.com/mcp","headers":{"Authorization":"Bearer secret"}},"files":{"command":"npx"}},"projects":{"\#(project.path)":{"mcpServers":{"linear":{"type":"sse","url":"https://mcp.linear.app/sse"}}},"/elsewhere":{"mcpServers":{"other":{"url":"https://other.example/"}}}}}"#, claude)
        try write(#"{"mcpServers":{"docs":{"type":"http","url":"https://docs.example/mcp"},"dev":{"url":"http://localhost:3000/mcp"},"odd":{"url":7}}}"#, project.appendingPathComponent(".mcp.json"))
        let mine = read("claude")
        check(mine == [NetToolServer(name: "linear", host: "mcp.linear.app"), NetToolServer(name: "figma", host: "mcp.figma.com"), NetToolServer(name: "docs", host: "docs.example", ofProject: true)],
              "Claude Code's: the person's for this project and for all, then the project's own; a program, another project's and one on this Mac are left out: \(mine)")
        try write("""
            model = "x"
            [mcp_servers.figma]
            url = "https://mcp.figma.com/mcp" # the design files
            bearer_token_env_var = "FIGMA"
            [mcp_servers."my docs"]
              url = 'https://docs.example/mcp'
            [mcp_servers.files]
            command = "npx"
            [mcp_servers.figma.http_headers]
            url = "https://not-a-server.example/"
            [profiles.other]
            url = "https://no.example/"
            """, codex.appendingPathComponent("config.toml"))
        try write("[mcp_servers.team]\nurl = \"https://team.example/mcp\"\n", project.appendingPathComponent(".codex/config.toml"))
        let theirs = read("codex")
        check(theirs == [NetToolServer(name: "figma", host: "mcp.figma.com"), NetToolServer(name: "my docs", host: "docs.example"), NetToolServer(name: "team", host: "team.example", ofProject: true)],
              "Codex's, from its tables: \(theirs)")
        try write("not json", claude)
        check(read("claude").map(\.name) == ["docs"], "A file that can't be read names nothing")

        let chat = UUID()
        func flow(_ host: String, _ cause: NetCause = .unknown, chain: [String] = ["claude"], id: Int64 = 1) -> NetFlow {
            NetFlow(id: id, chat: chat, started: .now, host: host, address: "1.2.3.4:443", port: 443, seenBy: .proxy, chain: chain, cause: cause)
        }
        let named = NetToolServers.label(flow("mcp.figma.com"), mine)
        check(named.cause == .mcp("figma") && named.detail == NetToolServer.person && NetToolServers.label(flow("docs.example"), mine).detail == NetToolServer.project,
              "A connection of the harness's own program to a server goes by its name, with who set it")
        check([flow("figma.com"), flow("mcp.figma.com", chain: ["claude", "zsh", "curl"]), flow("mcp.figma.com", .command("curl"))].allSatisfy { NetToolServers.label($0, mine) == $0 },
              "and no other: another site, a command, or one that is explained already")
        // The first one asks for the names, which are read away from the main thread and named once they are there.
        let hub = NetworkHub(), asked = Shared(0), servers = NetToolServers { _, _ in asked.update { $0 += 1 }; return mine }
        hub.labeller = { servers.label($0, tool: "claude", folder: "/p", hub: hub) }
        hub.watched(flow("mcp.figma.com"))
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while hub.flows[chat]?.first?.cause == .unknown, clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        hub.watched(flow("mcp.linear.app", id: 2))
        check(hub.flows[chat]?.map(\.cause) == [.mcp("figma"), .mcp("linear")] && asked.get() == 1, "The page names it a moment after it came, and the settings are read once, not at each connection")
    }
}
