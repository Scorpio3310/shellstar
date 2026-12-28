import Foundation
import Synchronization

// Watching: each chat's proxy, with curl through it to a server on this Mac; the variables the app and the launcher
// script give a chat; the socket observer; the causes; the history on disk; and the policy's file. No harness runs,
// and no request leaves the Mac: the proxy's names are looked up in a table of the checks' own.
extension Tests {
    static func networkWatch(_ temp: URL) async throws {
        let base = temp.appendingPathComponent("network-watch")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        networkCauses()
        try networkVariables(base)
        try networkLauncher()
        try await networkProxy(base)
        try await networkSocketWatch(base)
        try await networkHubWatch(base)
        try networkHistory(base)
        try await networkHistoryLines(base)
        networkPolicy(base)
    }

    /// The name the checks' proxies know, which no resolver does.
    nonisolated static let netHost = "site.shellstar.invalid"

    // MARK: A server and a chat of the checks' own

    /// A server on this Mac's loopback address that answers every request with `size` bytes. With a `delay` it sends
    /// them in one chunk at once, and the end of the answer that many seconds later: the connection lives that long.
    final class NetServer: Sendable {
        let port: Int
        let size: Int
        private let fd: Int32
        private let delay: Double
        private let state = Mutex((stopped: false, requests: 0))

        init(size: Int, delay: Double = 0) throws {
            let listener = try BenchProxy.listen()
            fd = listener.fd
            port = listener.port
            self.size = size
            self.delay = delay
            Thread.detachNewThread { [self] in serve() }
        }
        var requests: Int { state.withLock { $0.requests } }
        /// What came before the empty line of each request.
        let said = Mutex<[String]>([])
        var heads: [String] { said.withLock { $0 } }
        func stop() { state.withLock { $0.stopped = true } }

        private func serve() {
            while !state.withLock({ $0.stopped }) {
                guard Wire.wait(fd, Int16(POLLIN), 0.2) else { continue }
                let client = accept(fd, nil, nil)
                guard client >= 0 else { continue }
                Wire.prepare(client)
                Thread.detachNewThread { [self] in
                    var buffer: [UInt8] = []
                    if case .found = Wire.head(client, &buffer, limit: 64 << 10, patience: 10) {
                        said.withLock { $0.append(String(decoding: buffer, as: UTF8.self)) }
                        state.withLock { $0.requests += 1 }
                        let body = [UInt8](repeating: UInt8(ascii: "x"), count: size)
                        if delay > 0 {
                            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
                            _ = Wire.send(client, Array(head.utf8) + Array((String(size, radix: 16) + "\r\n").utf8) + body + Array("\r\n".utf8), within: 10)
                            Thread.sleep(forTimeInterval: delay)
                            _ = Wire.send(client, Array("0\r\n\r\n".utf8), within: 10)
                        } else {
                            let head = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(size)\r\nConnection: close\r\n\r\n"
                            _ = Wire.send(client, Array(head.utf8) + body, within: 10)
                        }
                    }
                    shutdown(client, SHUT_WR)
                    Wire.drain(client, most: 1 << 16, patience: 0.5)
                    close(client)
                }
            }
            close(fd)
        }
    }

