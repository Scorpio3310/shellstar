import Foundation

// MARK: Which program made a connection

/// The program that made a connection, and the programs above it up to the chat's harness.
struct NetOrigin: Sendable, Equatable {
    var pid: pid_t
    /// Executable names, the harness first by its tool's name: `["claude", "zsh", "npm"]`.
    var chain: [String]
    /// A command the agent ran: the first words of the first program under a shell, such as `npm install`. Nil when
    /// no shell is above the program.
    var command: String?
    /// It runs below the harness's gateway, which runs the tools of all its chats, and that gateway has this chat's proxy in
    /// its own environment: it hands it on to every chat's commands, so this one may be another chat's.
    var shared = false
    /// It is no program of the harness's, but one that the app runs for the chat (`ChatNetwork.admit`).
    var guest: UUID? = nil
    /// It was over before any look saw it, and its name is all there is of it.
    var over = false
}

/// Finds the program behind a connection among a chat's processes, and names the programs above it.
enum NetChain {
    /// Shells, which the agent's commands run in.
    static let shells: Set<String> = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh"]
    /// What starts the harness: the launcher script's shell, the program that hands the harness to the engine, `env`.
    /// Skipped between the chat's shell and the harness.
    static let launchers: Set<String> = shells.union(["env", "omlx-cli", "omlx", "login"])
    /// Programs that run a script named by their next word, whose name is the script's.
    static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby", "perl", "php"]
    /// Programs whose next word says what they do: `git clone`, `npm install`. Other programs are named alone, as
    /// their next word may be a host, a file or a value.
    static let commands: Set<String> = ["npm", "pnpm", "yarn", "bun", "deno", "git", "pip", "pip3", "uv", "pipx", "poetry",
                                        "cargo", "go", "brew", "gem", "bundle", "docker", "gh", "swift", "conda", "composer",
                                        "mvn", "gradle", "dotnet", "rustup", "corepack"]

    /// The chat's process whose TCP socket goes from `port` to the proxy, or one that carries the chat's mark in the
    /// environment it was started with. Nil for any other program, or one that has gone.
    /// `guests`: what the app itself runs for the chat, in the chat's sandbox. Of each only its tree counts, and only while its
    /// first program lives.
    static func client(port: Int, proxyPort: Int, leader: ProcessEntry, guests: [ChatNetwork.Guest] = [], mark: String, tool: String) -> NetOrigin? {
        let table = ProcessTree.table()
        guard !table.contains(where: { $0.pid == leader.pid && $0.started != leader.started }) else { return nil }
        let members = ProcessTree.members(of: leader.pid, in: table)
        func owns(_ pid: pid_t) -> Bool {
            NetSockets.tcp(of: pid).contains { $0.localPort == port && $0.remotePort == proxyPort && NetFlow.local($0.remote) }
        }
        if let owner = members.first(where: { owns($0.pid) }) {
            return origin(owner.pid, leader: leader.pid, table: table, tool: tool)
        }
        for guest in guests where table.contains(where: { $0.pid == guest.entry.pid && $0.started == guest.entry.started }) {
            guard let owner = ProcessTree.members(of: guest.entry.pid, in: table).first(where: { owns($0.pid) }) else { continue }
            var found = origin(owner.pid, leader: guest.entry.pid, table: table, tool: tool, harness: true)
            // Its first program is the command itself where the shell became it, and has no name of its own in the tree.
            found.command = guest.name
            found.guest = guest.id
            return found
        }
        // A process that left the chat's tree, such as a server that went to the background, still has the chat's
        // variables. Only the chat's own proxy is in them. But a program can start another with any variables it likes,
        // so a program of a chat with Block Internet could pass for one of a chat without it: what no program can take
        // off is its sandbox, and one that a sandbox keeps off the network gets nothing here either.
        let others = Set(members.map(\.pid))
        let own = getuid(), app = getpid()
        for entry in table where entry.user == own && entry.pid != app && entry.pid > 1 && !entry.zombie && !others.contains(entry.pid) {
            guard owns(entry.pid) else { continue }
            guard !NetworkBlock.fenced(entry.pid) else { return nil }
            if ProcessTree.environment(of: entry.pid).contains(mark) || ProcessKin.shared.owns(entry, leader: leader, in: table) {
                return origin(entry.pid, leader: leader.pid, table: table, tool: tool)
            }
            // macOS shows the environment of none of its own programs, such as its curl and git. One below the gateway of the
            // chat's harness, which launchd starts, was told of this proxy by the chat it runs for: nothing else names the port.
            guard let gateway = NetworkGateway.above(entry, tool: tool, table: table) else { return nil }
            var found = origin(entry.pid, leader: gateway.pid, table: table, tool: tool, harness: true)
            found.shared = ProcessTree.environment(of: gateway.pid).contains(mark)
            return found
        }
        return nil
    }

