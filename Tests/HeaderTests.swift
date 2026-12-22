import AppKit
import SwiftUI

// The window's header over a chat: the folder on the left with the harness and the path under it; at the end Chat |
// Terminal and the chat's tools, Keep Mac Awake, Network and Browser; in the middle a capsule only while the engine is not
// ready, with Start or Reload. The engine and the model lead the status bar, as one pop-up. `SHELLSTAR_TEST_ONLY=header`.
extension Tests {
    static func header(_ temp: URL) async throws {
        headerFacts()
        try await headerWindow(temp)
    }

    // MARK: What the capsule says

    private static func headerFacts() {
        func facts(_ state: Catalog.State, harness: String? = "Pi", model: String? = large, engine: String = "oMLX", startable: Bool = true,
                   starting: Bool = false, unresponsive: Bool = false, absent: Bool = false, status: String = "") -> ChatHeader.Facts {
            ChatHeader.Facts(harness: harness, model: model, engine: engine, startable: startable, catalog: Catalog(state: state, engine: engine),
                             starting: starting, unresponsive: unresponsive, absent: absent, status: status)
        }
        let running = facts(.ready, status: "Online")
        check(running.harness == "Pi" && running.model == large && running.engine == .running && running.words == "oMLX"
              && running.action == nil && running.status == "Online" && running.help == "Online",
              "Running: the harness, the model, and a green dot with the engine's name, with no button")
        let waiting = [facts(.offline, starting: true, status: "Starting…"), facts(.checking), facts(.loading)]
        check(waiting.allSatisfy { $0.engine == .waiting && $0.words == "oMLX" && $0.action == nil },
              "Waiting, while the engine starts, is checked or loads its models: a spinner and the engine's name, with no button")
        let stopped = facts(.offline, status: "Offline")
        check(stopped.engine == .trouble && stopped.words == "oMLX stopped" && stopped.action == .start && stopped.help == "oMLX is not running",
              "Stopped: an orange dot, “oMLX stopped” and Start, with the status's tooltip as before")
        let silent = facts(.ready, unresponsive: true, status: "Not responding")
        check(silent.engine == .trouble && silent.words == "oMLX not answering" && silent.action == nil && silent.status == "Not responding"
              && silent.help == "oMLX has not answered for a while. It may be busy with a long prompt.",
              "Not answering, after three checks in a row: “oMLX not answering”, with the tooltip that it may be busy, and no button")
        let late = facts(.timeout, status: "oMLX is not responding")
        check(late.engine == .trouble && late.words == "oMLX not answering" && late.action == .reload,
              "A first check that timed out says the same, with Reload")
        let missing = facts(.offline, absent: true), elsewhere = facts(.offline, engine: "Custom Endpoint", startable: false)
        check(missing.words == "oMLX not installed" && missing.action == .reload
              && elsewhere.words == "Custom Endpoint offline" && elsewhere.action == .reload,
              "An engine that is not installed, or that the app does not start, has Reload and no Start, and is not called stopped")
        let key = facts(.auth, status: "Check the oMLX API key")
        check(key.engine == .trouble && key.words == "Check the oMLX API key" && key.action == .reload,
              "Anything else wrong says what the status says, with Reload")
        check(facts(.ready, model: "").model == nil && facts(.ready, model: nil).model == nil && facts(.ready, model: "").harness == "Pi",
              "No model: the model's part is left out, and the harness stays")
        let alone = facts(.offline, harness: nil, model: nil)
        check(alone.harness == nil && alone.model == nil && alone.words == "oMLX stopped" && alone.action == .start,
              "No chat: the engine's part alone, with its button")
    }

    // MARK: In the window

