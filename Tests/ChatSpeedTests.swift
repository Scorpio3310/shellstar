import SwiftUI
import AppKit

// MARK: What a word that comes costs

// Counted, not timed: how often something is laid out, coloured or gone through again for a word that a model writes.
// The Mac may be busy while the checks run.

/// Counts the lines a text view lays out.
@MainActor private final class LineCount: NSObject, @preconcurrency NSLayoutManagerDelegate {
    var lines = 0
    func layoutManager(_ layoutManager: NSLayoutManager, shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>, baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer, forGlyphRange glyphRange: NSRange) -> Bool {
        lines += 1
        return false
    }
}

/// Counts how often SwiftUI goes through what it shows.
private final class CountingHost: NSHostingView<AnyView> {
    var layouts = 0
    override func layout() { layouts += 1; super.layout() }
}

/// Counts how often the column has something new to show.
@MainActor private final class ShownCount {
    var shown = 0
    func watch(_ conversation: ChatSessionController) {
        withObservationTracking { _ = conversation.transcript.turns } onChange: {
            Task { @MainActor in
                self.shown += 1
                self.watch(conversation)
            }
        }
    }
}

extension Tests {
    /// Part of SHELLSTAR_TEST_ONLY=chatmodel.
    @MainActor static func chatSpeed(_ root: URL) async throws {
        try await chatSpeedCode()
        try await chatSpeedMarks()
        chatSpeedBlocks()
        try await chatSpeedCards(root)
        try await chatSpeedProse()
        try await chatSpeedPieces()
    }

    /// A view in a window that never shows, and the window, to be closed.
    @MainActor private static func stage(_ view: some View, width: CGFloat = 700, height: CGFloat = 500) -> (CountingHost, NSWindow) {
        let host = CountingHost(rootView: AnyView(view))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        return (host, window)
    }
    @MainActor private static func close(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }
    @MainActor private static func within<Kind: NSView>(_ view: NSView, _ kind: Kind.Type) -> [Kind] {
        ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { within($0, kind) }
    }

    // MARK: A code block

