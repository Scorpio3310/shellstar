import SwiftUI
import AppKit

// MARK: The reading column, scrolled through

// On macOS 26 the column hung for good as a person scrolled up: SwiftUI's lazy stack went round between two guesses at its
// length (see ChatRows.swift). So here chats of many shapes are scrolled through, each step under a limit, and what made it
// go round is looked at itself: with every row measured once, the column is as long at each of its places.

/// Watches the main thread from another one: work that never comes back can only be ended from outside. It says where it
/// was and ends the program, as a failed check does.
private final class ScrollWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var since = Date(), worked: TimeInterval = 0, place = "", over = false
    private let limit: TimeInterval, main = pthread_mach_thread_np(pthread_self())

    /// `limit`: how long the main thread itself may work without coming round. A Mac that builds ten things beside it gives it a part
    /// of each second, and that is no fault of the column's. What stands still without working is ended after twelve times that.
    init(limit: TimeInterval) {
        self.limit = limit
        worked = work
        Thread.detachNewThread { [self] in
            while true {
                Thread.sleep(forTimeInterval: 0.25)
                lock.lock()
                let (began, before, at, done) = (since, worked, place, over)
                lock.unlock()
                if done { return }
                let time = Date().timeIntervalSince(began), own = work - before
                guard own > limit || time > limit * 12 else { continue }
                print("FAILED: The column comes to rest: \(at), and not within \(Int(limit)) seconds of its own work: \(Int(own)) in \(Int(time))")
                fflush(stdout)
                _exit(1)
            }
        }
    }
    /// How long the main thread has worked since the program began.
    private var work: TimeInterval {
        var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let told = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(main, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) } }
        guard told == KERN_SUCCESS else { return Date().timeIntervalSinceReferenceDate }
        return TimeInterval(info.user_time.seconds + info.system_time.seconds) + TimeInterval(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    }
    func at(_ now: String) { let work = work; lock.lock(); (since, worked, place) = (Date(), work, now); lock.unlock() }
    /// The main thread came round.
    func alive() { let work = work; lock.lock(); (since, worked) = (Date(), work); lock.unlock() }
    func done() { lock.lock(); over = true; lock.unlock() }
}

/// Whether the side pane is open beside a chat, as the app's own split has it.
@MainActor @Observable private final class Beside { var open = false }
private struct BesideView: View {
    let beside: Beside, state: PickerState, chat: OpenChat, conversation: ChatSessionController
    var body: some View {
        BrowserSplitView(open: beside.open) { ChatConversationView(state: state, chat: chat, conversation: conversation) } pane: { Color.clear }
    }
}

/// A chat in a window that is never shown, and its column.
@MainActor private final class ScrolledChat {
    let beside = Beside()
    let name: String, state: PickerState, chat: OpenChat, fake = FakeChatEngine(), window: NSWindow, watch: ScrollWatch
    private(set) var conversation: ChatSessionController
    private(set) var column: NSScrollView!
    /// How long the column has been.
    var lengths: Set<CGFloat> = []

    init(_ root: URL, _ name: String, _ turns: [ChatTurn], size: CGSize, watch: ScrollWatch) async throws {
        self.name = "\(name) in \(Int(size.width)) by \(Int(size.height))"
        self.watch = watch
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), folder = "/tmp/coffee-store"
        state = PickerState(store: Store(root.appendingPathComponent("scrolling")), handoff: { _ in }, chats: { _ in [] },
                            fetch: { _, _ in Catalog(state: .timeout) }, services: Tests.inert, engines: { _, _ in engine })
        chat = OpenChat.still(folder: folder, model: Tests.large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        let fake = fake
        conversation = ChatSessionController(harness: "claude", folder: folder, model: Tests.large, session: nil) { _ in fake }
        chat.enterChat(conversation, resting: true)
        conversation.load(ChatHistory(turns: turns))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BesideView(beside: beside, state: state, chat: chat, conversation: conversation))
        watch.at(self.name + ", as it opens")
        for _ in 0 ..< 60 {
            try await rest(10)
            column = views(ChatScrollWatch.Finder.self).first?.enclosingScrollView
            if let column, column.documentView!.frame.height > size.height / 2 { break }
        }
        Tests.check(column != nil, "The column is there")
        // For as long as it holds the turn it opened at.
        try await rest(650)
    }
    func close() async {
        window.contentView = nil
        window.close()
        await conversation.end()
    }
    /// The same chat, shown anew.
    func again() async throws {
        window.contentView = nil
        try await Task.sleep(for: .milliseconds(20))
        window.contentView = NSHostingView(rootView: BesideView(beside: beside, state: state, chat: chat, conversation: conversation))
        for _ in 0 ..< 60 {
            try await rest(10)
            column = views(ChatScrollWatch.Finder.self).first?.enclosingScrollView
            if let column, column.documentView!.frame.height > 300 { break }
        }
        try await rest(900)
        try await rest(100)
    }
    /// The chat went to its terminal and is back: another conversation with what this one left, and its column.
    /// `seen`: the end of its last reply was in view before.
    func back(harness: String, _ engine: any ChatEngine, seen: Bool = true) async throws {
        var left = ChatLeft(of: conversation, session: "back", stood: conversation.rows.place)
        if !seen { left.endSeen = nil }
        window.contentView = nil
        _ = chat.leaveChat()
        try await Task.sleep(for: .milliseconds(20))
        conversation = ChatSessionController(harness: harness, folder: chat.folder, model: Tests.large, session: "back") { _ in engine }
        conversation.keep(left)
        chat.enterChat(conversation, resting: true)
        window.contentView = NSHostingView(rootView: BesideView(beside: beside, state: state, chat: chat, conversation: conversation))
        for _ in 0 ..< 60 {
            try await rest(5)
            column = views(ChatScrollWatch.Finder.self).first?.enclosingScrollView
            if let column, column.documentView!.frame.height > 300 { break }
        }
        for _ in 0 ..< 6 { try await rest(10) }
    }
    func rest(_ milliseconds: Int = 2) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
        window.contentView?.layoutSubtreeIfNeeded()
        watch.alive()
    }
    func views<Kind: NSView>(_ kind: Kind.Type) -> [Kind] {
        func within(_ view: NSView) -> [Kind] { ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap(within) }
        return within(window.contentView!)
    }

    var end: ChatScrollEnd { ChatScrollEnd(column) }
    var length: CGFloat { column.documentView!.frame.height }
    /// The last place the column can be scrolled to, and the first.
    var most: CGFloat { max(least, end.length - end.room) }
    var least: CGFloat { -end.top }

    /// As a wheel moves it.
    func go(_ offset: CGFloat, rest wait: Int = 2) async throws {
        watch.at("\(name), \(Int(end.offset)) to \(Int(offset)) of \(Int(length))")
        column.contentView.scroll(to: NSPoint(x: 0, y: min(max(least, offset), most)))
        column.reflectScrolledClipView(column.contentView)
        try await rest(wait)
        lengths.insert(length)
    }
    /// To its end, however long it turns out to be on the way.
    func toEnd() async throws {
        for _ in 0 ..< 8 where abs(end.gap) > 0.5 { try await go(most, rest: 8) }
    }
    func through(_ step: CGFloat, up: Bool) async throws {
        while up ? end.offset > least + 0.5 : end.gap > 0.5 { try await go(end.offset + (up ? -step : step)) }
    }
}

