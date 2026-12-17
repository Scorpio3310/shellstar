import Foundation

// Block Internet. No harness runs: the sandbox is tried with curl and nc on servers of the checks' own, on this Mac, and on an address set
// aside for examples, which no one answers and the sandbox refuses before anything leaves.
extension Tests {
    static func networkBlock(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("block")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try await blockProfile(root)
        await blockSelfTest()
        try blockEnvironment(root)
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
        let lookup = await curl("https://example.invalid/")
        check(lookup.status == 6 && lookup.seconds < 5, "No name is looked up: DNS is outside too")
    }

    static func blockSelfTest() async {
        let test = await NetworkBlock.selfTest()
        check(test.ok && test.checks.count == 8 && test.problem.isEmpty,
              "The self-test finds the sandbox holding on this Mac: the port and socket of its own reached, the outside, names, other sockets, apps and Apple events not")
        // A sandbox that does not hold, as far as the test can tell: the address it takes for the outside is one on this Mac.
        let server = try? StubServer()
        defer { server?.stop() }
        let leaky = await NetworkBlock.selfTest(outside: ("127.0.0.1", server?.port ?? 9))
        check(!leaky.ok && leaky.problem == "The sandbox did not hold: could reach 127.0.0.1.",
              "When the outside can be reached the self-test fails, and says what got through")
        let none = await NetworkBlock.selfTest(in: URL(fileURLWithPath: "/nowhere-at-all"))
        check(!none.ok && none.error?.hasPrefix("Can't make the folder for Block Internet's self-test") == true, "Without its folder the self-test fails too")
        let ready = await NetworkBlock.ready()
        check(ready == nil, "A chat may start with Block Internet once the sandbox has held")
    }

    // MARK: In the chat's start

    static func blockEnvironment(_ root: URL) throws {
        check(ChatEnvironment.foreign.contains(NetworkBlock.profileVariable), "Block Internet's profile never comes from the app's own environment")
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
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", NetworkBlock.profileVariable: "(version 1)(allow default)"]
        let hooks = HookWiring.Setup(helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-hook", socket: root.path + "/hooks.sock",
                                     files: root.appendingPathComponent("hooks").path)
        setup.hooks = { hooks }
        func environment(_ tool: String, _ switches: ChatNetwork) throws -> [String: String] {
            let launch = try ChatLaunch.make(mode: .new, path: project.path, model: large, tool: tool, switches: switches, setup: setup)
            return Dictionary(launch.environment.compactMap { line in
                line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) }
            }, uniquingKeysWith: { $1 })
        }
        let plain = try environment("claude", ChatNetwork())
        check(plain[NetworkBlock.profileVariable] == nil, "A chat without Block Internet gets no profile, even from the app's own environment")
        let blocked = try environment("claude", ChatNetwork(blocked: true))
        let given = blocked[NetworkBlock.profileVariable] ?? ""
        check(given.contains("(deny network*)") && given.contains(#"(path-literal "\#(root.path)/hooks.sock")"#),
              "Block Internet gives the launcher the profile, with the chat's hook socket let through")
        check((try? NetworkBlock.environment(tool: "claude", switches: ChatNetwork(), sockets: []))?.isEmpty == true, "Without it nothing is added")
    }
}
