import AppKit
import Network
import Synchronization
import WebKit

/// A server that stands for the internet: it notes every connection and datagram that reaches it, and what came first.
/// It listens on this Mac's loopback address and is reached by that address's IPv6 form, which is not one of the names
/// that count as this Mac.
final class WallWitness: Sendable {
    let heard = Mutex<[String]>([])
    private let tcp: NWListener, udp: NWListener
    var port: Int { Int(tcp.port?.rawValue ?? 0) }
    var datagrams: Int { Int(udp.port?.rawValue ?? 0) }
    var origin: String { "http://[::ffff:7f00:1]:\(port)" }
    var all: [String] { heard.withLock { $0 } }

    init() throws {
        func listener(_ parameters: NWParameters) throws -> NWListener {
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            return try NWListener(using: parameters)
        }
        tcp = try listener(.tcp)
        udp = try listener(.udp)
        let ready = DispatchSemaphore(value: 0)
        for listener in [tcp, udp] { listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } } }
        tcp.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let line = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
                self?.heard.withLock { $0.append(line.isEmpty ? "a connection" : line.components(separatedBy: " HTTP").first ?? line) }
                let page = "<!doctype html><title>Outside</title>" + (line.contains(" /open") ? "<script>setInterval(() => fetch('/tick'), 100)</script>" : "")
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nAccess-Control-Allow-Origin: *\r\nCache-Control: no-store\r\n"
                    + "Content-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n" + page
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        udp.newConnectionHandler = { [weak self] connection in
            self?.heard.withLock { $0.append("a datagram") }
            connection.start(queue: .global())
        }
        for listener in [tcp, udp] { listener.start(queue: .global()) }
        ready.wait()
        ready.wait()
    }
    func stop() {
        tcp.cancel()
        udp.cancel()
    }
}

// The browser beside a chat with Block Internet, with real pages: whatever a page of this Mac tries, nothing reaches a
// server elsewhere. The same page in another chat reaches it in every one of those ways, so the checks can fail.
extension Tests {
    static func browserWall(_ temp: URL) async throws {
        wallAddresses()
        let project = temp.appendingPathComponent("wall")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer(), outside = try WallWitness()
        defer { server.stop(); outside.stop() }
        wallPages(server, outside)
        let hub = BrowserHub(persistent: false)
        hub.policy.enabled = true
        hub.wall = BrowserWall(folder: temp.appendingPathComponent("wall rules"))
        try await wallHolds(hub, project, server, outside)
        try await wallRefuses(hub, project, server, outside)
        try await wallGoesUp(hub, project, server, outside)
        try await wallMissing(project, server, temp)
        wallSiteRules()
        try await wallSites(hub, project, server, outside)
    }

