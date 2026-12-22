import AppKit
import Synchronization
import WebKit

// What the person opens themselves: a slow page is waited for, one that does not open says why, and an address that a
// program or the model only names opens nothing until something answers there.
extension Tests {
    static func browserPerson(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("person")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Home", "<h1>Home</h1>")
        server.put("/slow", EngineServer.Page(body: "<title>First compile</title>done", delay: 2.5))
        server.put("/never", EngineServer.Page(body: "<title>Busy</title><img src=\"/picture\">done"))
        server.put("/picture", EngineServer.Page(type: "image/png", delay: 30))
        try await personWaits(project, server)
        try await personReads(project, server)
        try await personClicks(project, server)
        try await personLinks(project, server, temp)
        try await personFirstCompile(project, server)
        try await serversThatRun(project, server, temp)
        try await serversInTheChatView(project)
    }
    private static func personChat(_ project: URL) -> OpenChat { OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running) }
    private static func freePort() throws -> Int {
        let port = try BenchProxy.listen()
        close(port.fd)
        return port.port
    }

    private static func personWaits(_ project: URL, _ server: EngineServer) async throws {
        let hub = BrowserHub(persistent: false), chat = personChat(project)
        hub.policy.enabled = true
        defer { hub.close(chat.id) }
        var stopped: Error?
        let agents = hub.agentTab(chat)
        do { try await agents.page.open(server.url("/slow"), timeout: .seconds(1)) } catch { stopped = error }
        let still = await until { !agents.tab.webView.isLoading }
        check(stopped is BrowserError && still && agents.page.title != "First compile", "An agent's page that takes too long is stopped at its limit: \(String(describing: stopped))")
        stopped = nil
        do { try await hub.steer(chat) { try await $0.open(server.url("/slow"), timeout: .seconds(1)) } } catch { stopped = error }
        check(stopped == nil && hub.frontTab(chat.id)?.title == "First compile", "The person's own is waited for: \(String(describing: stopped))")
        let begun = ContinuousClock.now
        try await hub.steer(chat) { try await $0.open(server.url("/never"), timeout: .seconds(1)) }
        check(ContinuousClock.now - begun < .seconds(6) && hub.frontTab(chat.id)?.title == "Busy" && agents.personal == 0,
              "Once it has come, what loads after it does not count as the person's step for long: \(ContinuousClock.now - begun)")
        check(BrowserTab.patience == .seconds(300), "It is given five minutes")
        agents.personal = 1
        agents.acting = 1
        check(!agents.isPersonal, "What the agent does in the tab meanwhile is not the person's step")
        agents.acting = 0
        check(agents.isPersonal, "Without it, it is")
        agents.personal = 0
        // Reload in a tab's menu: beyond this Mac it asks nobody either.
        let asked = Mutex(0)
        hub.judge = { _, _ in asked.withLock { $0 += 1 }; return .ask }
        let before = agents.page.generation
        hub.reload(chat.id, agents.name)
        check(await until { agents.page.generation > before } && hub.questions[chat.id] == nil && asked.withLock { $0 } == 0, "Reload in a tab's menu is the person's own step: no question")
    }

    private static func personReads(_ project: URL, _ server: EngineServer) async throws {
        let hub = BrowserHub(persistent: false), chat = personChat(project), id = chat.id
        hub.policy.enabled = true
        defer { hub.close(id) }
        let port = try freePort(), dead = URL(string: "http://localhost:\(port)/")!
        let words = "localhost:\(port) did not open. Could not connect to the server."
        _ = hub.devServer(chat, url: dead, source: .link)
        check(await until { hub.tabProblems[id] == words }, "A link in the chat to a server that is not there says so in the pane: \(hub.tabProblems[id] ?? "nothing")")
        check(await hub.navigate(chat, to: server.url("/").absoluteString) == nil && hub.tabProblems[id] == nil, "The line goes with the next page")
        guard let tab = hub.frontTab(id) else { return check(false, "The page opens") }
        check(tab.newTab?(dead, false) == true, "A ⌘-click opens a tab")
        check(await until { hub.tabProblems[id] == words }, "And says when its page did not open: \(hub.tabProblems[id] ?? "nothing")")
        hub.tabProblems[id] = nil
        hub.offers[id] = dead
        hub.openOffer(chat)
        check(await until { hub.tabProblems[id] == words }, "So does an offer whose server has gone meanwhile: \(hub.tabProblems[id] ?? "nothing")")

        // Reopen Closed Tab, once with its history and once by its address.
        let other = try EngineServer()
        other.put("/", title: "Other", "<h1>Other</h1>")
        let there = other.url("/"), site = BrowserHub.site(there)
        guard let second = hub.newTab(chat) else { return check(false, "A tab opens") }
        check(await hub.navigate(second, to: there.absoluteString) == nil, "Another server's page opens")
        hub.closeTab(id, second.name)
        other.stop()
        try await Task.sleep(for: .milliseconds(200))
        hub.reopenClosedTab(chat)
        check(await until { hub.tabProblems[id]?.hasPrefix("\(site) did not open. ") == true }, "Reopen Closed Tab says it too: \(hub.tabProblems[id] ?? "nothing")")
        // The question that another took the place of was not left unanswered for two minutes.
        let gone = BrowserHub.Refusal(serial: 1, url: URL(string: "https://a.example")!, site: "a.example", reason: .superseded, project: "", patience: .seconds(120))
        check(!gone.words(.init("claude-code"), own: true).contains("2 minutes") && gone.words(.init("claude-code"), own: true).contains("Another page took the place"),
              "The agent hears that another page took the question's place")
    }

    /// Words name a server; the pane opens or offers only one that answers.
    /// A link in the page itself that leads nowhere: WebKit leaves the page as it is, or a new tab empty, and says nothing.
    private static func personClicks(_ project: URL, _ server: EngineServer) async throws {
        let hub = BrowserHub(persistent: false), chat = personChat(project), id = chat.id, port = try freePort()
        hub.policy.enabled = true
        defer { hub.close(id) }
        server.put("/links", title: "Links", "<a id=dead href='http://localhost:\(port)/a'>Dead</a> <a id=blank target=_blank href='http://localhost:\(port)/b'>Blank</a> <a id=good href='/'>Good</a>")
        check(await hub.navigate(chat, to: server.url("/links").absoluteString) == nil, "The page opens")
        guard let tab = hub.frontTab(id), let record = hub.records(id).first else { return check(false, "The tab is there") }
        func click(_ link: String) async { _ = try? await tab.evaluate("document.getElementById('\(link)').click()", in: .page) }
        let words = "localhost:\(port)/a did not open. Could not connect to the server."
        await click("dead")
        check(await until { hub.tabProblems[id] != nil } && hub.tabProblems[id] == words && tab.title == "Links", "A link in the page to a server that is not there says so: \(hub.tabProblems[id] ?? "nothing")")
        await click("good")
        check(await until { tab.title == "Home" } && hub.tabProblems[id] == nil, "The line goes once another page is there: \(hub.tabProblems[id] ?? "nothing")")
        check(await hub.navigate(chat, to: server.url("/links").absoluteString) == nil, "Back at the links")
        await click("blank")
        check(await until { hub.tabProblems[id] == words.replacingOccurrences(of: "/a", with: "/b") } && hub.records(id).count == 2, "One that opens a tab of its own says it too: \(hub.tabProblems[id] ?? "nothing")")
        // The agent hears of its own clicks in the reply, and the person's line is not about them.
        hub.tabProblems[id] = nil
        record.acting = 1
        await click("dead")
        try await Task.sleep(for: .milliseconds(600))
        check(hub.tabProblems[id] == nil, "What the agent clicked is in its own reply: \(hub.tabProblems[id] ?? "nothing")")
        record.acting = 0
    }

    /// A link in the conversation or in the terminal opens in a tab of its own, in front, and never over a page.
    private static func personLinks(_ project: URL, _ server: EngineServer, _ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("links config")), handoff: { _ in fatalError("Unexpected launch") },
                                chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let hub = state.browsers, chat = personChat(project), id = chat.id
        hub.policy.enabled = true
        state.terminals.add(chat)
        state.show(chat)
        defer { hub.close(id) }
        server.put("/shop", title: "Shop", "<h1>Shop</h1>")
        try await hub.agentTab(chat).page.open(server.url("/"), timeout: .seconds(10))
        check(state.opensLink(server.url("/shop"), in: chat), "A link in the conversation opens beside it")
        check(await until { hub.frontTab(id)?.title == "Shop" } && hub.records(id).map { $0.page.title } == ["Home", "Shop"] && hub.groups[id]?.agent == "t1",
              "In a tab of its own: the agent's page stays where it is: \(hub.records(id).map { $0.page.title })")
        let port = try freePort()
        check(state.opensLink(URL(string: "http://localhost:\(port)/")!, in: chat), "One to a server that has stopped is taken too")
        check(await until { hub.tabProblems[id] == "localhost:\(port) did not open. Could not connect to the server." }, "And the pane says why nothing came: \(hub.tabProblems[id] ?? "nothing")")
        // The Network page is in front of the browser: a link brings the browser there, from both views of the chat.
        for (name, open) in [("conversation", { state.opensLink(server.url("/shop"), in: chat) }), ("terminal", { state.terminals.devServer(chat, server.url("/shop"), .link) })] as [(String, () -> Bool)] {
            state.network.tabs.insert(id)
            check(open() && !state.network.tabs.contains(id) && state.browserShown, "A link from the \(name) is not opened behind the Network page")
        }
        // Eight tabs: no page gives way to a link.
        while hub.roomForTab(id) { guard hub.newTab(chat) != nil else { break } }
        hub.select(id, "t1")
        let before = hub.records(id).map { $0.page.url }
        check(state.opensLink(server.url("/slow"), in: chat), "At the most tabs a link is still the browser's")
        check(await until { hub.tabProblems[id]?.hasSuffix(BrowserHub.limitWords) == true } && hub.records(id).map { $0.page.url } == before && hub.frontTab(id)?.title == "Home",
              "It says that there is no room, and the page in front stays: \(hub.tabProblems[id] ?? "nothing")")
        // Off in Settings, it is the default browser's, as a link in the terminal is.
        hub.policy.devServers = false
        check(!state.opensLink(server.url("/shop"), in: chat), "With Open Dev Servers Beside the Chat off it goes to the person's own browser")
    }

    /// The first page of a dev server takes as long as its first compile: with a model at work on the same Mac, a while.
    private static func personFirstCompile(_ project: URL, _ server: EngineServer) async throws {
        let limit = BrowserHub.pageLimit
        BrowserHub.pageLimit = .seconds(1)
        defer { BrowserHub.pageLimit = limit }
        let hub = BrowserHub(persistent: false), chat = personChat(project), id = chat.id
        hub.policy.enabled = true
        defer { hub.close(id) }
        check(hub.devServer(chat, url: server.url("/slow"), source: .printed), "A server prints its address")
        check(await until { hub.frontTab(id)?.title == "First compile" || hub.tabProblems[id] != nil } && hub.tabProblems[id] == nil, "Its first page is waited for past the limit: \(hub.tabProblems[id] ?? "it opened")")
        let other = BrowserHub(persistent: false), second = personChat(project)
        other.policy.enabled = true
        defer { other.close(second.id) }
        other.offers[second.id] = server.url("/slow")
        other.openOffer(second)
        check(await until { other.frontTab(second.id)?.title == "First compile" || other.tabProblems[second.id] != nil } && other.tabProblems[second.id] == nil,
              "And so is one that the person opens from the offer: \(other.tabProblems[second.id] ?? "it opened")")
    }

    private static func serversThatRun(_ project: URL, _ server: EngineServer, _ temp: URL) async throws {
        let port = try freePort(), dead = URL(string: "http://localhost:\(port)/")!
        let (none, one) = await (DevServerWatch.answers(dead), DevServerWatch.answers(server.url("/")))
        check(!none && one, "Whether a server is there is seen from its port")
        let config = Store(temp.appendingPathComponent("person config")), started = BrowserHub(persistent: false)
        started.hermesHome = { temp.appendingPathComponent("person hermes").path }
        started.start(store: config, helper: nil, resources: nil, chats: { [] })
        check(started.answers != nil, "The app's browser asks that")
        started.stop()

        let hub = BrowserHub(persistent: false), chat = personChat(project), id = chat.id
        hub.policy.enabled = true
        defer { hub.close(id) }
        let runs = Mutex(false), tries = Mutex(0)
        hub.answers = { _ in tries.withLock { $0 += 1 }; return runs.withLock { $0 } }
        chat.servers.watching = { true }
        let page = server.url("/")
        check(chat.servers.fresh([page]) == [page] && chat.servers.fresh([page]).isEmpty, "An address counts once")
        _ = hub.devServer(chat, url: page, source: .printed)
        _ = hub.devServer(chat, url: page, source: .printed)
        check(await until { tries.withLock { $0 } >= 2 } && !hub.shown.contains(id) && hub.records(id).isEmpty && hub.offers[id] == nil,
              "A server that says where it listens, before it does, opens no empty pane")
        runs.withLock { $0 = true }
        check(await until { hub.frontTab(id)?.title == "Home" } && hub.shown.contains(id) && hub.records(id).count == 1, "Its page opens once it answers")
        runs.withLock { $0 = false }
        _ = chat.servers.fresh([dead])
        _ = hub.devServer(chat, url: dead, source: .mentioned)
        try await Task.sleep(for: .milliseconds(300))
        check(hub.offers[id] == nil, "One that a sentence names is not offered while nothing answers")
        check(await until { hub.trying.isEmpty }, "It is not tried for long")
        check(chat.servers.fresh([dead]) == [dead], "Shown again, it counts again")
        runs.withLock { $0 = true }
        _ = hub.devServer(chat, url: dead, source: .mentioned)
        check(await until { hub.offers[id] == dead }, "Then it is offered, as it answers")
    }

    /// The Chat view has no terminal's screen: the conversation itself says which servers its commands started.
    private static func serversInTheChatView(_ project: URL) async throws {
        let engine = FakeChatEngine(harness: "claude"), chat = OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .running)
        var reached: [String] = []
        chat.devServer = { _, url, source in reached.append("\(url.absoluteString) \(source)"); return true }
        chat.servers.watching = { true }
        let conversation = ChatSessionController(harness: "claude", folder: project.path, model: "m", permission: .ask) { _ in engine }
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
        Task { try? await conversation.send("Start the shop. The old one is at http://localhost:9999/ and must stay.") }
        check(await until { conversation.status == .working }, "The turn runs")
        await engine.say(.toolStarted(id: "a", name: "Bash", kind: .execute, title: "npm run dev"))
        await engine.say(.toolInput(id: "a", #"{"command":"npm run dev"}"#))
        await engine.say(.toolFinished(id: "a", output: "  VITE v6  ready in 300 ms\n\n  \u{1B}[32m➜\u{1B}[39m  Local:   http://localhost:5173/\n", failed: false))
        check(await until { !reached.isEmpty } && reached == ["http://localhost:5173/ printed"], "A command that prints its server's address, as in a terminal: \(reached)")
        await engine.say(.toolStarted(id: "b", name: "Read", kind: .read, title: "README.md"))
        await engine.say(.toolInput(id: "b", #"{"file_path":"README.md"}"#))
        await engine.say(.toolFinished(id: "b", output: "Listening on http://localhost:7777/", failed: false))
        await engine.say(.text(id: "t", "The shop runs at http://localhost:5173/, its API is running at http://localhost:4000/ and the old one stays at http://localhost:9999/."))
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { reached.count >= 2 } && reached == ["http://localhost:5173/ printed", "http://localhost:4000/ mentioned"],
              "The model's words only name one; a file it read and the person's own address do not count: \(reached)")
        _ = chat.leaveChat()
        await conversation.end()
    }
}
