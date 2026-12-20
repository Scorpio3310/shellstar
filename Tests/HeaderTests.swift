import AppKit
import SwiftUI

// The window's header over a chat: the folder and its path on the left, and in the middle one capsule with the harness,
// the model and the engine, which offers Start or Reload when the engine is not ready. `SHELLSTAR_TEST_ONLY=header`.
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
        check(stopped.engine == .trouble && stopped.words == "oMLX stopped" && stopped.action == .start && stopped.help == "oMLX offline",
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
        // The capsule's parts. A project's details have a Harness and a Model of their own, without these tooltips.
        func part(_ label: String) -> Element? {
            found.first { $0.text == label && $0.role != "AXButton" && ($0.help.hasPrefix(label + ": ") || label.hasSuffix(" status")) }
        }
        func button(_ label: String) -> Element? { found.first { $0.text == label && $0.role == "AXButton" } }
        let labels = { window.toolbar?.items.map(\.label) ?? [] }

        check(window.title == name && window.subtitle == "~/Sites/" + name && shortened(folder) == "~/Sites/" + name,
              "The title is the chat's folder, and the subtitle its path with the home folder as ~")
        check(part("Harness")?.value == "Pi" && part("Model")?.value == large && part("Harness")?.help == "Harness: Pi"
              && part("Model")?.help == "Model: " + large,
              "The capsule names the harness and the model, each part by its own label for VoiceOver, and in its tooltip")
        check(part("oMLX status")?.value == "Online" && part("oMLX status")?.help == "Online" && button("Start oMLX") == nil && button("Reload") == nil,
              "Its engine's part keeps the status's label, value and tooltip, and has no button while the engine runs")
        let order = ["Harness", "Model", "oMLX status"].compactMap { part($0)?.frame }
        check(order.count == 3 && order.map(\.midX) == order.map(\.midX).sorted() && order.allSatisfy { abs($0.midY - order[0].midY) < 3 },
              "Harness, model and engine, side by side from left to right")
        check(["Keep Mac Awake", "Open Terminal Menu", "Browser"].allSatisfy(labels().contains)
              && !labels().contains("Start oMLX") && !labels().contains("Reload"),
              "The tools stay at the end of the toolbar, and Start and Reload are not among them")

        // Stopped: Start in the capsule, beside the engine's words, and nowhere else.
        state.catalog = Catalog(state: .offline)
        try await settled()
        found = elements(window)
        let start = button("Start oMLX"), status = part("oMLX status")
        check(status?.value == "Offline" && status?.help == "oMLX offline" && ChatHeader.Facts(state).words == "oMLX stopped",
              "Stopped, the engine's part says so")
        check(start?.help == "Start oMLX" && found.filter { $0.text == "Start oMLX" }.count == 1 && !labels().contains("Start oMLX")
              && start.map { $0.frame.minX > status!.frame.maxX && abs($0.frame.midY - status!.frame.midY) < 3 } == true,
              "Start is in the capsule, after the engine's words, and not among the toolbar's buttons")
        check(start?.press() == true, "Start can be pressed")
        for _ in 0 ..< 200 where (try? String(contentsOfFile: note, encoding: .utf8)) == nil { try await Task.sleep(for: .milliseconds(10)) }
        check((try? String(contentsOfFile: note, encoding: .utf8)) == "start\n", "Start runs the engine's own start command")
        for _ in 0 ..< 200 where state.starting { try await Task.sleep(for: .milliseconds(10)) }

        // Waiting: the spinner, and no button.
        state.starting = true
        try await settled()
        found = elements(window)
        check(ChatHeader.Facts(state).engine == .waiting && part("oMLX status")?.value == "Starting…" && button("Start oMLX") == nil && button("Reload") == nil,
              "While the engine starts, its part says so, and offers nothing")
        state.starting = false

        // Something else wrong: Reload, which asks the engine again.
        state.catalog = Catalog(state: .auth)
        try await settled()
        found = elements(window)
        let before = asked.get()
        check(button("Reload")?.help == "Reload (⌘R)" && button("Start oMLX") == nil && !labels().contains("Reload")
              && part("oMLX status")?.value == "Check the oMLX API key",
              "With a key to check, Reload is in the capsule, with its key in its tooltip, and not among the toolbar's buttons")
        answers.set([Catalog(state: .ready)])
        check(button("Reload")?.press() == true, "Reload can be pressed")
        for _ in 0 ..< 200 where asked.get() == before { try await Task.sleep(for: .milliseconds(10)) }
        for _ in 0 ..< 200 where state.catalog.state != .ready { try await Task.sleep(for: .milliseconds(10)) }
        check(asked.get() > before && state.catalog.state == .ready, "Reload asks the engine again")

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

        // A narrow window: the model's name gives way first, then the harness's symbol. The tools stay in view.
        try await settled()
        found = elements(window)
        let wide = (model: part("Model")?.frame.width ?? 0, harness: part("Harness")?.frame.width ?? 0)
        func inView(_ other: NSWindow? = nil) -> Bool {
            guard let toolbar = (other ?? window).toolbar, let visible = toolbar.visibleItems else { return false }
            let tools = toolbar.items.filter { ["Keep Mac Awake", "Open Terminal Menu", "Browser"].contains($0.label) }
            // The capsule's item has no label of its own, and comes after the sidebar's button. So has Chat | Terminal's,
            // before it, for a chat that has a Chat view where the toolbar has room for it.
            let capsule = toolbar.items.dropFirst(3).filter { $0.label.isEmpty && $0.view != nil && $0.itemIdentifier != .flexibleSpace }
            return tools.count == 3 && (1 ... 2).contains(capsule.count) && (tools + capsule).allSatisfy(visible.contains)
        }
        check(inView() && wide.model > 140, "In a wide window everything is in view, and the model's name is whole")
        window.setContentSize(CGSize(width: 800, height: LauncherLayout.chat.height))
        try await settled()
        found = elements(window)
        let narrow = (model: part("Model")?.frame.width ?? 0, harness: part("Harness")?.frame.width ?? 0)
        check(inView() && narrow.model >= ChatHeader.modelMinimum - 1 && narrow.model < wide.model && narrow.harness == wide.harness,
              "In a narrower window the capsule and every tool stay in view: the model's name is shortened first, and the harness keeps its symbol")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        found = elements(window)
        check(inView() && (part("Model").map { $0.frame.width >= ChatHeader.modelMinimum - 1 } ?? false),
              "In the narrowest window everything is still in view, with the model's name")
        state.catalog = Catalog(state: .offline)
        try await settled()
        found = elements(window)
        check(inView() && button("Start oMLX") != nil && part("oMLX status") != nil && part("Model") == nil
              && (part("Harness").map { $0.frame.width < wide.harness } ?? true),
              "In the narrowest window, with Start, the capsule and every tool stay in view: the model has gone and the harness's symbol too, and Start is there")
        let long = OpenChat.still(folder: folder + "/clients/acme-corporation/website-redesign-2026", model: large, tool: "codex", phase: .running)
        terminals.add(long)
        state.show(long)
        try await settled()
        found = elements(window)
        check(inView() && window.title == "website-redesign-2026" && window.subtitle.hasSuffix("/acme-corporation/website-redesign-2026")
              && button("Start oMLX") != nil, "And with a long folder and its long path")
        state.columns = .detailOnly
        try await settled()
        check(inView(), "And with the sidebar hidden")
        state.columns = .all
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        found = elements(window)
        let surface = { found.filter { $0.role == "AXRadioButton" && ["Chat", "Terminal"].contains($0.text) }.count == 2 }
        check(inView() && surface() && part("Harness")?.value == "Codex" && (part("Model")?.frame.width ?? 0) >= ChatHeader.modelMinimum - 1
              && button("Start oMLX") != nil,
              "Wide again, Chat | Terminal is beside the capsule, which has the harness, the model's name and Start")
        window.setContentSize(CGSize(width: 1240, height: LauncherLayout.chat.height))
        try await settled()
        found = elements(window)
        check(inView() && surface() && (part("Model")?.frame.width ?? 0) > 140 && button("Start oMLX") != nil,
              "Wider still, the model's whole name too")
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        // Claude Code has the longer name of the two harnesses with a Chat view. With its engine running, a window of the size
        // a chat's window opens at has Chat | Terminal beside the capsule, and the capsule the harness and the model's name.
        let claude = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running)
        terminals.add(claude)
        state.show(claude)
        state.catalog = Catalog(state: .ready)
        try await settled()
        found = elements(window)
        check(inView() && surface() && part("Harness")?.value == "Claude Code" && (part("Model")?.frame.width ?? 0) >= ChatHeader.modelMinimum - 1,
              "A Claude Code chat at the size a chat's window opens at has Chat | Terminal, and its capsule the harness and the model's name")
        state.show(long)
        terminals.close(claude)
        state.catalog = Catalog(state: .offline)
        try await settled()
        // A window that opens as narrow as it gets: the capsule starts small, and grows into the room it has.
        let narrowest = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())),
                                            size: LauncherLayout.minimum)
        for _ in 0 ..< 2 {
            try await settle(narrowest)
            narrowest.contentView?.superview?.layoutSubtreeIfNeeded()
        }
        check(inView(narrowest) && (narrowest.toolbar?.items.first { $0.view.map { $0.frame.width > ChatHeader.provisional } ?? false } != nil),
              "A window that opens at the narrowest has the capsule and every tool in view, the capsule grown past its first size")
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
        // A project's page in a window 720 points high, measured: 612.5 points of page under a toolbar of 52, in 668 points,
        // or in 612 with the bar pinned at the foot, which is 56 high. At 600 points, 548 or 492.
        check(ProjectDetail.fits(content: 612.5, top: 52, container: 668, bottom: 0)
              && ProjectDetail.fits(content: 612.5, top: 52, container: 612, bottom: 56)
              && !ProjectDetail.fits(content: 612.5, top: 52, container: 548, bottom: 0)
              && !ProjectDetail.fits(content: 612.5, top: 52, container: 492, bottom: 56),
              "A window that grows back to where the project's page fits has Continue and New Chat under the chats again, as one that opens at that size has")
        narrowest.contentViewController = nil
        narrowest.close()
        terminals.close(long)

        // No model, and no chat.
        let bare = OpenChat.still(folder: folder, model: "", tool: "hermes", phase: .running)
        terminals.add(bare)
        state.show(bare)
        try await settled()
        found = elements(window)
        check(part("Harness")?.value == "Hermes Agent" && part("Model") == nil && part("oMLX status") != nil,
              "A chat without a model: the harness and the engine")
        terminals.close(bare)
        terminals.close(chat)
        state.select(state.projects[0])
        try await settled()
        found = elements(window)
        check(window.title == name && window.subtitle.isEmpty && part("Harness") == nil && part("Model") == nil
              && part("oMLX status")?.value == "Offline" && button("Start oMLX") != nil,
              "With no chat shown the title and subtitle are as before, and the capsule has the engine alone, with its button")
        check(terminals.chats.isEmpty, "The header's checks leave no chat behind")
    }

    // MARK: Pictures

    /// The header running, stopped with Start, and stopped in the narrowest window. Each picture is the window's top.
    static func renderHeader(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let terminals = state.terminals, kept = state.catalog
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: state.projects[0].path, model: large, tool: "pi", phase: .running)
        terminals.add(chat)
        state.show(chat)
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        func picture(_ name: String, _ size: CGSize) throws {
            try render(window, "Header-" + name + "-" + suffix, size)
            try top("Header-" + name + "-" + suffix, width: size.width)
        }
        try picture("Running", LauncherLayout.chat)
        state.catalog = Catalog(state: .offline)
        try picture("Stopped", LauncherLayout.chat)
        try picture("Narrow", LauncherLayout.minimum)
        state.catalog = kept
        terminals.close(chat)
        state.select(state.projects[0])
        check(terminals.chats.isEmpty, "The header's pictures leave no chat behind · " + suffix)
    }

    /// Keeps the top of a picture: the toolbar and a little of what is under it.
    private static func top(_ name: String, width: CGFloat, height: CGFloat = 64) throws {
        let url = URL(fileURLWithPath: "build/Preview-" + name + ".png")
        guard let image = NSBitmapImageRep(data: try Data(contentsOf: url))?.cgImage,
              let part = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: Int(height * CGFloat(image.width) / width)))
        else { fatalError("FAILED: The picture \(name) could not be cut") }
        try NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])!.write(to: url)
    }
}
