import AppKit
import SwiftUI

// What the person sees of the chats' connections: the toolbar's Network button and its popover, the Network tab beside
// the browser, the Network History window and the chips that say why. `SHELLSTAR_TEST_ONLY=network` runs these with the
// other network checks; `SHELLSTAR_RENDER_ONLY=network ./build/BrowserTests --render` draws their pictures alone.
extension Tests {
    static func networkViews(_ temp: URL) async throws {
        networkViewWords()
        networkViewFilters()
        try await networkViewHistorySums()
        try await networkViewWindow(temp)
        try await networkViewHistoryWindow(temp)
    }

    /// A chat's connections as the checks and the pictures have them: the local model, a program that went around the
    /// proxy, the harness's update and telemetry, a command's install and a web tool, the oldest first.
    static func networkViewSample(_ chat: UUID, start: Date = Date(timeIntervalSinceNow: -150)) -> [NetFlow] {
        func flow(_ id: Int64, _ at: TimeInterval, _ host: String?, _ address: String, _ cause: NetCause, sent: Int64, received: Int64,
                  outcome: NetOutcome = .closed, seen: NetSource = .proxy, chain: [String] = ["claude"], detail: String? = nil) -> NetFlow {
            NetFlow(id: id, chat: chat, started: start.addingTimeInterval(at), ended: outcome == .open ? nil : start.addingTimeInterval(at + 1.4),
                    host: host, address: address, port: Int(address.split(separator: ":").last ?? "") ?? 443, seenBy: seen, chain: chain,
                    cause: cause, sent: sent, received: received, outcome: outcome, detail: detail)
        }
        return [
            flow(1, 0, "127.0.0.1", "127.0.0.1:8000", .model, sent: 1_200_000, received: 640_000, outcome: .open),
            flow(2, 8, nil, "20.250.119.72:443", .harness(nil), sent: 1_900, received: 9_800, seen: .socket, chain: ["claude", "node"]),
            flow(3, 10, "downloads.claude.ai", "160.79.104.10:443", .harness("update"), sent: 4_000, received: 10_300_000),
            flow(4, 89, "registry.npmjs.org", "104.16.24.34:443", .command("npm install"), sent: 9_000, received: 1_200_000,
                 chain: ["claude", "zsh", "npm", "node"], detail: "npm install zod"),
            flow(5, 116, "example.com", "93.184.215.14:443", .tool("WebFetch"), sent: 1_000, received: 6_000, detail: "https://example.com/"),
            flow(6, 120, "api.anthropic.com", "160.79.104.10:443", .harness("telemetry"), sent: 316_000, received: 16_000, outcome: .open),
        ]
    }

    /// The same chat with Block Internet on: the harness tried twice for its telemetry and once for its update.
    static func networkViewBlockedSample(_ chat: UUID, start: Date = Date(timeIntervalSinceNow: -90)) -> [NetFlow] {
        func tried(_ id: Int64, _ at: TimeInterval, _ host: String, _ cause: NetCause) -> NetFlow {
            NetFlow(id: id, chat: chat, started: start.addingTimeInterval(at), ended: start.addingTimeInterval(at), host: host,
                    address: host + ":443", port: 443, seenBy: .proxy, chain: ["claude"], cause: cause, outcome: .blocked)
        }
        return [
            NetFlow(id: 1, chat: chat, started: start, host: "127.0.0.1", address: "127.0.0.1:8000", port: 8000, seenBy: .socket,
                    chain: ["claude"], cause: .model, sent: 1_200_000, received: 640_000, outcome: .open),
            tried(2, 3, "api.anthropic.com", .harness("telemetry")),
            tried(3, 4, "downloads.claude.ai", .harness("update")),
            tried(4, 60, "api.anthropic.com", .harness("telemetry")),
        ]
    }

    // MARK: Words