    /// The programs from the harness down to `pid`, and the command it is part of. `harness`: the leader is the harness's own
    /// program, and all below it is what it runs. `called`: its name, for one that may be over by now.
    static func origin(_ pid: pid_t, leader: pid_t, table: [ProcessEntry], tool: String, harness: Bool = false, called: String? = nil) -> NetOrigin {
        let parents = Dictionary(table.map { ($0.pid, $0.parent) }, uniquingKeysWith: { first, _ in first })
        var path: [pid_t] = []
        var current = pid
        while current > 1, current != leader, path.count < 64, !path.contains(current) {
            path.append(current)
            current = parents[current] ?? 0
        }
        path.reverse()
        // One that is over, and that no look saw, has no place in the tree: it is not one that has left it. Its name is all there is.
        guard pid == leader || parents[pid] != nil else {
            return NetOrigin(pid: pid, chain: [tool] + [called.flatMap(clean)].compactMap { $0 }.filter { $0 != tool }, command: nil, over: true)
        }
        let names = path.map { one in
            let name = name(of: one)
            return name == "?" && one == pid ? called.flatMap(clean) ?? name : name
        }
        // The launchers above the harness go: the first other program is the harness. One that has left the chat's tree has no
        // harness above it, and all of it is what the harness ran.
        let start = harness || current != leader ? -1 : names.firstIndex { !launchers.contains($0) && $0 != helper } ?? names.count
        var chain = [tool]
        var command: String?
        // One that has left the tree is a command, whatever started it: what the harness itself leaves is known by its name.
        var shell = !harness && current != leader
        for (index, name) in names.enumerated() where index >= start {
            if index == start { continue }
            // One between the harness and it that is over by now: a shell that ran it, far more often than anything else.
            if name == "?", index < names.count - 1 { shell = true; continue }
            if chain.last != name || shells.contains(name) { chain.append(name) }
            if shells.contains(name) { shell = true; continue }
            if shell && command == nil { command = words(ProcessTree.arguments(of: path[index]), name: name) }
        }
        return NetOrigin(pid: pid, chain: chain, command: command)
    }
    /// This app's own program, which starts the harness for every engine but oMLX.
    static let helper = URL(fileURLWithPath: Engines.helper).lastPathComponent

    /// A process's executable, by its file's name.
    static func name(of pid: pid_t) -> String {
        guard let path = ProcessTree.executable(of: pid) else { return "?" }
        return clean(URL(fileURLWithPath: path).lastPathComponent) ?? "?"
    }
    /// A program's name as it may be shown: letters, digits and a few signs, at most 40 of them.
    static func clean(_ name: String) -> String? {
        guard !name.isEmpty, name.count <= 40,
              name.unicodeScalars.allSatisfy({ ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || "._+-".unicodeScalars.contains($0) }) else { return nil }
        return name
    }

    /// The first words of a command, from the words its program was started with: the program, and for a program
    /// that has commands of its own, the command. Never a path, a host or a value. `name` stands in for a program
    /// whose words macOS does not show.
    static func words(_ arguments: [String], name: String) -> String {
        var arguments = arguments
        // A program that renames its process, as npm, pnpm and yarn do, shows its words as one, `npm view left-pad`,
        // followed by as many empty ones as it was started with. A path, which may have spaces in it, is left whole.
        while arguments.count > 1, arguments.last?.isEmpty == true { arguments.removeLast() }
        if arguments.count == 1, let only = arguments.first, only.contains(" "),
           let program = only.split(separator: " ").first, !program.contains("/") {
            arguments = only.split(separator: " ").map(String.init)
        }
        guard let first = arguments.first, let named = clean(URL(fileURLWithPath: first).lastPathComponent) else { return name }
        var program = named
        var rest = Array(arguments.dropFirst())
        if interpreters.contains(program.lowercased()) || program.lowercased().hasPrefix("python") {
            // `python3 -m pip install`, `node …/npm-cli.js install`.
            if let module = rest.firstIndex(of: "-m"), module + 1 < rest.count, let inner = clean(rest[module + 1]) {
                program = inner
                rest = Array(rest[(module + 2)...])
            } else if let script = rest.firstIndex(where: { !$0.hasPrefix("-") }), rest[script].contains("/") || rest[script].contains("."),
                      let inner = scriptName(rest[script]) {
                program = inner
                rest = Array(rest[(script + 1)...])
            }
        }
        guard commands.contains(program.lowercased()), let next = rest.first(where: { !$0.hasPrefix("-") }),
              next.count <= 20, next.unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || $0 == "-" }), !next.hasPrefix("-") else { return program }
        return program + " " + next
    }
    /// What a script is called, without its folder and its kind: `npm` for `…/bin/npm-cli.js`.
    static func scriptName(_ path: String) -> String? {
        var name = URL(fileURLWithPath: path).lastPathComponent
        for ending in [".js", ".cjs", ".mjs", ".ts", ".py", ".rb", ".pl", ".php"] where name.hasSuffix(ending) {
            name = String(name.dropLast(ending.count))
            break
        }
        if name.hasSuffix("-cli") { name = String(name.dropLast(4)) }
        return clean(name)
    }
}