extension Tests {
    /// Part of SHELLSTAR_TEST_ONLY=chatmodel, and all of SHELLSTAR_TEST_ONLY=scrolling.
    @MainActor static func chatScrolling(_ root: URL) async throws {
        chatRowTable()
        let watch = ScrollWatch(limit: 10)
        defer { watch.done() }
        try await chatScrollShapes(root, watch)
        try await chatScrollRead(root, watch)
        try await chatScrollOpened(root, watch)
        try await chatScrollBack(root, watch)
        try await chatScrollRuns(root, watch)
        try await chatScrollLong(root, watch)
        try await chatScrollBeside(root, watch)
        try await chatScrollAsked(root, watch)
        try await chatScrollNet(watch)
        try await chatScrollOthers(watch)
    }

    // MARK: Conversations

    private static func talk(_ turns: Int, ends: (Int) -> ChatTurn.Stop = { _ in .endTurn }, _ events: (Int) -> [ChatEvent]) -> [ChatTurn] {
        var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/tmp/coffee-store", model: large, permission: .ask))
        for turn in 0 ..< turns {
            chat.apply(.turnStarted(id: "turn-\(turn)"))
            for event in events(turn) { chat.apply(event) }
            chat.apply(.turnEnded(ends(turn), usage: nil))
        }
        return chat.turns
    }
    private static func change(_ path: String, _ lines: Int = 1) -> DiffModel {
        DiffModel(path: "/tmp/coffee-store/" + path, hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: (0 ..< lines).flatMap {
            [DiffModel.Line(kind: .removed, text: "canned line \($0)"), DiffModel.Line(kind: .added, text: "edited line \($0)")]
        })])
    }
    private static func call(_ id: String, _ kind: ChatToolCall.Kind, _ title: String, output: String = "", failed: Bool = false, diffs: [DiffModel] = []) -> [ChatEvent] {
        [.toolStarted(id: id, name: kind == .edit ? "Edit" : kind == .read ? "Read" : "Bash", kind: kind, title: title),
         .toolInput(id: id, kind == .execute ? "{\"command\":\"\(title)\"}" : "{\"file_path\":\"\(title)\"}")]
            + (diffs.isEmpty ? [] : [.toolUpdated(id: id, ChatToolUpdate(diffs: diffs))]) + [.toolFinished(id: id, output: output, failed: failed)]
    }
    /// The seven turns of the chat that hung.
    private static let hung: [ChatTurn] = {
        let probe = "umask; ls -l src/total.js link-to-readme; touch umask-probe.txt; ls -l umask-probe.txt"
        let asked = ["", "What did I undo?", "sh /someone/run/make.sh", probe, "sleep 14; echo agent >> README.md", "sleep 14; echo agent >> README.md", "sleep 20; echo agent >> README.md"]
        return talk(7) { turn in
            switch turn {
            case 0: return [.user(id: "u0", ChatUserMessage(text: "[edit edit-me.txt]"))] + call("read", .read, "/tmp/coffee-store/edit-me.txt", output: "one\ncanned line\nthree")
                + call("edit", .edit, "/tmp/coffee-store/edit-me.txt", diffs: [change("edit-me.txt")])
                + [.text(id: "a0", "Edit said: The file edit-me.txt has been updated successfully. (file state is current in your context — no need to Read it back)")]
            case 1: return [.user(id: "u1", ChatUserMessage(text: asked[1])), .text(id: "a1", "Hello from the canned model.")]
            default: return [.user(id: "u\(turn)", ChatUserMessage(text: "[run \(asked[turn])]")), .text(id: "b\(turn)", "I will run a command.")]
                + call("run\(turn)", .execute, asked[turn], output: "done")
                + [.text(id: "a\(turn)", turn == 3 ? "The command printed: 077\nlrwx------  1 someone  staff    9 Dec 22 05:26 link-to-readme -> README.md\n-rw"
                         : "The command printed: (Bash completed with no output)")]
                + (turn == 2 ? [.turnDiff((1 ... 7).map { change("made/file-\($0).txt") })] : [])
            }
        }
    }()
    /// A picture of the person's.
    private static let picture: String = {
        let file = fm.temporaryDirectory.appendingPathComponent("scrolled-\(UUID().uuidString).png")
        let drawn = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        memset(drawn.bitmapData!, 190, drawn.bytesPerRow * 400)
        try? drawn.representation(using: .png, properties: [:])?.write(to: file)
        return file.path
    }()
    /// Every kind of row there is, long and short ones mixed.
    private static func kinds(_ turns: Int) -> [ChatTurn] {
        let words = "The totals are put together in one place now, and rounded once, where they are shown, so that a cart of many lines adds up."
        let page = "# What changed\n\n" + words + "\n\n- one\n- two, `src/total.js`\n- three\n\n> " + words
            + "\n\n| File | Lines |\n| --- | ---: |\n| `src/total.js` | 12 |\n| `src/server.js` | 3 |\n\n```swift\nlet total = items.map(\\.price).reduce(0, +)\nprint(total)\n```\n\n" + words
        return talk(turns, ends: { $0 % 16 == 7 ? .error("The program stopped: " + words) : $0 % 16 == 15 ? .maxTokens : .endTurn }) { turn in
            let id = "\(turn)"
            var said: [ChatEvent] = [.user(id: "u" + id, ChatUserMessage(text: turn % 4 == 1 ? String(repeating: words + "\n\n", count: 5) : "Question \(turn)",
                                                                         attachments: turn % 8 == 6 ? [ChatAttachment(path: picture, kind: .image), ChatAttachment(path: "/someone/notes.md", kind: .file)] : []))]
            switch turn % 8 {
            case 0: said += [.text(id: "a" + id, page)]
            case 1: said += call("c" + id, .execute, "npm test", output: (1 ... 40).map { "line \($0) of what it printed" }.joined(separator: "\n"), failed: true) + [.text(id: "a" + id, words)]
            case 2: said += [.thinking(id: "t" + id, text: String(repeating: words + " ", count: 6), summary: nil)] + call("c" + id, .read, "/tmp/coffee-store/src/total.js", output: "x") + [.text(id: "a" + id, "Yes.")]
            case 3: said += (0 ..< 8).flatMap { call("r\($0)-" + id, .execute, "swift build --step \($0)", output: "done") } + call("c" + id, .edit, "/tmp/coffee-store/src/total.js", diffs: [change("src/total.js", 9)])
                + call("d" + id, .edit, "/tmp/coffee-store/src/server.js", diffs: [change("src/server.js", 2)]) + [.text(id: "a" + id, words)]
            case 4: said += [.plan(id: "p" + id, [ChatTodo(text: "Read the notes", status: .done), ChatTodo(text: "Write the summary", status: .pending)]), .text(id: "a" + id, String(repeating: words + "\n\n", count: 12))]
            case 5: said += [.question(id: "q" + id, ChatQuestion(parts: [ChatQuestion.Part(text: "Which one?", choices: [ChatQuestion.Choice(label: "This"), ChatQuestion.Choice(label: "That")])])),
                             .questionResolved(id: "q" + id, .answered([["This"]])), .text(id: "a" + id, "This one, then.")]
            case 6: said += [.compaction(id: "m" + id, ChatCompaction(automatic: false, before: nil, done: true)), .text(id: "a" + id, words)]
            default: said += [.notice(id: "n" + id, ChatNote(level: .warning, text: words)), .thinking(id: "t" + id, text: words, summary: "**A plan**\n\n" + words)]
                + call("e" + id, .execute, "rm -r build", output: "gone") + [.approval(id: "k" + id, ChatApproval(tool: "f" + id, kind: .execute, summary: "Run make", options: [.once, .deny])),
                                                                            .approvalResolved(id: "k" + id, .chosen(.deny)), .text(id: "a" + id, "Done.")]
            }
            return said
        }
    }

    // MARK: Through every place

    @MainActor private static func chatScrollShapes(_ root: URL, _ watch: ScrollWatch) async throws {
        // The window that hung, its column as wide and as tall; the least window beside an open pane; and heights a few points apart, as the place where
        // the rows end in view decides it.
        var sizes: [CGSize] = [CGSize(width: 824, height: 685), CGSize(width: 500, height: 520)]
        sizes += stride(from: 600, through: 720, by: 24).map { CGSize(width: 824, height: CGFloat($0)) }
        for (name, turns) in [("The chat that hung", hung), ("A chat of every kind of row", kinds(16))] {
            var off: [String] = []
            for (number, size) in sizes.enumerated() where number < 4 || turns.count < 10 {
                let open = try await ScrolledChat(root, name, turns, size: size, watch: watch)
                try await open.go(open.least)
                try await open.through(size.height * 0.8, up: false)
                try await open.toEnd()
                // Every row has been in view.
                let length = open.length
                open.lengths = []
                open.conversation.rows.heights.again = []
                // What a wheel did there: up by 69 points, and then by 602 in one go.
                try await open.go(open.most - 69)
                try await open.go(open.end.offset - 602)
                try await open.through(37, up: true)
                try await open.through(211, up: false)
                for part in [0.4, 0.7, 0.1, 0.55, 0.9, 0.25] {
                    try await open.go(open.most * part)
                    try await open.toEnd()
                }
                let again = open.conversation.rows.heights.again
                if open.lengths.contains(where: { abs($0 - length) > 0.01 }) || !again.isEmpty {
                    off.append("\(open.name): \(length), and then \(open.lengths.sorted().prefix(6)); \(again.prefix(6))")
                }
                await open.close()
            }
            check(off.isEmpty, "\(name) is as long wherever it is scrolled to, once its rows have been seen: \(off.first ?? "")")
        }
    }

    // MARK: To the terminal and back

    /// Back from its terminal the column stands where the person was, and stays there as the records are read and as the harness has
    /// said the conversation again, each under ids of their own. Where they wrote on in the terminal it goes to the newest.
    @MainActor private static func chatScrollBack(_ root: URL, _ watch: ScrollWatch) async throws {
        let words = "The totals are put together in one place now, and rounded once, where they are shown, so that a cart of many lines adds up."
        func events(_ tag: String, _ turn: Int) -> [ChatEvent] {
            [.user(id: "\(tag)u\(turn)", ChatUserMessage(text: "Question \(turn)"))] + (0 ..< turn % 4).flatMap { call("\(tag)c\(turn)-\($0)", .execute, "npm test \($0)", output: "done") }
                + [.text(id: "\(tag)a\(turn)", String(repeating: words + "\n\n", count: 1 + turn % 3))]
        }
        func turns(_ tag: String, _ count: Int) -> [ChatTurn] {
            talk(count) { events(tag, $0) }.map { ChatTurn(id: tag + $0.id, items: $0.items, stop: $0.stop) }
        }
        func said(_ tag: String, _ count: Int) -> [ChatEvent] {
            (0 ..< count).flatMap { [.turnStarted(id: "\(tag)turn-\($0)")] + events(tag, $0) + [.turnEnded(.endTurn, usage: nil)] }
        }
        for part in [0.45, 0, 1.0] {
            let open = try await ScrolledChat(root, "A chat that goes to its terminal", turns("", 24), size: CGSize(width: 824, height: 640), watch: watch)
            try await open.toEnd()
            try await open.go(open.least)
            try await open.through(300, up: false)
            if part < 1 { try await open.go(open.least + (open.most - open.least) * part, rest: 40) } else { try await open.toEnd() }
            let place = open.end.offset, length = open.length, pinned = open.conversation.rows.place == .end
            check(pinned == (part == 1), "It stands \(part) of the way: \(open.conversation.rows.place.map { "\($0)" } ?? "nowhere")")
            check(ChatBelow.of(open.conversation) == .plain, "What ended in view is no news: \(ChatBelow.of(open.conversation))")
            var off: [String] = [], news: Set<String> = []
            func look(_ when: String) {
                if let words = ChatBelow.of(open.conversation).words { news.insert(when + ": " + words) }
                if abs(open.end.offset - place) > 1 || abs(open.length - length) > 1 { off.append("\(when): \(open.end.offset) of \(open.length), was \(place) of \(length)") } }
            try await open.back(harness: "vibe", SayingAgainEngine(harness: "vibe", turns: said("again-", 24), pace: .milliseconds(1)))
            look("shown again")
            open.conversation.load(ChatHistory(turns: turns("read-", 24)))
            for _ in 0 ..< 10 { try await open.rest(5); look("its records are read") }
            open.conversation.begin()
            for _ in 0 ..< 400 where open.conversation.turns.last?.id != "again-turn-23" { try await open.rest(5); look("the harness says it again") }
            for _ in 0 ..< 90 { try await open.rest(10); look("it has said it") }
            check(open.conversation.turns.last?.id == "again-turn-23" && off.isEmpty, "Back from the terminal it is where it was, \(part) of the way, and stays: \(off.prefix(3))")
            check((open.conversation.rows.place == .end) == pinned, "and it keeps to its end as before, or doesn't")
            check(news.isEmpty, "and the button to the latest says nothing anew: \(news.sorted())")
            await open.close()
        }
        // An end that the person hasn't had in view is still to be told when the chat is back.
        do {
            let open = try await ScrolledChat(root, "A chat whose end was not seen", turns("", 24), size: CGSize(width: 824, height: 640), watch: watch)
            try await open.toEnd()
            try await open.go(open.most * 0.4, rest: 40)
            try await open.back(harness: "vibe", SayingAgainEngine(harness: "vibe", turns: said("again-", 24), pace: .milliseconds(1)), seen: false)
            var said: Set<String> = [ChatBelow.of(open.conversation).words ?? "nothing"]
            open.conversation.begin()
            for _ in 0 ..< 400 where open.conversation.turns.last?.id != "again-turn-23" { try await open.rest(5); said.insert(ChatBelow.of(open.conversation).words ?? "nothing") }
            for _ in 0 ..< 20 { try await open.rest(10); said.insert(ChatBelow.of(open.conversation).words ?? "nothing") }
            check(said == ["Done"], "The button says how a reply ended that one hasn't seen, also when the chat is back from its terminal: \(said.sorted())")
            await open.close()
        }
        let open = try await ScrolledChat(root, "A chat that went on in its terminal", turns("", 24), size: CGSize(width: 824, height: 640), watch: watch)
        try await open.toEnd()
        try await open.go(open.most * 0.4, rest: 40)
        try await open.back(harness: "vibe", SayingAgainEngine(harness: "vibe", turns: said("again-", 26), pace: .milliseconds(1)))
        open.conversation.load(ChatHistory(turns: turns("read-", 26)))
        for _ in 0 ..< 80 { try await open.rest(10) }
        check(abs(open.end.gap) <= 1, "With two turns more from the terminal it is at the newest: \(open.end.gap)")
        open.conversation.begin()
        for _ in 0 ..< 400 where open.conversation.turns.last?.id != "again-turn-25" { try await open.rest(5) }
        for _ in 0 ..< 40 { try await open.rest(10) }
        check(abs(open.end.gap) <= 1 && open.conversation.turns.count == 26, "and still as the harness has said them: \(open.end.gap)")
        await open.close()
    }

    // MARK: What is read stays

    /// The text views in view, and how far each is from the top of what shows.
    @MainActor private static func seen(_ open: ScrolledChat) -> [ObjectIdentifier: CGFloat] {
        let clip = open.column.contentView
        return Dictionary(open.views(ChatProseTextView.self).compactMap { view in
            let frame = clip.convert(view.bounds, from: view)
            guard frame.intersects(clip.bounds) else { return nil }
            return (ObjectIdentifier(view), frame.minY - clip.bounds.minY)
        }) { $1 }
    }

    @MainActor private static func chatScrollRead(_ root: URL, _ watch: ScrollWatch) async throws {
        // Up from the end through rows that nobody has seen: each is a guess until it comes near.
        for (width, step) in [(824.0, 40.0), (500, 90), (824, 400)] {
            let open = try await ScrolledChat(root, "A chat read upwards", kinds(40), size: CGSize(width: width, height: 640), watch: watch)
            try await open.toEnd()
            let guess = open.length
            var (worst, steps, first) = (CGFloat(0), 0, "")
            while open.end.offset > open.least + 0.5 {
                let before = seen(open), offset = open.end.offset, move = min(step, offset - open.least)
                open.conversation.rows.heights.again = []
                try await open.go(offset - move)
                try await open.rest(2)
                let after = seen(open)
                for (view, place) in after { if let old = before[view] { worst = max(worst, abs(place - old - move)) } }
                if worst > 1, first.isEmpty {
                    first = "\(open.conversation.rows.heights.again)"
                }
                steps += 1
                if steps > 4_000 { break }
            }
            check(worst <= 1, "A row that is read moves with the hand alone, as the ones over it are measured: \(worst) points off in \(steps) steps of \(step), \(Int(width)) wide \(first)")
            // Rows that were built later stand where they belong for VoiceOver too.
            enhancedAccessibility(true)
            try await open.rest(20)
            let asked = elements(open.window).compactMap { element in element.text.hasPrefix("Question ") ? Int(element.text.dropFirst(9)) : nil }
            enhancedAccessibility(false)
            check(asked.count > 1 && asked == asked.sorted(), "VoiceOver goes through the turns in their order: \(asked)")
            check(abs(open.length - guess) / open.length < 0.25, "The guess at the whole length was near: \(guess), and it is \(open.length)")
            await open.close()
        }

        // Scrolled up, words come at the end, a turn's work far above is folded, and the window changes: what is read stays.
        let open = try await ScrolledChat(root, "A chat that goes on", kinds(12), size: CGSize(width: 824, height: 640), watch: watch)
        try await open.toEnd()
        try await open.conversation.send("And now?")
        await open.fake.say(.textDelta(id: "live", "Some words"))
        for _ in 0 ..< 5 { try await open.rest(20) }
        check(abs(open.end.gap) <= 1, "Words that come keep the column at its end: \(open.end.gap)")
        try await open.go(open.end.offset - 900, rest: 30)
        var before = seen(open)
        for _ in 0 ..< 20 { await open.fake.say(.textDelta(id: "live", " and more of them, line after line\n\n")); try await open.rest(5) }
        func off() -> CGFloat { seen(open).compactMap { view, place in before[view].map { abs(place - $0) } }.max() ?? .infinity }
        check(off() <= 1, "Scrolled up, what is read stays while words come: \(off()) points off")
        let turn = "turn-3", above = open.length
        open.conversation.folds.flip(ChatWork.id(turn))
        for _ in 0 ..< 5 { try await open.rest(20) }
        check(off() <= 1 && open.length > above + 20, "and as the work of a turn above it opens: \(off()) points off, the column \(above) and then \(open.length)")
        open.conversation.folds.flip(ChatWork.id(turn))
        for _ in 0 ..< 5 { try await open.rest(20) }
        check(off() <= 1, "and folds: \(off()) points off")
        // The composer grows with what is written, by a few lines and by many, and gets lower again: the end stays over it.
        await open.fake.say(.turnEnded(.endTurn, usage: nil))
        open.conversation.sends += 1
        for _ in 0 ..< 10 { try await open.rest(20) }
        var gaps: [String] = []
        for lines in [2, 10, 4, 1] {
            let under = open.column.contentView.contentInsets.bottom
            open.conversation.draft = (1 ... lines).map { "Line \($0)" }.joined(separator: "\n")
            for _ in 0 ..< 15 { try await open.rest(20) }
            gaps.append("\(lines): \(open.end.gap), \(open.column.contentView.contentInsets.bottom - under) more")
            check(abs(open.end.gap) <= 1 && open.column.contentView.contentInsets.bottom != under, "With \(lines) lines in the composer the column's end stands over it: \(gaps.last!)")
        }
        open.conversation.draft = ""
        // Find takes it to its match and opens a bar over the column. At the end, the bar alone lets go of nothing.
        open.conversation.sends += 1
        for _ in 0 ..< 10 { try await open.rest(20) }
        check(abs(open.end.gap) <= 1, "Sent, it is at its end: \(open.end.gap)")
        open.conversation.find.open()
        for _ in 0 ..< 15 { try await open.rest(20) }
        await open.fake.say(.turnStarted(id: "own"), .text(id: "own-1", String(repeating: "More words.\n\n", count: 20)))
        for _ in 0 ..< 10 { try await open.rest(20) }
        check(abs(open.end.gap) <= 1, "The find bar opens over a column at its end, which goes on following it: \(open.end.gap)")
        before = [:]
        await open.close()

        // A search opens a short chat, which shows whole: it is at its end, and no button to the latest stands over it.
        let short = try await ScrolledChat(root, "A short chat", talk(1) { _ in [.user(id: "u", ChatUserMessage(text: "Where is it?")), .text(id: "a", "The columnword is in here.")] },
                                           size: CGSize(width: 824, height: 640), watch: watch)
        short.conversation.look(for: "columnword", at: ChatSpot(block: "a", at: 1, text: "The columnword is in here."))
        for _ in 0 ..< 10 { try await short.rest(20) }
        enhancedAccessibility(true)
        try await short.rest(20)
        let words = elements(short.window).map(\.text)
        enhancedAccessibility(false)
        check(short.conversation.find.shown && !words.isEmpty && !words.contains(ChatLatestButton.words), "A short chat that a search opens has no button to the latest over it: \(words.suffix(6))")
        await short.close()
    }

    // MARK: What is opened at the end

    /// A step that is opened at the chat's end is read from its header on: that stays under the pointer.
    @MainActor private static func chatScrollOpened(_ root: URL, _ watch: ScrollWatch) async throws {
        let turns = kinds(6) + talk(1) { _ in [.user(id: "last", ChatUserMessage(text: "Run it"))]
            + call("tall", .execute, "npm run long", output: (1 ... 30).map { "line \($0) of what it printed" }.joined(separator: "\n")) + [.text(id: "said", "It ran.")] }
            .map { ChatTurn(id: "turn-last", items: $0.items, stop: $0.stop) }
        let open = try await ScrolledChat(root, "A chat with a step at its end", turns, size: CGSize(width: 824, height: 640), watch: watch)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func rest(_ times: Int = 12) async throws { for _ in 0 ..< times { try await open.rest(20) } }
        func named(_ words: String) -> Element? { elements(open.window).first { $0.text.contains(words) && $0.role == "AXButton" } }
        try await open.toEnd()
        try await rest()
        /// Where the step's row begins in the view: its header is the first of it.
        func at() -> CGFloat { (open.conversation.rows.heights.top("tools:tall") ?? .infinity) - open.end.offset }
        guard let step = named("npm run long") else { return check(false, "The step can be pressed: \(elements(open.window).filter { $0.role == "AXButton" }.map(\.text))") }
        check(named(ChatLatestButton.words) == nil && abs(open.end.gap) <= 1, "A chat at its end")
        let place = at()
        _ = step.press()
        try await rest()
        check(abs(at() - place) <= 1 && open.end.gap > 100,
              "A step opened at the end keeps its header where it was: \(place), \(at()), \(open.end.gap) under it")
        check(named(ChatLatestButton.words) != nil, "and the button to the latest is there")
        _ = named("npm run long")?.press()
        try await rest()
        check(abs(at() - place) <= 1 && abs(open.end.gap) <= 1 && named(ChatLatestButton.words) == nil,
              "Closed again, all is as it was, and the column keeps to its end: \(open.end.gap)")
        // Opened while a turn runs: words that come do not pull it away, and the button brings the end back.
        try await open.conversation.send("And now?")
        await open.fake.say(.textDelta(id: "live", "Some words"))
        try await rest()
        check(open.conversation.transcript.item("live") != nil && abs(open.end.gap) <= 1, "It follows what comes from there: \(open.end.gap)")
        let now = at()
        _ = named("npm run long")?.press()
        try await rest()
        let under = open.end.gap
        await open.fake.say(.textDelta(id: "live", "\n\n" + String(repeating: "More words.\n\n", count: 20)))
        try await rest()
        check(abs(at() - now) <= 1 && open.end.gap > under + 100, "Words that come leave an opened step where it is: \(now), \(at()), with \(under) and then \(open.end.gap) under it")
        _ = named(ChatLatestButton.words)?.press()
        try await rest()
        check(abs(open.end.gap) <= 1 && named(ChatLatestButton.words) == nil, "The button brings the end back: \(open.end.gap)")
        await open.close()

        // A chat that shows whole, or nearly, and does not once the step is open.
        let brief = talk(1) { _ in [.user(id: "last", ChatUserMessage(text: "Run it")), .text(id: "will", "I will run it.")]
            + call("tall", .execute, "npm run long", output: (1 ... 30).map { "line \($0) of what it printed" }.joined(separator: "\n")) + [.text(id: "said", "It ran.")] }
        var off: [String] = []
        for height in stride(from: 250, through: 620, by: 23) {
            let open = try await ScrolledChat(root, "A short chat with a step", brief, size: CGSize(width: 824, height: CGFloat(height)), watch: watch)
            try await open.toEnd()
            for _ in 0 ..< 6 { try await open.rest(20) }
            func press() { _ = elements(open.window).first { $0.text.contains("npm run long") && $0.role == "AXButton" }?.press() }
            /// The words over the step: what moves them moves the step.
            func over() -> CGFloat? {
                let clip = open.column.contentView
                return open.views(ChatProseTextView.self).first { $0.string.contains("I will run it") }.map { clip.convert($0.bounds, from: $0).minY - clip.bounds.minY }
            }
            for time in 1 ... 4 {
                let before = over()
                var was: CGFloat = -1
                press()
                // Closed the first time, it is opened again while it is still closing. An animation takes as long as the Mac is busy.
                for _ in 0 ..< (time == 2 ? 3 : 100) {
                    try await open.rest(20)
                    if time != 2, abs(open.length - open.conversation.rows.heights.column) < 0.5, open.length == was { break }
                    was = open.length
                }
                let after = over(), moved = before.flatMap { before in after.map { $0 - before } } ?? .infinity
                let down = elements(open.window).contains { $0.text == ChatLatestButton.words }
                if abs(moved) > 1 || time != 2 && down != (open.end.gap > 1) {
                    off.append("\(height) high, \(time % 2 == 0 ? "closed" : "opened"): moved \(moved), \(open.end.gap) under it, the button \(down)")
                }
            }
            await open.close()
        }
        check(off.isEmpty, "A step opened in a chat that shows whole keeps its header where it was, in every window: \(off.count) not, \(off.prefix(8).joined(separator: "; "))")
    }

    // MARK: Steps as one line

    @MainActor static func chatScrollRuns(_ root: URL) async throws {
        let watch = ScrollWatch(limit: 10)
        defer { watch.done() }
        try await chatScrollRuns(root, watch)
    }
    /// The events of a step as it runs, one of a command, a read and a search by turns, and as it ends.
    private static func part(_ number: Int, turn: String = "s") -> (begins: [ChatEvent], ends: [ChatEvent]) {
        let id = turn + "\(number)", kind: ChatToolCall.Kind = number % 3 == 0 ? .execute : number % 3 == 1 ? .read : .search
        let title = kind == .execute ? "npm run part-\(number)-" + turn : kind == .read ? "/tmp/coffee-store/src/part-\(number)-\(turn).js" : "part-\(number)-" + turn
        return ([.toolStarted(id: id, name: kind == .execute ? "Bash" : kind == .read ? "Read" : "Grep", kind: kind, title: title), .toolInput(id: id, kind == .execute ? "{\"command\":\"\(title)\"}" : "{\"file_path\":\"\(title)\"}"),
                 .toolUpdated(id: id, ChatToolUpdate(status: .running))], [.toolFinished(id: id, output: "one\ntwo", failed: false)])
    }

    /// Under the line of a turn that works stands one row, so what is read keeps its place at every step. The line opens and
    /// closes where it is, and find opens it for its match.
    @MainActor private static func chatScrollRuns(_ root: URL, _ watch: ScrollWatch) async throws {
        let open = try await ScrolledChat(root, "A chat at work", kinds(6), size: CGSize(width: 824, height: 640), watch: watch), talk = open.conversation
        func rest(_ times: Int = 4) async throws { for _ in 0 ..< times { try await open.rest(20) } }
        /// Where these words of the agent's are in the view.
        func place(_ words: String) -> CGFloat? {
            let clip = open.column.contentView
            return open.views(ChatProseTextView.self).first { $0.string.contains(words) }.map { clip.convert($0.bounds, from: $0).minY - clip.bounds.minY }
        }
        func say(_ events: [ChatEvent]) async throws { for event in events { await open.fake.say(event) }; try await rest() }
        try await open.toEnd()
        try await talk.send("Look into it")
        try await say([.text(id: "will", "I look at the parts one by one.")])
        var places: [CGFloat] = []
        for number in 0 ..< 24 {
            let step = part(number)
            for events in [step.begins, step.ends] {
                try await say(events)
                places.append(place("one by one") ?? .infinity)
            }
        }
        let first = places[2], off = places.dropFirst(2).map { abs($0 - first) }.max() ?? .infinity
        check(off <= 1 && abs(open.end.gap) <= 1, "At the end of a chat that works, what was said keeps its place as twenty-two steps come and go: \(off) points off, \(places.map { Int($0) })")

        // Scrolled up to read, all the same.
        try await open.go(open.end.offset - 700, rest: 30)
        try await rest()
        let before = seen(open)
        for number in 24 ..< 28 { let step = part(number); try await say(step.begins); try await say(step.ends) }
        func moved() -> CGFloat { seen(open).compactMap { view, place in before[view].map { abs(place - $0) } }.max() ?? .infinity }
        check(moved() <= 1, "Scrolled up, what is read stays as steps come: \(moved()) points off")
        // The words come, and the turn ends.
        try await say([.text(id: "found", "All the parts are there."), .turnEnded(.endTurn, usage: nil)])
        check(moved() <= 1, "and as they become one line: \(moved()) points off")
        // By hand: with a message sent the turn would be a line of its own.
        try await open.toEnd()
        try await rest(12)
        check(abs(open.end.gap) <= 1, "Back at its end")

        // The line, opened and closed.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        try await rest()
        func named(_ words: String) -> Element? { elements(open.window).first { $0.text.contains(words) && $0.role == "AXButton" } }
        let line = "Ran 10 commands, read 9 files, searched the project 9 times"
        guard let closed = named(line) else { return check(false, "The steps are one line: \(elements(open.window).filter { $0.role == "AXButton" }.map(\.text).suffix(8))") }
        check(closed.value == "Collapsed" && named("part-5-s") == nil, "VoiceOver has what is in it, and that it is closed: \(closed.text), \(closed.value)")
        let over = place("one by one") ?? .infinity, length = open.length
        check(closed.press(), "It can be pressed")
        try await rest(20)
        check(abs((place("one by one") ?? .infinity) - over) <= 1 && open.length > length + 27 * 20 && named(line)?.value == "Expanded" && named("part-5-s") != nil,
              "Opened, it stays where it is, and every step stands under it: \(over), \(place("one by one") ?? -1), \(length) and \(open.length)")
        _ = named(line)?.press()
        try await rest(20)
        // On a Mac that does much beside it the last points take longer.
        for _ in 0 ..< 100 where abs(open.end.gap) > 1 { try await rest(1) }
        check(abs((place("one by one") ?? .infinity) - over) <= 1 && abs(open.length - length) <= 1 && abs(open.end.gap) <= 1, "Closed, all is as it was: \(open.length), \(open.end.gap) under it")

        // Find goes through the steps, and opens the line that its match is in; that stays open.
        func shows(_ words: String) -> Bool {
            guard let row = named(words) else { return false }
            let clip = open.column.contentView, shown = open.window.convertToScreen(clip.convert(clip.bounds, to: nil)).insetBy(dx: 0, dy: 40)
            return row.frame.height > 10 && shown.contains(CGPoint(x: shown.midX, y: row.frame.midY))
        }
        talk.find.query = "part-"
        talk.find.open()
        try await rest(20)
        check(talk.folds.runs("s0") && shows("part-0-s"), "The first match is in a step, whose line opens")
        for number in [17, 27, 3] {
            talk.find.current = number
            try await rest(20)
            check(shows("part-\(number)-s"), "Each comes into view, in a line taller than the window: \(number), \(named("part-\(number)-s").map { "\($0.frame)" } ?? "not there")")
        }
        talk.find.close()
        try await rest(12)
        check(named(line)?.value == "Expanded", "The bar closed, the line stays open")
        // The person has moved on: the turn is one line, and find opens that and the line in it.
        try await talk.send("And now?")
        talk.sends += 1
        try await say([.text(id: "now", "Nothing."), .turnEnded(.endTurn, usage: nil)])
        talk.folds.run((0 ..< 28).map { "s\($0)" }, open: false)
        try await rest(12)
        check(named(line) == nil && elements(open.window).contains { $0.text.contains("28 steps") }, "With the next message the whole turn is one line: \(elements(open.window).filter { $0.role == "AXButton" }.map(\.text).suffix(12)), \(talk.folds.watched), \(talk.turns.suffix(3).map { ($0.id, $0.items.count, $0.stop) })")
        talk.find.query = "part-20"
        talk.find.open()
        try await rest(20)
        check(shows("part-20-s") && named(line) != nil, "Find opens it, and the line in it")
        // Two lines with words between them: only the one with the match opens, and that is in view however far down it is.
        talk.find.close()
        try await talk.send("Once more")
        talk.sends += 1
        for number in 0 ..< 60 {
            let step = part(number, turn: "t")
            for event in step.begins + step.ends { await open.fake.say(event) }
            if number == 29 { await open.fake.say(.text(id: "half", "Half of it.")) }
            watch.alive()
        }
        try await say([.text(id: "more", "Done."), .turnEnded(.endTurn, usage: nil)])
        for (word, other) in [("part-58-t", "part-3-t"), ("part-3-t", "part-99-t"), ("part-31-t", "part-99-t")] {
            talk.find.query = word
            talk.find.open()
            try await rest(20)
            check(shows(word) && named(other) == nil, "Of two lines the one with the match opens, and it is in view: \(word)")
        }
        await open.close()

        try await chatScrollRunsQuick(root, watch)
    }

    /// A turn of three hundred commands, while the last one prints.
    @MainActor private static func chatScrollRunsQuick(_ root: URL, _ watch: ScrollWatch) async throws {
        let open = try await ScrolledChat(root, "A chat with a long turn", kinds(2), size: CGSize(width: 824, height: 640), watch: watch)
        try await open.toEnd()
        try await open.conversation.send("Do it all")
        for number in 0 ..< 300 {
            let step = part(number)
            for event in step.begins + step.ends { await open.fake.say(event) }
            watch.at("\(open.name), step \(number)")
        }
        for event in part(300).begins { await open.fake.say(event) }
        for _ in 0 ..< 20 { try await open.rest(20) }
        let clock = ContinuousClock()
        var spent = Duration.zero
        for piece in 0 ..< 40 {
            await open.fake.say(.toolOutputDelta(id: "s300", "line \(piece)\n"))
            try await Task.sleep(for: .milliseconds(30))
            // What is left for the layout is timed: the rest of a piece is the main thread's before it.
            let began = clock.now
            open.window.contentView?.layoutSubtreeIfNeeded()
            spent += clock.now - began
            watch.alive()
        }
        let started = clock.now
        for piece in 40 ..< 80 {
            open.conversation.thought["again-\(piece)"] = 1
            open.window.contentView?.layoutSubtreeIfNeeded()
        }
        let again = clock.now - started
        print("       A turn of 300 steps: \(spent / 40) of layout for a piece of output, \(again / 40) to draw the column anew")
        check(again < .seconds(4), "A turn of 300 steps is drawn anew in no time: \(again / 40)")
        await open.close()
    }

    // MARK: A long one

    @MainActor private static func chatScrollLong(_ root: URL, _ watch: ScrollWatch) async throws {
        let turns = kinds(500), started = Date()
        let open = try await ScrolledChat(root, "A chat of 500 turns", turns, size: CGSize(width: 824, height: 640), watch: watch)
        try await open.toEnd()
        var most = 0
        for part in [0.0, 0.5, 1, 0.2, 0.8] {
            try await open.go(open.least + (open.most - open.least) * part, rest: 30)
            most = max(most, open.views(ChatProseTextView.self).count)
            check(!seen(open).isEmpty, "A chat of 500 turns shows its rows wherever it is thrown to: \(part)")
        }
        check(most > 0 && most < 120, "Only the rows near what shows are built: \(most) texts of \(open.conversation.turns.count) turns")
        print("       500 turns, opened and thrown to six places in \(String(format: "%.1f", Date().timeIntervalSince(started))) s, \(most) texts at most")
        await open.close()
    }

    // MARK: Asked

    /// Forty edits asked at once: the first card, which has the keys, stays in view, and wherever the person is one press
    /// leads to it.
    @MainActor private static func chatScrollAsked(_ root: URL, _ watch: ScrollWatch) async throws {
        let open = try await ScrolledChat(root, "A chat that asks forty times", kinds(6), size: CGSize(width: 824, height: 640), watch: watch), talk = open.conversation
        func rest(_ times: Int = 12) async throws { for _ in 0 ..< times { try await open.rest(20) } }
        /// How much of the card shows between the toolbar and the composer, and how tall it is.
        func shows(_ row: String) -> (part: CGFloat, whole: CGFloat) {
            guard let top = talk.rows.heights.top(row), let height = talk.rows.heights.height(row) else { return (0, 1) }
            let from = open.end.offset + open.end.top, to = open.end.offset + open.end.room - open.column.contentView.contentInsets.bottom, first = ChatColumn.over + top
            return (min(first + height, to) - max(first, from), height)
        }
        func seen(_ row: String) -> Bool { let now = shows(row); return now.part >= now.whole - 26 }
        /// The button over the composer. The elements are made for as long as they are looked at: with forty cards that takes its time.
        func button() async throws -> Element? {
            enhancedAccessibility(true)
            defer { enhancedAccessibility(false) }
            try await open.rest(20)
            return elements(open.window).first { [ChatLatestButton.asks, ChatLatestButton.words].contains($0.text) }
        }
        try await open.toEnd()
        try await talk.send("Change them all")
        for number in 0 ..< 40 {
            let path = "/tmp/coffee-store/src/file-\(number).js"
            for event in [ChatEvent.toolStarted(id: "e\(number)", name: "Edit", kind: .edit, title: path), .toolInput(id: "e\(number)", "{\"file_path\":\"\(path)\"}"),
                          .toolUpdated(id: "e\(number)", ChatToolUpdate(diffs: [change("src/file-\(number).js", 2)])),
                          .approval(id: "ask-\(number)", ChatApproval(tool: "e\(number)", kind: .edit, summary: "Edit " + path, options: [.once, .deny]))] { await open.fake.say(event) }
            if number == 0 || number == 3 { try await rest() }
            if number == 0 { check(seen("ask-0") && abs(open.end.gap) <= 1, "One card stands at the end, whole: \(shows("ask-0")), \(open.end.gap) under it") }
        }
        try await rest(30)
        check(talk.question == "ask-0" && seen("ask-0") && open.length > 4_000, "With forty asked at once the first is still in view: \(shows("ask-0")) of a column of \(open.length)")
        var found = try await button()
        check(found?.text == ChatLatestButton.words && found?.value == "", "While it is, no button leads to it: \(found?.text ?? "none"), \(found?.value ?? "")")

        // The person goes to the end by themselves, and is left there; the way back points up.
        for _ in 0 ..< 60 where open.end.gap > 0.5 { try await open.go(open.end.offset + 400, rest: 8) }
        try await rest()
        found = try await button()
        check(abs(open.end.gap) <= 1 && shows("ask-0").part < 0 && found?.text == ChatLatestButton.asks && found?.value == "Waiting for You, above", "At the end the way to it points up: \(found?.text ?? "none"), \(found?.value ?? "")")
        check(found?.press() == true, "It can be pressed")
        try await rest(40)
        found = try await button()
        check(seen("ask-0") && found?.text != ChatLatestButton.asks, "One press, and it is there: \(shows("ask-0"))")
        // Up in what was said before: it points down, and the bell and the chat's row lead there too.
        try await open.go(open.end.offset - 1_600, rest: 30)
        try await rest()
        found = try await button()
        check(shows("ask-0").part < 0 && found?.value == "Waiting for You, below", "Scrolled up, it points down: \(found?.value ?? "none")")
        open.state.terminals.add(open.chat)
        open.state.show(open.chat)
        try await rest()
        check(!seen("ask-0"), "The arrows go through the chats and move nothing in them")
        open.state.answerBell()
        try await rest(40)
        check(seen("ask-0"), "The bell leads to the question of the chat that is shown: \(shows("ask-0")), \(SidebarMood.of(open.chat))")

        // Answered one after another, the next is in view each time; after the last the column goes on with what comes.
        for number in 0 ..< 40 {
            await open.fake.say(.approvalResolved(id: "ask-\(number)", .chosen(.once)))
            await open.fake.say(.toolFinished(id: "e\(number)", output: "", failed: false))
            try await rest(number < 3 || number > 36 ? 30 : 3)
            if number < 3 || number == 37 { check(seen("ask-\(number + 1)"), "Answered, the next stands in view: \(number + 1), \(shows("ask-\(number + 1)"))") }
        }
        await open.fake.say(.text(id: "all", String(repeating: "All are changed.\n\n", count: 30)))
        try await rest(30)
        found = try await button()
        check(talk.question == nil && abs(open.end.gap) <= 1 && found == nil, "With all answered the column keeps to its end: \(open.end.gap) under it")

        // Shown again, as after a look at another chat, it opens at the question.
        for number in 0 ..< 12 {
            await open.fake.say(.toolStarted(id: "f\(number)", name: "Edit", kind: .edit, title: "b-\(number).js"))
            await open.fake.say(.toolUpdated(id: "f\(number)", ChatToolUpdate(diffs: [change("b-\(number).js", 3)])))
            await open.fake.say(.approval(id: "more-\(number)", ChatApproval(tool: "f\(number)", kind: .edit, summary: "Edit b-\(number).js", options: [.once, .deny])))
        }
        try await rest(20)
        try await open.again()
        check(seen("more-0"), "A chat that asks opens at its question: \(shows("more-0"))")
        await open.close()
    }

    // MARK: The pane beside it

    /// The browser or the Network page opens beside a chat, and goes: the column gets narrower and longer, and its end stays
    /// over the composer.
    @MainActor private static func chatScrollBeside(_ root: URL, _ watch: ScrollWatch) async throws {
        var off: [String] = []
        for (name, turns) in [("long", kinds(12)), ("many short", talk(30) { [.user(id: "u\($0)", ChatUserMessage(text: "Question \($0)")), .text(id: "a\($0)", "An answer that takes a line and a half where the column is as wide as it gets, and more beside a pane.")] })] {
            for width in [900.0, 1110, 1360] {
                for opened in [true, false] {
                    let open = try await ScrolledChat(root, "A \(name) chat with a pane", turns, size: CGSize(width: width, height: 640), watch: watch)
                    // As it was opened, at its last question; and at its end.
                    if !opened { open.conversation.sends += 1 }
                    for _ in 0 ..< 10 { try await open.rest(20) }
                    let ends = abs(open.end.gap) <= 1
                    for now in [true, false] {
                        open.beside.open = now
                        for _ in 0 ..< 25 { try await open.rest(20) }
                        if ends, abs(open.end.gap) > 1 { off.append("\(open.name), \(opened ? "as opened" : "at its end"), \(now ? "opened" : "closed"): \(open.end.gap) under it") }
                    }
                    print("       \(open.name) \(opened ? "as opened" : "at its end"): \(ends ? "at the end" : "not at the end")")
                    await open.close()
                }
            }
        }
        check(off.isEmpty, "A pane beside a chat leaves its last lines over the composer: \(off.joined(separator: "; "))")

        // In a window with a toolbar AppKit moves the column up as it gets narrower, with nobody's hand on it (seen on macOS 26.6).
        let open = try await ScrolledChat(root, "A chat that AppKit moves", kinds(12), size: CGSize(width: 1110, height: 640), watch: watch)
        try await open.toEnd()
        for _ in 0 ..< 10 { try await open.rest(20) }
        for now in [true, false] {
            open.beside.open = now
            for _ in 0 ..< 3 {
                try await open.rest(12)
                open.column.contentView.setBoundsOrigin(NSPoint(x: 0, y: open.end.offset - 56))
            }
            for _ in 0 ..< 15 { try await open.rest(20) }
            check(abs(open.end.gap) <= 1, "Moved by AppKit while a pane \(now ? "opens" : "closes"), the column goes back to its end: \(open.end.gap) under it")
        }
        // On a busy Mac the layout for another width takes long, and what it moves comes late.
        for width in [900.0, 780, 1110] {
            open.window.setContentSize(CGSize(width: width, height: 640))
            open.window.contentView?.layoutSubtreeIfNeeded()
            usleep(600_000)
            try await open.rest(1)
            open.column.contentView.setBoundsOrigin(NSPoint(x: 0, y: open.end.offset - 4))
            for _ in 0 ..< 15 { try await open.rest(20) }
            let pinned = open.views(ChatScrollWatch.Finder.self).first?.scroll?.pinned == true
            check(abs(open.end.gap) <= 1 && pinned, "In a window that is \(Int(width)) wide now it stands at its end, without the button to the latest: \(open.end.gap) under it")
        }
        // Afterwards a move is the person's again, and so is one with the wheel in the middle of it.
        for _ in 0 ..< 30 { try await open.rest(20) }
        try await open.go(open.end.offset - 300, rest: 30)
        for _ in 0 ..< 5 { try await open.rest(20) }
        check(open.end.gap > 250, "Scrolled up later, it stays where the person took it: \(open.end.gap)")
        try await open.toEnd()
        for _ in 0 ..< 5 { try await open.rest(20) }
        open.beside.open = true
        try await open.rest(12)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: open.column)
        try await open.go(open.end.offset - 300, rest: 5)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: open.column)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: open.column)
        for _ in 0 ..< 15 { try await open.rest(20) }
        check(open.end.gap > 200, "And a wheel turned while the pane opens is the person's: \(open.end.gap)")
        await open.close()
    }

    // MARK: The table, and the net under it

    @MainActor private static func chatRowTable() {
        func rows(_ ids: [String]) -> [ChatBlock.Placed] {
            ids.map { ChatBlock.Placed(block: .text(ChatItem(id: $0, content: .assistant(ChatText(text: "Words", streaming: false))), ChatText(text: "Words", streaming: false)), turn: "t") }
        }
        let table = ChatRowTable(), ids = (0 ..< 400).map { "row-\($0)" }
        let first = table.rows(of: rows(ids), type: .standard), guess = table.heights.length
        check(!first.isEmpty && first.count < 200 && first.last?.id == "row-399" && guess > 0, "A column that has not been shown builds its last rows: \(first.count)")
        table.stand(top: 0, room: 100, over: 0, ended: false, moved: true)
        let near = table.rows(of: rows(ids), type: .standard)
        check(near.first?.id == "row-0" && near.count < 30, "Scrolled to its top, it builds the first ones: \(near.count)")
        table.stand(top: 10, room: 100, over: 0, ended: false, moved: true)
        check(table.rows(of: rows(ids), type: .standard).map(\.id) == near.map(\.id), "A small step builds no others")
        // A height stays once it is known, and is no guess at another's.
        table.heights.measured("row-0", 70)
        check(table.heights.height("row-0") == 70 && abs(table.heights.length - (guess + 70 - guess / 400)) < 0.01, "One row measured changes the length by its own difference: \(table.heights.length)")
        table.stand(top: 500, room: 100, over: 0, ended: false, moved: true)
        _ = table.rows(of: rows(ids), type: .standard)
        check(table.heights.height("row-0") == 70 && abs(table.heights.length - (guess + 70 - guess / 400)) < 0.01, "and it is that long still, out of view")
        // What is over the row that is read moves it by as much.
        let anchor = table.anchor?.id ?? ""
        table.heights.measured("row-1", 100)
        check(!anchor.isEmpty && abs(table.shift - (100 - guess / 400)) < 0.01, "A row over it that comes out taller moves the one that is read by the difference: \(table.shift)")
        table.stand(top: 500 + table.shift, room: 100, over: 0, ended: false, moved: false)
        check(table.anchor?.id == anchor && table.shift == 0, "and once the column has gone with it, by nothing more")
        let less = ids.filter { $0 != "row-0" && $0 != anchor }
        _ = table.rows(of: rows(less), type: .standard)
        check(table.anchor.map { less.contains($0.id) } == true && abs(table.shift + 70 + guess / 400) < 0.01, "It is folded away with the first row: the next one keeps its place: \(table.shift)")
        // Pulled past an edge the column goes nowhere, and owes it.
        let owes = table.shift
        table.stand(top: -40, room: 100, over: 0, ended: false, moved: true, owed: true)
        check(owes != 0 && table.shift == owes, "What the column could not follow yet is not forgotten: \(owes), \(table.shift)")
        // A harness that starts again gives its turns new ids.
        let known = table.heights.length
        _ = table.rows(of: rows(less.map { "new-" + $0 }), type: .standard)
        check(abs(table.heights.length - known) < 0.01 && table.anchor?.id.hasPrefix("new-") == true, "Rows that come again under other ids keep what is known of them")
    }

    /// The lists of the other windows: files of a review, files to commit.
    @MainActor private static func chatScrollOthers(_ watch: ScrollWatch) async throws {
        final class Made { var rows: Set<Int> = [] }
        let made = Made(), heights = (0 ..< 3_000).map { CGFloat(28 + ($0 * 37) % 90) }
        func shown(_ scrolls: Bool, _ count: Int) -> NSWindow {
            let rows = LongRows(items: Array(0 ..< count), id: { "\($0)" }, guess: { _ in 28 }) { row in Color.clear.frame(height: heights[row]).onAppear { made.rows.insert(row) }.onDisappear { made.rows.remove(row) } }
            let list = VStack(spacing: 0) { Color.clear.frame(height: 50); rows }
            let host = NSHostingView(rootView: scrolls ? AnyView(ScrollView { list }) : AnyView(list))
            host.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            return window
        }
        func rest(_ window: NSWindow) async throws { for _ in 0 ..< 4 { try await Task.sleep(for: .milliseconds(10)); window.contentView?.layoutSubtreeIfNeeded() } }
        let window = shown(true, 3_000)
        try await rest(window)
        func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        guard let list = scrolls(window.contentView!).first else { return check(false, "The list scrolls") }
        check(made.rows.contains(0) && made.rows.count < 100, "A list of 3,000 rows builds the first ones: \(made.rows.count)")
        var most = 0, lengths: Set<CGFloat> = []
        for time in 0 ..< 2 {
            var place: CGFloat = 0
            while place < list.documentView!.frame.height {
                watch.at("a list of 3,000 rows at \(place)")
                list.contentView.scroll(to: NSPoint(x: 0, y: place))
                list.reflectScrolledClipView(list.contentView)
                try await Task.sleep(for: .milliseconds(1))
                window.contentView?.layoutSubtreeIfNeeded()
                most = max(most, made.rows.count)
                if time > 0 { lengths.insert(list.documentView!.frame.height) }
                place += 700
            }
        }
        check(most < 100 && lengths == [heights.reduce(50, +)], "and only the ones near what shows, as long as they are together: \(most), \(lengths.sorted().prefix(4)), \(heights.reduce(50, +))")
        window.contentView = nil
        window.close()
        made.rows = []
        let whole = shown(false, 9)
        try await rest(whole)
        check(made.rows.count == 9, "A short one that does not scroll is built whole: \(made.rows.count)")
        whole.contentView = nil
        whole.close()
    }

    /// A row that is never as tall as it was a moment ago.
    private struct Restless: View {
        @State private var tall = false
        var body: some View { Color.clear.frame(height: tall ? 40 : 61).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in tall.toggle() } }
    }
    @MainActor private static func chatScrollNet(_ watch: ScrollWatch) async throws {
        let table = ChatRowTable()
        table.stand(top: 0, room: 400, over: 0, ended: false, moved: true)
        check(!table.heights.stopped, "Nothing goes round yet")
        for _ in 0 ... ChatRowHeights.most { _ = table.heights.begin(500) }
        check(table.heights.stopped, "Rows laid out more than \(ChatRowHeights.most) times in one turn of the run loop keep the heights they have")
        table.stand(top: 10, room: 400, over: 0, ended: false, moved: true)
        check(!table.heights.stopped, "until the column is scrolled")
        // A row that goes round by itself, in the column.
        watch.at("a row that never rests")
        let host = NSHostingView(rootView: ScrollView { ChatRows(heights: table.heights) { Restless().layoutValue(key: ChatRowPlace.self, value: ChatRowPlace(id: "a", place: 0)) } })
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0 ..< 20 { try await Task.sleep(for: .milliseconds(10)); host.layoutSubtreeIfNeeded() }
        window.contentView = nil
        window.close()
        check(true, "A row that is never as tall as it was leaves the app its turn")
    }
}
