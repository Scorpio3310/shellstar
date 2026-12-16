import AppKit
import SwiftUI

// Handing the browser back by writing in the chat: the person has taken the browser over and presses Return in the
// chat's terminal. The agent, which waits for the browser, gets it back; a callout under its mark in the address says
// why for a few seconds, with Take Over to keep it; and the agent reads so at the end of its next reply.
extension Tests {
    static func browserHandBack(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("hand-back")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        handBackKeys()
        try await handBackTerminal(root)
        try await handBackReplies(root)
        try await handBackCallout(root)
    }

    /// Which keys send what the person wrote: Return, and Enter on the keypad, alone.
    private static func handBackKeys() {
        func submits(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], composing: Bool = false) -> Bool {
            TerminalKeys.submits(keyCode: code, modifiers: modifiers, composing: composing)
        }
        check(submits(36) && submits(76, [.numericPad, .function]) && submits(36, .capsLock),
              "Return, and Enter on the keypad, send what the person wrote, Caps Lock or not")
        check(!submits(36, .shift) && !submits(36, .option) && !submits(36, .control) && !submits(36, .command)
              && !submits(76, [.shift, .numericPad]),
              "With Shift, Option, Control or Command, Return makes a new line or is a shortcut, and sends nothing")
        check(!submits(36, composing: true), "While an input method composes, Return is the input method's")
        check(!submits(49) && !submits(0) && !submits(53), "Other keys send nothing")
    }

    /// The window's key path: Return in the shown chat's terminal hands that chat's browser back, and nothing else does.
    private static func handBackTerminal(_ root: URL) async throws {
        let state = PickerState(store: Store(root.appendingPathComponent("config")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "pi", phase: .running)
        let other = OpenChat.still(folder: root.path, model: "m", tool: "codex", phase: .running)
        state.terminals.add(chat)
        state.terminals.add(other)
        state.show(chat)
        defer { for each in state.terminals.chats { state.terminals.close(each) } }
        // The window's own hub keeps its pages on disk: no tab is made in it. Who has the browser needs none.
        let hub = state.browsers, id = chat.id
        hub.shown.formUnion([id, other.id])
        defer { hub.close(id); hub.close(other.id) }
        func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ text: String = "\r") -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                             characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        }

        hub.takeOver(id)
        hub.takeOver(other.id)
        check(state.terminals.shown?.id == id && hub.owner(of: id) == .user && hub.owner(of: other.id) == .user,
              "The person has both chats' browsers, and the first chat is shown")
        check(state.terminals.intercept(key(36, .shift), responder: chat.view), "Shift-Return is still answered by the app with a line feed")
        for modifiers: NSEvent.ModifierFlags in [.option, .control, .command] {
            _ = state.terminals.intercept(key(36, modifiers), responder: chat.view)
        }
        _ = state.terminals.intercept(key(0, [], "a"), responder: chat.view)
        check(hub.owner(of: id) == .user && hub.wroteBack.isEmpty,
              "Shift-, Option-, Control- and Command-Return, and the other keys, leave the browser the person's")
        // What reaches the program without the Return key: a bracketed paste with Returns in it, a dropped file, bytes
        // the app types, and the terminal's own replies to the program's questions, a cursor report and its attributes.
        chat.view.feed(text: "\u{1b}[?2004h")
        chat.view.pasteText("first line\rsecond line\r")
        _ = chat.drop([URL(fileURLWithPath: "/tmp/picture.png")])
        chat.view.send(txt: "typed\r")
        chat.view.feed(text: "\u{1b}[6n\u{1b}[c")
        try await Task.sleep(for: .milliseconds(100))
        check(hub.owner(of: id) == .user && hub.wroteBack.isEmpty,
              "A paste with Returns in it, a dropped file, typed bytes and the terminal's replies leave it the person's")
        check(!state.terminals.intercept(key(36), responder: NSOutlineView()) && hub.owner(of: id) == .user,
              "So does Return with the keyboard elsewhere in the window")
        check(!state.terminals.intercept(key(36), responder: other.view) && hub.owner(of: other.id) == .user,
              "Return in the terminal of a chat that is not shown is not taken for it")

        check(!state.terminals.intercept(key(36), responder: chat.view), "Return in the chat's terminal stays the program's")
        check(hub.owner(of: id) == .agent && hub.wroteBack == [id] && hub.owner(of: other.id) == .user,
              "It hands the chat's browser back to its agent, and the other chat's stays the person's")
        check(!state.terminals.intercept(key(76), responder: chat.view) && hub.owner(of: id) == .agent,
              "Another Return, while the agent has the browser, changes nothing")

        hub.paused.insert(id)
        _ = state.terminals.intercept(key(36), responder: chat.view)
        check(hub.paused == [id] && hub.owner(of: id) == .agent,
              "While the person is asked whether to take over, Return in the terminal answers nothing: the question waits for its own answer")
        hub.paused.remove(id)
    }

    /// What the agent is told: how it gets the browser back while the person has it, and that it has it back.
    private static func handBackReplies(_ root: URL) async throws {
        let project = root.appendingPathComponent("shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let bench = HubBench(project, tool: "pi")
        let hub = bench.hub, id = bench.chat.id
        let other = OpenChat.still(folder: project.path, model: "mini", tool: "codex", phase: .running)
        defer { hub.close(id); hub.close(other.id) }
        await bench.shop()
        let page = bench.page
        page.targets["e1"] = PageTarget(x: 100, y: 50, visible: true, enabled: true, editable: false, covered: false, tag: "button")
        check(hub.shown.contains(id) && hub.owner(of: id) == .agent, "The pane shows the agent's first page, and the agent has the browser")

        hub.wrote(in: id)
        let unchanged = await bench.send(.status)
        check(hub.owner(of: id) == .agent && hub.wroteBack.isEmpty && !unchanged.text.contains(BrowserHub.wroteLine),
              "Writing in the chat while the agent has the browser changes nothing, and tells the agent nothing")

        hub.takeOver(id)
        hub.takeOver(other.id)
        let refused = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(!refused.ok && refused.error == .userControl && refused.text.contains("Wait until they hand it back")
              && refused.text.contains("ask them in the chat what to do: when they write to you there, the browser is yours again."),
              "Refused while the person has the browser, the agent is told that the person's words in the chat give it back")
        let status = await bench.send(.status)
        check(status.text.contains("The person has the browser now: wait until they hand it back, or ask them in the chat. "
                                   + "When they write to you there, the browser is yours again."),
              "Status says so too")

        hub.wrote(in: id)
        check(hub.owner(of: id) == .agent && hub.wroteBack == [id] && hub.owner(of: other.id) == .user,
              "Writing in the chat hands the chat's browser back, the address says so, and another chat's browser stays the person's")
        let clicked = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(clicked.ok && page.clicks.count == 1 && clicked.text.hasSuffix("\n" + BrowserHub.wroteLine),
              "The agent's next command runs, and its reply ends with the line that the person handed the browser back by writing in the chat")
        check(hub.wroteBack.isEmpty && BrowserTurn.mode(hub, id, live: true) == .driving,
              "Once the agent acts, the mark says what it does instead")
        check(!(await bench.send(.status)).text.contains(BrowserHub.wroteLine), "The line is said once")

        hub.takeOver(id)
        hub.wrote(in: id)
        BrowserTurn.act(.agent, hub, id)
        let kept = await bench.send(.click, BrowserArguments(ref: "e1"))
        check(hub.owner(of: id) == .user && hub.wroteBack.isEmpty && kept.error == .userControl
              && !kept.text.contains(BrowserHub.wroteLine) && page.clicks.count == 1,
              "Take Over keeps the browser the person's, and the agent is not told it had it back")
        hub.handBack(id)
        let back = await bench.send(.status)
        check(hub.owner(of: id) == .agent && !back.text.contains(BrowserHub.wroteLine),
              "Nor after Hand Back")

        hub.takeOver(id)
        hub.shown.remove(id)
        hub.wrote(in: id)
        check(hub.owner(of: id) == .agent && hub.wroteBack.isEmpty, "With the pane hidden the browser goes back all the same, and nothing new shows")
        check((await bench.send(.status)).text.hasSuffix("\n" + BrowserHub.wroteLine), "The agent is told")
        hub.shown.insert(id)

        hub.notice = .milliseconds(150)
        hub.takeOver(id)
        hub.wrote(in: id)
        check(hub.wroteBack == [id], "The address says why the agent has the browser again")
        check(await until(.seconds(3)) { hub.wroteBack.isEmpty } && hub.owner(of: id) == .agent
              && BrowserTurn.mode(hub, id, live: false) == .waiting,
              "A few seconds later it no longer does, and the agent keeps the browser")
        _ = await bench.send(.status)

        hub.paused.insert(id)
        hub.wrote(in: id)
        let asked = await bench.send(.status)
        check(hub.paused == [id] && hub.owner(of: id) == .agent && hub.wroteBack.isEmpty && !asked.text.contains(BrowserHub.wroteLine),
              "While the person is asked whether to take over, words in the chat answer nothing")
        hub.paused.remove(id)
        hub.handBack(other.id)
    }

    /// The callout under the mark after the person's words in the chat: what it says, its Take Over, and that it
    /// leaves the keyboard where it was.
    private static func handBackCallout(_ root: URL) async throws {
        let takeOver = "Use the page yourself. Pi can still read it, but acts in it only after you hand it back."
        check(BrowserTurn.words(.wroteBack, "Pi") == ("Pi has the browser again", "you wrote in the chat", "Take Over", takeOver)
              && BrowserTurn.spoken(.wroteBack, "Pi") == "Pi has the browser again, you wrote in the chat"
              && BrowserTurn.heading(.wroteBack, "Pi") == ("Pi has the browser again", "You wrote in the chat"),
              "The callout says the agent has the browser again and why, and offers Take Over")

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let hub = BrowserHub(persistent: false)
        let state = PickerState(store: Store(root.appendingPathComponent("callout-config")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "pi", phase: .running)
        _ = hub.tab(for: chat)
        hub.shown.insert(chat.id)
        defer { hub.close(chat.id) }
        hub.takeOver(chat.id)
        // The toolbar as the pane has it, with the terminal's stand-in beside it holding the keyboard.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let toolbar = NSHostingView(rootView: VStack(spacing: 0) {
            BrowserToolbar(state: state, chat: chat, page: BrowserPageWatch(), go: { _ in }, submit: { _ in })
                .padding(.horizontal, BrowserTabStrip.inset).padding(.vertical, 8)
                .zIndex(1)
            Color.gray.frame(height: 120)
        }
        .environment(\.browserHub, hub))
        toolbar.frame = NSRect(x: 0, y: 0, width: 520, height: 170)
        let terminal = NSTextView(frame: NSRect(x: 0, y: 170, width: 520, height: 30))
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 200))
        content.addSubview(toolbar)
        content.addSubview(terminal)
        window.contentView = content
        defer { window.contentView = nil; window.close() }
        check(window.makeFirstResponder(terminal), "The terminal's stand-in has the keyboard")
        try await settle(window)
        var found = elements(window)
        check(!found.contains { $0.text == "Pi has the browser again, you wrote in the chat" }
              && found.contains { $0.role == "AXButton" && $0.text == "Hand Back" },
              "While the person has the browser there is no callout, and the address offers Hand Back")

        hub.wrote(in: chat.id)
        check(BrowserTurn.mode(hub, chat.id, live: false) == .wroteBack && BrowserTurn.mode(hub, chat.id, live: true) == .wroteBack
              && BrowserTurn.Mode.wroteBack.owner == .agent,
              "Handed back by the person's words, the browser is the agent's, and the mark says why")
        try await settle(window)
        found = elements(window)
        let callout = found.first { $0.text == "Pi has the browser again, you wrote in the chat" && $0.role != "AXButton" }
        let takeOvers = found.filter { $0.role == "AXButton" && $0.text == "Take Over" }
        let mark = found.first { $0.role == "AXButton" && $0.text == "Pi has the browser again, you wrote in the chat" }
        check(callout != nil && takeOvers.count == 2 && mark != nil && !found.contains { $0.text == "Hand Back" },
              "A callout says so under the mark, with Take Over, and Take Over is at the address's end too: \(found.map(\.text).filter { !$0.isEmpty })")
        if let callout, let mark {
            check(callout.frame.minY < mark.frame.minY && callout.frame.minX < mark.frame.midX && callout.frame.maxX > mark.frame.midX,
                  "The callout is under the mark: \(callout.frame) under \(mark.frame)")
        }
        let popovers = NSApp.windows.filter { String(describing: type(of: $0)).contains("Popover") }
        check(window.firstResponder === terminal && popovers.isEmpty,
              "It is no popover or window of its own and takes nothing: the keyboard stays in the terminal: \(String(describing: window.firstResponder)), \(popovers)")
        // The callout's own Take Over: the one lower down.
        let lower = takeOvers.min { $0.frame.minY < $1.frame.minY }
        check(lower?.press() == true && hub.owner(of: chat.id) == .user && hub.wroteBack.isEmpty,
              "One click on its Take Over keeps the browser the person's")
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.role == "AXButton" && $0.text == "Hand Back" } && found.contains { $0.role == "AXButton" && $0.text == "You have the browser, Pi waits" }
              && !found.contains { $0.text == "Pi has the browser again, you wrote in the chat" } && window.firstResponder === terminal,
              "And the callout goes: the address is the person's again, with Hand Back, and the keyboard is still in the terminal")
        hub.handBack(chat.id)
    }
}
