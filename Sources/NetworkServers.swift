import Foundation

// MARK: Whose MCP server a site is

/// An MCP server elsewhere that a harness is set up with: its name there, and its host. Nothing else of the harness's
/// settings is kept: they hold keys.
struct NetToolServer: Sendable, Equatable {
    var name: String
    var host: String
    /// Set by the project's own file, which may have come with the project, and not by the person.
    var ofProject = false
    /// The plugin that brought it.
    var plugin: String? = nil

    /// Where the server is set, as a row's details say it.
    static let project = "From this project’s settings", person = "Added by you"
    var place: String { ofProject ? Self.project : plugin.map { Self.brought + $0 } ?? Self.person }
    private static let brought = "From your plugin "
    /// The plugin that such words name.
    static func plugin(_ place: String) -> String? { place.hasPrefix(brought) ? String(place.dropFirst(brought.count)) : nil }

    /// The servers a harness is set up with in a folder, as its own files say it now, for the harnesses whose files the app
    /// knows (`ContextFiles.mcp`). One that is a program on this Mac is left out: its connections are told by the program.
    static func read(_ tool: String, folder: String, claude: URL = ContextFiles.claudeFile, codex: URL = CodexStore.root, plugins: URL = ClaudeSettings.user.deletingLastPathComponent()) -> [NetToolServer] {
        switch tool {
        case "claude":
            let mine = object(claude), projects = mine["projects"] as? [String: Any]
            let own = json((projects?[folder] as? [String: Any])?["mcpServers"]) + json(mine["mcpServers"])
            return own + json(object(URL(fileURLWithPath: folder).appendingPathComponent(".mcp.json"))["mcpServers"]).map {
                NetToolServer(name: $0.name, host: $0.host, ofProject: true)
            } + Self.plugins(of: plugins)
        case "codex":
            return toml(codex.appendingPathComponent("config.toml"))
                + toml(URL(fileURLWithPath: folder).appendingPathComponent(".codex/config.toml")).map { NetToolServer(name: $0.name, host: $0.host, ofProject: true) }
        default: return []
        }
    }

    /// The servers of the plugins that are switched on in Claude Code: each has them in its own folder.
    private static func plugins(of home: URL) -> [NetToolServer] {
        let on = object(home.appendingPathComponent("settings.json"))["enabledPlugins"] as? [String: Any] ?? [:]
        let there = object(home.appendingPathComponent("plugins/installed_plugins.json"))["plugins"] as? [String: Any] ?? [:]
        return there.sorted { $0.key < $1.key }.filter { on[$0.key] as? Bool == true }.flatMap { key, places -> [NetToolServer] in
            guard let path = ((places as? [[String: Any]])?.last?["installPath"] as? String), path.hasPrefix("/") else { return [] }
            let file = object(URL(fileURLWithPath: path).appendingPathComponent(".mcp.json")), name = String(key.prefix { $0 != "@" })
            return json(file["mcpServers"] ?? file).map { NetToolServer(name: $0.name, host: $0.host, plugin: name) }
        }
    }

    private static let most = 32 << 20
    private static func data(_ file: URL) -> Data? {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])), size.isRegularFile == true, (size.fileSize ?? 0) < most else { return nil }
        return try? Data(contentsOf: file)
    }
    private static func object(_ file: URL) -> [String: Any] {
        data(file).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
    }
    /// `{"figma": {"type": "http", "url": "https://mcp.figma.com/mcp"}}`.
    static func json(_ servers: Any?) -> [NetToolServer] {
        (servers as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.compactMap { made($0.key, ($0.value as? [String: Any])?["url"] as? String) }
    }
    /// `[mcp_servers.figma]` and in its table `url = "https://mcp.figma.com/mcp"`. Other ways to write the same are not read.
    static func toml(_ file: URL) -> [NetToolServer] {
        guard let text = data(file).map({ String(decoding: $0, as: UTF8.self) }) else { return [] }
        var name: String?, found: [NetToolServer] = []
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") {
                name = line.wholeMatch(of: /\[\s*mcp_servers\s*\.\s*(?:"([^"\\]+)"|([A-Za-z0-9_-]+))\s*\]\s*(?:#.*)?/).flatMap { ($0.1 ?? $0.2).map(String.init) }
            } else if let name, let url = line.wholeMatch(of: /url\s*=\s*(?:"([^"\\]*)"|'([^']*)')\s*(?:#.*)?/), let server = made(name, (url.1 ?? url.2).map(String.init)) {
                found.append(server)
            }
        }
        return found
    }
    private static func made(_ name: String, _ url: String?) -> NetToolServer? {
        guard !name.isEmpty, name.count <= 60, let url, let parts = URLComponents(string: url), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host.flatMap({ NetAllowance.name($0) }) else { return nil }
        return NetToolServer(name: name, host: host)
    }
}

/// Names the connections of a chat's harness to an MCP server that it is set up with. The files are read away from the
/// main thread, when a connection comes that nothing explains, and at most every half minute.
@MainActor final class NetToolServers {
    private struct Known { var servers: [NetToolServer] = []; var read: ContinuousClock.Instant?; var reading = false }
    private var known: [String: Known] = [:]
    private let read: @Sendable (String, String) -> [NetToolServer]
    static let age = Duration.seconds(30)

    init(read: @escaping @Sendable (String, String) -> [NetToolServer]) { self.read = read }

    /// The connection with the server's name for its cause, when the harness's own program made it and no more is known.
    static func label(_ flow: NetFlow, _ servers: [NetToolServer]) -> NetFlow {
        guard flow.cause == .unknown, flow.chain.count == 1, let host = flow.host.flatMap(NetAllowance.name),
              let server = servers.first(where: { $0.host == host }) else { return flow }
        var named = flow
        (named.cause, named.detail) = (.mcp(server.name), server.place)
        return named
    }
    func label(_ flow: NetFlow, tool: String, folder: String, hub: NetworkHub) -> NetFlow {
        guard flow.cause == .unknown, flow.chain.count == 1, flow.host != nil else { return flow }
        let key = tool + "\u{0}" + folder, mine = known[key] ?? Known()
        if !mine.reading, mine.read.map({ .now - $0 > Self.age }) ?? true {
            known[key, default: Known()].reading = true
            let read = read
            Task { [weak self, weak hub] in
                let servers = await Task.detached(priority: .utility) { read(tool, folder) }.value
                guard let self else { return }
                known[key] = Known(servers: servers, read: .now)
                guard let hub, !servers.isEmpty else { return }
                for flow in hub.flows[flow.chat] ?? [] where flow.cause == .unknown {
                    let named = Self.label(flow, servers)
                    if named.cause != flow.cause { hub.relabel(flow.chat, flow.id, cause: named.cause, detail: named.detail) }
                }
            }
        }
        return Self.label(flow, mine.servers)
    }
}
