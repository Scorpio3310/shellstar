import AppKit
import Foundation
import SwiftUI

/// The tray under the field of a project's page: what each of its places says, how they have room in a narrow window, what a click
/// on one does, and its two popovers. Part of SHELLSTAR_TEST_ONLY=page; SHELLSTAR_RENDER_ONLY=tray draws it in its states.
extension Tests {
    static func projectTray(_ root: URL) async throws {
        trayFolder()
        trayInstructions()
        trayRest()
        trayRoom()
        try await trayPage(root)
        try await trayPanels(root)
        try await trayLine(root)
    }

    // MARK: What each place says

    private static func trayFolder() {
        func fence(_ choice: Fence.Setting.Choice, _ can: Fence.Availability = .available, terminal: Bool = false, name: String = "Claude Code") -> ProjectSetting {
            .fence(name: name, availability: can, setting: .init(choice), terminal: terminal)
        }
        let off = fence(.off), keep = fence(.keep), quiet = fence(.keepUnasked)
        check([off, keep, quiet].map(\.text) == ["Files anywhere", "This folder only", "This folder only, doesn’t ask"], "What a chat can reach on the disk is said in words: \([off, keep, quiet].map(\.text))")
        check(!off.set && keep.set && quiet.set && ![off, keep, quiet].contains(where: \.warns) && off.symbol == "lock.open" && keep.symbol == "lock", "Off is quiet and its lock is open, on is in the page's ink with the lock shut")
        let gateway = Fence.availability("hermes"), hermes = fence(.off, gateway, name: "Hermes Agent"), held = fence(.keep, gateway, name: "Hermes Agent")
        check(hermes.text == "Files anywhere" && !hermes.warns && !hermes.set && hermes.tip.contains("gateway outside this chat"), "Where the harness can't be kept that is said, with why under the pointer: \(hermes.tip)")
        check(held.text == "Can’t keep to this folder" && held.warns && held.symbol == "lock.open" && held.value.contains("starts no chat here"), "and in orange where the project says that it is to be, as no chat of it starts then: \(held.value)")
        check(fence(.off, .pending("Not yet for Goose.")).tip == "Not yet for Goose.", "So is a harness that isn't known well enough")
        let first = fence(.keep, .firstStart("Start Goose once with this off first."), name: "Goose")
        check(first.warns && first.tip.hasPrefix("Start Goose once with this off first. Chats change files only") && !fence(.off, .firstStart("Start Goose once.")).warns, "One that has to be started without it first says so, and only where it is on: \(first.tip)")
        check(fence(.keep, terminal: true).warns && fence(.keep, terminal: true).note == "Chats that open in the Terminal app can’t be kept to a folder" && !fence(.off, terminal: true).warns, "In Terminal it doesn't hold, which is orange as well")
        check(fence(.keep, gateway, terminal: true).note == "Chats that open in the Terminal app can’t be kept to a folder", "There such a harness does start, and what is said is that")
        let loose = [Fence.Setting.Choice.off, .keep, .keepUnasked].map { ProjectSetting.fence(name: "Claude Code", availability: .available, setting: .init($0), loose: true) }
        check(loose.map(\.text) == ["Files anywhere", "Its own folder only", "Its own folder only, doesn’t ask"] && loose[1].tip.contains("the folder that Shellstar keeps for them") && !loose.contains { ($0.text + $0.tip).lowercased().contains("this folder") },
              "Without a project nobody named a folder, so none is “this” one: \(loose.map(\.tip))")
        let block = ProjectSetting.fence(name: "Codex", availability: .available, setting: Fence.Setting(.off), byBlock: true)
        check(block.text == "This folder only" && block.set && !block.warns && block.symbol == "lock" && block.tip.hasPrefix(ProjectSetting.keptByBlock + ". Chats change files only"), "Codex is kept to the folder by Block Internet, and the tray says so and why: \(block.tip)")
        check(ProjectSetting.fence(name: "Codex", availability: .available, setting: Fence.Setting(.keep), byBlock: true).note == nil, "Where it was chosen there is nothing to explain")
        let why = ProjectFolderPanel.why(home: false, can: .available, setting: Fence.Setting(.off), name: "Codex", terminal: false, byBlock: true)
        check(why?.words == ProjectSetting.keptByBlock && why?.warns == false, "and its panel says it over the choices, one of which says Files anywhere: \(String(describing: why))")
    }

