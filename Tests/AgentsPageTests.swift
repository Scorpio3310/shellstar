import SwiftUI
import AppKit

// The page of a chat's agents beside it, in a window that is never shown: how it comes, what it shows and how one goes from one agent to
// the next. Part of SHELLSTAR_TEST_ONLY=crew. SHELLSTAR_RENDER_ONLY=agents draws it into build/agents.

extension Tests {
    @MainActor static func agentsPage(_ store: Store) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let bench = AgentsBench(store)
        let state = bench.state, chat = bench.chat
        func pane() -> SidePane? { state.sidePane }
        check(pane()?.pages == [.browser, .network] && pane()?.has(.agents) == false && !state.agentsEnabled, "Agents' page: a chat without agents has no such page: \(pane()?.pages ?? [])")
        pane()?.show(.agents)
        check(pane()?.page == nil, "Agents' page: and it can't be shown there")
        try await bench.play()
        check(pane()?.pages == [.browser, .network, .agents] && state.agentsEnabled && state.agentsTitle == "Show Agents" && pane()?.page == nil, "Agents' page: with its first agent the chat has the page, and nothing opens by itself")

        let window = LauncherWindow.make(root: ChatDetail(state: state, chat: chat).environment(\.appearsActive, true), size: CGSize(width: 1180, height: 760), minimum: CGSize(width: 900, height: 600))
        defer { window.contentViewController = nil; window.close() }
        try await settle(window)
        func row(_ words: String) -> Element? { elements(window).first { $0.role == "AXButton" && $0.text.hasPrefix(words) } }
        func has(_ words: String) -> Bool { elements(window).contains { $0.text.contains(words) || $0.value.contains(words) } }
        guard let first = row("Look at how the cart adds up") else { return check(false, "Agents' page: the frame has the agent's row: \(elements(window).map(\.text).filter { !$0.isEmpty }.prefix(40))") }
        check(first.press() == true, "Agents' page: a row can be pressed")
        try await settle(window)
        _ = await until { has("agent 1 of 3") }
        check(pane()?.page == .agents && state.agentDesk.chosen[chat.id] == "thread-1" && has("At work for") && has("agent 1 of 3"), "Agents' page: a click on a row shows that agent beside the chat: \(pane()?.page.map(\.rawValue) ?? "-") \(state.agentDesk.chosen[chat.id] ?? "-")")
        check(has("I search for every place that rounds a price.") && has("Its task") && has("npm test -- rounding") && has("two lines with VAT"), "Agents' page: its words, its steps and what the running one prints: \(elements(window).map { $0.text + $0.value }.filter { !$0.isEmpty }.suffix(30))")
        check(!has("You are a careful reviewer"), "Agents' page: its whole task is closed at first")
        check(row("Its task")?.press() == true, "Agents' page: and can be opened")
        try await settle(window)
        check(has("You are a careful reviewer"), "Agents' page: then all of it is there")
        check(row("Previous Agent")?.enabled == false && row("Next Agent")?.press() == true, "Agents' page: from the first one there is a next one alone")
        _ = await until { has("agent 2 of 3") }
        let arrows = ["Previous Agent", "Next Agent"].map { row($0)?.frame }
        check(has("agent 2 of 3") && has("Waiting for the model") && state.agentDesk.chosen[chat.id] == "thread-2", "Agents' page: the next one waits for the model, and says so")
        check(row("Next Agent")?.press() == true, "Agents' page: and on")
        _ = await until { has("agent 3 of 3") }
        check(arrows == ["Previous Agent", "Next Agent"].map { row($0)?.frame } && arrows[0] != nil, "Agents' page: the arrows keep their place with an agent that has ended: \(arrows)")
        check(has("Done in") && has("Two codes are expired") && row("Next Agent")?.enabled == false && !elements(window).contains { $0.text.hasPrefix("Stop List the discount") }, "Agents' page: one that is through has its report, and no Stop")

