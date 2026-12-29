import AppKit
import SwiftUI

// The section Aster of Settings › Appearance: its three switches with a chat at work, after a restart and a reset, and how the section shows them.
// Part of SHELLSTAR_TEST_ONLY=aster. The windows are never shown.

extension Tests {
    static func asterSettings(_ root: URL) async throws {
        asterFound()
        try await asterSwitches(root)
        try await asterKept(root)
        try await asterSection(root)
    }

    private static func asterFound() {
        let sections = SettingsCatalog.sections(in: .appearance), ids = [AsterSettings.shows, AsterSettings.agents, AsterSettings.moves]
        check(sections.map(\.title) == ["Appearance", "Reading", "Text", "Aster"] && sections.last?.rows.map(\.id) == ids && sections.last?.showsHeading == true,
              "Aster has a section of its own in Chats, after Reading, with three rows: \(sections)")
        let missing = ["aster", "mascot", "star", "agents", "motion", "animation"].filter { word in
            !Set(ids).isSubset(of: SettingsCatalog.search(word).flatMap(\.rows).map(\.id))
        }
        check(missing.isEmpty, "The search finds all three by each of its words: \(missing)")
    }

    /// Each switch at once, with ten agents at work.
    private static func asterSwitches(_ root: URL) async throws {
        let bench = AsterChat(root, AsterChat.turns(6)), state = bench.state
        await bench.settle()
        Task { try? await bench.conversation.send("Split this") }
        _ = await until(.seconds(12)) { bench.conversation.status == .working }
        for part in 0 ..< 10 {
            await bench.engine.say(.toolStarted(id: "a\(part)", name: "Agent", kind: .other, title: "Part \(part)"), .toolInput(id: "a\(part)", "{}"), .toolUpdated(id: "a\(part)", ChatToolUpdate(status: .running)))
        }
        guard let view = bench.aster else { return check(false, "Aster stands there") }
        func little() -> Int { view.small.count { $0.contents != nil } }
        func still() -> Bool { ([view.star] + view.layers).allSatisfy { $0.animationKeys() == nil } }
        check(await until(.seconds(12)) { little() == 5 && view.row.more == 5 } && view.act == .waitsForCrew, "Ten agents work: five small ones and +5")
        await bench.settle()

        state.setAsterAgents(false)
        await bench.rest(40)
        check(little() == 0 && view.number.contents == nil && view.figures.count == 1 && bench.aster === view && !view.isHidden && view.act == .waitsForCrew && view.small.allSatisfy { $0.animationKeys() == nil },
              "Without small stars all of them and the number are gone at once, and Aster still waits for the agents: \(little()), \(String(describing: view.act))")
        await bench.engine.say(.toolFinished(id: "a0", output: "", failed: true))
        try? await Task.sleep(for: .milliseconds(1500))
        check(little() == 0 && view.number.contents == nil, "And none comes as an agent fails")
        state.setAsterAgents(true)
        check(await until(.seconds(12)) { little() == 5 && view.row.more == 4 }, "On again they are back")
        check(await until(.seconds(12)) { view.small.allSatisfy { ($0.animationKeys() ?? []).contains { $0.hasPrefix(AsterView.round) } } }, "And hop one after the other")

        state.setAsterMoves(false)
        await bench.rest(40)
        check(still() && little() == 5 && view.act == .waitsForCrew, "Not let to move, everything stands still at once and nothing goes")
        // What it does next: a picture each, and the mark as well.
        for part in 1 ..< 10 { await bench.engine.say(.toolFinished(id: "a\(part)", output: "", failed: false)) }
        await bench.engine.say(.textDelta(id: "w", "The total"))
        check(await until(.seconds(12)) { view.act == .writes } && still() && view.drawn, "As it writes it stands still")
        await bench.engine.say(.toolStarted(id: "b", name: "Bash", kind: .execute, title: "npm test"), .toolInput(id: "b", "{\"command\":\"npm test\"}"), .approval(id: "q", ChatApproval(tool: "b", kind: .execute, summary: "Run npm test", options: [.once, .deny])))
        check(await until(.seconds(12)) { view.act == .asks } && still(), "Asking it has its mark and doesn't hop")
        await bench.engine.say(.toolFinished(id: "b", output: "", failed: false), .turnEnded(.endTurn, usage: nil))
        check(await until(.seconds(12)) { view.act == .finished } && still(), "Finished it has its tick and doesn't hop")
        state.setAsterMoves(true)
        Task { try? await bench.conversation.send("Go on") }
        check(await until(.seconds(12)) { view.act == .dots && view.goes(AsterView.round) != nil }, "Let to move again, it moves with what comes next: \(String(describing: view.act)), \(view.parts.count) parts, \(view.layers.compactMap { $0.animationKeys() }.joined().prefix(4)), \(view.isHidden), \(bench.conversation.status)")

        state.setAsterAgents(false)
        state.setAster(false)
        await bench.rest(60)
        check(bench.aster == nil && !state.asterAgents && state.asterMoves, "Hidden it is gone, and the other two keep what they were")
        state.setAster(true)
        await bench.rest(60)
        check(bench.aster?.agents == false && bench.aster?.moves == true, "Back it is as those say")
        // One made as they are off is so from its first picture.
        state.setAster(false)
        state.setAsterMoves(false)
        await bench.rest(60)
        state.setAster(true)
        await bench.rest(100)
        let next = bench.aster
        check(await until(.seconds(12)) { next?.act == .dots } && next?.goes("") == nil, "One that comes while it may not move stands still from the first")
        await state.settled()
        await bench.close()
    }