    private static func trayInstructions() {
        func said(_ change: (inout InstructionsEditor.Summary) -> Void, tool: String = "claude", terminal: Bool = false) -> ProjectSetting {
            var summary = InstructionsEditor.Summary(files: InstructionFiles(folder: "/tmp/shop"))
            change(&summary)
            return .instructions(summary, tool: tool, terminal: terminal)
        }
        func agents(_ text: String) -> (inout InstructionsEditor.Summary) -> Void { { ($0.files.agents, $0.files.agentsText, $0.files.agentsBytes, $0.files.anyAgents) = ("/tmp/shop/AGENTS.md", text, text.utf8.count, true) } }
        func claude(_ text: String) -> (inout InstructionsEditor.Summary) -> Void { { ($0.files.claude, $0.files.claudeText, $0.files.claudeChain, $0.files.claudeHere, $0.files.anyClaude) = ("/tmp/shop/CLAUDE.md", text, text, true, true) } }
        let none = said { _ in }
        check(none.text == "No instructions" && !none.set && !none.warns && none.help.contains("saves them as AGENTS.md"), "Without any the tray says so, quietly: \(none.help)")
        check(ProjectSetting.instructions(nil).text == "Instructions" && !ProjectSetting.instructions(nil).set, "Before the folder was read it says nothing of what is in it")
        let one = said(agents("Run npm test.\n"))
        check(one.text == "1 line of instructions" && one.set && !one.warns && one.tip.hasPrefix("AGENTS.md · 1 line. AGENTS.md in this folder"), "The file's name is under the pointer: \(one.tip)")
        let both = said { agents("One\nTwo\n")(&$0); $0.personal = "Three\n" }
        check(both.text == "3 lines of instructions" && both.tip.contains("1 line for you"), "The project's and the person's own are counted together: \(both.text), \(both.tip)")
        check(said { $0.personal = "Mine\nToo\n" }.text == "2 lines of instructions", "The person's own alone count too")
        check(said { agents("One\nTwo\n")(&$0); claude("@AGENTS.md\n")(&$0) }.text == "2 lines of instructions" && said { agents("One\nTwo\n")(&$0); claude("One\nTwo\n")(&$0) }.text == "2 lines of instructions"
              && said { agents("One\nTwo\n")(&$0); claude("@AGENTS.md\n\nMore\n")(&$0) }.text == "3 lines of instructions", "A CLAUDE.md that only names AGENTS.md, or is the same file, adds none, and what it has besides counts")
        let missed = said(claude("One\nTwo\n"), tool: "codex"), got = said(claude("One\nTwo\n"), tool: "claude")
        check(missed.text == "2 lines of instructions" && missed.warns && missed.note?.contains("read CLAUDE.md") == true && missed.tip.contains("CLAUDE.md · 2 lines") && missed.tip.contains("Codex"), "Where the project's harness doesn't get them it is orange, and says who misses them: \(missed.tip)")
        check(got.text == "2 lines of instructions" && got.set && !got.warns && got.note == nil && got.tip.contains("Codex") && got.tip.contains("Mistral Vibe"), "Where only others don't, it stays in the page's ink, and its help names them: \(got.tip)")
        let given = said { claude("One\n")(&$0); $0.readsClaude = true }
        check(!given.tip.contains("Codex") && given.tip.contains("Mistral Vibe"), "Given to every harness that can, only those that can't are named: \(given.tip)")
        check(missed.tip.components(separatedBy: "Codex").count == 2, "Whom they miss is said once")
        // What the project's harness is never given is said as well, and nothing where there is nothing to give.
        let mine: (inout InstructionsEditor.Summary) -> Void = { $0.personal = "Mine\n" }
        let vibe = said(mine, tool: "vibe"), claw = said(agents("One\n"), tool: "openclaw"), outside = said(mine, terminal: true)
        check(vibe.warns && vibe.note == "Mistral Vibe can’t be given your own" && vibe.tip.hasSuffix("Mistral Vibe can’t be given your own") && !said(agents("One\n"), tool: "vibe").warns, "The person's own lines, for a harness that takes none: \(vibe.tip)")
        check(claw.warns && claw.note == "OpenClaw reads its own workspace only" && !said({ _ in }, tool: "openclaw").warns, "OpenClaw reads neither: \(claw.tip)")
        check(outside.warns && outside.note == "Chats that open in the Terminal app aren’t given your own" && !said(agents("One\n"), terminal: true).warns, "In Terminal nobody gives them the person's own: \(outside.tip)")
        let above = said { $0.files.anyAgents = true }
        check(above.text == "Instructions from above" && above.set, "Those of a folder above are not none: \(above.text)")
    }

    private static func trayRest() {
        let test = ProjectCheck(command: "npm test")
        func ran(_ state: ProjectCheckWord.State) -> ProjectSetting { .check(test, word: ProjectCheckWord(command: "npm test", state: state, chat: UUID())) }
        check([ran(.running), ran(.passed), ran(.failed)].map(\.text) == ["npm test is running", "npm test passed", "npm test failed"] && [ran(.running), ran(.passed), ran(.failed)].map(\.sign) == [.running, .passed, .failed], "A check says how it went the last time")
        check(ran(.failed).warns && !ran(.passed).warns && !ran(.running).warns && ProjectSetting.check(test).text == "npm test", "and only a failure is orange. One that hasn't run says its command")
        for (line, count, words, short) in [("", 0, "No launch options", "No options"), ("--verbose", 1, "1 launch option", "1 option"), ("--add-dir ../shared --verbose", 2, "2 launch options", "2 options"),
                                            ("--add-dir=\"/tmp/a b\" -c x=1 -- more", 2, "2 launch options", "2 options"), ("exec fast", 2, "2 launch options", "2 options")] {
            let row = ProjectSetting.options(line, name: "Claude Code")
            check(row.text == words && row.short == short && row.set == (count > 0), "Launch options are counted, and not their values: \(line) is \(row.text)")
        }
        check(ProjectSetting.options("--verbose", name: "Pi", loose: true).tip == "Pi starts in chats without a project with: --verbose" && ProjectSetting.options("", name: "Pi", loose: true).tip.contains("Pi in chats without a project"), "The chats without a project aren't called one")
        check(ProjectSetting.options("--verbose", name: "Pi").tip == "Pi starts in this project with: --verbose", "What they are is under the pointer")
        check(ProjectSetting.sentences(["One.", nil, "Two", "", "Three"]) == "One. Two. Three", "Notes and help read as sentences")
    }

