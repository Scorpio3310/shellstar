// The main checks, part 8: Tests/SwiftTests.swift calls them. In files of their own, so that they are compiled side by side.
import SwiftUI
import AppKit
import Synchronization
import Network
import SQLite3
import IOKit.pwr_mgt

extension Tests {
    /// Where the terminal would be. A terminal that is not on a screen draws nothing, so the pictures
    /// show this instead. It is not what the app looks like there.
    struct TerminalPlaceholder: View {
        var body: some View {
            ZStack {
                Rectangle().fill(.background)
                Text("Placeholder: the terminal is not drawn off screen").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
    }

    /// What the status bar shows of the Mac's load, how it is worked out, and when it is read. The readings
    /// are handed in, so that nothing depends on how busy the Mac that runs the checks is.
    static func statusLoad(_ dir: URL, _ result: Catalog) async throws {
        // The processors: ticks by state, user, system, idle and nice, for each of them.
        check(SystemLoad.busy(from: [[100, 50, 850, 0], [0, 0, 1000, 0]], to: [[160, 70, 910, 10], [0, 0, 1100, 0]]) == 0.36
              && SystemLoad.busy(from: [[UInt32.max - 49, 7, UInt32.max, 0]], to: [[50, 7, 99, 0]]) == 0.5
              && SystemLoad.busy(from: [[1, 1, 1, 1]], to: [[1, 1, 1, 1], [2, 2, 2, 2]]) == nil
              && SystemLoad.busy(from: [], to: []) == nil && SystemLoad.busy(from: [[5, 5, 5, 5]], to: [[5, 5, 5, 5]]) == nil,
              "The processors' share is their busy ticks over all ticks since the last reading, across a counter's wrap, and nothing when they cannot be compared")
        let gigabyte = UInt64(Tests.gigabyte)
        check(LoadSample.used(active: 1_000_000, wired: 900_000, compressed: 131_616, page: 16384) == 31 * gigabyte
              && SystemLoad.gigabytes(31 * gigabyte + gigabyte / 2 - 1) == 31 && SystemLoad.gigabytes(31 * gigabyte + gigabyte / 2) == 32
              && SystemLoad.percent(0.004) == 0 && SystemLoad.percent(0.996) == 100 && SystemLoad.percent(1.7) == 100,
              "Memory in use is active, wired and compressed pages, shown in whole gigabytes, and shares in whole percents")
        check(MemoryPressure(level: 1) == .normal && MemoryPressure(level: 2) == .warning && MemoryPressure(level: 4) == .critical
              && MemoryPressure(level: 0) == .normal && MemoryPressure(level: 3) == .normal, "The kernel's levels of memory pressure, and a level it does not use")
        let first = LoadSample(processors: [[100, 50, 850, 0], [0, 0, 1000, 0]], gpu: 87, used: 31 * gigabyte + gigabyte / 4, total: 64 * gigabyte)
        var second = LoadSample(processors: [[160, 70, 910, 10], [0, 0, 1100, 0]], gpu: 140, used: 90 * gigabyte, total: 64 * gigabyte)
        second.pressure = .critical
        check(SystemLoad.reading(first, after: nil) == SystemLoad(gpu: 87, used: 31, total: 64)
              && SystemLoad.reading(second, after: first) == SystemLoad(cpu: 36, gpu: 100, used: 64, total: 64, pressure: .critical)
              && SystemLoad.reading(LoadSample(), after: nil) == SystemLoad(),
              "A reading becomes what the bar shows: the processors only from a second reading, and nothing beyond what the Mac has")

        // The words, as oMLX's menu bar has them.
        let shown = StatusItem.load(SystemLoad(cpu: 12, gpu: 87, used: 31, total: 64))
        check(shown.map(\.text) == ["CPU 12%", "GPU 87%", "31 of 64 GB"] && shown.map(\.kind) == [.cpu, .gpu, .memory]
              && shown.map(\.symbol) == ["cpu", "rectangle.split.3x3", "memorychip.fill"] && shown.allSatisfy { !$0.live && $0.pressure == .normal }
              && shown[2].help.contains("of all it has") && StatusItem.load(SystemLoad()).isEmpty
              && StatusItem.load(SystemLoad(cpu: 5, used: 8, total: 16)).map(\.text) == ["CPU 5%", "8 of 16 GB"],
              "The Mac's processors, graphics processor and memory, and a figure the Mac does not give is left out")
        let pressed = StatusItem.load(SystemLoad(cpu: 0, gpu: 100, used: 90, total: 96, pressure: .warning)).last
        let critical = StatusItem.load(SystemLoad(used: 95, total: 96, pressure: .critical)).last
        check(pressed?.text == "90 of 96 GB" && pressed?.symbol == "exclamationmark.triangle.fill" && pressed?.pressure == .warning
              && pressed?.help.contains("pressure is high") == true && critical?.symbol == "exclamationmark.octagon.fill"
              && critical?.help.contains("pressure is critical") == true,
              "Memory that macOS runs short of has a mark of its own for each level, and says so")
        check(StatusItem(kind: .model, text: "", help: "").symbol == "cube" && StatusItem(kind: .modelMemory, text: "", help: "").symbol == "memorychip",
              "The model's mark is no chip any more, now that the processors have one")

        // In the bar, in the order chosen, and what a narrow one keeps.
        let facts = ChatFacts(model: large, effort: "high", tokens: 18 * 1024)
        let all = StatusItem.arranged(StatusItem.line(launched: large, facts: facts, catalog: result, recent: [large: Speed(generation: 44, prompt: 750)])
                                      + shown, as: StatusItem.Kind.standard)
        check(all.map(\.text) == [large, "high", "18K of 1M", "44 tok/s", "750 tok/s", "24 of 48 GB", "CPU 12%", "GPU 87%", "31 of 64 GB"],
              "Everything at once: the chat's facts, then the Mac's")
        check(StatusItem.arranged(all, as: [.memory, .model, .cpu]).map(\.text) == ["31 of 64 GB", large, "CPU 12%"]
              && StatusItem.arranged(all, as: []).isEmpty && StatusItem.arranged(Array(all.prefix(2)), as: [.gpu, .effort]).map(\.kind) == [.effort],
              "The bar shows the chosen facts in the chosen order, and leaves out one that has nothing to say")
        func kept(_ count: Int, _ items: [StatusItem] = all) -> [StatusItem.Kind] { StatusItem.fitting(items, count: count).map(\.kind) }
        check(kept(9) == StatusItem.Kind.standard && kept(20) == StatusItem.Kind.standard
              && kept(8) == [.model, .effort, .context, .speed, .modelMemory, .cpu, .gpu, .memory]
              && kept(6) == [.model, .effort, .context, .speed, .gpu, .memory] && kept(3) == [.model, .context, .speed] && kept(1) == [.model]
              && kept(2, StatusItem.arranged(all, as: [.prefill, .memory, .model])) == [.memory, .model],
              "A bar without room for everything leaves out the least telling first, prefill and the model's memory, and keeps the rest in their places")
        check(Set(StatusItem.Kind.allCases.map(\.rank)).count == StatusItem.Kind.allCases.count
              && Set(StatusItem.Kind.allCases.map(\.title)).count == StatusItem.Kind.allCases.count,
              "Each fact has a place of its own in that order, and a name of its own")

        // One reading after another: the bar is told only of what it would show differently.
        let next = Shared(first)
        let monitor = LoadMonitor(sample: { next.get() })
        func publishes(_ step: () -> Void) -> Bool {
            let changed = Shared(false)
            withObservationTracking { _ = monitor.load } onChange: { changed.set(true) }
            step()
            return changed.get()
        }
        /// The counters a moment later: each processor's busy and idle ticks moved on by so much.
        var latest = first
        func later(busy: UInt32, idle: UInt32, _ change: (inout LoadSample) -> Void = { _ in }) -> LoadSample {
            latest.processors = latest.processors.map { [$0[0] + busy, $0[1], $0[2] + idle, $0[3]] }
            change(&latest)
            return latest
        }
        check(publishes { monitor.take(first) } && monitor.load == SystemLoad(gpu: 87, used: 31, total: 64) && !monitor.running,
              "The first reading gives memory and the graphics processor at once")
        check(publishes { monitor.take(later(busy: 36, idle: 64)) } && monitor.load.cpu == 36, "The second gives the processors' share too")
        check(!publishes { monitor.take(later(busy: 36, idle: 64) { $0.used = 31 * gigabyte - gigabyte / 4 }) }
              && monitor.load == SystemLoad(cpu: 36, gpu: 87, used: 31, total: 64) && monitor.readings == 3,
              "A reading whose figures read the same, though the counters moved on, is not handed on, and the bar is not drawn again")
        check(publishes { monitor.take(later(busy: 36, idle: 64) { $0.gpu = 88 }) } && monitor.load.gpu == 88, "One that reads differently is")
        next.set(later(busy: 90, idle: 10))
        monitor.run(true)
        let afterStart = monitor.readings
        monitor.run(true)
        check(monitor.running && afterStart == 5 && monitor.readings == 5 && monitor.load.cpu == 90,
              "Started, it reads at once, and starting it again changes nothing")
        monitor.run(false)
        check(!monitor.running, "Stopped, it no longer reads")
        check(!publishes { monitor.take(later(busy: 99, idle: 1)) } && monitor.load.cpu == 90,
              "After a pause the processors' figure of before stands until a second reading, rather than an average over the pause")
        check(LoadMonitor.interval == 1 && LoadMonitor.tolerance == 0.2, "It reads every second, with a fifth of a second of leeway")

        // The Mac this runs on gives its figures without any privilege.
        let real = LoadReader.sample()
        check(!real.processors.isEmpty && real.processors.allSatisfy { $0.count == 4 } && real.total == ProcessInfo.processInfo.physicalMemory
              && (real.used ?? 0) > 0 && (real.used ?? .max) <= real.total && (real.gpu.map { (0 ... 100).contains($0) } ?? true),
              "This Mac's processors, memory and, where it reports itself, graphics processor can be read")

        // When the window reads it: only while a running chat's bar shows some of it, on screen.
        var services = inert
        let reading = Shared(first), asked = Shared(0), mute = Shared(false)
        services.sample = { reading.get() }
        services.pace = { _ in asked.update { $0 += 1 }; return mute.get() ? nil : [:] }
        let store = Store(dir)
        let picker = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch") }, chats: { _ in [] },
                                 fetch: { _, _ in result }, services: services)
        picker.catalog = result
        let terminals = picker.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        check(!picker.loadWanted, "Nothing is read while no chat is shown")
        let chat = OpenChat.still(folder: dir.path, model: large, phase: .running)
        let ended = OpenChat.still(folder: dir.path, model: large, phase: .ended(0))
        let working = OpenChat.still(folder: dir.path, model: large, phase: .running, activity: .working)
        for item in [chat, ended, working] { terminals.add(item) }
        picker.show(chat)
        picker.watchLoad()
        check(picker.loadWanted && picker.load.running && picker.load.load == SystemLoad(gpu: 87, used: 31, total: 64)
              && picker.status(of: chat).map(\.text) == [large, "24 of 48 GB", "GPU 87%", "31 of 64 GB"],
              "With a running chat shown, the Mac's load is read, and its figures end the line")
        func reads(_ wanted: Bool) async -> Bool {
            await until(.seconds(5)) { picker.load.running == wanted && picker.loadWanted == wanted }
        }
        for kind in [StatusItem.Kind.cpu, .gpu, .memory] { picker.setStatusItem(kind, false) }
        check(await reads(false) && picker.status(of: chat).map(\.text) == [large, "24 of 48 GB"],
              "With none of the Mac's figures chosen, nothing of the Mac is read")
        await picker.settled()
        check(store.statusItems == StatusItem.Kind.standard.filter { !$0.load } && picker.statusItems == store.statusItems,
              "And the choice is saved")
        picker.setStatusItem(.memory, true)
        check(await reads(true) && picker.statusItems.last == .memory && picker.status(of: chat).map(\.text).last == "31 of 64 GB",
              "One of them chosen again is read again")
        picker.setStatusBar(false)
        check(await reads(false) && picker.status(of: chat).isEmpty, "A hidden status bar reads nothing")
        picker.setStatusBar(true)
        check(await reads(true), "Shown again, it reads")
        picker.onScreen = false
        check(await reads(false), "A window that cannot be seen, behind others or in the Dock, reads nothing")
        picker.onScreen = true
        picker.attended = false
        check(await reads(false), "Nor does a closed one")
        picker.attended = true
        picker.show(ended)
        check(await reads(false), "Nor one that shows a chat that has ended")
        picker.show(chat)
        check(await reads(true), "And a running chat brings it back")

        // Only what a chosen fact needs is asked of oMLX.
        await picker.follow()
        check(asked.get() == 1, "With the speeds chosen, oMLX is asked how fast its models are")
        picker.setStatusItem(.speed, false)
        picker.setStatusItem(.prefill, false)
        await picker.follow()
        check(asked.get() == 1, "With neither speed chosen, it is not")
        picker.setStatusItem(.speed, true)
        await picker.settled()
        check(picker.statusItems == [.model, .effort, .context, .speed, .modelMemory, .memory], "A fact turned on again takes its place")
        check(picker.followEvery == .seconds(2), "While the chat rests and no model works, oMLX is asked every two seconds")
        picker.show(working)
        check(picker.pace.isEmpty && picker.followEvery == .seconds(1),
              "As soon as the shown chat says it is at work, every second, so that the speed of its reply shows soon")
        mute.set(true)
        for _ in 0 ..< 5 { await picker.follow() }
        check(asked.get() == 6 && picker.followEvery == .seconds(10), "An oMLX that keeps saying nothing is asked rarely all the same")
        mute.set(false)
        await picker.follow()
        check(picker.followEvery == .seconds(1), "And every second again once it answers")
        for item in [chat, ended, working] { terminals.close(item) }
        check(await reads(false), "With no chat left, nothing is read")
        try? fm.removeItem(at: dir)
    }