    private static func headerWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("header")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Start runs the engine's own tool. Here it is a stand-in that notes that it ran.
        let note = root.appendingPathComponent("started").path, tool = root.appendingPathComponent("omlx-cli").path
        try "#!/bin/sh\necho \"$@\" >> '\(note)'\n".write(toFile: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        let engine = FakeEngine(kind: .omlx, capabilities: [.details, .start], runner: [tool], answer: { _ in Catalog(state: .offline) })
        // What the engine answers next. Nothing left is a check that timed out.
        let answers = Shared<[Catalog]>([]), asked = Shared(0)
        let store = Store(root.appendingPathComponent("settings"))
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in
                                    asked.update { $0 += 1 }
                                    var next = Catalog(state: .timeout)
                                    answers.update { if !$0.isEmpty { next = $0.removeFirst() } }
                                    return next
                                }, services: inert, engines: { _, _ in engine })
        // A folder in the home folder, which is only named: nothing in it is read.
        let folder = home + "/Sites/header-check-\(UUID().uuidString.prefix(8))", name = URL(fileURLWithPath: folder).lastPathComponent
        try store.record(folder, time: 1_700_000_000, limit: 10)
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "pi", phase: .running)
        terminals.add(chat)
        state.show(chat)

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())),
                                         size: LauncherLayout.chat)
        defer { window.contentViewController = nil; window.close() }
        func settled() async throws {
            // The room is measured a turn after the toolbar changes, and the toolbar takes the capsule's new width a turn later.
            // The toolbar is outside the content, so it is laid out with the window's frame.
            for _ in 0 ..< 2 {
                try await settle(window)
                window.contentView?.superview?.layoutSubtreeIfNeeded()
            }
        }
        try await settled()
        var found = elements(window)
        // The capsule's parts, which only it has: the engine's words, labelled with its name.
        func part(_ label: String) -> Element? { found.first { $0.text == label && $0.role != "AXButton" } }
        func button(_ label: String) -> Element? { found.first { $0.text == label && $0.role == "AXButton" } }
        /// The status bar's first item.
        func lead() -> Element? {
            // The bar is at the window's foot. Screen coordinates, whose y starts at the screen's foot: a window that is never
            // shown is still kept above the Dock, so its foot is where the screen's visible frame starts, not at 0.
            let parts = found.filter { $0.role == "AXMenuButton" && $0.frame.minY < window.frame.minY + 30 }
            return parts.count == 1 ? parts[0] : nil
        }
        func awake() -> Element? { found.first { $0.text == "Keep Mac Awake" && ["AXButton", "AXCheckBox"].contains($0.role) } }
        let labels = { window.toolbar?.items.map(\.label) ?? [] }
        let tools = ["Keep Mac Awake", "Network", "Browser"]
        /// An item with a view that stands beside the sidebar, not over it.
        func beside(_ item: NSToolbarItem) -> Bool { Tests.besideSidebar(item) }
        /// Every item after the sidebar's is in view, none in the toolbar's menu, and the chat's tools are three, in order.
        func inView(_ other: NSWindow? = nil) -> Bool {
            guard let toolbar = (other ?? window).toolbar, let visible = toolbar.visibleItems else { return false }
            let items = toolbar.items.filter(beside)
            let order = tools.compactMap { name in toolbar.items.firstIndex { $0.label == name } }
            return order.count == 3 && order == order.sorted() && items.allSatisfy(visible.contains)
        }
        /// Chat | Terminal's item, unlabelled, before the tools. Nil where the toolbar has none.
        func picker(_ other: NSWindow? = nil) -> NSToolbarItem? {
            guard let toolbar = (other ?? window).toolbar, let first = toolbar.items.firstIndex(where: { $0.label == tools[0] }) else { return nil }
            return toolbar.items[..<first].last { $0.label.isEmpty && beside($0) && !ToolbarMarker.marks($0.view!, .engine) }
        }
        /// The engine's capsule's item. Nil while it is not there.
        func capsule() -> NSToolbarItem? { window.toolbar?.items.first { $0.view.map { ToolbarMarker.marks($0, .engine) } ?? false } }

        check(window.title == name && window.subtitle == "Pi · ~/Sites/" + name && shortened(folder) == "~/Sites/" + name,
              "The title is the chat's folder, and the subtitle its harness and its path, with the home folder as ~")
        check(inView() && !labels().contains("Open Terminal Menu") && capsule() == nil && part("oMLX status") == nil
              && button("Start oMLX") == nil && button("Reload") == nil,
              "While the engine runs the toolbar has the chat's tools at its end, Keep Mac Awake, Network and Browser, and no capsule; Open Terminal Menu is in the File menu")
        check(lead()?.value == "oMLX, " + large && lead()?.help.hasPrefix("oMLX runs \(large).") == true,
              "The status bar starts with the engine and the model, one pop-up, which says them in its tooltip")
        check(found.filter { $0.text == large || $0.text.hasSuffix(": " + large) }.isEmpty,
              "The model is not said again after it in the bar")
        check(awake()?.value == "0", "Keep Mac Awake is off, and says so")
        terminals.keepAwake(chat, true)
        try await settled()
        found = elements(window)
        check(awake()?.value == "1" && chat.wakeful, "On, it says so, and the chat holds the Mac awake")
        check(awake()?.press() == true, "It can be pressed")
        try await settled()
        found = elements(window)
        check(!chat.keepsAwake && awake()?.value == "0", "Pressed, it lets the Mac sleep again")

        // Stopped: the capsule, with Start, in the middle of the toolbar.
        state.catalog = Catalog(state: .offline)
        try await settled()
        found = elements(window)
        let start = button("Start oMLX"), status = part("oMLX status")
        check(capsule() != nil && status?.value == "Not running" && status?.help == "oMLX is not running" && ChatHeader.Facts(state).words == "oMLX stopped",
              "Stopped, the capsule says so")
        check(start?.help == "Start oMLX" && found.filter { $0.text == "Start oMLX" }.count == 1 && !labels().contains("Start oMLX")
              && start.map { $0.frame.minX > status!.frame.maxX && abs($0.frame.midY - status!.frame.midY) < 3 } == true,
              "Start is in the capsule, after the engine's words, and not among the toolbar's buttons")
        check(lead()?.value == "oMLX stopped" && inView(), "The status bar's item says it too, without the model, and the tools stay in view")
        check(start?.press() == true, "Start can be pressed")
        for _ in 0 ..< 200 where (try? String(contentsOfFile: note, encoding: .utf8)) == nil { try await Task.sleep(for: .milliseconds(10)) }
        check((try? String(contentsOfFile: note, encoding: .utf8)) == "start\n", "Start runs the engine's own start command")
        for _ in 0 ..< 200 where state.starting { try await Task.sleep(for: .milliseconds(10)) }

        // Waiting after Start: the spinner, and no button.
        state.starting = true
        try await settled()
        found = elements(window)
        check(ChatHeader.Facts(state).engine == .waiting && part("oMLX status")?.value == "Starting…" && button("Start oMLX") == nil && button("Reload") == nil,
              "While the engine starts, the capsule says so, and offers nothing")
        state.starting = false
        // Asked, as the app asks an engine at its start, the toolbar has no capsule: only a start that was asked for shows one.
        state.catalog = Catalog(state: .checking)
        try await settled()
        check(capsule() == nil && ChatHeader.Facts(state).engine == .waiting, "While the engine is only being asked, no capsule")

        // Something else wrong: Reload, which asks the engine again.
        state.catalog = Catalog(state: .auth)
        try await settled()
        found = elements(window)
        let before = asked.get()
        check(button("Reload")?.help == "Reload (⌘R)" && button("Start oMLX") == nil && !labels().contains("Reload")
              && part("oMLX status")?.value == "Check the oMLX API key",
              "With a key to check, Reload is in the capsule, with its key in its tooltip, and not among the toolbar's buttons")
        // Pressed while the engine stays as it is: "Checking…" with a spinner while it is asked again, and a moment after.
        answers.set([Catalog(state: .auth)])
        check(button("Reload")?.press() == true, "Reload can be pressed")
        try await settled()
        found = elements(window)
        let checking = button("Checking…")
        check(checking?.enabled == false && button("Reload") == nil && checking?.help == "Asking oMLX again…",
              "Pressed, Reload says that the engine is being asked again, and cannot be pressed meanwhile")
        for _ in 0 ..< 200 where asked.get() == before { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: EngineCapsule.linger + .milliseconds(400))
        try await settled()
        found = elements(window)
        check(state.catalog.state == .auth && button("Reload")?.enabled == true && button("Checking…") == nil,
              "Once the answer is in, and a moment after, Reload is back, with the engine as it was")
        let again = asked.get()
        answers.set([Catalog(state: .ready)])
        check(button("Reload")?.press() == true, "Reload can be pressed again")
        for _ in 0 ..< 200 where asked.get() == again { try await Task.sleep(for: .milliseconds(10)) }
        for _ in 0 ..< 200 where state.catalog.state != .ready { try await Task.sleep(for: .milliseconds(10)) }
        check(asked.get() > before && state.catalog.state == .ready, "Reload asks the engine again")
        try await settled()
        check(capsule() == nil, "Running again, the capsule goes")

        // Not answering: three checks in a row without an answer.
        answers.set([])
        for _ in 0 ..< 3 { await state.refresh() }
        try await settled()
        found = elements(window)
        check(state.unresponsive && ChatHeader.Facts(state).words == "oMLX not answering" && part("oMLX status")?.value == "Not responding"
              && part("oMLX status")?.help == "oMLX has not answered for a while. It may be busy with a long prompt."
              && button("Reload") == nil && button("Start oMLX") == nil,
              "Not answering keeps the status's words and tooltip for VoiceOver, with no button while the models are still known")
        answers.set([Catalog(state: .ready)])
        await state.refresh()
        check(!state.unresponsive, "And answering again")

        // The status bar hidden: the model joins the subtitle, and the bar's item is gone with the bar.
        state.setStatusBar(false)
        try await settled()
        found = elements(window)
        check(window.subtitle == "Pi · \(large) · ~/Sites/" + name && lead() == nil,
              "With the status bar hidden the subtitle says the model too, between the harness and the path")
        state.setStatusBar(true)
        try await settled()
        check(window.subtitle == "Pi · ~/Sites/" + name, "Shown again, the model is in the bar")

        // Narrow windows. The tools stay in view, and nothing goes into the toolbar's menu.
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(inView(), "In the narrowest window everything is in view")
        state.catalog = Catalog(state: .offline)
        try await settled()
        found = elements(window)
        check(inView() && button("Start oMLX") != nil && part("oMLX status") != nil,
              "In the narrowest window, with Start, the capsule and every tool stay in view")
        // The sidebar as wide as it can be dragged there: it stops where the toolbar would lose a tool. What macOS puts round
        // a sidebar is its own affair, and is in the width measured here.
        func split(_ view: NSView? = nil) -> NSSplitView? {
            guard let view = view ?? window.contentView?.superview else { return nil }
            if let split = view as? NSSplitView { return split }
            for child in view.subviews { if let split = split(child) { return split } }
            return nil
        }
        let beside = split()?.arrangedSubviews.first?.frame.width ?? 0
        split()?.setPosition(SidebarRoom.sidebar.most, ofDividerAt: 0)
        try await settled()
        found = elements(window)
        let dragged = split()?.arrangedSubviews.first?.frame.width ?? 0
        check(inView() && button("Start oMLX") != nil && beside > SidebarRoom.sidebar.least && dragged >= SidebarRoom.sidebar.least
              && window.contentRect(forFrameRect: window.frame).width - dragged >= SidebarRoom.toolbar - 1,
              "Nor does the sidebar, \(beside) points wide and dragged to \(dragged), take the room of a tool")
        let long = OpenChat.still(folder: folder + "/clients/acme-corporation/website-redesign-2026", model: large, tool: "codex", phase: .running)
        terminals.add(long)
        state.show(long)
        try await settled()
        found = elements(window)
        check(inView() && window.title == "website-redesign-2026" && window.subtitle.hasPrefix("Codex · ")
              && window.subtitle.hasSuffix("/acme-corporation/website-redesign-2026") && button("Start oMLX") != nil,
              "And with a long folder and its long path, for a chat that has Chat | Terminal: it makes room, in symbols or not at all")
        // A little wider, with the room for symbols but not for words: Chat | Terminal in symbols, the tools in view.
        if let reading = ToolbarRoom.read(window), let span = reading.span {
            let room = ToolbarRoom.room(width: window.frame.width, title: reading.title, span: span, engine: reading.engine)
            window.setContentSize(CGSize(width: LauncherLayout.minimum.width + (ChatSurfacePicker.compactWidth + 20 - room),
                                         height: LauncherLayout.minimum.height))
            try await settled()
            found = elements(window)
            let width = picker()?.view?.frame.width ?? 0
            check(room < ChatSurfacePicker.compactWidth && inView() && button("Start oMLX") != nil
                  && width > 0 && width < ChatSurfacePicker.compactWidth,
                  "A little wider, Chat | Terminal comes back in symbols, \(width) points, before it has the room for its words")
            window.setContentSize(LauncherLayout.minimum)
            try await settled()
        } else {
            check(false, "The narrow toolbar can be measured")
        }
        state.columns = .detailOnly
        try await settled()
        check(inView(), "And with the sidebar hidden")
        state.columns = .all
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        found = elements(window)
        let surface = { found.filter { $0.role == "AXRadioButton" && ["Chat", "Terminal"].contains($0.text) }.count == 2 }
        check(inView() && surface() && picker() != nil && (picker()?.view?.frame.width ?? 0) > ChatSurfacePicker.compactWidth
              && button("Start oMLX") != nil,
              "Wide again, Chat | Terminal is in words before the tools, beside the capsule with Start")
        window.setContentSize(CGSize(width: 1240, height: LauncherLayout.chat.height))
        try await settled()
        found = elements(window)
        check(inView() && surface() && button("Start oMLX") != nil, "Wider still, the same")
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        // Claude Code has the longer name of the two harnesses with a Chat view. With its engine running, Chat | Terminal
        // keeps its words down to the narrowest window.
        let claude = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running)
        terminals.add(claude)
        state.show(claude)
        state.catalog = Catalog(state: .ready)
        try await settled()
        found = elements(window)
        let wide = picker()?.view?.frame.width ?? 0
        // What `fit` asks for is the picker's own width and the space after it, in words and in symbols.
        let words = NSHostingView(rootView: ChatSurfacePicker(state: state, chat: claude, compact: false)).fittingSize.width
        let symbols = NSHostingView(rootView: ChatSurfacePicker(state: state, chat: claude, compact: true)).fittingSize.width
        check(words > symbols && words < ChatSurfacePicker.width && symbols < ChatSurfacePicker.compactWidth
              && ChatSurfacePicker.width - words < 40 && ChatSurfacePicker.compactWidth - symbols < 40,
              "Chat | Terminal asks for the room it takes, in words, \(words) points, and in symbols, \(symbols), with the space after it")
        check(inView() && surface() && wide > ChatSurfacePicker.compactWidth && window.subtitle == "Claude Code · ~/Sites/" + name,
              "A Claude Code chat at the size a chat's window opens at has Chat | Terminal in words")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        found = elements(window)
        check(inView() && surface() && (picker()?.view?.frame.width ?? 0) == wide,
              "And in the narrowest window too, while the engine runs")
        window.setContentSize(LauncherLayout.chat)
        state.show(long)
        terminals.close(claude)
        state.catalog = Catalog(state: .offline)
        try await settled()
        // A window that opens as narrow as it gets: everything in view from the start.
        let narrowest = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())),
                                            size: LauncherLayout.minimum)
        for _ in 0 ..< 2 {
            try await settle(narrowest)
            narrowest.contentView?.superview?.layoutSubtreeIfNeeded()
        }
        check(inView(narrowest), "A window that opens at the narrowest has the capsule and every tool in view")
        let laidOut = narrowest.contentMinSize
        narrowest.contentMinSize = .zero
        narrowest.minSize = .zero
        let zeroed = narrowest.contentMinSize, frame = narrowest.contentRect(forFrameRect: NSRect(origin: .zero, size: narrowest.minSize)).size
        check(laidOut == LauncherLayout.minimum && zeroed.width >= LauncherLayout.minimum.width && zeroed.height >= LauncherLayout.minimum.height
              && frame.width >= LauncherLayout.minimum.width - 0.5 && frame.height >= LauncherLayout.minimum.height - 0.5,
              "Laid out, the window keeps its least size, \(laidOut), and a least size set lower later, \(zeroed) and \(frame), stays at it: it cannot be dragged smaller")
        let saved = "ShellstarTinyFrameCheck"
        UserDefaults.standard.set("200 300 210 160 0 0 1440 900 ", forKey: "NSWindow Frame " + saved)
        defer { UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + saved) }
        let tiny = LauncherWindow.make(root: Color.clear)
        tiny.setFrameAutosaveName(saved)
        let restored = tiny.contentRect(forFrameRect: tiny.frame)
        check(restored.width >= LauncherLayout.minimum.width && restored.height >= LauncherLayout.minimum.height,
              "A frame saved smaller than the least size, 210 by 160, comes back as large as it, \(restored.size)")
        tiny.contentViewController = nil
        tiny.close()
        narrowest.contentViewController = nil
        narrowest.close()
        terminals.close(long)

        // No model, and no chat.
        state.catalog = Catalog(state: .ready)
        let bare = OpenChat.still(folder: folder, model: "", tool: "openclaw", phase: .running)
        terminals.add(bare)
        state.show(bare)
        try await settled()
        found = elements(window)
        check(window.subtitle == "OpenClaw · ~/Sites/" + name && lead()?.value == "oMLX" && picker() == nil,
              "A chat without a model: the status bar's item has the engine alone, and a harness without a Chat view has no Chat | Terminal")
        terminals.close(bare)
        terminals.close(chat)
        state.catalog = Catalog(state: .offline)
        state.select(state.projects[0])
        try await settled()
        found = elements(window)
        check(window.title == name && window.subtitle == "The folder isn’t there" && !tools.contains(where: labels().contains)
              && button("Look Again") != nil && button("Start oMLX") == nil,
              "With no chat shown there are no tools, and a project whose folder is gone says so in the subtitle and on its page: \(window.subtitle)")
        let there = root.appendingPathComponent("shop")
        try fm.createDirectory(at: there, withIntermediateDirectories: true)
        state.projects = [Project(path: there.path, time: 1_700_000_000)]
        state.select(state.projects[0])
        try await settled()
        found = elements(window)
        check(window.title == "shop" && window.subtitle == shortened(there.path) && !tools.contains(where: labels().contains)
              && part("oMLX status") == nil && button("Start oMLX") != nil,
              "One that is there has its path, and a stopped engine is said on the page, with Start, not in a capsule too: \(window.subtitle)")
        // Its mode is the harness's own while new chats open in the terminal, as they do in these checks.
        check(!found.contains { $0.role == "AXMenuButton" }, "Where new chats open in the terminal the page's field has no mode to choose")
        state.setNewChats(.chat)
        await state.settled()
        try await settled()
        found = elements(window)
        // A menu button has its name as its title, which these elements don't give: its value tells it.
        check(found.filter { $0.role == "AXMenuButton" && $0.value == "Ask First" }.count == 1 && found.filter { $0.text == "Harness, model and engine" }.count == 1,
              "VoiceOver finds each choice in the page's field once, not once for each part of its label: \(found.map { $0.role + " " + $0.text })")
        check(terminals.chats.isEmpty, "The header's checks leave no chat behind")
    }

    // MARK: Pictures

    /// The header of a Claude Code chat in its terminal: running, with Keep Mac Awake on, stopped with Start, and in the
    /// narrowest window running and stopped. Each picture is the window's top; one more is the status bar at its foot.
    static func renderHeader(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let terminals = state.terminals, kept = state.catalog
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: state.projects[0].path, model: large, tool: "claude", phase: .running, title: "Fix the cart discount")
        terminals.add(chat)
        state.show(chat)
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        func picture(_ name: String, _ size: CGSize, foot: Bool = false) throws {
            try render(window, "Header-" + name + "-" + suffix, size)
            try (foot ? bottom : top)("Header-" + name + "-" + suffix, size.width, 64)
        }
        try picture("Running", LauncherLayout.chat)
        try picture("StatusBar", LauncherLayout.chat, foot: true)
        terminals.keepAwake(chat, true)
        try picture("Awake", LauncherLayout.chat)
        terminals.keepAwake(chat, false)
        try picture("Narrow", LauncherLayout.minimum)
        state.catalog = Catalog(state: .offline)
        try picture("Stopped", LauncherLayout.chat)
        try picture("Stopped-Narrow", LauncherLayout.minimum)
        try picture("StatusBar-Stopped", LauncherLayout.chat, foot: true)
        state.catalog = kept
        terminals.close(chat)
        state.select(state.projects[0])
        check(terminals.chats.isEmpty, "The header's pictures leave no chat behind · " + suffix)
    }

    /// Keeps the top of a picture: the toolbar and a little of what is under it.
    private static func top(_ name: String, _ width: CGFloat, _ height: CGFloat) throws { try cut(name, width, height, foot: false) }
    /// Keeps the foot of a picture: the status bar and a little of what is over it.
    private static func bottom(_ name: String, _ width: CGFloat, _ height: CGFloat) throws { try cut(name, width, height, foot: true) }
    private static func cut(_ name: String, _ width: CGFloat, _ height: CGFloat, foot: Bool) throws {
        let url = URL(fileURLWithPath: "build/Preview-" + name + ".png")
        guard let image = NSBitmapImageRep(data: try Data(contentsOf: url))?.cgImage else { fatalError("FAILED: The picture \(name) could not be read") }
        let high = Int(height * CGFloat(image.width) / width)
        guard let part = image.cropping(to: CGRect(x: 0, y: foot ? image.height - high : 0, width: image.width, height: high))
        else { fatalError("FAILED: The picture \(name) could not be cut") }
        try NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])!.write(to: url)
    }
}
