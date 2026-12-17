import AppKit
import SwiftUI

// Asking before a click takes over: the person's click or key in a page the agent has does not reach the page. The
// agent pauses, its changing commands wait and reading goes on, and the question over the page asks whether to take over.
extension Tests {
    static func browserAsking(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("asking")
        let project = root.appendingPathComponent("shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try await askingPause(project)
        try await askingWaits(project)
        try await askingUnderWay(project)
        try await askingAnswers(project)
        try await askingCleanup(project)
        try await askingWindowKeys(root)
        try await askingQuestion(root)
        try await askingScroll(project)
    }

    /// A bench whose pane shows, with the shop open and a button and a field on it.
    private static func askingBench(_ project: URL) async -> HubBench {
        let bench = HubBench(project)
        await bench.shop()
        bench.hub.shown.insert(bench.chat.id)
        let page = bench.page
        page.targets["e1"] = PageTarget(x: 100, y: 50, visible: true, enabled: true, editable: false, covered: false, tag: "button")
        page.targets["e2"] = PageTarget(x: 100, y: 120, visible: true, enabled: true, editable: true, covered: false, tag: "input")
        page.shows = ["Welcome"]
        return bench
    }

    /// The person presses something in the bench's front page, as the web view asks the hub: true when it was kept from
    /// the page. One that is not kept takes the browser over, as the web view's own watch does.
    @discardableResult
    private static func askingPress(_ bench: HubBench, _ press: BrowserPress = .button) -> Bool {
        guard let tab = bench.hub.tabs[bench.chat.id] else { return false }
        let held = tab.userPressed?(press) ?? false
        if !held { tab.userActed?() }
        return held
    }

    /// The person's click pauses the agent, and nothing gets to the page.
    private static func askingPause(_ project: URL) async throws {
        let bench = await askingBench(project)
        let hub = bench.hub, id = bench.chat.id, page = bench.page
        check(BrowserPolicy().askBeforeTakeOver && hub.policy.askBeforeTakeOver && hub.paused.isEmpty, "Asking is on at first, and nobody is asked yet")
        check(askingPress(bench) && hub.paused == [id] && hub.owner(of: id) == .agent && page.clicks.isEmpty,
              "The person's click in the agent's page is kept from it: the agent pauses and still has the browser")
        check(askingPress(bench) && askingPress(bench, .key(0, repeated: false)) && askingPress(bench, .key(36, repeated: true))
              && hub.paused == [id] && hub.owner(of: id) == .agent,
              "While the question shows every press is kept from the page, and a held Return's repeat answers nothing")
        let status = await bench.send(.status)
        check(status.ok && status.text.contains("is being asked whether to take over") && status.text.contains("reading works"),
              "Status tells the agent that the person is being asked, and that its actions wait")
        let reading = [await bench.send(.snapshot), await bench.send(.text), await bench.send(.wait, BrowserArguments(text: "Welcome"))]
        check(reading.allSatisfy(\.ok), "Reading the page goes on while the agent is paused")
        hub.answer(id, takingOver: false)
        check(hub.paused.isEmpty && hub.owner(of: id) == .agent, "Let It Continue: the agent has the browser again, unpaused")
        hub.close(id)
    }

    /// A changing command waits while the agent is paused, reading beside it does not, and Let It Continue lets it go on.
    private static func askingWaits(_ project: URL) async throws {
        let bench = await askingBench(project)
        let hub = bench.hub, id = bench.chat.id, page = bench.page
        askingPress(bench)
        let clicking = Task { await bench.send(.click, BrowserArguments(ref: "e1")) }
        try await Task.sleep(for: .milliseconds(150))
        check(page.clicks.isEmpty, "The agent's click waits while the person is asked")
        let text = await bench.send(.text)
        check(text.ok && page.clicks.isEmpty, "A read sent behind it does not wait for it")
        hub.answer(id, takingOver: false)
        let clicked = await clicking.value
        check(clicked.ok && page.clicks.count == 1 && hub.paused.isEmpty, "Let It Continue: the waiting click goes on")

        // Nobody answers: the command gives up after the patience a site question has, and says why. The question stays.
        hub.patience = .milliseconds(300)
        askingPress(bench)
        let late = await bench.send(.press, BrowserArguments(key: "Enter"))
        check(!late.ok && late.error == .timeout && late.text.contains("is being asked whether to take over")
              && late.text.contains("did not answer within 0.3 seconds, so nothing was done") && page.keys.isEmpty && hub.paused == [id],
              "A command that waited too long does nothing and says the person was being asked; the question still shows")
        let program = await bench.send(.open, BrowserArguments(url: "http://localhost:3000/"), client: BrowserWire.openerClient)
        check(program.ok && hub.offers[id]?.port == 3000 && page.opened.count == 1 && hub.paused == [id],
              "A page a program of the chat opens meanwhile does not wait, and is offered instead of going over the page under the question")
        hub.offers[id] = nil
        hub.patience = .seconds(120)
        hub.answer(id, takingOver: false)
        hub.close(id)
    }

    /// A command under way when the person clicks stops before its next step, and waits there.
    private static func askingUnderWay(_ project: URL) async throws {
        let bench = await askingBench(project)
        let hub = bench.hub, id = bench.chat.id, page = bench.page
        // The person's click comes while the agent's fill clicks into its field.
        page.onClick = { _ in askingPress(bench) }
        let filling = Task { await bench.send(.fill, BrowserArguments(ref: "e2", text: "ana")) }
        check(await until { hub.paused == [id] }, "The person clicks while the agent fills a field")
        try await Task.sleep(for: .milliseconds(150))
        check(page.clicks.count == 1 && page.keys.isEmpty && page.typed.isEmpty, "The fill stops after the click it had made, before its keys")
        let reading = await bench.send(.text)
        check(reading.ok && hub.paused == [id], "A read that comes meanwhile does not wait behind the paused fill")
        page.onClick = nil
        hub.answer(id, takingOver: false)
        let filled = await filling.value
        check(filled.ok && page.keys == ["Meta+a"] && page.typed == ["ana"], "Let It Continue: it goes on where it was")

        page.onClick = { _ in askingPress(bench) }
        let taken = Task { await bench.send(.fill, BrowserArguments(ref: "e2", text: "bob")) }
        check(await until { hub.paused == [id] }, "And again")
        page.onClick = nil
        hub.answer(id, takingOver: true)
        let stopped = await taken.value
        check(!stopped.ok && stopped.error == .userControl && stopped.text.contains("took over the browser while this ran")
              && page.keys == ["Meta+a"] && page.typed == ["ana"] && hub.owner(of: id) == .user && hub.paused.isEmpty,
              "Take Over: the fill stops where it waited, and says the person took over")
        hub.handBack(id)

        hub.patience = .milliseconds(300)
        page.onClick = { _ in askingPress(bench) }
        let late = await bench.send(.fill, BrowserArguments(ref: "e2", text: "cy"))
        page.onClick = nil
        check(!late.ok && late.error == .timeout && late.text.contains("did not answer within") && page.typed == ["ana"] && hub.paused == [id],
              "Unanswered, a command under way gives up too, and does nothing more")
        hub.patience = .seconds(120)
        hub.answer(id, takingOver: false)
        hub.close(id)
    }

    /// Take Over, the strip's Take Over, the keys, Don't ask again, and the setting turned off.
    private static func askingAnswers(_ project: URL) async throws {
        let bench = await askingBench(project)
        let hub = bench.hub, id = bench.chat.id, page = bench.page
        askingPress(bench)
        let clicking = Task { await bench.send(.click, BrowserArguments(ref: "e1")) }
        try await Task.sleep(for: .milliseconds(100))
        hub.answer(id, takingOver: true)
        let refused = await clicking.value
        check(!refused.ok && refused.error == .userControl && page.clicks.isEmpty && hub.paused.isEmpty && hub.owner(of: id) == .user,
              "Take Over: the person has the browser, and the waiting click is refused as any is while they have it")
        check(!askingPress(bench) && hub.paused.isEmpty && hub.owner(of: id) == .user, "The person's next click goes to the page")
        hub.handBack(id)

        askingPress(bench)
        hub.takeOver(id)
        check(hub.paused.isEmpty && hub.owner(of: id) == .user, "The strip's Take Over while the question shows answers it too")
        hub.handBack(id)

        askingPress(bench)
        check(askingPress(bench, .key(36, repeated: false)) && hub.paused.isEmpty && hub.owner(of: id) == .user, "Return in the page takes over")
        hub.handBack(id)
        askingPress(bench)
        check(askingPress(bench, .key(76, repeated: false)) && hub.paused.isEmpty && hub.owner(of: id) == .user, "So does the keypad's Enter")
        hub.handBack(id)
        askingPress(bench)
        check(askingPress(bench, .key(53, repeated: false)) && hub.paused.isEmpty && hub.owner(of: id) == .agent,
              "Escape in the page lets the agent continue")

        askingPress(bench)
        hub.stopsAsking.insert(id)
        hub.answer(id, takingOver: false)
        check(!hub.policy.askBeforeTakeOver && hub.stopsAsking.isEmpty && hub.owner(of: id) == .agent,
              "Don't ask again with Let It Continue turns the setting off")
        check(!askingPress(bench) && hub.paused.isEmpty && hub.owner(of: id) == .user, "Off, a click takes the browser over at once, as before")
        hub.handBack(id)
        var policy = hub.policy
        policy.askBeforeTakeOver = true
        hub.update(policy)
        askingPress(bench)
        hub.stopsAsking.insert(id)
        hub.answer(id, takingOver: true)
        check(!hub.policy.askBeforeTakeOver && hub.owner(of: id) == .user, "And with Take Over")
        hub.handBack(id)
        hub.update(policy)
        askingPress(bench)
        hub.stopsAsking.insert(id)
        hub.unpause(id)
        check(hub.policy.askBeforeTakeOver && hub.paused.isEmpty && hub.stopsAsking.isEmpty, "A question that goes unanswered leaves the setting as it is")

        // A ⌘-click or middle-click that opens a tab is not asked about: it opens the tab, and the agent keeps the browser.
        let opened = hub.tabs[id]?.newTab?(URL(string: "http://localhost:5173/other")!, false)
        check(opened == true && hub.records(id).count == 2 && hub.paused.isEmpty && hub.owner(of: id) == .agent,
              "A ⌘-click that opens a tab neither asks nor takes the browser over")

        hub.shown.remove(id)
        check(!askingPress(bench) && hub.owner(of: id) == .user && hub.paused.isEmpty, "Without the pane there is no question: a click takes over at once")
        hub.handBack(id)
        hub.shown.insert(id)
        policy.enabled = false
        hub.update(policy)
        check(!askingPress(bench) && hub.paused.isEmpty, "Nor with the browser switched off")
        hub.close(id)
    }

    /// The question never stays without its pane, tab or chat.
    private static func askingCleanup(_ project: URL) async throws {
        let bench = await askingBench(project)
        let hub = bench.hub, id = bench.chat.id
        guard let first = hub.groups[id]?.frontRecord else { return check(false, "The bench has a tab") }
        askingPress(bench)
        let waiting = Task { await bench.send(.click, BrowserArguments(ref: "e1")) }
        let second = hub.make(id, project: project.path, by: .person)
        check(hub.groups[id]?.frontRecord === second && hub.paused == [id], "The person opens another tab: the question stays")
        hub.closeTab(second, by: .person)
        check(hub.paused == [id], "Closing a tab the question did not come from leaves it")
        hub.closeTab(first, by: .person)
        let went = await waiting.value
        check(hub.paused.isEmpty && hub.owner(of: id) == .agent && went.error != .timeout,
              "Closing the tab it came from takes the question away, and what waited goes on")

        await bench.shop()
        askingPress(bench)
        hub.shown.remove(id)
        check(hub.paused.isEmpty && hub.owner(of: id) == .agent, "Hiding the pane takes it away too: the agent goes on")
        hub.shown.insert(id)
        askingPress(bench)
        var policy = hub.policy
        policy.enabled = false
        hub.update(policy)
        check(hub.paused.isEmpty, "So does switching the browser off")
        policy.enabled = true
        hub.update(policy)
        askingPress(bench)
        hub.close(id)
        check(hub.paused.isEmpty && hub.stopsAsking.isEmpty && hub.shown.isEmpty, "And the chat's end")
    }

    /// Return and Escape answer the question when the window has the keyboard, and stay the terminal's when it has it.
    private static func askingWindowKeys(_ root: URL) async throws {
        let config = Store(root.appendingPathComponent("keys"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "codex", phase: .running)
        state.terminals.add(chat)
        state.show(chat)
        defer { for each in state.terminals.chats { state.terminals.close(each) } }
        // The window's own hub keeps its pages on disk: no tab is made in it. The question needs none to be asked.
        let hub = state.browsers, id = chat.id
        hub.shown.insert(id)
        func key(_ code: UInt16, repeated: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: code == 53 ? "\u{1b}" : "\r", charactersIgnoringModifiers: code == 53 ? "\u{1b}" : "\r",
                             isARepeat: repeated, keyCode: code)!
        }
        hub.paused.insert(id)
        check(state.terminals.shown?.id == id && hub.paused == [id], "The chat is shown, and its agent paused")
        check(!state.key(key(36), focus: .terminal) && hub.paused == [id] && hub.owner(of: id) == .agent,
              "With the keyboard in the terminal, Return is the chat's")
        check(state.key(key(36, repeated: true), focus: .window) && hub.paused == [id], "A held Return's repeat is taken and answers nothing")
        check(state.key(key(53), focus: .window) && hub.paused.isEmpty && hub.owner(of: id) == .agent,
              "With the keyboard in the window, Escape lets the agent continue")
        hub.paused.insert(id)
        check(state.key(key(36), focus: .window) && hub.paused.isEmpty && hub.owner(of: id) == .user, "And Return takes over")
        hub.handBack(id)
        hub.close(id)
    }

    /// The question over the page: what it says, its answers, and that it shows only while the agent is paused.
    private static func askingQuestion(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "codex", phase: .running)
        let record = hub.front(chat)
        hub.shown.insert(chat.id)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrowserTakeOverQuestion(hub: hub, chat: chat))
        defer { window.contentView = nil; window.close(); hub.close(chat.id) }
        try await settle(window)
        let title = "Take over from Codex?"
        check(!elements(window).contains { $0.text == title }, "Nothing shows while the agent is not paused")