    /// The status bar alone, at the widths a window gives it, and with the Mac short of memory.
    static func statusBars(_ catalog: Catalog) -> AnyView {
        let facts = ChatFacts(model: large, effort: "high", tokens: 18 * 1024)
        // The model writes: its speed is live and drawn in the stronger colour.
        let chat = StatusItem.line(launched: large, facts: facts, catalog: catalog, live: [large: Pace(generation: 44.2)],
                                   recent: [large: Speed(generation: 41, prompt: 750)])
        func bar(_ load: SystemLoad, _ kinds: [StatusItem.Kind] = StatusItem.Kind.standard) -> [StatusItem] {
            StatusItem.arranged(chat + StatusItem.load(load), as: kinds)
        }
        let calm = SystemLoad(cpu: 12, gpu: 87, used: 31, total: 64)
        let rows: [(String, CGFloat, [StatusItem])] = [
            ("Everything, in a wide window", 1068, bar(calm)),
            ("A window of the size a chat starts with", 757, bar(calm)),
            ("Beside the browser", 430, bar(calm)),
            ("Narrower still: the model's name is shortened", 150, bar(calm)),
            ("Memory pressure is high", 757, bar(SystemLoad(cpu: 64, gpu: 100, used: 58, total: 64, pressure: .warning))),
            ("Memory pressure is critical", 757, bar(SystemLoad(cpu: 97, gpu: 100, used: 63, total: 64, pressure: .critical))),
            ("The context is almost full", 757, StatusItem.arranged(StatusItem.line(launched: large, facts: ChatFacts(model: large, effort: "high", tokens: 900 * 1024),
                                                                                    catalog: catalog, recent: [large: Speed(generation: 41, prompt: 750)])
                                                                    + StatusItem.load(calm), as: StatusItem.Kind.standard)),
            ("The Mac alone, chosen in another order", 757, bar(calm, [.memory, .gpu, .cpu])),
        ]
        check(rows[0].2.count == 9 && rows[4].2.last?.pressure == .warning && rows[7].2.map(\.kind) == [.memory, .gpu, .cpu]
              && rows[6].2.first { $0.kind == .context }?.pressure == .warning,
              "The pictures of the bar have every fact, both levels of pressure, a full context and an order of the owner's own")
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            ForEach(rows.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    Text(rows[index].0).font(.caption).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        Divider()
                        ChatStatusBar(items: rows[index].2)
                    }
                    .frame(width: rows[index].1).background(.background)
                    .overlay(Rectangle().strokeBorder(.quaternary))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }

