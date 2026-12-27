import SwiftUI
import AppKit

/// The pictures of a long turn whose steps are one line between two texts, with made-up content: SHELLSTAR_RENDER_ONLY=runs
/// Tests/render.sh puts them in build/runs.
extension Tests {
    @MainActor static func renderRuns(_ store: Store) throws {
        _ = NSApplication.shared
        for (end, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for scene in RunsScene.allCases {
                for (width, wide) in [("wide", 680.0), ("narrow", 366)] {
                    let bench = RunsBench(store, scene)
                    bench.play()
                    try runsPicture(bench, "\(scene.rawValue)-\(width)-\(end)", CGSize(width: wide + 2 * ChatColumn.margin, height: scene.height(wide > 400)), NSAppearance(named: name))
                }
            }
        }
    }

    /// The chat as a person has it who looked on: what ran before their eyes stays as it was until they move on.
    @MainActor private static func runsPicture(_ bench: RunsBench, _ name: String, _ size: CGSize, _ appearance: NSAppearance?) throws {
        let window = RunsWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ChatConversationView(state: bench.state, chat: bench.chat, conversation: bench.conversation).frame(width: size.width, height: size.height).environment(\.appearsActive, true))
        window.contentView = host
        func rest() { for _ in 0 ..< 4 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12)); window.displayIfNeeded() } }
        rest()
        bench.look()
        for _ in 0 ..< 2 { rest() }
        // To its end, as after a message.
        bench.conversation.sends += 1
        rest()
        bench.look()
        for _ in 0 ..< 3 { rest() }
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return check(false, "A picture has room") }
        rep.size = size
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/runs")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
        check(bench.conversation.items.count > (bench.scene.short ? 6 : 8), "Drew \(name)")
    }
}

/// A window that says it is in use, so that what is chosen has its colour. It is never on the screen.
private final class RunsWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

enum RunsScene: String, CaseIterable {
    /// The turn has just ended before the person's eyes.
    case ended
    /// The agent works in the browser.
    case working
    /// A line is open, and a command in it.
    case opened
    /// The person has moved on, and opened the turn's work.
    case later
    /// As Claude Code and Codex, with a question on the way.
    case asking
    /// A turn of Claude Code's that reads, makes four files, runs a long command and reads a page: while it reads that, once it is
    /// over with its last step failed, the same with its line open, and with a failure that is the newest, one of three.
    case atWork, over, overOpen, broken
    /// A command runs, and what it prints is open under the line at the foot.
    case printing

    var short: Bool { [.atWork, .over, .overOpen, .broken, .printing].contains(self) }
    func height(_ wide: Bool) -> CGFloat {
        switch self {
        case .ended: wide ? 1_080 : 1_240
        case .working: wide ? 900 : 1_040
        case .opened: wide ? 1_240 : 1_400
        case .later: wide ? 1_020 : 1_180
        case .asking: wide ? 760 : 860
        case .atWork, .broken: 420
        case .over: wide ? 540 : 580
        case .overOpen: wide ? 760 : 800
        case .printing: 640
        }
    }
}

/// A chat of Mistral Vibe's in the coffee store, played through its engine's events.
@MainActor private final class RunsBench {
    let state: PickerState, chat: OpenChat, conversation: ChatSessionController, engine: FakeChatEngine, scene: RunsScene
    private var folder: String { home + "/Sites/coffee-store" }
    private var times: [(id: String, took: TimeInterval)] = []

