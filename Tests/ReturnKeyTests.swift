import AppKit
import SwiftUI
import Foundation

/// Return, ⌘Return and Escape by the window's own key handling, after the person has changed something in the sheet: SwiftUI can keep the
/// action of a button's key as it was first drawn, while a click has the newest. What happens has to be what stands there.
/// Go On Without Me has its own of these (`awayReturn`).
extension Tests {
    /// A window that is never shown, with a sheet's content in it.
    @MainActor static func keyWindow(_ view: some View, _ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        return window
    }
    @MainActor static func press(_ window: NSWindow, _ flags: NSEvent.ModifierFlags = [], escape: Bool = false) {
        let letters = escape ? "\u{1B}" : "\r"
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                     characters: letters, charactersIgnoringModifiers: letters, isARepeat: false, keyCode: escape ? 53 : 36)!
        _ = window.performKeyEquivalent(with: event)
    }
    @MainActor static func closed(_ window: NSWindow) { window.contentView = nil; window.close() }

    static func returnKeys(_ root: URL) async throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try await returnLater()
        try await returnPlan(root)
        try await returnSize()
        try await returnCheck()
        try await returnResume(root)
    }

    /// Run Later: the hour that stands on the button, also when that is tomorrow's by now, which reads the same.
    static func returnLater() async throws {
        let kept = LaterFacts(keeping: Fence.Setting(.keepUnasked), check: ProjectCheck(command: "npm test")), day = Calendar.current.startOfDay(for: Date())
        func at(_ hour: Int, _ minute: Int) -> Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)! }
        for (before, after, late) in [(nil, 21, false), (22, 20, false), (19, 19, true)] as [(Int?, Int, Bool)] {
            let now = late ? at(19, 1) : at(18, 0)
            var port = RunLater.Port(facts: { _ in kept }, ground: { _ throws(LaterFault) in throw .fence }, open: { _, _, _ throws(LaterFault) in throw .fence }, changed: { _ in nil }, answers: { _ in false },
                                     mac: { _ in LaterMac() }, awake: { _ in }, save: { _ in }, tell: { _, _ in })
            port.moment = { LaterMoment(date: now, awake: 0, clock: 0) }
            let later = RunLater(LaterList(), port: port), task = laterTask()
            var list = LaterList(tasks: [task])
            list.settings.hour = before
            later.pretend(list, ready: [task.id: LaterReadiness(kept, harness: task.harness, project: task.project)])
            let window = keyWindow(EmptyView(), CGSize(width: 620, height: 500)), host = NSHostingView(rootView: RunLaterSheet(later: later, at: at(18, 0)))
            window.contentView = host
            try await settle(window)
            var settings = later.list.settings
            settings.hour = after
            later.set(settings)
            host.rootView = RunLaterSheet(later: later, at: now)
            try await settle(window)
            press(window)
            try await settle(window)
            let wanted = LaterSettings.next(after, after: now, calendar: .current)
            check(later.list.armed == wanted && later.list.night == nil, "Run Later, from \(before.map { "\($0):00" } ?? "now") to \(after):00 at \(late ? "19:01" : "18:00"): Return starts at what stands on the button: \(String(describing: later.list.armed)), \(String(describing: wanted)), \(later.list.night == nil)")
            later.stop()
            closed(window)
        }
    }

    /// A plan's card: Start goes on in the mode that was picked beside it.
    static func returnPlan(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("plan")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        for picked in [ChatApproval.Option.once, .session] {
            let harness = FakeChatEngine(harness: "claude"), talk = ChatSessionController(harness: "claude", folder: "/someone/cart", model: "m") { _ in harness }
            var asked = ChatApproval(tool: nil, kind: .other, summary: "Start on the plan", options: [.session, .once, .deny])
            asked.plan = "1. Look at the cart"
            let approval = asked, chat = OpenChat.still(folder: "/someone/cart", model: "m", tool: "claude", phase: .running)
            Task { try await talk.send("Plan it"); await harness.say(.approval(id: "a", approval)) }
            _ = await until { talk.pendingApproval != nil }
            // The other one stands there first.
            talk.starts["a"] = picked == .once ? .session : .once
            let window = keyWindow(ChatPlanCard(state: state, chat: chat, conversation: talk, id: "a", approval: approval, plan: "1. Look at the cart").frame(width: 600), CGSize(width: 600, height: 400))
            try await settle(window)
            talk.starts["a"] = picked
            try await settle(window)
            press(window, .command)
            try await settle(window)
            let told = await harness.asked.filter { $0.hasPrefix("respond") }
            check(told == ["respond a \(picked)"], "A plan: ⌘Return starts in the mode that stands beside Start, \(picked): \(told)")
            closed(window)
        }
        // A card without a plan: ⌘Return and Return start nothing, and Esc says no as ever.
        let harness = FakeChatEngine(harness: "claude"), talk = ChatSessionController(harness: "claude", folder: "/someone/cart", model: "m") { _ in harness }
        var asked = ChatApproval(tool: nil, kind: .other, summary: "Start without a plan", options: [.session, .once, .deny])
        asked.plan = ""
        let approval = asked, chat = OpenChat.still(folder: "/someone/cart", model: "m", tool: "claude", phase: .running)
        Task { try await talk.send("Plan it"); await harness.say(.approval(id: "a", approval)) }
        _ = await until { talk.pendingApproval != nil }
        check(talk.hint("Claude Code") == "Tell Claude Code what to do instead…", "no plan: the field speaks of none: \(talk.hint("Claude Code"))")
        let window = keyWindow(ChatPlanCard(state: state, chat: chat, conversation: talk, id: "a", approval: approval, plan: "").frame(width: 600), CGSize(width: 600, height: 400))
        try await settle(window)
        press(window, .command)
        press(window)
        try await settle(window)
        var told = await harness.asked.filter { $0.hasPrefix("respond") }
        check(told.isEmpty, "no plan: nothing starts by the keyboard: \(told)")
        press(window, escape: true)
        try await settle(window)
        told = await harness.asked.filter { $0.hasPrefix("respond") }
        check(told == ["respond a deny"], "no plan: Esc says no: \(told)")
        closed(window)
    }

    /// Custom Size: the size that stands in the fields, with the keyboard in a field as well, which keeps Return to itself.
    static func returnSize() async throws {
        for typing in [false, true] {
            var chosen: [BrowserViewport?] = []
            let window = keyWindow(BrowserCustomSize(start: CGSize(width: 390, height: 844)) { chosen.append($0) }, CGSize(width: 240, height: 200))
            try await settle(window)
            let fields = window.contentView!.descendants.compactMap { $0 as? NSTextField }.filter(\.isEditable)
            guard fields.count == 2 else { return check(false, "Custom Size has two fields: \(fields.count)") }
            window.makeFirstResponder(fields[0])
            fields[0].currentEditor()?.selectAll(nil)
            fields[0].currentEditor()?.insertText("500")
            if typing { (fields[0].currentEditor() as? NSTextView)?.insertNewline(nil) } else {
                window.makeFirstResponder(fields[1])
                try await settle(window)
                press(window)
            }
            try await settle(window)
            check(!chosen.isEmpty && chosen.allSatisfy { $0 == BrowserCustomSize.size(width: 500, height: 844) }, "Custom Size: Return\(typing ? " in a field" : "") sets the size in the fields: \(chosen)")
            closed(window)
        }
    }

    /// Check After Each Turn: Save is blue, and Return does it, with the command that stands in the field.
    static func returnCheck() async throws {
        let editor = CheckEditor(path: "/someone/cart", saved: nil, port: .init(trusted: { true }, fence: { .unproved("") }, runner: CheckRunner(environment: [:])))
        editor.command = "npm test"
        var saved: [String] = []
        let window = keyWindow(CheckSheet(editor: editor, project: "cart", save: { saved.append($0.command) }), CGSize(width: 540, height: 420))
        try await settle(window)
        editor.command = "npm run check"
        try await settle(window)
        press(window)
        check(saved == ["npm run check"], "Check After Each Turn: Return saves what stands in the field: \(saved)")
        closed(window)
    }

    /// Show All: Resume goes on with the chat that is highlighted.
    static func returnResume(_ root: URL) async throws {
        let desk = try await LabelDesk(root, "returns"), state = desk.state
        // What is resumed is handed to Terminal, by its id.
        state.setChatPlace(.terminal)
        await desk.open(desk.world.shop)
        let rows = state.shelf.made(state).rows.filter { state.blocker($0.chat) == nil }
        guard rows.count > 1 else { return check(false, "Show All has chats: \(rows.count)") }
        state.highlightedChat = rows[0].id
        let window = keyWindow(ChatBrowser(state: state), CGSize(width: 560, height: 420))
        try await settle(window)
        state.highlightedChat = rows[1].id
        try await settle(window)
        press(window)
        _ = await desk.soon(.seconds(5)) { !desk.handed.get().isEmpty || state.terminals.shown != nil }
        let gone = desk.handed.get().last ?? [state.terminals.shown?.session ?? "-"]
        check(gone.contains(rows[1].chat.id) && !gone.contains(rows[0].chat.id), "Show All: Return goes on with the chat that is highlighted: \(gone), not \(rows[0].chat.id)")
        closed(window)
        await state.terminals.closeAll()
    }
}
