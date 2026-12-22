import Foundation
import Synchronization

// Allow for This Chat: one site through Block Internet, by its exact name, decided by the chat's proxy alone. The names and
// addresses are stand-ins: nothing here leaves this Mac.
extension Tests {
    static func networkAllow(_ base: URL) async throws {
        networkAllowNames()
        networkAllowHub()
        try await networkAllowProxy()
        try await networkAllowTakenBack()
        try await networkAllowWatch(base)
    }

    private static func networkAllowNames() {
        let names: [(String, String?)] = [("Registry.NPMjs.org", "registry.npmjs.org"), ("registry.npmjs.org.", "registry.npmjs.org"), ("xn--bcher-kva.example", "xn--bcher-kva.example"),
                                          ("bücher.example", nil), ("аpple.com", nil), ("93.184.215.14", nil), ("127.1", nil), ("0x7f.0x1", nil), ("2130706433", nil), ("::1", nil),
                                          ("localhost", nil), ("a.localhost", nil), ("printer.local", nil), ("db.internal", nil), ("4.3.2.1.in-addr.arpa", nil), ("intranet", nil),
                                          ("a..example", nil), ("-a.example", nil), ("a.example:443", nil), ("a.example/x", nil), ("", nil), (".", nil), ("*.example.com", nil)]
        for (asked, kept) in names { check(NetAllowance(host: asked, commands: true)?.host == kept, "A site is let through by its exact name: \(asked) → \(kept ?? "not at all")") }
        let inside = ["127.0.0.1", "0.0.0.0", "10.1.2.3", "100.64.0.9", "169.254.1.1", "172.16.0.1", "172.31.255.1", "192.168.1.1", "192.0.2.4", "198.18.0.1", "203.0.113.9", "224.0.0.251", "255.255.255.255",
                      "::1", "::", "fe80::1", "fe80::1%en0", "fd12:3456::1", "ff02::fb", "::ffff:10.0.0.1", "::ffff:93.184.215.14", "64:ff9b::a00:1", "2002:0a00:0001::1", "2001:db8::1", "2001:0:1::1", "not an address", ""]
        let outside = ["93.184.215.14", "104.16.24.34", "172.32.0.1", "100.128.0.1", "2606:4700::6810:1822", "64:ff9b::6810:1822", "2002:6810:1822::1", "2a00:1450:4001::1"]
        check(inside.allSatisfy { !NetAddress.global($0) }, "This Mac, its network and addresses with a use of their own are not the internet's: \(inside.filter(NetAddress.global))")
        check(outside.allSatisfy(NetAddress.global), "The internet's are: \(outside.filter { !NetAddress.global($0) })")
        check(NetSockets.ownAddresses().allSatisfy { !NetAddress.global($0) }, "None of this Mac's own is, whatever it is")
    }