    // MARK: The room

    private static func trayRoom() {
        let rows: [ProjectSetting] = [.fence(name: "Claude Code", availability: .available, setting: .init(.keepUnasked)), .network(ProjectNetwork(), blocked: false),
                                      .instructions(.init(files: InstructionFiles(folder: "/tmp/shop"), personal: String(repeating: "x\n", count: 106))), .check(ProjectCheck(command: "npm test")), .options("", name: "Claude Code")]
        let end = (named: CGFloat(230), short: CGFloat(110))
        func room(_ width: CGFloat) -> ProjectTrayRoom { .of(width, rows, end: end) }
        let wide = room(1000)
        check(wide == ProjectTrayRoom() && rows.map(wide.text) == rows.map { $0.text }, "With room every place has its words")
        var seen: [ProjectTrayRoom] = []
        for width in stride(from: CGFloat(1000), through: 330, by: -1) { let now = room(width); if seen.last != now { seen.append(now) } }
        check(seen.first == ProjectTrayRoom() && seen.dropFirst().first == .init(words: .short) && seen.contains(.init(words: .shorter, named: false)) && seen.contains(.init(words: .none)) && seen.last?.rows == 2,
              "Narrower the launch options say less, then the instructions, then the three on the right are signs, and then there is a second row: \(seen)")
        check(ProjectTrayRoom(words: .short).text(rows[2]) == "106 lines of instructions" && ProjectTrayRoom(words: .short).text(rows[4]) == "No options" && ProjectTrayRoom(words: .shorter).text(rows[2]) == "106 lines", "in this order: \(rows.map(ProjectTrayRoom(words: .shorter).text))")
        check(seen.firstIndex(of: .init(words: .shorter)).map { shorter in seen.firstIndex { !$0.named }.map { shorter < $0 } == true } == true, "The name of a branch to come stays longer than the long words")
        check(seen.map(\.rows) == seen.map(\.rows).sorted(), "Once there are two rows there is none less: \(seen.map(\.rows))")
        check(seen.allSatisfy { $0.text(rows[0]) == "This folder only, doesn’t ask" && $0.text(rows[1]) == "Internet allowed" }, "What a chat can reach is never cut, nor a sign alone")
        // What is worked out by numbers holds in the window: nothing over another, nothing out of it.
        for width in stride(from: CGFloat(360), through: 820, by: 20) {
            let now = room(width), between = ProjectTrayRoom.between
            let last = now.named ? end.named : end.short
            let split = now.rows == 1 ? [rows.map(now.width) + [ProjectTrayRoom.line, last]] : [rows.prefix(2).map(now.width), rows.dropFirst(2).map(now.width) + [last]]
            check(split.allSatisfy { $0.reduce(0, +) + between * CGFloat($0.count - 1) <= width - ProjectTrayRoom.side * 2 }, "At \(width) points each row has room for what stands in it: \(split)")
        }
        for row in rows + [.check(ProjectCheck(command: String(repeating: "npm run test ", count: 9)))] {
            for text in [row.text, nil] {
                var room = ProjectTrayRoom()
                room.words = text == nil ? .none : .whole
                let drawn = NSHostingView(rootView: ProjectTrayLabel(row: row, text: text)).fittingSize
                guard text != nil || !ProjectTrayRoom.reach.contains(row.kind) else { continue }
                check(abs(drawn.width - room.width(row)) <= 1.5 && drawn.height == ProjectTrayRoom.tall, "A place is as wide as it was taken for: \(row.kind) \(text ?? "sign") \(drawn.width), \(room.width(row))")
            }
        }
    }

    // MARK: In the window

