// The main checks, part 10: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    /// Open Folder… under the list comes with the first project: the empty list has a button of its own for it.
    static func sidebarFoot(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("foot"), shop = dir.appendingPathComponent("coffee-store").path
        try fm.createDirectory(atPath: shop, withIntermediateDirectories: true)
        let state = PickerState(store: Store(dir.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray)), size: LauncherLayout.chat, appearance: nil)
        defer { window.contentViewController = nil; window.close() }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        /// The button at the sidebar's bottom left. A list that is not on screen does not name its rows' buttons.
        func foot() -> Bool {
            window.contentView?.layoutSubtreeIfNeeded()
            return elements(window).contains {
                $0.role == "AXButton" && $0.text == Command.openFolder.title && $0.frame.maxX < window.frame.minX + SidebarRoom.sidebar.ideal
                    && $0.frame.maxY < window.frame.minY + 60
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        let bare = state.sidebar.isEmpty && !foot()
        state.search = "coffee"
        let searching = await until(.seconds(5)) { foot() }
        state.search = ""
        let again = await until(.seconds(5)) { !foot() }
        state.projects = [Project(path: shop, time: 1)]
        let first = await until(.seconds(5)) { foot() }
        check(bare && again && searching && first, "Open Folder… is under the list from the first project on, and while a search finds none: \(bare), \(searching), \(again), \(first)")
    }

    /// Every sentence of the app's own that a chat's second line can say, in the sidebar as wide as it is at first: whole
    /// beside a time, or if not, whole without it. Measured in the window's own list, on whichever macOS this runs.
    static func sidebarSecondLines(_ temp: URL) async throws {
        let dir = temp.appendingPathComponent("second-lines"), shop = dir.appendingPathComponent("coffee-store").path
        try fm.createDirectory(atPath: shop, withIntermediateDirectories: true)
        let state = PickerState(store: Store(dir.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        state.projects = [Project(path: shop, time: 1)]
        state.terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        let probe = OpenChat.still(folder: shop, model: large, phase: .running, title: "Probe", attention: true, call: ChatCall(headline: "Claude Code stopped", text: "x", stopped: true))
        state.terminals.add(probe)
        SidebarChatRow.room = 0
        // The size of the list's rows is the Mac's own setting. At Medium, macOS's standard one, whatever this Mac has.
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(Color.gray))
            .environment(\.sidebarRowSize, .medium), size: LauncherLayout.chat, appearance: nil)
        defer { window.contentViewController = nil; window.close(); state.terminals.close(probe) }
        window.contentView?.layoutSubtreeIfNeeded()
        check(await until(.seconds(5)) { SidebarChatRow.room > 0 }, "A chat that needs the person has a second line")
        func rows(_ view: NSView) -> [NSTableView] { ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap(rows) }
        let style = window.contentView.flatMap { rows($0).first?.effectiveRowSizeStyle }, wide = SidebarChatRow.room
        // In the narrowest window the sidebar is 8 points narrower on macOS 26, where it stands in from the window's edge.
        window.setContentSize(LauncherLayout.minimum)
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(400))
        window.contentView?.layoutSubtreeIfNeeded()
        let narrow = SidebarChatRow.room, room: CGFloat
        if #available(macOS 27, *) { room = min(wide, narrow) - 8 } else { room = min(wide, narrow) }
        check(style == .medium && narrow > 130 && wide < SidebarRoom.sidebar.ideal, "At Medium its words and the time share \(wide) points, and \(narrow) in the narrowest window")

        func width(_ words: String) -> CGFloat {
            NSHostingView(rootView: Text(words).fontWeight(.regular).monospacedDigit().font(SidebarText.small(.medium)).fixedSize()).fittingSize.width
        }
        var said: [String] = []
        // Stuck: a few times, and after a night.
        for count in [3, 128] {
            for (kind, command) in [(StuckFinding.Kind.failing, "npm run test:contrast"), (.failing, nil), (.editing, nil), (.repeating, nil), (.writing, nil)] as [(StuckFinding.Kind, String?)] {
                said.append(StuckWords.line(StuckFinding(kind: kind, count: count, name: "Bash", command: command, subject: "s")))
            }
        }
        func row(_ harness: String, _ call: ChatCall) -> String {
            SidebarWords.ask(OpenChat.still(folder: shop, model: large, tool: harness, phase: .running, title: "Chat", attention: true, call: call.said(of: Harness.named(harness).name)))
        }
        for harness in Harness.known {
            // Ended by itself, with each kind of code there is, and an update as well.
            for update in [false, true] {
                for code in [1, 255, 126, 127, OpenChat.unstarted, 128 + SIGKILL, 128 + SIGSEGV, 128 + SIGXCPU, 128 + 31, nil] as [Int32?] {
                    guard let call = ChatStop.call(code: code, harness: harness.name, update: update) else { continue }
                    said.append(row(harness.id, call))
                }
            }
            // It calls for the person and says no more than that, and a sign-in, whose own words are long.
            for kind in ["permission", "question", "auth", ""] { said.append(row(harness.id, ChatActivity.call(kind: kind, message: nil))) }
            said.append(row(harness.id, .failed))
            said.append(row(harness.id, .signIn("Not logged in · Please run /login")))
        }
        // A turn that ended in an error: the memory, the engine by its name, the model's limits.
        let engines = [EngineKind.omlx, .ollama].map(\.name) + EndpointPreset.allCases.map(\.name)
        let errors = [TurnError.memoryAborted, TurnError.memoryExceeded, TurnError.connection, TurnError.timedOut, "The model server answered with an error"]
            + ([502, 400] as [Int]).compactMap { TurnError.describe("API Error: \($0) {}", status: $0) }
        for engine in engines { said += errors.map { row("claude", ChatCall.stopped($0).on(engine)) } }
        said += [ChatTurn.Stop.maxTokens, .refusal, .error("Prompt is too long")].map { row("claude", .stopped(ChatRunState.ending($0).1 ?? "")) }
        // A limit says which one and when it is over.
        let limits = [("You've hit your session limit · resets 3pm (Europe/Ljubljana)", "Session limit until 3pm"),
                      ("You’ve reached your weekly limit · resets Dec 24 at 10am (Europe/Ljubljana)", "Weekly limit until Dec 24, 10am")]
        check(limits.allSatisfy { row("claude", .stopped($0.0)) == $0.1 }, "A limit is said without the words before it and the time zone: \(limits.map { row("claude", .stopped($0.0)) })")
        said.append(limits[0].1)
        // A program that was not started: what kept it.
        said += [("OpenCode", OpenCodeRules.unreadable.title), ("OpenCode", OpenCodeRules.shellUnreadable.title), ("Codex", Fence.problem(.open, harness: "codex", folder: shop).title),
                 ("Codex", Fence.problem(.firstStart(""), harness: "codex", folder: shop).title), ("Goose", "Goose can’t open this conversation"), ("Pi", "Your shell didn’t start the chat"),
                 ("Pi", "Chat view can’t follow it")].map { SidebarWords.refused($0.1, $0.0) }
        // Run Later's tasks.
        said += [1, 2, 128].map { "Later, " + LaterClock.ordinal($0) } + ["Later, next"]

        let all = Set(said).map { (words: $0, width: width($0)) }.sorted { $0.width > $1.width }
        let time = 12 + (["59 min", "23 h", "365 d"].map(width).max() ?? 0)
        let cut = all.filter { $0.width > room }, alone = all.filter { $0.width > room - time }
        print("SECOND LINES room \(wide), \(narrow) in the narrowest window, time \(time): " + all.map { "\($0.words) \(Int($0.width.rounded(.up)))" }.joined(separator: " | "))
        check(all.count > 30 && said.contains("oMLX error (502)") && said.contains("oMLX refused (400)") && cut.isEmpty, "Whatever the app says itself in a second line is whole in a sidebar as wide as it is at first: \(cut.map(\.words))")
        check(!alone.contains { words in ["Same", "Edits", "Later", "Waiting", "Has"].contains { words.words.hasPrefix($0) } },
              "and what a chat that may be stuck or a task for later says is whole beside a time too: \(alone.map(\.words))")

        // The time gives way where the words are whole without it, and stays beside those that are cut either way.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func shown(_ words: String) -> [String] {
            let line = NSWindow(contentRect: NSRect(x: 0, y: 0, width: room, height: 20), styleMask: .borderless, backing: .buffered, defer: false)
            line.isReleasedWhenClosed = false
            line.contentView = NSHostingView(rootView: SidebarAsk(words: words, since: Date(timeIntervalSinceNow: -59 * 60 - 10)).font(SidebarText.small(.medium)).frame(width: room))
            line.contentView?.layoutSubtreeIfNeeded()
            defer { line.close() }
            return elements(line).map(\.text).filter { !$0.isEmpty }
        }
        let command = "Run swift test --filter SidebarCalls --parallel --configuration debug?"
        let seen = [StuckWords.line(StuckFinding(kind: .failing, count: 5, name: "Bash", subject: "s")), limits[0].1, command].map(shown)
        check(seen == [["Same error 5×", "59 min"], [limits[0].1], [command, "59 min"]], "The time gives way first: \(seen)")
    }

    /// What the sidebar says of the chats that need the person: the words of a row, since when, the bell over the list and
    /// where it goes, the harness's name, the signs, and where New Chat begins one.
    static func sidebarCalls(_ temp: URL) async throws {
        // A permission is put as the question it is. A question, a stop and what may be stuck keep their own words.
        let shop = "/Users/you/Sites/coffee-store"
        let asked = [("approve Bash: npm install", "Run npm install?"), ("Run npm install", "Run npm install?"), ("approve shell: ls -la", "Run ls -la?"),
                     ("approve Edit: \(shop)/src/cart.ts", "Edit src/cart.ts?"), ("approve Write: /etc/hosts", "Write /etc/hosts?"),
                     ("approve WebFetch: https://example.com", "Fetch example.com?"),
                     ("approve Bash: cd \(shop) && npm test", "Run npm test?"), ("approve Bash: cd /tmp && ls", "Run cd /tmp && ls?"),
                     ("approve Edit: \(shop)/src/components/checkout/CartLine.tsx", "Edit CartLine.tsx?"),
                     ("approve Write: /etc/nginx/sites-enabled/shop.conf", "Write /etc/nginx/sites-enabled/shop.conf?"), ("approve mcp__notes__add: a: b", "Approve mcp__notes__add: a: b"),
                     ("approve Edit", "Approve Edit"), ("approve Bash: a very long comma…", "Run a very long comma…"), ("Start on the plan", "Start on the plan?")]
        let said = asked.map { SidebarWords.question($0.0, in: shop) }
        check(said == asked.map(\.1), "A permission reads as a question, with a file by its place in the project: \(said)")
        func chat(_ title: String, _ headline: String, _ text: String = "", stopped: Bool = false) -> OpenChat {
            OpenChat.still(folder: shop, model: large, phase: .running, title: title, attention: true, call: ChatCall(headline: headline, text: text, stopped: stopped))
        }
        check(SidebarWords.ask(chat("a", "Claude Code asks for permission", "approve Bash: npm test")) == "Run npm test?"
              && SidebarWords.ask(chat("b", "Claude Code has a question", "Which port")) == "Which port"
              && SidebarWords.ask(chat("c", "Claude Code asks for permission")) == "Asks for permission"
              && SidebarWords.ask(chat("d", "Claude Code stopped", "approve of nothing", stopped: true)) == "Approve of nothing",
              "Only a permission is turned into a question")
        // A command at the start of a line is as it is typed.
        let unanswered = OpenChat.still(folder: shop, model: large, phase: .running, title: "e", attention: true, call: ChatCall(headline: "npm test gave no answer", stopped: true, command: true))
        check(SidebarWords.ask(unanswered) == "npm test gave no answer" && SidebarWords.words(unanswered) == "npm test gave no answer" && SidebarWords.ask(chat("f", "one more try", stopped: true)) == "One more try",
              "A command keeps its small letter: \(SidebarWords.ask(unanswered))")

        try await sidebarSecondLines(temp)
        try await sidebarFoot(temp)

        // For how long: nothing in the first minute.
        check([0, 59, 60, 3_599, 3_600, 86_399, 86_400, 200_000].map { SidebarAge.words($0) } == [nil, nil, "1 min", "59 min", "1 h", "23 h", "1 d", "2 d"],
              "How long a chat has waited is said from the first minute on")

        // Since when. A chat that is looked at and left again still waits for the same thing.
        let terminals = OpenChats()
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        let began = Date(timeIntervalSince1970: 1_000), clock = Shared(began)
        terminals.waits.now = { clock.get() }
        let first = OpenChat.still(folder: shop, model: large, phase: .running, title: "First", activity: .waiting(ChatCall(text: "approve Edit")))
        let quiet = OpenChat.still(folder: shop, model: large, phase: .running, title: "Quiet")
        for chat in [first, quiet] { terminals.add(chat) }
        check(await until { terminals.waits.since == [first.id: began] }, "A chat that waits is noted with the time, one that does not is not")
        let later = began + 60
        clock.set(later)
        func turns() async { for _ in 0 ..< 20 { await Task.yield() } }
        first.attention = true
        first.call = ChatCall(headline: "Claude Code asks for permission", text: "approve Edit")
        await turns()
        first.attention = false
        first.call = nil
        await turns()
        check(terminals.waits.since[first.id] == began, "Marked and seen, it has waited since it asked")
        quiet.attention = true
        quiet.call = ChatCall.done.said(of: "Claude Code")
        await turns()
        check(terminals.waits.since.count == 1, "A turn that finished unseen waits for nobody")
        quiet.call = ChatStop.call(code: 1, harness: "Claude Code")
        check(await until { terminals.waits.since[quiet.id] == later }, "One that stopped is noted as it stops")
        quiet.attention = false
        quiet.call = nil
        check(await until { terminals.waits.since[quiet.id] == nil }, "And gone once it needs nobody")
        terminals.close(first)
        check(await until { terminals.waits.since.isEmpty }, "So is one that is closed")

        // The bell: how many need the person, and a click goes round them, past one that finished unseen.
        let dir = temp.appendingPathComponent("sidebar-calls"), sites = dir.appendingPathComponent("Sites"), store = Store(dir.appendingPathComponent("settings"))
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try store.setChatPlace(.terminal)
        func at(_ name: String) -> String { sites.appendingPathComponent(name).path }
        for (i, name) in ["alpha", "bravo", "charlie"].enumerated() {
            try fm.createDirectory(atPath: at(name), withIntermediateDirectories: true)
            try store.record(at(name), time: 100 - i, limit: 50)
        }
        let worktree = sites.appendingPathComponent("alpha-worktrees/feature")
        try fakeWorktree(worktree, of: sites.appendingPathComponent("alpha"), branch: "feature")
        try store.record(worktree.path, time: 95, limit: 50)
        try store.assign(at("bravo"), harness: "codex")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        var commands: [[String]] = []
        let state = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        state.catalog = result
        state.quit = {}
        state.reload()
        await state.settled()
        state.terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        func open(_ folder: String, _ title: String, _ tool: String = "claude", _ call: ChatCall? = nil) -> OpenChat {
            let chat = OpenChat.still(folder: folder, model: large, tool: tool, phase: .running, title: title, attention: call != nil, call: call)
            state.terminals.add(chat)
            return chat
        }
        let waits = open(at("charlie"), "Waits", "claude", ChatCall(headline: "Claude Code asks for permission", text: "approve Edit"))
        let done = open(at("bravo"), "Done", "codex", ChatCall.done.said(of: "Codex"))
        let stuck = open(at("bravo"), "Stuck", "claude", ChatCall(headline: "Claude Code may be stuck", stuck: true))
        let failed = open(at("alpha"), "Failed", "pi", ChatStop.call(code: 1, harness: "Pi"))
        let calm = open(at("alpha"), "Calm"), branch = open(worktree.path, "In a worktree")
        check(state.calling.map(\.id) == [waits.id, stuck.id, failed.id] && SidebarBell.words(3) == "3 chats need you" && SidebarBell.words(1) == "1 chat needs you",
              "The bell counts what waits, stopped or may be stuck, and not a turn that finished unseen")
        check(await until { state.callers == 3 }, "And says the same number")
        let least = SidebarRoom.sidebar.least, ideal = SidebarRoom.sidebar.ideal
        check(SidebarTools.shown(0, width: least) == .newChat && SidebarTools.shown(3, width: ideal) == .both && SidebarTools.shown(12, width: ideal) == .both
              && SidebarTools.shown(3, width: least) == .bell && SidebarTools.shown(12, width: 235) == .bell && SidebarTools.shown(12, width: nil) == .both,
              "Over a sidebar as wide as it begins there is room for the bell and New Chat, over the narrowest for the bell, and in the window's bar for both")
        state.show(calm)
        var visited: [OpenChat.ID?] = []
        for _ in 0 ..< 4 {
            state.answerBell()
            visited.append(state.terminals.shownID)
        }
        check(visited == [failed.id, stuck.id, waits.id, failed.id] && state.terminals.takeFocusRequest(),
              "Its click goes round them in the sidebar's order and gives each the keyboard")
        check(SidebarMood.needsYou(done) && !SidebarMood.of(done).calls, "Next Chat Needing You has the finished one as well, as before")
        state.show(calm)
        state.search = "Calm"
        state.answerBell()
        check(state.search.isEmpty && state.terminals.shownID == failed.id, "A search that hides them all is cleared")

        // The harness's name: where it isn't the project's own.
        let groups = Dictionary(uniqueKeysWithValues: state.sidebar.map { ($0.project.name, $0) })
        check(!state.namesHarness(calm, in: groups["alpha"]!) && state.namesHarness(failed, in: groups["alpha"]!) && !state.namesHarness(done, in: groups["bravo"]!)
              && state.namesHarness(stuck, in: groups["bravo"]!) && !state.namesHarness(branch, in: groups["alpha"]!),
              "A row names the harness only when its project uses another one, a worktree's by its repository's")
        let stray = SidebarGroup(project: Project(path: at("alpha")), unlisted: true, chats: [calm], shown: [calm], folded: false)
        check(state.namesHarness(calm, in: stray), "And always in a folder that is not listed, which has no page to say it")

        // New Chat: where the person is, and the other projects in its menu.
        state.show(branch)
        check(state.newChatCommand == .newChat && state.newChatPlace?.path == worktree.path && Set(state.newChatPlaces.map(\.name)) == ["alpha", "bravo", "charlie"],
              "From a chat in a worktree a new one begins there; its menu has the projects, and no worktree's folder: \(state.newChatPlaces.map(\.name))")
        let bravo = state.projects.first { $0.path == at("bravo") }!
        state.select(bravo)
        check(state.newChatPlace?.path == at("bravo") && Set(state.newChatPlaces.map(\.name)) == ["alpha", "charlie"], "From a project's page it begins in that project")
        let alpha = state.projects.first { $0.path == at("alpha") }!
        state.select(alpha)
        state.pickModel(large)
        await state.settled()
        state.select(bravo)
        state.newChat(in: alpha)
        await state.settled()
        check(state.path == at("alpha") && state.terminals.shown == nil && state.drafts.focus == at("alpha"), "A project chosen there shows its page, to write on")
        state.launch("new")
        await state.settled()
        check(commands.last?.contains(at("alpha")) == true, "and gets the chat")
        for chat in state.terminals.chats { state.terminals.close(chat) }

        let loose = OpenChat.still(folder: LooseChats.folder, model: large, phase: .running, title: "Plan a tasting night")
        state.terminals.add(loose)
        state.show(loose)
        check(state.newChatPlace == nil && state.newChatCommand == .looseChat && !state.newChatPlaces.contains { LooseChats.is($0.path) },
              "From a chat without a project the next one has none either, and their folder is not among the projects")
        state.terminals.close(loose)
        let bare = PickerState(store: Store(dir.appendingPathComponent("bare")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert)
        check(bare.newChatPlace == nil && bare.newChatCommand == (bare.enabled(.looseChat) ? .looseChat : .openFolder), "Before there is anything, it begins a chat without a project or asks for a folder")

        // A sign only where something goes on, and each state's sign has a shape of its own.
        func dots(_ mood: SidebarMood) -> Set<Int> {
            let size = 40, renderer = ImageRenderer(content: SidebarSign(mood: mood).font(.system(size: 24)).frame(width: 40, height: 40))
            guard let image = renderer.cgImage, let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return Set((0 ..< size * size).filter { data[$0 * 4 + 3] > 127 })
        }
        let loud: [SidebarMood] = [.starting, .held, .done, .stuck, .waiting, .stopped], shapes = loud.map(dots)
        check([SidebarMood.running, .ended, .dormant].allSatisfy { dots($0).isEmpty } && !shapes.contains { $0.isEmpty }, "A chat with nothing going on has no sign, and every other one has: \([SidebarMood.running, .ended, .dormant].map { dots($0).count }), \(shapes.map(\.count))")
        check(shapes.indices.allSatisfy { a in shapes.indices.allSatisfy { b in a == b || shapes[a].symmetricDifference(shapes[b]).count > 25 } },
              "Without their colours the signs still differ")
        // 3:1 on a light sidebar and on a dark one, and 4.5:1 for the words, on the row that is chosen too.
        func contrast(_ colour: Color, _ white: CGFloat, dark: Bool) -> Double {
            var found = 0.0
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                let c = NSColor(colour).usingColorSpace(.sRGB)!
                func line(_ v: CGFloat) -> Double { v <= 0.03928 ? Double(v) / 12.92 : pow((Double(v) + 0.055) / 1.055, 2.4) }
                let a = 0.2126 * line(c.redComponent) + 0.7152 * line(c.greenComponent) + 0.0722 * line(c.blueComponent), b = line(white)
                found = (max(a, b) + 0.05) / (min(a, b) + 0.05)
            }
            return found
        }
        let signs = [SidebarTone.green, SidebarTone.orange, SidebarTone.red, SidebarTone.blue, SidebarTone.grey]
        check(signs.allSatisfy { contrast($0, 0.94, dark: false) >= 3 && contrast($0, 0.145, dark: true) >= 3 }, "Every sign has 3:1 on the sidebar")
        check([SidebarMood.waiting, .stopped].allSatisfy { mood in
            let plain = SidebarTone.text(mood), chosen = SidebarTone.text(mood, chosen: true)
            return contrast(plain, 0.94, dark: false) >= 4.5 && contrast(plain, 0.145, dark: true) >= 4.5
                && contrast(chosen, 0.856, dark: false) >= 4.5 && contrast(chosen, 0.256, dark: true) >= 4.5
        }, "And the words 4.5:1, on the row that is chosen too")
    }
}