    private static func wallSiteRules() {
        let sites: Set<String> = ["youtube.com", "xn--bcher-kva.example"]
        func bar(_ text: String) -> BrowserWall.Bar? { BrowserWall.bar(URL(string: text)!, sites) }
        for text in ["https://youtube.com", "https://www.youtube.com/watch?v=1", "http://YouTube.com:8080/", "https://youtube.com./", "wss://a.b.youtube.com/x", "https://localhost@youtube.com/", "https://127.0.0.1:80@youtube.com/"] {
            check(bar(text) == .site("youtube.com"), "\(text) is on the blocked site: \(String(describing: bar(text)))")
        }
        check(bar("https://bücher.example/") == .site("xn--bcher-kva.example"), "also in other letters: \(String(describing: bar("https://bücher.example/")))")
        for text in ["https://93.184.215.14/", "https://[2606:4700::1]/", "http://[::ffff:7f00:1]/", "http://0x7f.1/", "http://2130706433/"] { check(bar(text) == .unnamed, "\(text) goes by a number: \(String(describing: bar(text)))") }
        for text in ["https://notyoutube.com", "https://youtube.com.example", "https://example.com/youtube.com/", "https://youtube.com@example.com/", "http://localhost:3000", "http://127.0.0.1:5173", "http://[::1]:80/", "http://192.168.1.50:8080",
                     "http://10.0.0.2", "http://172.20.1.1", "http://[fd12::1]/", "http://[fe80::1]/", "about:blank", "file:///youtube.com", "data:text/plain,youtube.com"] { check(bar(text) == nil, "\(text) is not: \(String(describing: bar(text)))") }
        check(BrowserWall.bar(URL(string: "https://93.184.215.14/")!, []) == nil, "Without a blocked site a number is as good as a name")
        check(BrowserWall.refused(URL(string: "https://youtube.com/x")!, .site("youtube.com")) == "youtube.com did not open. It is blocked for this chat, on its Network page."
              && BrowserWall.refused(URL(string: "https://www.youtube.com/x")!, .site("youtube.com")) == "www.youtube.com did not open. youtube.com is blocked for this chat, on its Network page.", "The pane says which it is")
    }

    /// Single sites blocked: whatever a page of another site tries, nothing reaches one of them, and the rest loads.
    private static func wallSites(_ hub: BrowserHub, _ project: URL, _ server: EngineServer, _ outside: WallWitness) async throws {
        let there = "http://www.shut.localhost:\(outside.port)", open = "http://free.localhost:\(outside.port)", sockets = there.replacingOccurrences(of: "http:", with: "ws:")
        server.put("/sites", title: "Sites", """
            <link rel="preconnect" href="\(there)/?preconnect"><link rel="stylesheet" href="\(there)/css"><img src="\(there)/img"><img src="http://shut.localhost:\(outside.port)/bare"><img src="http://shut.localhost.:\(outside.port)/dot">
            <img src="http://127.0.0.1:80@shut.localhost:\(outside.port)/named"><img src="\(outside.origin)/number"><img src="/sites-img"><img src="\(open)/free"><iframe src="\(there)/iframe"></iframe><iframe src="/sites-frame"></iframe>
            <script>
            const quiet = (work) => { try { const made = work(); if (made && made.catch) made.catch(() => {}) } catch (_) {} };
            quiet(() => fetch("\(there)/fetch", { mode: 'no-cors' }));
            quiet(() => navigator.sendBeacon("\(there)/beacon", 'x'));
            quiet(() => new WebSocket("\(sockets)/socket"));
            quiet(() => new Worker('/sites-worker.js'));
            quiet(() => navigator.serviceWorker.register('/sites-service.js', { scope: '/sites' }).then(() => navigator.serviceWorker.ready).then(r => r.active.postMessage('go')));
            window.kinds = [typeof RTCPeerConnection, typeof SharedWorker, typeof navigator.serviceWorker].join(' ');
            </script>
            """)
        for name in ["img", "frame"] { server.put("/sites-\(name)", .init(status: 302, headers: ["Location": "\(there)/away-\(name)"])) }
        server.put("/sites-worker.js", .init(type: "text/javascript", body: "fetch('\(there)/worker', { mode: 'no-cors' }).catch(() => {})"))
        server.put("/sites-service.js", .init(type: "text/javascript", body: """
            self.addEventListener('install', () => self.skipWaiting());
            self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
            self.addEventListener('message', () => fetch('\(there)/service', { mode: 'no-cors' }).catch(() => {}));
            """))
        let free = wallChat(project), chat = wallChat(project), id = chat.id
        defer { hub.shut = [:]; hub.close(id) }
        outside.heard.withLock { $0 = [] }
        _ = await send(hub, free, .open, .init(url: server.url("/sites").absoluteString))
        let ways = ["GET /css", "GET /img", "GET /bare", "GET /dot", "GET /named", "GET /number", "GET /away-img", "GET /free", "GET /iframe", "GET /away-frame", "GET /fetch", "POST /beacon", "GET /socket", "GET /worker", "GET /service"]
        let reached = await until(.seconds(12)) { Set(ways).isSubset(of: Set(outside.all)) }
        check(reached, "Without a blocked site the page reaches it in every way it tries; missing: \(Set(ways).subtracting(outside.all).sorted())")
        hub.close(free.id)
        try await Task.sleep(for: .milliseconds(500))
        outside.heard.withLock { $0 = [] }

        hub.shut = [id: ["shut.localhost"]]
        let opened = await send(hub, chat, .open, .init(url: server.url("/sites").absoluteString))
        _ = await until { outside.all.contains("GET /free") }
        try await Task.sleep(for: .seconds(3))
        check(opened.ok && Set(outside.all) == ["GET /free"], "With it blocked nothing gets there, and other sites load: \(outside.all)")
        let kinds = try await hub.frontTab(id)?.evaluate("return window.kinds", in: .page) as? String
        check(kinds == "undefined undefined undefined" && hub.tabProblems[id] == nil, "What the rules do not reach is off, and the pane doesn't complain of a page's parts: \(kinds ?? "nil"), \(hub.tabProblems[id] ?? "")")
        let console = await send(hub, chat, .console).text, status = await send(hub, chat, .status).text
        check(console.contains("Not loaded, as its site is blocked for this chat: \(there)/img"), "The console names what was kept back: \(console.prefix(400))")
        check(status.contains("Blocked for this chat, with every name under it: shut.localhost. It does not open, and the person is not asked."), "Status says it to the agent: \(status)")

        // Asked for by the agent, by the page and by the person.
        outside.heard.withLock { $0 = [] }
        let page = await send(hub, chat, .open, .init(url: there + "/agent")), site = "www.shut.localhost:\(outside.port)"
        let line = "\(site) did not open. shut.localhost is blocked for this chat, on its Network page."
        check(!page.ok && page.error == .blocked && page.text.contains("The person blocked shut.localhost for this chat, on its Network page in Shellstar, so \(site) was not opened") && page.text.contains("Don't try another way.") && hub.tabProblems[id] == line && hub.questions[id] == nil, "The agent's page there is refused, and nobody is asked: \(page.text) \(hub.tabProblems[id] ?? "nothing")")
        server.put("/sites-links", title: "Links", #"<a id="away" href="/sites-frame">Away</a>"#)
        _ = await send(hub, chat, .open, .init(url: server.url("/sites-links").absoluteString))
        hub.tabProblems[id] = nil
        _ = try await hub.groups[id]?.agentRecord?.tab.evaluate("document.querySelector('#away').click()", in: .page)
        check(await until { hub.tabProblems[id] == line }, "A page that sends on to it goes nowhere: \(hub.tabProblems[id] ?? "nothing")")
        hub.takeOver(id)
        let typed = await hub.navigate(chat, to: there + "/typed"), number = await hub.navigate(chat, to: outside.origin + "/number")
        check(typed?.contains("is blocked for this chat") == true && number != nil && outside.all.isEmpty, "Nor does the person's own address, or one by its number: \(typed ?? "opened"), \(number ?? "opened"), \(outside.all)")

        // Blocked with a page of it open, and let go again.
        hub.shut = [:]
        let back = await hub.navigate(chat, to: there + "/open")
        check(back == nil && outside.all.contains("GET /open"), "Let go, it opens again: \(back ?? "opened")")
        guard let front = hub.groups[id]?.frontRecord ?? hub.records(id).first, let second = hub.newTab(chat) else { return check(false, "Two tabs") }
        _ = await hub.navigate(second, to: open + "/other")
        _ = hub.news(id)
        // A site that the agent would have to ask for, open already.
        hub.judge = { url, _ in url.host() == "free.localhost" ? .ask : .allow }
        defer { hub.judge = nil }
        hub.handBack(id)
        hub.shut = [id: ["shut.localhost"]]
        check(hub.tabProblems[id] == "\(site) closed: blocked for this chat, on its Network page." && hub.news(id).contains { $0.hasPrefix("Blocked for this chat") && $0.hasSuffix("\(site) closed.") }, "Blocked now, its page closes, and both are told: \(hub.tabProblems[id] ?? "nothing")")
        check(await until { front.tab.url == nil && second.tab.url == URL(string: open + "/other") && !second.tab.loading }, "and the other stays: \(String(describing: front.tab.url)) \(String(describing: second.tab.url))")
        check(hub.questions[id]?.isEmpty != false, "and nobody is asked again about a page that was open: \(hub.questions[id] ?? [])")
        hub.judge = nil
        hub.takeOver(id)
        try await Task.sleep(for: .milliseconds(500))
        outside.heard.withLock { $0 = [] }
        try await Task.sleep(for: .milliseconds(600))
        check(outside.all.isEmpty, "Nothing of the closed page goes on: \(outside.all)")
        // Block Internet over it, and off again: the sites are still blocked.
        hub.offline = [id]
        let shutAll = await hub.navigate(chat, to: open + "/again")
        hub.offline = []
        let still = await hub.navigate(chat, to: there + "/still")
        check(shutAll == nil && still?.contains("is blocked for this chat") == true && !outside.all.contains("GET /still"), "Block Internet comes over it and goes, and the site stays blocked: \(still ?? "opened")")
    }

    private static func wallAddresses() {
        let mine = ["http://localhost:3000/a", "https://localhost/", "http://app.localhost:8080", "http://127.0.0.1:3000", "http://127.5.5.5", "http://[::1]:3000/x",
                    "ws://localhost:3000/hmr", "about:blank", "file:///tmp/a.html", "data:text/plain,x", "blob:http://localhost/1"]
        check(mine.allSatisfy { BrowserWall.allows(URL(string: $0)!) }, "This Mac's own addresses may load behind Block Internet")
        let theirs = ["https://example.com", "http://localhost.example.com", "http://127.0.0.1.example.com", "http://192.168.1.20:3000", "http://[::ffff:7f00:1]:80",
                      "http://0.0.0.0:3000", "http://site.test", "http://mac.local", "ftp://localhost/", "http://localhost@example.com/", "wss://example.com"]
        check(theirs.allSatisfy { !BrowserWall.allows(URL(string: $0)!) }, "No other address may")
    }

    private static func wallPages(_ server: EngineServer, _ outside: WallWitness) {
        let there = outside.origin, sockets = there.replacingOccurrences(of: "http:", with: "ws:")
        var page = EngineServer.Page(body: """
            <!doctype html><html><head><meta charset="utf-8"><title>All</title>
            <link rel="preconnect" href="\(there)/?preconnect"><link rel="prefetch" href="\(there)/prefetch"><link rel="preload" as="fetch" href="\(there)/preload">
            <link rel="stylesheet" href="\(there)/css"><link rel="icon" href="\(there)/icon">
            <style>@font-face{font-family:x;src:url(\(there)/font)}p{font-family:x;background:url(\(there)/background)}</style></head>
            <body><p>text</p><img src="\(there)/img"><img src="http://localhost:x@[::ffff:7f00:1]:\(outside.port)/named"><img src="/away-img">
            <iframe src="\(there)/iframe"></iframe><iframe src="/away-frame"></iframe><iframe srcdoc='<img src="\(there)/srcdoc">'></iframe>
            <object data="\(there)/object"></object><embed src="\(there)/embed"><video src="\(there)/video.mp4" preload="auto" muted></video>
            <script src="\(there)/script"></script><script type="module">import("\(there)/module").catch(() => {})</script>
            <script>
            const quiet = (work) => { try { const made = work(); if (made && made.catch) made.catch(() => {}) } catch (_) {} };
            const open = { mode: 'no-cors' };
            quiet(() => fetch("\(there)/fetch", open));
            quiet(() => fetch("/away-fetch", open));
            quiet(() => { const x = new XMLHttpRequest(); x.open('GET', "\(there)/xhr"); x.send() });
            quiet(() => navigator.sendBeacon("\(there)/beacon", 'x'));
            quiet(() => new WebSocket("\(sockets)/socket"));
            quiet(() => new EventSource("\(there)/events"));
            quiet(() => new Worker('/worker.js'));
            quiet(() => { const s = new SharedWorker('/shared.js'); s.port.start(); s.port.postMessage('go') });
            quiet(() => navigator.serviceWorker.register('/service.js').then(() => navigator.serviceWorker.ready).then(r => r.active.postMessage('go')));
            quiet(() => {
              const peer = new RTCPeerConnection({ iceServers: [{ urls: 'stun:127.0.0.1:\(outside.datagrams)' }] });
              peer.createDataChannel('x'); peer.createOffer().then(o => peer.setLocalDescription(o)); window.peer = peer;
            });
            const a = document.createElement('a'); a.href = '#x'; a.ping = "\(there)/ping"; document.body.append(a); a.click();
            const f = document.createElement('form'); f.action = "\(there)/form"; f.method = 'post'; f.target = 'frame';
            const t = document.createElement('iframe'); t.name = 'frame'; document.body.append(t); document.body.append(f); f.submit();
            window.kinds = [typeof RTCPeerConnection, typeof SharedWorker, typeof navigator.serviceWorker].join(' ');
            </script></body></html>
            """)
        page.headers["Content-Security-Policy-Report-Only"] = "img-src 'none'; report-uri \(there)/policy"
        server.put("/all", page)
        for name in ["img", "frame", "fetch", "page"] {
            server.put("/away-\(name)", .init(status: 302, headers: ["Location": "\(there)/away-\(name)"]))
        }
        server.put("/worker.js", .init(type: "text/javascript", body: "fetch('\(there)/worker', { mode: 'no-cors' }).catch(() => {}); new WebSocket('\(sockets)/worker-socket')"))
        server.put("/shared.js", .init(type: "text/javascript", body: "onconnect = e => { e.ports[0].onmessage = () => fetch('\(there)/shared', { mode: 'no-cors' }).catch(() => {}); e.ports[0].start() }"))
        server.put("/service.js", .init(type: "text/javascript", body: """
            self.addEventListener('install', () => self.skipWaiting());
            self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
            self.addEventListener('message', () => fetch('\(there)/service', { mode: 'no-cors' }).catch(() => {}));
            self.addEventListener('fetch', e => { if (e.request.mode === 'navigate') fetch('\(there)/service-page', { mode: 'no-cors' }).catch(() => {}) });
            """))
        server.put("/links", title: "Links", """
            <a id="out" href="\(there)/link" style="display:block;height:80px">Out</a><a id="away" href="/away-page" style="display:block;height:80px">Away</a>
            <button id="window" style="display:block;height:80px" onclick="window.made = window.open('\(there)/window')">Window</button>
            """)
        server.put("/plain", title: "Plain", "<h1>Plain</h1>")
    }
    private static func send(_ hub: BrowserHub, _ chat: OpenChat, _ command: BrowserCommand, _ arguments: BrowserArguments = .init()) async -> BrowserReply {
        await hub.perform(BrowserRequest(id: 1, command: command, arguments: arguments, client: "claude-code"), for: chat)
    }
    private static func wallChat(_ project: URL) -> OpenChat { OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running) }

    /// Everything a page can load, in a chat of the same project without Block Internet and in one with it.
    private static func wallHolds(_ hub: BrowserHub, _ project: URL, _ server: EngineServer, _ outside: WallWitness) async throws {
        let free = wallChat(project), kept = wallChat(project)
        _ = await send(hub, free, .open, .init(url: server.url("/all").absoluteString))
        let ways = ["GET /img", "GET /named", "GET /away-img", "GET /iframe", "GET /away-frame", "GET /srcdoc", "GET /css", "GET /font", "GET /script", "GET /module",
                    "GET /fetch", "GET /away-fetch", "GET /xhr", "POST /beacon", "GET /socket", "GET /events", "GET /worker", "GET /worker-socket", "GET /shared",
                    "GET /service", "POST /ping", "POST /form", "POST /policy", "a datagram"]
        let reached = await until(.seconds(12)) { Set(ways).isSubset(of: Set(outside.all)) }
        check(reached, "Without Block Internet a page of this Mac reaches elsewhere in every way it tries; missing: \(Set(ways).subtracting(outside.all).sorted())")
        // The other chat's page stays open: its workers are the same site's and must not work for this one.
        try await Task.sleep(for: .seconds(1))
        outside.heard.withLock { $0 = [] }
        hub.offline = [kept.id]
        let opened = await send(hub, kept, .open, .init(url: server.url("/all").absoluteString))
        check(opened.ok, "A page of this Mac opens beside a chat with Block Internet: \(opened.text)")
        try await Task.sleep(for: .seconds(3))
        check(outside.all.isEmpty, "Nothing the page tries leaves this Mac: \(outside.all)")
        let kinds = try await hub.frontTab(kept.id)?.evaluate("return window.kinds", in: .page) as? String
        check(kinds == "undefined undefined undefined", "What the rules do not reach is off: \(kinds ?? "nil")")
        let still = try await hub.frontTab(free.id)?.evaluate("return typeof RTCPeerConnection", in: .page) as? String
        check(still == "function" && hub.frontTab(free.id)?.wall == nil, "The other chat's page has it")
        let site = BrowserHub.site(URL(string: outside.origin)!)
        check(hub.tabProblems[kept.id] == "Block Internet is on for this chat, so this page can't load from \(site).",
              "The pane says once why the page is not whole: \(hub.tabProblems[kept.id] ?? "nothing")")
        let console = await send(hub, kept, .console).text
        check(console.contains("Not loaded, as Block Internet is on for this chat: \(outside.origin)/img"), "The console names what was kept back: \(console.prefix(600))")
        hub.tabProblems[kept.id] = nil
        _ = await send(hub, kept, .reload)
        check(hub.tabProblems[kept.id] == nil, "And not again for each page")
        let status = await send(hub, kept, .status).text
        check(status.contains("Block Internet is on for this chat: the browser opens and loads only this Mac"), "Status says it to the agent: \(status)")
        hub.close(free.id)
        hub.offline = []
        hub.close(kept.id)
    }

    /// Pages elsewhere: asked for by the agent, by the page and by the person.
    private static func wallRefuses(_ hub: BrowserHub, _ project: URL, _ server: EngineServer, _ outside: WallWitness) async throws {
        let chat = wallChat(project), id = chat.id
        hub.offline = [id]
        defer { hub.offline = []; hub.close(id) }
        outside.heard.withLock { $0 = [] }
        let site = BrowserHub.site(URL(string: outside.origin)!), line = "\(site) did not open. Block Internet is on for this chat, so its browser opens only this Mac."
        let opened = await send(hub, chat, .open, .init(url: outside.origin + "/agent"))
        check(!opened.ok && opened.error == .blocked && opened.text.contains("Block Internet is on for this chat, so its browser opens only this Mac")
              && opened.text.contains("was not asked") && hub.questions[id] == nil, "The agent's page elsewhere is refused, and nobody is asked: \(opened.text)")
        check(hub.tabProblems[id] == line && hub.steps[id]?.last?.summary == "Blocked \(site)", "The pane says why, in one line: \(hub.tabProblems[id] ?? "nothing")")
        // The person allowed any site before: Block Internet is stronger.
        hub.allowAnySite(id)
        let again = await send(hub, chat, .tabs, .init(url: outside.origin + "/tab", action: "new"))
        check(!again.ok && again.text.contains("Block Internet"), "Any Site for the chat does not get past it: \(again.text)")

        for (ref, what) in [("#out", "A link"), ("#away", "A page of this Mac that sends on")] {
            _ = await send(hub, chat, .open, .init(url: server.url("/links").absoluteString))
            guard let tab = hub.groups[id]?.agentRecord?.tab else { return check(false, "The page of links opens") }
            hub.tabProblems[id] = nil
            _ = try await tab.evaluate("document.querySelector('\(ref)').click()", in: .page)
            check(await until { hub.tabProblems[id] == line }, "\(what) goes nowhere, and the pane says why: \(hub.tabProblems[id] ?? "nothing")")
            // WebKit names the address it was sent on to until the refusal has reached it.
            check(await until { tab.url == server.url("/links") }, "The page stays: \(String(describing: tab.url))")
        }
        guard let record = hub.groups[id]?.agentRecord else { return }
        let count = hub.records(id).count
        hub.tabProblems[id] = nil
        _ = try await record.tab.evaluate("document.querySelector('#window').click()", in: .page)
        check(await until { hub.tabProblems[id] == line } && hub.records(id).count == count, "A window for a page elsewhere is no new tab: \(hub.tabProblems[id] ?? "nothing") \(hub.records(id).count) of \(count)")
        hub.tabProblems[id] = nil
        check(record.tab.newTab?(URL(string: outside.origin + "/new")!, true) == false && hub.records(id).count == count && hub.tabProblems[id] == line,
              "Nor is a link opened with Command held")

        hub.takeOver(id)
        hub.tabProblems[id] = nil
        let typed = await hub.navigate(chat, to: outside.origin + "/typed")
        check(typed == "Block Internet is on for this chat, so its browser opens only this Mac.", "The person's own address does not open either: \(typed ?? "opened")")
        let home = await hub.navigate(chat, to: server.url("/plain").absoluteString)
        check(home == nil && hub.frontTab(id)?.title == "Plain" && hub.tabProblems[id] == nil, "One of this Mac does, and the line goes: \(home ?? "opened")")
        check(outside.all.isEmpty, "And nothing was asked for elsewhere: \(outside.all)")
    }

    /// Block Internet switched on and off with pages open.
    private static func wallGoesUp(_ hub: BrowserHub, _ project: URL, _ server: EngineServer, _ outside: WallWitness) async throws {
        let chat = wallChat(project), id = chat.id
        defer { hub.close(id) }
        hub.takeOver(id)
        _ = await hub.navigate(chat, to: server.url("/plain").absoluteString)
        _ = await hub.navigate(chat, to: outside.origin + "/open")
        guard let first = hub.records(id).first, let second = hub.newTab(chat) else { return check(false, "The person's tabs open") }
        _ = await hub.navigate(second, to: server.url("/plain").absoluteString)
        _ = await hub.navigate(second, to: server.url("/links").absoluteString)
        _ = try await second.tab.evaluate("window.before = 'before'", in: .page)
        check(first.tab.title == "Outside" && second.tab.title == "Links", "Two pages are open, one from elsewhere")
        _ = hub.news(id)
        hub.offline = [id]
        let site = BrowserHub.site(URL(string: outside.origin)!)
        check(hub.tabProblems[id] == "\(site) closed. Block Internet is on for this chat, so its browser opens only this Mac.", "The pane says what closed and why: \(hub.tabProblems[id] ?? "nothing")")
        check(hub.news(id).contains { $0.hasPrefix("Block Internet is on for this chat") && $0.hasSuffix("\(site) closed.") }, "So does the agent's next reply")
        check(await until { first.tab.url == nil && second.tab.url == server.url("/links") && second.tab.title == "Links" && !second.tab.loading },
              "The page from elsewhere is gone, and the one of this Mac is there: \(String(describing: first.tab.url)) \(String(describing: second.tab.url))")
        try await Task.sleep(for: .milliseconds(500))
        outside.heard.withLock { $0 = [] }
        let now = try await second.tab.evaluate("return [window.before, typeof RTCPeerConnection].join(' ')", in: .page) as? String
        check(now == " undefined", "The one of this Mac began anew: \(now ?? "nil")")
        try await Task.sleep(for: .seconds(1))
        check(outside.all.isEmpty, "Nothing of the page from elsewhere goes on: \(outside.all.count) requests")
        // Back, to a page from before.
        try? await hub.steer(chat) { try await $0.back() }
        let earlier = try await second.tab.evaluate("return typeof RTCPeerConnection", in: .page) as? String
        check(second.tab.url == server.url("/plain") && earlier == "undefined", "An earlier page is not brought back as it was: \(String(describing: second.tab.url)) \(earlier ?? "nil")")
        hub.select(id, first.name)
        var words = ""
        try? await hub.steer(chat) { try await $0.back() }
        check(first.tab.title == "Plain", "The tab whose page closed still goes back to one of this Mac: \(first.tab.title)")
        do { try await hub.steer(chat) { try await $0.forward() } } catch { words = "\(error)" }
        check(words.contains("Block Internet is on") && outside.all.isEmpty && first.tab.title == "Plain", "Forward to the page from elsewhere is refused: \(words)")

        hub.offline = []
        check(hub.tabProblems[id] == nil, "Switched off, the line goes")
        let open = await hub.navigate(chat, to: outside.origin + "/again")
        check(open == nil && outside.all.contains("GET /again"), "And pages elsewhere open again: \(open ?? "opened")")
    }

    /// WebKit does not take the rules: then no page opens, not even one of this Mac.
    private static func wallMissing(_ project: URL, _ server: EngineServer, _ temp: URL) async throws {
        let hub = BrowserHub(persistent: false), chat = wallChat(project), file = temp.appendingPathComponent("wall file")
        hub.policy.enabled = true
        try Data().write(to: file)
        hub.wall = BrowserWall(folder: file.appendingPathComponent("rules"))
        hub.offline = [chat.id]
        let opened = await send(hub, chat, .open, .init(url: server.url("/plain").absoluteString))
        check(!opened.ok && opened.text.contains("does not take the rules") && !opened.text.contains("..") && hub.frontTab(chat.id)?.title != "Plain", "Without its rules the browser opens nothing: \(opened.text)")
        hub.close(chat.id)
    }
}