    @MainActor private final class TrayWindow {
        let window: NSWindow
        init(_ view: some View, _ size: CGSize) {
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
        }
        var elements: [Element] { window.contentView?.layoutSubtreeIfNeeded(); return Tests.elements(window) }
        func named(_ text: String) -> Element? { elements.first { !$0.frame.isEmpty && $0.text == text } }
        /// The place where the chat works is a menu, whose button SwiftUI names by its value here.
        var place: Element? { elements.first { $0.role == "AXMenuButton" && $0.value.hasPrefix("main") } }
        func has(_ text: String) -> Bool { elements.contains { $0.text == text } }
        func says(_ text: String) -> Bool { elements.contains { $0.text.contains(text) } }
        /// A switch, which is found where it stands: SwiftUI leaves the control itself out of the tree.
        func toggle(_ name: String) -> Bool {
            func look(_ view: NSView) -> [NSSwitch] { (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap(look) }
            window.contentView?.layoutSubtreeIfNeeded()
            guard let content = window.contentView, let place = named(name)?.frame else { return false }
            let found = look(content).min { abs(window.convertToScreen($0.convert($0.bounds, to: nil)).midY - place.midY) < abs(window.convertToScreen($1.convert($1.bounds, to: nil)).midY - place.midY) }
            guard let found, found.isEnabled else { return false }
            found.performClick(nil)
            return true
        }
        func end() { window.contentView = nil; window.close() }
    }
    private static func traySoon(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    private static func trayPage(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let mac = try await PageMac(root, "tray-page", projects: ["shop"]), state = mac.state, shop = mac.path("shop")
        try "Run npm test.\nPrices are in euros.\n".write(toFile: shop + "/AGENTS.md", atomically: true, encoding: .utf8)
        mac.repositories.set([shop])
        mac.changes.set(2)
        mac.open("shop")
        state.inspect()
        await state.settled()
        let shown = TrayWindow(ProjectDetail(state: state), CGSize(width: 900, height: 760))
        defer { shown.end() }
        _ = await traySoon { state.repository?.changes == 2 && shown.named("Instructions")?.value == "2 lines of instructions" && shown.place != nil }
        let names = ["Keep to This Folder", "Network", "Instructions", CheckSheet.title, "Launch Options"], places = names.map { shown.named($0) } + [shown.place]
        check(places.allSatisfy { $0?.enabled == true && !($0?.help.isEmpty ?? true) }, "Each place of the tray has a name, and help: \(places.map { $0?.help ?? "-" }), \(shown.elements.filter { !$0.text.isEmpty }.map { $0.role + " " + $0.text })")
        check(places.prefix(5).map { $0?.value ?? "-" } == ["Files anywhere", "Internet allowed", "2 lines of instructions", "No check", "No launch options"] && places[5]?.value.hasPrefix("main") == true, "and what it says as its value: \(places.map { $0?.value ?? "-" })")
        check(places.prefix(5).allSatisfy { $0?.role == "AXButton" }, "The five are buttons: \(places.map { $0?.role ?? "-" })")
        let frames = places.compactMap { $0?.frame }
        check(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 0.5 && abs($0.midY - $1.midY) < 1.5 }, "They stand in one row, in this order, the place of the chat at its end: \(frames)")
        check(!shown.has("Project Settings…") && !shown.says("Loads first") && !shown.says("Model loaded"), "What was behind Project Settings… is all there, and nothing is said of the model that its button says")

        // The three that open their own windows, as they were.
        check(shown.named("Instructions")?.press() == true && state.screen == .instructions && state.instructions.path == shop && state.instructions.scope == .project, "Instructions opens its sheet at once, on what is in the project")
        let sheet = TrayWindow(InstructionsSheet(state: state), CGSize(width: 900, height: 700))
        check(sheet.has("In the Project") && sheet.has("Just for Me"), "which has both its tabs: \(sheet.elements.map(\.text).filter { !$0.isEmpty }.prefix(12))")
        sheet.end()
        state.show(.projects)
        check(shown.named(CheckSheet.title)?.press() == true && state.screen == .check && state.checkEditor?.path == shop, "Check After Each Turn opens its own")
        state.closeCheck()
        state.show(.projects)
        check(shown.named("Launch Options")?.press() == true && state.screen == .options, "and Launch Options its")
        state.show(.projects)

        // What was changed elsewhere is said once it is known.
        state.optionsDraft = "--verbose"
        state.show(.options)
        state.optionsDraft = "--verbose"
        state.saveOptions()
        await state.settled()
        try "One\n".write(toFile: shop + "/AGENTS.md", atomically: true, encoding: .utf8)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        check(await traySoon { shown.named("Launch Options")?.value == "1 launch option" && shown.named("Instructions")?.value == "1 line of instructions" },
              "Another number of options is there at once, and a file that an editor changed once the app is in front again: \(shown.named("Launch Options")?.value ?? "-"), \(shown.named("Instructions")?.value ?? "-")")

        // A narrow window: still every place, by its name, and none over another.
        check(ProjectPage.across(900, bars: .overlay) == 820 && ProjectPage.across(600, bars: .overlay) == 552 && ProjectPage.across(600, bars: .legacy) < 552, "Scroll bars that always show take their room from the tray")
        for width in [CGFloat(700), 560, 440] {
            shown.window.setContentSize(CGSize(width: width, height: 700))
            _ = await traySoon(.seconds(2)) { shown.named("Launch Options").map { $0.frame.maxX <= shown.window.frame.maxX } == true }
            try? await Task.sleep(for: .milliseconds(120))
            let frames = (names.map { shown.named($0) } + [shown.place]).compactMap { $0?.frame }, inside = shown.window.frame.insetBy(dx: ChatColumn.margin, dy: 0)
            let words = (names.map { shown.named($0) } + [shown.place]).compactMap { $0?.frame.width }.reduce(0, +), rows = Set(frames.map { $0.midY.rounded() }).count
            check(rows == (width < 500 ? 2 : 1) && (width != 560 || frames[2 ... 4].allSatisfy { $0.width == ProjectTrayRoom.bare }) && words <= CGFloat(rows) * (width - 48), "At \(width) points it has as many words as there is room for: \(frames)")
            check(frames.count == 6 && frames.allSatisfy { $0.minX >= inside.minX - 0.5 && $0.maxX <= inside.maxX + 0.5 }, "At \(width) points all six are in it: \(frames)")
            check(frames.indices.allSatisfy { a in frames.indices.allSatisfy { b in a >= b || !frames[a].insetBy(dx: 1, dy: 1).intersects(frames[b].insetBy(dx: 1, dy: 1)) } }, "and none is over another: \(frames)")
        }
        await mac.end()

        // The chats without a project.
        let loose = try await PageMac(root, "tray-loose", projects: ["shop"])
        setenv(LooseChats.variable, root.appendingPathComponent("tray-loose/Chats").path, 1)
        defer { setenv(LooseChats.variable, root.appendingPathComponent("loose-chats").path, 1) }
        loose.state.choose(try LooseChats.prepare())
        await loose.state.settled()
        loose.state.settleDraft()
        let free = TrayWindow(ProjectDetail(state: loose.state), CGSize(width: 900, height: 700))
        defer { free.end() }
        _ = await traySoon { free.named("Keep to This Folder") != nil }
        check(free.named("Keep to This Folder") != nil && free.named("Launch Options") != nil && free.named("Show in Finder") != nil && ["Network", "Instructions", CheckSheet.title].allSatisfy { free.named($0) == nil } && !free.elements.contains { $0.role == "AXMenuButton" && $0.value.hasPrefix("main") },
              "Without a project the tray has the folder, the launch options and Show in Finder alone")
        let policy = loose.state.network.policy
        loose.state.setFirstBlock(true)
        _ = await traySoon { free.named("Network") != nil }
        check(free.named("Network") != nil, "and the network while the internet is blocked, as First Steps or Settings had it")
        loose.state.setNetworkPolicy(policy, saysNewChats: true)
        _ = await traySoon { free.named("Network") == nil }
        check(free.named("Network") == nil, "and no longer once it isn't")
        await loose.end()
    }

