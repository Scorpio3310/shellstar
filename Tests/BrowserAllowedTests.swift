import AppKit
import WebKit

// Sites that the person lets through beside Block Internet, in the browser beside the chat. None of them is asked for here: what
// WebKit itself does with the rules was tried in a VM.
extension Tests {
    static func browserAllowed(_ temp: URL) async throws {
        LocalNames.standIn()
        allowedNames()
        try await allowedHub(temp)
        allowedWired(temp)
    }
    /// What the person lets through on the Network page is what the browser gets.
    private static func allowedWired(_ temp: URL) {
        let state = PickerState(store: Store(temp.appendingPathComponent("allowed config")), handoff: { _ in fatalError("Unexpected launch") }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let id = UUID()
        state.network.listed = [id: { var sites = ChatSites(); sites.allow("example.org", SitePass(commands: true)); sites.set("other.org", on: true); return sites }()]
        check(state.browsers.passes == [id: ["example.org"]], "Only what is let through, not what is merely on: \(state.browsers.passes)")
        state.network.listed = [id: { var sites = ChatSites(); sites.set("example.org", on: false); return sites }()]
        check(state.browsers.passes.isEmpty, "Blocked instead, it is gone there")
    }
    private static func url(_ text: String) -> URL { URL(string: text)! }

    private static func allowedNames() {
        let hosts = BrowserWall.hosts(["example.org", "api.figma.com"], but: [])
        check(hosts == ["example.org", "www.example.org", "api.figma.com", "www.api.figma.com"], "A site is its own name and the one with www. before it: \(hosts.sorted())")
        check(BrowserWall.hosts(["example.org"], but: ["www.example.org"]) == ["example.org"] && BrowserWall.hosts(["a.example.org", "other.org"], but: ["example.org"]) == ["other.org", "www.other.org"],
              "What the person blocked stays blocked, with all that is under it")
        check(BrowserWall.hosts(["127.0.0.1", "exa mple", "a\"b.org", "*.org", ""], but: []).isEmpty, "Only names of sites are any")
        let open = ["https://example.org/", "https://www.example.org/a?b#c", "https://example.org:443/", "wss://example.org/live", "https://EXAMPLE.org/", "https://api.figma.com/x"]
        let shut = ["http://example.org/", "ws://example.org/", "https://example.org:8443/", "https://a.example.org/", "https://www.www.example.org/", "https://example.org.evil.net/", "https://evilexample.org/", "https://examplexorg/",
                    "https://example.org@evil.net/", "https://you@example.org/", "https://evil.net/https://example.org/", "https://evil.net/?https://example.org/", "https://figma.com/", "ftp://example.org/"]
        check(open.allSatisfy { BrowserWall.passes(url($0), hosts) } && !shut.contains { BrowserWall.passes(url($0), hosts) }, "By the very name, and over a secure connection alone: \(shut.filter { BrowserWall.passes(url($0), hosts) })")
        check(!BrowserWall.passes(url("https://example.org/"), []), "Without a site none")
        /// As WebKit goes through them: the last that matches counts. It has the port of the scheme already off an address.
        func passes(_ address: String, _ others: [BrowserWall.Other] = []) -> Bool {
            let rules = (try? JSONSerialization.jsonObject(with: Data(BrowserWall.rules(near: false, others: others, allowed: hosts).utf8)) as? [[String: [String: Any]]]) ?? []
            return rules.last { rule in
                rule["trigger"]?["resource-type"] == nil && (rule["trigger"]?["url-filter"] as? String).map { address.range(of: $0, options: .regularExpression) != nil } == true
            }?["action"]?["type"] as? String == "ignore-previous-rules"
        }
        check(open.filter { !$0.contains("EXAMPLE") }.allSatisfy { passes($0) } && !shut.contains { passes($0) }, "WebKit's rules say the same of each: \(shut.filter { passes($0) })")
        check(passes("https://example.org/", [.init(pattern: #"example\\.org"#, open: false)]), "Also of a name that a file of this Mac's sends elsewhere")
    }

    private static func allowedHub(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("allowed")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Home", "<p>Home</p>")
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        let other = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        hub.policy.enabled = true
        hub.wall = BrowserWall(folder: temp.appendingPathComponent("allowed rules"))
        defer { hub.close(id); hub.close(other.id) }
        func send(_ command: BrowserCommand, _ address: String? = nil) async -> BrowserReply {
            await hub.perform(BrowserRequest(id: 1, command: command, arguments: BrowserArguments(url: address), client: "codex"), for: chat)
        }
        let site = url("https://example.org/")

        hub.passes = [id: ["example.org"]]
        check(hub.hosts(id).isEmpty && hub.wall(of: id) == nil && !hub.barred(id, site), "While Block Internet is off they rest")
        hub.offline = [id, other.id]
        guard let door = hub.wall(of: id) else { return check(false, "The chat has a wall") }
        check(door !== hub.wall && hub.wall(of: other.id) === hub.wall && hub.wall(of: id) === door && door.identifier != hub.wall.identifier, "With it on the chat has a wall of its own, and another chat the usual one")
        check(!hub.barred(id, site) && hub.barred(other.id, site) && hub.barred(id, url("https://example.com/")) && door.allows(site) && !door.allows(url("https://example.com/")) && door.allows(server.url("/")),
              "The site is open for that chat alone, and nothing else is")
        let rules = await door.rules()
        check(rules != nil && rules?.identifier == door.identifier, "WebKit takes the rules")
        hub.near = [id]
        check(hub.wall(of: id)?.near == true && hub.wall(of: id)?.allowed == door.allowed, "Local Network goes with it")
        hub.near = []

        let said = await send(.status).text
        check(said.contains("and the sites the person allowed, over https and by these names alone: example.org. What their pages load from other sites stays shut."), "The agent hears which: \(said)")
        let plain = await send(.open, "http://example.org/a")
        check(!plain.ok && plain.text.contains("example.org is allowed for this chat beside Block Internet, but only over https:// and at port 443. It was not opened.")
              && hub.tabProblems[id] == "example.org did not open. A site you allowed beside Block Internet opens only over https://, and at no other port than the usual one. Try https://example.org/a instead.", "Without a secure connection it doesn't open: \(plain.text), \(hub.tabProblems[id] ?? "nothing")")
        let port = await send(.open, "https://example.org:8443/")
        check(!port.ok && port.text.contains("only over https:// and at port 443") && hub.tabProblems[id] == "example.org:8443 did not open. A site you allowed beside Block Internet opens only over https://, and at no other port than the usual one.",
              "At a port of its own neither: \(hub.tabProblems[id] ?? "nothing")")
        let far = await send(.open, "https://example.com/")
        check(!far.ok && far.text.contains("only this Mac (localhost, 127.0.0.1) and the sites the person allowed. example.com was not opened")
              && hub.tabProblems[id] == "example.com did not open. Block Internet is on for this chat, so its browser opens only this Mac and the sites you allowed.", "Another site neither: \(far.text), \(hub.tabProblems[id] ?? "nothing")")
        // Letting a site through is no answer to the browser's own question about it.
        let asks = Task { await send(.open, "https://example.org/") }
        check(await until { hub.approvals[id] != nil } && hub.approvals[id]?.site == "example.org", "The agent's open asks the person, as with any site")
        hub.passes = [:]
        let over = await asks.value
        check(!over.ok && hub.approvals[id] == nil && hub.barred(id, site) && hub.wall(of: id) === hub.wall && hub.doors[id] == nil, "Taken back, the question is over and the site shut: \(over.text)")
        _ = hub.news(id)

        let page = await send(.open, server.url("/").absoluteString)
        hub.passes = [id: ["example.org"]]
        check(page.ok && hub.frontTab(id)?.url == server.url("/") && hub.frontTab(id)?.wall === hub.wall(of: id), "A page that is open stays, under the new rules")
        check(hub.news(id).contains { $0.contains("by these names alone: example.org") }, "And the agent hears of the change")
        hub.shut = [id: ["example.org"]]
        check(hub.barred(id, site) && hub.wall(of: id)?.allows(site) == false && hub.frontTab(id)?.wall === hub.wall(of: id), "A site that the person blocks after all is shut, for the tab that is open too")
        hub.shut = [:]
        check(!hub.barred(id, site), "And open again without that")
        // A name of this Mac's that the person blocked stays blocked, as for the chat's commands.
        LocalNames.standIn(hosts: "127.0.0.1 localhost shop.dev", resolvers: ["test": "nameserver 127.0.0.1"])
        defer { LocalNames.standIn() }
        let own = [url("http://shop.test/"), url("https://api.shop.test:8443/x")]
        hub.shut = [:]
        check(own.allSatisfy { !hub.barred(id, $0) && hub.wall(of: id)?.allows($0) == true }, "This Mac's own names are open")
        hub.shut = [id: ["shop.test"]]
        guard let kept = hub.wall(of: id) else { return check(false, "The chat has a wall") }
        check(own.allSatisfy { hub.barred(id, $0) && !kept.allows($0) } && kept.allows(url("http://xshop.test/")) && kept.allows(url("http://shop.dev/")) && kept.allows(site) && !hub.barred(id, url("http://shop.dev/")),
              "One that the person blocked isn't, with what is under it, and the others are")
        let list = await kept.rules(), lines = (try? JSONSerialization.jsonObject(with: Data(BrowserWall.rules(near: false, names: LocalNames.patterns.names, allowed: kept.allowed, barred: kept.barred).utf8)) as? [[String: [String: Any]]]) ?? []
        func passes(_ address: String) -> Bool {
            lines.last { $0["trigger"]?["resource-type"] == nil && ($0["trigger"]?["url-filter"] as? String).map { address.range(of: $0, options: .regularExpression) != nil } == true }?["action"]?["type"] as? String == "ignore-previous-rules"
        }
        check(list != nil && !passes("http://shop.test/") && !passes("https://api.shop.test:8443/x") && passes("http://xshop.test/") && passes("http://shop.dev/"), "WebKit's rules have the same order")
        hub.passes = [id: ["example.org"]]
        _ = hub.news(id)
        let refused = await send(.open, "http://shop.test/cart")
        check(!refused.ok && refused.text.contains("The person blocked shop.test for this chat") && hub.tabProblems[id] == "shop.test did not open. It is blocked for this chat, on its Network page.",
              "And both hear whose word it was: \(refused.text), \(hub.tabProblems[id] ?? "nothing")")
        check(await send(.status).text.contains("Blocked for this chat, with every name under it: shop.test."), "The agent's status has it beside Block Internet")
        hub.shut = [id: ["example.com"]]
        check(!hub.barred(id, own[0]) && hub.barred(id, url("https://example.com/")) && hub.barredWords(id, url("https://example.com/")).contains("Block Internet is on"), "Of a site on the internet Block Internet has the word, as before")
        hub.shut = [:]
        hub.offline = []
        check(hub.wall(of: id) == nil && hub.frontTab(id)?.wall == nil, "With Block Internet off no wall is left")
    }
}