        check(!hub.holds(record, .button) && hub.paused.isEmpty,
              "While the agent has done nothing in the browser, a click is not asked about: it takes over at once")
        // The person hands the browser back: the agent is at work again for the while its light rests.
        hub.handBack(chat.id)
        check(hub.atWork(chat.id) && !hub.atWork(chat.id, now: .now.addingTimeInterval(BrowserGlowView.resting + 1)),
              "Handing the browser back counts as the agent at work, until its light would rest no more")
        check(hub.holds(record, .button), "The person clicks")
        try await settle(window)
        var found = elements(window)
        let line = "Codex paused when you used the page. Take over to use it yourself; Codex waits until you hand the browser back."
        let buttons = found.filter { $0.role == "AXButton" }.map(\.text)
        check(found.contains { $0.text == title } && found.contains { $0.text == line }
              && buttons == ["Let It Continue", "Take Over"] && found.contains { $0.role == "AXCheckBox" && $0.text == "Don't ask again" },
              "The question names the harness, says what happened, and has Let It Continue, Take Over and Don't ask again: \(buttons)")
        check(found.first { $0.role == "AXButton" && $0.text == "Take Over" }?.help.contains("(Return)") == true
              && found.first { $0.role == "AXButton" && $0.text == "Let It Continue" }?.help.contains("(Escape)") == true,
              "Each button says its key")
        check(found.first { $0.role == "AXButton" && $0.text == "Let It Continue" }?.press() == true, "Let It Continue can be pressed")
        try await settle(window)
        check(hub.paused.isEmpty && hub.owner(of: chat.id) == .agent && !elements(window).contains { $0.text == title },
              "It lets the agent continue, and the question goes")