    // MARK: The popovers

    private static func trayPanels(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let mac = try await PageMac(root, "tray-panels", projects: ["shop"]), state = mac.state, shop = mac.path("shop"), other = mac.path("design")
        mac.open("shop")
        var more = 0, closed = 0
        func folder(_ path: String? = nil) -> TrayWindow { TrayWindow(ProjectFolderPanel(state: state, path: path ?? shop, more: { more += 1 }, close: { closed += 1 }), CGSize(width: ProjectFolderPanel.width, height: 340)) }
        // A row is read as its title and its line, which begins with a capital.
        func row(_ window: TrayWindow, _ title: String) -> Element? { window.elements.first { $0.role == "AXButton" && $0.text.hasPrefix(title + ", ") && $0.text.dropFirst(title.count + 2).first?.isUppercase == true } }
        state.setFence(shop, .init(.off, also: [other]))
        let first = folder()
        check(first.has("Keep to This Folder") && first.says("For chats in shop, from their next start") && ["Files anywhere", "This folder only", "This folder only, and don’t ask"].allSatisfy { row(first, $0)?.enabled == true }, "The folder's popover has the three choices: \(first.elements.map(\.text))")
        check(row(first, "This folder only")?.press() == true && state.fence(for: shop) == .init(.keep, also: [other]) && state.store.fence(for: shop) == .init(.keep, also: [other]) && closed == 1, "A click counts at once, is kept, and closes it: \(state.fence(for: shop))")
        check(row(first, "This folder only, and don’t ask")?.press() == true && state.store.fence(for: shop).choice == .keepUnasked, "and so does the third")
        check(await traySoon { first.says("1 other folder") } && first.elements.first { $0.role == "AXButton" && $0.text.hasPrefix(ProjectFolderPanel.foot) }?.press() == true && more == 1, "Its last line says how many folders are allowed besides, and opens the sheet that has them")
        check(row(first, "Files anywhere")?.press() == true && state.store.fence(for: shop) == .init(.off, also: [other]), "Off, the folders that were allowed are kept for the next time: \(state.store.fence(for: shop))")
        first.end()
        // The keys are the open popover's: Return behind it would send what is written, and an arrow leave the page.
        state.setFence(shop, Fence.Setting(.off))
        let panels = state.drafts.panels
        panels.open = .folder
        check(state.openPanels === panels && panels.open?.setting == .fence && state.runsKey(125) && panels.spot == ProjectFolderPanel.spot(.off), "The arrows begin at the choice that is in force: \(String(describing: panels.spot))")
        _ = state.runsKey(126)
        check(panels.spot == ProjectFolderPanel.spot(.off) && state.runsKey(125) && panels.spot == ProjectFolderPanel.spot(.keep) && state.fence(for: shop).choice == .off, "go through the three, and choose nothing by themselves")
        check(state.runsKey(36) && panels.open == nil && state.fence(for: shop).choice == .keep, "Return chooses, and closes it: \(state.fence(for: shop).choice)")
        panels.open = .folder
        check(state.runsKey(36) && panels.open == nil && state.fence(for: shop).choice == .keep, "Return alone changes nothing, and is nobody else's")
        for each in [ChoicePanels.Panel.network, .check] {
            panels.open = each
            check(state.runsKey(125) && state.runsKey(126) && panels.open == each && state.runsKey(36) && panels.open == nil, "Nor is a key of the other two: \(each)")
        }
        check([ProjectSetting.Kind.instructions, .options].allSatisfy { ChoicePanels.Panel($0) == nil }, "Instructions and launch options have no popover")
        // Don't Ask in This Folder in the mode's menu turns on what it needs, and isn't grey for the want of it.
        state.setFence(shop, Fence.Setting(.off))
        state.settleDraft()
        if let draft = state.draft?.conversation {
            state.followFence()
            let way = FenceWords.way(state, draft, nil), before = draft.permission
            ProjectFolderPanel.choose(.keepUnasked, state, shop)
            state.followFence()
            check(!way.off && way.note == "Turns on Keep to This Folder as well" && before != .inFolder && draft.permission == .inFolder && state.fence(for: shop).choice == .keepUnasked, "One choice, and the project keeps its chats and doesn't ask: \(way) \(draft.permission.rawValue)")
            state.setFence(shop, Fence.Setting(.off, also: [other]))
            state.followFence()
        } else { check(false, "The page has its chat") }
        let home = folder(Fence.home)
        check(home.says("This folder holds your home folder") && row(home, "Files anywhere")?.enabled == true && row(home, "This folder only")?.enabled == false && !home.says(ProjectFolderPanel.foot), "A folder that is the home folder can't be kept, and says why: \(home.elements.map(\.text))")
        home.end()
        // A harness that can't be kept, in a project that says it is to be: the way out is here.
        state.setFence(shop, .init(.keep))
        state.pickHarness("hermes")
        await state.settled()
        let hermes = folder()
        check(hermes.says("starts no chat here while Keep to This Folder is on") && hermes.says("gateway outside this chat") && row(hermes, "This folder only")?.enabled == false && row(hermes, "Files anywhere")?.press() == true && !state.fence(for: shop).on,
              "One that can't be kept says it in the popover, where it can still be switched off: \(hermes.elements.map(\.text))")
        hermes.end()
        state.pickHarness("claude")
        await state.settled()

        // The instructions go by the project's harness.
        try "One\nTwo\n".write(toFile: shop + "/CLAUDE.md", atomically: true, encoding: .utf8)
        state.refreshInstructions(shop)
        func orange() -> Bool? { ProjectSetting.all(state).first { $0.kind == .instructions }?.warns }
        let claude = orange()
        state.pickHarness("codex")
        await state.settled()
        check(claude == false && orange() == true, "With CLAUDE.md alone the tray is orange for Codex, and not for Claude Code: \(String(describing: claude)), \(String(describing: orange()))")
        state.pickHarness("claude")
        await state.settled()

        // Network.
        await state.networks.ready()
        state.networks.save(shop) { $0.set("shop-api.test", on: true); $0.set("youtube.com", on: false) }
        let net = TrayWindow(ProjectNetworkPanel(state: state, path: shop, more: { more += 1 }), CGSize(width: ProjectNetworkPanel.width, height: 420))
        check(net.says("For new chats in shop") && ["Block Internet", NetworkWords.skip, "shop-api.test", "youtube.com"].allSatisfy(net.has) && !net.has("Local Network"), "The network's popover has the project's switches and its sites: \(net.elements.map(\.text))")
        check(!net.has("Add Site…"), "Sites are added, changed and removed in the sheet alone")
        check(net.toggle("youtube.com") && state.networks.of(shop).network.off.isEmpty, "A site's switch counts at once: \(state.networks.of(shop).network)")
        check(net.toggle("Block Internet") && state.networks.of(shop).network.blocked == true, "and so does Block Internet")
        check(await traySoon { net.has("Local Network") && !net.has(NetworkWords.skip) } && net.toggle("Local Network") && state.networks.of(shop).network.lan == true, "With it on there is Local Network, and nothing left to skip")
        check(ProjectSetting.all(state).first { $0.kind == .network }?.text == "Internet blocked", "The tray says it too")
        check(net.elements.first { $0.role == "AXButton" && $0.text == ProjectNetworkPanel.foot }?.press() == true && more == 2, "The last line opens the sheet with the whole list")
        net.end()
        // The sheet is as it was.
        let sheet = TrayWindow(NetworkSheet(state: state, path: shop), CGSize(width: 432, height: 520))
        check(["Add Site…", "Block Internet", "Local Network", "shop-api.test", "Done"].allSatisfy(sheet.has) && !sheet.has(NetworkWords.skip), "which is as it was, with Add Site…, over the same switches: \(sheet.elements.map(\.text))")
        sheet.end()
        await mac.end()

        // A check that ran.
        let chat = OpenChat.still(folder: shop, model: large, phase: .running, title: "Round the total"), word = ProjectCheckWord(command: "npm test", state: .failed, chat: chat.id)
        var went = 0
        let ran = TrayWindow(ProjectCheckPanel(word: word, chat: chat, go: { went += 1 }, more: { more += 1 }), CGSize(width: ProjectCheckPanel.width, height: 160))
        check(ran.says("npm test failed") && ran.says("Round the total") && ran.elements.first { $0.role == "AXButton" && $0.text.hasPrefix(ProjectCheckPanel.show) }?.press() == true && went == 1
              && ran.elements.first { $0.role == "AXButton" && $0.text == ProjectCheckPanel.foot }?.press() == true && more == 3, "Behind a check that ran is the chat it ran in, by its title, and the check's own window: \(ran.elements.map(\.text))")
        ran.end()

        // A list that may be another program's.
        let store = Store(root.appendingPathComponent("tray-doubt")), planted = root.appendingPathComponent("tray-doubt/planted").path
        try fm.createDirectory(atPath: planted, withIntermediateDirectories: true)
        let book = NetworkBook(store, vault: NetworkVaultStandIn())
        await book.ready()
        book.save(planted) { $0.set("youtube.com", on: false) }
        await book.settled()
        let doubting = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        await doubting.networks.ready()
        doubting.projects = [Project(path: planted)]
        doubting.path = planted
        if doubting.networks.of(planted).doubted {
            let asks = TrayWindow(ProjectNetworkPanel(state: doubting, path: planted, more: { more += 1 }), CGSize(width: ProjectNetworkPanel.width, height: 420))
            check(asks.says(NetworkWords.doubt.title) && !asks.toggle("Block Internet") && asks.has(ProjectNetworkPanel.doubted) && ProjectSetting.all(doubting).first { $0.kind == .network }?.warns == true,
                  "Nothing can be switched in it before the person has said whose it is, which the sheet asks: \(asks.elements.map(\.text))")
            asks.end()
        } else { check(false, "The list is in doubt") }
    }

