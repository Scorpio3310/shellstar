import AppKit
import Synchronization
import WebKit

// Sites by a name that this Mac answers for, such as `shop.test` of Laravel Valet and Herd: they open like `localhost`, over http and
// https and with Block Internet on, and a name that leads elsewhere does not. No name is looked up here: what macOS itself does with
// them was tried in VMs, with the app's Info.plist.
extension Tests {
    static func browserNames(_ temp: URL) async throws {
        defer { LocalNames.standIn() }
        namesPlist()
        namesWords()
        namesTyped()
        try await namesGate(temp)
        try await namesWall(temp)
        try await namesLead(temp)
    }
    private static func valet() { LocalNames.standIn(hosts: "127.0.0.1 localhost shop shop.dev\n192.168.56.56 homestead.test", resolvers: ["test": "nameserver 127.0.0.1"]) }
    private static func url(_ text: String) -> URL { URL(string: text)! }

    /// macOS's transport rule: plain http for two names and what is under them, and nothing wider.
    private static func namesPlist() {
        let file = FileManager.default.contents(atPath: "Info.plist") ?? Data(), plist = (try? PropertyListSerialization.propertyList(from: file, format: nil)) as? [String: Any]
        let rule = plist?["NSAppTransportSecurity"] as? [String: Any], names = rule?["NSExceptionDomains"] as? [String: [String: Bool]]
        check(rule?.keys.sorted() == ["NSExceptionDomains"] && names?.keys.sorted() == ["localhost", "test"], "Plain http opens for test and localhost alone, and the internet stays shut: \(rule ?? [:])")
        check(names?.values.allSatisfy { $0 == ["NSExceptionAllowsInsecureHTTPLoads": true, "NSIncludesSubdomains": true] } == true, "With every name under them")
    }

