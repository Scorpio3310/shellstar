import AppKit
import SwiftUI
import WebKit

// A page's own dialogs, with real pages: the person's wait for the person, by name of the site; the agent's are never
// OK unread, and it is told what was asked and answered; and a page that asks without end locks nothing.
extension Tests {
    static func browserDialogs(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("dialogs")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        dialogPages(server)
        try await dialogsOfThePerson(project, server)
        try await dialogsOfTheAgent(project, server)
        try await dialogsWithoutEnd(project, server)
        try await dialogCard()
    }

    private static func dialogPages(_ server: EngineServer) {
        server.put("/", title: "Admin", """
            <button id="delete" style="width:300px;height:120px" onclick="const items = 3 + (window.asked = (window.asked || 0) + 1); document.title = confirm('Delete ' + items + ' items?') ? 'DELETED' : 'kept'">Delete</button>
            <button id="two" onclick="document.title = confirm('Publish?') ? (confirm('Tell everyone?') ? 'told' : 'published') : 'draft'">Publish</button>
            <button id="name" onclick="document.title = 'name ' + prompt('Name?', 'Ada')">Rename</button>
            <button id="save" onclick="alert('Saved'); document.title = 'saved'">Save</button>
            <button id="late" onclick="setTimeout(() => { document.title = confirm('Late?') ? 'late yes' : 'late no' }, 900)">Late</button>
            """)
        server.put("/loop", title: "Loop", "<button id=\"go\" onclick=\"while (true) alert('Again')\">Go</button>")
        server.put("/two", title: "Two", "<h1>Two</h1>")
    }

    /// Runs one of the page's buttons without waiting for it: a dialog holds the page's script.
    private static func press(_ tab: BrowserTab, _ button: String) async {
        _ = try? await tab.evaluate("setTimeout(() => document.querySelector('\(button)').click(), 0)", in: .page)
    }
    private static func send(_ hub: BrowserHub, _ chat: OpenChat, _ command: BrowserCommand, _ arguments: BrowserArguments = .init()) async -> BrowserReply {
        await hub.perform(BrowserRequest(id: 1, command: command, arguments: arguments, client: "claude-code"), for: chat)
    }

