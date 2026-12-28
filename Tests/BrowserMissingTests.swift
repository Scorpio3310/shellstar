import AppKit
import SwiftUI
import WebKit

// What a page is without while Block Internet is on: the line in the pane, the question from there, and the agent's words. Every site
// here ends in `.invalid` or stays behind the wall: none of them is asked for.
extension Tests {
    static func browserMissing(_ temp: URL) async throws {
        LocalNames.standIn()
        missingWords()
        try missingStored()
        try await missingPages(temp)
        try await missingAllowed(temp)
        try await missingAnswer()
    }

    private static func missingWords() {
        func line(_ hosts: [String], open: Bool = false) -> String { BrowserMissing.line(hosts.map { .init(host: $0) }, open: open) }
        check(line(["fonts.googleapis.com"]) == "Block Internet kept out fonts.googleapis.com." && line(["a.example", "b.example"]) == "Block Internet kept out a.example and b.example."
              && line(["a.example", "b.example", "c.example"]) == "Block Internet kept out a.example and 2 other sites." && line(["a.example"], open: true) == "This page was loaded without a.example.",
              "The line names what the page is without")
        check(BrowserMissing.line([.init(host: "printer.local", device: true)], open: false) == "Local Network is off, so this page is without printer.local."
              && BrowserMissing.line([.init(host: "printer.local", device: true), .init(host: "a.example")], open: false) == "Block Internet kept out a.example.", "A device is Local Network's")
        var missing = BrowserMissing(page: 1)
        missing.add(.init(host: "a.example", secure: false))
        missing.add(.init(host: "a.example"))
        for number in 0 ..< 100 { missing.add(.init(host: "s\(number).example")) }
        check(missing.sites.count == BrowserMissing.most && missing.sites[0] == .init(host: "a.example"), "Each site once, and not without end: \(missing.sites.count)")
        let asks = NetworkWords.browser(.asks, sites: ["fonts.googleapis.com", "fonts.gstatic.com"], harness: "Claude Code")
        check(asks.hasPrefix("The page needs both. Only the browser beside this chat gets there, not Claude Code or its commands. Anything the chat can read could be sent there."), "The question says for whom, and what it costs: \(asks)")
        check(NetworkWords.browser(.shares(.chat), sites: ["fonts.googleapis.com", "fonts.gstatic.com"], harness: "") == "The provider of fonts.googleapis.com and fonts.gstatic.com answers for its other sites too, so those can be reached through them as well.",
              "And the provider's word is of both")
        check(NetworkWords.browser(.fails(.chat, "b.example didn’t answer."), sites: ["a.example", "b.example"], harness: "") == "b.example didn’t answer. So it isn’t known what else could be reached through a.example and b.example."
              && NetworkWords.browser(.fails(.chat, "a.example didn’t answer."), sites: ["a.example"], harness: "") == "a.example didn’t answer. So it isn’t known what else could be reached through a.example.", "Which of them didn't answer stands in the reason")
    }