    /// What the checks' chats report, and which of them are blocked.
    final class NetReports: Sendable {
        let flows = Mutex<[NetFlow]>([])
        let blocked = Mutex<Set<UUID>>([])
        func add(_ flow: NetFlow) { flows.withLock { $0.append(flow) } }
        /// Each connection's latest news.
        var latest: [NetFlow] {
            flows.withLock { list in
                var seen: [Int64: NetFlow] = [:]
                for flow in list { seen[flow.id] = flow }
                return seen.values.sorted { $0.id < $1.id }
            }
        }
        /// Waits up to `seconds` for a connection that `matches` and has ended.
        func ended(within seconds: Double = 4, _ matches: @Sendable (NetFlow) -> Bool) async -> NetFlow? {
            let clock = ContinuousClock(), limit = clock.now + .milliseconds(Int(seconds * 1000))
            while clock.now < limit {
                if let found = latest.first(where: { matches($0) && $0.ended != nil }) { return found }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

    /// Runs `script` in `/bin/sh` as a chat's shell would: it waits for a line on its input, which comes once
    /// `started` has been told the shell's process. Returns its status and what it printed.
    static func netChat(_ script: String, environment: [String: String], started: (ProcessEntry) -> Void) async throws -> (Int32, String) {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Each program is the shell's child, as in a chat: the shell does not become the last one.
        process.arguments = ["-c", "read go; " + script + "; exit $?"]
        process.environment = environment.merging(["PATH": "/usr/bin:/bin"]) { $1 }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        guard let leader = ProcessTree.entry(process.processIdentifier) else {
            process.terminate()
            throw BenchProxy.Fault("The chat's shell did not start.")
        }
        started(leader)
        try input.fileHandleForWriting.write(contentsOf: Data("go\n".utf8))
        try input.fileHandleForWriting.close()
        let reader = output.fileHandleForReading
        return await Task.detached {
            let data = reader.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
    /// Runs a program outside any chat.
    static func netRun(_ program: String, _ arguments: [String], environment: [String: String] = ["PATH": "/usr/bin:/bin"]) async throws -> (Int32, String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let reader = output.fileHandleForReading
        return await Task.detached {
            let data = reader.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
    nonisolated static func netSetup(_ reports: NetReports, engine: NetEngine? = nil, folder: String = "/tmp/project") -> ChatNetwork.Setup {
        ChatNetwork.Setup(tool: "claude", folder: folder, model: "test-model", engine: engine, upstream: nil,
                          resolve: { $0 == netHost ? ["127.0.0.1", "203.0.113.7"] : [] }, report: { reports.add($0) },
                          blocked: { chat in reports.blocked.withLock { $0.contains(chat) } })
    }

    // MARK: Why

    private static func networkCauses() {
        check(NetChain.words(["npm view wcag-contrast version"], name: "node") == "npm view"
              && NetChain.words(["npm view wcag-contrast version", "", "", "", ""], name: "node") == "npm view"
              && NetChain.words(["/Applications/Some App.app/Contents/MacOS/Some App"], name: "app") == "app"
              && NetChain.words(["/bin/zsh"], name: "zsh") == "zsh",
              "A program that renames its process, as npm does, is named by its words; a path with spaces is not taken apart")
        check(NetChain.words(["git", "clone", "https://github.com/a/b"], name: "git") == "git clone"
              && NetChain.words(["/usr/local/bin/node", "/usr/local/lib/node_modules/npm/bin/npm-cli.js", "install", "left-pad"], name: "node") == "npm install"
              && NetChain.words(["python3", "-m", "pip", "install", "requests"], name: "python3") == "pip install"
              && NetChain.words(["/opt/homebrew/bin/python3.13", "/Users/x/manage.py", "runserver"], name: "python3.13") == "manage"
              && NetChain.words(["bun", "run", "dev"], name: "bun") == "bun run"
              && NetChain.words(["curl", "-s", "https://example.com/secret?q=1"], name: "curl") == "curl"
              && NetChain.words(["ssh", "myserver"], name: "ssh") == "ssh"
              && NetChain.words(["git", "--no-pager", "log"], name: "git") == "git log"
              && NetChain.words(["git", "-C", "/some/path", "status"], name: "git") == "git",
              "A command's first words: the program, and its own command where it has commands; never a path, a host or a value")
        check(NetChain.words([], name: "curl") == "curl" && NetChain.words(["/x/a b/évil;rm"], name: "tool") == "tool",
              "A program whose words macOS does not show is named by its file, and an odd name is not taken")
        check(NetCauses.known(tool: "claude", host: "api.anthropic.com") == .harness("telemetry")
              && NetCauses.known(tool: "claude", host: "API.Anthropic.com") == .harness("telemetry")
              && NetCauses.known(tool: "codex", host: "github.com") == .harness("plugins")
              && NetCauses.known(tool: "opencode", host: "models.opencode.ai") == .harness("model list")
              && NetCauses.known(tool: "qwen", host: "cn-hangzhou.rum.aliyuncs.com") == .harness("telemetry")
              && NetCauses.known(tool: "qwen", host: "rum.aliyuncs.com") == nil
              && NetCauses.known(tool: "hermes", host: "search.parallel.ai") == .tool("web_search")
              && NetCauses.known(tool: "omp", host: "mcp.parallel.ai") == .tool("web_search")
              && NetCauses.known(tool: "claude", host: "github.com") == nil && NetCauses.known(tool: "nobody", host: "github.com") == nil,
              "The harnesses' own hosts name their cause, a whole domain where the table says so, and only for that harness")
        check(Set(NetCauses.hosts.keys).isSubset(of: Set(Harness.known.map(\.id))), "The host table names only harnesses the app knows")
        let engine = NetEngine(host: "127.0.0.1", port: 8000, name: "oMLX")
        let command = NetOrigin(pid: 1, chain: ["claude", "zsh", "npm"], command: "npm install")
        check(NetCauses.cause(tool: "claude", host: "localhost", port: 8000, origin: command, engine: engine) == .model
              && NetCauses.cause(tool: "claude", host: "registry.npmjs.org", port: 443, origin: command, engine: engine) == .command("npm install")
              && NetCauses.cause(tool: "claude", host: "registry.npmjs.org", port: 443, origin: nil, engine: engine) == .harness("update")
              && NetCauses.cause(tool: "claude", host: "example.com", port: 443, origin: nil, engine: engine) == .unknown
              && engine.serves("[::1]", 8000) && !engine.serves("127.0.0.1", 8001),
              "The engine's address is the model's, a command run in a shell is the command's, then the harness's table, else unknown")
    }

    // MARK: The variables

    private static func networkVariables(_ base: URL) throws {
        check(ChatEnvironment.foreign.isSuperset(of: ChatNetwork.words) && ChatNetwork.words == ["SHELLSTAR_NET_PROXY", "SHELLSTAR_NET_NO_PROXY"],
              "The app's words to the script about the proxy never come from the app's own environment")
        let reports = NetReports()
        var setup = netSetup(reports)
        setup.engine = NetEngine(host: "studio.local", port: 8080, name: "Custom Endpoint")
        let network = try ChatNetwork(setup)
        defer { network.end() }
        let harness = network.harnessEnvironment()
        check(network.address == "http://127.0.0.1:\(network.port)" && network.port > 1024
              && network.environment() == ["SHELLSTAR_NET_PROXY": network.address, "SHELLSTAR_NET_NO_PROXY": "localhost,127.0.0.1,::1,studio.local"]
              && Set(harness.keys) == ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "all_proxy", "NO_PROXY", "no_proxy",
                                       "NODE_USE_ENV_PROXY"]
              && harness["HTTPS_PROXY"] == network.address && harness["no_proxy"] == "localhost,127.0.0.1,::1,studio.local"
              && harness["NODE_USE_ENV_PROXY"] == "1",
              "A chat's proxy listens on a port of its own; the harness gets it in every proxy variable, upper and lower case, with this Mac and the engine around it, and Node told to use it")

        // As a chat starts: the launch carries the proxy, and the script's words, and the person's own proxy variables stay for their shell files.
        let stub = base.appendingPathComponent("stub.command")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: stub)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let project = base.appendingPathComponent("project").path
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        var chat = ChatSetup()
        chat.script = { stub.path }
        chat.shell = ChatShell(path: "/bin/sh", flags: [])
        chat.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "HTTPS_PROXY": "http://corporate:3128", "SHELLSTAR_NET_PROXY": "left over"]
        chat.browser = { nil }
        chat.hooks = { nil }
        chat.network = { nil }
        func values(_ launch: ChatLaunch) -> [String: String] {
            Dictionary(launch.environment.map { line in
                let cut = line.firstIndex(of: "=")!
                return (String(line[..<cut]), String(line[line.index(after: cut)...]))
            }) { $1 }
        }
        let unwatched = try ChatLaunch.make(mode: .new, path: project, model: "m", tool: "claude", setup: chat)
        check(unwatched.network == nil && values(unwatched)["SHELLSTAR_NET_PROXY"] == nil && values(unwatched)["HTTPS_PROXY"] == "http://corporate:3128",
              "Without Watch Network Traffic a chat has no proxy, a stale word from the app's own start is gone, and the person's proxy stays")
        chat.network = { NetworkWiring.Setup(report: { reports.add($0) }, upstream: { nil }) }
        let watched = try ChatLaunch.make(mode: .new, path: project, model: "m", tool: "claude", setup: chat)
        defer { watched.network?.end() }
        let given = values(watched)
        check(watched.network != nil && given["SHELLSTAR_NET_PROXY"] == watched.network?.address
              && given["SHELLSTAR_NET_NO_PROXY"] == "localhost,127.0.0.1,::1" && given["HTTPS_PROXY"] == "http://corporate:3128"
              && given["NODE_USE_ENV_PROXY"] == nil && watched.network?.setup.folder == project && watched.network?.setup.tool == "claude",
              "With it the chat's launch carries a proxy that listens already, and the script's two words; the person's shell files still see their own proxy")
        check(watched != unwatched && watched == watched, "A launch with a proxy is not the same launch as one without")
    }

    /// The launcher script takes the app's words as it starts and puts the proxy variables back just before the harness.
    private static func networkLauncher() throws {
        let launcher = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        var functions = ""
        for name in ["network_words", "around_proxy", "network_proxy"] {
            guard let start = launcher.range(of: "\n\(name)() {"), let end = launcher[start.upperBound...].range(of: "\n}\n") else {
                return check(false, "The launcher has \(name)")
            }
            functions += String(launcher[start.lowerBound ..< end.upperBound])
        }
        check(launcher.contains("\n  browser_path\n  network_words\n"), "The launcher reads the proxy's words as it starts, with the browser's")
        // Only what else must not reach the harness, or its start, is taken away in between.
        check(launcher.contains("network_proxy &&\n      engine_only && clear_of_project \"$dir\" && exec \"${LAUNCHER[@]}\" \"${args[@]}\" )")
              && launcher.contains("\nembedded_tool() {")
              && launcher.contains("\n  network_proxy\n  engine_only\n  clear_of_project \"$1\"\n  exec \"${NET_FENCE[@]}\" /bin/zsh -fc 'trap - INT QUIT; cd \"$1\"")
              && launcher.contains("embedded_tool \"$@\" <&3 >&4 3<&- 4>&- &") && launcher.contains("embedded_tool \"$@\" <&0 &"),
              "In Terminal and in the window alike, the proxy variables are set in the subshell that becomes the harness, just before it does")
        // What goes around a proxy that stays the person's: this Mac, added to their own list.
        let here = "localhost,.localhost,127.0.0.1,0.0.0.0,::1"
        func ran(_ given: String, _ theirs: [String: String] = ["HTTPS_PROXY": "http://corporate:3128", "NO_PROXY": "intranet"]) throws -> [String: String] {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", functions + "\n" + given + "\nnetwork_words; ( network_proxy; /usr/bin/env )"]
            process.environment = ["PATH": "/usr/bin:/bin"].merging(theirs) { $1 }
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return Dictionary(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line -> (String, String)? in
                guard let cut = line.firstIndex(of: "=") else { return nil }
                return (String(line[..<cut]), String(line[line.index(after: cut)...]))
            }) { $1 }
        }
        let proxy = "http://127.0.0.1:4321", around = "localhost,127.0.0.1,::1,studio.local"
        let set = try ran("export SHELLSTAR_NET_PROXY=\(proxy) SHELLSTAR_NET_NO_PROXY=\(around)")
        let expected = ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "all_proxy"].allSatisfy { set[$0] == proxy }
            && set["NO_PROXY"] == around && set["no_proxy"] == around && set["NODE_USE_ENV_PROXY"] == "1"
        check(expected && set["SHELLSTAR_NET_PROXY"] == nil && set["SHELLSTAR_NET_NO_PROXY"] == nil,
              "The harness gets the chat's proxy in every variable, over what the person's shell files set, and the app's words go")
        for odd in ["http://example.com:8080", "http://127.0.0.1:80/x", "http://127.0.0.1:8080 -x", "socks5://127.0.0.1:1080"] {
            let left = try ran("export SHELLSTAR_NET_PROXY='\(odd)' SHELLSTAR_NET_NO_PROXY=localhost")
            check(left["HTTPS_PROXY"] == "http://corporate:3128" && left["NO_PROXY"] == "intranet," + here && left["NODE_USE_ENV_PROXY"] == nil
                  && left["SHELLSTAR_NET_PROXY"] == nil, "A proxy that is not on this Mac's loopback address is not taken: \(odd)")
        }
        let none = try ran("")
        check(none["HTTPS_PROXY"] == "http://corporate:3128" && none["NODE_USE_ENV_PROXY"] == nil && none["NO_PROXY"] == "intranet," + here
              && none["no_proxy"] == none["NO_PROXY"], "Without the app's words the person's proxy stays, and what is on this Mac is reached around it")
        let bare = try ran("", ["NO_PROXY": "intranet"])
        check(bare["NO_PROXY"] == "intranet" && bare["no_proxy"] == nil && bare["HTTPS_PROXY"] == nil, "and without a proxy nothing changes")
        for (theirs, upper, lower) in [([:], here, here), (["no_proxy": "a, b,"], "a, b," + here, "a, b," + here),
                                       (["NO_PROXY": "a", "no_proxy": "::1 localhost"], "a," + here, "::1 localhost,.localhost,127.0.0.1,0.0.0.0"),
                                       (["NO_PROXY": "*"], "*", "*"), (["NO_PROXY": "a,localhost:80"], "a,localhost:80," + here, "a,localhost:80," + here)] {
            let kept = try ran("", theirs.merging(["ALL_PROXY": "socks5://corporate:1080"]) { $1 })
            check(kept["NO_PROXY"] == upper && kept["no_proxy"] == lower && kept["ALL_PROXY"] == "socks5://corporate:1080",
                  "This Mac is added to the person's own list, whichever of the two they set: \(theirs) \(kept["NO_PROXY"] ?? "-") \(kept["no_proxy"] ?? "-")")
        }
        check(try ran("ENGINE_HERE=192.168.7.7")["NO_PROXY"] == "intranet," + here + ",192.168.7.7", "An engine at the Mac's own address in a network is on the list, too")

        // A proxy of the person's own: the chat's is asked about it, and hears of no name and password.
        let asked = try StubServer()
        defer { asked.stop() }
        let own = "http://127.0.0.1:\(asked.port)", words = "export SHELLSTAR_NET_PROXY=\(own) SHELLSTAR_NET_NO_PROXY=localhost"
        func heard() -> [String] { asked.bodies.withLock { let all = $0; $0 = []; return all } }
        for (theirs, told) in [(["HTTPS_PROXY": "http://corporate:3128", "NO_PROXY": "intranet"], "http://corporate:3128\nintranet\n"),
                               (["http_proxy": "http://me:s3cret@x@corporate:3128", "no_proxy": "a,b"], "http://@corporate:3128\na,b\n"),
                               (["ALL_PROXY": "me:s3cret@corporate:3128"], "@corporate:3128\n\n")] {
            asked.answers.withLock { $0 = ["POST /upstream": (200, "chain")] }
            let chained = try ran(words, theirs), first = heard()
            check(first == [told] && chained["HTTPS_PROXY"] == own && chained["all_proxy"] == own && chained["NO_PROXY"] == "localhost",
                  "The chat's proxy is told of the person's, without a password, and goes on through it: \(first)")
            asked.answers.withLock { $0 = ["POST /upstream": (200, "leave")] }
            let kept = try ran(words, theirs), second = heard()
            let list = (theirs["NO_PROXY"] ?? theirs["no_proxy"]).map { $0 + "," } ?? ""
            check(second == [told] && theirs.allSatisfy { kept[$0.key] == $0.value || $0.key.lowercased() == "no_proxy" } && !kept.values.contains(own)
                  && kept["NODE_USE_ENV_PROXY"] == nil && kept["NO_PROXY"] == list + here && kept["no_proxy"] == list + here,
                  "One it can't go on through stays the chat's as the person set it, and what is on this Mac is reached around it")
            check(try ran(words + "; NET_BLOCKED=1", theirs)["HTTPS_PROXY"] == own, "With Block Internet the chat never keeps the person's")
            _ = heard()
        }
        check(try ran(words, [:])["HTTPS_PROXY"] == own && heard().isEmpty, "Without a proxy of the person's nothing is asked")

        // And what programs make of it, each by rules of its own: an engine on this Mac, and a proxy that nobody answers at.
        let engine = try StubServer()
        defer { engine.stop() }
        engine.answers.withLock { $0 = ["GET /v1/models": (200, "the engine")] }
        asked.answers.withLock { $0 = ["POST /upstream": (200, "leave")] }
        var programs = [("curl", ["/usr/bin/curl", "-q", "-s", "--max-time", "10"])]
        if let node = EngineRun.find("node", in: ProcessInfo.processInfo.environment) {
            programs.append(("Node.js", [node, "-e", "fetch(process.argv[1]).then(r => r.text()).then(t => process.stdout.write(t), () => process.exit(1))"]))
        }
        func reached(_ program: [String], _ given: String, at host: String) throws -> String {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", functions + "\n" + given + "\nexec \"$@\"", "bash"] + program + ["http://\(host):\(engine.port)/v1/models"]
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory(), "HTTP_PROXY": "http://127.0.0.1:1", "http_proxy": "http://127.0.0.1:1",
                                   "ALL_PROXY": "http://127.0.0.1:1", "NO_PROXY": "intranet", "NODE_USE_ENV_PROXY": "1"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        for (name, program) in programs {
            check(try reached(program, "", at: "127.0.0.1") == "", "\(name) goes to a dead proxy for an engine on this Mac when the list doesn't name it")
            for host in ["127.0.0.1", "localhost"] {
                check(try reached(program, "network_words; network_proxy", at: host) == "the engine"
                      && reached(program, words + "; network_words; network_proxy", at: host) == "the engine",
                      "\(name) reaches an engine at \(host) around the person's proxy, with the app watching no traffic and with a proxy it can't go on through")
            }
        }
    }

    // MARK: The proxy

    private static func networkProxy(_ base: URL) async throws {
        let server = try NetServer(size: 5_000)
        defer { server.stop() }
        let reports = NetReports()
        let network = try ChatNetwork(netSetup(reports))
        let chat = UUID()
        let environment = network.harnessEnvironment()
        let url = "http://\(netHost):\(server.port)"

        // Plain HTTP, through the proxy, by a program of the chat.
        // Each run of the checks' chat has a shell of its own, as each run of a chat in the window has.
        let begin = { (leader: ProcessEntry) in network.begin(chat: chat, leader: leader) }
        let (plainStatus, plain) = try await netChat("/usr/bin/curl -s \(url)/plain", environment: environment, started: begin)
        let first = await reports.ended { $0.host == netHost }
        check(plainStatus == 0 && plain.count == 5_000 && server.requests == 1, "curl gets the page through the chat's proxy (\(plainStatus), \(plain.count) bytes)")
        check(first.map { $0.chat == chat && $0.address == "127.0.0.1:\(server.port)" && $0.port == server.port && $0.seenBy == .proxy
                  && $0.outcome == .closed && $0.received > 5_000 && $0.sent > 20 && $0.chain == ["claude"] && $0.cause == .unknown } == true,
              "The proxy keeps where it went, the address the name had, the bytes each way and the program: \(String(describing: first))")
        check(network.name(for: "203.0.113.7") == netHost && network.name(for: "127.0.0.1") == nil,
              "The proxy remembers what the name was looked up as, for connections that go around it, but not this Mac's own address")

        // CONNECT: a tunnel, whose bytes the proxy counts without reading them.
        let (tunnelStatus, tunnel) = try await netChat("/usr/bin/curl -s -p \(url)/tunnel", environment: environment, started: begin)
        let firstID = first?.id
        let second = await reports.ended { $0.host == netHost && $0.id != firstID }
        check(tunnelStatus == 0 && tunnel.count == 5_000, "curl gets the page through a CONNECT tunnel (\(tunnelStatus), \(tunnel.count) bytes)")
        check(second.map { $0.outcome == .closed && $0.received > 5_000 && $0.received < 5_400 && $0.sent > 20 && $0.port == server.port } == true,
              "A tunnel's bytes are counted as they pass: \(String(describing: second))")

        // A command the agent runs: a shell under the harness, and a program under that.
        let nested = "/usr/bin/perl -e 'system(\"/bin/sh\", \"-c\", \"/usr/bin/curl -s \(url)/command; true\")'"
        _ = try await netChat(nested, environment: environment, started: begin)
        let after = second?.id ?? 0
        let third = await reports.ended { $0.host == netHost && $0.id > after }
        check(third.map { $0.chain.count == 3 && $0.chain[0] == "claude" && NetChain.shells.contains($0.chain[1]) && $0.chain[2] == "curl"
                  && $0.cause == .command("curl") } == true,
              "A program under a shell under the harness is a command, named by its program: \(String(describing: third?.chain)) \(String(describing: third?.cause))")

        // A program that is not the chat's is refused, and nothing is recorded.
        let before = reports.latest.count
        let (_, outside) = try await netRun("/usr/bin/curl", ["-s", "-o", "/dev/null", "-w", "%{http_code}", "-x", network.address, url + "/outside"])
        try await Task.sleep(for: .milliseconds(300))
        check(outside == "403" && reports.latest.count == before && server.requests == 3,
              "A program outside the chat is refused by its proxy, and is not counted (\(outside))")

        // Block Internet: every request that leaves the Mac is refused and counted; this Mac is still reachable.
        reports.blocked.withLock { _ = $0.insert(chat) }
        let (_, refused) = try await netChat("/usr/bin/curl -s -o /dev/null -w '%{http_code}' \(url)/blocked", environment: environment, started: begin)
        let blocked = await reports.ended { $0.outcome == .blocked }
        check(refused == "403" && blocked.map { $0.host == netHost && $0.sent == 0 && $0.received == 0 && $0.chat == chat } == true
              && server.requests == 3, "With Block Internet the request is refused, and counted as blocked (\(refused))")
        let (_, lookalike) = try await netChat("/usr/bin/curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1.shellstar.invalid:\(server.port)/",
                                                environment: environment, started: begin)
        let named = await reports.ended { $0.outcome == .blocked && $0.host == "127.0.0.1.shellstar.invalid" }
        check(lookalike == "403" && named != nil, "A name that only starts like a loopback address is not this Mac")
        let (localStatus, local) = try await netChat("/usr/bin/curl -s --noproxy '' http://127.0.0.1:\(server.port)/local", environment: environment, started: begin)
        let through = reports.latest.last
        check(local.count == 5_000 && server.requests == 4 && through?.address == "127.0.0.1:\(server.port)" && through?.outcome != .blocked,
              "This Mac stays reachable through the proxy with Block Internet on (\(localStatus), \(local.count) bytes, \(server.requests) requests, \(String(describing: through)))")
        reports.blocked.withLock { _ = $0.remove(chat) }

        // The chat ends: so does its proxy.
        network.end()
        try await Task.sleep(for: .milliseconds(400))
        let late = Wire.connect("127.0.0.1", network.port, patience: 1)
        if let late { close(late) }
        check(late == nil && network.stopped && network.connections == 0, "When the chat ends its proxy stops listening")

        // The person's own proxy: from the variables, else the system's; only plain HTTP proxies without a password.
        check(NetUpstream.from(environment: ["HTTPS_PROXY": "http://proxy.corp:3128", "NO_PROXY": "intranet, .corp.example"])
              == NetUpstream(host: "proxy.corp", port: 3128, bypass: ["intranet", ".corp.example"])
              && NetUpstream.from(environment: ["https_proxy": "proxy.corp:8080"]) == NetUpstream(host: "proxy.corp", port: 8080)
              && NetUpstream.from(environment: ["HTTPS_PROXY": "http://user:pass@proxy.corp:3128"]) == nil
              && NetUpstream.from(environment: ["ALL_PROXY": "socks5://127.0.0.1:1080"]) == nil
              && NetUpstream.from(environment: [:]) == nil,
              "The person's proxy variables are followed when they name a plain HTTP proxy without a password")
        let upstream = NetUpstream(host: "proxy.corp", port: 3128, bypass: ["intranet", ".corp.example", "*.local"])
        check(upstream.bypasses("intranet") && upstream.bypasses("git.corp.example") && upstream.bypasses("corp.example")
              && upstream.bypasses("printer.local") && upstream.bypasses("127.0.0.1") && !upstream.bypasses("example.com")
              && !upstream.bypasses("notintranet"), "What the person's list leaves out, and this Mac, are reached directly")
    }

    // MARK: Around the proxy

    private static func networkSocketWatch(_ base: URL) async throws {
        let site = try NetServer(size: 3_000, delay: 1.6), engine = try NetServer(size: 40_000, delay: 1.6)
        defer { site.stop(); engine.stop() }
        for scanOnly in [false, true] {
            let reports = NetReports()
            let network = try ChatNetwork(netSetup(reports, engine: NetEngine(host: "127.0.0.1", port: engine.port, name: "Test")))
            let sockets = NetworkSockets(scanOnly: scanOnly, report: { reports.add($0) })
            let chat = UUID()
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let start = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
            let clock = ContinuousClock(), began = clock.now
            let script = "/usr/bin/curl -s --noproxy '*' http://127.0.0.1:\(site.port)/direct >/dev/null; /usr/bin/curl -s --noproxy '*' http://127.0.0.1:\(engine.port)/v1/models >/dev/null"
            _ = try await netChat(script, environment: network.harnessEnvironment()) { leader in
                network.begin(chat: chat, leader: leader)
                sockets.watch(network)
            }
            let sitePort = site.port, enginePort = engine.port
            let direct = await reports.ended { $0.port == sitePort }, model = await reports.ended { $0.port == enginePort }
            getrusage(RUSAGE_SELF, &usage)
            let spent = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6 - start
            let seconds = BenchRunner.seconds(clock.now - began)
            let way = scanOnly ? "a look at the sockets once a second" : "NetworkStatistics"
            check(scanOnly || sockets.usesStatistics, "NetworkStatistics loads on this Mac")
            check(direct.map { $0.seenBy == .socket && $0.chat == chat && $0.address == "127.0.0.1:\(site.port)" && $0.cause == .unknown
                      && $0.chain == ["claude"] && $0.outcome == .closed } == true,
                  "A connection around the proxy is seen by \(way): \(String(describing: direct))")
            check(model.map { $0.seenBy == .socket && $0.cause == .model && (scanOnly || $0.received > 40_000) } == true,
                  "One to the engine is the local model's, with its bytes where NetworkStatistics counts them: \(String(describing: model))")
            check(!reports.latest.contains { $0.port == network.port }, "The chat's connections to its own proxy are the proxy's to tell of")
            // A daemon of the chat's, whose parent is gone and which has a session of its own: macOS's own curl, whose environment
            // nobody can read, on its way around the proxy. Its parents stay for half a second: one that is quicker than a busy Mac
            // is for the net, and not known as this chat's (`ProcessKin`).
            ProcessKin.shared.start()
            defer { ProcessKin.shared.stop() }
            let daemon = "/usr/bin/perl -MPOSIX -e 'sub gone { select(undef, undef, undef, 0.5); exit } gone() if fork; setsid(); gone() if fork; exec \"/usr/bin/curl\", \"-s\", \"--noproxy\", \"*\", \"-o\", \"/dev/null\", $ENV{TO}'; sleep 4"
            _ = try await netChat(daemon, environment: network.harnessEnvironment().merging(["TO": "http://127.0.0.1:\(site.port)/daemon"]) { $1 }) { leader in
                network.begin(chat: chat, leader: leader)
                ProcessKin.shared.follow(leader, chat: chat, folder: "/")
                sockets.watch(network)
            }
            let left = reports.latest.filter { $0.port == sitePort }
            check(left.count == 2 && left.allSatisfy { $0.chat == chat && $0.seenBy == .socket }, "What a chat's daemon reaches around the proxy is counted as the chat's, by \(way): \(left.count)")
            print(String(format: "  Watching with %@ took %.0f ms of processor time in %.1f s, the checks' own work included.", way, spent * 1000, seconds))
            // A chat that runs and sends nothing: what watching it costs, a second.
            func processor() -> Double {
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
            }
            let quiet = try Process.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["9"])
            if let leader = ProcessTree.entry(quiet.processIdentifier) { network.begin(chat: chat, leader: leader) }
            try await Task.sleep(for: .milliseconds(300))
            // The time is the whole program's, with whatever else of the checks is still at work in it. The least of a few
            // stretches is nearest to what the watching takes.
            var second = Double.infinity
            for _ in 0 ..< 3 where second >= 0.02 {
                let idle = processor()
                try await Task.sleep(for: .seconds(2))
                second = min(second, (processor() - idle) / 2)
            }
            quiet.terminate()
            print(String(format: "  Watching a quiet chat with %@ takes %.1f ms of processor time a second.", way, second * 1000))
            check(second < 0.02, "Watching a quiet chat costs less than 2% of one processor")
            network.end()
            sockets.forget(network)
            sockets.settle()
            check(sockets.watching == 0 && !sockets.usesStatistics, "Once its last chat ends the observer stops")
        }
    }