    private static func networkAllowHub() {
        let hub = NetworkHub(), chat = UUID(), lets = NetworkHub.lets
        NetworkHub.lets = true
        defer { NetworkHub.lets = lets }
        let npm = NetAllowance(host: "registry.npmjs.org", commands: true)!, figma = NetAllowance(host: "mcp.figma.com", commands: false)!
        func stopped(_ cause: NetCause, _ allowance: NetAllowance?) -> NetFlow {
            NetFlow(id: 1, chat: chat, started: .now, host: allowance?.host, address: "a:443", port: 443, seenBy: .proxy, chain: ["claude"], cause: cause, outcome: .blocked, allowance: allowance)
        }
        hub.set(chat, NetSwitches())
        hub.allow(chat, npm)
        check(hub.allowed.isEmpty && hub.offer(stopped(.command("npm install"), npm)) == nil, "A chat that is not blocked has nothing to let through")
        hub.set(chat, NetSwitches(blocked: true))
        check(hub.offer(stopped(.command("npm install"), npm)) == npm && hub.offer(stopped(.mcp("figma"), figma)) == figma && hub.offer(stopped(.tool("WebFetch"), figma)) == figma,
              "It is offered for a command, a web tool and an MCP server")
        check(hub.offer(stopped(.unknown, figma)) == nil && hub.offer(stopped(.harness("telemetry"), figma)) == nil && hub.offer(stopped(.command("curl"), nil)) == nil,
              "and not for what the harness does by itself, nor where the proxy can't tell")
        hub.refuses = { $0 == "ollama.com" }
        let cloud = NetAllowance(host: "ollama.com", commands: true)!
        hub.allow(chat, cloud)
        check(hub.allowed.isEmpty && hub.offer(stopped(.command("curl"), cloud)) == nil, "Never where a cloud model runs")
        var told: [Int] = []
        hub.allowances = { told.append($0[chat]?.count ?? 0) }
        hub.allow(chat, npm)
        hub.allow(chat, figma)
        hub.disallow(chat, npm)
        check(told == [1, 2, 1] && hub.allowedHosts(chat) == ["mcp.figma.com"], "The proxies hear of each change at once: \(told)")
        hub.set(chat, NetSwitches(blocked: true, quiet: true))
        check(hub.allowedHosts(chat) == ["mcp.figma.com"], "It stays while the chat starts again blocked")
        hub.set(chat, NetSwitches())
        hub.set(chat, NetSwitches(blocked: true))
        check(hub.allowed.isEmpty, "Block Internet switched off and on again begins with none")
        hub.allow(chat, npm)
        hub.forget(chat)
        check(hub.allowed.isEmpty && told.last == 0, "A closed chat leaves none")
        let words = NetworkWords.allow(npm, harness: "Claude Code"), tool = NetworkWords.allow(figma, harness: "Claude Code")
        check(words.title == "Allow registry.npmjs.org for this chat?" && words.text.hasPrefix("Commands the agent runs can then send anything they can read to registry.npmjs.org, your files too.")
              && tool.text.hasPrefix("Claude Code can then send anything it can read to mcp.figma.com"), "The question names the site and says what it costs")
    }

    /// What the stand-ins for the internet were asked.
    private final class AllowLog: Sendable {
        let asked = Mutex<[String]>([]), connected = Mutex<[String]>([]), allowed = Mutex<Set<NetAllowance>>([])
        func reset() { asked.withLock { $0 = [] }; connected.withLock { $0 = [] } }
    }
    nonisolated private static let allowSite = "registry.shellstar-check.example"
    /// A chat's proxy with Block Internet on, whose look-ups and connections all end at `server` on this Mac.
    private static func allowNetwork(_ reports: NetReports, _ log: AllowLog, _ server: NetServer, tool: String = "claude", engine: NetEngine? = nil, upstream: NetUpstream? = nil,
                                     addresses: @escaping @Sendable (String) -> [String] = { _ in ["93.184.215.14"] }) throws -> ChatNetwork {
        var setup = netSetup(reports, engine: engine)
        let port = server.port
        setup.tool = tool
        setup.upstream = upstream
        setup.resolve = { host in log.asked.withLock { $0.append(host) }; return addresses(host) }
        setup.connect = { address, asked in log.connected.withLock { $0.append("\(address):\(asked)") }; return Wire.connect("127.0.0.1", port, patience: 5) }
        setup.allowed = { _, pass in log.allowed.withLock { $0.contains(pass) } }
        return try ChatNetwork(setup)
    }
    /// The words that have a command of the agent's, or the harness itself, fetch an address through a tunnel.
    private static func fetch(_ url: String, command: Bool, tunnel: Bool = true) -> String {
        let curl = "/usr/bin/curl -s -m 20 -w ' %{http_code}/%{http_connect}' \(tunnel ? "-p " : "")\(url)"
        return command ? "/usr/bin/perl -e 'system(\"/bin/sh\", \"-c\", \"\(curl.replacingOccurrences(of: "'", with: "\\x27")); true\")'" : curl
    }

