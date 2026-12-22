import AppKit
import SwiftUI
import WebKit

// ⌘R, ⌘F and ⌘+, ⌘− and ⌘0 are the page's while the keyboard is in the browser, and the window's everywhere else.
extension Tests {
    static func browserKeys(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("keys")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let server = try EngineServer()
        defer { server.stop() }
        server.put("/", title: "Words", "<p>One apple, two Apples.</p><p style=\"margin-top:3000px\">An apple pie.</p>")
        let state = PickerState(store: Store(temp.appendingPathComponent("keys config")), handoff: { _ in fatalError("Unexpected launch") },
                                chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let hub = state.browsers, chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running), id = chat.id
        check(!hub.persistent, "The window's own browser keeps nothing on disk in the checks")
        hub.policy.enabled = true
        state.terminals.add(chat)
        state.show(chat)
        hub.shown.insert(id)
        defer { hub.close(id) }
        try await hub.steer(chat) { try await $0.open(server.url("/")) }
        guard let tab = hub.frontTab(id) else { return check(false, "The page opens") }
        let size = state.terminals.fontSize

        // The keyboard in the terminal: the commands are the window's.
        check(state.browserKeys == nil && state.title(.reload) == Command.reload.title && state.title(.biggerText) == "Bigger", "With the keys elsewhere the menus say what they always did")
        let before = tab.generation
        state.perform(.biggerText)
        check(state.terminals.fontSize == size + 1 && tab.webView.pageZoom == 1 && tab.generation == before, "⌘+ is the terminal's text then")
        state.perform(.smallerText)

        // The page has them: the find bar's field stands for it, since no window here has the keyboard.
        hub.findKeys = id
        check(state.browserKeys == id && state.title(.reload) == "Reload Page" && state.title(.biggerText) == "Zoom In" && state.title(.smallerText) == "Zoom Out"
              && state.title(.defaultText) == "Actual Size" && state.title(.newChat) == "New Chat", "With the keys in the browser the menus name what they do there")
        state.perform(.biggerText)
        state.perform(.biggerText)
        check(tab.webView.pageZoom == 1.25 && state.terminals.fontSize == size, "⌘+ makes the page bigger, and leaves the terminal's text")
        let point = try await enginePoint(tab, "p")
        check(point.x > 0 && point.y > 0, "The page still says where its parts are")
        state.perform(.defaultText)
        state.perform(.smallerText)
        check(tab.webView.pageZoom == 0.85, "⌘0 gives its own size back, and ⌘− makes it smaller")
        for _ in 0 ..< 20 { state.perform(.smallerText) }
        check(tab.webView.pageZoom == 0.5 && !state.enabled(.smallerText) && state.enabled(.biggerText), "It ends at half size")
        state.perform(.defaultText)
        state.perform(.reload)
        check(await until { tab.generation > before && !tab.loading }, "⌘R loads the page again")

        state.perform(.find)
        state.perform(.find)
        check(hub.finds[id]?.asked == 2, "⌘F opens the find bar over the page, and puts the keys back in it")
        func chosen() async -> String { await engineValue(tab, "getSelection().toString() + ' ' + [...document.querySelectorAll('p')].indexOf(getSelection().anchorNode?.parentElement)") }
        hub.finds[id]?.query = "app"
        await hub.find(id, typed: true)
        hub.finds[id]?.query = "apple"
        await hub.find(id, typed: true)
        let first = await chosen()
        let place = await engineValue(tab, "getSelection().anchorOffset")
        await hub.find(id)
        await hub.find(id)
        let third = await chosen()
        await hub.find(id)
        let round = await engineValue(tab, "getSelection().anchorOffset")
        await hub.find(id, back: true)
        let back = await chosen()
        check(first == "apple 0" && place == "4" && third == "apple 1" && round == "4" && back == "apple 1" && hub.finds[id]?.missing == false,
              "Typing on stays at the match, the next ones follow, round the end and back: \(first) \(place), \(third), \(round), \(back)")
        hub.finds[id]?.query = "pear"
        await hub.find(id, typed: true)
        check(hub.finds[id]?.missing == true, "Words the page has not are said so")
        let focus = hub.pageFocus[id] ?? 0
        hub.closeFind(id)
        check(hub.finds[id] == nil && hub.findKeys == nil && hub.pageFocus[id] == focus + 1 && state.browserKeys == nil, "Closed, the keyboard goes back to the page")
        check(WKWebView.instancesRespond(to: NSSelectorFromString("_hideFindUI")), "This WebKit can take away the yellow mark of the last match")
        hub.findKeys = id
        state.browsers.shown.remove(id)
        check(state.browserKeys == nil, "With the browser hidden nothing is the page's")
        hub.findKeys = nil

        // A page's own dialog has the window's Return and Escape while it shows, and never the terminal's.
        hub.shown.insert(id)
        guard let record = hub.records(id).first else { return check(false, "The tab is there") }
        func key(_ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                             characters: code == 53 ? "\u{1b}" : "\r", charactersIgnoringModifiers: code == 53 ? "\u{1b}" : "\r", isARepeat: false, keyCode: code)!
        }
        var answers: [BrowserDialog.Answer] = []
        for code in [UInt16(36), 53] {
            var dialog = BrowserDialog(kind: .confirm, site: "localhost", message: "Delete?")
            dialog.tab = record.name
            Task { answers.append(await hub.waits(record, dialog)) }
            check(await until { hub.dialog(id) != nil }, "A page asks")
            check(!state.key(key(code), focus: .terminal) && hub.dialog(id) != nil, "With the keyboard in the terminal the key is that program's")
            check(state.key(key(code), focus: .window) && hub.dialog(id) != nil, "In the dialog's first moment it answers nothing")
            try await Task.sleep(for: BrowserDialog.unread)
            check(state.key(key(code), focus: .window), "With the keyboard in the window it is the dialog's")
            check(await until { hub.dialog(id) == nil }, "Which goes")
        }
        check(await until { answers.count == 2 } && answers == [.ok, .cancel], "Return is OK and Escape Cancel: \(answers)")

        // Block Internet, as the window has it, is the browser's too.
        state.network.blocked = [id]
        check(hub.offline == [id] && hub.barred(id, URL(string: "https://example.com")!) && !hub.barred(id, server.url("/")), "Block Internet of a chat closes its browser to other sites")
        state.network.blocked = []
        check(hub.offline.isEmpty && !hub.barred(id, URL(string: "https://example.com")!), "And opens it again")
    }
}