    init(_ store: Store, _ scene: RunsScene) {
        self.scene = scene
        let fake = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), folder = home + "/Sites/coffee-store"
        state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: Tests.inert, engines: { _, _ in fake })
        let harness = scene == .asking || scene.short ? "claude" : "vibe"
        let engine = FakeChatEngine(harness: harness)
        self.engine = engine
        chat = OpenChat.still(folder: folder, model: Tests.large, tool: harness, mode: .resume, phase: .running, title: "Cart totals")
        conversation = ChatSessionController(harness: harness, folder: folder, model: Tests.large, permission: .ask, session: nil) { _ in engine }
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
    }

    private func spin(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }
    private func turn(_ words: String, _ events: [ChatEvent]) {
        spin { conversation.transcript.openTurn == nil }
        let conversation = conversation, engine = engine
        Task { try? await conversation.send(words) }
        spin { conversation.status == .working }
        let last = "mark-\(words.count)"
        Task { for event in events { await engine.say(event) }; await engine.say(.title(last)) }
        spin { conversation.transcript.title == last }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }

    private func call(_ id: String, _ name: String, _ kind: ChatToolCall.Kind, _ title: String, _ input: [String: Any], took: TimeInterval, output: String = "", failed: Bool = false, runs: Bool = false, names: [String: String] = [:]) -> [ChatEvent] {
        times.append((id, runs ? -took : took))
        let json = String(decoding: (try? JSONSerialization.data(withJSONObject: input, options: [.withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
        return [.toolStarted(id: id, name: name, kind: kind, title: title), .toolInput(id: id, json), .toolUpdated(id: id, ChatToolUpdate(status: .running))]
            + (runs ? [] : [.toolFinished(id: id, output: output, failed: failed)])
    }
    private func shell(_ id: String, _ command: String, took: TimeInterval, output: String = "", failed: Bool = false, runs: Bool = false) -> [ChatEvent] {
        call(id, "bash", .execute, "bash: " + command, ["command": command], took: took, output: output, failed: failed, runs: runs)
    }
    private func thought(_ id: String, _ words: String) -> [ChatEvent] { [.thinkingDelta(id: id, words), .thinking(id: id, text: words, summary: nil)] }
    private func edit(_ id: String, _ path: String, _ removed: [String], _ added: [String]) -> [ChatEvent] {
        let diff = DiffModel(path: folder + "/" + path, hunks: [DiffModel.Hunk(oldStart: 41, newStart: 41, lines: removed.map { .init(kind: .removed, text: $0) } + added.map { .init(kind: .added, text: $0) })])
        return [.toolStarted(id: id, name: "edit", kind: .edit, title: folder + "/" + path), .toolInput(id: id, "{\"path\":\"\(path)\"}"), .toolUpdated(id: id, ChatToolUpdate(diffs: [diff])),
                .toolFinished(id: id, output: "ok", failed: false)]
    }

    /// The owner's turn of 27 December.
    private func playShort() {
        func made(_ number: Int) -> [ChatEvent] {
            var diff = DiffModel(path: folder + "/src/checkout/total\(number).ts", hunks: [DiffModel.Hunk(oldStart: 0, newStart: 1, lines: (1 ... 120).map { .init(kind: .added, text: "export const price\($0) = \($0);") })])
            diff.created = true
            times.append(("w\(number)", 0.6))
            return [.toolStarted(id: "w\(number)", name: "Write", kind: .edit, title: folder + "/src/checkout/total\(number).ts"), .toolInput(id: "w\(number)", "{\"file_path\":\"total\(number).ts\"}"), .toolUpdated(id: "w\(number)", ChatToolUpdate(status: .running)),
                    .toolUpdated(id: "w\(number)", ChatToolUpdate(diffs: [diff])), .toolFinished(id: "w\(number)", output: "ok", failed: false)]
        }
        func read(_ id: String, _ path: String, _ took: TimeInterval) -> [ChatEvent] { call(id, "Read", .read, folder + "/" + path, ["file_path": folder + "/" + path], took: took, output: "a\nb") }
        func bash(_ id: String, _ command: String, _ took: TimeInterval, _ output: String = "", failed: Bool = false, runs: Bool = false) -> [ChatEvent] { call(id, "Bash", .execute, command, ["command": command], took: took, output: output, failed: failed, runs: runs) }
        let page = "\"$SHELLSTAR_BROWSER_HELPER\" text; sleep 14"
        var events = read("r1", "src/cart.ts", 4) + read("r2", "src/checkout/total.ts", 3) + (9 ... 12).flatMap(made)
        switch scene {
        case .printing:
            events += bash("s1", "npm test -- --watch=false", 41, runs: true) + [.toolOutputDelta(id: "s1", (1 ... 30).map { " ✓ src/checkout/total\($0).test.ts (4 tests) \($0 % 7 + 2)ms" }.joined(separator: "\n") + "\n")]
        case .broken:
            events += bash("s1", "npm test -- total9", 6, "Tests  2 failed | 39 passed (41)", failed: true) + bash("s2", "npm run lint", 4, "src/checkout/total9.ts:12:7  'price12' is never used", failed: true)
                + bash("s3", "npm test", 75, " × rounds each line\n   → expected 12.61 to be 12.6\n\n Tests  1 failed | 40 passed (41)", failed: true) + bash("s4", page, 20, runs: true)
        default:
            events += bash("s1", "sleep 75; echo \"41 tests pass\"", 75, "41 tests pass") + bash("s2", page, scene == .atWork ? 11 : 14, "No page is open yet.", runs: scene == .atWork)
            if scene != .atWork {
                events += bash("s3", "sleep 4; exit 1", 4, "Exit code 1", failed: true)
                    + [.text(id: "say", "The total is rounded once now, at the end. Every price is a whole number of cents until then, so that nothing is lost on the way."), .turnEnded(.endTurn, usage: nil)]
            }
        }
        turn("Please go through the shop and mend how its total is counted.", events)
        settle()
    }

    func play() {
        if scene.short { return playShort() }
        let cd = "cd ~/Sites/coffee-store && ", tool = "\"$SHELLSTAR_BROWSER_HELPER\" "
        let failing = " ✓ src/cart.test.ts > adds shipping under €30\n × rounds each line\n   → expected 12.61 to be 12.6\n\n Tests  1 failed | 11 passed (12)"
        let passing = " ✓ src/cart.test.ts (12 tests) 38ms\n\n Tests  12 passed (12)"
        func click(_ ref: String, _ name: String) -> String { "<untrusted-content source=\"localhost:5173/cart\">\nClicked: button \"\(name)\" [\(ref)]\n</untrusted-content>" }
        var first = thought("t0", "The total is off by a cent. Where is it rounded?")
        first += [.text(id: "say-0", "Now checking how the totals are rounded.")]
        // One that failed and was put right by the next: with the turn read later, the closed line says so.
        if scene == .later { first += shell("a0", cd + "npm test -- totals", took: 3, output: "No test files found.", failed: true) }
        first += thought("t1", "Look for every call of round.")
        first += shell("a1", cd + "grep -rn \"round\" src --include=*.ts | head", took: 1, output: "src/cart.ts:44:  return Math.round(total * 100) / 100;\nsrc/lines.ts:18:  return Math.round(line.price * line.count * 100) / 100;")
        first += thought("t2", "Two places. Read both.")
        first += shell("a2", cd + "sed -n 1,80p src/cart.ts", took: 1, output: (1 ... 80).map { "// line \($0)" }.joined(separator: "\n"))
        first += shell("a3", cd + "cat package.json | head -30", took: 1, output: "{\n  \"name\": \"coffee-store\"\n}")
        first += thought("t3", "And what does the page show?")
        first += shell("a4", tool + "click e3317 >/dev/null", took: 2)
        first += shell("a5", tool + "text 2>&1 | tail -20", took: 1, output: "Total €12.61")
        first += shell("a6", tool + "click e3325 | head -16", took: 2, output: click("e3325", "Checkout"))
        first += shell("a7", cd + "npm test -- cart 2>&1 | tail -20", took: 14, output: passing)
        first += thought("t4", "Each line is rounded, and then the sum again.")
        first += [.text(id: "say-1", "The total is rounded twice: once for each line in `src/lines.ts`, and once more in `cartTotal()`. I fix it in one place.")]
        first += edit("e1", "src/cart.ts", ["  const lines = cart.lines.map(lineTotal);", "  const sum = lines.reduce((a, b) => a + b, 0);", "  return Math.round(sum * 100) / 100;"], ["  return cents(cart.lines.reduce((sum, line) => sum + line.price * line.count, 0));"])
        first += shell("b1", cd + "grep -rn \"lineTotal\" src", took: 1, output: "src/lines.ts:17:export function lineTotal(line: Line) {")
        first += shell("b2", cd + "npm run lint", took: 6, output: "No problems.")
        first += shell("b3", cd + "git diff --stat", took: 1, output: " src/cart.ts | 4 +---")
        first += shell("b4", cd + "npm test -- cart 2>&1 | tail -20", took: 13, output: failing, failed: true)
        first += [.text(id: "say-2", "One test expects the old rounding of each line. Checking the page before I change it.")]
        first += shell("c1", tool + "open http://localhost:5173/cart | head -40", took: 3, output: "Opened localhost:5173/cart.")
        first += shell("c2", tool + "click \"Add Ethiopia 250 g\" && " + tool + "click \"Add Filter Papers\"", took: 4, output: "")
        first += shell("c3", tool + "text | grep -i total", took: 1, output: "Total €21.85")
        switch scene {
        case .working:
            first += shell("c4", tool + "click \"Checkout\" --wait_for \"Payment\"", took: 12, runs: true)
            turn("The total in the cart is sometimes a cent too high. Find out why and fix it.", first)
        case .ended, .opened, .later:
            first += shell("c4", tool + "click \"Checkout\" --wait_for \"Payment\"", took: 3, output: click("e3325", "Checkout"))
            first += [.text(id: "say-3", "The page shows €21.85, as the receipt does. I change the test to the new rounding.")]
            first += edit("e2", "src/cart.test.ts", ["  expect(cartTotal(cart)).toBe(12.61);"], ["  expect(cartTotal(cart)).toBe(12.6);"])
            first += shell("d1", cd + "npm test 2>&1 | tail -20", took: 19, output: passing)
            first += [.text(id: "say-4", "Fixed. The total is rounded once, at the end, and all 12 cart tests pass."), .turnEnded(.endTurn, usage: nil)]
            turn("The total in the cart is sometimes a cent too high. Find out why and fix it.", first)
            if scene == .later { turn("Thanks. Is the receipt right too?", [.text(id: "yes", "Yes, it takes the total from `cartTotal()`."), .turnEnded(.endTurn, usage: nil)]) }
        case .asking:
            let reads = ["src/cart.ts", "src/lines.ts", "src/receipt.ts"].enumerated().map { ("r\($0.offset)", $0.element) }
            var events: [ChatEvent] = [.text(id: "say-0", "I read the three files that work out money.")]
            for (id, path) in reads { events += call(id, "Read", .read, folder + "/" + path, ["file_path": folder + "/" + path], took: 1, output: (1 ... 60).map { "\($0)" }.joined(separator: "\n")) }
            events += call("g1", "Grep", .search, "toFixed(2)", ["pattern": "toFixed(2)"], took: 1, output: "src/receipt.ts")
            events += [.text(id: "say-1", "The receipt formats by hand. I split the rest among two agents.")]
            events += [.toolStarted(id: "agent", name: "Task", kind: .other, title: "Find other totals"), .toolUpdated(id: "agent", ChatToolUpdate(status: .running)),
                       .child(of: "agent", .toolStarted(id: "in", name: "Read", kind: .read, title: folder + "/src/report.ts")), .toolFinished(id: "agent", output: "Two more, in `src/report.ts`", failed: false)]
            events += call("h1", "Bash", .execute, "npm test -- receipt", ["command": "npm test -- receipt"], took: 8, output: passing)
            events += call("h2", "Bash", .execute, "npm run lint", ["command": "npm run lint"], took: 5, output: "")
            events += [.toolStarted(id: "h3", name: "Bash", kind: .execute, title: "rm -rf dist && npm run build"), .toolInput(id: "h3", #"{"command":"rm -rf dist && npm run build","description":"Build anew"}"#),
                       .toolUpdated(id: "h3", ChatToolUpdate(status: .pending)), .approval(id: "ask", ChatApproval(tool: "h3", kind: .execute, summary: "Run rm -rf dist && npm run build", detail: "Build anew", options: [.once, .session, .always, .deny]))]
            turn("Do the same for the receipt.", events)
        case .atWork, .over, .overOpen, .broken, .printing: break
        }
        settle()
    }

    /// Times as they would be: the events came all at once.
    private func settle() {
        let clock = conversation.meter.clock
        var now = Date().addingTimeInterval(-600)
        for (id, took) in times {
            now += scene.short ? 0.3 : 3
            if took < 0 { clock.began[id] = Date().addingTimeInterval(took); continue }
            clock.began[id] = now
            clock.took[id] = took
            now += took
        }
        for (id, seconds) in ["t0": 9.0, "t1": 2, "t2": 7, "t3": 3, "t4": 11] { conversation.thought[id] = seconds }
        if let turn = conversation.turns.first?.id { conversation.took[turn] = 214 }
        if conversation.transcript.openTurn != nil { conversation.turnBegan = Date().addingTimeInterval(scene.short ? -103 : -148) }
    }
    /// What is open, once it shows.
    func look() {
        guard let turn = conversation.turns.first?.id else { return }
        if scene == .later { conversation.folds.unfold(turn) } else { conversation.folds.watch(turn) }
        if scene == .opened { openLines() }
        if scene == .overOpen { conversation.folds.run(["r1"], open: true) }
        if scene == .printing, !conversation.folds.shows(ChatPhaseLine.fold("s1"), standard: false) { conversation.folds.flip(ChatPhaseLine.fold("s1")) }
    }
}

private extension RunsBench {
    /// The first line, and a command in it whose row says it shorter.
    func openLines() {
        conversation.folds.run(["a1"], open: true)
        if conversation.folds.chosen["a3"] == nil { conversation.folds.toggle("a3") }
    }
}
