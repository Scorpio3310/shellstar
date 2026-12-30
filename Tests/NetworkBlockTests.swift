import Foundation
import Synchronization

// Block Internet and Quiet, and the tool calls the hooks tell of, which say what a chat's connections were for. No
// harness runs: the sandbox is tried with curl and nc on servers of the checks' own, on this Mac, and on an address set
// aside for examples, which no one answers and the sandbox refuses before anything leaves.
extension Tests {
    static func networkBlock(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("block")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try await blockProfile(root)
        try await blockServices(root)
        try await blockPorts(root)
        await blockSelfTest()
        try quietSwitches(root)
        toolReports()
        toolLabels()
        try await networkRestart(root)
        try await networkChatMode(root)
    }

    // MARK: The sandbox

    static func blockProfile(_ root: URL) async throws {
        let profile = try NetworkBlock.profile(sockets: ["/tmp/shellstar-hooks.sock", "/Users/a b/Library/browser.sock"])
        check(profile.contains("(deny network*)") && profile.contains(#"(allow network-outbound (remote ip "localhost:*"))"#)
              && profile.contains("(deny lsopen)") && profile.contains("(deny appleevent-send)")
              && profile.contains(#"(path-literal "/tmp/shellstar-hooks.sock")"#) && profile.contains(#"(path-literal "/private/tmp/shellstar-hooks.sock")"#)
              && profile.contains(#"(path-literal "/Users/a b/Library/browser.sock")"#) && !profile.contains("/private/Users"),
              "Block Internet's profile refuses the network but this Mac and the app's sockets, by the path given and the one the disk resolves")
        check((try? NetworkBlock.profile(sockets: [#"/tmp/a"b.sock"#])) == nil && (try? NetworkBlock.profile(sockets: ["relative.sock"])) == nil,
              "A socket whose path can't be written in a profile is not passed over: there is no profile, and no chat starts")

        // The profile itself, around curl, as the launcher puts it around the harness.
        let server = try StubServer()
        defer { server.stop() }
        server.answers.withLock { $0["GET /v1/models"] = (200, #"{"data":[]}"#) }
        let fenced = try NetworkBlock.profile(sockets: [])
        func curl(_ url: String) async -> (status: Int32, seconds: Double) {
            let clock = ContinuousClock(), began = clock.now
            let result = await BenchProcess.run([NetworkBlock.sandbox, "-p", fenced, "/usr/bin/curl", "-sS", "-m", "20", "-o", "/dev/null", url],
                                                environment: ["PATH": "/usr/bin:/bin", "HOME": root.path], directory: root.path, patience: .seconds(30))
            let spent = clock.now - began
            return (result?.ending.status ?? -1, Double(spent.components.seconds) + Double(spent.components.attoseconds) / 1e18)
        }
        let local = await curl("http://127.0.0.1:\(server.port)/v1/models"), named = await curl("http://localhost:\(server.port)/v1/models")
        check(local.status == 0 && named.status == 0 && server.asked.withLock { $0.filter { $0 == "GET /v1/models" }.count } == 2,
              "Inside it the local model is reached, by its address and as localhost")
        let outside = await curl("https://\(NetworkBlock.nowhere.host)/")
        check(outside.status == 7 && outside.seconds < 5,
              "An address off this Mac is refused at once, by the sandbox, rather than left to time out")
        // The password of a service that would run its commands outside is closed, and what lies beside it is not.
        let state = root.appendingPathComponent(".local/state/opencode")
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        for name in ["service.json", "service-next.json", "model.json"] { try Data("words".utf8).write(to: state.appendingPathComponent(name)) }
        func inside(_ words: String...) async -> Int32 {
            await BenchProcess.run([NetworkBlock.sandbox, "-p", fenced] + words, environment: ["PATH": "/usr/bin:/bin"], directory: root.path,
                                   patience: .seconds(30))?.ending.status ?? -1
        }
        let first = await inside("/bin/cat", state.appendingPathComponent("service.json").path), next = await inside("/bin/cat", state.appendingPathComponent("service-next.json").path)
        let put = await inside("/bin/cp", "/etc/shells", state.appendingPathComponent("service.json").path), beside = await inside("/bin/cat", state.appendingPathComponent("model.json").path)
        check(first == 1 && next == 1 && put == 1 && beside == 0,
              "The file with the password of OpenCode's shared service can be neither read nor written there, and the others can: \(first) \(next) \(put) \(beside)")
        let lookup = await curl("https://example.invalid/")
        check(lookup.status == 6 && lookup.seconds < 5, "No name is looked up: DNS is outside too")
    }

    /// A self-test whose rows all got an answer: on a Mac that is busy with other builds and checks one can be late, which
    /// it says, and which is no answer. Three tries.
    static func answered(_ test: () async -> BenchSandbox.SelfTest) async -> BenchSandbox.SelfTest {
        var found = await test()
        for _ in 0 ..< 2 where found.checks.contains(where: { $0.actual == nil }) { found = await test() }
        return found
    }
    /// What the self-tests find open without the lines for macOS's own services: all of it, but SMB only on a Mac that has
    /// its device. macOS makes that once a shared folder was connected to, which on a new Mac or in a virtual machine
    /// may never have been.
    static var openHelpers: [String] {
        BenchSandbox.Helpers.checks([:]).map(\.name)
            .filter { $0 != "connect to an SMB folder" || FileManager.default.fileExists(atPath: "/dev/nsmb0") }.map { "could " + $0 }
    }
    /// A launch of a blocked chat, as the app makes it.
    enum ChatLaunchPorts {
        @MainActor static func launch(_ root: URL, tool: String) throws -> (values: [String: String], profile: String) {
            var setup = ChatSetup()
            setup.script = { "/usr/bin/true" }
            setup.shell = ChatShell(path: "/bin/sh", flags: [])
            setup.release = "1.0.0"
            setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb", "TMPDIR": root.path + "/"]
            setup.browser = { nil }
            setup.hooks = { nil }
            setup.network = { nil }
            let launch = try ChatLaunch.make(mode: .new, path: root.path, model: "m", tool: tool, switches: NetSwitches(blocked: true), fence: .off, setup: setup)
            let values = Dictionary(launch.environment.compactMap { line in line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) } }) { $1 }
            return (values, values[NetworkBlock.profileVariable] ?? "")
        }
    }
    /// Tries every port of a chat's list in its sandbox: by TCP and UDP, over IPv4 and IPv6. The ones that it reaches.
    static func reached(_ ports: [Int], in profile: String) async -> [String] {
        let program = #"""
            use Socket qw(:all); use Errno qw(EPERM);
            for my $p (@ARGV) { for my $six (0, 1) { for my $kind (SOCK_STREAM, SOCK_DGRAM) {
                socket(my $s, $six ? AF_INET6 : AF_INET, $kind, 0) or next;
                my $to = $six ? pack_sockaddr_in6($p, inet_pton(AF_INET6, "::1")) : pack_sockaddr_in($p, inet_aton("127.0.0.1"));
                my $shut = !connect($s, $to) && $! == EPERM;
                print "$p " . ($six ? "IPv6" : "IPv4") . ($kind == SOCK_STREAM ? " TCP" : " UDP") . "\n" unless $shut;
            } } }
            print "done\n";
            """#
        let said = await BenchProcess.run([NetworkBlock.sandbox, "-p", profile, "/usr/bin/perl", "-e", program] + ports.map(String.init), environment: ["PATH": "/usr/bin:/bin"])
        let lines = (said?.output ?? "").split(separator: "\n").map(String.init)
        return lines.last == "done" ? Array(lines.dropLast()) : ["no answer"]
    }
    /// The ports that are shut are shut, for the chat's harness and for its project's check, which runs without a word for the log.
    /// Among them are the name servers on this Mac, which would ask the internet.
    private static func blockPorts(_ root: URL) async throws {
        let ports = LocalServices.shut(tool: "claude", home: root.path, closed: true), all = ports.keys.sorted()
        check(ports[53] == .names && ports[5353] == .names && ports[22] == .ssh && LocalServices.shut(tool: "claude", home: root.path)[53] == nil, "With the internet closed the name servers on this Mac are shut too, and only then")
        let chat = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], home: root.path, temporary: root.path, tag: UUID().uuidString)[NetworkBlock.profileVariable] ?? ""
        let program = try NetworkBlock.program(in: root.path, home: root.path, temporary: root.path).command.last ?? ""
        let sites = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(rules: NetRules(sites: ["video.example"])), sockets: [], home: root.path, temporary: root.path)[NetworkBlock.profileVariable] ?? ""
        for (what, profile) in [("a blocked chat", chat), ("its project's check", program), ("a chat with a site blocked", sites)] {
            let open = await reached(all, in: profile)
            check(open.isEmpty, "Every one of the \(all.count) ports that \(what) has shut is shut, by TCP and UDP, over IPv4 and IPv6: \(open.prefix(8))")
        }
        let folder = LocalServices.shut(tool: "claude", home: root.path)
        for (what, tag) in [("a chat", UUID().uuidString), ("a program of the app's", nil)] as [(String, String?)] {
            let kept = try Fence.profile(FencePlan(project: root.path + "/kept", cache: root.path + "/kept-cache", tag: Fence.tag("x"), harness: "claude", shut: folder, run: tag))
            let open = await reached(folder.keys.sorted(), in: kept)
            check(open.isEmpty, "So it is for \(what) that is kept to its folder: \(open.prefix(8))")
            let both = try Fence.profile(FencePlan(project: root.path + "/kept", cache: root.path + "/kept-cache", tag: Fence.tag("x"), harness: "claude", shut: ports, run: tag, offline: true))
            let left = await reached(all, in: both)
            check(left.isEmpty, "and with Block Internet beside it: \(left.prefix(8))")
        }
        let mark = "Library/Keychains"
        check(chat.contains(mark) && program.contains(mark) && !sites.contains(mark), "Only a chat with Block Internet can't write where the keychains are: with some sites blocked its harness can renew its sign-in")
        let others = await reached([80, 443, 3000, 5173, 5432, 8000, 8080], in: chat)
        check(others.count == 28, "Every other port of this Mac is open to it: \(others.count) of 28")

        // A stand-in for a name server that hands questions on, asked in earnest.
        guard let port = LocalServices.nameServers().sorted().first(where: { port in port > 1024 && port != 5353 && NameStandIn.free(port) }) else { return check(false, "A port for the stand-in is free") }
        let server = try NameStandIn(port)
        defer { server.stop() }
        let ask = "use Socket; for my $kind (SOCK_DGRAM, SOCK_STREAM) { socket(my $s, AF_INET, $kind, 0); if (connect($s, pack_sockaddr_in(\(port), inet_aton('127.0.0.1')))) "
            + "{ syswrite $s, 'secret.example'; my $r = ''; my $w = ''; vec($w, fileno($s), 1) = 1; if (select($w, undef, undef, 3)) { sysread $s, $r, 99 } print $r } }"
        let free = try await netRun("/usr/bin/perl", ["-e", ask]).1, held = try await netRun(NetworkBlock.sandbox, ["-p", chat, "/usr/bin/perl", "-e", ask]).1
        check(free == "answeranswer" && held.isEmpty && server.asked.withLock { $0 } == 2, "No question of a blocked chat gets to a name server on this Mac: \(free), then \(held.isEmpty ? "nothing" : held)")
    }
    /// Takes a question by UDP and by TCP, and answers it.
    final class NameStandIn: Sendable {
        let asked = Mutex(0)
        private let sockets: [Int32]
        private static func bound(_ port: Int, _ kind: Int32) -> Int32? {
            let made = Darwin.socket(AF_INET, kind, 0)
            // Not for the programs of a chat that is started meanwhile.
            _ = fcntl(made, F_SETFD, FD_CLOEXEC)
            // One that was here a moment ago is no reason to wait a minute.
            var on: Int32 = 1
            if kind == SOCK_STREAM { setsockopt(made, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size)) }
            var place = sockaddr_in()
            (place.sin_len, place.sin_family, place.sin_port, place.sin_addr.s_addr) = (UInt8(MemoryLayout<sockaddr_in>.size), sa_family_t(AF_INET), in_port_t(port).bigEndian, inet_addr("127.0.0.1"))
            let took = withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            if took != 0 { close(made); return nil }
            return made
        }
        static func free(_ port: Int) -> Bool { [SOCK_STREAM, SOCK_DGRAM].allSatisfy { bound(port, $0).map { close($0) == 0 } ?? false } }
        init(_ port: Int) throws {
            guard let udp = Self.bound(port, SOCK_DGRAM), let tcp = Self.bound(port, SOCK_STREAM), listen(tcp, 4) == 0 else { throw BenchProxy.Fault("The stand-in for a name server did not start.") }
            sockets = [udp, tcp]
            Thread.detachNewThread { [weak self] in
                var bytes = [UInt8](repeating: 0, count: 99), from = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
                while true {
                    let count = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(udp, &bytes, bytes.count, 0, $0, &size) } }
                    guard count > 0 else { return }
                    self?.asked.withLock { $0 += 1 }
                    _ = withUnsafePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(udp, "answer", 6, 0, $0, size) } }
                }
            }
            Thread.detachNewThread { [weak self] in
                while true {
                    let one = accept(tcp, nil, nil)
                    guard one >= 0 else { return }
                    self?.asked.withLock { $0 += 1 }
                    _ = Wire.receive(one, patience: 2)
                    _ = Wire.send(one, Array("answer".utf8), within: 2)
                    close(one)
                }
            }
        }
        func stop() { for one in sockets { shutdown(one, SHUT_RDWR); close(one) } }
    }
    /// The person's services on this Mac that would run a command for a blocked chat, outside its sandbox.
    static func blockServices(_ root: URL) async throws {
        let home = root.appendingPathComponent("services"), server = try StubServer(), other = try StubServer()
        defer { server.stop(); other.stop() }
        for one in [server, other] { one.answers.withLock { $0["GET /v1/models"] = (200, "{}") } }
        let files = [".openclaw/openclaw.json": "{gateway: {port: \(server.port), auth: {token: 'x'}}}", ".hermes/.env": "API_SERVER_KEY=x", ".claude/ide/4711.lock": "{}",
                     "Library/Jupyter/runtime/kernel-1.json": "{}", ".claude/settings.json": "{}", "Library/LaunchAgents/mine.plist": "<plist/>", ".hermes/config.yaml": "a: 1"]
        for (path, text) in files {
            let file = home.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        /// What a program of a blocked chat of a harness gets: which files it reads, which it can write, and which ports it reaches.
        func seen(_ tool: String) async throws -> (read: Set<String>, written: Set<String>, ports: Set<Int>) {
            let made = try NetworkBlock.environment(tool: tool, switches: NetSwitches(blocked: true), sockets: [], home: home.path, temporary: home.path)
            let script = "for f in " + files.keys.sorted().joined(separator: " ") + "; do cat \"$HOME/$f\" > /dev/null 2>&1 && echo \"read $f\"; done; "
                + "for f in Library/LaunchAgents/new.plist Library/new.txt; do echo x 2> /dev/null > \"$HOME/$f\" && echo \"wrote $f\"; done; "
                + "for p in \(server.port) \(other.port); do /usr/bin/curl -s -m 5 -o /dev/null http://127.0.0.1:$p/v1/models && echo \"port $p\"; done; true"
            let result = await BenchProcess.run([NetworkBlock.sandbox, "-p", made[NetworkBlock.profileVariable] ?? "", "/bin/sh", "-c", script], environment: ["PATH": "/usr/bin:/bin", "HOME": home.path], patience: .seconds(60))
            let lines = (result?.output ?? "").split(separator: "\n").map(String.init)
            func said(_ word: String) -> Set<String> { Set(lines.filter { $0.hasPrefix(word + " ") }.map { String($0.dropFirst(word.count + 1)) }) }
            return (said("read"), said("wrote"), Set(said("port").compactMap(Int.init)))
        }
        let open: Set<String> = [".claude/settings.json", "Library/LaunchAgents/mine.plist", ".hermes/config.yaml"]
        let claude = try await seen("claude"), claw = try await seen("openclaw"), hermes = try await seen("hermes")
        check(claude.read == open && claude.ports == [other.port], "A blocked chat reads no key of a service that would run its commands, and does not reach OpenClaw's gateway: \(claude.read.sorted()), \(claude.ports)")
        check(claw.read == open.union([".openclaw/openclaw.json"]) && claw.ports == [server.port, other.port] && hermes.read == open.union([".hermes/.env"]) && hermes.ports == [other.port],
              "The harness whose own it is has it: \(claw.read.sorted()), \(claw.ports), \(hermes.read.sorted())")
        check(claude.written == ["Library/new.txt"], "Nothing is left for launchd to start at the next sign-in: \(claude.written)")
        let profile = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], home: home.path, temporary: home.path)[NetworkBlock.profileVariable] ?? ""
        check(profile.contains(#"(deny network-outbound (with no-report) (remote ip "localhost:22"))"#) && profile.contains(#"(deny network-outbound (with no-report) (remote ip "localhost:2375"))"#), "Nor is SSH to this Mac, or Docker's port")
        // Another chat's harness that listens for commands: from the pool, or as last looked. The chat's own server, and a dev
        // server that a chat's command started, are reached.
        let mine = HarnessPort.take() ?? 0, theirs = HarnessPort.take() ?? 0
        HarnessPort.others.withLock { $0 = [other.port] }
        defer { HarnessPort.others.withLock { $0 = [] } }
        let shut = LocalServices.shut(tool: "opencode", home: home.path, own: [mine]), beside = LocalServices.shut(tool: "claude", home: home.path)
        check(mine != theirs && HarnessPort.pool.contains(mine) && shut[mine] == nil && shut[theirs] == .harness && shut[other.port] == .harness && shut[4096] == .harness && beside[mine] == .harness && beside[4096] == .harness && shut[22] == .ssh,
              "Every held chat has the ports of the app's harnesses shut, but for its own")
        let now = try await seen("claude")
        check(now.ports.isEmpty, "The server of another chat's harness is not reached: \(now.ports)")
        let made = try ChatLaunchPorts.launch(root, tool: "opencode"), given = Int(made.values[HarnessPort.variable] ?? "") ?? 0
        check(HarnessPort.pool.contains(given) && made.profile.contains("(remote ip \"localhost:\(theirs)\")") && made.profile.contains(".harness\") (remote ip") && !made.profile.contains("(remote ip \"localhost:\(given)\")"),
              "OpenCode is told its port, and only that one of them is open to it: \(given)")

        // Who is refused learns why: the rule puts its word into macOS's log, and the page lists the service with the reason.
        let run = UUID(), log = FenceLog(read: { _ in {} })
        var told: [String] = []
        log.listen(services: run.uuidString) { told.append($0.rawValue + " " + $1) }
        func line(_ text: String) -> Data { (try? JSONSerialization.data(withJSONObject: ["eventMessage": text])) ?? Data() }
        log.take(line("Sandbox: docker(4711) deny(1) network-outbound /private/var/run/docker.sock\nshellstar-chat-\(run.uuidString).docker"))
        log.take(line("Sandbox: ssh(4712) deny(1) network-outbound remote:*:22\nshellstar-chat-\(run.uuidString).ssh"))
        log.take(line("Sandbox: ssh(4713) deny(1) network-outbound remote:*:22\nshellstar-chat-\(UUID().uuidString).ssh"))
        log.take(line("Sandbox: cat(4714) deny(1) file-read-data /x\nshellstar-chat-\(run.uuidString).unheard"))
        log.leave(services: run.uuidString)
        log.take(line("Sandbox: ssh(4715) deny(1) network-outbound remote:*:22\nshellstar-chat-\(run.uuidString).ssh"))
        check(told == ["docker docker", "ssh ssh"] && LocalServices.Kind.docker.words(.internet) == "Docker is shut while the internet is blocked: a container would reach it."
              && LocalServices.Kind.ssh.words(.sites) == "SSH to this Mac is shut while sites are blocked: what runs there would reach them."
              && LocalServices.Kind.docker.words(.folder) == "Docker is shut while the chat is kept to its folder: a container would not be.", "A refused service is told by the run, with the program that asked: \(told)")
        let tagged = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], home: home.path, temporary: home.path, tag: run.uuidString)[NetworkBlock.profileVariable] ?? ""
        let asked = await BenchProcess.run([NetworkBlock.sandbox, "-p", tagged, "/bin/cat", home.path + "/.openclaw/openclaw.json"], environment: ["PATH": "/usr/bin:/bin"], patience: .seconds(30))
        check(["docker", "ssh", "jupyter", "editor", "openclaw", "hermes", "harness", "login", "names"].allSatisfy { tagged.contains(run.uuidString + "." + $0 + "\")") } && asked?.ending.status == 1, "macOS takes each rule with its word, and it still holds")

        let hub = NetworkHub(), chat = UUID(), why = LocalServices.Kind.docker.words(.internet), when = Date()
        for id: Int64 in 1 ... 2 {
            hub.record(NetFlow(id: id, chat: chat, run: run, started: when, ended: when, host: "Docker", address: "Docker", port: 0, seenBy: .proxy, chain: ["claude", "docker"],
                               cause: .command("docker"), outcome: .blocked, detail: why, service: .docker))
        }
        let rows = NetPlace.list(hub.latest(chat).reversed(), harness: "Claude Code")
        check(rows.count == 1 && rows.first?.part == .stopped && rows.first?.name == "Docker" && rows.first?.line == why + " · 2 times" && rows.first?.amount == nil
              && hub.summary(chat).blocked == 0 && hub.latest(chat).compactMap(hub.canBlock).isEmpty,
              "The page lists it among what was stopped, with the reason, and counts no attempt to go online: \(rows.map { [$0.name, $0.line] })")
        // A chat kept to its folder has them shut too, by the same word, and only on this Mac: another computer's port 22 is git's.
        let fence = try Fence.profile(FencePlan(project: root.path + "/kept", cache: root.path + "/kept-cache", tag: Fence.tag("x"), harness: "claude", shut: [22: .ssh], run: run.uuidString))
        check(fence.contains("(with message \"shellstar-chat-\(run.uuidString).ssh\") (remote ip \"localhost:22\")") && fence.contains(run.uuidString + ".editor\")") && fence.contains(run.uuidString + ".docker\") (remote unix-socket")
              // The last rule that fits is the one that macOS goes by, and whose word it writes.
              && (fence.range(of: ".docker\") (remote unix-socket")?.lowerBound).flatMap { at in fence.range(of: "network-outbound", options: .backwards).map { $0.lowerBound < at } } == true && !fence.contains("\"*:22\""),
              "Keep to This Folder shuts them by the same words")
        // Docker's socket too, open or not, which no other rule there has a word for.
        let place = URL(fileURLWithPath: "/private/tmp/shellstar-\(run.uuidString.prefix(8))"), sock = place.path + "/docker.sock"
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let listening = Process()
        (listening.executableURL, listening.standardError) = (URL(fileURLWithPath: "/usr/bin/perl"), FileHandle.nullDevice)
        listening.arguments = ["-MSocket", "-e", "socket(S,PF_UNIX,SOCK_STREAM,0);bind(S,sockaddr_un($ARGV[0]));listen(S,4);sleep 60", sock]
        try listening.run()
        defer { listening.terminate(); try? fm.removeItem(at: place) }
        for _ in 0 ..< 200 where !fm.fileExists(atPath: sock) { try await Task.sleep(for: .milliseconds(50)) }
        func asks(_ sandbox: [String]) async -> String {
            let client = "$|=1;print 'asked';socket(S,PF_UNIX,SOCK_STREAM,0);print connect(S,sockaddr_un($ARGV[0]))?' reached':' refused'"
            return await BenchProcess.run(sandbox + ["/usr/bin/perl", "-MSocket", "-e", client, sock], environment: ["PATH": "/usr/bin:/bin"], patience: .seconds(30))?.output ?? "nothing"
        }
        let bare = await asks([]), kept = await asks([Fence.sandbox, "-p", fence])
        check(bare == "asked reached" && kept == "asked refused" && fence.contains(run.uuidString + ".docker\") (remote unix-socket"), "nor is Docker's socket reached there, and its row can say why: \(bare), \(kept)")

        let held = try NetworkBlock.program(in: root.path, home: home.path, temporary: home.path)
        check(held.command.prefix(2) == [NetworkBlock.sandbox, "-p"] && held.command.last?.contains("localhost:22") == true && held.environment["TMPDIR"]?.hasSuffix("/shellstar-block/") == true
              && held.environment["JUPYTER_RUNTIME_DIR"]?.hasSuffix("/shellstar-block/jupyter") == true, "A project's check runs under the same, with a temporary folder of its own")
    }

    static func blockSelfTest() async {
        let clock = ContinuousClock(), began = clock.now
        let test = await answered { await NetworkBlock.selfTest() }
        print("       the self-test took \(clock.now - began)")
        check(test.ok && test.checks.count == 15 && test.problem.isEmpty,
              "The self-test finds the sandbox holding on this Mac: the port and socket of its own reached, the outside, names, other sockets, "
              + "apps, Apple events and macOS's own services not" + (test.ok ? "" : ": " + test.problem))
        // Without the lines for macOS's own services each of them is found open, so each row tells one from the other.
        let helped = await answered { await NetworkBlock.selfTest(with: []) }
        check(helped.problem == "The sandbox did not hold: " + openHelpers.joined(separator: ", ") + ".",
              "The self-test's rows for downloads, names, proxy scripts, web pages, shortcuts and mounts each notice a sandbox that lets them through: " + helped.problem)
        // Out of time is not refused: what was not seen is not known, and neither self-test takes it for a sandbox that holds.
        let cut = BenchSandbox.SelfTest.seen("write=1\nloopback=0\nother=0\n", timedOut: true), whole = BenchSandbox.SelfTest.seen("write=1\nloopback=0\nother=0\n", timedOut: false)
        check(cut == ["write": true] && whole == ["write": true, "loopback": false, "other": false],
              "A program that is ended writes what a refused one writes, so after the time is up no refusal counts")
        let rushed = await NetworkBlock.selfTest(patience: .milliseconds(1))
        check(!rushed.ok && rushed.unknown && rushed.checks.count == 15
              && rushed.problem == "This Mac took too long to find out whether the sandbox holds. Try again in a moment.",
              "A self-test that ran out of time says that it does not know: " + rushed.problem)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shellstar-page-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: home) }
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let late = await BenchProcess.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", BenchSandbox.Helpers.page(within: 0)],
                                          environment: ["PATH": "/usr/bin:/bin", "HOME": home.path, "CFFIXED_USER_HOME": home.path], patience: .seconds(60))
        check(late?.output.contains("shortcuts=1\nproxyscript=1") == true && late?.output.contains("webview") == false,
              "and a page that did not show in time has no row, rather than one that says it was refused: \(late?.output ?? "none")")
        let mixed = BenchSandbox.SelfTest(checks: [BenchSandbox.Check(name: "a", expected: false, actual: nil), BenchSandbox.Check(name: "b", expected: false, actual: true)])
        var partly = mixed
        partly.checks[1].actual = false
        check(!mixed.unknown && mixed.problem == "The sandbox did not hold: could b." && partly.unknown
              && partly.problem == "This Mac took too long to find out whether a program in the sandbox can a. Try again in a moment.",
              "What was seen to get through is said first, and what came late by its name")
        // A sandbox that does not hold, as far as the test can tell: the address it takes for the outside is one on this Mac.
        let server = try? StubServer()
        defer { server?.stop() }
        let leaky = await NetworkBlock.selfTest(outside: ("127.0.0.1", server?.port ?? 9))
        check(!leaky.ok && leaky.problem == "The sandbox did not hold: could reach 127.0.0.1.",
              "When the outside can be reached the self-test fails, and says what got through")
        let none = await NetworkBlock.selfTest(in: URL(fileURLWithPath: "/nowhere-at-all"))
        check(!none.ok && none.error?.hasPrefix("Can't make the folder for Block Internet's self-test") == true, "Without its folder the self-test fails too")
        // The page tries it while the person writes, and the message that comes meanwhile waits for that trial, not for one of its own.
        let before = NetworkBlock.trials.withLock { $0 }, clock = ContinuousClock(), began = clock.now
        async let page = NetworkBlock.ready()
        async let message = NetworkBlock.ready()
        let ready = await [page, message], took = clock.now - began
        let next = clock.now
        let again = await NetworkBlock.ready()
        check(ready == [nil, nil] && again == nil, "A chat may start with Block Internet once the sandbox has held: \(ready)")
        check(NetworkBlock.trials.withLock { $0 } - before <= 1 && clock.now - next < .milliseconds(200), "It is tried once for all that ask, in \(took), and not again")
    }

    // MARK: Quiet

    static func quietSwitches(_ root: URL) throws {
        let known = Harness.known.map(\.id)
        check(known.allSatisfy { NetworkQuiet.values[$0] != nil || NetworkQuiet.words[$0] != nil }
              && Set(NetworkQuiet.values.keys).union(NetworkQuiet.words.keys).isSubset(of: Set(known)),
              "Every harness the app knows has its own switches for Quiet, and no others are listed")
        check(NetworkQuiet.values["claude"] == ["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL": "1"]
              && NetworkQuiet.values["copilot"] == ["COPILOT_OFFLINE": "true", "COPILOT_AUTO_UPDATE": "false"]
              && NetworkQuiet.values["pi"] == ["PI_OFFLINE": "1"] && NetworkQuiet.values["goose"] == ["GOOSE_TELEMETRY_OFF": "1"]
              && NetworkQuiet.values["opencode"]?.count == 3 && NetworkQuiet.values["openclaw"]?.count == 3 && NetworkQuiet.values["vibe"]?.count == 2
              && NetworkQuiet.values["qwen"] == ["QWEN_CODE_MODELS_DEV_REFRESH": "off"] && NetworkQuiet.values["hermes"] == ["HERMES_DISABLE_LAZY_INSTALLS": "1"]
              && NetworkQuiet.values["codex"] == nil && NetworkQuiet.words["codex"]?.contains("check_for_update_on_startup=false") == true,
              "Quiet is each harness's own environment switches; Codex takes its settings on its command line")
        check(["codex", "qwen", "hermes", "omp", "goose", "claude", "opencode"].allSatisfy { NetworkHub.quietGaps[$0] != nil }
              && NetworkHub.quietGaps["codex"] == "Codex still checks GitHub." && NetworkHub.quietGaps["pi"] == nil && NetworkHub.quietGaps["copilot"] == nil,
              "What only a harness's own settings file could switch off is left on, and the Network menu can say what")
        let names = Set(NetworkQuiet.values.values.flatMap(\.keys))
        check(names.subtracting(["DO_NOT_TRACK"]).isSubset(of: ChatEnvironment.foreign) && !ChatEnvironment.foreign.contains("DO_NOT_TRACK")
              && ChatEnvironment.foreign.isSuperset(of: [NetworkBlock.profileVariable, NetworkQuiet.wordsVariable]),
              "Quiet's variables and Block Internet's profile never come from the app's own environment. DO_NOT_TRACK is the person's own")
        check(NetworkHub.gap(of: "hermes") != nil && NetworkHub.gap(of: "claude") == nil && NetworkHub.blockGaps["codex"] != nil,
              "Hermes Agent's tools run in its gateway, outside the chat, and the Network menu can say so")

        // What a chat's environment gets.
        let script = root.appendingPathComponent("stub.command"), project = root.appendingPathComponent("project")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "PI_OFFLINE": "1",
                             "DO_NOT_TRACK": "1", NetworkBlock.profileVariable: "(version 1)(allow default)", NetworkQuiet.wordsVariable: "--yolo"]
        let hooks = HookWiring.Setup(helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-hook", socket: root.path + "/hooks.sock",
                                     files: root.appendingPathComponent("hooks").path)
        setup.hooks = { hooks }
        func environment(_ tool: String, _ switches: NetSwitches) throws -> [String: String] {
            let launch = try ChatLaunch.make(mode: .new, path: project.path, model: large, tool: tool, switches: switches, setup: setup)
            return Dictionary(launch.environment.compactMap { line in
                line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) }
            }, uniquingKeysWith: { $1 })
        }
        let plain = try environment("claude", NetSwitches())
        check(plain["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == nil && plain["PI_OFFLINE"] == nil && plain[NetworkBlock.profileVariable] == nil
              && plain[NetworkQuiet.wordsVariable] == nil && plain["DO_NOT_TRACK"] == "1",
              "A chat without the switches gets none of them, even from the app's own environment")
        let quiet = try environment("claude", NetSwitches(quiet: true))
        check(quiet["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == "1" && quiet["CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL"] == "1"
              && quiet["PI_OFFLINE"] == nil && quiet[NetworkBlock.profileVariable] == nil,
              "Quiet gives the harness its own switches and no other harness's")
        let codex = try environment("codex", NetSwitches(quiet: true))
        check(codex[NetworkQuiet.wordsVariable]?.split(separator: "\n").map(String.init) == NetworkQuiet.words["codex"]
              && codex["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == nil,
              "Codex's are words for the launcher, one a line, that go after its hooks'")
        let blocked = try environment("claude", NetSwitches(blocked: true))
        let given = blocked[NetworkBlock.profileVariable] ?? ""
        check(given.contains("(deny network*)") && given.contains(#"(path-literal "\#(root.path)/hooks.sock")"#)
              && blocked["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] == nil,
              "Block Internet gives the launcher the profile, with the chat's hook socket let through, and Quiet is not implied")
        check((try? NetworkBlock.environment(tool: "claude", switches: NetSwitches(), sockets: []))?.isEmpty == true, "Without either nothing is added")

        // Claude Code's web search is the model's server's, and not the chat's: with the internet blocked it starts without, and its model hears why.
        func words(_ environment: [String: String]) -> [String] { (environment[NetworkQuiet.wordsVariable] ?? "").split(separator: "\n").map(String.init) }
        let sited = try environment("claude", NetSwitches(rules: NetRules(sites: ["video.example"])))
        check(words(blocked) == ["--disallowedTools", "LSP,WebSearch"] && words(plain).isEmpty && words(quiet).isEmpty && words(sited).isEmpty, "With the internet blocked Claude Code starts without its web search, and only then: \(words(blocked))")
        let both = try environment("codex", NetSwitches(blocked: true, quiet: true))
        check(words(both) == NetworkQuiet.words["codex"], "A harness that searches by itself is held as it is, and Quiet's words stay: \(words(both))")
        let told = InstructionWiring.environment(tool: "claude", path: project.path, base: [NetworkBlock.toldVariable: "1"], store: Store(root.appendingPathComponent("told")))
        let untold = InstructionWiring.environment(tool: "claude", path: project.path, base: [:], store: Store(root.appendingPathComponent("told")))
        check(told[InstructionWiring.wordsVariable] == "--append-system-prompt=" + (NetworkBlock.said["claude"] ?? "-") && untold.isEmpty && blocked[NetworkBlock.toldVariable] == nil
              && blocked[InstructionWiring.wordsVariable]?.contains("Web search is off in this chat") == true && plain[InstructionWiring.wordsVariable] == nil, "Its model is told that web search is off and who can change it: \(told)")
    }

    // MARK: Tool calls

    static func toolReports() {
        func report(_ harness: String, _ event: String, _ payload: String) -> HookReport? {
            HookEvents.report(harness: harness, event: event, payload: Data(payload.utf8))
        }
        let fetch = #"{"session_id":"s1","transcript_path":"/Users/person/.claude/projects/p/s1.jsonl","cwd":"/Users/person/secret","hook_event_name":"PreToolUse","tool_name":"WebFetch","tool_input":{"url":"https://User:pa55@Docs.Example.COM.:8443/private/path?token=abc#frag","prompt":"Summarise the secret plan"},"tool_use_id":"toolu_01ABC"}"#
        let fetched = report("claude", "PreToolUse", fetch)
        check(fetched == HookReport(tool: HookTool(phase: .pre, name: "WebFetch", id: "toolu_01ABC", host: "docs.example.com")),
              "Before Claude Code's WebFetch the hook tells the tool, its call and the host it reads, and nothing else")
        let line = fetched.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        check(!["pa55", "User", "private", "token", "abc", "secret", "Summarise", "8443", "person"].contains { line.contains($0) },
              "No password, path, query, port, prompt or folder of the call leaves the helper")
        let bash = #"{"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"cd /Users/person/app && FOO=bar sudo npm install left-pad --registry https://secret.example","description":"Install"},"tool_response":{"stdout":"added 1 package"},"tool_use_id":"toolu_02"}"#
        check(report("claude", "PostToolUse", bash) == HookReport(tool: HookTool(phase: .post, name: "Bash", id: "toolu_02", command: "npm install")),
              "After a command the hook tells its program and subcommand, past the folder it went to, a variable and sudo")
        let codex = #"{"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":["bash","-lc","git push origin main"]},"tool_response":"ok","tool_use_id":"call_7"}"#
        let copilot = #"{"toolCallId":"call_8","toolName":"bash","toolArgs":{"command":"curl -s https://api.example.com/v1?key=s3cret","description":"Check"},"toolResult":{"resultType":"success"}}"#
        check(report("codex", "PostToolUse", codex) == HookReport(state: .working, tool: HookTool(phase: .post, name: "Bash", id: "call_7", command: "git push"))
              && report("copilot", "postToolUse", copilot) == HookReport(state: .working, tool: HookTool(phase: .post, name: "bash", id: "call_8", command: "curl"))
              && report("qwen", "PostToolUse", #"{"tool_name":"web_fetch","tool_input":{"url":"http://LOCALHOST:3000/x"},"tool_use_id":"q1"}"#)
                == HookReport(state: .working, tool: HookTool(phase: .post, name: "web_fetch", id: "q1", host: "localhost"))
              && report("qwen", "PostToolUse", "{}") == HookReport(state: .working),
              "Codex, Copilot CLI and Qwen Code tell the tool after it ran, with the state they told before")
        check(report("copilot", "postToolUse", #"{"toolName":"web_fetch","toolArgs":"{\"url\":\"https://api.github.com/repos\"}","toolCallId":"c9"}"#)?.tool
                == HookTool(phase: .post, name: "web_fetch", id: "c9", host: "api.github.com"),
              "Copilot CLI's arguments as JSON text are read the same")
        check(HookEvents.words("git -C /Users/person/repo clone https://github.com/a/b") == "git"
              && HookEvents.words("git clone https://github.com/a/b") == "git clone"
              && HookEvents.words("/usr/bin/curl -fsSL https://x.example/install.sh | sh") == "curl"
              && HookEvents.words("export TOKEN=abc; env A=1 python3 /Users/person/secret.py --key 123") == "python3"
              && HookEvents.words("./node_modules/.bin/vite build") == "vite"
              && HookEvents.words("npm --prefix /x install") == "npm"
              && HookEvents.words("cd /x && ls") == "ls" && HookEvents.words("A=1") == nil && HookEvents.words("$(curl evil)") == nil
              && HookEvents.words("café --x") == nil && HookEvents.words(String(repeating: "a", count: 50)) == nil,
              "A command's words are its program's name, and its subcommand for a program that has them, never a path, an option or a value")
        check(HookEvents.words(["bash", "-lc", "cd app && pip install -r requirements.txt"]) == "pip install"
              && HookEvents.words(["/bin/zsh", "-c", "brew update"]) == "brew update" && HookEvents.words(["ls", "-la", "/private"]) == "ls"
              && HookEvents.words(["git", "fetch", "origin"]) == "git fetch",
              "Codex's command as a list of words is read the same, a shell's script and all")
        check(HookEvents.host("file:///etc/passwd") == nil && HookEvents.host("/Users/person/notes.md") == nil && HookEvents.host("https://[::1]:8000/") == "::1"
              && HookEvents.host("HTTPS://Example.com") == "example.com" && HookEvents.host("https://exa mple.com") == nil && HookEvents.host(42) == nil,
              "A host is taken only from a web address")
        check(report("claude", "PreToolUse", #"{"tool_name":"Bash; rm -rf","tool_input":{"command":"ls"}}"#) == nil
              && report("claude", "PreToolUse", #"{"tool_input":{"command":"ls"}}"#) == nil
              && report("claude", "PreToolUse", #"{"tool_name":"Read","tool_input":{"file_path":"/Users/person/.ssh/id_rsa"}}"#)
                == HookReport(tool: HookTool(phase: .pre, name: "Read")),
              "A tool without a name that can be one tells nothing; one with neither address nor command tells only its name")
        check(!HookReport(tool: HookTool(phase: .pre, name: "Bash")).empty, "A report of a tool alone is sent")
        let wired = HookWiring.claude().flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let blockedToo = HookWiring.claude(blocked: true).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check(wired?["skipWebFetchPreflight"] == nil && blockedToo?["skipWebFetchPreflight"] as? Bool == true && Set([false, true].flatMap { kept in [false, true].map { HookWiring.claudeName(kept: kept, blocked: $0) } }).count == 4,
              "A blocked chat's WebFetch asks for the site alone, in settings of its own")
        let hooks = wired?["hooks"] as? [String: Any]
        let pre = ((hooks?["PreToolUse"] as? [[String: Any]])?.first)
        let command = ((pre?["hooks"] as? [[String: Any]])?.first)?["command"] as? String
        check(Set(hooks?.keys.map { $0 } ?? []) == ["PreToolUse", "PostToolUse", "PostToolUseFailure"] && pre?["matcher"] as? String == "Bash|WebFetch|WebSearch"
              && command == #""$SHELLSTAR_HOOK_HELPER" claude PreToolUse"#
              && report("claude", "PostToolUse", #"{"tool_name":"Read","tool_input":{"file_path":"/Users/person/a.swift"}}"#) == nil,
              "Claude Code is given hooks before the tools that may reach the network, through the helper's variable. The end of another tool tells the network nothing")
    }

    static func toolLabels() {
        let hub = NetworkHub(), chat = UUID(), start = Date(timeIntervalSince1970: 1_800_000_000)
        func flow(_ id: Int64, _ host: String?, at seconds: Double, chain: [String] = ["claude"], cause: NetCause = .unknown) -> NetFlow {
            NetFlow(id: id, chat: chat, started: start.addingTimeInterval(seconds), host: host, address: "203.0.113.9:443", port: 443,
                    seenBy: .socket, chain: chain, cause: cause)
        }
        let calls = [ToolCall(name: "WebFetch", id: "a", host: "example.com", from: start, to: start.addingTimeInterval(4)),
                     ToolCall(name: "Bash", id: "b", command: "npm install", from: start.addingTimeInterval(10), to: start.addingTimeInterval(20))]
        let web = NetworkHub.label(flow(1, "www.example.com", at: 2), calls: calls)
        check(web.cause == .tool("WebFetch") && web.detail == "example.com",
              "A connection of the harness's own, while its web tool ran, to the host the tool read, was the tool's")
        check(NetworkHub.label(flow(2, "api.anthropic.com", at: 2), calls: calls).cause == .unknown
              && NetworkHub.label(flow(3, "example.com", at: 30), calls: calls).cause == .unknown
              && NetworkHub.label(flow(4, "notexample.com", at: 2), calls: calls).cause == .unknown,
              "Another host at the time, or the same host at another time, was not")
        let npm = NetworkHub.label(flow(5, "registry.npmjs.org", at: 12, chain: ["claude", "zsh", "node"]), calls: calls)
        check(npm.cause == .command("npm install") && npm.detail == "npm install",
              "A connection of a program under the harness while a command ran was that command's")
        check(NetworkHub.label(flow(6, "registry.npmjs.org", at: 12), calls: calls).cause == .unknown
              && NetworkHub.label(flow(7, "registry.npmjs.org", at: 40, chain: ["claude", "node"]), calls: calls).cause == .unknown
              && NetworkHub.label(flow(8, "127.0.0.1", at: 12, chain: ["claude", "node"], cause: .model), calls: calls).cause == .model
              && NetworkHub.label(flow(9, "x.com", at: 12, chain: ["claude", "node"], cause: .mcp("github")), calls: calls).cause == .mcp("github")
              && NetworkHub.label(flow(10, "x.com", at: 12, chain: []), calls: calls).cause == .unknown,
              "The harness's own connection during a command, one after it, the model's, an MCP server's and one of no known program keep their cause")
        let told = NetworkHub.label(flow(11, "github.com", at: 12, chain: ["claude", "git"], cause: .command("git")), calls: calls)
        check(told.cause == .command("git") && told.detail == "npm install", "A command already known keeps its name, and gets the call's words beside it")
        // Calls one right after the other both fit at their edges: the one the connection began in, and the one whose
        // program made it, are taken before the newer.
        let close = [ToolCall(name: "Bash", id: "n", command: "npm view", from: start.addingTimeInterval(50), to: start.addingTimeInterval(51.6)),
                     ToolCall(name: "Bash", id: "g", command: "git ls-remote", from: start.addingTimeInterval(51.7), to: start.addingTimeInterval(53))]
        // What a harness started by itself stays its own, whatever command runs meanwhile or later.
        let plugins = NetworkHub.label(flow(15, "github.com", at: 12, chain: ["claude", "git", "git-remote-http"], cause: .harness("plugins")), calls: calls)
        check(plugins.cause == .harness("plugins") && plugins.detail != "npm install", "Its own plugins, fetched while a command ran, are not the command's: \(plugins.cause)")
        let later = NetworkHub(), whose = UUID(), then = Date(timeIntervalSinceNow: -60)
        later.set(whose, NetSwitches())
        func made(_ id: Int64, _ host: String, _ chain: [String], _ cause: NetCause) -> NetFlow {
            NetFlow(id: id, chat: whose, started: then, ended: then, host: host, address: host + ":443", port: 443, seenBy: .proxy, chain: chain, cause: cause, outcome: .closed)
        }
        later.record(made(1, "github.com", ["codex", "git", "git-remote-http"], .harness("plugins")))
        later.record(made(2, "files.example", ["codex", "node"], .unknown))
        later.called(HookTool(phase: .post, name: "Bash", id: "c1", command: "net.sh"), chat: whose)
        let kept = later.latest(whose).first { $0.id == 1 }, open = later.latest(whose).first { $0.id == 2 }
        check(kept?.cause == .harness("plugins") && open?.cause == .unknown, "A connection of the harness's own doesn't become a later command's: \(String(describing: kept?.cause)) \(String(describing: open?.cause))")
        later.record(made(3, "github.com", ["codex", "zsh", "curl"], .command("net.sh")))
        let causes = NetPlace.list(later.latest(whose), harness: "Codex").filter { $0.name == "github.com" }.map(\.why)
        check(causes.count == 2 && causes.contains("net.sh"), "A site with two causes has a row for each: \(causes)")
        let since = Date()
        later.record(NetFlow(id: 4, chat: whose, started: since, ended: since, host: "tool.example", address: "tool.example:443", port: 443, seenBy: .proxy, chain: ["codex", "node"], cause: .unknown, outcome: .closed))
        later.called(HookTool(phase: .post, name: "Bash", id: "c2", command: "node build.js"), chat: whose, at: since.addingTimeInterval(1))
        check(later.latest(whose).first { $0.id == 4 }?.cause == .command("node build.js"), "One whose start nobody told has the connections of its own program: \(String(describing: later.latest(whose).first { $0.id == 4 }?.cause))")
        // In the order Codex really has: it tells only of a command's end. A command, then Codex fetches its plugins with a git of its own, then
        // Block Internet, then another command, whose start may have been any time since the first one's end.
        let order = NetworkHub(), its = UUID(), today = Date()
        func ended(_ id: String, _ command: String, _ ago: Double) {
            let told = HookEvents.report(harness: "codex", event: "PostToolUse", payload: Data(#"{"hook_event_name":"PostToolUse","tool_name":"Bash","tool_use_id":"\#(id)","tool_input":{"command":"\#(command)"},"tool_response":"done"}"#.utf8))?.tool
            check(told?.phase == .post && told?.command != nil, "Codex tells of the end of \(command): \(String(describing: told))")
            if let told { order.called(told, chat: its, at: today.addingTimeInterval(-ago)) }
        }
        func rows() -> [String] {
            NetPlace.list(order.latest(its), harness: "Codex").filter { $0.name == "github.com" }.map { $0.why + ", " + ($0.times ?? "once") }
        }
        order.set(its, NetSwitches())
        ended("call_1", "ls", 90)
        for id in Int64(1)...3 {
            let began = today.addingTimeInterval(-65 + Double(id))
            order.record(NetFlow(id: id, chat: its, started: began, ended: began.addingTimeInterval(1), host: "github.com", address: "github.com:443", port: 443, seenBy: .proxy,
                                 chain: ["codex", "git", "git-remote-http"], cause: NetCauses.cause(tool: "codex", host: "github.com", port: 443, origin: nil, engine: nil), outcome: .closed))
        }
        let first = rows()
        order.set(its, NetSwitches(blocked: true))
        ended("call_2", "./net.sh", 0)
        check(first == ["Codex’s plugins, 3 times"] && rows() == first, "Codex's plugins stay Codex's after a later command: \(first), then \(rows())")
        let early = NetworkHub.label(flow(12, "registry.npmjs.org", at: 51.4, chain: ["claude", "zsh", "node"]), calls: close)
        let named = NetworkHub.label(flow(13, "registry.npmjs.org", at: 51.8, chain: ["claude", "zsh", "node"], cause: .command("npm view")), calls: close)
        let git = NetworkHub.label(flow(14, "github.com", at: 51.5, chain: ["claude", "zsh", "git", "git-remote-http"], cause: .command("git ls-remote")), calls: close)
        check(early.cause == .command("npm view") && early.detail == "npm view" && named.detail == "npm view" && git.detail == "git ls-remote",
              "Of two calls close together, a connection gets the one it began in, or the one of its own program")

        // The hub keeps the calls and labels the connections as the calls come.
        hub.record(flow(20, "docs.swift.org", at: 1))
        hub.called(HookTool(phase: .pre, name: "WebFetch", id: "w1", host: "docs.swift.org"), chat: chat, at: start)
        check(hub.flows[chat]?.first { $0.id == 20 }?.cause == .tool("WebFetch"), "A connection seen before its call's hook is labelled when the hook comes")
        hub.record(flow(21, "docs.swift.org", at: 200))
        check(hub.latest(chat).first { $0.id == 21 }?.cause == .tool("WebFetch"), "A call whose end is not known yet covers what comes while it runs")
        hub.called(HookTool(phase: .post, name: "WebFetch", id: "w1", host: "docs.swift.org"), chat: chat, at: start.addingTimeInterval(5))
        hub.record(flow(22, "docs.swift.org", at: 200))
        check(hub.calls(chat).count == 1 && hub.calls(chat)[0].to == start.addingTimeInterval(5)
              && hub.latest(chat).first { $0.id == 22 }?.cause == .unknown,
              "Its end closes it, and what comes later is not its")
        // Codex tells only of a call's end: it covers the time since the call before it ended.
        hub.called(HookTool(phase: .post, name: "Bash", id: "c1", command: "pip install"), chat: chat, at: start.addingTimeInterval(60))
        hub.record(flow(23, "pypi.org", at: 30, chain: ["codex", "bash", "pip"]))
        hub.record(flow(24, "pypi.org", at: 2, chain: ["codex", "bash", "pip"]))
        check(hub.latest(chat).first { $0.id == 23 }?.cause == .command("pip install") && hub.latest(chat).first { $0.id == 24 }?.cause == .unknown,
              "A call told of only at its end covers the time since the call before it")
        for number in 0 ..< NetworkHub.recentCalls + 5 {
            hub.called(HookTool(phase: .post, name: "Bash", command: "ls"), chat: chat, at: start.addingTimeInterval(100 + Double(number)))
        }
        check(hub.calls(chat).count == NetworkHub.recentCalls, "A chat keeps its recent calls only")
        hub.forget(chat)
        check(hub.calls(chat).isEmpty, "A closed chat's calls go with it")
        let now = Date()
        check(abs(NetworkHub.moment(mach_absolute_time(), now: now).timeIntervalSince(now)) < 1 && NetworkHub.moment(0, now: now) == now
              && NetworkHub.moment(UInt64.max, now: now) == now,
              "A hook's start is now less the time since, and now when that can't be told")
    }

    // MARK: Switching starts the chat again

    static func networkRestart(_ root: URL) async throws {
        let folder = root.appendingPathComponent("switched")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"""
        b=open; [ -n "$SHELLSTAR_BLOCK_PROFILE" ] && b=blocked
        q=loud; [ -n "$CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC$OPENCLAW_NO_AUTO_UPDATE" ] && q=quiet
        echo "RAN:$2:$5:${6:--}:$b:$q"
        IFS= read -r line
        exit 0
        """#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let script = root.appendingPathComponent("stub.command")
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let picker = PickerState(store: Store(root.appendingPathComponent("settings")), handoff: { _ in fatalError("Unexpected hand-off") },
                                 chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup)
        picker.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        picker.catalog = result
        picker.choose(folder.path)
        picker.pickModel(large)
        await picker.settled()
        let hub = picker.network
        check(hub.restart != nil, "The window starts a chat again when its switches change")

        picker.launch("new")
        await picker.settled()
        guard let chat = picker.terminals.chats.first else { fatalError("FAILED: no chat opened") }
        check(await until { screen(chat).contains("RAN:new:claude:-:open:loud") } && !hub.blocked.contains(chat.id) && !hub.quiet.contains(chat.id),
              "A new chat starts with neither, as the settings for new chats say")
        let first = number(folder, "pid")
        // Its conversation, as Claude Code says it.
        chat.note(session: "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a74")
        hub.change(chat.id, blocked: true, quiet: true)
        await picker.settled()
        check(await until { screen(chat).contains("RAN:resume:claude:4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a74:blocked:quiet") } && picker.terminals.chats.count == 1
              && hub.blocked.contains(chat.id) && hub.quiet.contains(chat.id) && chat.mode == .resume && picker.notice.isEmpty,
              "Switching both on ends the chat's program and goes on with its conversation in the same row, inside the sandbox and quiet")
        check(await until { gone(first) }, "The program that ran without them has ended")
        hub.change(chat.id, blocked: false, quiet: true)
        await picker.settled()
        check(await until { screen(chat).contains("RAN:resume:claude:4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a74:open:quiet") } && !hub.blocked.contains(chat.id) && hub.quiet.contains(chat.id),
              "Switching Block Internet off starts it again outside the sandbox, still quiet")

        // A harness that can't go on with the same conversation starts a new one, and the window says so.
        picker.launch("new", tool: "openclaw")
        await picker.settled()
        guard picker.terminals.chats.count == 2, let claw = picker.terminals.chats.last else { fatalError("FAILED: an OpenClaw chat opens") }
        check(await until { screen(claw).contains("RAN:new:openclaw:-:open:loud") }, "An OpenClaw chat runs")
        // Its gateway asks the engine by itself, so Block Internet would not hold there: it isn't switched, and the chat goes on.
        hub.change(claw.id, blocked: true, quiet: false)
        await picker.settled()
        check(!claw.over && !hub.blocked.contains(claw.id) && picker.notice == (NetworkBlock.unheld["openclaw"] ?? "-") + " The chat goes on as it was.", "Block Internet says of OpenClaw that it can't hold it: \(picker.notice)")
        let refused = await picker.startProblem("openclaw", NetSwitches(blocked: true), picker.engine)
        check(refused?.hasPrefix("OpenClaw can’t be kept off the internet") == true, "and a chat that is to start blocked doesn't: \(refused ?? "it starts")")
        hub.change(claw.id, blocked: false, quiet: true)
        await picker.settled()
        check(await until { screen(claw).contains("RAN:new:openclaw:-:open:quiet") } && picker.terminals.chats.count == 2 && hub.quiet.contains(claw.id)
              && picker.notice == "OpenClaw can't go on with the same conversation, so this is a new chat in the same project.",
              "OpenClaw has no way to go on with a chat, so a new chat starts in its place, in the same project, and the window says so")

        // The settings for new chats.
        hub.policy.blockNewChats = true
        hub.policy.quietNewChats = true
        picker.launch("new")
        await picker.settled()
        guard picker.terminals.chats.count == 3, let third = picker.terminals.chats.last else { fatalError("FAILED: a third chat opens") }
        check(await until { screen(third).contains("RAN:new:claude:-:blocked:quiet") } && hub.blocked.contains(third.id) && hub.quiet.contains(third.id),
              "New chats take Block Internet and Quiet from the settings for new chats")
        hub.policy = NetworkPolicy()
        // Which conversation it is, as Claude Code says it: with a second chat in the folder nothing is guessed.
        third.note(session: "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a75")
        // Its way to its model falls while it runs: the chat is ended and says so, and can go on with a new one.
        let door = third.door
        check(door != nil && picker.terminals.chats.first?.door == nil, "A blocked chat has a door while it runs, and one with the internet none")
        door?.breakDown()
        check(await until { third.over } && picker.notice == EngineDoor.fallen && third.door == nil, "A chat whose door falls stands still: \(picker.notice)")
        picker.resume(in: third)
        await picker.settled()
        check(await until { screen(third).contains("RAN:resume:claude:4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a75:blocked:quiet") }, "An ended chat that goes on runs as it ran: \(screen(third).suffix(300))")
        third.view.send(txt: "\n")
        check(await until { third.over }, "It ends again")
        hub.change(third.id, blocked: false, quiet: false)
        check(!hub.blocked.contains(third.id) && !hub.quiet.contains(third.id) && !screen(third).contains(":open:loud"),
              "Switched while it runs nothing, a chat starts nothing")
        picker.resume(in: third)
        await picker.settled()
        check(await until { screen(third).contains("RAN:resume:claude:4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a75:open:loud") }, "and takes the switches when it goes on")
        picker.terminals.endAll()
        _ = await until { !picker.terminals.busy }
    }

    /// A chat in the Chat view stays there when Block Internet or Quiet is switched, or another model is chosen for it:
    /// its program starts again on the same conversation, made with them, once the one before has gone. Moving it there
    /// takes the conversation that runs in its terminal at that moment.
    static func networkChatMode(_ root: URL) async throws {
        let folder = root.appendingPathComponent("switched-in-chat")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"""
        echo "RAN:$2:$5:${6:--}"
        IFS= read -r line
        exit 0
        """#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let script = root.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        // Which conversation runs in a terminal, as the harness says it.
        final class Running: Sendable { let id = Mutex<String?>(nil) }
        let running = Running()
        var services = inert
        services.identify = { _, _, _ in running.id.withLock { $0 } }
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let picker = PickerState(store: Store(root.appendingPathComponent("settings-in-chat")), handoff: { _ in fatalError("Unexpected hand-off") },
                                 chats: { _ in [] }, fetch: { _, _ in result }, services: services, setup: setup)
        picker.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        picker.catalog = result
        picker.choose(folder.path)
        picker.pickModel(large)
        await picker.settled()
        @MainActor final class Made {
            var starts: [ChatStart] = [], switches: [NetSwitches] = [], engines: [FakeChatEngine] = []
        }
        let made = Made(), hub = picker.network
        var host = picker.terminals.chatMode
        host.engine = { chat, start in
            made.starts.append(start)
            made.switches.append(hub.switches(of: chat.id))
            let engine = FakeChatEngine()
            made.engines.append(engine)
            return engine
        }
        host.history = { _, _, _ in nil }
        host.recorded = { _, _, _ in true }
        picker.terminals.chatMode = host

        picker.launch("new")
        await picker.settled()
        guard let chat = picker.terminals.chats.first else { fatalError("FAILED: no chat opened") }
        check(await until { screen(chat).contains("RAN:new:claude:-") }, "A chat runs in its terminal")
        // The conversation it was last seen to run, and the one it runs now, after /clear.
        let earlier = "0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d", now = "1b2c3d4e-5f6a-4b7c-9d8e-0f1a2b3c4d5e"
        chat.note(session: earlier)
        running.id.withLock { $0 = now }
        await picker.move(chat, to: .chat)
        guard let conversation = chat.conversation else { check(false, "The chat moved to the Chat view"); return }
        check(await until { chat.running && made.starts.count == 1 } && made.starts.first?.resume == now && chat.session == now,
              "Moved to the Chat view, the chat goes on with the conversation that runs in its terminal now, not the one last seen: \(made.starts.map(\.resume))")

        hub.change(chat.id, blocked: true, quiet: true)
        check(await until { made.starts.count == 2 && chat.running } && made.switches == [NetSwitches(), NetSwitches(blocked: true, quiet: true)]
              && chat.conversation === conversation && made.starts.last?.resume == now && hub.blocked.contains(chat.id) && hub.quiet.contains(chat.id)
              && picker.terminals.chats.count == 1 && picker.notice.isEmpty && chat.process == nil,
              "Switching Block Internet and Quiet in the Chat view starts its program again there, on the same conversation, with both: \(made.switches)")
        check(await made.engines[0].asked.last == "stop", "The program that ran without them was ended first")

        try await conversation.send("Go on")
        await made.engines[1].say(.turnEnded(.error("The model ran out of memory."), usage: nil))
        check(await until { chat.trouble != nil } && picker.resumesElsewhere(chat), "A turn that failed offers another model")
        picker.resumeElsewhere(chat)
        check(picker.screen == .models, "Resume with Another Model opens the model sheet")
        picker.pickModel(medium)
        await picker.settled()
        check(await until { made.starts.count == 3 && chat.running } && made.starts.last?.model == medium && made.starts.last?.resume == now
              && made.switches.last == NetSwitches(blocked: true, quiet: true) && chat.model == medium && chat.surface == .chat
              && chat.conversation === conversation && chat.trouble == nil && picker.saved[folder.path] == medium && chat.process == nil,
              "Another model chosen for it starts its program again in the Chat view on that model, with the same conversation and switches")
        check(await made.engines[1].asked.last == "stop", "The program on the model before was ended first")
        picker.terminals.endAll()
        _ = await until { !picker.terminals.busy }
    }
}