    /// What 1.0.1 stored is read as it was, and the browser's word is kept.
    private static func missingStored() throws {
        let old = try JSONDecoder().decode(SitePass.self, from: Data(#"{"commands":true,"harness":false,"shares":true}"#.utf8))
        check(old == SitePass(commands: true, shares: true) && !old.browser, "An allowance from 1.0.1 is read: \(old)")
        let mine = SitePass(browser: true), back = try JSONDecoder().decode(SitePass.self, from: JSONEncoder().encode(mine))
        check(back == mine && !mine.isEmpty && mine.joined(old) == SitePass(commands: true, browser: true, shares: true), "And one for the browser is kept, beside the others")
        let npm = NetAllowance.both("a.example")
        check(npm.allSatisfy { !mine.covers($0) } && mine.passes("a.example").isEmpty, "It lets neither the harness nor a command through")
        let stand = SiteStand(OwnSite(name: "a.example", on: true, pass: mine), always: false, keeping: .kept)
        check(NetworkWords.site(stand, blocked: true, harness: "Claude Code") == "Allowed for the browser", "Your Sites says whom it is for: \(NetworkWords.site(stand, blocked: true, harness: "Claude Code"))")
    }

    private static func missingPages(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("missing")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/link", title: "Link", #"<link rel="stylesheet" href="https://fonts.invalid/css"><p>Link</p>"#)
        server.put("/import", title: "Import", #"<link rel="stylesheet" href="/own.css"><p>Import</p>"#)
        server.put("/own.css", .init(type: "text/css", body: #"@import url("https://fonts.invalid/css"); p { color: #234 }"#))
        server.put("/face", title: "Face", #"<style>@font-face { font-family: M; src: url(https://files.invalid/m.woff2) } p { font-family: M }</style><p>Face</p>"#)
        server.put("/streams", title: "Streams", "<p>Streams</p><script>new WebSocket('ws://' + location.host + '/socket'); fetch('/late')</script>")
        server.put("/late", .init(type: "text/plain", body: "done", delay: 8))
        server.put("/whole", title: "Whole", "<p>Whole</p>")
        server.put("/two", title: "Two", #"<img src="http://plain.invalid/a.png"><script src="https://cdn.invalid:8443/a.js"></script><img src="https://pictures.invalid/a.png"><p>Two</p>"#)
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        hub.wall = BrowserWall(folder: temp.appendingPathComponent("missing rules"))
        hub.offline = [id]
        defer { hub.close(id) }
        func lacks() -> [String] { hub.lacking(id)?.sites.map(\.host).sorted() ?? [] }
        func go(_ path: String) async { _ = await hub.enter(server.url(path).absoluteString, in: chat) }
        func send(_ command: BrowserCommand, _ path: String? = nil) async -> BrowserReply {
            await hub.perform(BrowserRequest(id: 1, command: command, arguments: BrowserArguments(url: path.map { server.url($0).absoluteString }), client: "codex"), for: chat)
        }

        // What the pages reached, as the chat's Network page hears of it: the page itself and what it loaded, and nothing that was kept out.
        var visits: [BrowserVisit] = []
        hub.went = { if $0 == id { visits.append($1) } }
        await go("/import")
        let home = Set([server.url("/import"), server.url("/own.css")].map(\.absoluteString))
        check(await until { lacks() == ["fonts.invalid"] && home.isSubset(of: visits.map(\.url.absoluteString)) } && visits.filter { $0.url.host() == "fonts.invalid" }.allSatisfy { $0.stopped == .internet } && visits.contains { $0.stopped == .internet }
              && visits.allSatisfy { ($0.stopped == nil) == ($0.url.host() != "fonts.invalid") } && Set(visits.map(\.page)).count == 1, "The hub hears where the page went, and of what was kept from it as that: \(visits)")
        // One that goes on is heard of while it does. This one is answered after eight seconds, long after it is looked for.
        visits = []
        let asked = ContinuousClock.now
        await go("/streams")
        let late = await until { visits.contains { $0.url.path == "/late" } }, waited = ContinuousClock.now - asked
        check(late && waited < .seconds(7) && visits.contains { $0.url.path == "/late" && $0.stopped == nil }, "A request that is still open is told of: \(waited), \(visits.map(\.url.path))")
        check(await until { server.asked("/socket") } && !visits.contains { $0.url.path == "/socket" }, "Of a WebSocket WebKit tells nothing, as the guide says: \(server.asked("/socket")), \(visits.map(\.url.path))")
        visits = []
        _ = await hub.enter("https://outside.invalid/", in: chat)
        check(await until { visits.contains { $0.url.host() == "outside.invalid" && $0.stopped == .internet } } && !visits.contains { $0.url.host() == "outside.invalid" && $0.stopped == nil }, "A page that is not opened was kept out as well: \(visits)")
        hub.went = nil

        // One page after the other in the same chat: each has its line.
        for (path, host) in [("/link", "fonts.invalid"), ("/import", "fonts.invalid"), ("/face", "files.invalid"), ("/link", "fonts.invalid")] {
            await go(path)
            check(await until { lacks() == [host] } && hub.tabProblems[id] == nil, "\(path) is without \(host), and the line says so: \(lacks())")
        }
        try await Task.sleep(for: .seconds(1))
        check(lacks() == ["fonts.invalid"], "It stays as long as the page does")
        if let name = hub.records(id).first?.name { hub.reload(id, name) }
        try await Task.sleep(for: .milliseconds(1500))
        check(lacks() == ["fonts.invalid"], "And when it loads again: \(lacks())")
        await go("/whole")
        check(hub.lacking(id) == nil && hub.missing[id]?.isEmpty != false, "A page that is whole has none: \(lacks())")

        // The agent.
        hub.handBack(id)
        let opened = await send(.open, "/link"), names = "Kept out: fonts.invalid"
        check(opened.ok && opened.text.contains(names) && opened.text.contains("don't change it for that") && lacks() == ["fonts.invalid"], "The agent hears it with the page, and the person sees it meanwhile: \(opened.text)")
        let inside = opened.text.range(of: names).map { opened.text[..<$0.lowerBound] } ?? ""
        check(inside.components(separatedBy: "<untrusted-content").count > inside.components(separatedBy: "</untrusted-content").count, "The names are the page's words")
        let again = await send(.snapshot)
        check(!again.text.contains("Kept out:"), "Once for each page: \(again.text)")
        let next = await send(.open, "/import")
        check(next.text.contains(names), "And for the next one again")

        // What can be let through.
        await go("/two")
        check(await until { lacks() == ["cdn.invalid", "pictures.invalid", "plain.invalid"] }, "All that a page is without: \(lacks())")
        let two = hub.lacking(id)?.sites ?? []
        check(two.filter(\.secure).map(\.host) == ["pictures.invalid"], "Only one of them came over a secure connection at the usual port: \(two)")

        // The person sends the line away.
        await go("/link")
        _ = await until { !lacks().isEmpty }
        hub.quiet(id)
        await go("/import")
        try await Task.sleep(for: .milliseconds(700))
        check(hub.lacking(id) == nil, "Sent away, these sites aren't named again in this chat")
        await go("/face")
        check(await until { lacks() == ["files.invalid"] }, "Another one is: \(lacks())")

        // The rest opens: the page is still without it, until it loads again.
        hub.passes = [id: ["files.invalid"]]
        check(hub.lacking(id)?.open == true && lacks() == ["files.invalid"], "Let through, the line offers to load the page again")
        hub.passes = [:]
        check(hub.lacking(id)?.open == false, "Taken back, it is kept out again")
        hub.offline = []
        check(hub.lacking(id)?.open == true, "With Block Internet off the same")
        await go("/whole")
        check(hub.lacking(id) == nil, "And the next page has none")
        hub.close(id)
        check(hub.missing[id] == nil && hub.quieted[id] == nil, "Nothing stays of a chat that is closed")
    }

    /// From the line to the browser's own allowance, as the window does it.
    private static func missingAllowed(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("missing project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let state = PickerState(store: Store(temp.appendingPathComponent("missing config")), handoff: { _ in fatalError("Unexpected launch") }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let chat = OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .running), id = chat.id
        state.terminals.add(chat)
        state.browsers.offline = [id]
        func offers(_ sites: BrowserMissing.Site...) -> (asks: [[String]], why: String?) { state.offers(sites, in: chat) }
        let google = BrowserMissing.Site(host: "fonts.googleapis.com"), files = BrowserMissing.Site(host: "fonts.gstatic.com")
        check(offers(google).asks == [["fonts.googleapis.com", "fonts.gstatic.com"]], "A font service's two names stand in one question")
        check(offers(files).asks == [["fonts.gstatic.com"]] && offers(files, google).asks == [["fonts.googleapis.com", "fonts.gstatic.com"]] && offers(google, files).asks == [["fonts.googleapis.com", "fonts.gstatic.com"]],
              "The files alone are asked for alone, and never twice: \(offers(files, google).asks)")
        check(offers(.init(host: "a.example"), .init(host: "b.example")).asks == [["a.example"], ["b.example"]], "Other sites each have their own")
        check(offers(.init(host: "a.example", secure: false)).why == NetworkWords.onlySecure && offers(.init(host: "192.0.2.7")).why == NetworkWords.onlyNamed && offers(.init(host: "printer.local", device: true)).asks.isEmpty,
              "What can't be let through isn't offered, and it is said why")
        // The window hands on what the pages reached: sites by name, a device, and nothing of this Mac's.
        for address in ["https://www.example.org/a", "https://www.example.org/b", "https://WWW.example.org./c", "http://192.168.1.50:8080/", "http://nas.local/", "http://localhost:5173/", "http://127.0.0.1:80/", "http://[::1]:3000/", "about:blank", "data:text/plain,a", "blob:https://b.example/1"] {
            if let url = URL(string: address) { state.browsers.went?(id, BrowserVisit(url: url, page: "t1 1")) }
        }
        let summary = state.network.summary(id)
        check(state.network.visits[id]?.map(\.address) == ["www.example.org:443", "192.168.1.50:8080", "nas.local:80"] && summary.pane == 1 && summary.paneNear == 2 && summary.hosts == 0 && NetworkAnswer(summary, blocked: false).title == "1 site was reached",
              "What the browser reached is known of the chat, apart from its programs: \(state.network.visits[id]?.map(\.address) ?? [])")
        state.network.refuses = { $0 == "models.example" }
        check(offers(.init(host: "models.example")).asks.isEmpty && offers(.init(host: "models.example")).why?.contains("cloud model") == true, "Nor is where a cloud model runs")

        state.allowInBrowser(["fonts.googleapis.com", "fonts.gstatic.com"], in: chat, always: false, shares: true)
        let passes = state.network.list(id).passes
        check(Set(passes.keys) == ["fonts.googleapis.com", "fonts.gstatic.com"] && passes.values.allSatisfy { $0 == SitePass(browser: true, shares: true) }, "Both are let through, for the browser: \(passes)")
        check(state.browsers.passes[id] == ["fonts.googleapis.com", "fonts.gstatic.com"] && !state.browsers.barred(id, URL(string: "https://fonts.gstatic.com/s/m.woff2")!), "And the browser has them")
        check(["fonts.googleapis.com", "fonts.gstatic.com"].allSatisfy { host in NetAllowance.both(host).allSatisfy { !state.network.lets(id, $0) } }, "Neither the harness nor its commands get there by this")
        check(offers(google).asks == [["fonts.googleapis.com"]], "What is let through already isn't asked for again")
        state.network.arrange(id) { $0.set("example.org", on: false) }
        check(offers(.init(host: "cdn.example.org")).asks.isEmpty && offers(.init(host: "cdn.example.org")).why == "You blocked example.org, with everything under it.", "What the person blocked stays theirs")
        state.allowInBrowser(["cdn.example.org"], in: chat, always: true, shares: false)
        check(state.network.list(id).passes["cdn.example.org"] == nil, "And no other way around it")
        state.allowInBrowser(["www.pictures.example"], in: chat, always: true, shares: false)
        check(state.networks.of(project.path).network.list.first { $0.name == "pictures.example" }?.pass == SitePass(browser: true) && state.network.list(id).given.contains("pictures.example"), "Always is the project's: \(state.networks.of(project.path).network.list)")
        let gateway = OpenChat.still(folder: project.path, model: "m", tool: "hermes", phase: .running)
        check(state.offers([google], in: gateway).asks.isEmpty && state.offers([google], in: gateway).why != nil, "Where single sites can't be allowed the line says so")
    }

    /// The question is the person's: both names are tried, the worst word counts, and a key of the agent's answers nothing.
    private static func missingAnswer() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 260), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        // No check shows a window: the question counts as on show over it.
        let look = PopoverEscape.look
        defer { PopoverEscape.look = look }
        PopoverEscape.look = { ($0 === window, nil) }
        var tried: [String] = [], allowed: [String] = []
        func ask(_ word: @escaping (String) -> NetTry) {
            (tried, allowed) = ([], [])
            window.contentView = NSHostingView(rootView: NetQuestion(site: "fonts.googleapis.com", others: ["fonts.gstatic.com"], browser: true, whom: [], harness: "Claude Code", project: "coffee-store",
                                                                     tryOut: { tried.append($0); return word($0) }, allow: { allowed.append("\($0) \($1)") }, close: {}))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        func key() -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = BrowserWebView(frame: .zero, configuration: configuration)
        ask { _ in .fine }
        try await Task.sleep(for: .milliseconds(1000))
        let agents = key()
        SyntheticInput.note(agents, from: web)
        let taken = QuestionKeys.takes(agents, in: window)
        try await Task.sleep(for: .milliseconds(300))
        check(!taken && tried.isEmpty && allowed.isEmpty, "Return that the agent pressed in the page answers no question: \(taken), \(tried), \(allowed)")
        let mine = QuestionKeys.takes(key(), in: window)
        check(await until { allowed == ["chat false"] } && mine && tried == ["fonts.googleapis.com", "fonts.gstatic.com"], "The person's does, and both names are tried before: \(mine), \(tried), \(allowed)")
        ask { $0 == "fonts.gstatic.com" ? .shares : .fine }
        try await Task.sleep(for: .milliseconds(1000))
        _ = QuestionKeys.takes(key(), in: window)
        try await Task.sleep(for: .milliseconds(500))
        check(allowed.isEmpty && tried.count == 2, "When one of the two shares its provider the person decides once more: \(tried), \(allowed)")
        window.contentView = nil
    }
}