    private static func networkAllowProxy() async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = AllowLog(), chat = UUID()
        defer { server.stop() }
        reports.blocked.withLock { _ = $0.insert(chat) }
        let network = try allowNetwork(reports, log, server)
        let begin = { (leader: ProcessEntry) in network.begin(chat: chat, leader: leader) }
        func run(_ words: String) async throws -> (String, NetFlow?) {
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(words, environment: network.harnessEnvironment(), started: begin)
            return (String(said.suffix(8)), await reports.ended { $0.id > last })
        }
        let pass = NetAllowance(host: allowSite, commands: true)!, url = "http://\(allowSite):443/zod"
        let (first, stopped) = try await run(fetch(url, command: true))
        check(first.hasSuffix("403") && stopped?.outcome == .blocked && stopped?.allowance == pass && stopped?.cause == .command("curl") && log.asked.withLock { $0 }.isEmpty && server.requests == 0,
              "A command's connection is stopped before its name is looked up, and could be let through: \(first), \(String(describing: stopped))")
        log.allowed.withLock { _ = $0.insert(pass) }
        let (second, passed) = try await run(fetch(url, command: true))
        check(second.hasSuffix("200/200") && passed?.outcome == .closed && passed?.allowance == pass && passed?.address == "93.184.215.14:443" && server.requests == 1
              && log.asked.withLock { $0 } == [allowSite] && log.connected.withLock { $0 } == ["93.184.215.14:443"],
              "Let through, it is looked up once and connected to what was found: \(second), \(log.asked.withLock { $0 }), \(log.connected.withLock { $0 })")
        log.reset()
        for (words, what) in [(fetch(url, command: false), "the harness itself, although commands may"), (fetch("http://sub.\(allowSite):443/", command: true), "a name under it"),
                              (fetch("http://\(allowSite).evil.example:443/", command: true), "a name that begins like it"), (fetch("http://\(allowSite):8443/", command: true), "another port"),
                              (fetch("http://\(allowSite)/", command: true, tunnel: false), "a request without a tunnel"), (fetch("http://93.184.215.14:443/", command: true), "its address by the number")] {
            let (said, flow) = try await run(words)
            check(said.contains("403") && flow?.outcome == .blocked && log.connected.withLock { $0 }.isEmpty && server.requests == 1, "Not let through: \(what) (\(said))")
            check(what.contains("name") || what.contains("harness") || flow?.allowance == nil, "and not offered where it could not be: \(what)")
        }
        // Another blocked chat's program that got hold of this chat's proxy: its sandbox gives it away.
        let profile = "(version 1)(allow default)(deny network*)(allow network-outbound (remote ip \"localhost:*\"))"
        let (_, foreign) = try await netRun("/usr/bin/sandbox-exec", ["-p", profile, "/usr/bin/curl", "-s", "-o", "/dev/null", "-w", "%{http_connect}", "-p", url],
                                            environment: network.harnessEnvironment().merging(["PATH": "/usr/bin:/bin"]) { $1 })
        check(foreign == "403" && server.requests == 1, "A program of another blocked chat does not get out by this chat's allowed site (\(foreign))")
        network.end()