    private static func namesWords() {
        func words(_ code: Int, _ address: String) -> String {
            BrowserTab.words(of: NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSURLErrorFailingURLErrorKey: url(address), NSLocalizedDescriptionKey: "macOS's own words."]))
        }
        valet()
        check(BrowserTab.here("shop.test") && BrowserTab.here("api.shop.test") && BrowserTab.here("shop") && BrowserTab.here("shop.dev") && BrowserTab.here("LOCALHOST") && !BrowserTab.here("homestead.test") && !BrowserTab.here("example.org"),
              "This Mac's names are those its own files lead here")
        for (address, astray) in [("http://shop.test/", false), ("http://a.shop.test:8080/x", false), ("http://homestead.test/", true), ("http://HOMESTEAD.test./", true), ("https://homestead.test/", false),
                                  ("http://example.org/", false), ("http://shop.localhost/", false), ("ws://homestead.test/", false)] {
            check(BrowserTab.astray(url(address)) == astray, "\(address) \(astray ? "leads elsewhere, over plain http" : "is not shut here")")
        }
        LocalNames.standIn()
        check(BrowserTab.astray(url("http://shop.test/")), "Without a file that says so a .test name is a site like others")
        let elsewhere = BrowserTab.insecure(url("http://shop.test/cart"))
        check(elsewhere == "This Mac doesn’t answer for that name itself, so it opens only over a secure connection here. Try https://shop.test/cart instead.", "And says why: \(elsewhere)")
        valet()
        let own = words(NSURLErrorAppTransportSecurityRequiresSecureConnection, "http://shop.dev/")
        check(own == "macOS lets http:// through only for names that end in .test or .localhost, so it opens only over a secure connection here. Try https://shop.dev/ instead.", "A name of this Mac's that macOS's rule has no exception for: \(own)")
        check(words(NSURLErrorAppTransportSecurityRequiresSecureConnection, "http://example.org/").hasPrefix("Sites on the internet open only over a secure connection here."), "A site on the internet as before")
        for code in [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot] {
            let said = words(code, "https://shop.test/")
            check(said.hasPrefix("This Mac doesn’t trust its certificate, or it is for another name. Make it trusted with the tool that made it") && said.contains("mkcert -install"), "A certificate that is not trusted, and what to do: \(said)")
        }
        check(words(NSURLErrorServerCertificateHasBadDate, "https://shop.test/").hasPrefix("Its certificate is out of date. Make a new one"), "One whose time is over")
        check(words(NSURLErrorSecureConnectionFailed, "https://shop.dev/").contains("open only over https://") && words(NSURLErrorSecureConnectionFailed, "https://example.org/") == "macOS's own words.", "A name that every browser asks for over https")
        check(words(NSURLErrorServerCertificateUntrusted, "https://example.org/") == "macOS's own words.", "Of a site on the internet macOS has the word: nobody is to trust that one")
    }

    private static func namesTyped() {
        valet()
        func typed(_ text: String) -> String { BrowserPane.address(text)?.absoluteString ?? "no address" }
        check(typed("shop.test") == "http://shop.test" && typed("shop") == "http://shop" && typed("shop/cart") == "http://shop/cart" && typed("cart") == "no address" && typed("example.org") == "https://example.org",
              "A word alone is an address where this Mac answers for it: \(typed("shop")), \(typed("cart"))")
        check(BrowserHub.address("shop.test/a", relativeTo: nil)?.absoluteString == "http://shop.test/a" && BrowserHub.path("settings", on: url("http://shop.test/cart"))?.absoluteString == "http://shop.test/settings"
              && BrowserHub.path("settings", on: url("http://homestead.test/")) == nil, "The agent's word alone is a page of such a site")
        for (address, local) in [("http://shop.test/cart", true), ("https://shop.test", true), ("http://shop.dev:3000", true), ("http://homestead.test", false), ("https://example.org", false), ("http://0.0.0.0:3000", true)] {
            check(ChatFiles.local(url(address)) == local, "A link in the conversation to \(address) \(local ? "opens beside it" : "goes to the default browser")")
        }
        check(DevServerWatch.addresses(in: "  APP_URL: https://shop.test  Local: http://shop.test:5173/").map(\.absoluteString) == ["https://shop.test", "http://shop.test:5173/"], "A server that prints such an address is heard")
        check(BrowserPolicy().verdict(for: url("http://shop.test/"), project: "/p") == .allow && BrowserPolicy().verdict(for: url("https://homestead.test/"), project: "/p") == .ask, "It opens unasked, and one that leads elsewhere asks")
    }

    /// In a real web view: a name that leads elsewhere is stopped before anything of it leaves the Mac, by each way there is.
    private static func namesGate(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("names")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Home", "<a id=a href='http://homestead.test/a'>Away</a>")
        server.put("/on", .init(status: 302, headers: ["Location": "http://homestead.test/on"]))
        valet()
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        hub.judge = { _, _ in .allow }
        defer { hub.close(id) }
        func line(_ path: String) -> String { "homestead.test\(path) did not open. This Mac doesn’t answer for that name itself, so it opens only over a secure connection here. Try https://homestead.test\(path) instead." }
        let typed = await hub.enter("http://homestead.test/typed", in: chat)
        check(!typed && hub.tabProblems[id] == line("/typed") && hub.unreached(id) == "http://homestead.test/typed", "Typed: \(hub.tabProblems[id] ?? "nothing")")
        check(await hub.enter(server.url("/").absoluteString, in: chat), "The page opens")
        _ = try? await hub.frontTab(id)?.evaluate("document.getElementById('a').click()", in: .page)
        check(await until { hub.tabProblems[id] == line("/a") } && hub.frontTab(id)?.title == "Home", "A link: \(hub.tabProblems[id] ?? "nothing")")
        _ = await hub.enter(server.url("/on").absoluteString, in: chat)
        check(hub.tabProblems[id]?.contains("only over a secure connection here. Try https://homestead.test/on instead.") == true, "Where a page sends on to: \(hub.tabProblems[id] ?? "nothing")")
        hub.handBack(id)
        let reply = await hub.perform(BrowserRequest(id: 1, command: .open, arguments: BrowserArguments(url: "http://homestead.test/agent"), client: "codex"), for: chat)
        check(!reply.ok && reply.text.contains("only over a secure connection here. Try https://homestead.test/agent instead.") && !reply.text.contains("dev server") && hub.tabProblems[id] == line("/agent"),
              "The agent's open, for both of them: \(reply.text), \(hub.tabProblems[id] ?? "nothing")")
        guard let tab = hub.frontTab(id) else { return }
        for (host, method, taken) in [("127.0.0.1", "ours", true), ("shop.localhost", "ours", true), ("shop.test", "macOS's", false), ("shop.dev", "macOS's", false), ("example.org", "macOS's", false)] {
            let space = URLProtectionSpace(host: host, port: 443, protocol: "https", realm: nil, authenticationMethod: NSURLAuthenticationMethodServerTrust)
            let (what, _) = await tab.webView(tab.webView, respondTo: URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0, failureResponse: nil, error: nil, sender: NamesSender()))
            // A made-up question has no certificate, so that this Mac's own falls to macOS here too: only the others are told apart.
            if !taken { check(what == .performDefaultHandling, "The certificate of \(host) is \(method) to judge") }
        }
    }

    /// A name server on this Mac may hand a question on: what it has leads here only where it says so, asked anew each time.
    private static func namesLead(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("names lead"), away = Mutex(false)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        LocalNames.standIn(hosts: "127.0.0.1 localhost shop.hand", resolvers: ["corp": "nameserver 127.0.0.1", "demo": "nameserver 127.0.0.1", "hand": "nameserver 127.0.0.1"]) { name in
            switch name {
            case "wiki.corp", "away.demo": ["93.184.215.14"]
            case "half.corp": ["127.0.0.1", "93.184.215.14"]
            case "mine.corp": away.withLock { $0 } ? ["93.184.215.14"] : ["127.0.0.1", "::1"]
            case _ where name.hasSuffix(".demo"): ["127.0.0.1"]
            default: []
            }
        }
        let policy = BrowserPolicy(), folder = temp.appendingPathComponent("names lead rules"), wall = BrowserWall(folder: folder)
        /// What the policy says, and whether the wall and its rules let it through.
        func judged(_ address: String) async -> String {
            await LocalNames.look(at: url(address))
            wall.refresh()
            let rules = (try? JSONSerialization.jsonObject(with: Data(BrowserWall.rules(near: false, names: LocalNames.patterns.names, others: BrowserWall.others(LocalNames.proved())).utf8)) as? [[String: [String: Any]]]) ?? []
            let last = rules.last { rule in
                rule["trigger"]?["resource-type"] == nil && (rule["trigger"]?["url-filter"] as? String).map { address.range(of: $0, options: .regularExpression) != nil } == true
            }
            return "\(policy.verdict(for: url(address), project: "/p")) \(wall.allows(url(address))) \(last?["action"]?["type"] as? String == "ignore-previous-rules")"
        }
        for (address, here) in [("https://wiki.corp/", false), ("https://half.corp/", false), ("https://nobody.corp/", false), ("https://mine.corp/", true), ("https://api.demo/", true), ("https://away.demo/", false),
                                ("https://shop.hand/", true), ("https://other.hand/", false)] {
            let said = await judged(address)
            check(said == (here ? "allow true true" : "ask false false"), "\(address) \(here ? "leads here and opens" : "leads elsewhere, or nobody knows where, and is a site like others"): \(said)")
        }
        check(LocalNames.leads("new.demo") && !LocalNames.leads("new.corp"), "One that was not asked for yet counts where its whole domain leads here")
        away.withLock { $0 = true }
        let now = await judged("https://mine.corp/")
        check(now == "ask false false", "Once it leads elsewhere it is another site, with the same files: \(now)")
        // An engine's port stays shut by every name that could lead to it.
        let ports = EngineDoor.ports.withLock { $0 }
        EngineDoor.ports.withLock { $0 = [8123] }
        check(EngineDoor.serves(url("http://new.corp:8123/")), "An engine is shut by a name that nobody has asked for")
        EngineDoor.ports.withLock { $0 = ports }

        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        defer { hub.close(id) }
        func open(_ address: String) -> Task<BrowserReply, Never> {
            Task { await hub.perform(BrowserRequest(id: 1, command: .open, arguments: BrowserArguments(url: address), client: "codex"), for: chat) }
        }
        let asked = open("https://wiki.corp/")
        check(await until { hub.questions[id]?.first?.site == "wiki.corp" }, "The agent's open of one that leads elsewhere asks the person")
        hub.decide(id, .deny)
        let denied = await asked.value
        check(!denied.ok && denied.text.contains("did not allow wiki.corp"), "and their no holds: \(denied.text)")
        hub.offline = [id]
        let shut = await open("https://wiki.corp/").value
        check(!shut.ok && hub.questions[id] == nil && hub.frontTab(id)?.url == nil, "With Block Internet on it does not open, and nobody is asked: \(shut.text)")
    }

    /// Block Internet's pane has the same names, and takes a change in them.
    private static func namesWall(_ temp: URL) async throws {
        valet()
        let folder = temp.appendingPathComponent("names rules"), wall = BrowserWall(folder: folder), plain = wall.identifier
        for (address, open) in [("http://shop.test/", true), ("https://api.shop.test:8443/x", true), ("wss://shop.dev/", true), ("http://shop/", true), ("http://homestead.test/", false), ("https://example.org/", false),
                                ("http://shop.test.example.org/", false), ("http://localhost:3000/", true)] {
            check(wall.allows(url(address)) == open, "With Block Internet on \(address) \(open ? "opens" : "does not")")
        }
        let list = await wall.rules()
        check(list != nil && list?.identifier == plain && plain.hasPrefix("this-mac-"), "WebKit takes the names into its rules, under a name of their own: \(plain)")
        /// As WebKit goes through them: the last that matches counts.
        func passes(_ address: String) -> Bool {
            let rules = (try? JSONSerialization.jsonObject(with: Data(BrowserWall.rules(near: false, names: LocalNames.patterns.names, others: BrowserWall.others(LocalNames.book())).utf8)) as? [[String: [String: Any]]]) ?? []
            return rules.last { rule in
                rule["trigger"]?["resource-type"] == nil && (rule["trigger"]?["url-filter"] as? String).map { address.range(of: $0, options: .regularExpression) != nil } == true
            }?["action"]?["type"] as? String == "ignore-previous-rules"
        }
        // The resolver has every .test name, and a line of /etc/hosts sends one of them elsewhere: what a page loads from that one is shut.
        check(!passes("http://homestead.test/") && !passes("ws://homestead.test:6001/app") && passes("http://xhomestead.test/") && passes("http://a.homestead.test/"), "A name that a line of its own sends elsewhere is not let through by its domain")
        LocalNames.standIn(hosts: "127.0.0.1 kept.away.test", resolvers: ["test": "nameserver 127.0.0.1", "away.test": "nameserver 192.0.2.53", "back.away.test": "nameserver 127.0.0.1"])
        check(passes("http://shop.test/") && !passes("http://x.away.test/") && !passes("http://away.test/") && passes("http://back.away.test/") && passes("http://kept.away.test/") && passes("http://x.back.away.test/"), "Nor a domain within another, and the narrower word counts each time: \(BrowserWall.others(LocalNames.book()))")
        valet()
        check(["http://shop.test/", "https://a.shop.test:8443/x", "http://shop.dev/", "ws://shop:3000/"].allSatisfy(passes)
              && !["http://homestead.test.example.org/", "http://shop.test.example.org/", "https://example.org/shop.test/", "http://shop.test@example.org/", "http://xshop.dev/", "http://shopxdev/"].contains(where: passes),
              "What a page loads is let through by the same names, and by nothing that only has them in it")
        LocalNames.standIn(hosts: "127.0.0.1 localhost", resolvers: ["test": "nameserver 127.0.0.1"])
        wall.refresh()
        let after = await wall.rules()
        check(wall.edition == 1 && wall.identifier != plain && after !== list && !wall.allows(url("http://shop.dev/")) && wall.allows(url("http://shop.test/")), "A name taken away is shut, with new rules: \(wall.identifier)")
        wall.refresh()
        check(wall.edition == 1 && wall.list != nil, "Without a change they stay")
        LocalNames.standIn()
        // WebKit keeps rules by their name, so whatever they shut is in it: the engines' ports too, two of which are always known.
        let shut = BrowserWall(folder: folder).identifier, ports = EngineDoor.ports.withLock { $0 }
        EngineDoor.ports.withLock { $0 = [] }
        let bare = BrowserWall(folder: folder).identifier
        EngineDoor.ports.withLock { $0 = [8123] }
        let other = BrowserWall(folder: folder).identifier
        EngineDoor.ports.withLock { $0 = ports }
        check(bare == "this-mac" && [shut, other].allSatisfy { $0.hasPrefix("this-mac-") } && shut != other, "Without such names the rules are what they were, but for the engines' ports: \(bare), \(shut), \(other)")
        LocalNames.standIn(hosts: ((0 ..< 600).map { "127.0.0.1 ad\($0).example" } + ["127.0.0.1 zoo.test"]).joined(separator: "\n"), resolvers: ["shop": "nameserver 127.0.0.1"])
        let crowded = BrowserWall(folder: folder), last = "http://ad99.example/"
        check(!crowded.allows(url(last)) && crowded.crowded(url(last)) && crowded.allows(url("http://ad1.example/")) && crowded.allows(url("http://localhost:3000/")) && !crowded.crowded(url("http://example.org/")),
              "Of a long list against advertisements some names stay shut, and it is known why")
        check(crowded.allows(url("http://zoo.test/")) && crowded.allows(url("http://my.shop/")) && !crowded.crowded(url("http://zoo.test/")), "The person's own sites are not among them")
        let full = await crowded.rules()
        check(full != nil, "WebKit takes that many names")
        valet()
        let sites = BrowserWall(folder: folder, sites: ["example.org"])
        check(sites.allows(url("http://shop.test/")) && !sites.allows(url("https://example.org/")), "With single sites blocked such a name opens as any other")
    }
}
private final class NamesSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}
