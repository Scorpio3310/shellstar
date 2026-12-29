import AppKit
import SwiftUI

// The Settings window: the table its rows come from, its search, each pane as it is drawn, ⌘F, the docs that name its
// rows, and Reset to Defaults with what it leaves alone.
extension Tests {
    static func settingsWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("settings-window")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        settingsCatalog()
        try settingsMentions()
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        try await settingsPanes(root)
        try await settingsWidth(root)
        try await settingsFind(root)
        try await settingsReset(root)
    }

    // MARK: The table

    private static func settingsCatalog() {
        let rows = SettingsCatalog.rows, ids = rows.map(\.id)
        check(Set(ids).count == ids.count && SettingsPane.allCases.allSatisfy { !SettingsCatalog.rows(in: $0).isEmpty }
              && SettingsPane.allCases.map(\.title) == ["General", "Engine", "Chats", "Appearance", "Harnesses", "Status Bar", "Browser for Agents", "About"],
              "Eight panes in the sidebar's order, none of them empty, and no two rows with one name")
        check(rows.allSatisfy { row in SettingsCatalog.sections(in: row.pane).contains { $0.title == row.section } }
              && SettingsCatalog.sections.allSatisfy { !$0.rows.isEmpty != !$0.notes.isEmpty }
              && Set(SettingsCatalog.sections.map(\.id)).count == SettingsCatalog.sections.count,
              "Every row is in a section of its pane, and every section has rows or explains instead")
        let long = rows.filter { $0.title.count > 32 || $0.detail.count > 70 || $0.detail.isEmpty || !$0.detail.hasSuffix(".")
            || $0.detail.contains("\n") || $0.help.isEmpty }
        check(long.isEmpty, "Each row has a short title, one sentence of at most 70 characters on what a change does, and a longer text"
              + (long.isEmpty ? "" : ": " + long.map(\.id).joined(separator: ", ")))
        check(SettingsCatalog.rows(in: .statusBar).compactMap { SettingsCatalog.item($0.id) } == StatusItem.Kind.allCases
              && StatusItem.Kind.allCases.allSatisfy { SettingsCatalog.row(SettingsCatalog.itemID($0)).title == ($0 == .memory ? "Mac Memory" : $0.title)
                  && SettingsCatalog.row(SettingsCatalog.itemID($0)).help == $0.help }
              && SettingsCatalog.item("status-bar") == nil && SettingsCatalog.item("status-item-warp") == nil,
              "Status Bar has a row for each of the bar's facts, in the bar's order, named as the bar's own menu names them, the Mac's memory as Mac Memory")
        check(SettingsCatalog.resetPanes == "General, Engine, Chats, Appearance, Harnesses, Status Bar and Browser for Agents"
              && ResetControl.message.contains(SettingsCatalog.resetPanes) && ResetControl.message.contains("allowed sites and open chats stay")
              && ResetControl.message.contains("and so does Update Channel") && ResetControl.message.contains("Search Inside Chats, whose index is deleted"),
              "Reset to Defaults names the panes it puts back and what stays")
        let key = SettingsCatalog.row("endpoint-key").help
        check(!key.contains("OpenCode, Copilot CLI") && key.contains("Copilot CLI, which takes a key only from its own file, is not offered"),
              "The API Key's help does not say Copilot CLI gets the key: the app does not offer Copilot CLI on an endpoint with one")

        // The search: title, line, section, pane and keywords, every word of it.
        func found(_ query: String) -> [String] { SettingsCatalog.search(query).flatMap(\.rows).map(\.id) }
        check(found("dock").contains("menu-bar") && found("Dock").contains("menu-bar"), "“dock” finds Show in Menu Bar")
        check(found("JavaScript") == ["browser-scripts"] && found("scripts").contains("browser-scripts")
              && found("browser scripts") == ["browser-scripts"], "“JavaScript” and “scripts” find Allow Scripts in Pages")
        check(found("mascot") == ["aster", "aster-agents", "aster-moves"] && found("small star over") == ["aster"] && SettingsCatalog.rows(in: .appearance).map(\.id) == ["appearance", "reading", "font-size", "font-family", "aster", "aster-agents", "aster-moves"], "“mascot” finds the three rows of Aster, the last ones of Appearance")
        // Each has the name of its file, as before it was on this page, and is found by what it was and is.
        for (word, rows) in ["terminal": ["appearance", "font-size", "font-family"], "font": ["reading", "font-size", "font-family"], "style": ["reading", "font-size", "font-family"], "colour": ["appearance", "reading"], "color": ["appearance", "reading"],
                             "chats": ["appearance", "reading", "font-size", "aster", "aster-agents", "aster-moves"], "general": ["appearance"], "appearance": ["appearance", "reading", "font-size", "font-family", "aster", "aster-agents", "aster-moves"],
                             "dark mode": ["appearance"], "highlighter": ["reading"], "text size": ["font-size"]] as [String: [String]] {
            let missing = rows.filter { !found(word).contains($0) }
            check(missing.isEmpty, "“\(word)” finds what is on the page Appearance now\(missing.isEmpty ? "" : ": not \(missing)")")
        }
        check(SettingsCatalog.sections(in: .general).map(\.title).contains("Appearance") == false && SettingsCatalog.sections(in: .chats).map(\.title) == ["Chats", "Waiting Chats", "Undo", "Search", "Network"]
              && SettingsPane.allCases.count == 8 && SettingsPane.allCases[3] == .appearance, "Chats keeps how chats behave, and Appearance stands where Terminal was")
        check(found("npm") == ["harness-updates"], "“npm” finds Check for Harness Updates")
        check(found("take over").contains("browser-ask-take-over") && found("pause").contains("browser-ask-take-over"),
              "“take over” and “pause” find Ask Before Taking Over")
        check(found("sites").contains("browser-any-site") && found("allow").contains("browser-any-site") && found("ask").contains("browser-any-site")
              && found("any site").first == "browser-any-site", "“sites”, “allow”, “ask” and “any site” find Open Any Site Without Asking")
        check(found("endpoint") == [EndpointSettings.file, "endpoint-key"] && found("custom endpoint key") == ["endpoint-key"],
              "A section's title finds its rows: “endpoint” finds the Custom Endpoint's Address and API Key")
        check(found("cpu") == ["status-item-cpu"] && found("CPU") == ["status-item-cpu"], "“cpu” finds the status bar's CPU")
        check(found("xyzzy").isEmpty && found("").isEmpty && found("  \n").isEmpty && found("dock xyzzy").isEmpty,
              "A word that is nowhere finds nothing, and neither does an empty search")
        check(Set(found("status bar")).isSuperset(of: SettingsCatalog.rows(in: .statusBar).map(\.id))
              && SettingsCatalog.search("chat").map(\.pane) == SettingsPane.allCases.filter { found("chat").map(SettingsCatalog.row).map(\.pane).contains($0) },
              "A pane's name finds its rows, and what is found comes by pane in the sidebar's order")
    }

    /// Every "Settings › …" in the docs and in the app's own words names a pane, and a row of it where it names one.
    private static func settingsMentions() throws {
        check(SettingsCatalog.unknownMentions(in: "**Settings › Chats › Open Chats In › Terminal**, Settings › Browser for Agents (Allow Scripts in Pages)").isEmpty
              && SettingsCatalog.unknownMentions(in: "System Settings › Privacy & Security, Terminal › Settings › Profiles").isEmpty
              && SettingsCatalog.unknownMentions(in: "Settings › Terminal Font").count == 1
              && SettingsCatalog.unknownMentions(in: "Settings › Generally speaking").count == 1
              && SettingsCatalog.unknownMentions(in: "Settings › Chats › Notify Me").count == 1,
              "The check of the docs knows a pane and row from a name that is not one, and leaves macOS's and Terminal's settings alone")
        var files = ["README.md", "docs/guide.md", "docs/how-it-works.md", "BrowserSkill/SKILL.md", "Tests/BrowserBench/tasks.md"]
        for folder in ["Sources", "Helper"] {
            // The table spells the words it looks for, and is not one of the texts it checks.
            files += try fm.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".swift") && $0 != "SettingsCatalog.swift" }
                .map { folder + "/" + $0 }
        }
        var wrong: [String] = [], count = 0
        for file in files {
            let text = try String(contentsOfFile: file, encoding: .utf8)
            count += text.components(separatedBy: "Settings › ").count - 1
            wrong += SettingsCatalog.unknownMentions(in: text).map { file + ": " + $0 }
        }
        check(count > 20 && wrong.isEmpty, "Each of the \(count) mentions of Settings in the README, the docs and the app's own words names a pane, and the row"
              + (wrong.isEmpty ? "" : ": " + wrong.joined(separator: "; ")))
        let reset = SettingsCatalog.row("reset").title
        let dotted = try ["README.md", "docs/guide.md", "docs/how-it-works.md"].filter { try String(contentsOfFile: $0, encoding: .utf8).contains("**\(reset)…**") }
        check(reset == "Reset to Defaults" && dotted.isEmpty,
              "The docs name the row Reset to Defaults as the window does, without the dots of its button Reset…"
              + (dotted.isEmpty ? "" : ": " + dotted.joined(separator: ", ")))
    }

    // MARK: The window

    private static func settingsPanes(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("panes"))
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        picker.reload()
        let navigation = picker.settingsNavigation
        let remembered = UserDefaults.standard.string(forKey: SettingsNavigation.key)
        defer { UserDefaults.standard.set(remembered, forKey: SettingsNavigation.key) }

        // The bar's own menu opens Settings at its pane, in place of a search.
        var opened = 0
        picker.openSettings = { opened += 1 }
        navigation.search = "dock"
        picker.openSettings(pane: .statusBar)
        check(opened == 1 && navigation.pane == .statusBar && navigation.search.isEmpty && navigation.query.isEmpty,
              "Status Bar Settings… opens Settings at the Status Bar pane")
        check(UserDefaults.standard.string(forKey: SettingsNavigation.key) == "status-bar" && SettingsNavigation().pane == .statusBar,
              "The pane that was shown last is shown again next time")
        UserDefaults.standard.set("nonsense", forKey: SettingsNavigation.key)
        check(SettingsNavigation().pane == .general, "A pane the app does not know is General")
        UserDefaults.standard.set("terminal", forKey: SettingsNavigation.key)
        check(SettingsNavigation().pane == .appearance, "A window that was left at Terminal opens at Appearance, which has its rows now")

        let window = LauncherWindow.make(root: SettingsView(state: picker), size: LauncherLayout.settingsNow, minimum: LauncherLayout.settingsMinimum)
        defer { window.contentViewController = nil; window.close() }
        check(LauncherLayout.settingsNow.height - LauncherLayout.settings.height == TextLines.extra * 5 && TextLines.extra < 6,
              "Settings opens taller only where macOS gives lines of text more height: \(TextLines.extra) points a line")
        check(window.contentMinSize == LauncherLayout.settingsMinimum && window.styleMask.contains(.resizable)
              && LauncherLayout.settings.width >= 740 && LauncherLayout.settings.height <= 640 && LauncherLayout.settingsMinimum.width == LauncherLayout.settings.width,
              "The Settings window is about 760 by 640 points, can be made taller, and no lower than 420")
        let line = NSLayoutManager().defaultLineHeight(for: NSFont.preferredFont(forTextStyle: .subheadline))
        // How wide a sidebar that asks for this width is here: macOS 26 adds a margin to it, macOS 27 does not.
        let plain = LauncherWindow.make(root: NavigationSplitView {
            List { Text("Row") }.navigationSplitViewColumnWidth(LauncherLayout.settingsSidebar)
        } detail: { Color.clear }, size: LauncherLayout.settings, minimum: LauncherLayout.settingsMinimum)
        defer { plain.contentViewController = nil; plain.close() }
        try await settle(plain)
        let given = (plain.contentView.map { [$0] } ?? []).flatMap(\.descendants).compactMap { $0 as? NSSplitView }.first?.arrangedSubviews.first?.frame.width ?? 0
        check(given >= LauncherLayout.settingsSidebar && given < LauncherLayout.settingsSidebar + 24,
              "A sidebar that asks for \(LauncherLayout.settingsSidebar) points is \(given) points wide on this macOS")
        for pane in SettingsPane.allCases {
            navigation.show(pane)
            try await settle(window)
            let found = elements(window), views = (window.contentView.map { [$0] } ?? []).flatMap(\.descendants)
            let list = views.compactMap { $0 as? NSOutlineView }.first
            let sidebar = views.compactMap { $0 as? NSSplitView }.first?.arrangedSubviews.first?.frame.width
            check(window.title == pane.title && list?.numberOfRows == SettingsPane.allCases.count && sidebar == given
                  && list?.selectedRow == SettingsPane.allCases.firstIndex(of: pane)
                  && views.contains { $0 is NSSearchField && $0.bounds.width > 120 },
                  "The sidebar, \(Int(sidebar ?? 0)) points wide, lists the eight panes under its search field, with \(pane.title) chosen and named over the pane")
            let missing = SettingsCatalog.rows(in: pane).filter { row in
                !found.contains { $0.text == row.title } || !found.contains { $0.role == "AXStaticText" && $0.text.contains(row.detail) }
            }
            check(missing.isEmpty, "Every row of \(pane.title) is in its pane, with its title and its line"
                  + (missing.isEmpty ? "" : ": " + missing.map(\.id).joined(separator: ", ")))
            let tall = SettingsCatalog.rows(in: pane).filter { row in
                let height = found.first { $0.role == "AXStaticText" && $0.text.contains(row.detail) }?.frame.height ?? 0
                return height == 0 || height > line * 1.5
            }
            check(tall.isEmpty, "In \(pane.title) each row's line is one line at the window's size, \(Int(line)) points high"
                  + (tall.isEmpty ? "" : ": " + tall.map(\.id).joined(separator: ", ")))
            let headings = SettingsCatalog.sections(in: pane).filter(\.showsHeading).map(\.title)
            let unsaid = SettingsCatalog.sections(in: pane).filter { !$0.showsHeading }.map(\.title)
            check(headings.allSatisfy { title in found.contains { $0.text == title } }
                  && !found.contains { $0.role == "AXHeading" && unsaid.contains($0.text) }
                  && SettingsCatalog.sections(in: pane).filter { !$0.footer.isEmpty }.allSatisfy { section in found.contains { $0.text == section.footer } }
                  && SettingsCatalog.hints[pane].map { hint in found.contains { $0.text == hint } } ?? true,
                  "\(pane.title) has each section's heading and footer, and its hint")
            // The status bar's nine facts, the five sections of Chats, and Reading with its preview make the three panes that are longer than
            // the window. They scroll.
            if pane != .statusBar, pane != .chats, pane != .appearance {
                let scrolls = views.compactMap { $0 as? NSScrollView }.filter { !($0.documentView is NSOutlineView) }
                let fits = scrolls.allSatisfy { ($0.documentView?.frame.height ?? 0) <= $0.contentView.bounds.height + 1 }
                check(!scrolls.isEmpty && fits, "\(pane.title) shows all of its rows without scrolling at the size Settings opens at")
            }
        }

        let context = SettingsCatalog.sections(in: .harnesses).first { $0.title == "Context Window" }
        check(EngineKind.allCases.allSatisfy { kind in context?.note(on: kind).isEmpty == false && EngineKind.allCases.allSatisfy { $0 == kind || $0 == .endpoint || context?.note(on: kind).contains($0.name) == false } },
              "What is said of the context window is of the engine that is chosen, and names no other")

        // Status Bar: the bar's switch, and a switch for each fact, which can be used while the bar shows.
        navigation.show(.statusBar)
        try await settle(window)
        var found = elements(window)
        func toggle(_ title: String) -> Element? { found.first { $0.role == "AXCheckBox" && $0.text == title } }
        let facts = StatusItem.Kind.allCases.map { SettingsCatalog.row(SettingsCatalog.itemID($0)).title }
        check(toggle("Show Status Bar Under a Chat")?.value == "1" && facts.allSatisfy { toggle($0)?.value == "1" && toggle($0)?.enabled == true }
              && toggle("Mac Memory")?.help == StatusItem.Kind.memory.help,
              "Status Bar has the bar's switch and one for each of its nine facts, all on")
        check(toggle("Reading Speed")?.press() == true, "A fact can be turned off")
        await picker.settled()
        try await settle(window)
        found = elements(window)
        check(picker.statusItems == StatusItem.Kind.allCases.filter { $0 != .prefill } && store.statusItems == picker.statusItems
              && toggle("Reading Speed")?.value == "0", "Turned off in Settings, it leaves the bar and the file")
        check(toggle("Reading Speed")?.press() == true, "And on again")
        await picker.settled()
        check(store.statusItems == StatusItem.Kind.allCases, "Turned on, it goes back to its place in the bar's order")
        check(toggle("Show Status Bar Under a Chat")?.press() == true, "The bar can be hidden")
        await picker.settled()
        try await settle(window)
        found = elements(window)
        check(!picker.statusBar && !store.statusBar && facts.allSatisfy { toggle($0)?.enabled == false && toggle($0)?.value == "1" },
              "While the bar is hidden its facts show what was chosen and cannot be changed")
        picker.setStatusBar(true)
        await picker.settled()
        // A figure that not every engine says has a line of its own, which names the engine in use where that one doesn't.
        func noted(_ engine: any Engine) -> Bool {
            StatusItem.Kind.allCases.allSatisfy { kind in kind.note(on: engine).map { note in found.contains { $0.role == "AXStaticText" && $0.text == note } } ?? true }
        }
        check(picker.barEngine.kind == .omlx && noted(picker.barEngine) && found.contains { $0.text.hasSuffix("With others an estimate, in the Chat view only.") },
              "Status Bar says which engines tell the speeds")
        try store.setEngine(.ollama)
        picker.reload()
        await picker.settled()
        try await settle(window)
        found = elements(window)
        check(picker.barEngine.kind == .ollama && noted(picker.barEngine) && found.contains { $0.text.hasSuffix("With Ollama an estimate, in the Chat view only.") }
              && !found.contains { $0.text.contains("With others") } && facts.allSatisfy { toggle($0)?.enabled == true && toggle($0)?.value == "1" },
              "On Ollama it says so of Ollama, and every switch can be used: another project may have another engine")
        try store.setEngine(.standard)
        picker.reload()
        await picker.settled()

        // A search shows what it found, by pane, with the rows' own controls.
        navigation.search = "dock"
        try await settle(window)
        found = elements(window)
        let list = (window.contentView.map { [$0] } ?? []).flatMap(\.descendants).compactMap { $0 as? NSOutlineView }.first
        check(window.title == "Results for “dock”" && toggle("Show in Menu Bar")?.value == "1" && found.contains { $0.text == "Notify When a Chat Is Waiting" }
              && !found.contains { $0.text == "Start With" } && list?.selectedRow == -1,
              "A search for “dock” shows Show in Menu Bar and the notifications, and no pane is chosen while it is shown")
        check(toggle("Show in Menu Bar")?.press() == true, "Its switch can be used where it was found")
        await picker.settled()
        check(!picker.menuBar && !store.menuBar && (try? String(contentsOf: store.file("menu-bar"), encoding: .utf8)) == "off\n",
              "A switch among the results changes the setting as it does in its pane")
        picker.setMenuBar(true)
        await picker.settled()
        navigation.search = "xyzzy"
        try await settle(window)
        found = elements(window)
        check(found.contains { $0.text.contains("No Results") } && !found.contains { $0.role == "AXCheckBox" },
              "A word that is nowhere says that nothing was found")
        navigation.search = ""
        try await settle(window)
        check(window.title == "Status Bar" && list?.selectedRow == SettingsPane.allCases.firstIndex(of: .statusBar),
              "Clearing the search shows the pane again")

        // A change that cannot be saved says so at the foot of the window, until it is dismissed.
        let impatient = Store(store.dir, patience: .milliseconds(100))
        let held = PickerState(store: impatient, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        held.reload()
        let other = LauncherWindow.make(root: SettingsView(state: held), size: LauncherLayout.settings, minimum: LauncherLayout.settingsMinimum)
        defer { other.contentViewController = nil; other.close() }
        let holder = open(store.file("state.lock").path, O_CREAT | O_RDWR, 0o600)
        precondition(holder >= 0 && flock(holder, LOCK_EX) == 0)
        held.setNotifications(false)
        await held.settled()
        precondition(flock(holder, LOCK_UN) == 0)
        close(holder)
        try await settle(other)
        var shown = elements(other)
        check(held.settingsNotice == LauncherError.locked.rawValue && held.notifications && shown.contains { $0.text == LauncherError.locked.rawValue }
              && shown.contains { $0.role == "AXButton" && $0.text == "Dismiss" }, "A change that could not be saved is undone, and a banner at the foot says so")
        check(shown.first { $0.role == "AXButton" && $0.text == "Dismiss" }?.press() == true, "The banner can be dismissed")
        try await settle(other)
        shown = elements(other)
        check(held.settingsNotice.isEmpty && !shown.contains { $0.text == LauncherError.locked.rawValue }, "Dismissed, it goes")
    }

    /// Settings has one width, and only its height can be changed: also where an earlier version left it wider.
    private static func settingsWidth(_ root: URL) async throws {
        let width = LauncherLayout.settings.width
        func frame(_ content: CGFloat, _ window: NSWindow) -> CGFloat { window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: content, height: 0)).width }
        // What a saved frame becomes: its top left corner and its height stay, and it moves only to be whole on the screen.
        let screen = CGRect(x: 0, y: 60, width: 1440, height: 810)
        func held(_ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ tall: CGFloat) -> CGRect { FlooredWindow.held(CGRect(x: x, y: y, width: wide, height: tall), width: 760, within: screen) }
        check(held(200, 100, 1100, 700) == CGRect(x: 200, y: 100, width: 760, height: 700) && held(200, 100, 760, 700) == CGRect(x: 200, y: 100, width: 760, height: 700),
              "One that was wider keeps its place and its height, and one that has the width stays as it is")
        check(held(-300, 100, 1200, 700) == CGRect(x: 0, y: 100, width: 760, height: 700) && held(900, 100, 640, 500) == CGRect(x: 680, y: 100, width: 760, height: 500)
              && held(100, -200, 900, 600) == CGRect(x: 100, y: 60, width: 760, height: 600) && held(100, 60, 900, 1000) == CGRect(x: 100, y: 60, width: 760, height: 810),
              "One that would reach over an edge of the screen is moved in, and is no taller than it")

        let key = "NSWindow Frame " + SettingsWindow.autosave, kept = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(kept, forKey: key) }
        let picker = PickerState(store: Store(root.appendingPathComponent("width")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let place = NSScreen.main?.visibleFrame ?? screen, tall = min(600, place.height - 40)
        let old = CGRect(x: place.minX + 20, y: place.maxY - 20 - tall, width: min(1_100, place.width - 40), height: tall)
        let whole = NSScreen.main?.frame ?? screen
        UserDefaults.standard.set(([old.minX, old.minY, old.width, old.height, whole.minX, whole.minY, whole.width, whole.height].map { "\(Int($0))" }).joined(separator: " ") + " ", forKey: key)
        let window = SettingsWindow.make(state: picker)
        defer { window.contentViewController = nil; window.setFrameAutosaveName(""); window.close() }
        func wide() -> CGFloat { window.contentRect(forFrameRect: window.frame).width }
        check(old.width > width && wide() == width && window.frame.minX == old.minX && window.frame.maxY == old.maxY && window.frame.height == old.height,
              "A window that was left \(Int(old.width)) points wide opens \(Int(width)) wide, at its place and as tall as it was: \(window.frame), was \(old)")
        try await settle(window)
        // SwiftUI sets them again as it lays the window out, down to nothing and up to no end.
        func sizes() -> [NSSize] { [window.contentMinSize, window.contentMaxSize, window.minSize, window.maxSize] }
        func holds() -> Bool {
            window.contentMinSize.width == width && window.contentMaxSize.width == width && window.minSize.width == frame(width, window) && window.maxSize.width == frame(width, window)
                && window.contentMinSize.height >= LauncherLayout.settingsMinimum.height && window.maxSize.height > 2_000
        }
        check(holds() && window.contentMinSize.height == LauncherLayout.settingsMinimum.height && window.styleMask.contains(.resizable),
              "Laid out, its least and its most width are one, so that nothing is offered at its sides, and its height is free above \(Int(window.contentMinSize.height)): \(sizes())")
        (window.contentMinSize, window.contentMaxSize) = (.zero, NSSize(width: 10_000, height: 10_000))
        check(holds(), "And they stay so, whatever is set later: \(sizes())")
        (window.minSize, window.maxSize) = (.zero, NSSize(width: 10_000, height: 10_000))
        check(holds(), "By either name: \(sizes())")
        window.zoom(nil)
        check(wide() == width && place.insetBy(dx: -1, dy: -1).contains(window.frame), "Zoomed it is taller at the most: \(window.frame)")
        let taller = CGRect(x: old.minX, y: place.minY + 10, width: window.frame.width, height: min(700, place.height - 20))
        window.setFrame(taller, display: false)
        window.saveFrame(usingName: SettingsWindow.autosave)
        window.setFrameAutosaveName("")
        let next = SettingsWindow.make(state: picker)
        defer { next.contentViewController = nil; next.setFrameAutosaveName(""); next.close() }
        check(window.frame == taller && next.frame == taller, "The height that is chosen is there the next time: \(next.frame), chosen \(taller)")
        check(!window.collectionBehavior.contains(.fullScreenPrimary) && window.collectionBehavior.contains(.fullScreenNone) && window.standardWindowButton(.zoomButton)?.isEnabled == false, "It has no full screen, and its green button is dimmed")
    }

    /// ⌘F with Settings in front goes to its search field. The app delegate's own Settings window is used, never shown.
    private static func settingsFind(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("find"))
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let delegate = AppDelegate(forceWindow: true, state: picker)
        var fronted: [NSWindow] = []
        delegate.front = { window, _ in fronted.append(window) }
        picker.openSettings(pane: .chats)
        guard let settings = delegate.settings else { fatalError("FAILED: Settings opens a window") }
        defer { settings.contentViewController = nil; settings.close() }
        check(fronted.count == 1 && fronted[0] === settings && !settings.isVisible && settings.frameAutosaveName == SettingsWindow.autosave
              && settings.contentMinSize == LauncherLayout.settingsMinimum && picker.settingsNavigation.pane == .chats,
              "Settings opens at the pane it is asked for, in a window that keeps its place and size")
        picker.openSettings()
        check(fronted.count == 2 && delegate.settings === settings, "Asked again, the same window comes forward")
        try await settle(settings)

        let item = NSMenuItem(title: "Find", action: #selector(AppDelegate.run(_:)), keyEquivalent: "f")
        item.tag = Command.find.rawValue
        let main = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        main.isReleasedWhenClosed = false
        check(AppDelegate.findsSettings(key: settings, settings: settings) && !AppDelegate.findsSettings(key: main, settings: settings)
              && !AppDelegate.findsSettings(key: nil, settings: settings) && !AppDelegate.findsSettings(key: settings, settings: nil),
              "Find is for the Settings window only while it has the keyboard")
        delegate.keyWindow = { settings }
        check(delegate.validateMenuItem(item) && item.title == "Find", "With Settings in front, Edit › Find can be chosen")
        delegate.run(item)
        check(picker.settingsNavigation.searching && !picker.searching, "⌘F in Settings goes to its search, not to the projects' search")
        try await settle(settings)
        let editor = settings.firstResponder as? NSTextView
        check(editor?.delegate is NSSearchField, "The search field has the keyboard")
        picker.settingsNavigation.searching = false
        delegate.keyWindow = { main }
        delegate.run(item)
        check(!picker.settingsNavigation.searching && picker.searching, "With the app's window in front, ⌘F is the projects' search as before")
    }

    // MARK: Reset to Defaults

    private static func settingsReset(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("reset"))
        let project = root.appendingPathComponent("Project")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        // What is not a choice of the Settings window: a project, its pin, model, harness and options, an open chat.
        try store.record(project.path, time: 100, limit: 10)
        try store.edit(project.path, operation: "toggle")
        try store.assign(project.path, model: large)
        try store.assign(project.path, harness: "codex")
        try store.assign(project.path, options: "--sandbox read-only", harness: "codex")
        try store.keep(chats: [KeptChat(folder: project.path, harness: "codex", model: large)])
        // And every choice of the window, away from how it is at first.
        try store.setTerminal(true)
        try store.setChatPlace(.terminal)
        try store.setNotifications(false)
        try store.setNoticesStuck(false)
        try store.setAster(false)
        try store.setAster(false, AsterSettings.agents)
        try store.setAster(false, AsterSettings.moves)
        try store.setUndoKept(false)
        try store.setFontSize(18)
        try store.setFontFamily("Menlo")
        try store.setStatusBar(false)
        try store.setStatusItems([.gpu, .model])
        try store.setMenuBar(false)
        try store.setTool("codex")
        try store.setHarnessUpdates(false)
        try store.setBenchmarkKeeping(.never)
        try store.setUpdateChannel(.beta)
        try store.setAppUpdates(false)
        let picker = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        picker.browsers.start(store: store, helper: nil, resources: nil, chats: { [] })
        defer { picker.browsers.stop() }
        var policy = BrowserPolicy()
        policy.enabled = false
        policy.scripts = true
        policy.unasked = true
        policy.devServers = false
        policy.askBeforeTakeOver = false
        policy.anySite = true
        policy.sites = [project.path: ["example.com"]]
        picker.browsers.update(policy)
        picker.reload()
        picker.setAppearance(.dark)
        let kept = (projects: try store.projects(), models: store.savedModels(), harnesses: store.harnesses(),
                    options: store.launchOptions(), chats: store.openChats())
        check(kept.projects.first?.pinned == true && kept.models?[project.path] == large && kept.harnesses[project.path] == "codex"
              && !kept.options.isEmpty && kept.chats.count == 1 && picker.fallbackTool == "codex" && picker.terminal && !picker.menuBar
              && picker.terminals.fontSize == 18 && picker.appearance == .dark && !picker.noticesStuck && !picker.terminals.noticesStuck && !picker.undoKept && !picker.aster && !picker.asterAgents && !picker.asterMoves,
              "Before the reset: a pinned project with its own model, harness, options and an open chat, and every choice changed")
        let before = store.signature

        picker.resetSettings()
        await picker.settled()
        let fresh = BrowserPolicy()
        check(!store.terminal && store.chatPlace == .window && store.notifications && store.fontSize == TerminalFont.standard
              && store.fontFamily == TerminalFont.system && store.statusBar && store.statusItems == StatusItem.Kind.standard
              && store.menuBar && store.tool == Harness.standard && !fm.fileExists(atPath: store.file("harness").path)
              && store.harnessUpdates && store.restoresChats && store.noticesStuck && store.undoKept && store.aster && store.asterAgents && store.asterMoves && Appearance.current == .system,
              "Reset to Defaults writes every choice of the window as it is at first, through the settings folder")
        check(!picker.terminal && picker.chatPlace == .window && picker.notifications && picker.terminals.fontSize == TerminalFont.standard
              && picker.terminals.fontFamily == TerminalFont.system && picker.statusBar && picker.statusItems == StatusItem.Kind.standard
              && picker.menuBar && picker.fallbackTool == Harness.standard && picker.updateChecks && picker.appearance == .system
              && picker.noticesStuck && picker.terminals.noticesStuck && picker.undoKept && picker.aster && picker.asterAgents && picker.asterMoves && HookWiring.steps
              && picker.settingsNotice.isEmpty && store.signature != before,
              "The window follows at once, as it does for a click, and a change is noticed elsewhere")
        check(store.benchmarkKeeping == .week && picker.benchmarkKeeping == .week, "And how long the benchmark keeps its run folders")
        check(store.updateChannel == .stable && picker.updates.channel == .stable && !store.appUpdates && !picker.updates.automatic,
              "The update channel goes back to Stable, and whether GitHub is asked at all stays as it was chosen")
        let browser = picker.browsers.policy
        check(browser.enabled == fresh.enabled && browser.scripts == fresh.scripts && browser.unasked == fresh.unasked
              && browser.devServers == fresh.devServers && browser.askBeforeTakeOver == fresh.askBeforeTakeOver && browser.askBeforeTakeOver
              && browser.anySite == fresh.anySite && !browser.anySite
              && browser.sites == policy.sites && BrowserPolicy.load(from: store) == browser,
              "The browser's switches go back too, and the sites that were allowed stay")
        check(try store.projects() == kept.projects && store.savedModels() == kept.models && store.harnesses() == kept.harnesses
              && store.launchOptions() == kept.options && store.openChats() == kept.chats,
              "Projects, pins, models, each project's harness and launch options, and the open chats stay as they were")
    }
}