    // MARK: The hub and the history, as the app runs them

    private static func networkHubWatch(_ base: URL) async throws {
        let server = try NetServer(size: 2_000)
        defer { server.stop() }
        let hub = NetworkHub()
        hub.policy = NetworkPolicy(watch: true, keepHistory: true)
        let file = base.appendingPathComponent("watch/network.sqlite")
        let watch = NetworkWatch(hub: hub, historyFile: file, wires: false)
        defer { watch.stop() }
        check(hub.history != nil && NetworkWiring.active == nil, "The watch opens the history, and in the checks gives no chat a proxy by itself")
        hub.labeller = { flow in
            var flow = flow
            if flow.host == netHost && flow.cause == .unknown { flow.cause = .tool("WebFetch"); flow.detail = "https://\(netHost)/private/path" }
            return flow
        }
        var setup = watch.setup
        setup.upstream = { nil }
        guard let network = NetworkWiring.make(setup, tool: "claude", folder: "/tmp/project", model: "m", engine: nil) else {
            return check(false, "The wiring starts a proxy")
        }
        // The checks' name for their server.
        let named = try ChatNetwork(ChatNetwork.Setup(tool: "claude", folder: "/tmp/project", model: "m", engine: nil, upstream: nil,
                                                      resolve: { $0 == netHost ? ["127.0.0.1"] : [] }, report: network.setup.report,
                                                      blocked: network.setup.blocked, began: network.setup.began, ended: network.setup.ended))
        network.end()
        let chat = UUID()
        _ = try await netChat("/usr/bin/curl -s http://\(netHost):\(server.port)/hub", environment: named.harnessEnvironment()) {
            named.begin(chat: chat, leader: $0)
        }
        let clock = ContinuousClock(), limit = clock.now + .seconds(4)
        while clock.now < limit, hub.flows[chat]?.first?.ended == nil { try await Task.sleep(for: .milliseconds(50)) }
        let shown = hub.flows[chat]?.first
        check(shown.map { $0.host == netHost && $0.cause == .tool("WebFetch") && $0.detail != nil && $0.ended != nil } == true,
              "The hub shows the chat's connection, named by the labeller: \(String(describing: shown))")
        if let shown { hub.relabel(chat, shown.id, cause: .harness("update")) }
        check(hub.flows[chat]?.first?.cause == .harness("update"), "A cause can be named again later")
        named.end()
        try await Task.sleep(for: .milliseconds(900))
        guard let history = hub.history else { return check(false, "The history is open") }
        history.settle()
        let kept = history.flows(chat: chat).flows
        check(history.chats(from: .distantPast, to: .distantFuture).first.map { $0.id == chat && $0.harness == "claude" && $0.ended != nil } == true
              && kept.count == 1 && kept.first?.cause == .harness("update") && kept.first?.detail == nil,
              "The history has the chat and its connection with the cause named last, and none of its detail")
        hub.policy.keepHistory = false
        try await Task.sleep(for: .milliseconds(100))
        check(hub.history == nil, "Keep Network History off closes the history")
        // The connections of a chat that runs are shown all the same: only the file is not written.
        let later = UUID()
        hub.watched(NetFlow(id: 7, chat: later, started: Date(), ended: nil, host: "github.com", address: "github.com:443", port: 443,
                            seenBy: .proxy, chain: ["claude"], cause: .unknown, sent: 3, received: 30, outcome: .open, detail: nil))
        check(hub.flows[later]?.map(\.host) == ["github.com"] && hub.latest(later).count == 1,
              "With Keep Network History off, the chat's connections still show while it runs")
        hub.relabel(later, 7, cause: .harness("update"), detail: "a tool call")
        check(hub.flows[later]?.first?.cause == .harness("update") && hub.flows[later]?.first?.detail == "a tool call",
              "And their causes can still be named later")
    }