        state.agentDesk.chosen[chat.id] = "thread-1"
        _ = await until { has("agent 1 of 3") }
        let stops = elements(window).filter { $0.text.hasPrefix("Stop Look at how the cart") }
        check(stops.count == 2 && stops.allSatisfy(\.enabled), "Agents' page: Stop is there as in the frame: \(stops.count)")

        // The other pages take its place, and it takes theirs.
        pane()?.show(.network)
        check(pane()?.page == .network && state.network.tabs == [chat.id], "Agents' page: the network takes its place")
        pane()?.show(.agents)
        check(pane()?.page == .agents && state.network.tabs.isEmpty && state.agentsTitle == "Hide Agents", "Agents' page: and it the network's")
        state.network.uncover(chat.id)
        check(pane()?.page == .browser, "Agents' page: what brings the browser to the front, as a site's question, takes this page away too")
        pane()?.show(.agents)
        state.toggleAgents()
        check(pane()?.page == nil && pane()?.next == .agents, "Agents' page: the menu's item closes the pane, and its button opens it there again")
        state.network.forget(chat.id)
        check(state.network.covers.isEmpty, "Agents' page: a closed chat leaves nothing behind")
    }

    /// SHELLSTAR_RENDER_ONLY=agents.
    @MainActor static func renderAgents(_ store: Store) throws {
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/agents")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (end, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (scene, agent, size) in [("work", "thread-1", CGSize(width: 1180, height: 720)), ("waits", "thread-2", CGSize(width: 1180, height: 720)), ("done", "thread-3", CGSize(width: 1180, height: 720)), ("narrow", "thread-1", CGSize(width: 860, height: 720))] {
                let bench = AgentsBench(store)
                var played = false
                Task { @MainActor in
                    try? await bench.play()
                    played = true
                }
                while !played { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
                bench.state.agentDesk.chosen[bench.chat.id] = agent
                bench.state.sidePane?.show(.agents)
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: name)
                window.isReleasedWhenClosed = false
                let host = NSHostingView(rootView: ChatDetail(state: bench.state, chat: bench.chat).frame(width: size.width, height: size.height).environment(\.appearsActive, true))
                window.contentView = host
                for _ in 0 ..< 12 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12)); window.displayIfNeeded() }
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { continue }
                rep.size = size
                window.appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
                try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(scene)-\(end).png"))
                check(true, "Drew agents \(scene)-\(end)")
                window.contentView = nil
                window.close()
            }
        }
    }
}

/// A chat of Codex's in a coffee store, with three agents: one that runs the tests, one that waits for the model, one that is through.
@MainActor private final class AgentsBench {
    let state: PickerState, chat: OpenChat, conversation: ChatSessionController, engine: FakeChatEngine