    @MainActor private static func chatSpeedCode() async throws {
        let line = "    let total = items.filter { $0.isPaid }.map(\\.price).reduce(0, +) // \"sum\" 42\n"
        func message(_ code: String, ended: Bool = false) -> String { "Here it is:\n\n```swift\n" + code + (ended ? "\n```\n" : "") }
        var code = String(repeating: line, count: 400)
        let (host, window) = stage(ChatMarkdownView(text: message(code), streaming: true).frame(width: 640))
        defer { close(window) }
        guard let view = within(host, ChatCodeTextView.self).first else { return check(false, "A code block is drawn by a text view") }
        let count = LineCount()
        view.layoutManager?.delegate = count
        for word in 0 ..< 40 {
            code += word % 8 == 7 ? "word\(word)\n" : "word\(word) "
            host.rootView = AnyView(ChatMarkdownView(text: message(code), streaming: true).frame(width: 640))
            host.layoutSubtreeIfNeeded()
        }
        check(within(host, ChatCodeTextView.self).first === view && view.string.trimmingCharacters(in: .newlines) == code.trimmingCharacters(in: .newlines),
              "The words that come go into the same text view: …\(view.string.suffix(30))")
        check(count.lines > 0 && count.lines <= 40 * 4,
              "A word that comes at the end of a block of 400 lines lays out its own line, not the block: \(count.lines) lines for 40 words")

        // A selection stays while more comes, and what is copied is the code alone.
        let chosen = (view.string as NSString).range(of: "items.filter { $0.isPaid }.map(\\.price).reduce(0, +) // \"sum\" 42\n    let total")
        view.setSelectedRange(chosen)
        code += "\nlet last = 1"
        host.rootView = AnyView(ChatMarkdownView(text: message(code, ended: true)).frame(width: 640))
        host.layoutSubtreeIfNeeded()
        let board = NSPasteboard(name: NSPasteboard.Name("shellstar-checks-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        let copied = view.writeSelection(to: board, types: view.writablePasteboardTypes)
        check(view.selectedRange() == chosen && copied && board.string(forType: .string) == (view.string as NSString).substring(with: chosen)
              && board.data(forType: .rtf) == nil,
              "A selection across lines outlives the words that come, and is copied without colours: \(view.selectedRange()), \(board.types ?? [])")

        // What was put together word by word is what the whole is at once.
        let (whole, other) = stage(ChatMarkdownView(text: message(code, ended: true)).frame(width: 640))
        defer { close(other) }
        let made = within(whole, ChatCodeTextView.self).first
        check(made?.textStorage?.isEqual(to: view.textStorage!) == true && made?.fitting() == view.fitting(),
              "A block that came word by word looks as one that came whole: \(String(describing: made?.fitting())), \(String(describing: view.fitting()))")
    }

    // MARK: The marks of something at work

    @MainActor private static func chatSpeedMarks() async throws {
        // The Mac as it is for most people, whatever this one is set to; and then as each check says.
        let (rests, sees) = (MotionWatch.still, MotionWatch.seen)
        defer { (MotionWatch.still, MotionWatch.seen) = (rests, sees) }
        var (quiet, shown) = (false, true)
        MotionWatch.still = { quiet }
        MotionWatch.seen = { _ in shown }
        let (host, window) = stage(HStack { Image(systemName: "sparkle").breathing(still: false); Text("Writing · 0:12") })
        defer { close(window) }
        try await Task.sleep(for: .milliseconds(300))
        host.layouts = 0
        try await Task.sleep(for: .milliseconds(1_000))
        let mark = within(host, BreathingView.self).first
        var fade: CAKeyframeAnimation? { mark?.layer?.animation(forKey: BreathingView.name) as? CAKeyframeAnimation }
        check(host.layouts <= 3, "A mark that breathes draws nothing of the window again, frame by frame: \(host.layouts) layouts in a second")
        let depths = fade?.values as? [Double] ?? []
        check(fade?.keyPath == "opacity" && fade?.repeatCount == .infinity && depths.max() == 1 && abs((depths.min() ?? 1) - 0.3) < 0.001 && fade?.duration == 2, "It does breathe, for as long as it shows")
        check(fade?.calculationMode == .discrete && depths.count <= 24 && fade?.keyTimes?.count == depths.count + 1 && zip(depths, depths.dropFirst()).allSatisfy { abs($0 - $1) < 0.12 },
              "in few small steps, so that the window isn't drawn at every frame: \(depths.count) in two seconds")
        for (name, set) in [("With Reduce Motion or in Low Power Mode", { quiet = $0 }), ("In a window that nobody sees", { shown = !$0 }), ("Behind a sidebar that is hidden", { host.isHidden = $0 })] as [(String, (Bool) -> Void)] {
            set(true)
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            try await Task.sleep(for: .milliseconds(60))
            let none = fade == nil
            set(false)
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            try await Task.sleep(for: .milliseconds(60))
            check(none && fade != nil, "\(name) the mark is still and nothing runs; after it, it breathes")
        }
        let chat = OpenChat.still(folder: "/tmp", model: large, tool: "claude", mode: .resume, phase: .running, activity: .working)
        let (row, side) = stage(SidebarMark(chat: chat))
        defer { close(side) }
        try await Task.sleep(for: .milliseconds(300))
        row.layouts = 0
        try await Task.sleep(for: .milliseconds(1_000))
        check(SidebarMood.of(chat) == .working && row.layouts <= 3, "Nor does the sidebar's mark of a chat at work: \(row.layouts) layouts in a second")
        // The light over the words of what goes on.
        let (lit, under) = stage(ChatLit(key: "Running npm test") { Text("Running npm test") }.frame(width: 300, alignment: .leading))
        defer { close(under) }
        try await Task.sleep(for: .milliseconds(300))
        lit.layouts = 0
        try await Task.sleep(for: .milliseconds(1_000))
        guard let light = within(lit, ChatLightView.self).first else { return check(false, "The words have a light") }
        check(light.shines && !light.isHidden && lit.layouts <= 2 && light.drawn == 1, "A light comes by itself, and draws nothing of the window again: \(lit.layouts) layouts in a second, \(light.drawn) times the words")
        light.pass()
        let go = light.layer?.mask?.animation(forKey: ChatLightView.name) as? CAKeyframeAnimation, places = go?.values?.count ?? 0
        check(go?.calculationMode == .discrete && go?.repeatCount == 0 && (12 ... 25).contains(places) && Double(places) / (go?.duration ?? 1) <= 15 && (go?.duration ?? 9) < ChatLightView.period / 2,
              "One light takes few places and ends; most of the time there is none: \(places) in \(go?.duration ?? 0) of \(ChatLightView.period) s")
        check([20, 330, 5_000].map { ChatLightView.way($0) } == [1.1, 1.1, 2], "A short word has no flash, and a long line no crawl")
        for (name, change) in [("With Reduce Motion or in Low Power Mode", { quiet = true }), ("In a window that nobody sees", { quiet = false; shown = false })] as [(String, () -> Void)] {
            change()
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            try await Task.sleep(for: .milliseconds(60))
            check(!light.shines && light.isHidden, "\(name) there is no light and nothing runs")
        }
        shown = true
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: under)
        try await Task.sleep(for: .milliseconds(60))
        check(light.shines, "Seen again, it goes on")
        let (still, last) = stage(Image(systemName: "sparkle").breathing(still: true))
        defer { close(last) }
        check(within(still, BreathingView.self).isEmpty, "With Reduce Motion the mark stays still")
    }

    // MARK: A long conversation

    private static func talk(_ turns: Int) -> [ChatTurn] {
        (0 ..< turns).map { number in
            ChatTurn(id: "turn-\(number)", items: [
                ChatItem(id: "user-\(number)", content: .user(ChatUserMessage(text: "Question \(number)"))),
                ChatItem(id: "reply-\(number)", content: .assistant(ChatText(text: "Answer \(number)", streaming: false))),
            ], stop: .endTurn)
        }
    }

    @MainActor private static func chatSpeedBlocks() {
        let kept = ChatBlock.Kept()
        var turns = talk(50)
        turns.append(ChatTurn(id: "open", items: [ChatItem(id: "live", content: .assistant(ChatText(text: "", streaming: true)))]))
        var same = true
        for word in 0 ..< 100 {
            turns[50].items[0].content = .assistant(ChatText(text: String(repeating: "word ", count: word + 1), streaming: true))
            same = same && ChatBlock.placed(turns, folder: "/p", kept: kept) == ChatBlock.placed(turns, folder: "/p")
        }
        check(same && kept.made == 50 + 100, "The blocks of finished turns are made once, not again at every word: \(kept.made) turns gone through for 100 words after 50 turns")
        turns[3].items[1].content = .assistant(ChatText(text: "Another answer", streaming: false))
        let changed = ChatBlock.placed(turns, folder: "/p", kept: kept)
        check(changed == ChatBlock.placed(turns, folder: "/p") && kept.made == 152, "A finished turn that is not as it was is made again: \(kept.made)")
        check(ChatBlock.placed(Array(turns.prefix(2)), folder: "/p", kept: kept).map(\.turn) == ["turn-0", "turn-0", "turn-0", "turn-1", "turn-1", "turn-1"],
              "Turns that are gone leave nothing behind")
        _ = ChatBlock.placed(turns, folder: "/p", reverted: ["x"], kept: kept)
        let before = kept.made
        _ = ChatBlock.placed(turns, folder: "/p", reverted: ["x", "y"], kept: kept)
        check(kept.made == before + 51, "A part taken back has them all made again")
        // What a turn's command changed is known a moment after its end, when its blocks are kept already.
        let whole = kept.made, card = ChatBlock.placed(turns, folder: "/p", reverted: ["x", "y"], undoable: ["turn-2"], kept: kept)
        check(card.contains { if case .changes("turn-2", _) = $0.block { true } else { false } } && kept.made == whole + 2,
              "A turn that can be undone since has its card, and is alone made again: \(kept.made - whole)")
        // Turns with their work folded, as all but the newest are, cost a word nothing more.
        func call(_ id: String) -> ChatItem { ChatItem(id: id, content: .tool(ChatToolCall(name: "Read", kind: .read, title: "/p/a.ts", status: .done))) }
        for turn in turns.indices.dropLast() { turns[turn].items.insert(contentsOf: (0 ..< 8).map { call("call-\(turn)-\($0)") }, at: 1) }
        let folding = ChatBlock.Kept()
        var column: [ChatBlock.Placed] = []
        for word in 0 ..< 100 {
            turns[50].items[0].content = .assistant(ChatText(text: String(repeating: "word ", count: word + 1), streaming: true))
            column = ChatBlock.placed(turns, folder: "/p", kept: folding) { _ in .folded }
        }
        check(folding.made == 50 + 100 && column.count { if case .work = $0.block { true } else { false } } == 50 && column.count == 50 * 4 + 1,
              "Fifty turns with their work folded are folded once: \(folding.made), \(column.count)")
        chatSpeedFind()
    }

    /// Find open while the model writes.
    @MainActor private static func chatSpeedFind() {
        let kept = ChatFinding.Kept()
        var blocks = ChatBlock.of(talk(50)), same = true
        let count = blocks.count
        for word in 0 ..< 100 {
            let live = ChatText(text: String(repeating: "Answer ", count: word + 1), streaming: true)
            let now = blocks + [.text(ChatItem(id: "live", content: .assistant(live)), live)]
            same = same && ChatFinding.matches(now, "answer", kept: kept) == ChatFinding.matches(now, "answer")
        }
        check(same && kept.made == count + 100, "Find goes through what is written, not through what was: \(kept.made) blocks gone through for 100 words after \(count) blocks")
        blocks.removeLast()
        check(ChatFinding.matches(blocks, "question", kept: kept).count == 50, "Other words are looked for everywhere")
    }

    @MainActor private static func chatSpeedCards(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("chat-speed")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let fake = FakeChatEngine(), folder = "/tmp/coffee-store"
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: nil) { _ in fake }
        try await conversation.send("Go on")
        await fake.say(.textDelta(id: "reply", "One"))
        _ = await waits { conversation.transcript.item("reply") != nil }
        let diff = DiffModel(path: folder + "/src/cart.ts", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [
            DiffModel.Line(kind: .removed, text: "a"), DiffModel.Line(kind: .added, text: "b")])])
        // Every kind of line: a command the person allowed, one that failed and is open, and an agent with its steps.
        var failed = ChatToolCall(name: "Bash", kind: .execute, title: "npm test", status: .failed)
        failed.output = "boom"
        let calls = [ChatItem(id: "bash", content: .tool(ChatToolCall(name: "Bash", kind: .execute, title: "npm test", status: .done))),
                     ChatItem(id: "ask", content: .approval(ChatApproval(tool: "bash", kind: .execute, summary: "npm test", resolution: .chosen(.always)))),
                     ChatItem(id: "agent", content: .tool(ChatToolCall(name: "Task", kind: .other, title: "Look", status: .done))),
                     ChatItem(id: "inner", content: .tool(ChatToolCall(name: "Read", kind: .read, title: "a.ts", status: .done)), parent: "agent"),
                     ChatItem(id: "failed", content: .tool(failed))]
        let (host, window) = stage(VStack {
            ChatWorkLine(conversation: conversation, turn: "before", work: ChatWork(steps: 8, failed: 1), open: false)
            ChatToolGroup(conversation: conversation, items: calls, live: true)
            ChatChangesCard(state: state, conversation: conversation, turn: "1", files: [diff], busy: true)
        })
        defer { close(window) }
        try await Task.sleep(for: .milliseconds(300))
        host.layouts = 0
        for word in 0 ..< 20 {
            await fake.say(.textDelta(id: "reply", " word\(word)"))
            try await Task.sleep(for: .milliseconds(10))
        }
        let came = await waits { if case .assistant(let text)? = conversation.transcript.item("reply")?.content { text.text.hasSuffix("word19") } else { false } }
        host.layoutSubtreeIfNeeded()
        check(came && host.layouts <= 2, "The cards of what is over are not gone through again as words come: \(host.layouts) layouts for 20 words")
        await conversation.end()
    }

    // MARK: Words that stream in

    @MainActor private static func chatSpeedProse() async throws {
        let story = (0 ..< 40).map { "word\($0)" }.joined(separator: " ")
        var words = "## A plan\n\n" + (0 ..< 40).map { _ in "- " + story + "\n" }.joined() + "\n> A quote\n\n" + String(repeating: story + "\n\n", count: 20)
        let (host, window) = stage(ChatMarkdownView(text: words, streaming: true).frame(width: 640))
        defer { close(window) }
        guard let view = within(host, ChatProseTextView.self).first else { return check(false, "Running text is drawn by a text view") }
        let count = LineCount()
        view.layoutManager?.delegate = count
        for word in 0 ..< 60 {
            words += word % 20 == 19 ? "end\(word).\n\n" : "more\(word) "
            host.rootView = AnyView(ChatMarkdownView(text: words, streaming: true).frame(width: 640))
            host.layoutSubtreeIfNeeded()
        }
        check(count.lines > 0 && count.lines <= 60 * 12, "A word that comes after 60 paragraphs lays out the last ones, not all: \(count.lines) lines for 60 words")
        let (whole, other) = stage(ChatMarkdownView(text: words, streaming: true).frame(width: 640))
        defer { close(other) }
        let made = within(whole, ChatProseTextView.self).first
        check(made?.string == view.string && made?.frame.size == view.frame.size,
              "Text that came word by word is as high as text that came whole: \(String(describing: made?.frame.size)), \(view.frame.size)")
    }

    @MainActor private static func chatSpeedPieces() async throws {
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/tmp/coffee-store", model: large, session: nil) { _ in fake }
        try await conversation.send("Go on")
        _ = await waits { conversation.running }
        let count = ShownCount()
        await fake.say(.textDelta(id: "reply", "0"))
        _ = await waits { conversation.transcript.item("reply") != nil }
        count.watch(conversation)
        let clock = ContinuousClock(), start = clock.now
        for word in 1 ... 200 { await fake.say(.textDelta(id: "reply", " \(word)")) }
        await fake.say(.toolStarted(id: "bash", name: "Bash", kind: .execute, title: "npm test"))
        let came = await waits { conversation.transcript.item("bash") != nil }
        let spent = clock.now - start, most = Int(spent / ChatSessionController.pace) + 4
        var text = ""
        if case .assistant(let said)? = conversation.transcript.item("reply")?.content { text = said.text }
        check(came && text == (0 ... 200).map(String.init).joined(separator: " "), "Pieces that come fast are all shown, in their order, before what comes after them")
        check(count.shown <= most && count.shown < 200, "They are shown together, 25 times a second at most: \(count.shown) times for 200 pieces in \(spent)")
        await conversation.end()
    }

    @MainActor private static func waits(_ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
}