// MARK: Why

/// Why a connection was made, as far as the app can tell from where it went and which program made it. An outside
/// labeller, which knows the chat's tool calls, may name it better (`NetworkHub.labeller`).
enum NetCauses {
    /// What each harness is known to reach for itself, by host: `*.` matches every name under a domain. From the
    /// measurements in docs of the Network research (harnesses.md §2.2).
    static let hosts: [String: [String: NetCause]] = [
        // The second: a sign-in to a Claude account that has run out. Claude Code tries to renew it with every message, also on a
        // model of one's own, and no switch of its own stops that (2.1.353, tried with a stand-in). It waits for nothing.
        "claude": ["api.anthropic.com": .harness("telemetry"), "platform.claude.com": .harness("sign-in"), "downloads.claude.ai": .harness("update"),
                   "registry.npmjs.org": .harness("update"), "raw.githubusercontent.com": .harness("update")],
        "codex": ["ab.chatgpt.com": .harness("telemetry"), "github.com": .harness("plugins"), "api.github.com": .harness("update"),
                  "registry.npmjs.org": .harness("update"), "raw.githubusercontent.com": .harness("update")],
        "opencode": ["models.opencode.ai": .harness("model list"), "registry.npmjs.org": .harness("plugins")],
        "openclaw": ["api.github.com": .harness("update")],
        "pi": ["pi.dev": .harness("update"), "github.com": .harness("update"), "release-assets.githubusercontent.com": .harness("update")],
        "omp": ["registry.npmjs.org": .harness("update"), "build.stencil.so": .harness("update"), "catalog.stencil.so": .harness("model list"),
                "hyper.charm.land": .harness("model list"), "coding-intl.dashscope.aliyuncs.com": .harness("model list"),
                "api.commandcode.ai": .harness("model list"), "api.venice.ai": .harness("model list"), "api.kilo.ai": .harness("model list"),
                "zenmux.ai": .harness("model list"), "mcp.parallel.ai": .tool("web_search")],
        "vibe": ["pypi.org": .harness("update")],
        "copilot": ["api.github.com": .harness("update"), "github.com": .harness("update"),
                    "release-assets.githubusercontent.com": .harness("update")],
        "qwen": ["models.dev": .harness("model list"), "*.rum.aliyuncs.com": .harness("telemetry"), "registry.npmjs.org": .harness("update")],
        "goose": ["models.dev": .harness("model list"), "us.i.posthog.com": .harness("telemetry")],
        "hermes": ["api.github.com": .harness("update"), "raw.githubusercontent.com": .harness("update"), "github.com": .harness("plugins"),
                   "hermes-agent.nousresearch.com": .harness("plugins"), "mcp.exa.ai": .tool("web_extract"),
                   "search.parallel.ai": .tool("web_search")],
    ]

    /// What a harness does by itself that no chat needs. It is not offered to be let through.
    static let aside: Set<String> = ["telemetry", "update"]
    static func aside(tool: String, host: String) -> Bool {
        if case .harness(let what?) = known(tool: tool, host: host) { return aside.contains(what) }
        return false
    }
    /// What a harness is known to reach a host for. Nil for a host it is not known to use.
    static func known(tool: String, host: String) -> NetCause? {
        guard let table = hosts[tool] else { return nil }
        let name = NetEngine.bare(host)
        if let cause = table[name] { return cause }
        return table.first { $0.key.hasPrefix("*.") && name.hasSuffix($0.key.dropFirst()) }?.value
    }

    /// The engine's for its own address, a command's for what runs under a shell, and the harness's own for a host
    /// it is known to use. Unknown otherwise, until something that knows the tool calls says.
    static func cause(tool: String, host: String, port: Int, origin: NetOrigin?, engine: NetEngine?) -> NetCause {
        if let engine, engine.serves(host, port) { return .model }
        if let command = origin?.command { return .command(command) }
        if let known = known(tool: tool, host: host) { return known }
        // What lived for so short a time that no look saw it is a command: the harness and its servers stay. That happens where many
        // start at once, as `ProcessKin` rests between its looks then. An interpreter's name alone doesn't say whose script it ran.
        if let origin, origin.over, origin.chain.count > 1, let name = origin.chain.last, !NetChain.interpreters.contains(name) { return .command(name) }
        return .unknown
    }
}