    // MARK: Under it

    private static func trayLine(_ root: URL) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let mac = try await PageMac(root, "tray-line", projects: ["shop"]), state = mac.state
        mac.open("shop")
        let shown = TrayWindow(ProjectDetail(state: state), CGSize(width: 900, height: 760))
        defer { shown.end() }
        _ = await traySoon { shown.named("Network") != nil }
        let whole = state.catalog
        state.catalog = Catalog(state: .offline)
        check(await traySoon { shown.has("oMLX is stopped") && shown.has("Start oMLX") }, "Under the tray stands what is in the way, with what helps")
        if let word = shown.named("oMLX is stopped")?.frame, let tray = shown.named("Network")?.frame { check(word.midY < tray.minY, "and not in it: \(word), \(tray)") }
        var cloud = whole
        cloud.models = [Model(id: "far:cloud", alias: "", loaded: false, loading: false, favorite: false, limit: 32 * 1024, reason: "Requires 48K", blocked: true, estimated: false, remote: "ollama.com")]
        state.saved[mac.path("shop")] = "far:cloud"
        state.catalog = cloud
        check(await traySoon { shown.says("Claude Code needs a context window of 48K") && shown.has("In the cloud: what you write leaves this Mac") }, "That what is written leaves this Mac is said beside it: \(shown.elements.map(\.text).filter { !$0.isEmpty })")
        await mac.end()
    }
}