    /// Files, a restart, a value nobody can read, and the reset.
    private static func asterKept(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("aster-kept"))
        func picker() -> PickerState {
            let one = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
            one.reload()
            return one
        }
        func all(_ state: PickerState) -> [Bool] { [state.aster, state.asterAgents, state.asterMoves] }
        let first = picker()
        check(all(first) == [true, true, true], "All three are on at first")
        let before = store.signature
        first.setAsterAgents(false)
        first.setAsterMoves(false)
        await first.settled()
        check((try? String(contentsOf: store.file("aster-agents"), encoding: .utf8)) == "off\n" && (try? String(contentsOf: store.file("aster-moves"), encoding: .utf8)) == "off\n" && store.signature != before, "Each has a file of its own, and a change is noticed elsewhere")
        check(all(picker()) == [true, false, false], "After a restart they are as they were chosen")
        first.setAster(false)
        await first.settled()
        check(all(picker()) == [false, false, false], "The first one too, and it changes nothing of the others")
        // Another process writes the files.
        try store.setAster(true, AsterSettings.moves)
        first.reload()
        check(all(first) == [false, false, true], "A change from elsewhere is taken in")
        try Data([0xFF, 0xFE, 0x00]).write(to: store.file("aster"))
        try Data("perhaps".utf8).write(to: store.file("aster-agents"))
        try? FileManager.default.removeItem(at: store.file("aster-moves"))
        try FileManager.default.createDirectory(at: store.file("aster-moves"), withIntermediateDirectories: true)
        check(all(picker()) == [true, true, true], "A value that nobody can read is as at first")
        try FileManager.default.removeItem(at: store.file("aster-moves"))
        try store.setAster(false)
        try store.setAster(false, AsterSettings.agents)
        try store.setAster(false, AsterSettings.moves)
        let last = picker()
        check(all(last) == [false, false, false], "All three off")
        last.resetSettings()
        await last.settled()
        check(all(last) == [true, true, true] && [store.aster, store.asterAgents, store.asterMoves] == [true, true, true], "Reset to Defaults puts all three back on")
    }

    /// The section in the window: what is faint, and the way there from Aster's own menu.
    private static func asterSection(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let store = Store(root.appendingPathComponent("aster-section"))
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        picker.reload()
        let remembered = UserDefaults.standard.string(forKey: SettingsNavigation.key)
        defer { UserDefaults.standard.set(remembered, forKey: SettingsNavigation.key) }
        picker.settingsNavigation.show(.appearance)
        let window = LauncherWindow.make(root: SettingsView(state: picker), size: LauncherLayout.settingsNow, minimum: LauncherLayout.settingsMinimum)
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        let titles = [AsterSettings.shows, AsterSettings.agents, AsterSettings.moves].map { SettingsCatalog.row($0).title }
        func switches() -> [Element?] { let found = elements(window); return titles.map { title in found.first { $0.role == "AXCheckBox" && $0.text == title } } }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        check(switches().map { $0?.value } == ["1", "1", still ? "0" : "1"] && switches().map { $0?.enabled } == [true, true, !still], "The section has three switches, all on")
        check(switches()[1]?.press() == true, "The second can be switched")
        await picker.settled()
        try await settle(window)
        check(!picker.asterAgents && !store.asterAgents && switches()[1]?.value == "0", "And is kept")
        check(switches()[0]?.press() == true, "The first can be switched")
        await picker.settled()
        try await settle(window)
        check(!picker.aster && switches().map { $0?.enabled } == [true, false, false] && switches().map { $0?.value } == ["0", "0", still ? "0" : "1"], "With the first one off the other two are faint, and show what they were")
        picker.setAster(true)
        picker.setAsterAgents(true)
        await picker.settled()

        // With Reduce Motion the last one says so and can't be switched. What was chosen stays.
        for reduced in [true, false] {
            let row = LauncherWindow.make(root: Form { AsterSettingLine(state: picker, text: SettingsCatalog.row(AsterSettings.moves), reduced: reduced) }.formStyle(.grouped), size: CGSize(width: 520, height: 140), minimum: CGSize(width: 300, height: 100))
            try await settle(row)
            let found = elements(row), one = found.first { $0.role == "AXCheckBox" }
            check(one?.enabled == !reduced && one?.value == (reduced ? "0" : "1") && found.contains { $0.text.contains("Reduce Motion is on in System Settings") } == reduced && picker.asterMoves,
                  reduced ? "With Reduce Motion the row says so, shows that nothing moves, and can't be switched" : "Without, it can")
            row.contentViewController = nil
            row.close()
        }

        // Aster Settings… goes to the section, also in a window that shows the pane's start.
        func scroll() -> NSScrollView? { (window.contentView.map { [$0] } ?? []).flatMap(\.descendants).compactMap { $0 as? NSScrollView }.first { !($0.documentView is NSOutlineView) && ($0.documentView?.frame.height ?? 0) > 700 } }
        window.setContentSize(LauncherLayout.settingsMinimum)
        try await settle(window)
        guard let pane = scroll(), let document = pane.documentView else { return check(false, "The pane is longer than the window") }
        /// What of the pane can be seen, under the window's title; and the three switches.
        func stand() -> (seen: CGRect, switches: [CGRect]) {
            guard let pane = scroll() else { return (.null, []) }
            var seen = window.convertToScreen(pane.convert(pane.bounds, to: nil))
            seen.size.height -= pane.contentView.contentInsets.top
            let found = elements(window)
            return (seen, titles.map { title in found.first { $0.role == "AXCheckBox" && $0.text == title }?.frame ?? .null })
        }
        func shows() -> Bool { let now = stand(); return now.switches.count == 3 && now.switches.allSatisfy { !$0.isNull && now.seen.contains($0) } }
        pane.contentView.scroll(to: NSPoint(x: 0, y: -pane.contentView.contentInsets.top))
        pane.reflectScrolledClipView(pane.contentView)
        try await settle(window)
        check(!shows() && document.frame.height > pane.contentView.bounds.height, "The pane shows its start")
        picker.openSettings = {}
        picker.openSettings(pane: .appearance, section: AsterSettings.section)
        try await settle(window)
        try await settle(window)
        check(shows() && picker.settingsNavigation.section == nil, "Aster Settings… goes to the section in it: all three switches are in view: \(stand())")
        picker.settingsNavigation.show(.general)
        try await settle(window)
        picker.openSettings(pane: .appearance, section: AsterSettings.section)
        try await settle(window)
        try await settle(window)
        check(shows(), "And from another pane: \(stand())")
    }

    // MARK: Pictures

    /// The section with all on, with the first one off, and with Reduce Motion, into build/aster.
    static func renderAsterSettings(_ root: URL) throws {
        for (name, off, reduced) in [("on", false, false), ("off", true, false), ("reduce-motion", false, true)] {
            for dark in [true, false] {
                let bench = AsterChat(root, [])
                if off { bench.state.setAster(false) }
                let rows = SettingsCatalog.rows(in: .appearance).filter { $0.section == AsterSettings.section }
                let view = Form {
                    Section {
                        ForEach(rows) { AsterSettingLine(state: bench.state, text: $0, reduced: reduced) }
                    } header: { SettingsHeading(title: AsterSettings.section) }
                }.formStyle(.grouped).frame(width: 520, height: 236)
                bench.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                bench.window.setContentSize(CGSize(width: 520, height: 236))
                bench.window.contentView = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
                bench.spin(0.5)
                try bench.save(URL(fileURLWithPath: "build/aster/settings-section-\(name)-\(dark ? "dark" : "light").png"))
                check(true, "Drew the section Aster: \(name), \(dark ? "dark" : "light")")
                bench.window.contentView = nil
                bench.window.close()
            }
        }
    }
}