        // Where it leads: any address on this Mac or its network, and it is not let through.
        for (name, found) in [("the network beside a site's own address", ["93.184.215.14", "192.168.1.1"]), ("this Mac", ["127.0.0.1"]), ("this Mac, written for IPv6", ["::ffff:127.0.0.1"]), ("a link's own address", ["fe80::1"])] {
            log.reset()
            let near = try allowNetwork(reports, log, server, addresses: { _ in found })
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(fetch(url, command: true), environment: near.harnessEnvironment()) { near.begin(chat: chat, leader: $0) }
            let flow = await reports.ended { $0.id > last }
            check(said.contains("403") && flow?.outcome == .blocked && log.connected.withLock { $0 }.isEmpty && server.requests == 1, "A site that leads to \(name) is not let through (\(said.suffix(8)))")
            near.end()
        }
        // Not offered: through the person's own proxy, for a harness whose tools run in a gateway, and for the model's host.
        let proxied = NetUpstream(host: "proxy.corp", port: 3128)
        for (what, made) in [("through the person's own proxy", try allowNetwork(reports, log, server, upstream: proxied)), ("for Hermes Agent", try allowNetwork(reports, log, server, tool: "hermes")),
                             ("for OpenClaw", try allowNetwork(reports, log, server, tool: "openclaw")),
                             ("where the chat's model runs", try allowNetwork(reports, log, server, engine: NetEngine(host: allowSite, port: 11434, name: "Ollama")))] {
            log.reset()
            let last = reports.latest.last?.id ?? 0
            var environment = made.harnessEnvironment()
            environment["NO_PROXY"] = nil; environment["no_proxy"] = nil
            let (_, said) = try await netChat(fetch(url, command: true), environment: environment) { made.begin(chat: chat, leader: $0) }
            let flow = await reports.ended { $0.id > last && $0.host == allowSite }
            check(said.contains("403") && flow?.outcome == .blocked && flow?.allowance == nil && log.connected.withLock { $0 }.isEmpty, "Neither offered nor let through \(what) (\(said.suffix(8)))")
            made.end()
        }
        let spare = try allowNetwork(reports, log, server, upstream: NetUpstream(host: "proxy.corp", port: 3128, bypass: [".shellstar-check.example"]))
        let (_, direct) = try await netChat(fetch(url, command: true), environment: spare.harnessEnvironment()) { spare.begin(chat: chat, leader: $0) }
        check(direct.hasSuffix("200/200") && server.requests == 2, "A site that the person's proxy leaves out is let through as without one (\(direct.suffix(8)))")
        spare.end()
    }

    private static func networkAllowTakenBack() async throws {
        let server = try NetServer(size: 300, delay: 20), reports = NetReports(), log = AllowLog(), chat = UUID()
        defer { server.stop() }
        reports.blocked.withLock { _ = $0.insert(chat) }
        let pass = NetAllowance(host: allowSite, commands: true)!, url = "http://\(allowSite):443/slow"
        log.allowed.withLock { _ = $0.insert(pass) }
        let network = try allowNetwork(reports, log, server)
        let began = ContinuousClock.now
        async let said = netChat(fetch(url, command: true), environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
        while server.requests == 0, .now - began < .seconds(10) { try await Task.sleep(for: .milliseconds(20)) }
        network.cut()
        try await Task.sleep(for: .milliseconds(200))
        let still = network.connections
        log.allowed.withLock { $0 = [] }
        network.cut()
        _ = try await said
        let took = ContinuousClock.now - began, flow = await reports.ended { $0.host == allowSite }
        check(server.requests == 1 && still == 1 && took < .seconds(15) && flow?.ended != nil, "Taken back, an open connection to the site ends at once (\(took)), and not before")
        network.end()

        // Taken back between the look-up and the connection.
        let late = try allowNetwork(reports, log, server, addresses: { _ in log.allowed.withLock { $0 = [] }; return ["93.184.215.14"] })
        log.allowed.withLock { _ = $0.insert(pass) }
        let (_, refused) = try await netChat(fetch(url, command: true), environment: late.harnessEnvironment()) { late.begin(chat: chat, leader: $0) }
        check(refused.contains("403") && server.requests == 1, "Taken back while it connects, nothing goes over it (\(refused.suffix(8)))")
        late.end()
    }

    /// The hub's word reaches the proxies through the app's watch, at once.
    private static func networkAllowWatch(_ base: URL) async throws {
        let hub = NetworkHub(), chat = UUID(), pass = NetAllowance(host: allowSite, commands: true)!
        hub.policy.keepHistory = false
        let watch = NetworkWatch(hub: hub, historyFile: base.appendingPathComponent("allow.sqlite"), wires: false, scanOnly: true)
        defer { watch.stop() }
        let setup = watch.setup
        hub.set(chat, NetSwitches(blocked: true))
        let before = setup.allowed(chat, pass)
        hub.allow(chat, pass)
        let after = setup.allowed(chat, pass), other = setup.allowed(UUID(), pass), kind = setup.allowed(chat, NetAllowance(host: allowSite, commands: false)!)
        hub.disallow(chat, pass)
        check(!before && after && !other && !kind && !setup.allowed(chat, pass), "What the person lets through counts at once, for this chat and who asked, and no longer once it is taken back")
    }
}