// MARK: Pictures

extension Tests {
    /// The tray in its states and its popovers: build/Preview-Tray-<name>-<Light or Dark>.png, several states in one.
    static func renderProjectTray(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        // The first is in a repository, the second is a plain folder.
        let shop = state.projects.first { $0.path.hasSuffix("/coffee-store") }!.path, plain = state.projects.first { $0.path.hasSuffix("/design-system") }!.path, before = (state.path, state.chats)
        defer { (state.path, state.chats) = before; state.fences = [:]; state.drafts.places[shop] = nil }
        func settle(_ time: TimeInterval = 0.4) { RunLoop.current.run(until: Date(timeIntervalSinceNow: time)) }
        func go(_ path: String) throws {
            state.saved[path] = large
            try (["# Coffee store", ""] + (1 ... 104).map { "Line \($0)" }).joined(separator: "\n").write(toFile: path + "/AGENTS.md", atomically: true, encoding: .utf8)
            state.path = path
            state.refreshInstructions(path)
            settle(1)
            state.settleDraft()
        }
        try go(plain)
        let ground = ChatColumn.page
        func one(_ name: String, _ width: CGFloat = 750, _ given: [ProjectSetting]? = nil) throws {
            settle(0.2)
            let draft = state.draft!, conversation = draft.conversation!
            let whole = ProjectTray(state: state, width: width, open: .constant(nil), show: { _ in }, given: given) {
                ChatComposer(state: state, chat: draft, conversation: conversation, page: ProjectField(choosing: .constant(false), begin: {}), high: true)
            }
            .frame(width: width).padding(.horizontal, 20).padding(.vertical, 24).background(ground).environment(\.appearsActive, true)
            try render(AnyView(whole), "Tray-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func rows(_ change: (inout [ProjectSetting.Kind: ProjectSetting]) -> Void) -> [ProjectSetting] {
            var all = Dictionary(uniqueKeysWithValues: ProjectSetting.all(state).map { ($0.kind, $0) })
            change(&all)
            return [.fence, .network, .instructions, .check, .options].compactMap { all[$0] }
        }
        func fence(_ choice: Fence.Setting.Choice, _ can: Fence.Availability = .available, terminal: Bool = false, name: String = "Claude Code") -> ProjectSetting { .fence(name: name, availability: can, setting: .init(choice), terminal: terminal) }
        func checked(_ word: ProjectCheckWord.State) -> ProjectSetting { .check(ProjectCheck(command: "npm test"), word: ProjectCheckWord(command: "npm test", state: word, chat: UUID())) }
        let none = rows { $0[.instructions] = .instructions(.init(files: InstructionFiles(folder: shop))) }, blocked = ProjectNetwork(sites: [OwnSite(name: "shop-api.test")])
        let all = rows { $0[.fence] = fence(.keep); $0[.network] = .network(ProjectNetwork(), blocked: true); $0[.check] = .check(ProjectCheck(command: "npm test")); $0[.options] = .options("--add-dir ../shared --verbose", name: "Claude Code") }
        try one("Nothing", 750, none)
        try one("All", 750, all)
        try one("Site-Passed", 750, rows { $0[.network] = .network(blocked, blocked: false); $0[.check] = checked(.passed) })
        try one("Failed", 750, rows { $0[.check] = checked(.failed); $0[.fence] = fence(.keepUnasked) })
        try one("Terminal", 750, rows { $0[.fence] = fence(.keep, terminal: true); $0[.check] = checked(.running) })
        try one("Hermes", 750, rows { $0[.fence] = fence(.off, Fence.availability("hermes"), name: "Hermes Agent"); $0[.network] = .network(blocked, doubted: true, blocked: false)
            var missed = InstructionsEditor.Summary(files: InstructionFiles(folder: shop)); (missed.files.claude, missed.files.claudeText, missed.files.claudeHere, missed.files.anyClaude) = (shop + "/CLAUDE.md", "One\nTwo", true, true)
            $0[.instructions] = .instructions(missed, tool: "codex") })
        try go(shop)
        try one("Git", 750, all)
        state.drafts.places[shop] = .new(name: "fix-total-two-codes", spare: "chat")
        try one("Worktree", 820, all)
        try one("Worktree-750", 750, all)
        state.drafts.places[shop] = nil
        for width in [CGFloat(660), 540, 400] { try one("Narrow-\(Int(width))", width, all) }
        try beside(["Nothing", "All", "Site-Passed", "Failed", "Terminal", "Hermes", "Git", "Worktree-750", "Worktree"].map { "Tray-" + $0 }, "Tray-States", suffix, columns: 2)
        try beside(["Narrow-660", "Narrow-540", "Narrow-400"].map { "Tray-" + $0 }, "Tray-Narrow", suffix, columns: 3)

        // The popovers, which macOS does not draw off screen where they hang.
        func alone(_ name: String, _ view: some View) throws {
            let whole = view.background(ChatLift.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge)).padding(20)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "TrayPanel-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func folder(_ name: String, _ path: String? = nil) throws { try alone(name, ProjectFolderPanel(state: state, path: path ?? shop, more: {}, close: {})) }
        state.fences[shop] = .init(.off)
        try folder("Folder")
        state.fences[shop] = .init(.keep, also: ["/tmp/design-system"])
        try folder("Folder-Kept")
        try folder("Folder-Home", Fence.home)
        state.uses[shop] = "hermes"
        try folder("Folder-Hermes")
        state.fences[shop] = .init(.off)
        try folder("Folder-Hermes-Off")
        state.uses[shop] = nil
        func net(_ name: String, _ change: @escaping (inout ProjectNetwork) -> Void) throws {
            state.networks.save(shop) { $0 = ProjectNetwork(); change(&$0) }
            settle(0.2)
            try alone(name, ProjectNetworkPanel(state: state, path: shop, more: {}))
        }
        let failed = OpenChat.still(folder: shop, model: large, phase: .running, title: "Round the cart total once")
        try alone("Check", ProjectCheckPanel(word: ProjectCheckWord(command: "npm test", state: .failed, chat: failed.id), chat: failed, go: {}, more: {}))
        try net("Network") { $0.set("shop-api.test", on: true); $0.set("youtube.com", on: false) }
        try net("Network-Blocked") { $0.blocked = true; $0.set("shop-api.test", on: true); $0.allow("registry.npmjs.org", SitePass(commands: true, harness: true)) }
        try net("Network-None") { _ in }
        try net("Network-Many") { list in for name in ["a", "b", "c", "d", "e", "f", "g"] { list.set(name + ".example.com", on: name < "d") } }
        state.networks.save(shop) { $0 = ProjectNetwork() }
        try beside(["Folder", "Folder-Kept", "Folder-Hermes", "Folder-Hermes-Off", "Folder-Home"].map { "TrayPanel-" + $0 }, "TrayPanel-Folders", suffix, columns: 2)
        try beside(["Network", "Network-Blocked", "Network-None", "Network-Many", "Check"].map { "TrayPanel-" + $0 }, "TrayPanel-Networks", suffix, columns: 3)
    }
    /// Pictures that were drawn, in one: to be looked at together.
    private static func beside(_ names: [String], _ name: String, _ suffix: String, columns: Int) throws {
        let pictures = names.compactMap { NSImage(contentsOfFile: "build/Preview-\($0)-\(suffix).png") }
        let rows = stride(from: 0, to: pictures.count, by: columns).map { Array(pictures[$0 ..< min($0 + columns, pictures.count)]) }
        let size = CGSize(width: rows.map { $0.map(\.size.width).reduce(0, +) }.max() ?? 1, height: rows.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +))
        guard pictures.count == names.count, let whole = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return check(false, "Every picture of \(name) is there") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: whole)
        NSColor(white: suffix == "Dark" ? 0.12 : 1, alpha: 1).setFill()
        CGRect(origin: .zero, size: size).fill()
        var top = size.height
        for row in rows {
            var x: CGFloat = 0
            top -= row.map(\.size.height).max() ?? 0
            for picture in row { picture.draw(in: CGRect(origin: CGPoint(x: x, y: top), size: picture.size)); x += picture.size.width }
        }
        NSGraphicsContext.restoreGraphicsState()
        try whole.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/Preview-\(name)-\(suffix).png"))
    }
}