        check(hub.holds(record, .button), "The person clicks again")
        try await settle(window)
        found = elements(window)
        check(found.first { $0.role == "AXCheckBox" && $0.text == "Don't ask again" }?.press() == true && hub.stopsAsking == [chat.id],
              "Don't ask again can be ticked")
        try await settle(window)
        found = elements(window)
        check(found.first { $0.role == "AXButton" && $0.text == "Take Over" }?.press() == true, "Take Over can be pressed")
        check(hub.paused.isEmpty && hub.owner(of: chat.id) == .user && !hub.policy.askBeforeTakeOver,
              "It gives the person the browser, and with Don't ask again ticked turns asking off")
    }

    /// The person's scroll in a page the agent works in is kept from it, takes nothing over and asks nothing; the page
    /// says why for a moment, with Take Over. Taken over, the page scrolls as ever. The agent's own scroll always goes.
    private static func askingScroll(_ project: URL) async throws {
        check(BrowserWebView.startsScroll([], momentum: []) && BrowserWebView.startsScroll(.began, momentum: [])
              && BrowserWebView.startsScroll(.mayBegin, momentum: []) && !BrowserWebView.startsScroll(.changed, momentum: [])
              && !BrowserWebView.startsScroll(.ended, momentum: []) && !BrowserWebView.startsScroll([], momentum: .began)
              && !BrowserWebView.startsScroll([], momentum: .changed),
              "A mouse wheel's notch and a trackpad's touch start a scroll; the rest of a gesture and its momentum follow its start")
        let bench = await askingBench(project)
        let hub = bench.hub, id = bench.chat.id
        guard let tab = hub.tabs[id] else { return check(false, "The bench has a tab") }
        hub.scrollNotice = .milliseconds(200)
        check(tab.userScrolled?() == true && hub.owner(of: id) == .agent && hub.paused.isEmpty && hub.scrollHeld == [id],
              "While the agent works in the page, the person's scroll is kept from it, takes nothing over and asks nothing; the page says so")
        check(await until { hub.scrollHeld.isEmpty }, "For a moment only")
        askingPress(bench)
        check(tab.userScrolled?() == true && hub.scrollHeld.isEmpty,
              "While the question shows, a scroll is kept from the page too, and the question says enough")
        hub.answer(id, takingOver: true)
        check(tab.userScrolled?() == false && hub.scrollHeld.isEmpty, "Taken over, the page scrolls for the person")
        hub.handBack(id)
        check(tab.userScrolled?() == true && hub.scrollHeld == [id], "Handed back, the agent works there again")
        hub.takeOver(id)
        check(hub.scrollHeld.isEmpty, "Take Over takes the word away at once")
        hub.handBack(id)
        var policy = hub.policy
        policy.enabled = false
        hub.update(policy)
        check(tab.userScrolled?() == false, "With the browser off, nothing is kept")
        policy.enabled = true
        hub.update(policy)
        hub.close(id)
        check(hub.scrollHeld.isEmpty, "The chat's end takes it away too")

        // A page the agent opened and left alone is the person's to scroll.
        let quiet = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        _ = quiet.front(chat)
        quiet.shown.insert(chat.id)
        check(!quiet.holdsScroll(chat.id) && quiet.scrollHeld.isEmpty, "While the agent has done nothing in the browser, a scroll goes to the page")

        // The word at the page's foot: who uses the page, and Take Over.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        quiet.handBack(chat.id)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BrowserScrollHint(hub: quiet, chat: chat))
        defer { window.contentView = nil; window.close(); quiet.close(chat.id) }
        try await settle(window)
        check(!elements(window).contains { $0.text == BrowserScrollHint.line("Codex") }, "Nothing shows before a scroll is kept")
        check(quiet.holdsScroll(chat.id), "The person scrolls while the agent works")
        try await settle(window)
        let found = elements(window)
        check(found.contains { $0.text == "Codex is using this page." } && found.contains { $0.role == "AXButton" && $0.text == "Take Over" },
              "The page says who uses it, with Take Over")
        check(found.first { $0.role == "AXButton" && $0.text == "Take Over" }?.press() == true, "Take Over can be pressed")
        try await settle(window)
        check(quiet.owner(of: chat.id) == .user && !elements(window).contains { $0.text == "Codex is using this page." },
              "It takes the browser over, and the word goes")
    }

}