    /// The sidebar with a chat in each state, and the bar under an ended chat.
    static func renderOpenChats(_ state: PickerState, _ suffix: String, render: (AnyView, String) throws -> Void) throws {
        let folders = state.projects.map(\.path), terminals = state.terminals
        let running = OpenChat.still(folder: folders[0], model: large, phase: .running, title: "Fix the login redirect loop")
        // The pictures show the mark of a chat that keeps the Mac awake.
        running.keepsAwake = true
        let waiting = OpenChat.still(folder: folders[1], model: medium, mode: .continue, phase: .running, attention: true,
                                     call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test"))
        // A turn that oMLX refused, while nobody looked.
        let stopped = OpenChat.still(folder: folders[1], model: medium, phase: .running, title: "Summarise the logs", attention: true,
                                     call: .stopped("The prompt is too long for this Mac's memory"),
                                     trouble: .stopped("The prompt is too long for this Mac's memory"), session: "2b1c0d9e-3f4a-4b5c-8d6e-7f8091a2b3c4")
        let failed = OpenChat.still(folder: folders[2], model: large, mode: .resume, phase: .ended(1))
        let done = OpenChat.still(folder: folders[0], model: large, phase: .ended(0), title: "Explain the build script")
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        for chat in [running, waiting, stopped, failed, done] { terminals.add(chat) }
        // One that was open when the app last quit, and has not been started again.
        terminals.restore([KeptChat(folder: folders[3], harness: "claude", model: medium, session: sample[3].id)])
        guard let kept = terminals.chats.last, kept.dormant else { fatalError("FAILED: A chat from the last run is listed") }
        kept.retitle(sample[3].title)
        // What the app would have read about the running chat and from oMLX's history.
        state.chatFacts[running.id] = ChatFacts(model: large, effort: "high", tokens: 38 * 1024)
        state.recent = [large: Speed(generation: 129, prompt: 1040)]
        // And what the Mac would have said of its load: two readings, a second apart.
        let gigabyte = UInt64(Tests.gigabyte)
        state.load.run(false)
        state.load.take(LoadSample(processors: [[0, 0, 0, 0]], gpu: 87, used: 31 * gigabyte, total: 64 * gigabyte))
        state.load.take(LoadSample(processors: [[12, 0, 88, 0]], gpu: 87, used: 31 * gigabyte, total: 64 * gigabyte))
        let mac = ["CPU 12%", "GPU 87%", "31 of 64 GB"]
        check(state.status(of: running).map(\.text) == [large, "high", "38K of 1M", "129 tok/s", "1040 tok/s", "24 of 48 GB"] + mac
              && state.status(of: waiting).map(\.text) == [medium, "61 tok/s", "17 of 48 GB"] + mac && state.status(of: failed).isEmpty,
              "The line under a chat: all of it for the running one, less for one without a session, none for one that ended · " + suffix + " \([running, waiting, failed].map { state.status(of: $0).map(\.text) })")
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        state.show(running)
        check(terminals.chats.map(\.status) == ["Running", "Needs attention", "Stopped", "Stopped", "Ended", "Not running"] && terminals.chats.map(\.subtitle)
              == ["Fix the login redirect loop", "approve Bash: npm test", "The prompt is too long for this Mac's memory", "Resumed chat",
                  "Explain the build script", sample[3].title] && terminals.attention == 2,
              "The sidebar's chats: one running, one that needs attention, one whose turn stopped, one that quit with an error, one that ended, "
              + "one from the last run · " + suffix)
        try render(window, "OpenChats-" + suffix)
        // A Claude Code chat that started while its settings send it elsewhere: the bar over its terminal says which file.
        state.startWarnings[running.id] = [ClaudeOverride(file: home + "/.claude/settings.json", place: .user,
                                                          keys: ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN"], local: false)]
        try render(window, "OpenChat-Warning-" + suffix)
        state.startWarnings = [:]
        // The same chat with its conversation almost as long as its model can take: the row and the bar say so.
        state.chatFacts[running.id] = ChatFacts(model: large, effort: "high", tokens: 920 * 1024)
        running.crowded = true
        check(running.subtitle == "Context almost full" && state.status(of: running)[2].pressure == .warning
              && state.status(of: running)[2].help.hasSuffix("which is almost full"), "A context that is almost full, in the row and the bar · " + suffix)
        try render(window, "OpenChat-Full-" + suffix)
        state.chatFacts[running.id] = ChatFacts(model: large, effort: "high", tokens: 38 * 1024)
        running.crowded = false
        // The chat whose turn oMLX refused, looked at: the bar over its terminal offers what can help.
        state.show(stopped)
        check(stopped.trouble != nil && stopped.compacts && state.resumesElsewhere(stopped) && state.others(of: stopped) == [large]
              && !stopped.attention && stopped.stopped && stopped.status == "Stopped" && MenuBarItem.symbol(stopped) == "exclamationmark.circle",
              "Over a chat whose turn stopped for want of memory: Compact, Unload Other Models and Resume with Another Model · " + suffix)
        try render(window, "OpenChat-Stopped-" + suffix)
        state.show(failed)
        check(failed.outcome == "Claude Code stopped (exit code 1)" && done.outcome == "Chat ended" && state.resumesElsewhere(failed)
              && !state.resumesElsewhere(done), "What the bar under an ended chat says, and that one which stopped by itself can go on with another model · " + suffix)
        try render(window, "OpenChat-Ended-" + suffix)
        state.show(kept)
        check(kept.outcome == "Open when Shellstar last quit" && state.resumes(kept), "What the bar under a chat from the last run says · " + suffix)
        try render(window, "OpenChat-Kept-" + suffix)
        state.show(done)
        state.notice = "oMLX is not running. Start it, then try again."
        try render(window, "OpenChat-Notice-" + suffix)
        state.notice = ""
        for chat in terminals.chats { terminals.close(chat) }
        (state.chatFacts, state.recent) = ([:], [:])
        state.select(state.projects[0])
        check(terminals.chats.isEmpty && !terminals.busy, "The pictures leave no chat behind · " + suffix)
    }


    // MARK: - Chats of several harnesses in one project

    /// Made-up earlier chats of the harnesses other than Claude Code, newest first in each.
    nonisolated static let others: [String: [Chat]] = [
        "pi": [Chat(id: "019b2c4e-7a10-7c3e-9a41-5d2f0c8e6b11", title: "Plan the hotel search page", time: now.addingTimeInterval(-300), model: large),
               Chat(id: "019b2a1d-3f22-7b90-8c13-2e7d9a4f0c22", title: "Rename the booking fields", time: now.addingTimeInterval(-7200), model: medium)],
        "hermes": [Chat(id: "20261216_101500_a1b2c3", title: "Hello, and does the search work?", time: now.addingTimeInterval(-2400), model: large),
                   Chat(id: "20261214_183000_d4e5f6", title: "Draft the release notes", time: now.addingTimeInterval(-180000), model: large)],
        "codex": [Chat(id: "01a27362-2101-7e63-8f91-e4d91ada16ce", title: "Speed up the image pipeline", time: now.addingTimeInterval(-40000), model: medium)],
    ]

    /// The sidebar with three open chats of one project, each in another harness, and the project's page with its recent
    /// chats of every harness.
    static func renderHarnesses(_ state: PickerState, _ histories: Shared<[String: [Chat]]>, _ suffix: String,
                                render: (AnyView, String, CGSize) throws -> Void) throws {
        let folders = state.projects.map(\.path), terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let claude = OpenChat.still(folder: folders[0], model: large, phase: .running, title: "Fix the login redirect loop")
        let pi = OpenChat.still(folder: folders[0], model: medium, tool: "pi", phase: .running, title: "π - shellstar", activity: .working)
        let hermes = OpenChat.still(folder: folders[0], model: large, tool: "hermes", mode: .resume, phase: .running,
                                    title: "Hello, and does the search work?")
        let codex = OpenChat.still(folder: folders[1], model: medium, tool: "codex", phase: .ended(0), title: "Speed up the image pipeline")
        for chat in [claude, pi, hermes, codex] { terminals.add(chat) }
        terminals.restore([KeptChat(folder: folders[0], harness: "pi", model: medium, session: others["pi"]![1].id)])
        terminals.chats.last?.retitle(others["pi"]![1].title)
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        state.show(hermes)
        try render(window, "OpenChats-Harnesses-" + suffix, LauncherLayout.chat)
        for chat in terminals.chats { terminals.close(chat) }
        state.select(state.projects[0])
        // The project's page, with Hermes Agent chosen for it, and chats of four harnesses in its folder.
        histories.set(others)
        state.uses[folders[0]] = "hermes"
        state.loadChats()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        try render(AnyView(PickerView(state: state)), "Projects-Harnesses-" + suffix, LauncherLayout.standard)
        try render(AnyView(PickerView(state: state)), "Projects-Harnesses-" + suffix + "-Small", LauncherLayout.minimum)
        state.show(.chats)
        try render(AnyView(ChatBrowser(state: state)), "Sheet-Harnesses-" + suffix, CGSize(width: 560, height: 420))
        state.show(.projects)
        state.uses[folders[0]] = nil
        histories.set([:])
        state.loadChats()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
        check(terminals.chats.isEmpty, "The pictures of several harnesses leave no chat behind · " + suffix)
    }


    // MARK: - Chats that stop by themselves, and Claude Code's settings
    //
    // How a run's end and a turn's end are told, from exit codes and from fixture transcripts written here, and which
    // of Claude Code's settings files send a chat elsewhere, from fixture settings with tokens in them. No real
    // transcript or settings file is read: every file is in the checks' own folders.

    static func stops(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("stops")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        // MARK: A run that ends by itself

        func headline(_ code: Int32?, _ harness: String = "Codex", update: Bool = false) -> String? {
            ChatStop.call(code: code, harness: harness, update: update)?.headline
        }
        check(headline(1) == "Codex stopped (exit code 1)" && headline(1, "Claude Code") == "Claude Code stopped (exit code 1)"
              && ChatStop.call(code: 1, harness: "Codex")?.stopped == true && ChatStop.call(code: 1, harness: "Codex")?.text == "",
              "A program that quits with an error is a stop, said with its exit code")
        check(headline(0) == nil && headline(130) == nil && headline(131) == nil,
              "Ending well, and Ctrl+C or Ctrl+\\ typed in the chat, are the person's own ends and nobody is told")
        check(headline(128 + SIGKILL) == "Codex stopped (SIGKILL)" && headline(128 + SIGTERM) == "Codex stopped (SIGTERM)"
              && headline(128 + SIGSEGV) == "Codex crashed (SIGSEGV)" && headline(128 + SIGABRT) == "Codex crashed (SIGABRT)"
              && headline(nil) == "Codex stopped (ended by a signal)",
              "A program that a signal ended says which, and a crash is called one")
        check(headline(OpenChat.unstarted) == "Codex could not be started" && headline(127) == "Codex could not be started (code 127)"
              && headline(1, update: true) == "The Codex update stopped (exit code 1)" && headline(0, update: true) == nil
              && ChatStop.call(code: nil, failure: "The shell could not be started", harness: "Codex")?.headline == "The shell could not be started",
              "Nothing to start, an update that failed and a shell that never started are stops as well")
        let ended = OpenChat.still(folder: root.path, model: large, tool: "codex", phase: .ended(1))
        let fine = OpenChat.still(folder: root.path, model: large, phase: .ended(0))
        let typed = OpenChat.still(folder: root.path, model: large, phase: .ended(130))
        let live = OpenChat.still(folder: root.path, model: large, phase: .running)
        check(ended.stop?.headline == "Codex stopped (exit code 1)" && ended.stopped && ended.status == "Stopped"
              && fine.stop == nil && fine.status == "Ended" && typed.stop == nil && !typed.stopped && live.stop == nil && live.status == "Running",
              "An ended chat knows whether it stopped by itself, and says so in its status")
        let marked = OpenChat.still(folder: root.path, model: large, phase: .running, attention: true, call: .stopped("The prompt is too long for this Mac's memory"))
        check(marked.stopped && marked.status == "Stopped" && marked.subtitle == "The prompt is too long for this Mac's memory"
              && MenuBarItem.symbol(marked) == "exclamationmark.circle.fill" && MenuBarItem.symbol(ended) == "exclamationmark.circle"
              && MenuBarItem.detail(marked) == "Stopped · The prompt is too long for this Mac's memory",
              "A running chat whose turn stopped is marked, and the row and the menu bar say why")
        let reasoned = ChatNotice(id: UUID(), project: "site", call: ChatCall.stopped("The model server had an error (500)").said(of: "Codex"), sound: true)
        let bare = ChatNotice(id: UUID(), project: "site", call: ChatCall(headline: "Codex stopped (exit code 1)", stopped: true), sound: true)
        check(reasoned.subtitle == "Codex stopped" && reasoned.body == "The model server had an error (500)" && reasoned.call.stopped
              && bare.subtitle.isEmpty && bare.body == "Codex stopped (exit code 1)",
              "A stop's notification says that the chat stopped, and why under it, without saying it twice")
        check(ChatCall.turn(failed: false, reason: nil) == .done && ChatCall.turn(failed: true, reason: nil) == .failed
              && ChatCall.turn(failed: false, reason: "Why") == .stopped("Why") && ChatCall.failed.line == "Claude Code stopped with an error"
              && ChatCall.done.line == "Claude Code is done" && !ChatCall.done.stopped,
              "A turn is done, stopped with an error, or stopped with the error's own words")

        // MARK: Why a turn stopped, from Claude Code's transcript

        /// A record as Claude Code writes it in place of a reply when the request failed.
        func failure(_ text: String, status: Int? = nil, sidechain: Bool = false) -> String {
            var record: [String: Any] = ["type": "assistant", "uuid": UUID().uuidString, "isSidechain": sidechain, "isApiErrorMessage": true,
                                         "message": ["model": "<synthetic>", "role": "assistant", "content": [["type": "text", "text": text]]]]
            if let status { record["apiErrorStatus"] = status }
            return String(decoding: try! JSONSerialization.data(withJSONObject: record), as: UTF8.self)
        }
        let prompt = #"{"type":"user","isSidechain":false,"message":{"role":"user","content":"Use the key sk-ant-api03-PROMPTSECRET to call it"}}"#
        let reply = #"{"type":"assistant","isSidechain":false,"message":{"model":"Qwen","role":"assistant","content":[{"type":"text","text":"The token is sk-ant-api03-REPLYSECRET"}]}}"#
        let tail = [#"{"type":"system","subtype":"turn_duration","durationMs":12}"#, #"{"type":"last-prompt","lastPrompt":"sk-ant-api03-PROMPTSECRET"}"#,
                    #"{"type":"file-history-snapshot","snapshot":{}}"#]
        func transcript(_ name: String, _ lines: [String], end: String = "\n") throws -> URL {
            let url = root.appendingPathComponent(name + ".jsonl")
            try (lines.joined(separator: "\n") + end).write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        // oMLX's memory guard, as its server answers on the Anthropic route, inside Claude Code's record of it.
        let guardBody = #"{"type":"error","error":{"message":"oMLX prefill memory guard rejected this prompt: estimated 61.2 GB exceeds the 48.0 GB ceiling. To continue, set Memory Guard to aggressive, raise the custom memory guard ceiling, free system memory, or compact/reduce context.","type":"invalid_request_error","param":null,"code":"prefill_memory_exceeded","omlx_code":"prefill_memory_exceeded","estimated_bytes":65712999219,"limit_bytes":51539607552}}"#
        let memory = "The prompt is too long for this Mac's memory"
        let guarded = try transcript("guard", [prompt, reply, prompt, failure("API Error: 400 " + guardBody, status: 400)] + tail)
        check(TurnError.end(in: guarded) == .failed(memory),
              "A turn that oMLX's memory guard refused is told in plain words, past the records Claude Code adds after it")
        let aborted = #"{"type":"error","error":{"message":"oMLX memory guard aborted this request mid-prefill: 50.1 GB in use.","type":"invalid_request_error","code":"prefill_memory_aborted"}}"#
        check(try TurnError.end(in: transcript("aborted", [prompt, failure("API Error: 400 " + aborted)])) == .failed("The Mac ran short of memory while the model read the prompt")
              && TurnError.describe("API Error: 400 " + String(guardBody.prefix(90))) == memory,
              "One that the guard stopped half way is told apart, and the guard is known by its words even when the body was cut short")
        let server = #"API Error: 500 {"type":"error","error":{"type":"api_error","message":"Internal server error"}}"#
        check(try TurnError.end(in: transcript("server", [prompt, failure(server, status: 500)])) == .failed("Internal server error (500)")
              && TurnError.describe(#"API Error: 503 {"type":"error","error":{"type":"api_error","message":"Metal compiler crashed\nTraceback (most recent call last):"}}"#)
                  == "Metal compiler crashed (503)"
              && TurnError.describe("API Error: 502 ") == "The model server had an error (502)",
              "A server error is the server's own first line with its status, or the status alone when it said nothing")
        check(TurnError.describe(#"API Error: 400 {"type":"error","error":{"type":"invalid_request_error","message":"Prompt is too long: 140000 tokens > 131072 maximum context length"}}"#)
                  == "Prompt is too long: 140000 tokens > 131072 maximum context length"
              && TurnError.describe("API Error: Connection error.") == "The connection to the model server failed"
              && TurnError.describe("API Error: Request timed out.") == "The model server did not answer in time",
              "A refusal keeps its own words, and a request that got no answer at all, as when the Mac slept, says so")
        let noisy = TurnError.describe("API Error: 400 \u{1B}]2;evil\u{7}\u{1B}[31m" + String(repeating: "Long words ", count: 40) + "\u{202E}txt")
        check(noisy.map { !$0.contains("\u{1B}") && !$0.contains("\u{202E}") && $0.count <= TurnError.limit } == true,
              "What a server says is cleaned of escapes and cut short before it reaches a notification")
        check(try TurnError.end(in: transcript("replied", [prompt, failure(server), prompt, reply] + tail)) == .replied
              && TurnError.end(in: transcript("again", [prompt, failure(server), prompt])) == .unknown
              && TurnError.end(in: transcript("helper", [prompt, reply, failure(server, sidechain: true)])) == .replied,
              "Only the conversation's newest record counts: an earlier error, a prompt sent since, and a helper's error are not this turn's")
        let olderRecord = #"{"type":"assistant","isSidechain":false,"message":{"model":"<synthetic>","role":"assistant","content":[{"type":"text","text":"API Error: Request timed out."}]}}"#
        check(try TurnError.end(in: transcript("older", [prompt, olderRecord])) == .failed("The model server did not answer in time"),
              "A record from before Claude Code marked them is known by its model and its words")
        check(try TurnError.end(in: transcript("partial", [prompt, failure(server), #"{"type":"assistant","message":{"con"#], end: "")) == .failed("Internal server error (500)")
              && TurnError.end(in: transcript("empty", [], end: "")) == .unknown
              && TurnError.end(in: root.appendingPathComponent("missing.jsonl")) == .unknown,
              "A line still being written is passed over, and an empty or missing transcript says nothing")
        let fifo = root.appendingPathComponent("fifo.jsonl")
        check(mkfifo(fifo.path, 0o600) == 0 && TurnError.end(in: fifo) == .unknown, "A pipe in a transcript's place is not read, so nothing waits on it")
        // The transcript of a chat that has ended is found by its conversation, in Claude Code's folder for the project.
        let records = root.appendingPathComponent("claude/projects"), folder = root.appendingPathComponent("My project")
        let session = "0f9e8d7c-6b5a-4f3e-8d2c-1b0a9f8e7d6c"
        try fm.createDirectory(at: records.appendingPathComponent(Sessions.folderName(folder.path)), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.copyItem(at: guarded, to: records.appendingPathComponent(Sessions.folderName(folder.path)).appendingPathComponent(session + ".jsonl"))
        let registry = root.appendingPathComponent("claude/sessions")
        check(TurnError.end(of: nil, folder: folder.path, session: session, registry: registry, root: records) == .failed(memory)
              && TurnError.end(of: nil, folder: folder.path, session: "not-a-session", registry: registry, root: records) == .unknown
              && TurnError.end(of: nil, folder: folder.path, session: nil, registry: registry, root: records) == .unknown,
              "A chat's conversation is found by its name in the project's folder of transcripts, and only a real name is looked up")
        // Whatever the transcripts held, the words that come out are the app's or the server's error, never the conversation.
        let said = ["guard", "aborted", "server", "replied", "again", "helper", "older", "partial"]
            .map { String(describing: TurnError.end(in: root.appendingPathComponent($0 + ".jsonl"))) }
        check(!said.joined().contains("SECRET"), "Nothing that was said in the conversation comes out of a transcript")
    }

    /// Claude Code's settings files that send a chat elsewhere than oMLX, from fixture files with tokens in them.
    static func claudeSettings(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("claude-settings")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let home = root.appendingPathComponent("home"), project = root.appendingPathComponent("site")
        let user = home.appendingPathComponent(".claude/settings.json"), managed = root.appendingPathComponent("managed-settings.json")
        for folder in [user.deletingLastPathComponent(), project.appendingPathComponent(".claude")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let local = project.appendingPathComponent(".claude/settings.local.json"), shared = project.appendingPathComponent(".claude/settings.json")
        try #"{"model":"opus","env":{"ANTHROPIC_DEFAULT_SONNET_MODEL":"claude-sonnet","ANTHROPIC_AUTH_TOKEN":"sk-ant-oat01-USERSECRET","DISABLE_TELEMETRY":"1","ANTHROPIC_BASE_URL":"https://gateway.example.com/USERSECRETPATH"}}"#
            .write(to: user, atomically: true, encoding: .utf8)
        try #"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:8000"},"permissions":{"allow":["Bash(ls)"]}}"#.write(to: shared, atomically: true, encoding: .utf8)
        try #"{"env":{"ANTHROPIC_API_KEY":"sk-ant-api03-LOCALSECRET","CLAUDE_CODE_MAX_CONTEXT_TOKENS":"200000"}}"#.write(to: local, atomically: true, encoding: .utf8)
        try #"{"env":{"CLAUDE_CODE_USE_BEDROCK":"1","AWS_BEARER_TOKEN_BEDROCK":"MANAGEDSECRET"}}"#.write(to: managed, atomically: true, encoding: .utf8)
        let found = ClaudeSettings.scan(project: project.path, user: user, managed: managed)
        check(found.map(\.place) == [.managed, .local, .project, .user] && found.map(\.file) == [managed.path, local.path, shared.path, user.path],
              "The files that set any of the variables are found, in the order Claude Code lets them win")
        check(found[3].keys == ["ANTHROPIC_BASE_URL", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_DEFAULT_SONNET_MODEL"] && found[3].local == false
              && found[2].keys == ["ANTHROPIC_BASE_URL"] && found[2].local == true
              && found[1].keys == ["ANTHROPIC_API_KEY", "CLAUDE_CODE_MAX_CONTEXT_TOKENS"] && found[1].local == nil
              && found[0].keys == ["AWS_BEARER_TOKEN_BEDROCK", "CLAUDE_CODE_USE_BEDROCK"],
              "Of each file only the names that matter are kept, where to first, and of a base URL only whether it is this Mac")
        check(found[3].line == shortened(user.path) + " sets ANTHROPIC_BASE_URL (not this Mac), ANTHROPIC_AUTH_TOKEN and ANTHROPIC_DEFAULT_SONNET_MODEL"
              && found[2].line == ".claude/settings.json in this project sets ANTHROPIC_BASE_URL (this Mac)"
              && found[1].name == ".claude/settings.local.json in this project",
              "Each says which file and what it sets")
        check(found[3].effect("oMLX") == "Claude Code sends its requests there instead of to oMLX."
              && found[2].effect("oMLX") == "Claude Code sends its requests to that address, which may not be oMLX's."
              && found[1].effect("Ollama") == "Claude Code sends another key, which Ollama may refuse."
              && found[0].effect("Ollama") == "Claude Code sends its requests there instead of to Ollama."
              && ClaudeOverride.why("Ollama").hasSuffix("Remove these from the file's env block to use Ollama."),
              "And what that does to a chat, the weightiest first")
        var shown = ""
        dump(found, to: &shown)
        let everything = shown + found.map { "\($0) \($0.line) \($0.names) \($0.effect("oMLX")) \($0.name) \(String(reflecting: $0))" }.joined()
            + Requirement.list(catalog: Catalog(state: .ready), listed: nil, standard: Harness.named("claude"), overrides: found).map { "\($0)" }.joined()
        check(!everything.contains("SECRET") && !everything.contains("gateway.example.com") && !everything.contains("127.0.0.1")
              && !everything.contains("claude-sonnet"),
              "No value of any variable is kept or comes out: not the tokens, the address, nor the model")
        check(ClaudeSettings.scan(project: nil, user: user, managed: managed).map(\.place) == [.managed, .user]
              && ClaudeSettings.scan(project: project.path, user: root.appendingPathComponent("none.json"), managed: root.appendingPathComponent("none2.json")).map(\.place) == [.local, .project],
              "Without a project only the person's and the administrator's files count, and missing files are none")
        // A change is read again, and only a change.
        try #"{"env":{"DISABLE_TELEMETRY":"1"}}"#.write(to: shared, atomically: true, encoding: .utf8)
        check(ClaudeSettings.read(shared, place: .project) == nil, "A file that no longer sets any of them is no longer listed")
        try #"{"env":{"ANTHROPIC_MODEL":"some-model"}}"#.write(to: shared, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: shared.path)
        check(ClaudeSettings.read(shared, place: .project)?.keys == ["ANTHROPIC_MODEL"]
              && ClaudeSettings.read(shared, place: .project)?.effect("oMLX") == "Claude Code asks for another model than the one chosen here.",
              "A file that changed is read again")
        for (name, text) in [("broken", #"{"env":{"ANTHROPIC_BASE_URL":"#), ("list", #"{"env":["ANTHROPIC_BASE_URL"]}"#), ("plain", #"{"model":"opus"}"#),
                             ("other", #"{"env":{"PATH":"/bin","ANTHROPIC_LOG":"debug"}}"#), ("array", "[1,2]")] {
            let url = root.appendingPathComponent(name + ".json")
            try text.write(to: url, atomically: true, encoding: .utf8)
            check(ClaudeSettings.read(url, place: .user) == nil, "A file that is not Claude Code's settings, or sets nothing of this, is none · " + name)
        }
        let huge = root.appendingPathComponent("huge.json"), pipe = root.appendingPathComponent("pipe.json")
        try Data(#"{"env":{"ANTHROPIC_BASE_URL":"x"},"pad":""#.utf8 + Data(repeating: 0x61, count: 1 << 20) + Data(#""}"#.utf8)).write(to: huge)
        check(ClaudeSettings.read(huge, place: .user) == nil && mkfifo(pipe.path, 0o600) == 0 && ClaudeSettings.read(pipe, place: .project) == nil,
              "A file far larger than settings, and a pipe in a settings file's place, are not read")
        check(["http://localhost:8000", "http://127.0.0.1:8000/v1", "http://[::1]:8000", "http://0.0.0.0:8000", "http://omlx.localhost:1", "HTTP://LOCALHOST"]
                .allSatisfy(ClaudeSettings.loopback)
              && !["https://api.anthropic.com", "http://127.0.0.1.example.com", "http://localhost.example.com", "localhost:8000", "", "http://10.0.0.2:8000"]
                .contains(where: ClaudeSettings.loopback),
              "An address on this Mac is told by its host, not by its look")
        check(ClaudeSettings.matters("ANTHROPIC_DEFAULT_HAIKU_MODEL") && ClaudeSettings.matters("CLAUDE_CODE_USE_VERTEX")
              && !ClaudeSettings.matters("ANTHROPIC_DEFAULT_HAIKU") && !ClaudeSettings.matters("CLAUDE_CODE_ENABLE_TELEMETRY"),
              "The model variables are known by their shape, and others are left alone")
        check(ClaudeSettings.managed.path == env["SHELLSTAR_CLAUDE_MANAGED_SETTINGS"] && ClaudeSettings.user.path.hasPrefix(temp.path),
              "The checks read an administrator's settings and the person's own from their own folder, never this Mac's")

        // MARK: Where the warning shows

        let overrides = Shared<[ClaudeOverride]>([]), asked = Shared<[String?]>([])
        var services = inert
        services.claudeSettings = { path in asked.update { $0.append(path) }; return overrides.get() }
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        // A project that has had another harness from the start.
        let store = Store(root.appendingPathComponent("config")), other = root.appendingPathComponent("other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try store.assign(other.path, harness: "codex")
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in result }, services: services)
        window.catalog = result
        overrides.set(Array(found.suffix(1)))
        window.reload()
        check(await until { !window.claudeOverrides.isEmpty } && asked.get().last == .some(nil) && window.selected == nil
              && window.requirements.map(\.kind) == [.server, .harness, .models, .settings]
              && window.requirements[3].remedy == .reveal(Array(found.suffix(1))) && !window.requirements[3].met,
              "Get Started lists the person's own settings file among what a chat needs, when it sends Claude Code elsewhere")
        overrides.set(found)
        window.choose(project.path)
        await window.settled()
        check(await until { window.claudeOverrides.count == 4 } && asked.get().last == project.path,
              "The project's details list each file, read again when another project is chosen")
        window.pickHarness("codex")
        await window.settled()
        check(await until { window.claudeOverrides.isEmpty } && window.tool == "codex", "A project that uses another harness has nothing to warn about")
        // Asked of the other project: a read for the first one may still be on its way from before its harness changed.
        window.choose(other.path)
        await window.settled()
        window.reload()
        try await Task.sleep(for: .milliseconds(100))
        check(window.path == other.path && window.tool == "codex" && !asked.get().contains(other.path), "And its folder's settings are not read")
    }
}
