import AppKit
import SwiftUI

// The question over the page about a site: its three scopes, any site for one chat and for every chat, Return and
// Escape in the page and in the window, and the dialog's words and layout, at the pane's narrowest too.
extension Tests {
    static func browserSiteQuestion(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("site-question")
        let project = root.appendingPathComponent("shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try await siteScopes(project)
        try await siteAnyChat(project)
        try await siteAnySetting(project)
        try await siteKeys(project)
        try await siteWindowKeys(root)
        try await siteDialog(project)
        try await siteNotice()
    }

    /// Only this time, Always for the site, and Don't Allow whatever was chosen.
    private static func siteScopes(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        let page = bench.page
        for site in ["https://once.example", "https://always.example", "https://again.example"] { page.sites[site] = "Page" }
        let once = Task { await bench.send(.open, BrowserArguments(url: "https://once.example")) }
        check(await until { hub.approvals[id] != nil }, "A site that is not allowed asks")
        guard let asked = hub.approvals[id] else { return }
        let left = asked.deadline?.timeIntervalSinceNow ?? 0
        check(hub.scope(of: asked) == .once && left > 110 && left <= 120,
              "The question allows only this time until another scope is chosen, and counts down from two minutes: \(Int(left)) s left")
        hub.answerSite(id, allowing: true)
        var reply = await once.value
        check(reply.ok && page.url?.absoluteString == "https://once.example" && hub.approvals[id] == nil && hub.policy.sites.isEmpty
              && hub.scopes.isEmpty && hub.anySite.isEmpty, "Only this time opens the page and keeps nothing")

        let always = Task { await bench.send(.open, BrowserArguments(url: "https://always.example")) }
        check(await until { hub.approvals[id] != nil }, "The next site asks")
        if let approval = hub.approvals[id] { hub.scopes[approval.id] = .always }
        hub.answerSite(id, allowing: true)
        reply = await always.value
        check(reply.ok && hub.policy.sites[BrowserPolicy.key(project.path)] == ["always.example"] && hub.scopes.isEmpty && hub.anySite.isEmpty,
              "Always for the site keeps it in the project's policy, and nothing more")

        let denied = Task { await bench.send(.open, BrowserArguments(url: "https://again.example")) }
        check(await until { hub.approvals[id] != nil }, "Another site asks")
        if let approval = hub.approvals[id] { hub.scopes[approval.id] = .anySite }
        hub.answerSite(id, allowing: false)
        reply = await denied.value
        check(!reply.ok && reply.error == .blocked && hub.anySite.isEmpty && hub.scopes.isEmpty && !hub.policy.anySite,
              "Don't Allow refuses, whatever scope was chosen")
        hub.close(id)
    }

    /// Any site, until this chat closes: what would ask opens in this chat alone, what is refused stays refused, Ask
    /// Again ends it, and so does the chat's end.
    private static func siteAnyChat(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        let page = bench.page
        for site in ["https://news.example", "https://other.example", "https://third.example"] { page.sites[site] = "Page" }
        bench.verdicts["evil.example"] = .deny
        let first = Task { await bench.send(.open, BrowserArguments(url: "https://news.example")) }
        check(await until { hub.approvals[id] != nil }, "A site asks")
        // A second tab, the person's, asks about a site its page goes to meanwhile. The first stays the agent's.
        let second = hub.make(id, project: project.path, by: .person, background: true)
        let waiting = Task { await second.tab.admit?(URL(string: "https://second.example/")!) }
        check(await until { hub.questions[id]?.count == 2 } && hub.approvals[id]?.tab == "t1", "With two questions in the chat the oldest shows")
        if let approval = hub.approvals[id] { hub.scopes[approval.id] = .anySite }
        hub.answerSite(id, allowing: true)
        let reply = await first.value, secondOpened = await waiting.value
        check(reply.ok && hub.anySite == [id] && hub.approvals[id] == nil && secondOpened == true && !hub.policy.anySite && hub.policy.sites.isEmpty,
              "Any site opens the page, answers the chat's other question too, and changes no saved setting")
        check(reply.text.contains("The person allowed any site for this chat"), "The reply says that the person allowed any site")

        let other = await bench.send(.open, BrowserArguments(url: "https://other.example"))
        check(other.ok && hub.approvals[id] == nil && page.url?.absoluteString == "https://other.example" && !other.text.contains("allowed any site"),
              "Another site then opens without a question, and the reply does not say it again: \(other.ok) \(page.url?.absoluteString ?? "none") \(other.text)")
        let elsewhere = OpenChat.still(folder: project.path, model: "mini", tool: "codex", phase: .running)
        check(hub.verdict(URL(string: "https://fourth.example/")!, project.path, in: elsewhere.id) == .ask
              && hub.verdict(URL(string: "https://fourth.example/")!, project.path, in: id) == .allow,
              "Another chat of the same project still asks")
        let refused = await bench.send(.open, BrowserArguments(url: "https://evil.example"))
        let file = await page.tab?.admit?(URL(fileURLWithPath: "/etc/hosts"))
        let script = await page.tab?.admit?(URL(string: "javascript:alert(1)")!)
        check(!refused.ok && refused.error == .blocked && file == false && script == false && hub.approvals[id] == nil,
              "What the policy refuses stays refused: a refused site, a file outside the project, a javascript: address")
        let status = await bench.send(.status)
        check(status.ok && status.text.contains("The person allowed any site for this chat"), "Status says the chat may open any site")

        hub.stopAnySite(id)
        let again = Task { await bench.send(.open, BrowserArguments(url: "https://third.example")) }
        check(await until { hub.approvals[id] != nil } && hub.anySite.isEmpty, "Ask Again: the next site asks first again")
        hub.answerSite(id, allowing: false)
        let told = await again.value
        check(!told.ok && told.text.contains("stopped allowing any site"), "The agent is told that sites ask first again")

        let more = Task { await page.tab?.admit?(URL(string: "https://fifth.example/")!) }
        check(await until { hub.approvals[id] != nil }, "A site asks once more")
        hub.decide(id, .anySite)
        let opened = await more.value
        check(opened == true && hub.anySite == [id], "Any site can be chosen again")
        hub.close(id)
        check(hub.anySite.isEmpty && hub.scopes.isEmpty, "Closing the chat ends it: any site is kept nowhere")
    }

    /// Settings › Browser for Agents › Open Any Site Without Asking, through the hub with the policy's own rules.
    private static func siteAnySetting(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        hub.judge = nil
        await bench.shop()
        let page = bench.page
        check(page.url?.absoluteString == "http://localhost:5173", "The shop opens by the policy's own rules")
        for site in ["https://first.example", "https://second.example"] { page.sites[site] = "Page" }
        let asking = Task { await bench.send(.open, BrowserArguments(url: "https://first.example")) }
        check(await until { hub.approvals[id] != nil }, "Without the setting a site asks")
        var policy = hub.policy
        policy.anySite = true
        hub.update(policy)
        let reply = await asking.value
        check(reply.ok && hub.approvals[id] == nil && hub.anySite.isEmpty, "Turning the setting on answers the open question: the page opens")
        let next = await bench.send(.open, BrowserArguments(url: "https://second.example"))
        let file = await page.tab?.admit?(URL(fileURLWithPath: "/etc/hosts"))
        let script = await page.tab?.admit?(URL(string: "javascript:alert(1)")!)
        let data = await page.tab?.admit?(URL(string: "data:text/html,hi")!)
        check(next.ok && hub.approvals[id] == nil && file == false && script == false && data == false,
              "With it on no site asks, and files outside the project and other schemes stay refused")
        let status = await bench.send(.status)
        check(status.text.contains("The person's settings let sites beyond this Mac open without asking."), "Status says so")
        policy.anySite = false
        hub.update(policy)
        check(hub.verdict(URL(string: "https://third.example/")!, project.path, in: id) == .ask, "Off again, sites ask first")
        hub.close(id)
    }

    /// Return and Escape in the page answer the question, and every press is kept from the dimmed page meanwhile.
    private static func siteKeys(_ project: URL) async throws {
        check(BrowserPress.allows(36) == true && BrowserPress.allows(76) == true && BrowserPress.allows(53) == false
              && BrowserPress.allows(0) == nil && BrowserPress.allows(49) == nil,
              "Return and the keypad's Enter allow, Escape does not, and other keys answer nothing")
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        hub.shown.insert(id)
        let page = bench.page
        page.sites["https://keys.example"] = "Keys"
        guard let tab = hub.tabs[id] else { return check(false, "The bench has a tab") }
        func press(_ press: BrowserPress) -> Bool { tab.userPressed?(press) ?? false }
        let asking = Task { await bench.send(.open, BrowserArguments(url: "https://keys.example")) }
        check(await until { hub.approvals[id] != nil }, "A site asks over the page")
        check(press(.button) && press(.key(0, repeated: false)) && press(.key(36, repeated: true)) && hub.approvals[id] != nil
              && hub.paused.isEmpty && hub.owner(of: id) == .agent && page.clicks.isEmpty,
              "Meanwhile every press in the page is kept from it and takes nothing over, and a held Return's repeat answers nothing")
        if let approval = hub.approvals[id] { hub.scopes[approval.id] = .always }
        check(press(.key(36, repeated: false)) && hub.approvals[id] == nil, "Return in the page allows")
        let reply = await asking.value
        check(reply.ok && hub.policy.sites[BrowserPolicy.key(project.path)]?.contains("keys.example") == true, "With the scope chosen in it")
        let second = Task { await bench.send(.open, BrowserArguments(url: "https://escape.example")) }
        check(await until { hub.approvals[id] != nil }, "Another site asks")
        check(press(.key(53, repeated: false)) && hub.approvals[id] == nil, "Escape in the page does not allow")
        let refused = await second.value
        check(!refused.ok && refused.error == .blocked, "And the site is not opened")
        hub.close(id)
    }

    /// Return and Escape answer it when the window has the keyboard, and stay the terminal's and a field's when they have it.
    private static func siteWindowKeys(_ root: URL) async throws {
        let config = Store(root.appendingPathComponent("site-keys"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "codex", phase: .running)
        state.terminals.add(chat)
        state.show(chat)
        defer { for each in state.terminals.chats { state.terminals.close(each) } }
        // The window's hub, with its pages in memory and stand-ins for them.
        let hub = state.browsers, id = chat.id
        hub.backing = MemoryStores()
        hub.makePage = { HubTestPage($0) }
        hub.judge = { url, _ in url.scheme == "https" ? .ask : .allow }
        let record = hub.front(chat)
        hub.shown.insert(id)
        func key(_ code: UInt16, repeated: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: code == 53 ? "\u{1b}" : "\r", charactersIgnoringModifiers: code == 53 ? "\u{1b}" : "\r",
                             isARepeat: repeated, keyCode: code)!
        }
        let asking = Task { await record.tab.admit?(URL(string: "https://window.example/")!) }
        check(await until { hub.approvals[id] != nil } && state.terminals.shown?.id == id, "A question shows over the shown chat's page")
        _ = state.key(key(53), focus: .text)
        check(!state.key(key(36), focus: .terminal) && hub.approvals[id] != nil,
              "With the keyboard in the terminal or a field, Return and Escape stay theirs")
        check(state.key(key(36, repeated: true), focus: .window) && hub.approvals[id] != nil, "A held Return's repeat is taken and answers nothing")
        check(state.key(key(36), focus: .window) && hub.approvals[id] == nil, "With the keyboard in the window, Return allows")
        let allowed = await asking.value
        check(allowed == true, "The page opens")
        let second = Task { await record.tab.admit?(URL(string: "https://window-two.example/")!) }
        check(await until { hub.approvals[id] != nil }, "Another site asks")
        check(state.key(key(53), focus: .window) && hub.approvals[id] == nil, "And Escape does not allow")
        let refused = await second.value
        check(refused == false, "The site is not opened")
        hub.close(id)
    }

    /// The dialog: its words, its scopes and buttons, its keys in the help, the time left, and its layout, narrow and wide.
    private static func siteDialog(_ project: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        typealias Card = BrowserSiteQuestionCard
        check(Card.clock(112) == "1:52" && Card.clock(0) == "0:00" && Card.clock(-3) == "0:00" && Card.clock(119.2) == "2:00" && Card.clock(9) == "0:09"
              && Card.countdown(112) == "Unanswered, it counts as Don't Allow in 1:52",
              "The time left is in minutes and seconds, rounded up, never below 0:00")
        check(Card.title(harness: "Pi", tab: "t4") == "In t4, Pi wants to open" && Card.title(harness: "Pi", tab: nil) == "Pi wants to open",
              "It names the tab only while the chat has two or more")
        let scopes = Card.scopes(harness: "Pi", site: "www.24ur.com", project: "Coffee Store")
        check(scopes.map(\.answer) == [.once, .always, .anySite]
              && scopes.map(\.title) == ["Only this time", "Always for www.24ur.com in Coffee Store", "Any site, until this chat closes"]
              && scopes[1].help.contains("in Coffee Store without asking") && scopes[2].help.contains("until this chat closes")
              && scopes[2].help.contains("Ask Again") && scopes[2].help.contains("Open Any Site Without Asking"),
              "Three scopes: this time, the site in the project, any site in the chat, each saying what it does")
        let narrowest = BrowserSplit.pane - 2 * BrowserPane.cardMargin
        check(BrowserSiteQuestion.width(inCard: narrowest) == BrowserSplit.pane - 32 && BrowserSiteQuestion.width(inCard: 900) == 360,
              "The dialog is 360 points wide, and 32 less than the pane in a narrow one")

        let asked = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let url = URL(string: "https://www.24ur.com/novice/slovenija/a-rather-long-article-about-the-weather.html?from=agent")!
        let approval = BrowserApproval(url: url, site: "www.24ur.com", tab: "t4", deadline: asked.addingTimeInterval(112))
        var heights: [CGFloat] = []
        for width in [BrowserSplit.pane - 32, 360] {
            let answers = Shared<[BrowserApproval.Answer]>([])
            let stage = SiteStage(approval: approval, answers: answers, now: asked).frame(width: width)
            let height = NSHostingView(rootView: stage).fittingSize.height
            heights.append(height)
            let window = siteOffscreen(stage, CGSize(width: width, height: height))
            try await settle(window)
            let found = elements(window), texts = Set(found.map(\.text))
            let words = ["In t4, Pi wants to open", "www.24ur.com", url.absoluteString, "Only this time", "Always for www.24ur.com in Coffee Store",
                         "Any site, until this chat closes", "Don't Allow", "Allow", "Unanswered, it counts as Don't Allow in 1:52"]
            check(words.allSatisfy(texts.contains), "The dialog has its words, \(Int(width)) points wide" + siteFailures(words.filter { !texts.contains($0) }))
            check(found.contains { $0.text == "Pi wants to open www.24ur.com" } && found.contains { $0.text == url.absoluteString && $0.help == url.absoluteString },
                  "It is one group named for VoiceOver, and the address shows whole when the pointer rests on it")
            func button(_ title: String) -> Element? { found.first { $0.role == "AXButton" && $0.text == title } }
            check(button("Allow")?.help.contains("(Return)") == true && button("Don't Allow")?.help.contains("(Escape)") == true
                  && button("Any site, until this chat closes")?.help.contains("until this chat closes") == true,
                  "Each button says its key, and each scope what it does")
            let outside = found.filter { $0.frame.width > width + 1 }
            check(outside.isEmpty, "Nothing is wider than the dialog, \(Int(width)) points" + siteFailures(outside.map { "\($0.text) \(Int($0.frame.width))" }))
            if let allow = button("Allow")?.frame, let deny = button("Don't Allow")?.frame {
                check(allow.width >= 90 && deny.width >= 90 && !allow.intersects(deny),
                      "Allow and Don't Allow are whole and apart, \(Int(width)) points: \(Int(allow.width)) and \(Int(deny.width)) wide")
            } else {
                check(false, "Allow and Don't Allow show, \(Int(width)) points")
            }
            check(button("Allow")?.press() == true && button("Any site, until this chat closes")?.press() == true
                  && button("Allow")?.press() == true && button("Don't Allow")?.press() == true && answers.get() == [.once, .anySite, .deny],
                  "Allow allows only this time at first, and with the scope chosen after; Don't Allow refuses: \(answers.get())")
            window.contentView = nil
            window.close()
        }
        check(heights[0] >= heights[1] && heights[1] > 300 && heights[0] < 560,
              "Narrow, its rows wrap and it grows taller, but it stays within a page: \(heights.map { Int($0) })")

        // Over the page, from the hub's own question.
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        await bench.shop()
        hub.shown.insert(id)
        bench.page.sites["https://www.24ur.com/novice"] = "24ur"
        let window = siteOffscreen(BrowserSiteQuestion(hub: hub, chat: bench.chat), CGSize(width: narrowest, height: 560))
        defer { window.contentView = nil; window.close() }
        let asking = Task { await bench.send(.open, BrowserArguments(url: "https://www.24ur.com/novice")) }
        check(await until { hub.approvals[id] != nil }, "The agent asks for a site")
        try await settle(window)
        var found = elements(window)
        let line = found.first { $0.text.hasPrefix("Unanswered, it counts as Don't Allow in ") }?.text ?? ""
        check(found.contains { $0.text == "Codex wants to open" } && found.contains { $0.text == "www.24ur.com" }
              && found.contains { $0.text == "Always for www.24ur.com in shop" } && ["2:00", "1:59", "1:58"].contains { line.hasSuffix($0) },
              "Over the page the dialog names the harness, the site and the project, and counts down from the hub's patience: \(line)")
        check(found.first { $0.role == "AXButton" && $0.text == "Always for www.24ur.com in shop" }?.press() == true, "A scope can be chosen")
        let approval2 = hub.approvals[id]
        check(approval2.map { hub.scope(of: $0) } == .always, "The hub keeps the scope chosen, for Return too")
        try await settle(window)
        found = elements(window)
        check(found.first { $0.role == "AXButton" && $0.text == "Allow" }?.press() == true, "Allow can be pressed")
        let reply = await asking.value
        try await settle(window)
        check(reply.ok && hub.policy.sites[BrowserPolicy.key(project.path)] == ["www.24ur.com"] && hub.approvals[id] == nil
              && !elements(window).contains { $0.role == "AXButton" }, "It allows with that scope, and goes")
        hub.close(id)
    }

    /// The site button's popover while the chat's agent may open any site.
    private static func siteNotice() async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        check(BrowserAnySiteNotice.line(harness: "Pi", chat: true, settings: false) == "Pi opens sites beyond this Mac without asking you, until this chat closes."
              && BrowserAnySiteNotice.line(harness: "Pi", chat: false, settings: true).contains("Settings › Browser for Agents › Open Any Site Without Asking is on")
              && BrowserAnySiteNotice.line(harness: "Pi", chat: true, settings: true).hasSuffix("is on as well.")
              && BrowserSiteButton.anySiteHelp("Pi", chat: true).hasPrefix("Pi may open any site until this chat closes")
              && BrowserSiteButton.anySiteHelp("Pi", chat: true).contains("Ask Again"),
              "The site button and its popover say who may open any site, for how long, and how it ends")
        let stopped = Shared(0), opened = Shared(0)
        let notice = BrowserAnySiteNotice(harness: "Pi", chat: true, settings: true, stop: { stopped.update { $0 += 1 } },
                                          openSettings: { opened.update { $0 += 1 } }).frame(width: 300)
        let window = siteOffscreen(notice, NSHostingView(rootView: notice).fittingSize)
        defer { window.contentView = nil; window.close() }
        try await settle(window)
        let found = elements(window)
        check(found.contains { $0.text == BrowserAnySiteNotice.title }
              && found.first { $0.role == "AXButton" && $0.text == "Ask Again" }?.press() == true
              && found.first { $0.role == "AXButton" && $0.text == "Settings…" }?.press() == true
              && stopped.get() == 1 && opened.get() == 1,
              "Ask Again ends it, and Settings… opens the setting")
    }

    private static func siteFailures(_ wrong: [String]) -> String { wrong.isEmpty ? "" : ": " + wrong.joined(separator: "; ") }

    private static func siteOffscreen<Content: View>(_ view: Content, _ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    /// The dialog with a scope of its own, as the hub keeps one.
    private struct SiteStage: View {
        let approval: BrowserApproval
        let answers: Shared<[BrowserApproval.Answer]>
        let now: Date
        @State private var scope = BrowserApproval.Answer.once

        var body: some View {
            BrowserSiteQuestionCard(approval: approval, harness: "Pi", tab: "t4", project: "Coffee Store", scope: $scope,
                                    allow: { answers.update { $0.append(scope) } }, deny: { answers.update { $0.append(.deny) } }, now: now)
        }
    }
}