    /// The Network History window's lines: one per chat while its connections are kept, the day's sums after, and
    /// nothing counted twice.
    private static func networkHistoryLines(_ base: URL) async throws {
        let file = base.appendingPathComponent("lines/Shellstar/network.sqlite")
        guard let history = NetworkHistory(file: file) else { return check(false, "The history for the window's lines opens") }
        let now = Date(), old = now.addingTimeInterval(-40 * 86_400), recent = now.addingTimeInterval(-2 * 86_400)
        let first = UUID(), second = UUID(), gone = UUID()
        func chat(_ id: UUID, _ harness: String, _ project: String, _ started: Date) -> NetworkHistory.Chat {
            NetworkHistory.Chat(id: id, project: project, harness: harness, model: "m", engine: "oMLX", started: started, blocked: false)
        }
        func flow(_ chat: UUID, _ id: Int64, _ host: String, _ cause: NetCause, _ started: Date, sent: Int64) -> NetFlow {
            NetFlow(id: id, chat: chat, started: started, ended: started, host: host, address: host + ":443", port: 443, seenBy: .proxy,
                    chain: ["codex"], cause: cause, sent: sent, received: sent * 10, outcome: .closed, detail: nil)
        }
        history.began(chat(gone, "codex", "/p/one", old))
        history.keep(flow(gone, 1, "github.com", .harness("update"), old, sent: 3))
        history.ended(gone, at: old)
        history.began(chat(first, "codex", "/p/one", recent))
        history.keep(flow(first, 1, "github.com", .harness("update"), recent, sent: 5))
        history.keep(flow(first, 2, "github.com", .harness("update"), recent, sent: 7))
        history.keep(flow(first, 3, "registry.npmjs.org", .command("npm install"), recent, sent: 11))
        history.ended(first, at: recent)
        history.began(chat(second, "claude", "/p/two", now))
        history.keep(flow(second, 1, "api.anthropic.com", .harness("telemetry"), now, sent: 13))
        history.settle()

        let year = history.lines(NetworkHistoryQuery(since: now.addingTimeInterval(-365 * 86_400)), now: now)
        let github = year.filter { $0.host == "github.com" }
        check(github.count == 2 && github.contains { $0.chat == nil && $0.flows == 1 && $0.sent == 3 }
              && github.contains { $0.chat == first && $0.flows == 2 && $0.sent == 12 && $0.received == 120 },
              "A day whose connections are kept gives a line per chat, an older day its sums, and an ended chat is not counted twice")
        check(year.count == 4 && year.contains { $0.chat == second && $0.harness == "claude" && $0.project == "/p/two" && $0.cause == .harness("telemetry") },
              "A running chat's connections are in the lines, with its harness and project")
        let week = history.lines(NetworkHistoryQuery(since: now.addingTimeInterval(-7 * 86_400), harness: "codex"), now: now)
        check(week.count == 2 && week.allSatisfy { $0.chat == first }, "A week of one harness leaves out older days and the other harness")
        let one = history.lines(NetworkHistoryQuery(since: now.addingTimeInterval(-365 * 86_400), chat: second), now: now)
        check(one.count == 1 && one.first?.host == "api.anthropic.com", "One chat's lines are that chat's alone")
        try networkHistoryWent(base)
        try networkHistoryCleared(base)
        try await networkHistoryOff(base)
        let choices = try await history.choices()
        check(choices.harnesses == ["claude", "codex"] && choices.projects == ["/p/one", "/p/two"], "The pickers offer the harnesses and projects the history has")

        let hub = NetworkHub()
        let reading = HubNetworkHistory(hub: hub)
        check(try await reading.entries(NetworkHistoryQuery(since: .distantPast)).isEmpty, "With Keep Network History off, the window has nothing to show")
        hub.history = history
        check(try await reading.entries(NetworkHistoryQuery(since: now.addingTimeInterval(-365 * 86_400))).count == 4,
              "With it on, the window reads the history on disk")
    }