    private static func dialogsOfThePerson(_ project: URL, _ server: EngineServer) async throws {
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        hub.shown.insert(id)
        try await hub.steer(chat) { try await $0.open(server.url("/")) }
        hub.takeOver(id)
        guard let tab = hub.frontTab(id), let record = hub.records(id).first else { return check(false, "The person's page opens") }

        await press(tab, "#delete")
        check(await until { hub.dialog(id) != nil }, "While the person has the browser, a page's confirm waits for them")
        guard let asked = hub.dialog(id) else { return }
        check(asked.kind == .confirm && asked.message == "Delete 4 items?" && asked.site == "127.0.0.1:\(server.port)" && !asked.again && tab.title == "Admin",
              "It names the site and has the page's words, and nothing is answered: \(asked.site) \(asked.message) \(tab.title)")
        // The page waits, and the agent hears so at once rather than after half a minute.
        let begun = ContinuousClock.now
        let read = await send(hub, chat, .snapshot)
        check(!read.ok && read.text.contains("shows the person a dialog") && read.text.contains("Delete 4 items?") && ContinuousClock.now - begun < .seconds(3),
              "Reading a page that waits for the person says so at once: \(read.text)")
        let status = await send(hub, chat, .status)
        check(status.ok && status.text.contains("shows the person a dialog"), "Status says it too")
        // Escape, Return and clicks in the page: none reaches it, and none answers in the first moment.
        check(hub.holds(record, .button) && hub.holds(record, .key(0, repeated: false)) && hub.dialog(id)?.id == asked.id,
              "Clicks and other keys stay out of the page while it waits")
        try await Task.sleep(for: .milliseconds(max(0, 550 - Int((ContinuousClock.now - asked.time) / .milliseconds(1)))))
        check(hub.holds(record, .key(36, repeated: true)) && hub.dialog(id) != nil, "A held Return does not answer it")
        check(hub.holds(record, .key(53, repeated: false)) && hub.dialog(id) == nil, "Escape is Cancel")
        check(await until { tab.title == "kept" }, "The page goes on with Cancel: \(tab.title)")

        await press(tab, "#delete")
        check(await until { hub.dialog(id) != nil }, "It asks again")
        check(hub.dialog(id)?.again == true, "From the second dialog of a page on, the person may stop them")
        check(hub.holds(record, .key(36, repeated: false)) && hub.dialog(id) != nil, "Return just as it opens answers nothing: nobody has read it")
        if let dialog = hub.dialog(id) { hub.answerDialog(id, dialog, .ok) }
        check(await until { tab.title == "DELETED" }, "OK is OK")

        await press(tab, "#name")
        check(await until { hub.dialog(id)?.kind == .prompt } && hub.dialog(id)?.standard == "Ada", "A prompt starts with the page's text")
        let keyboard = hub.pageFocus[id] ?? 0
        if let dialog = hub.dialog(id) { hub.answerDialog(id, dialog, .text("Grace")) }
        check(hub.pageFocus[id] == keyboard + 1, "After a prompt's field the keyboard goes back to the page")
        check(await until { tab.title == "name Grace" }, "And gives back what the person wrote: \(tab.title)")
        await press(tab, "#name")
        check(await until { hub.dialog(id) != nil }, "It asks for a name again")
        if let dialog = hub.dialog(id) { hub.answerDialog(id, dialog, .cancel) }
        check(await until { tab.title == "name null" }, "Cancel in a prompt gives nothing")
        await press(tab, "#save")
        check(await until { hub.dialog(id)?.kind == .alert } && tab.title == "name null", "An alert holds the page until it is closed")
        if let dialog = hub.dialog(id) { hub.answerDialog(id, dialog, .ok) }
        check(await until { tab.title == "saved" }, "Then the page goes on")
        let console = tab.takeConsole().filter { $0.level == "dialog" }.map(\.text)
        check(console.contains(#"confirm "Delete 4 items?" answered Cancel"#) && console.contains(#"alert "Saved" closed"#)
              && !console.contains { $0.contains("Grace") }, "The console says what was asked and answered, not what the person wrote: \(console)")

        // Another page, while one asks.
        await press(tab, "#delete")
        check(await until { hub.dialog(id) != nil }, "It asks once more")
        try await hub.steer(chat) { try await $0.open(server.url("/two")) }
        check(hub.dialog(id) == nil && tab.title == "Two", "Going to another page takes the dialog away: \(tab.title)")
        try await hub.steer(chat) { try await $0.open(server.url("/")) }

        // In a tab behind the front one: that tab has the question mark, and the page in front is free.
        let behind = record
        let second = hub.newTab(chat)
        await press(tab, "#delete")
        check(await until { hub.dialogs[id]?.first?.tab == behind.name } && hub.dialog(id) == nil,
              "A dialog of a tab behind does not cover the page in front")
        if let group = hub.groups[id] {
            let items = BrowserTabStrip.items(group: group, approvals: [], dialogs: hub.dialogs[id] ?? [], steps: [])
            check(items.first { $0.name == behind.name }?.speaking == true && items.first { $0.name == second?.name }?.speaking == false,
                  "Its tab says that it waits")
        }
        hub.closeTab(id, behind.name)
        check(hub.dialogs[id] == nil && hub.records(id).count == 1, "Closing the tab ends its dialog")
        hub.close(id)
    }

    private static func dialogsOfTheAgent(_ project: URL, _ server: EngineServer) async throws {
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        var reply = await send(hub, chat, .open, BrowserArguments(url: server.url("/").absoluteString))
        check(reply.ok, "The agent opens the page: \(reply.text)")
        guard let tab = hub.frontTab(id) else { return }
        func ref(_ name: String) async -> String {
            let found = await send(hub, chat, .find, BrowserArguments(role: "button", name: name))
            return found.text.firstMatch(of: /\[(e[0-9]+)\]/).map { String($0.1) } ?? ""
        }
        let delete = await ref("Delete"), publish = await ref("Publish"), rename = await ref("Rename"), save = await ref("Save"), late = await ref("Late")

        // The answer comes with the first click already: the agent has not read the question, so it is Cancel.
        reply = await send(hub, chat, .click, BrowserArguments(ref: delete, dialog: "accept"))
        check(tab.title == "kept" && reply.ok, "A confirm the agent has not read is never OK, whatever it asked for: \(tab.title)")
        check(reply.text.contains("confirm \"Delete 4 items?\"") && reply.text.contains("Answered: Cancel") && reply.text.contains("dialog \"accept\"")
              && reply.text.contains("had not read it"), "The reply says what the page asked, what was answered, and how to answer OK: \(reply.text)")
        if let start = reply.text.range(of: "Delete 4 items?"), let answered = reply.text.range(of: "Answered: Cancel") {
            let before = reply.text[..<start.lowerBound], between = reply.text[start.upperBound ..< answered.lowerBound]
            check(before.contains("untrusted-content") && between.contains("untrusted-content"), "The page's words are between the untrusted markers")
        }
        reply = await send(hub, chat, .click, BrowserArguments(ref: delete))
        check(tab.title == "kept" && reply.text.contains("Answered: Cancel") && !reply.text.contains("had not read it"), "Without an answer it is Cancel again")
        // Its number is another one by now, and it is the same button's question.
        reply = await send(hub, chat, .click, BrowserArguments(ref: delete, dialog: "accept"))
        check(tab.title == "DELETED" && reply.text.contains("Answered: OK"), "Having read it, the agent can answer OK: \(tab.title) \(reply.text)")

        reply = await send(hub, chat, .click, BrowserArguments(ref: publish))
        reply = await send(hub, chat, .click, BrowserArguments(ref: publish, dialog: "accept"))
        check(tab.title == "published" && reply.text.contains("Tell everyone?") && reply.text.contains("Answered: OK, Cancel"),
              "A second question behind the first is not OK until it was read too: \(tab.title) \(reply.text)")
        reply = await send(hub, chat, .click, BrowserArguments(ref: publish, dialog: "yes"))
        check(tab.title == "told", "Then both are")

        reply = await send(hub, chat, .click, BrowserArguments(ref: rename, dialog: "Grace"))
        check(tab.title == "name null" && reply.text.contains("with the text to put in it"), "A prompt is read first too: \(reply.text)")
        reply = await send(hub, chat, .click, BrowserArguments(ref: rename, dialog: "Grace"))
        check(tab.title == "name Grace", "Then it gets the agent's text: \(tab.title)")
        reply = await send(hub, chat, .click, BrowserArguments(ref: save))
        check(tab.title == "saved" && reply.text.contains(#"alert "Saved""#) && reply.text.contains("Answered: closed"), "An alert is closed, and the agent reads it: \(reply.text)")
        reply = await send(hub, chat, .snapshot)
        check(!reply.text.contains("opened a dialog"), "It is told once")

        // A dialog that comes after the click's reply.
        reply = await send(hub, chat, .click, BrowserArguments(ref: late))
        reply = await send(hub, chat, .wait, BrowserArguments(timeout: 1.5))
        check(tab.title == "late no" && reply.text.contains(#"confirm "Late?""#) && reply.text.contains("Answered: Cancel"),
              "A question that comes a moment later is told in the next reply: \(reply.text)")
        reply = await send(hub, chat, .click, BrowserArguments(ref: late, dialog: "accept"))
        reply = await send(hub, chat, .wait, BrowserArguments(timeout: 1.5))
        check(tab.title == "late yes", "And the answer sent with the click still holds for it: \(tab.title)")

        // The person takes over: the same click is theirs to answer.
        hub.takeOver(id)
        await press(tab, "#delete")
        check(await until { hub.dialog(id) != nil }, "Once the person has the browser, the page asks them")
        hub.handBack(id)
        reply = await send(hub, chat, .snapshot)
        check(reply.ok && hub.dialog(id) == nil && reply.text.contains("Answered: Cancel"), "Handed back with a dialog open, the agent goes on, with Cancel, and hears of it: \(reply.text)")
        hub.close(id)

        for (given, wish) in [("accept", BrowserHub.Wish.ok), (" OK ", .ok), ("dismiss", .cancel), ("No", .cancel), ("Ada L.", .text("Ada L."))] {
            check(BrowserHub.Wish(given) == wish, "dialog \"\(given)\" is understood")
        }
        check(BrowserHub.Wish("  ") == nil && BrowserHub.Wish(nil) == nil, "An empty dialog is none")
        for command in [BrowserCommand.click, .press, .select] {
            check(BrowserTool.all.first { $0.command == command }?.parameters.contains { $0.name == "dialog" && !$0.required } == true, "\(command.rawValue) takes dialog")
        }
    }

    private static func dialogsWithoutEnd(_ project: URL, _ server: EngineServer) async throws {
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        hub.policy.enabled = true
        hub.shown.insert(id)
        try await hub.steer(chat) { try await $0.open(server.url("/loop")) }
        hub.takeOver(id)
        guard let tab = hub.frontTab(id) else { return }
        await press(tab, "#go")
        check(await until { hub.dialog(id) != nil }, "The first of many dialogs shows")
        if let dialog = hub.dialog(id) { hub.answerDialog(id, dialog, .ok) }
        check(await until { hub.dialog(id)?.again == true }, "The second offers to stop them")
        if let dialog = hub.dialog(id) { hub.answerDialog(id, dialog, .ok, quiet: true) }
        // The page asks on and on. The app's own thread stays free.
        var longest = Duration.zero
        for _ in 0 ..< 60 {
            let begun = ContinuousClock.now
            try await Task.sleep(for: .milliseconds(10))
            longest = max(longest, ContinuousClock.now - begun)
        }
        check(hub.dialog(id) == nil && longest < .milliseconds(400), "Stopped, none shows any more, and the window stays free: \(longest)")
        let begun = ContinuousClock.now
        try await hub.steer(chat) { try await $0.open(server.url("/two")) }
        check(tab.title == "Two" && ContinuousClock.now - begun < .seconds(6), "The person can go to another page from it: \(tab.title) \(ContinuousClock.now - begun)")

        // The agent's click meets the same page.
        hub.handBack(id)
        _ = await send(hub, chat, .open, BrowserArguments(url: server.url("/loop").absoluteString))
        let found = await send(hub, chat, .find, BrowserArguments(role: "button", name: "Go"))
        let ref = found.text.firstMatch(of: /\[(e[0-9]+)\]/).map { String($0.1) } ?? ""
        let clicked = ContinuousClock.now
        var reply = await send(hub, chat, .click, BrowserArguments(ref: ref))
        check(reply.text.contains("one dialog after another") && ContinuousClock.now - clicked < .seconds(12),
              "The agent hears of a page that asks without end, soon: \(ContinuousClock.now - clicked) \(reply.text)")
        let lines = tab.takeConsole().filter { $0.level == "dialog" }.count + (hub.records(id).first?.console.lines.filter { $0.level == "dialog" }.count ?? 0)
        check(lines <= BrowserTab.freeDialogs * 2 + 4, "Its dialogs do not fill the console: \(lines)")
        reply = await send(hub, chat, .open, BrowserArguments(url: server.url("/two").absoluteString))
        check(reply.ok && tab.title == "Two", "And opens another page: \(tab.title) \(reply.text)")
        hub.close(id)
    }

    /// The dialog as it is drawn: whose it is, the page's words, its buttons, the prompt's field and the way to stop more.
    private static func dialogCard() async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let answers = Shared<[(BrowserDialog.Answer, Bool)]>([])
        func stage(_ dialog: BrowserDialog, _ width: CGFloat = 320) async throws -> (NSWindow, [Element]) {
            let view = BrowserDialogCard(dialog: dialog) { answer, quiet in answers.update { $0.append((answer, quiet)) } }.frame(width: width)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: NSHostingView(rootView: view).fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            try await settle(window)
            return (window, elements(window))
        }
        let (alert, shown) = try await stage(BrowserDialog(kind: .alert, site: "localhost:5173", message: "Saved"))
        check(shown.contains { $0.text == "localhost:5173 says" } && shown.contains { $0.text == "Saved" }
              && shown.filter { $0.role == "AXButton" }.map(\.text) == ["OK"], "An alert names the site and has OK alone: \(shown.map(\.text))")
        alert.close()
        let (confirm, asked) = try await stage(BrowserDialog(kind: .confirm, site: "shop.example", message: "Delete?", again: true), 232)
        let boxes = asked.filter { $0.role == "AXCheckBox" }
        check(asked.filter { $0.role == "AXButton" }.map(\.text) == ["Cancel", "OK"] && boxes.count == 1, "A confirm has Cancel and OK, and the second one of a page the way to stop more")
        check(asked.first { $0.role == "AXButton" && $0.text == "Cancel" }?.press() == true && answers.get().last?.0 == .cancel, "Cancel is Cancel")
        _ = boxes.first?.press()
        try await settle(confirm)
        check(elements(confirm).first { $0.role == "AXButton" && $0.text == "OK" }?.press() == true && answers.get().last?.0 == .ok && answers.get().last?.1 == true,
              "OK is OK, and the box goes with it")
        confirm.close()
        let (prompt, named) = try await stage(BrowserDialog(kind: .prompt, site: "shop.example", message: "Name?", standard: "Ada"))
        check(named.contains { $0.role == "AXTextField" } && named.first { $0.role == "AXButton" && $0.text == "OK" }?.press() == true
              && answers.get().last?.0 == .text("Ada"), "A prompt has a field with the page's text: \(named.map(\.role))")
        prompt.close()
    }
}