    private static func networkViewWords() {
        let sizes: [(Int64, String)] = [(0, "0 B"), (999, "999 B"), (1_000, "1 KB"), (1_900, "1.9 KB"), (9_800, "9.8 KB"), (16_000, "16 KB"),
                                        (316_000, "316 KB"), (999_400, "999 KB"), (999_600, "1 MB"), (1_200_000, "1.2 MB"),
                                        (10_300_000, "10.3 MB"), (30_000_000, "30 MB"), (610_000_000, "610 MB"), (1_500_000_000, "1.5 GB"), (-5, "0 B")]
        for (bytes, words) in sizes { check(NetBytes.text(bytes) == words, "\(bytes) bytes are said as \(words)") }
        check(NetBytes.both(sent: 412_000, received: 11_600_000) == "↑ 412 KB ↓ 11.6 MB"
              && NetBytes.spoken(sent: 412_000, received: 11_600_000) == "sent 412 KB, received 11.6 MB",
              "Both ways, with arrows, and in words for VoiceOver")

        let online = NetworkStatus(summary: NetSummary(hosts: 5, sent: 412_000, received: 11_600_000), blocked: false, watched: true)
        check(online.mode == .online && online.words == "Online · 5 hosts" && online.count == 5 && online.symbol == "arrow.up.arrow.down.circle"
              && online.tint == .green && online.help == "Online · 5 hosts. ↑ 412 KB ↓ 11.6 MB so far.",
              "Online: green, with the hosts on the button, and the totals in the tooltip")
        check(NetworkStatus(summary: NetSummary(hosts: 1), blocked: false, watched: true).words == "Online · 1 host", "One host is one host")
        let offline = NetworkStatus(summary: NetSummary(blocked: 3, modelSent: 10), blocked: true, watched: true)
        check(offline.mode == .offline && offline.words == "Offline · 3 blocked" && offline.count == 3 && offline.symbol == online.symbol
              && offline.tint == .orange && offline.help.hasSuffix("3 attempts to go online were stopped."),
              "Blocked: orange, the same arrows, with the attempts the proxy stopped on the button")
        let quiet = NetworkStatus(summary: NetSummary(), blocked: true, watched: true)
        check(quiet.words == "Offline" && quiet.count == nil && !quiet.help.contains("attempt"),
              "Blocked with nothing stopped yet says Offline, and never “0 blocked”")
        let local = NetworkStatus(summary: NetSummary(modelSent: 1_200, modelReceived: 640), blocked: false, watched: true)
        check(local.mode == .local && local.words == "Local only" && local.count == nil && local.tint == nil
              && local.help == "Nothing in this chat has gone online so far: only the local model was reached.",
              "Nothing off the Mac: Local only, plain and without a number")
        check(NetworkStatus(summary: NetSummary(), blocked: false, watched: true).help == "Nothing in this chat has gone online so far.",
              "Nothing at all yet")
        let unwatched = NetworkStatus(summary: NetSummary(hosts: 2), blocked: false, watched: false)
        let failed = NetworkStatus(summary: NetSummary(), blocked: false, watched: true, problem: "The chat's proxy could not start")
        check(unwatched.mode == .unwatched && unwatched.words == "Not watched" && unwatched.count == nil && unwatched.tint == nil
              && unwatched.help.hasSuffix("Settings turns watching on.")
              && failed.words == "Not watched" && failed.help == "Shellstar does not see this chat's connections: The chat's proxy could not start.",
              "Not watched, when watching is off or could not start: honest rather than an empty list")
        check(NetworkStatus(summary: NetSummary(), blocked: true, watched: false).words == "Offline",
              "Blocked is said even when the connections are not watched: the block holds without them")
        check(["network", "network.slash"].allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil },
              "Both symbols are there")
        let colours = [NetCause.Kind.model, .harness, .tool, .command, .mcp].map(NetCauseChip.colour)
        check(Set(colours).count == 5 && NetCauseChip.colour(.model) == .green && NetCauseChip.colour(.harness) == .orange
              && NetCauseChip.colour(.command) == .yellow && NetCauseChip.colour(.mcp) == .teal,
              "Each cause has a colour of its own: Model green, Harness orange, Tool violet, Command yellow, MCP teal")
        check(NetFlowRow.ending(.open).0 == "open" && NetFlowRow.ending(.closed).0 == "done" && NetFlowRow.ending(.blocked).0 == "blocked"
              && NetFlowRow.ending(.failed("x")).0 == "failed" && NetFlowRow.endHelp(.failed("Connection reset")) == "Failed: Connection reset",
              "How a connection ended, in a word, and why in its tooltip")
        check(NetFlowDetails.duration(0.0004) == "1 ms" && NetFlowDetails.duration(1.4) == "1.4 s" && NetFlowDetails.duration(75) == "1 min 15 s",
              "How long a connection took")
    }

    private static func networkViewFilters() {
        let hub = NetworkHub(), chat = UUID()
        for flow in networkViewSample(chat) { hub.record(flow) }
        func listed(_ filter: NetFilter) -> [Int64] { hub.latest(chat).filter(filter.admits).map(\.id) }
        check(NetFilter.standard == .online && NetFilter.allCases.map(\.title) == ["All", "Online", "Harness", "Tools", "Commands", "Model"],
              "The filters are All, Online, Harness, Tools, Commands and Model, and Online is first chosen")
        check(listed(.all) == [6, 5, 4, 3, 2, 1] && listed(.online) == [6, 5, 4, 3, 2] && listed(.harness) == [6, 3, 2]
              && listed(.tools) == [5] && listed(.commands) == [4] && listed(.model) == [1],
              "Each filter lists its connections, the newest first: Online leaves out the local model")
        let mcp = NetFlow(id: 1, chat: chat, started: .now, host: "api.github.com", address: "api.github.com:443", port: 443, seenBy: .proxy, cause: .mcp("github"))
        let dev = NetFlow(id: 2, chat: chat, started: .now, host: "localhost", address: "localhost:5173", port: 5173, seenBy: .socket, cause: .command("npm run dev"))
        check(NetFilter.tools.admits(mcp) && NetFilter.online.admits(mcp) && !NetFilter.online.admits(dev) && NetFilter.commands.admits(dev),
              "An MCP server is among the tools, and a dev server on this Mac is not online")
        check(NetworkTab.layout(320 - 16) == .lines && NetworkTab.layout(503 - 16) == .lines && NetworkTab.layout(560) == .timeless
              && NetworkTab.layout(700) == .columns,
              "In a pane narrower than about 580 points a row has two lines; wider, columns, and from about 660 the time in a column of its own")
    }

    // MARK: History

    /// A history in memory that answers as the one on disk does, and notes what it was asked.
    struct NetworkViewStandIn: NetworkHistoryReading {
        let lines: [NetworkHistoryEntry]
        let asked = Shared<[NetworkHistoryQuery]>([])
        func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] {
            asked.update { $0.append(query) }
            return lines.filter { line in
                line.day >= query.since && (query.harness == nil || line.harness == query.harness)
                    && (query.project == nil || line.project == query.project) && (query.chat == nil || line.chat == query.chat)
            }
        }
        func choices() async throws -> NetworkHistoryChoices {
            NetworkHistoryChoices(harnesses: Array(Set(lines.map(\.harness))).sorted(), projects: Array(Set(lines.map(\.project))).sorted())
        }
    }

    /// A week of Codex and a day of Claude Code, in two projects. Fixed chats, so that the pictures say the same each time.
    static func networkViewHistorySample(now: Date = Date()) -> (lines: [NetworkHistoryEntry], first: UUID, second: UUID) {
        let today = Calendar.current.startOfDay(for: now)
        func day(_ back: Int) -> Date { Calendar.current.date(byAdding: .day, value: -back, to: today)! }
        let first = UUID(uuidString: "6F1C1E2A-0000-4000-8000-000000000001")!, second = UUID(uuidString: "6F1C1E2A-0000-4000-8000-000000000002")!
        let third = UUID(uuidString: "6F1C1E2A-0000-4000-8000-000000000003")!
        let shop = home + "/Sites/coffee-store", site = home + "/Sites/studio-site"
        func line(_ back: Int, _ chat: UUID?, _ project: String, _ host: String, _ cause: NetCause,
                  _ sent: Int64, _ received: Int64, flows: Int = 1, harness: String = "codex") -> NetworkHistoryEntry {
            NetworkHistoryEntry(day: day(back), chat: chat, harness: harness, project: project, host: host, cause: cause, flows: flows, sent: sent, received: received)
        }
        let lines = [
            line(0, first, shop, "github.com", .harness("plugin marketplace"), 12_000, 28_000_000, flows: 4),
            line(0, first, shop, "ab.chatgpt.com", .harness("telemetry"), 160_000, 4_000, flows: 9),
            line(0, first, shop, "registry.npmjs.org", .command("npm install"), 9_000, 21_000_000, flows: 3),
            line(0, first, shop, "api.openai.com", .tool("web_search"), 40_000, 360_000),
            line(0, first, shop, "127.0.0.1:8000", .model, 300_000_000, 310_000_000),
            line(0, first, shop, "localhost:5173", .command("npm run dev"), 2_000, 90_000),
            line(2, second, shop, "github.com", .harness("plugin marketplace"), 1_000, 2_000_000),
            line(2, second, shop, "ab.chatgpt.com", .harness("telemetry"), 20_000, 1_000),
            line(2, second, shop, "codeload.github.com", .command("git clone"), 2_000, 2_000_000),
            line(5, nil, site, "registry.npmjs.org", .command("curl -sL"), 1_000, 400_000),
            line(5, nil, site, "chatgpt.com", .harness("update"), 3_000, 800_000),
            line(1, third, shop, "api.anthropic.com", .harness("telemetry"), 316_000, 16_000, harness: "claude"),
            line(40, nil, site, "registry.npmjs.org", .command("npm install"), 1_000, 50_000_000),
        ]
        return (lines, first, second)
    }

    private static func networkViewHistorySums() async throws {
        let sample = networkViewHistorySample()
        let codex = sample.lines.filter { $0.harness == "codex" && $0.day >= NetworkPeriod.week.since(Date()) }
        let sums = NetworkHistorySums(codex)
        check(sums.chats == 3 && sums.hosts == 6 && sums.sent == 248_000 && sums.received == 54_565_000,
              "The line of totals: the chats, the hosts off the Mac and what went online each way; a dev server on this Mac is not online")
        check(sums.bars.map(\.kind) == [.harness, .tool, .command] && sums.bars.map(\.bytes) == [31_001_000, 400_000, 23_412_000]
              && sums.bars[0].words == ["plugin marketplace", "update", "telemetry"] && sums.bars[2].words == ["npm", "git", "curl"]
              && sums.bars[1].words == ["web_search"],
              "A bar for each cause, with its busiest words: the harness's errands, the tools and the commands' programs")
        check(sums.modelSent == 300_000_000 && sums.modelReceived == 310_000_000, "The local model apart: it never left the Mac")
        check(sums.top.map(\.name) == ["github.com", "registry.npmjs.org", "codeload.github.com", "chatgpt.com", "api.openai.com", "ab.chatgpt.com"],
              "The hosts off the Mac, the busiest first")
        check(sums.top.first.map { $0.runs == 2 && $0.cause == .harness("plugin marketplace") && $0.received == 30_000_000 } == true
              && sums.top.first { $0.name == "registry.npmjs.org" }?.runs == 2,
              "Each host with why, in how many chats, and how much each way; a day kept as sums counts as one run")
        let none = NetworkHistorySums([])
        check(none.chats == 0 && none.bars.map(\.kind) == [.harness, .tool, .command] && none.bars.allSatisfy { $0.bytes == 0 } && none.top.isEmpty,
              "Nothing found: the three bars are there, empty")
        let mcp = NetworkHistorySums([NetworkHistoryEntry(day: .now, chat: UUID(), harness: "claude", project: "/p", host: "api.github.com", cause: .mcp("github"))])
        check(mcp.bars.map(\.kind) == [.harness, .tool, .command, .mcp], "MCP gets a bar once it has anything")

        // The model asks the history for what the choices name, and sums what it answers.
        let store = NetworkViewStandIn(lines: sample.lines)
        let model = NetworkHistoryModel(store: store)
        let now = Date()
        model.now = { now }
        model.reload()
        await model.settled()
        check(store.asked.get().last == NetworkHistoryQuery(since: NetworkPeriod.week.since(now)) && model.choices.harnesses == ["claude", "codex"]
              && model.sums.chats == 4 && !model.empty,
              "At first the window asks for the last 7 days of every harness and project, and lists the harnesses for the picker")
        model.harness = "codex"
        await model.settled()
        check(store.asked.get().last?.harness == "codex" && model.sums == NetworkHistorySums(codex)
              && model.line == "Codex · last 7 days · 3 chats · 6 hosts · ↑ 248 KB ↓ 54.6 MB online",
              "Choosing a harness asks for its lines alone, and the line of totals says what they come to")
        model.period = .today
        await model.settled()
        check(store.asked.get().last?.since == Calendar.current.startOfDay(for: now) && model.sums.chats == 1,
              "Today starts at midnight")
        model.period = .year
        await model.settled()
        check(model.sums.received > 100_000_000 && NetworkPeriod.year.since(now) < NetworkPeriod.month.since(now)
              && NetworkPeriod.month.since(now) < NetworkPeriod.week.since(now), "12 months reaches back further than 30 days, and 30 further than 7")
        model.project = home + "/Sites/studio-site"
        await model.settled()
        check(store.asked.get().last?.project == home + "/Sites/studio-site" && model.line.hasPrefix("Codex · studio-site · last 12 months · 2 chats"),
              "Choosing a project narrows it to that project's chats")
        model.period = .week
        let chat = NetworkHistoryChat(id: sample.second, name: "coffee-store", harness: "codex", folder: home + "/Sites/coffee-store")
        model.show(chat)
        await model.settled()
        check(model.chat == chat && model.harness == "codex" && model.project == chat.folder && store.asked.get().last?.chat == chat.id
              && model.sums.hosts == 3 && model.line == "coffee-store, Codex · last 7 days · 3 hosts · ↑ 23 KB ↓ 4 MB online",
              "Opened for one chat, the window shows that chat alone, with its harness and project chosen")
        model.harness = "claude"
        await model.settled()
        check(model.chat == nil && store.asked.get().last?.chat == nil, "Another harness is no longer that chat")
        model.show(nil)
        await model.settled()
        check(model.chat == nil && model.harness == "claude", "From the Window menu, the window keeps the choices made before")
        check(NetworkHistoryView.listed(["a", "b"], "c") == ["a", "b", "c"] && NetworkHistoryView.listed(["a"], "a") == ["a"],
              "A choice the history no longer has stays in its picker")

        struct Broken: NetworkHistoryReading {
            struct Fault: LocalizedError { var errorDescription: String? { "The file is locked." } }
            func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] { throw Fault() }
            func choices() async throws -> NetworkHistoryChoices { NetworkHistoryChoices() }
        }
        let broken = NetworkHistoryModel(store: Broken())
        broken.reload()
        await broken.settled()
        check(broken.problem == "The network history could not be read. The file is locked.", "A history that cannot be read says so")
    }

    // MARK: In the window

    private static func networkViewWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("network-views")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let state = PickerState(store: Store(root.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let folder = home + "/Sites/network-check-\(UUID().uuidString.prefix(8))"
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running)
        terminals.add(chat)
        state.show(chat)
        let hub = NetworkHub(), browsers = BrowserHub(persistent: false)
        for flow in networkViewSample(chat.id) { hub.record(flow) }
        var asked: [(Bool, Bool)] = []
        hub.restart = { _, blocked, quiet in asked.append((blocked, quiet)) }

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
                                            .environment(\.networkHub, hub).environment(\.browserHub, browsers),
                                         size: LauncherLayout.chat)
        defer { window.contentViewController = nil; window.close() }
        func settled() async throws {
            for _ in 0 ..< 2 {
                try await settle(window)
                window.contentView?.superview?.layoutSubtreeIfNeeded()
            }
        }
        try await settled()
        var found = elements(window)
        let labels = { window.toolbar?.items.map(\.label) ?? [] }
        /// The one button for the pane beside the chat.
        func button() -> Element? { found.first { $0.text == SidePane.title && ["AXButton", "AXCheckBox"].contains($0.role) } }
        check(labels().contains(SidePane.title) && button()?.value == "Closed" && button()?.help == "Show the browser (⌥⌘B). Online · 5 hosts. ↑ 332 KB ↓ 11.5 MB so far.",
              "While a chat is shown the bar has the side pane's button, which says how the chat is doing with the network in its tooltip")
        func inView() -> Bool { barInView(window) && surfaceItem(window) != nil }
        check(inView(), "Chat | Terminal and the side pane's button are in view")
        // At once, as a zoom or a tiled window does: an item can go into the toolbar's menu with the buttons, and comes back.
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(inView(), "In the narrowest window too")
        window.setContentSize(LauncherLayout.chat)
        hub.blocked.insert(chat.id)
        try await settled()
        found = elements(window)
        check(button()?.help.contains("Block Internet is on") == true && found.contains { $0.text == "Internet Blocked" }, "Blocked, the bar and the button say so")
        hub.blocked.remove(chat.id)
        hub.unwatched.insert(chat.id)
        try await settled()
        found = elements(window)
        check(button()?.help.contains("Shellstar does not see this chat's connections") == true,
              "A chat that runs without a proxy of its own says it is not watched, whatever the setting")
        hub.unwatched.remove(chat.id)

        // The pane has its two pages in words over them.
        func tab(_ name: String) -> Element? { found.first { $0.text == name && $0.role == "AXRadioButton" } }
        check(button()?.press() == true && hub.tabs.isEmpty && browsers.shown == [chat.id], "The button opens the pane at the browser")
        try await settled()
        found = elements(window)
        check(button()?.value == "Browser" && button()?.help.hasPrefix("Hide the side pane.") == true && tab("Browser") != nil && tab("Network") != nil,
              "The pane's first row has Browser and Network, and the button says which of them is open")
        check(tab("Network")?.press() == true && hub.tabs == [chat.id] && browsers.shown == [chat.id],
              "Network shows the chat's connections beside the terminal, the browser behind them")
        try await settled()
        found = elements(window)
        check(button()?.value == "Network", "The button says so then")
        check(found.contains { $0.text == "Connections" } && found.contains { $0.text.hasPrefix("api.anthropic.com, claude, Harness · telemetry") }
              && !found.contains { $0.text.hasPrefix("127.0.0.1") },
              "The tab lists what went online, newest first")
        check(found.contains { $0.text.hasPrefix("20.250.119.72:443, direct") }, "A connection that went around the proxy is marked direct")
        check(found.contains { $0.text == "Online · 5 hosts" && $0.role == "AXStaticText" }, "The tab's header says how the chat is doing")

        // Its header: Block Internet and Quiet ask the window to restart the chat.
        var block = found.first { $0.text == "Block Internet" && $0.role == "AXCheckBox" }
        let quiet = found.first { $0.text == "Quiet" && $0.role == "AXCheckBox" }
        check(block?.value == "0" && quiet?.value == "0" && block?.help == NetworkHeader.blockWords(chat.tool) && quiet?.help == NetworkHeader.quietWords(chat.tool),
              "Block Internet and Quiet are in the tab's header, off at first, each with a tooltip that says what it does")
        check(NetworkHeader.quietWords("codex").hasSuffix("Codex still checks GitHub.")
              && NetworkHeader.blockWords("hermes").contains("gateway outside this chat")
              && NetworkHeader.quietWords("pi") == NetworkHeader.quietLine,
              "Each tooltip says what it leaves on for the chat's harness, and nothing more where it leaves nothing")
        check(NetworkHeader.line(blocked: false, quiet: false, harness: "claude", name: "Claude Code") == nil
              && NetworkHeader.line(blocked: true, quiet: false, harness: "codex", name: "Codex")?
                .hasPrefix("Only this Mac and the local model can be reached. Codex's own command sandbox") == true
              && NetworkHeader.line(blocked: false, quiet: true, harness: "claude", name: "Claude Code")
                == "Claude Code is asked not to send telemetry or look for updates. Claude Code's WebFetch still asks api.anthropic.com about each site.",
              "Under the buttons, what being on means for the harness, and no line while both are off")
        check(block?.press() == true, "Block Internet can be switched")
        try await settled()
        check(asked.count == 1 && asked.last.map { $0 == (true, false) } == true, "Switching Block Internet asks for the chat with it on")
        check(quiet?.press() == true, "Quiet can be switched")
        try await settled()
        check(asked.count == 2 && asked.last.map { $0 == (false, true) } == true, "Switching Quiet asks for the chat with Quiet on, and Block Internet as it is")
        hub.restart = nil
        hub.change(chat.id, blocked: true, quiet: false)
        try await settled()
        found = elements(window)
        block = found.first { $0.text == "Block Internet" && $0.role == "AXCheckBox" }
        check(block?.value == "1" && found.contains { $0.text == "Offline" && $0.role == "AXStaticText" }
              && found.contains { $0.text.hasPrefix("Only this Mac and the local model can be reached.") },
              "Once the chat runs with it, Block Internet is on, the status says Offline, and a line says what that means")
        hub.change(chat.id, blocked: false, quiet: false)
        try await settled()
        found = elements(window)
        check(button()?.press() == true && hub.tabs.isEmpty && browsers.shown.isEmpty, "Pressed again, the button hides the pane")
        check(button()?.press() == true && hub.tabs == [chat.id], "And opens it at the connections, where it was")
        check(SidePane(chat: chat.id, network: hub, browsers: browsers).page == .network, "They are what the pane shows")
        NetworkTab.show(chat.id, false, network: hub, browsers: browsers)

        // View › Show Browser and Show Network share the pane: each brings its own to the front, and hides the pane when its own shows.
        state.browsers.shown.insert(chat.id)
        state.network.tabs.insert(chat.id)
        check(!state.browserShown && state.networkShown && state.browserTitle == "Show Browser" && state.networkTitle == "Hide Network",
              "Behind the connections, the browser is not shown: the menu says Show Browser and Hide Network")
        state.toggleBrowser()
        check(state.network.tabs.isEmpty && state.browsers.shown == [chat.id] && state.browserShown, "Show Browser brings the browser to the front, in the connections' place")
        state.toggleNetwork()
        check(state.network.tabs == [chat.id] && state.browsers.shown == [chat.id] && !state.browserShown, "Show Network brings the connections back, the browser behind them")
        state.toggleNetwork()
        check(state.network.tabs.isEmpty && state.browsers.shown.isEmpty, "Hide Network hides the pane")
        state.toggleBrowser()
        check(state.browserShown && !state.networkShown, "Show Browser shows the browser")
        state.toggleBrowser()
        check(state.browsers.shown.isEmpty && state.networkEnabled, "And Hide Browser hides it")

        // With the browser off in Settings, the pane holds the Network tab alone, also at the narrowest.
        browsers.policy.enabled = false
        NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
        try await settled()
        found = elements(window)
        check(NetworkTab.open(chat.id, network: hub, browsers: browsers) && browsers.shown.isEmpty && found.contains { $0.text == "Connections" }
              && !found.contains { $0.text == "Browser" && !["AXButton", "AXRadioButton", "AXCheckBox"].contains($0.role) },
              "With the browser off, the pane shows the Network tab alone")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        found = elements(window)
        let rows = found.filter { $0.text.hasPrefix("api.anthropic.com, ") || $0.text.hasPrefix("registry.npmjs.org, ") }
        check(rows.count == 2 && rows.allSatisfy { $0.frame.width > 200 }, "In the narrowest window the rows are there, two lines each")
        let pane = found.first { $0.text == "Connections" }?.frame ?? .zero
        check(["Block Internet", "Quiet"].allSatisfy { name in found.contains { $0.text == name && $0.role == "AXCheckBox" && pane.minX <= $0.frame.minX && $0.frame.maxX <= pane.maxX + 1 } },
              "And Block Internet and Quiet fit the pane, under the name")
        let row = found.first { $0.text.hasPrefix("registry.npmjs.org, ") }
        check(row?.press() == true, "A row opens")
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "npm install zod" } && found.contains { $0.text == "Programs: claude, then zsh, then npm, then node" },
              "An open row shows the command and the programs that led to it")
        check(button()?.press() == true, "The Network button can be pressed")
        try await settled()
        check(hub.tabs.isEmpty && !NetworkTab.open(chat.id, network: hub, browsers: browsers), "And it closes the pane")
        browsers.policy.enabled = true
        window.setContentSize(LauncherLayout.chat)

        // A browser's question about a site brings the browser to the front: only it can show the question.
        NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
        try await settled()
        let tab = browsers.tab(for: chat)
        let asking = Task { _ = await tab.admit?(URL(string: "https://beans.example/")!) }
        for _ in 0 ..< 100 where browsers.approvals[chat.id] == nil { try await Task.sleep(for: .milliseconds(10)) }
        try await settled()
        check(browsers.approvals[chat.id] != nil && hub.tabs.isEmpty && browsers.shown.contains(chat.id),
              "A question about a site brings the browser to the front")
        browsers.decide(chat.id, .deny)
        _ = await asking.value
        browsers.close(chat.id)

        // Beside an open pane the chat keeps the room it needs: the sidebar cannot be dragged into it, gives way in a window too
        // narrow for the three, and comes back. Before, the composer and the status bar slid under the sidebar.
        func split(_ view: NSView? = nil) -> NSSplitView? {
            guard let view = view ?? window.contentView?.superview else { return nil }
            if let split = view as? NSSplitView { return split }
            for child in view.subviews { if let split = split(child) { return split } }
            return nil
        }
        func sidebar() -> CGFloat { state.columns == .detailOnly ? 0 : split()?.arrangedSubviews.first?.frame.width ?? 0 }
        /// The chat's status bar wholly right of the sidebar and as wide as the chat's side gets, and the pane, from `edge`,
        /// beside it and in the window.
        func roomy(_ edge: String? = nil) -> Bool {
            found = elements(window)
            let width = window.contentRect(forFrameRect: window.frame).width
            guard let bar = found.first(where: { $0.text == "Chat status" })?.frame else { return false }
            // The pane, by one of its controls, or else by the room after the bar.
            let pane = edge.map { edge in found.first { $0.text == edge }?.frame } ?? CGRect(x: bar.maxX + 1, y: 0, width: BrowserSplit.pane, height: 1)
            guard let pane else { return false }
            return bar.minX >= sidebar() - 0.5 && bar.width >= BrowserSplit.terminal - 1 && pane.minX >= bar.maxX && pane.maxX <= width + 0.5
        }
        NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
        hub.tabs.insert(chat.id)
        // The time a window has to grow for a pane just opened, before the sidebar gives way.
        try await Task.sleep(for: SidebarRoom.Probe.grace + .milliseconds(200))
        window.setContentSize(CGSize(width: 900, height: LauncherLayout.chat.height))
        try await settled()
        split()?.setPosition(SidebarRoom.sidebar.most, ofDividerAt: 0)
        try await settled()
        check(state.columns != .detailOnly && sidebar() > 0 && sidebar() <= 900 - BrowserSplit.least + 0.5 && roomy("Block Internet"),
              "With the Network tab open, the sidebar stops where the chat and the pane would get less than they need: \(sidebar()) points")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(state.columns == .detailOnly && roomy("Block Internet"),
              "In a window too narrow for the sidebar beside them, the sidebar gives way, and the chat and the pane keep their room")
        // Shown by the person, the sidebar has the window grow for it, as AppKit grows a window for its sidebar; a window that
        // cannot grow has it give way again, after a moment.
        state.columns = .all
        try await settled()
        try await Task.sleep(for: SidebarRoom.Probe.grace + .milliseconds(200))
        try await settled()
        let grown = window.contentRect(forFrameRect: window.frame).width
        check(roomy("Block Internet") && (state.columns == .detailOnly || grown >= sidebar() + BrowserSplit.least - 0.5),
              "Shown again, the sidebar has the window grow for it, to \(grown) points, or gives way again")
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        check(state.columns == .all && roomy("Block Internet"), "Wide enough again, the sidebar comes back by itself")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(state.columns == .detailOnly, "Narrow again, it gives way")
        NetworkTab.show(chat.id, false, network: hub, browsers: browsers)
        try await settled()
        let closed = window.contentRect(forFrameRect: window.frame).width
        check(state.columns == .detailOnly && closed == LauncherLayout.minimum.width,
              "Closing the pane leaves the window as it is, \(closed) points, and the sidebar hidden until the window is wide enough for it")
        // The browser's pane, opened beside the sidebar and then made narrowest: the sidebar gives way for it too.
        state.columns = .all
        try await settled()
        browsers.shown.insert(chat.id)
        try await settled()
        try await Task.sleep(for: SidebarRoom.Probe.grace + .milliseconds(200))
        try await settled()
        let opened = window.contentRect(forFrameRect: window.frame).width
        check(browsers.shown.contains(chat.id) && roomy() && (state.columns == .detailOnly || opened >= sidebar() + BrowserSplit.least - 0.5),
              "The browser opened beside the chat and the sidebar has its room, in a window of \(opened) points")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(state.columns == .detailOnly && roomy(), "Made narrowest with the browser open, the sidebar gives way for it too")
        browsers.shown.remove(chat.id)
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        check(state.columns == .all, "The sidebar is back for what comes next")

        // No chat shown: no Network in the toolbar.
        terminals.close(chat)
        state.select(state.projects[0])
        try await settled()
        check(!labels().contains(SidePane.title), "With no chat shown the toolbar has no button for the pane")
        check(terminals.chats.isEmpty, "The network checks leave no chat behind")
    }

    private static func networkViewHistoryWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("network-history")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let state = PickerState(store: Store(root.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let menus = MainMenu.make(target: Target(), action: #selector(Target.run(_:)), browser: { nil })
        let item = menus.bar.items.first { $0.title == "Window" }?.submenu?.items.first { $0.title == "Network History…" }
        check(item?.action == #selector(AppDelegate.showNetworkHistory(_:)) && item?.keyEquivalent == "",
              "The Window menu has Network History…")
        let view = menus.bar.items.first { $0.title == "View" }?.submenu
        let show = view?.items.first { $0.action == #selector(NetworkMenu.toggleNetwork(_:)) }
        check(show?.title == "Show Network" && show?.target is NetworkMenu && (show?.target as? NSMenuItemValidation)?.validateMenuItem(show!) == false,
              "The View menu has Show Network, off while no chat is shown")
        let delegate = AppDelegate(forceWindow: true, state: state)
        var fronted: [NSWindow] = []
        delegate.front = { window, _ in fronted.append(window) }
        let sample = networkViewHistorySample()
        delegate.networkHistory = NetworkViewStandIn(lines: sample.lines)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let chat = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "codex", phase: .running)
        state.openNetworkHistory(NetworkHistoryChat(chat))
        guard let window = delegate.networkHistoryWindow else { fatalError("FAILED: Network… opens the Network History window") }
        defer { window.contentViewController = nil; window.close() }
        delegate.showNetworkHistory(nil)
        check(fronted.count == 2 && fronted.allSatisfy { $0 === window } && window.title == NetworkHistoryWindow.title && !window.isVisible
              && window.frameAutosaveName == NetworkHistoryWindow.autosave,
              "A chat's Network… and Window › Network History… open one window, and asked again bring the same one forward")
        try await settle(window)
        try await Task.sleep(for: .milliseconds(200))
        try await settle(window)
        let found = elements(window)
        check(found.contains { $0.text == "Network History" } && found.contains { $0.text == "Harness" && $0.value == "Codex" }
              && found.contains { $0.text == "Period" } && found.contains { $0.text == "Project" },
              "The window has its heading and the pickers for the harness, the period and the project")
        check(found.contains { $0.text == "github.com" && $0.value.hasPrefix("Harness · plugin marketplace, 2 runs") }
              && found.contains { $0.text == "Harness" && $0.value.hasPrefix("30.2 MB · plugin marketplace, telemetry") },
              "It shows the bars by cause and the busiest hosts")
    }

    // MARK: Pictures

    /// The toolbar's button, the tab in a window, at the narrowest, wide and blocked, and the history.
    static func renderNetwork(_ store: Store) throws {
        _ = NSApplication.shared
        func turn(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                chats: { _ in sample }, fetch: { _, _ in fatalError("Unexpected request during render") }, services: inert)
        state.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = ["shellstar", "design-system", "coffee-store", "studio-site"].enumerated().map {
            Project(path: home + "/Sites/" + $0.element, time: stamp - [120, 2040, 7200, 172800][$0.offset], pinned: $0.offset < 1)
        }
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: state.projects[2].path, model: large, tool: "claude", phase: .running, title: "Add input validation")
        let other = OpenChat.still(folder: state.projects[0].path, model: medium, tool: "codex", phase: .running, title: "Add a login form")
        for each in [chat, other] { state.terminals.add(each) }
        let hub = NetworkHub(), browsers = BrowserHub(persistent: false)
        for flow in networkViewSample(chat.id) { hub.record(flow) }
        let blockedHub = NetworkHub()
        for flow in networkViewBlockedSample(chat.id) { blockedHub.record(flow) }
        blockedHub.blocked = [chat.id]
        // A cloud model of Ollama's: the harness talks to this Mac alone, and its prompts go on from there.
        let cloudHub = NetworkHub()
        cloudHub.modelPlace = { _ in ("ollama.com", "Ollama") }
        for (id, sent) in [(Int64(1), Int64(212_000)), (2, 96_400)] {
            cloudHub.watched(NetFlow(id: id, chat: chat.id, started: Date(timeIntervalSinceNow: Double(id) * 40 - 200), host: nil, address: "127.0.0.1:11434", port: 11434,
                                     seenBy: .socket, chain: ["claude"], cause: .model, sent: sent, received: 18_300))
        }
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }

        /// The window, its sidebar's rows drawn by themselves as the other pictures do. `height`: only its top.
        func window(_ name: String, _ size: CGSize, _ appearance: NSAppearance?, network: NetworkHub, height: CGFloat? = nil) throws {
            state.show(chat)
            let root = PickerView(state: state)
                .environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
                .environment(\.browserHub, browsers).environment(\.networkHub, network)
                .environment(\.browserPaintsGlass, true)
            let window = LauncherWindow.make(root: root, size: size, appearance: appearance)
            defer { window.contentViewController = nil; window.close() }
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            turn(0.25)
            window.displayIfNeeded()
            turn(0.25)
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let output = view.superview ?? view, bounds = output.bounds
            guard let rep = output.bitmapImageRepForCachingDisplay(in: bounds), let graphics = NSGraphicsContext(bitmapImageRep: rep)
            else { fatalError("FAILED: No picture of the window") }
            appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: bounds, to: rep) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            appearance?.performAsCurrentDrawingAppearance {
                // A sidebar that gave way keeps its list, hidden: not drawn.
                if state.columns != .detailOnly, let list = all(output).compactMap({ $0 as? NSOutlineView }).first,
                   let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds) {
                    let selected = list.selectedRow >= 0 ? list.rowView(atRow: list.selectedRow, makeIfNecessary: false) : nil
                    selected?.isSelected = false
                    list.cacheDisplay(in: list.bounds, to: rows)
                    if let selected, let under = NSGraphicsContext(bitmapImageRep: rows) {
                        if appearance?.name == .darkAqua { relighted(rows) }
                        var row = selected.convert(selected.bounds, to: list).insetBy(dx: 10, dy: 0)
                        if list.isFlipped { row.origin.y = list.bounds.height - row.maxY }
                        NSGraphicsContext.current = under
                        under.compositingOperation = .destinationOver
                        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                        NSBezierPath(roundedRect: row, xRadius: 8, yRadius: 8).fill()
                        NSGraphicsContext.current = graphics
                    }
                    var place = list.convert(list.bounds, to: output)
                    if output.isFlipped { place.origin.y = bounds.height - place.maxY }
                    rows.draw(in: place)
                    selected?.isSelected = true
                }
                NSColor.windowBackgroundColor.setFill()
                bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            var picture = rep
            if let height, let image = rep.cgImage,
               let part = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: Int(height * CGFloat(image.width) / size.width))) {
                picture = NSBitmapImageRep(cgImage: part)
            }
            let data = picture.representation(using: .png, properties: [:])!
            precondition(data.count > 9000, "Blank preview")
            try data.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
        }

        /// A view by itself, at a width, on the window's background.
        func part<Content: View>(_ root: Content, _ name: String, _ appearance: NSAppearance?, width: CGFloat, height: CGFloat? = nil) throws {
            let view = NSHostingView(rootView: root.frame(width: width, height: height)
                .environment(\.browserHub, browsers).environment(\.browserPaintsGlass, true))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = view
            defer { window.contentView = nil; window.close() }
            view.layoutSubtreeIfNeeded()
            turn(0.2)
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds), let graphics = NSGraphicsContext(bitmapImageRep: rep)
            else { fatalError("FAILED: No picture of " + name) }
            appearance?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            appearance?.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
        }

        let history = NetworkHistoryModel(store: NetworkViewStandIn(lines: networkViewHistorySample().lines))
        history.harness = "codex"
        history.engine = state.engine.name
        let deadline = Date(timeIntervalSinceNow: 3)
        while history.empty && Date() < deadline { turn(0.05) }

        for dark in [false, true] {
            let suffix = dark ? "Dark" : "Light", appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            NSApp.appearance = appearance
            hub.tabs = []
            browsers.shown = []
            try window("Network-Toolbar-" + suffix, LauncherLayout.chat, appearance, network: hub, height: 64)
            NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
            try window("Network-Tab-" + suffix, LauncherLayout.browsing, appearance, network: hub)
            // The narrowest window: the sidebar gives way, and the chat and the pane keep the room they need.
            try window("Network-Tab-Narrowest-" + suffix, LauncherLayout.minimum, appearance, network: hub)
            check(state.columns == .detailOnly, "In the narrowest window with the Network tab open the sidebar gave way · " + suffix)
            state.columns = .all
            try part(ChatSidePane(state: state, chat: chat).environment(\.networkHub, hub), "Network-Tab-Narrow-" + suffix, appearance,
                     width: BrowserSplit.pane, height: 560)
            try part(ChatSidePane(state: state, chat: chat).environment(\.networkHub, hub), "Network-Tab-Wide-" + suffix, appearance,
                     width: 700, height: 460)
            blockedHub.tabs = [chat.id]
            try part(ChatSidePane(state: state, chat: chat).environment(\.networkHub, blockedHub), "Network-Tab-Blocked-" + suffix, appearance,
                     width: 600, height: 420)
            cloudHub.tabs = [chat.id]
            for blocked in [false, true] {
                cloudHub.blocked = blocked ? [chat.id] : []
                try part(ChatSidePane(state: state, chat: chat).environment(\.networkHub, cloudHub), "Network-Tab-Cloud-" + (blocked ? "Blocked-" : "") + suffix, appearance,
                         width: 460, height: 340)
            }
            browsers.policy.enabled = false
            try part(ChatSidePane(state: state, chat: chat).environment(\.networkHub, hub), "Network-Tab-Alone-" + suffix, appearance,
                     width: 460, height: 420)
            browsers.policy.enabled = true
            try part(NetworkHistoryView(model: history), "Network-History-" + suffix, appearance,
                     width: NetworkHistoryWindow.size.width, height: NetworkHistoryWindow.size.height)
        }
        browsers.close(chat.id)
        for each in state.terminals.chats { state.terminals.close(each) }
    }
}