    /// The window is for what went online: a site that was stopped, or that nobody answered at, isn't among its sites, while the chat runs, after it, and past its cap.
    private static func networkHistoryWent(_ base: URL) throws {
        guard let history = NetworkHistory(file: base.appendingPathComponent("went/network.sqlite"), perChat: 4) else { return check(false, "The history opens") }
        let now = Date(), id = UUID()
        func keep(_ n: Int64, _ host: String, _ outcome: NetOutcome, sent: Int64 = 0) {
            history.keep(NetFlow(id: n, chat: id, started: now, ended: now, host: host, address: host + ":443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .unknown, sent: sent, received: 0, outcome: outcome))
        }
        history.began(NetworkHistory.Chat(id: id, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: true))
        keep(1, "stopped.example", .blocked)
        keep(2, "nobody.example", .refused)
        keep(3, "broke.example", .failed("reset"), sent: 9)
        keep(4, "went.example", .closed, sent: 5)
        keep(5, "stopped.example", .blocked)
        keep(6, "went.example", .closed, sent: 5)
        history.settle()
        func sites() -> [String] { history.lines(NetworkHistoryQuery(since: now.addingTimeInterval(-3_600)), now: now).map { "\($0.host) \($0.flows)" }.sorted() }
        func days() -> [String] { history.totals(from: now.addingTimeInterval(-3_600), to: now.addingTimeInterval(60)).map { "\($0.host) \($0.flows)" }.sorted() }
        let right = ["broke.example 1", "went.example 2"], during = sites(), open = days()
        history.ended(id, at: now)
        history.settle()
        check(during == right && open == ["broke.example 1", "went.example 1"] && sites() == right && days() == right, "What was stopped didn't go online: \(during), \(open), \(sites()), \(days())")
        check(history.flows(chat: id).flows.count == 4 && history.everBlocked(), "It is still known that it was stopped")
    }

    /// Cleared while a chat runs: what it reaches after that is in the window, and goes after 30 days like any other.
    private static func networkHistoryCleared(_ base: URL) throws {
        let file = base.appendingPathComponent("cleared/network.sqlite"), now = Date(), id = UUID()
        guard let history = NetworkHistory(file: file) else { return check(false, "The history opens") }
        func keep(_ n: Int64, _ host: String) {
            history.keep(NetFlow(id: n, chat: id, started: now, ended: now, host: host, address: host + ":443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .unknown, sent: 1, received: 1, outcome: .closed))
        }
        func sites() -> [String] { history.lines(NetworkHistoryQuery(since: now.addingTimeInterval(-3_600)), now: now).map(\.host).sorted() }
        history.began(NetworkHistory.Chat(id: id, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: false))
        keep(1, "before.example")
        history.settle()
        history.clear()
        let empty = sites()
        keep(2, "after.example")
        history.settle()
        let during = sites()
        history.ended(id, at: now)
        history.settle()
        check(empty.isEmpty && during == ["after.example"] && sites() == ["after.example"], "Cleared, a chat that runs goes on being kept: \(empty), \(during), \(sites())")
        // As an earlier version left them: connections of a chat with no record, which no window shows and nothing took away.
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/sqlite3"), arguments: [file.path, "INSERT INTO flows SELECT 'gone', id, started, ended, host, address, port, seen, chain, cause, sent, received, outcome FROM flows"]).waitUntilExit()
        func stored() -> String {
            let ask = Process(), out = Pipe()
            (ask.executableURL, ask.arguments, ask.standardOutput) = (URL(fileURLWithPath: "/usr/bin/sqlite3"), [file.path, "SELECT group_concat(chat = 'gone') FROM flows"], out)
            guard (try? ask.run()) != nil else { return "" }
            ask.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let had = stored()
        history.tidy(now: now)
        history.settle()
        check(had == "0,1" && stored() == "0", "and what one before 1.0.4 left without a record goes: \(had), \(stored())")
    }

    /// With Keep Network History off, what was kept before still goes after 30 days, and no file is made where there is none.
    private static func networkHistoryOff(_ base: URL) async throws {
        let file = base.appendingPathComponent("off/network.sqlite"), none = base.appendingPathComponent("none/network.sqlite"), old = Date(timeIntervalSinceNow: -40 * 86_400), id = UUID()
        do {
            guard let history = NetworkHistory(file: file) else { return check(false, "The history opens") }
            history.began(NetworkHistory.Chat(id: id, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: old, blocked: false))
            history.keep(NetFlow(id: 1, chat: id, started: old, ended: old, host: "old.example", address: "old.example:443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .unknown, sent: 1, received: 1, outcome: .closed))
            history.ended(id, at: old)
            history.settle()
        }
        let hub = NetworkHub(), had = NetworkHistory(file: file)?.flows(chat: id).flows.count
        hub.policy = NetworkPolicy(watch: true, keepHistory: false)
        for each in [file, none] {
            let watch = NetworkWatch(hub: hub, historyFile: each, wires: false, scanOnly: true)
            defer { watch.stop() }
            check(hub.history == nil, "Off, nothing is kept")
        }
        let gone = await networkWaitUntil(.seconds(10)) { NetworkHistory(file: file)?.flows(chat: id).flows.isEmpty == true }
        check(had == 1 && gone && !fm.fileExists(atPath: none.path), "What was kept before goes when its time is up: \(had ?? -1)")
    }

    private static func networkHistory(_ base: URL) throws {
        let folder = base.appendingPathComponent("history/Shellstar"), file = folder.appendingPathComponent("network.sqlite")
        guard let history = NetworkHistory(file: file, perChat: 20, most: 200 << 10) else { return check(false, "The history opens") }
        let mode = { (path: String) in ((try? fm.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber)?.intValue ?? 0 }
        check(mode(folder.path) == 0o700 && mode(file.path) == 0o600, "The history's folder and file are the person's alone")
        let now = Date(), chat = UUID(), other = UUID()
        history.began(NetworkHistory.Chat(id: chat, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: false))
        history.began(NetworkHistory.Chat(id: other, project: "/p/two", harness: "codex", model: "m", engine: "Ollama", started: now, blocked: true))
        func flow(_ chat: UUID, _ id: Int64, _ host: String?, _ cause: NetCause, sent: Int64, received: Int64, ended: Bool = true) -> NetFlow {
            NetFlow(id: id, chat: chat, started: now, ended: ended ? now : nil, host: host, address: (host ?? "203.0.113.9") + ":443", port: 443,
                    seenBy: host == nil ? .socket : .proxy, chain: ["claude", "zsh", "curl"], cause: cause, sent: sent, received: received,
                    outcome: ended ? .closed : .open, detail: "curl https://secret.example/path?token=1")
        }
        history.keep(flow(chat, 1, "api.anthropic.com", .harness("telemetry"), sent: 100, received: 10))
        history.keep(flow(chat, 2, "registry.npmjs.org", .command("npm install"), sent: 5, received: 900, ended: false))
        history.keep(flow(chat, 2, "registry.npmjs.org", .command("npm install"), sent: 7, received: 1_000))
        history.keep(flow(chat, 3, "127.0.0.1", .model, sent: 2_000, received: 4_000))
        history.keep(flow(chat, 4, nil, .unknown, sent: 1, received: 2))
        history.keep(flow(other, 1, "github.com", .harness("plugins"), sent: 3, received: 30_000))
        history.settle()
        let (kept, _) = history.flows(chat: chat)
        check(kept.count == 4 && kept.first(where: { $0.id == 2 }).map { $0.sent == 7 && $0.received == 1_000 && $0.outcome == .closed } == true
              && kept.allSatisfy { $0.detail == nil && $0.chain == ["claude", "zsh", "curl"] }
              && kept.first(where: { $0.id == 4 }).map { $0.host == nil && $0.seenBy == .socket && $0.address == "203.0.113.9:443" } == true,
              "The history keeps each connection once, with its latest news, its programs and its cause, and never its detail")
        let bytes = try Data(contentsOf: file)
        check(bytes.range(of: Data("secret.example".utf8)) == nil && bytes.range(of: Data("token=1".utf8)) == nil, "No URL or command is written to the file")
        let totals = history.totals(chat: chat)
        check(totals.first.map { $0.cause == .model && $0.flows == 1 && $0.sent == 2_000 } == true && totals.count == 4,
              "A chat's connections add up by cause and host")

        // While a model answers, its connection carries more every second: that alone isn't written each time.
        let slow = folder.appendingPathComponent("slow.sqlite")
        guard let often = NetworkHistory(file: slow, soon: 0.05, later: 1.5) else { return check(false, "The history opens") }
        often.began(NetworkHistory.Chat(id: chat, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: false))
        often.keep(flow(chat, 1, "127.0.0.1", .model, sent: 1, received: 1, ended: false))
        while often.writes == 0, Date().timeIntervalSince(now) < 10 { Thread.sleep(forTimeInterval: 0.02) }
        let first = often.writes, began = Date()
        for more in 1 ... 20 {
            often.keep(flow(chat, 1, "127.0.0.1", .model, sent: 1, received: Int64(more) * 100, ended: false))
            Thread.sleep(forTimeInterval: 0.03)
        }
        let during = often.writes, most = 1 + Int(Date().timeIntervalSince(began) / 1.5), limit = Date().addingTimeInterval(10)
        often.keep(flow(chat, 2, "github.com", .unknown, sent: 1, received: 1, ended: false))
        while often.writes == during, Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        let soon = often.writes
        often.keep(flow(chat, 1, "127.0.0.1", .model, sent: 1, received: 5_000, ended: false))
        while often.writes == soon, Date() < limit { Thread.sleep(forTimeInterval: 0.02) }
        check(first == 1 && during <= most && soon == during + 1 && often.writes == soon + 1 && often.flows(chat: chat).flows.first { $0.id == 1 }?.received == 5_000,
              "A new connection is written at once, and what one has carried since only now and then: \(first), \(during), \(soon), \(often.writes) writes")

        // Ended: the day totals.
        history.ended(chat, at: now)
        history.ended(other, at: now)
        history.settle()
        let day = history.totals(from: now.addingTimeInterval(-3_600), to: now)
        let codex = history.totals(from: now.addingTimeInterval(-3_600), to: now, harness: "codex")
        let project = history.totals(from: now.addingTimeInterval(-3_600), to: now, project: "/p/one")
        check(day.count == 5 && codex.count == 1 && codex.first.map { $0.host == "github.com" && $0.cause == .harness("plugins") && $0.received == 30_000 } == true
              && project.count == 4 && project.contains { $0.host == "203.0.113.9" },
              "Over days, per harness or per project, the totals come by cause and host: \(day.count) \(codex.count) \(project.count)")
        let listed = history.chats(from: now.addingTimeInterval(-60), to: now.addingTimeInterval(60))
        check(listed.count == 2 && history.chats(from: now.addingTimeInterval(-60), to: now.addingTimeInterval(60), harness: "codex").first?.blocked == true
              && listed.allSatisfy { $0.ended != nil }, "The chats of a range are listed, with what they ran on and whether they were blocked")

        // Past the cap: a count per host, "and N more".
        let busy = UUID()
        history.began(NetworkHistory.Chat(id: busy, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: false))
        for id in 1 ... 25 { history.keep(flow(busy, Int64(id), id > 20 ? "late.example" : "early.example", .unknown, sent: 1, received: 1)) }
        history.settle()
        let (capped, more) = history.flows(chat: busy)
        check(capped.count == 20 && more == [NetworkHistory.Total(cause: .unknown, host: "late.example", flows: 5, sent: 5, received: 5)],
              "Past a chat's cap only a count and the bytes per host are kept: \(capped.count) \(more)")
        history.ended(busy, at: now)
        history.settle()

        // A chat a crash left open is ended at its last connection.
        let crashed = UUID()
        history.began(NetworkHistory.Chat(id: crashed, project: "/p/three", harness: "pi", model: "m", engine: "oMLX", started: now, blocked: false))
        history.keep(flow(crashed, 1, "pi.dev", .harness("update"), sent: 1, received: 1, ended: false))
        history.settle()
        history.tidy(running: [], now: now)
        history.settle()
        check(history.chats(from: now.addingTimeInterval(-60), to: now.addingTimeInterval(60), harness: "pi").first?.ended != nil
              && history.flows(chat: crashed).flows.first?.outcome == .closed, "A chat that never ended is ended, and its open connections closed")

        // Time: raw connections go after 30 days, day totals after 12 months.
        history.tidy(running: [], now: now.addingTimeInterval(31 * 86_400))
        history.settle()
        check(history.flows(chat: chat).flows.isEmpty && history.totals(chat: chat).isEmpty
              && history.totals(from: now.addingTimeInterval(-3_600), to: now).count >= 5,
              "After 30 days a chat's connections go, and its day totals stay")
        history.tidy(running: [], now: now.addingTimeInterval(400 * 86_400))
        history.settle()
        check(history.totals(from: now.addingTimeInterval(-3_600), to: now).isEmpty && history.chats(from: .distantPast, to: .distantFuture).isEmpty,
              "After 12 months the day totals go too, and the chats with them")

        // Size: past it, the oldest chats' connections go first.
        let old = UUID(), young = UUID()
        history.began(NetworkHistory.Chat(id: old, project: "/p", harness: "claude", model: "m", engine: "oMLX", started: now.addingTimeInterval(-7_200), blocked: false))
        history.began(NetworkHistory.Chat(id: young, project: "/p", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: false))
        // A name this long fills the file quickly: each connection takes two of its pages. One host a chat keeps the
        // day totals small.
        let wide = String(repeating: "h", count: 2_000)
        for id in 1 ... 20 {
            history.keep(flow(old, Int64(id), "old.\(wide).example", .unknown, sent: 1, received: 1))
            history.keep(flow(young, Int64(id), "\(id).young.example", .unknown, sent: 1, received: 1))
        }
        history.ended(old, at: now.addingTimeInterval(-3_600))
        history.ended(young, at: now)
        history.settle()
        let full = history.size
        let bulk = UUID()
        history.began(NetworkHistory.Chat(id: bulk, project: "/p", harness: "claude", model: "m", engine: "oMLX", started: now.addingTimeInterval(60),
                                          blocked: false))
        for id in 1 ... 20 { history.keep(flow(bulk, Int64(id), "new.\(wide).example", .unknown, sent: 1, received: 1)) }
        history.ended(bulk, at: now)
        history.tidy(running: [], now: now)
        history.settle()
        check(full < 200 << 10 && history.size <= 200 << 10 && history.flows(chat: old).flows.isEmpty
              && history.flows(chat: young).flows.count == 20 && history.flows(chat: bulk).flows.count == 20
              && history.chats(from: .distantPast, to: .distantFuture).count == 3,
              "Past its size the history lets the oldest chats' connections go first: \(full) → \(history.size) bytes")

        history.clear()
        check(history.chats(from: .distantPast, to: .distantFuture).isEmpty && history.totals(from: .distantPast, to: .distantFuture).isEmpty,
              "Clear Network History empties it")
        check(NetworkHistory.standardFile.path.hasPrefix(fm.temporaryDirectory.path), "The checks never use the person's own history file")
        // A connection the watch sees while a tool call reads its host is the tool's, in the history too.
        let hub = NetworkHub(), told = UUID()
        hub.history = history
        history.began(NetworkHistory.Chat(id: told, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: now, blocked: false))
        hub.toolCalls[told] = [ToolCall(name: "WebFetch", id: "t1", host: "example.com", command: nil, from: now.addingTimeInterval(-5), to: nil)]
        hub.watched(NetFlow(id: 1, chat: told, started: now, ended: now, host: "example.com", address: "93.184.215.14:443", port: 443,
                            seenBy: .proxy, chain: ["claude"], cause: .unknown, sent: 1, received: 6, outcome: .closed, detail: nil))
        history.settle()
        check(hub.latest(told).first?.cause == .tool("WebFetch") && history.flows(chat: told).flows.first?.cause == .tool("WebFetch"),
              "A connection made while a tool call read its host is the tool's, in the window and in the history")
    }

    private static func networkPolicy(_ base: URL) {
        let store = Store(base.appendingPathComponent("policy"))
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        check(picker.network.policy == NetworkPolicy(), "At first the app watches and keeps history, and new chats start as they always did")
        picker.setNetworkPolicy(NetworkPolicy(watch: true, keepHistory: false, quietNewChats: true, blockNewChats: true))
        let saved = NetworkPolicy.load(from: store)
        let mode = ((try? fm.attributesOfItem(atPath: store.file(NetworkPolicy.file).path)[.posixPermissions]) as? NSNumber)?.intValue
        check(saved == NetworkPolicy(watch: true, keepHistory: false, quietNewChats: true, blockNewChats: true) && mode == 0o600,
              "The Network section's switches in Settings › Chats are saved, readable by this user only")
        check(TerminalApp.snapshot(Catalog(state: .offline), store).filter { $0.hasPrefix("net\t") } == ["net\tblock", "net\tquiet"]
              && TerminalApp.snapshot(Catalog(state: .offline), Store(base.appendingPathComponent("no-policy"))).allSatisfy { !$0.hasPrefix("net\t") },
              "The Terminal menu, whose chats can have neither, is told of both")
        func at(_ address: String) -> String? { NetEngine.own(OllamaEngine(base: URL(string: "http://\(address):11434")!, helper: "/nowhere", folder: base)) }
        check(TerminalApp.snapshot(Catalog(state: .offline), store, here: "192.168.7.7").contains("net\there\t192.168.7.7")
              && ["127.0.0.1", "localhost", "[::1]", "0.0.0.0", "192.0.2.1", "studio.local"].allSatisfy { at($0) == nil }
              && NetSockets.ownAddresses().filter { !$0.contains(":") && !$0.hasPrefix("127.") }.allSatisfy { at($0) == $0 },
              "and of an engine at one of the Mac's own addresses, which a proxy is to be gone around for")
        let again = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        check(again.network.policy == saved, "And read back as the app starts")
        again.resetSettings()
        check(again.network.policy == NetworkPolicy() && NetworkPolicy.load(from: store) == NetworkPolicy(), "Reset to Defaults puts them back")
        check(SettingsCatalog.rows(in: .chats).filter { $0.section == "Network" }.map(\.title)
              == ["Watch Network Traffic", "Keep Network History", "Skip Statistics and Updates", "Block Internet in New Chats"],
              "Settings › Chats has the Network section's four rows, Clear… beside Keep Network History")
    }
}