    init(_ store: Store) {
        let fake = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), folder = home + "/Sites/coffee-store", engine = FakeChatEngine(harness: "codex")
        state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: Tests.inert, engines: { _, _ in fake })
        self.engine = engine
        chat = OpenChat.still(folder: folder, model: Tests.large, tool: "codex", mode: .resume, phase: .running, title: "The total is a cent too high")
        conversation = ChatSessionController(harness: "codex", folder: folder, model: Tests.large, permission: .ask, session: nil) { _ in engine }
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.terminals.add(chat)
        state.screen = .projects
        state.terminals.show(chat)
    }

    func play() async throws {
        try await conversation.send("The total is a cent too high. Find out why.")
        let tasks = ["You are a careful reviewer. Look at how the cart adds up its prices. Say in a few words which places round, and change nothing.", "Compare the receipt with the cart", "List the discount codes that are expired"]
        var events: [ChatEvent] = [.text(id: "say", "Three things can be the reason, and I look at all of them at once.")]
        for (index, task) in tasks.enumerated() {
            let input = String(decoding: (try? JSONSerialization.data(withJSONObject: ["prompt": task])) ?? Data(), as: UTF8.self)
            events += [.toolStarted(id: "spawn-\(index + 1)", name: "spawn_agent", kind: .other, title: task), .toolInput(id: "spawn-\(index + 1)", input), .toolFinished(id: "spawn-\(index + 1)", output: nil, failed: false),
                       .toolUpdated(id: "spawn-\(index + 1)", ChatToolUpdate(status: index == 2 ? .done : .runsOn))]
        }
        let began = Date() - 28
        func agent(_ number: Int, _ state: ChatAgent.State, step: String? = nil, waits: Date? = nil, says: String? = nil) -> ChatAgent {
            ChatAgent(id: "thread-\(number)", call: "spawn-\(number)", task: tasks[number - 1], state: state, step: step, waits: waits, began: began, ended: state == .done ? began + 21 : nil, says: says, stops: true)
        }
        let report = "Two codes are expired and still taken: `SPRING10` and `HELLO`.\n\n- `SPRING10` ended on 31 May.\n- `HELLO` ended on 1 June."
        events += [agent(1, .working, step: "Running npm test -- rounding"), agent(2, .working, waits: began + 6), agent(3, .done, says: report)].map(ChatEvent.agent)
        func tool(_ thread: String, _ id: String, _ name: String, _ kind: ChatToolCall.Kind, _ title: String, _ input: String, _ output: String?) -> [ChatEvent] {
            ([.toolStarted(id: id, name: name, kind: kind, title: title), .toolInput(id: id, input), .toolUpdated(id: id, ChatToolUpdate(status: .running))] + (output.map { [.toolFinished(id: id, output: $0, failed: false)] } ?? [])).map { .work(of: thread, $0) }
        }
        events += [.work(of: "thread-1", .turnStarted(id: "t1")), .work(of: "thread-1", .text(id: "w1", "I search for every place that rounds a price. Then I see which of them the cart goes through."))]
        events += tool("thread-1", "a1", "commandExecution", .search, "Math.round", #"{"command":"rg Math.round src"}"#, "src/lines.ts:12\nsrc/cart.ts:40")
        events += tool("thread-1", "a2", "commandExecution", .read, "src/lines.ts", #"{"command":"cat src/lines.ts"}"#, "export const lineTotal = …")
        events += tool("thread-1", "a3", "commandExecution", .read, "src/cart.ts", #"{"command":"cat src/cart.ts"}"#, "export const orderTotal = …")
        events += [.work(of: "thread-1", .text(id: "w2", "Two places round: `lineTotal` rounds each line, and `orderTotal` rounds the sum again. With three lines that can make a cent."))]
        events += tool("thread-1", "a4", "commandExecution", .execute, "npm test -- rounding", #"{"command":"npm test -- rounding"}"#, nil)
        events += [.work(of: "thread-1", .toolOutputDelta(id: "a4", "✓ one line, 3 × 4.15\n✓ two lines with VAT\n× three lines, expected 12.45, got 12.46\n  running discounts…\n"))]
        events += [.work(of: "thread-2", .turnStarted(id: "t2")), .work(of: "thread-3", .turnStarted(id: "t3")), .work(of: "thread-3", .text(id: "w4", "I look at the codes and their dates."))]
        events += tool("thread-3", "c1", "commandExecution", .read, "src/discounts.ts", #"{"command":"cat src/discounts.ts"}"#, "…")
        events += [.work(of: "thread-3", .text(id: "w5", report)), .work(of: "thread-3", .turnEnded(.endTurn, usage: nil)), .text(id: "on", "They are on it. I put it together once all three are back.")]
        for event in events { await engine.say(event) }
        for _ in 0 ..< 400 where conversation.works["thread-3"]?.item("w5") == nil || !conversation.items.contains(where: { $0.id == "on" }) { try await Task.sleep(for: .milliseconds(5)) }
    }
}
