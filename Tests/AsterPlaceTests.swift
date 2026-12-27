import AppKit
import SwiftUI

// Aster where it stands in the Chat view (`AsterPlace`): that nothing moves for it, that it is never over words, and that a long
// chat scrolls with it as without it. Part of SHELLSTAR_TEST_ONLY=aster. The windows are never shown.

/// Counts how often SwiftUI goes through what the window shows.
private final class AsterHost: NSHostingView<AnyView> {
    var layouts = 0
    override func layout() { layouts += 1; super.layout() }
}

/// A chat of the app's own in a window, with Aster at its place.
@MainActor
final class AsterChat {
    let state: PickerState, chat: OpenChat, conversation: ChatSessionController, engine = FakeChatEngine(), window: NSWindow
    private let host: AsterHost
    /// Gives the chat other room, as a window's edge does, and the screen's pixels to a point.
    private let room: (CGSize, CGFloat) -> AnyView

    static func turns(_ count: Int, long: Int = 3) -> [ChatTurn] {
        (0 ..< count).map { number in
            let words = (0 ..< long).map { "Paragraph \($0 + 1) of answer \(number): the total is rounded once, at the end, and every price is a whole number of cents until then." }.joined(separator: "\n\n")
            return ChatTurn(id: "t\(number)", items: [AsterRig.item("u\(number)", .user(ChatUserMessage(text: "Question \(number)"))), AsterRig.item("a\(number)", .assistant(ChatText(text: words, streaming: false)))], stop: .endTurn)
        }
    }
    /// A turn with all that is wide: long lines, code, a table.
    static var mixed: [ChatTurn] {
        let line = "The total is rounded once now, at the end, and every price is a whole number of cents until then, so that nothing is lost on the way from the cart to the receipt."
        let code = (1 ... 6).map { "let total\($0) = lines.reduce(0) { $0 + $1.price * $1.count } // in whole cents, rounded once at the end" }.joined(separator: "\n")
        let table = "| Part | Before | After | Where it was rounded |\n|---|---|---|---|\n" + (1 ... 5).map { "| Cart \($0) | 12.\($0)4 | 12.\($0)3 | In every line and in the sum of them |" }.joined(separator: "\n")
        let text = [line, line, "```swift\n\(code)\n```", line, table, line + " " + line, line].joined(separator: "\n\n")
        return turns(6) + [ChatTurn(id: "mixed", items: [AsterRig.item("mu", .user(ChatUserMessage(text: "Is it rounded twice?"))), AsterRig.item("ma", .assistant(ChatText(text: text, streaming: false)))], stop: .endTurn)]
    }
    init(_ root: URL, _ turns: [ChatTurn], size: CGSize = CGSize(width: 760, height: 620), dark: Bool = false, aster: Bool = true, scale: CGFloat = 2, folder: String = "/tmp/coffee-store") {
        let fake = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), engine = engine
        state = PickerState(store: Store(root.appendingPathComponent("aster-place-\(UUID().uuidString)")), handoff: { _ in }, chats: { _ in [] },
                            fetch: { _, _ in Catalog(state: .timeout) }, services: Tests.inert, engines: { _, _ in fake })
        if !aster { state.setAster(false) }
        chat = OpenChat.still(folder: folder, model: Tests.large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        conversation = ChatSessionController(harness: "claude", folder: folder, model: Tests.large, permission: .ask) { _ in engine }
        chat.enterChat(conversation, resting: true)
        conversation.load(turns.isEmpty ? nil : ChatHistory(turns: turns))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let (state, chat, conversation) = (state, chat, conversation)
        room = { AnyView(ChatConversationView(state: state, chat: chat, conversation: conversation).frame(width: $0.width, height: $0.height).environment(\.appearsActive, true).environment(\.displayScale, $1)) }
        host = AsterHost(rootView: room(size, scale))
        window.contentView = host
    }
    func rest(_ milliseconds: Int = 20) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        host.layoutSubtreeIfNeeded()
    }
    func resize(_ size: CGSize, scale: CGFloat = 2) async {
        window.setContentSize(size)
        host.rootView = room(size, scale)
        for _ in 0 ..< 3 { await rest(40) }
    }
    /// Until the column has come to rest at its end.
    func settle() async {
        for _ in 0 ..< 6 { await rest(150) }
        for _ in 0 ..< 10 where column.map({ abs(ChatScrollEnd($0).gap) > 1 }) ?? false { conversation.sends += 1; await rest(200) }
    }
    func close() async {
        window.contentView = nil
        window.close()
        await conversation.end()
    }
    func views<Kind: NSView>(_ kind: Kind.Type) -> [Kind] {
        func within(_ view: NSView) -> [Kind] { ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap(within) }
        return within(host)
    }
    var aster: AsterView? { views(AsterView.self).first }
    var patch: AsterGroundView? { views(AsterGroundView.self).first }
    var column: NSScrollView? { views(ChatScrollWatch.Finder.self).first?.enclosingScrollView }
    var layouts: Int { get { host.layouts } set { host.layouts = newValue } }
    /// The row a wheel's step brings.
    func scroll(to offset: CGFloat) {
        guard let column else { return }
        let end = ChatScrollEnd(column)
        column.contentView.scroll(to: NSPoint(x: 0, y: min(max(-end.top, offset), max(-end.top, end.length - end.room))))
        column.reflectScrolledClipView(column.contentView)
        host.layoutSubtreeIfNeeded()
    }
    /// What must be the same whatever Aster does: how long the column is, where it stands, and how high the dock is.
    var stand: [CGFloat] {
        guard let column else { return [] }
        let end = ChatScrollEnd(column)
        return [column.documentView?.frame.height ?? 0, end.offset, column.contentView.contentInsets.bottom, end.gap]
    }
}

extension Tests {
    static func asterPlace(_ root: URL) async throws {
        try await asterFits(root)
        try await asterStands(root, wide: 760, .large)
        try await asterStands(root, wide: 660, .small)
        try await asterHides(root)
        try await asterStays(root)
        try await asterMovesNothing(root)
        try await asterPasses(root)
        try await asterYields(root)
        try await asterScrolls(root)
        try await asterReads(root)
    }

    /// How large it is goes by the chat's room and the screen alone, and the words move once as a window crosses the border.
    private static func asterFits(_ root: URL) async throws {
        func fits(_ size: AsterSize, _ column: CGFloat, _ height: CGFloat = 600, _ scale: CGFloat = 2) -> AsterSize { size.fitting(CGSize(width: column + 2 * ChatColumn.margin, height: height), scale: scale) }
        check(fits(.small, 640) == .large && fits(.small, 639) == .small && fits(.large, 620) == .large && fits(.large, 619) == .small, "It is large in a column of 640 points, and stays so to 620")
        check(fits(.small, 680, 500) == .large && fits(.small, 680, 499) == .small && fits(.large, 680, 480) == .large && fits(.large, 680, 479) == .small, "In a chat 500 points high, and stays so to 480")
        check(AsterSize.allCases.allSatisfy { fits($0, 680, 600, 1) == .small && fits($0, 2000, 900) == .large }, "On a screen that isn't Retina it is small, in any room")
        // The large row beside the button, which is 30 points wide in the middle: as narrow as it may be.
        let row = CGFloat(AsterArt.wide + AsterRow.places * AsterArt.apart + AsterArt.gap + 2 * AsterArt.digit) * AsterSize.large.cell + AsterPlace.end
        check(row + AsterPlace.air + 15 <= AsterSize.stays.width / 2, "There five small ones and +5 leave the button its room: \(row) of \(AsterSize.stays.width / 2)")
        for size in AsterSize.allCases {
            let side = size.cell * 2
            check(side == side.rounded() && size.box.width * 2 == (size.box.width * 2).rounded() && ChatColumn.under(aster: size) == size.box.height - 4, "A cell of the \(size) one is \(side) whole pixels wide, and the column ends over it")
        }
        check(ChatColumn.under(aster: .small) == 40 && ChatColumn.under(aster: .large) == 62 && ChatColumn.under(aster: nil) == 12, "The room under the last row: 40, 62, and 12 without it")

        // A window drawn over the border and back, in steps: once each way, and the column stays at its end.
        let bench = AsterChat(root, AsterChat.turns(12))
        await bench.settle()
        check(bench.state.asterSize == .large && bench.aster?.size == .large && bench.patch?.size == .large, "In a chat of 760 points it is large")
        var sizes: [AsterSize] = [bench.state.asterSize], away: [String] = [], widths: [CGFloat] = []
        for wide in Array(stride(from: CGFloat(700), through: 650, by: -5)) + [668, 687, 668, 687, 668] + Array(stride(from: CGFloat(650), through: 700, by: 5)) + [687, 668, 687] {
            await bench.resize(CGSize(width: wide, height: 620))
            if bench.state.asterSize != sizes.last { sizes.append(bench.state.asterSize); widths.append(wide) }
            guard let view = bench.aster, let column = bench.column else { away.append("\(wide): gone"); continue }
            for _ in 0 ..< 20 where abs(ChatScrollEnd(column).gap) > 1 { await bench.rest(20) }
            let place = view.convert(view.bounds, to: nil), words = column.contentView.contentInsets.bottom + ChatColumn.under(aster: bench.state.asterSize)
            if abs(ChatScrollEnd(column).gap) > 1 || view.size != bench.state.asterSize || view.bounds.size != view.size.box || bench.patch?.bounds.size != view.size.box || words < place.maxY - 0.5 || abs(place.maxX - ((wide + min(wide - 48, 680)) / 2 - 18)) > 1 {
                away.append("\(wide): \(ChatScrollEnd(column).gap) \(view.size) \(place) \(words)")
            }
        }
        check(sizes == [.large, .small, .large] && widths == [665, 690], "A window drawn narrower and wider changes it once each way, and not back and forth at the border: \(sizes) at \(widths)")
        check(away.isEmpty, "At every width the column is at its end over it, and it stands where it should: \(away.prefix(4))")
        await bench.resize(CGSize(width: 760, height: 470))
        check(bench.aster?.size == .small, "In a low chat it is small")
        await bench.resize(CGSize(width: 760, height: 620))
        check(bench.aster?.size == .large, "And large again in a high one")
        await bench.resize(CGSize(width: 760, height: 620), scale: 1)
        check(bench.aster?.size == .small, "On another screen it is small")
        await bench.resize(CGSize(width: 760, height: 620))
        // At work: the same animations go on through a change of size.
        guard let view = bench.aster else { return check(false, "Aster stands there") }
        view.show(.uses(.command), .straight)
        let before = view.star.animation(forKey: AsterView.round)?.beginTime
        await bench.resize(CGSize(width: 650, height: 620))
        check(view === bench.aster && view.size == .small && view.star.animation(forKey: AsterView.round)?.beginTime == before && before != nil && view.act == .uses(.command), "What it does goes on as its size changes")
        await bench.close()
        // The size is the app's, so the next chat opens with it.
        let low = AsterChat(root, AsterChat.turns(3), size: CGSize(width: 360, height: 620))
        low.state.asterSize = .large
        await low.settle()
        check(low.aster?.size == .small && low.state.asterSize == .small, "A narrow chat that opens after a wide one has the small one")
        await low.close()
    }

    /// The column's length, its place and the dock's height in every act, with every number of subagents, on and off.
    private static func asterStands(_ root: URL, wide: CGFloat, _ size: AsterSize) async throws {
        let bench = AsterChat(root, AsterChat.turns(12), size: CGSize(width: wide, height: 620))
        await bench.settle()
        check(bench.aster?.size == size, "In a chat \(Int(wide)) points wide it is \(size)")
        guard let view = bench.aster, let column = bench.column else { return check(false, "Aster stands in a chat that has begun") }
        let calm = bench.stand
        check(!view.isHidden && view.act == .rests && abs(calm[3]) <= 1, "Aster stands in a chat that has begun and shows its end, and rests: \(String(describing: view.act)) \(calm)")
        var moved: [String] = []
        for act in AsterAct.all {
            view.show(act, .hops)
            await bench.rest(30)
            if bench.stand != calm { moved.append("\(act): \(bench.stand)") }
        }
        // The same by what the chat says itself: from a message to its end, with a card that asks nothing of the column's rows.
        check(moved.isEmpty, "In each of the \(AsterAct.all.count) acts the column is as long, stands where it stood, and the dock is as high: \(calm) \(moved.joined(separator: "; "))")

        // On the edge of the dock's card, before the round of its end, and over no row.
        let place = view.convert(view.bounds, to: nil), dock = column.contentView.contentInsets.bottom, right = (wide + min(wide - 2 * ChatColumn.margin, ChatColumn.width)) / 2
        check(abs(place.minY - (dock - 4)) < 1 && abs(place.maxX - (right - AsterPlace.end)) < 1, "It stands on the topmost card's edge, 18 points before its end: \(place), the dock is \(dock) high")
        check(bench.aster?.size == size && place.size == size.box, "And no act has changed its size")
        let words = dock + ChatColumn.under(aster: size)
        check(words >= place.maxY - 0.5, "The last row ends over it: at \(words), and it is \(place.maxY) high")

        // Out of the composer's shadow, in dark, where that is deep; and under what hangs over the composer.
        let dark = AsterChat(root, AsterChat.turns(6), size: CGSize(width: 440, height: 620), dark: true)
        await dark.settle()
        let clear = dark.dimmed(.rests)
        check(clear.0 == 0 && clear.1 > 100, "No shadow falls on it: \(clear.0) of its \(clear.1) cells have another colour than the drawing's")
        dark.conversation.draft = "/"
        for _ in 0 ..< 4 { await dark.rest(100) }
        let same = dark.aster
        check(same?.isHidden == true, "While the list of commands hangs over the composer it is away: its feet would show in the gap between them")
        same?.isHidden = false
        let covered = dark.dimmed(.rests)
        check(covered.0 > covered.1 * 9 / 10, "And the list lies over it: \(covered)")
        same?.isHidden = true
        dark.conversation.draft = ""
        await dark.rest(200)
        check(same?.isHidden == false && dark.aster === same, "The list goes, and it is there again")

        // Strips come over the composer and go: the same star, on the edge of the topmost card.
        Task { try? await dark.conversation.send("Go on") }
        _ = await until { dark.conversation.status == .working }
        await dark.engine.say(.plan(id: "p", [ChatTodo(text: "Look", status: .active), ChatTodo(text: "Mend", status: .pending)]))
        for _ in 0 ..< 5 { await dark.rest(100) }
        let high = (dark.aster?.convert(dark.aster!.bounds, to: nil).minY ?? 0, dark.column?.contentView.contentInsets.bottom ?? 0)
        check(dark.conversation.pinnedPlan != nil && dark.aster === same && abs(high.0 - (high.1 - 4)) < 1 && high.1 > dock + 30, "With the plan over the composer the same star stands on the plan's card: \(high)")
        await dark.engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { same?.act == .finished } && dark.aster === same && same?.plays(AsterView.once) == true, "And as the turn ends and the plan goes, it hops")
        await dark.close()

        // One Aster for the whole chat, also with ten agents: five small ones beside it and a number, and never one more. Nothing of it turns.
        let crewed = AsterChat(root, AsterChat.turns(6))
        await crewed.settle()
        Task { try? await crewed.conversation.send("Split this") }
        _ = await until { crewed.conversation.status == .working }
        for part in 0 ..< 10 {
            await crewed.engine.say(.toolStarted(id: "a\(part)", name: "Agent", kind: .other, title: "Part \(part)"), .toolInput(id: "a\(part)", "{}"), .toolUpdated(id: "a\(part)", ChatToolUpdate(status: .running)))
        }
        guard let one = crewed.aster else { return check(false, "Aster stands beside ten agents") }
        check(await until(.seconds(12)) { one.row.shown.allSatisfy { $0 != nil } && one.row.more == 5 } && one.act == .waitsForCrew && crewed.views(AsterView.self).count == 1 && one.layer?.sublayers?.count == 7,
              "With ten agents there is one Aster in the chat, with five small ones and +5: \(one.row.shown.count { $0 != nil }) and +\(one.row.more), \(crewed.views(AsterView.self).count) view")
        var turned: Set<String> = []
        for act in AsterAct.all {
            one.show(act, .hops)
            for layer in [one.star, one.number] + one.small {
                if !CATransform3DIsIdentity(layer.transform) { turned.insert("\(act)") }
                for key in layer.animationKeys() ?? [] where (layer.animation(forKey: key) as? CAKeyframeAnimation)?.keyPath != "contents" { turned.insert("\(act) \(key)") }
            }
        }
        check(turned.isEmpty, "In no act does any layer of it turn, slide or fade: only pictures change: \(turned)")
        // Off in the middle of the work.
        crewed.state.setAster(false)
        await crewed.rest(60)
        let looks = one.looks
        await crewed.engine.say(.textDelta(id: "w", "More"))
        try? await Task.sleep(for: .milliseconds(700))
        check(crewed.aster == nil && ([one.star, one.number] + one.small).allSatisfy { $0.animationKeys() == nil } && one.looks == looks, "Switched off while ten agents work it is gone at once, and nothing of it goes on")
        await crewed.close()

        // Off, at once: no view, and its room is the text's again. And on.
        bench.state.setAster(false)
        for _ in 0 ..< 3 { await bench.rest(100) }
        let off = bench.stand
        check(bench.aster == nil && calm[0] - off[0] == ChatColumn.under(aster: size) - 12 && off[2] == calm[2] && abs(off[3]) <= 1, "Off, there is no view of it, 12 points are under the last row, and the dock is as high: \(off)")
        bench.state.setAster(true)
        for _ in 0 ..< 3 { await bench.rest(100) }
        check(bench.aster?.isHidden == false && bench.stand == calm, "And on again it is as it was: \(bench.stand)")
        await bench.state.settled()
        check(bench.state.store.aster && (try? String(contentsOf: bench.state.store.file("aster"), encoding: .utf8)) == "on\n", "The settings folder says so")

        // Its menu, where it stands in the app.
        guard let aster = bench.aster else { return }
        var opened: [NSMenu] = []
        aster.opens = { opened.append($0); return nil }
        let star = aster.convert(CGPoint(x: aster.star.frame.minX + 15, y: 15), to: nil)
        func taker(_ type: NSEvent.EventType, _ point: CGPoint) -> NSView? {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: bench.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            aster.event = { event }
            return bench.window.contentView?.superview?.hitTest(point)
        }
        check(taker(.rightMouseDown, star) === aster && taker(.leftMouseDown, star) !== aster && taker(.rightMouseDown, CGPoint(x: star.x, y: star.y + 120)) !== aster,
              "In the Chat view a right-click on it is its own, and no other click")
        var pane = 0
        bench.state.openSettings = { pane += 1 }
        let menu = aster.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: star, modifierFlags: [], timestamp: 0, windowNumber: bench.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        check(menu == nil && opened.count == 1, "It has a menu")
        let items = opened.first?.items ?? []
        if items.count == 2 { _ = items[1].target?.perform(items[1].action, with: items[1]) }
        check(pane == 1 && bench.state.settingsNavigation.pane == .chats, "Aster Settings… opens the pane Chats")
        if items.count == 2 { _ = items[0].target?.perform(items[0].action, with: items[0]) }
        await bench.rest(200)
        await bench.state.settled()
        check(bench.aster == nil && !bench.state.aster && !bench.state.store.aster, "Hide Aster takes it away in every chat, and the settings folder keeps that")
        let next = PickerState(store: Store(bench.state.store.dir), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        next.reload()
        check(!next.aster, "Also after a restart")
        await bench.close()
    }

    /// Where it may not stand.
    private static func asterHides(_ root: URL) async throws {
        var bench = AsterChat(root, AsterChat.turns(12))
        await bench.settle()
        if let view = bench.aster {
            // Another window over this one.
            Task { try? await bench.conversation.send("Go on") }
            check(await until { view.act == .dots && view.star.animation(forKey: AsterView.round) != nil }, "It works")
            bench.state.onScreen = false
            check(await until { view.star.animationKeys() == nil }, "With the window hidden nothing of it moves")
            try? await Task.sleep(for: .milliseconds(500))
            let looks = view.looks
            await bench.engine.say(.textDelta(id: "w", "More"))
            try? await Task.sleep(for: .milliseconds(700))
            check(view.looks == looks, "And the chat isn't read")
            bench.state.onScreen = true
            check(await until { view.act == .writes }, "Seen again, it is as the chat is now")
        }
        await bench.close()

        // A window so low that less than 200 points of the column show.
        for (height, stands) in [(620.0, true), (270, false)] {
            bench = AsterChat(root, AsterChat.turns(12), size: CGSize(width: 480, height: height))
            await bench.settle()
            let room = bench.column.map { ChatScrollEnd($0) }.map { $0.room - $0.top - (bench.column?.contentView.contentInsets.bottom ?? 0) } ?? 0
            check(bench.aster.map { !$0.isHidden } == stands && (room >= ChatScroll.tall) == stands, "With \(Int(room)) points of the column in view it \(stands ? "stands there" : "hides"): \(String(describing: bench.aster?.isHidden))")
            await bench.close()
        }
        // Before the first message, and where the folder is gone.
        bench = AsterChat(root, [])
        await bench.settle()
        check(bench.aster == nil, "On the first screen there is none")
        await bench.close()
        let gone = root.appendingPathComponent("aster-gone")
        try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
        bench = AsterChat(root, AsterChat.turns(4), folder: gone.path)
        try bench.state.store.record(gone.path, time: 100, limit: 10)
        try FileManager.default.removeItem(at: gone)
        bench.state.reload()
        check(await until { !bench.state.available(gone.path) }, "The folder is gone")
        await bench.settle()
        check(bench.aster == nil, "Nor is there one where the folder is gone")
        await bench.close()
    }

    /// Scrolled up it stays as it is, and words that come under it find the page's ground behind it.
    private static func asterStays(_ root: URL) async throws {
        let bench = AsterChat(root, AsterChat.turns(30))
        await bench.settle()
        Task { try? await bench.conversation.send("Go on") }
        guard let view = bench.aster, let column = bench.column, let patch = bench.patch else { return check(false, "Aster stands there, with its ground") }
        check(await until { view.act == .dots && view.star.animation(forKey: AsterView.round) != nil && !view.plays(AsterView.once) }, "It works")
        await bench.settle()
        let place = view.convert(view.bounds, to: nil), began = view.star.animation(forKey: AsterView.round)?.beginTime, end = ChatScrollEnd(column).offset
        /// It stands as it stood, in the same round, and hasn't come anew.
        func same() -> Bool {
            !view.isHidden && bench.aster === view && view.act == .dots && view.convert(view.bounds, to: nil) == place && view.star.contents != nil
                && view.star.animation(forKey: AsterView.round)?.beginTime == began && !view.plays(AsterView.once)
        }
        check(same() && patch.lies == 0, "At the end nothing lies behind it")
        check(patch.convert(patch.bounds, to: nil) == place, "What lies behind it has its place: \(patch.convert(patch.bounds, to: nil)) and \(place)")
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: column)
        bench.scroll(to: end - 5)
        check(patch.lies == 0.5, "Scrolled up by 5 points its ground has begun to come, in the same moment: \(patch.lies)")
        await bench.rest(60)
        check(same(), "And it stays as it stood, in the act it was in")
        bench.scroll(to: end - 40)
        check(patch.lies == 1, "Its ground is whole as words get there")
        bench.scroll(to: end - 2000)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: column)
        for _ in 0 ..< 3 { await bench.rest(60) }
        check(ChatScrollEnd(column).offset < end - 1900 && same() && patch.lies == 1, "Also 2,000 points up: \(ChatScrollEnd(column).offset - end)")

        // A click there is what it was: only one for a menu is Aster's, and only on the star.
        func taker(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSView? {
            let point = CGPoint(x: place.minX + view.star.frame.minX + x, y: place.minY + y)
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: bench.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            view.event = { event }
            return bench.window.contentView?.superview?.hitTest(point)
        }
        let left = [taker(.leftMouseDown, 15, 15), taker(.leftMouseDown, -8, 15), taker(.rightMouseDown, -8, 15)]
        (view.isHidden, patch.isHidden) = (true, true)
        let bare = [taker(.leftMouseDown, 15, 15), taker(.leftMouseDown, -8, 15), taker(.rightMouseDown, -8, 15)]
        (view.isHidden, patch.isHidden) = (false, false)
        check(zip(left, bare).allSatisfy { $0 != nil && $0 === $1 } && taker(.rightMouseDown, 15, 15) === view, "Words under it and beside it take their clicks as without it, and a right-click on the star is its own: \(left.map { $0.map { type(of: $0) } })")

        // More comes in while they read above.
        for word in 0 ..< 30 { await bench.engine.say(.textDelta(id: "w", "word\(word) ")); await bench.rest(30) }
        check(await until { view.act == .writes } && !view.isHidden && patch.lies == 1 && ChatScrollEnd(column).offset < end - 1900, "While words stream in it writes, and the column stays up there")
        check(await until { !view.plays(AsterView.once) }, "Its thing has come")
        // A list over the composer, up there.
        bench.conversation.draft = "/"
        for _ in 0 ..< 4 { await bench.rest(100) }
        check(view.isHidden && patch.lies == 0, "Under a list it is away with its ground")
        let looks = view.looks
        await bench.engine.say(.textDelta(id: "w", "More"))
        await bench.rest(700)
        check(view.looks == looks, "And nothing of the chat is read for it")
        bench.conversation.draft = ""
        for _ in 0 ..< 3 { await bench.rest(100) }
        check(!view.isHidden && patch.lies == 1, "And back with it")
        check(await until { !view.plays(AsterView.once) }, "It has settled")
        let writes = view.star.animation(forKey: AsterView.round)?.beginTime
        bench.scroll(to: .greatestFiniteMagnitude)
        for _ in 0 ..< 4 { await bench.rest(60) }
        check(!view.isHidden && bench.aster === view && patch.lies == 0 && view.star.animation(forKey: AsterView.round)?.beginTime == writes && !view.plays(AsterView.once),
              "Back at the end it writes on, and nothing lies behind it")
        await bench.close()
    }
    /// The same way through a chat with Aster and without, by hand and while words stream in: the text stands at the same place in both.
    private static func asterMovesNothing(_ root: URL) async throws {
        var ways: [Bool: [CGFloat]] = [:]
        for on in [true, false] {
            let bench = AsterChat(root, AsterChat.turns(30), aster: on)
            await bench.settle()
            Task { try? await bench.conversation.send("Go on") }
            _ = await until { bench.conversation.status == .working }
            await bench.settle()
            guard let column = bench.column else { continue }
            var way: [CGFloat] = []
            // What the last row ends over is Aster's room: the text itself is measured from the column's top.
            let end = ChatScrollEnd(column).offset - (on ? ChatColumn.under(aster: bench.state.asterSize) - 12 : 0)
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: column)
            for up in [CGFloat(0), 5, 12, 40, 300, 900, 2000] {
                bench.scroll(to: end - up)
                for _ in 0 ..< 3 { await bench.rest(40) }
                way.append(ChatScrollEnd(column).offset)
            }
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: column)
            for word in 0 ..< 20 { await bench.engine.say(.textDelta(id: "w", "word\(word) ")); await bench.rest(30) }
            await bench.rest(500)
            way.append(ChatScrollEnd(column).offset)
            ways[on] = way
            await bench.close()
        }
        check(ways[true]?.count == 8 && ways[true] == ways[false], "Scrolled up by 0 to 2,000 points, and while words stream in, the text stands where it stands without Aster: \(ways[true] ?? []) and \(ways[false] ?? [])")
    }
    /// How much a patch covers at most, its greatest step from one pixel to the next, and what is left of it at its rim.
    private static func steps(_ picture: CGImage) -> (most: Int, step: Int, rim: Int) {
        guard let data = picture.dataProvider?.data as Data? else { return (255, 255, 255) }
        var (most, step, rim) = (0, 0, 0)
        func alpha(_ x: Int, _ y: Int) -> Int { Int(data[y * picture.bytesPerRow + x * 4 + 3]) }
        for y in 0 ..< picture.height {
            for x in 0 ..< picture.width {
                let one = alpha(x, y)
                most = max(most, one)
                if x > 0 { step = max(step, abs(one - alpha(x - 1, y))) }
                if x == 0 || y == 0 || x == picture.width - 1 || y == picture.height - 1 { rim = max(rim, one) }
            }
        }
        return (most, step, rim)
    }

    /// Long lines, code, a table and a card pass under it: they don't run through it, and everything beside it is as without it.
    private static func asterPasses(_ root: URL) async throws {
        for dark in [true, false] {
            let room = CGSize(width: dark ? 760 : 660, height: 620), with = AsterChat(root, AsterChat.mixed, size: room, dark: dark), without = AsterChat(root, AsterChat.mixed, size: room, dark: dark, aster: false)
            await with.settle()
            await without.settle()
            guard let view = with.aster, let patch = with.patch, let column = with.column else { check(false, "Aster stands there"); continue }
            let end = ChatScrollEnd(column).offset
            guard let calm = with.picture() else { continue }
            var through: [String] = [], beside: [String] = [], passed = 0
            // From where both have left their ends, which are not at one place, up over all there is in the turn.
            for up in stride(from: CGFloat(66), through: 710, by: 43) {
                // The button comes with the first step, and takes a moment.
                for bench in [with, without] { bench.scroll(to: end - up); await bench.rest(up < 100 ? 600 : 30); bench.scroll(to: end - up) }
                guard let one = with.picture(), let other = without.picture() else { continue }
                let look = AsterChat.compare(one, calm, other, view)
                if look.through + look.loud > 0 { through.append("\(Int(up)): \(look.through) in it, \(look.loud) at it") }
                if look.beside > 0 { beside.append("\(Int(up)): \(look.beside) in \(look.box)") }
                if look.under { passed += 1 }
            }
            check(passed >= 9 && through.isEmpty, "In \(dark ? "dark" : "light"), long lines, code and a table pass under it \(passed) times, nothing of them shows in it, and at its edge less than half: \(through.joined(separator: ", "))")
            check(beside.isEmpty, "And what is beside it, the button and the composer look as without Aster: \(beside.joined(separator: ", "))")
            if let cells = view.figures.first?.cells, let soft = patch.made[cells].map(Self.steps) { check(soft.step <= 26 && soft.rim <= 1 && (140 ... 180).contains(soft.most), "Its ground is no more than two thirds of the page's, and has no edge to be seen: \(soft)") }
            await with.close()
            await without.close()
        }
        // Between two arms of the star it is as much as on the star itself, and beside an arm less with every point.
        for pixels in [2, 3] {
        let cells = AsterFilm.outline(.rests), cover = AsterGroundView.cover(cells, pixels: pixels), edge = Int(AsterGroundView.fade) * 2, wide = cells.wide * pixels + edge * 2
        func at(_ x: Int, _ y: Int) -> Double { cover[(edge + y * pixels) * wide + edge + x * pixels] }
        check(at(7, 17) == 1 && at(14, 41) == 1 && !cells.has(7, 17) && !cells.has(14, 41) && at(-1, 21) < 1 && at(-1, 21) > at(-3, 21) && at(-5, 21) < 0.2 && cover[(edge + 50) * wide] < 0.02, "Its ground lies in the gaps between the arms and is soon over outside, \(pixels) pixels to a cell: \([at(7, 17), at(14, 41), at(-1, 21), at(-3, 21), at(-5, 21)])")
        }
        // The card that asks, with its buttons at that end.
        let asks = AsterChat(root, AsterChat.turns(8), dark: true)
        await asks.settle()
        Task { try? await asks.conversation.send("Seed the shop") }
        _ = await until { asks.conversation.status == .working }
        await asks.engine.say(.toolStarted(id: "b", name: "Bash", kind: .execute, title: "node seed.js"), .toolInput(id: "b", "{\"command\":\"node seed.js\"}"), .approval(id: "q", ChatApproval(tool: "b", kind: .execute, summary: "Run node seed.js", options: [.once, .session, .deny])))
        check(await until { asks.aster?.act == .asks }, "It asks")
        await asks.settle()
        try? await Task.sleep(for: .milliseconds(1700))
        guard let view = asks.aster, let column = asks.column, let calm = asks.picture() else { return check(false, "Aster stands there") }
        let end = ChatScrollEnd(column).offset
        var through: [String] = [], passed = 0
        for up in stride(from: CGFloat(20), through: 220, by: 25) {
            asks.scroll(to: end - up)
            await asks.rest(60)
            asks.scroll(to: end - up)
            guard let one = asks.picture() else { continue }
            let look = AsterChat.compare(one, calm, nil, view)
            if look.through > 0 { through.append("\(Int(up)): \(look.through)") }
            passed += 1
        }
        check(passed == 9 && through.isEmpty && !view.isHidden && view.act == .asks, "The card that asks passes under it, and nothing of it runs through the star or its mark: \(through.joined(separator: ", "))")
        await asks.close()
    }

    /// The button to the column's end and the small ones: where there is no room for both, those give way while it is there.
    private static func asterYields(_ root: URL) async throws {
        for (width, gives) in [(360.0, true), (660, false), (690, false), (760, false)] {
            let bench = AsterChat(root, AsterChat.turns(12), size: CGSize(width: width, height: 640))
            await bench.settle()
            Task { try? await bench.conversation.send("Split this") }
            _ = await until { bench.conversation.status == .working }
            for part in 0 ..< 10 {
                await bench.engine.say(.toolStarted(id: "a\(part)", name: "Agent", kind: .other, title: "Part \(part)"), .toolInput(id: "a\(part)", "{}"), .toolUpdated(id: "a\(part)", ChatToolUpdate(status: .running)))
            }
            guard let view = bench.aster, let patch = bench.patch, let column = bench.column else { check(false, "Aster stands there"); continue }
            check(await until(.seconds(12)) { view.row.shown.allSatisfy { $0 != nil } && view.row.more == 5 }, "Ten agents are there")
            await bench.settle()
            let left = view.convert(view.bounds, to: nil).minX, end = ChatScrollEnd(column).offset
            check(patch.ground?.button == nil && view.small.allSatisfy { $0.contents != nil }, "At the end there is no button")
            bench.scroll(to: end - 400)
            for _ in 0 ..< 5 { await bench.rest(80) }
            guard let button = patch.ground?.button else { check(false, "Scrolled up there is the button"); continue }
            let nearest = view.figures.map(\.frame.minX).min().map { $0 + left } ?? 0, ground = patch.room.frame.minX + left
            let stand = view.small.allSatisfy { $0.contents != nil } && view.number.contents != nil
            check(!view.isHidden && view.star.contents != nil && stand != gives && view.yielded == gives && view.figures.count == (gives ? 1 : 7),
                  "In a window \(Int(width)) wide with ten agents the small ones \(gives ? "give way to" : "stand beside") the button, and Aster stays: \(view.figures.count) figures")
            check(nearest >= button + AsterPlace.air - 0.5 && (ground >= button + AsterPlace.air - 0.5 || nearest - ground <= AsterGroundView.fade) && ground >= button, "Neither they nor their ground reach the button: it ends at \(button), they begin at \(nearest) and their ground at \(ground)")
            check(patch.patches.count { !$0.isHidden } == view.figures.count && patch.lies == 1, "Each that stands there has its ground")
            let most = view.figures.map { figure in (figure.close, patch.made[figure.cells].map { Self.steps($0).most } ?? 0) }
            check(most.count { $0.0 } == (gives ? 0 : 6) && most.allSatisfy { $0.0 ? $0.1 > 220 : (140 ... 180).contains($0.1) }, "The number and the small ones have more of it than the star, so that no letter runs into them: \(most)")
            bench.scroll(to: .greatestFiniteMagnitude)
            check(await until { bench.patch?.ground?.button == nil }, "At the end the button goes")
            for _ in 0 ..< 3 { await bench.rest(60) }
            check(view.small.allSatisfy { $0.contents != nil && !view.plays(AsterView.once, on: $0) } && view.number.contents != nil && patch.lies == 0, "And they stand there again, without coming anew")
            // What it asks is under what shows: the button says so, in words.
            await bench.engine.say(.toolStarted(id: "b", name: "Bash", kind: .execute, title: "npm test"), .toolInput(id: "b", "{\"command\":\"npm test\"}"), .approval(id: "q", ChatApproval(tool: "b", kind: .execute, summary: "Run npm test", options: [.once, .deny])))
            check(await until { view.act == .asks }, "It asks")
            await bench.settle()
            bench.scroll(to: 200)
            for _ in 0 ..< 6 { await bench.rest(80) }
            let words = patch.ground?.button ?? 0, first = view.figures.map(\.frame.minX).min().map { $0 + left } ?? 0
            check(words > button + 20 && first >= words + (gives ? 4 : AsterPlace.air) - 0.5 && !view.isHidden && patch.room.frame.minX + left >= words, "The button to the question is wider, and has its room too: it ends at \(words), Aster begins at \(first)")
            await bench.close()
        }
    }

    /// A long chat, scrolled through with Aster and without. Counted; the times are only said, as the Mac may be busy.
    private static func asterScrolls(_ root: URL) async throws {
        var layouts: [Bool: [Int]] = [:], times: [Bool: [Double]] = [:]
        for round in 0 ..< 3 {
            for on in round % 2 == 0 ? [true, false] : [false, true] {
                let bench = AsterChat(root, AsterChat.turns(120, long: 5), aster: on)
                await bench.settle()
                guard let column = bench.column else { continue }
                let end = ChatScrollEnd(column).offset
                bench.layouts = 0
                let began = ContinuousClock.now
                // Up from the end, down to it again, and a little about it, where the ground behind Aster comes and goes.
                for step in 1 ... 80 { bench.scroll(to: end - CGFloat(step) * 90) }
                for step in (0 ... 80).reversed() { bench.scroll(to: end - CGFloat(step) * 90) }
                for step in 0 ..< 40 { bench.scroll(to: end - (step % 2 == 0 ? 60 : 0)) }
                times[on, default: []].append(began.duration(to: .now) / .milliseconds(1) / 201)
                layouts[on, default: []].append(bench.layouts)
                await bench.close()
            }
        }
        func least<Number: Comparable>(_ all: [Number]?) -> Number? { all?.min() }
        let with = least(layouts[true]) ?? 0, without = least(layouts[false]) ?? 0
        check(with > 0 && with <= without + without / 20 + 2, "A chat of 120 turns is laid out no more often as it is scrolled with Aster than without: \(with) and \(without) times for 201 steps")
        print(String(format: "NOTE  A step of the scroll takes %.2f ms with Aster and %.2f ms without, the quickest of three rounds", least(times[true]) ?? 0, least(times[false]) ?? 0))
    }

    /// What a look at the chat costs while a model writes, and how often it is made.
    private static func asterReads(_ root: URL) async throws {
        let bench = AsterChat(root, AsterChat.turns(6))
        await bench.settle()
        Task { try? await bench.conversation.send("Go on") }
        check(await until { bench.conversation.status == .working }, "The turn runs")
        guard let view = bench.aster else { return check(false, "Aster stands there") }
        await bench.settle()
        let looks = view.looks, began = ContinuousClock.now
        bench.layouts = 0
        for word in 0 ..< 150 {
            await bench.engine.say(.textDelta(id: "w", "word\(word) "))
            await bench.rest(15)
        }
        let seconds = began.duration(to: .now) / .seconds(1)
        check(view.act == .writes && Double(view.looks - looks) <= seconds / 0.4 + 4, "While words stream in, the chat is read every 0.4 seconds at the most: \(view.looks - looks) looks in \(String(format: "%.1f", seconds)) s")
        // Fifty agents with a hundred steps each: what one look at them takes.
        var turn = AsterRig.open()
        for agent in 0 ..< 50 {
            turn.items.append(AsterRig.call("agent\(agent)", .other, .running, name: "Task"))
            for step in 0 ..< 100 { turn.items.append(AsterRig.item("s\(agent)-\(step)", .tool(ChatToolCall(name: "Bash", kind: .execute, title: "npm test", input: "{\"command\":\"npm test\"}", inputState: .whole, status: .done)), in: "agent\(agent)")) }
        }
        var past = AsterPast(), spent = Duration.zero
        for _ in 0 ..< 5 {
            let start = ContinuousClock.now
            _ = asterAct(.working, AsterTurn(open: turn, quiet: start), AsterCrew(ChatAgents.of(turn, told: ChatAgents(), folder: "/p")), now: start, &past)
            spent += start.duration(to: .now)
        }
        print(String(format: "NOTE  A look at a turn of 5,050 items with 50 agents takes %.2f ms", spent / .milliseconds(1) / 5))
        await bench.engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { view.act == .finished }, "And its end is the tick")
        await bench.close()
    }
}

// MARK: Pictures

extension AsterChat {
    /// Lets the window come to rest, where nothing may wait.
    func spin(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)); window.contentView?.layoutSubtreeIfNeeded() }
        window.displayIfNeeded()
    }
    func say(_ events: [ChatEvent]) {
        Task { for event in events { await engine.say(event) } }
        spin(0.4)
    }
    /// The window as it looks, two pixels to a point, from its layers: what lies over what is as on a display, the dock's shadow too.
    func picture() -> NSBitmapImageRep? {
        guard let view = window.contentView, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 2, pixelsHigh: Int(view.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                                                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = view.bounds.size
        // Once by AppKit's own way, which has every view draw itself.
        window.effectiveAppearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
        guard let context = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
        context.interpolationQuality = .none
        context.translateBy(x: 0, y: view.bounds.height)
        context.scaleBy(x: 1, y: -1)
        view.layer?.render(in: context)
        return rep
    }
    func save(_ file: URL) throws { try picture()?.representation(using: .png, properties: [:])?.write(to: file) }
    /// Looks at the strip that Aster stands in, down to the window's foot. `through`: pixels of the figures that are another than in
    /// `calm`, where the column is at its end and nothing is under them. `loud`: pixels in their gaps and right at their edge where what
    /// passes shows with more than half its strength. `beside`: pixels beyond their ground that are another than without Aster, and
    /// where. `under`: something of the column is where they stand.
    static func compare(_ one: NSBitmapImageRep, _ calm: NSBitmapImageRep, _ other: NSBitmapImageRep?, _ view: AsterView) -> (through: Int, loud: Int, beside: Int, under: Bool, box: CGRect) {
        let place = view.convert(view.bounds, to: nil), cell = view.size.cell, pixels = Int(cell * 2)
        let figures = view.figures.map { AsterShape(frame: $0.frame.offsetBy(dx: place.minX, dy: place.minY), cells: $0.cells) }
        guard let a = one.bitmapData, let c = calm.bitmapData else { return (-1, -1, -1, false, .null) }
        let b = other?.bitmapData, wide = one.pixelsWide, high = one.pixelsHigh, row = one.bytesPerRow
        func apart(_ one: UnsafeMutablePointer<UInt8>, _ two: UnsafeMutablePointer<UInt8>, _ x: Int, _ y: Int) -> Int {
            let k = (high - 1 - y) * row + x * 4
            return (0 ..< 3).map { abs(Int(one[k + $0]) - Int(two[k + $0])) }.max() ?? 0
        }
        let fade = AsterGroundView.fade, grounds = figures.map { (from: $0.frame.insetBy(dx: -fade, dy: -fade), cover: AsterGroundView.cover($0.cells, pixels: pixels), wide: $0.cells.wide * pixels + Int(fade) * 4) }
        // Inside the composer's card, whose edge is drawn a little otherwise with a view in it where no window is on a display.
        let card = CGRect(x: view.window.map { $0.frame.width - place.maxX } ?? 0, y: 20, width: 0, height: place.minY - 22).union(CGRect(x: place.maxX, y: 20, width: 0, height: place.minY - 22))
        var (through, loud, beside, under, box) = (0, 0, 0, false, CGRect.null)
        for y in 0 ..< Int(place.maxY + 30) * 2 {
            for x in 0 ..< wide {
                let point = CGPoint(x: (CGFloat(x) + 0.5) / 2, y: (CGFloat(y) + 0.5) / 2)
                // How many cells it is from the nearest figure: 0 in it, 1 beside it, 9 further away.
                var near = 9
                if point.y > place.minY {
                    for figure in figures where figure.frame.insetBy(dx: -8, dy: -8).contains(point) {
                        let (i, j) = (Int(((point.x - figure.frame.minX) / cell).rounded(.down)), Int(((figure.frame.maxY - point.y) / cell).rounded(.down)))
                        for reach in 0 ... 1 where reach < near {
                            if (-reach ... reach).contains(where: { dy in (-reach ... reach).contains { figure.cells.has(i + $0, j + dy) } }) { near = reach }
                        }
                    }
                }
                let passes = b.map { apart($0, c, x, y) } ?? 0
                if near == 0 {
                    if apart(a, c, x, y) > 2 { through += 1 }
                    if passes > 24 { under = true }
                } else if near == 1 {
                    if b != nil, Double(apart(a, c, x, y)) > Double(passes) * 0.55 + 4 { loud += 1 }
                } else if card.contains(point) ? apart(a, c, x, y) > 2 : point.y > place.minY + 1 && b.map({ apart(a, $0, x, y) > 2 }) == true
                            && !grounds.contains(where: { $0.from.contains(point) && $0.cover[Int(($0.from.maxY - point.y) * 2) * $0.wide + Int((point.x - $0.from.minX) * 2)] > 0 }) {
                    beside += 1
                    box = box.union(CGRect(x: point.x, y: point.y, width: 0.5, height: 0.5))
                }
            }
        }
        return (through, loud, beside, under, box)
    }
    /// How many cells of the big star and its thing don't have the drawing's colour in the window, and how many there are.
    func dimmed(_ act: AsterAct) -> (Int, Int) {
        guard let picture = picture(), let aster else { return (-1, 0) }
        let place = aster.convert(aster.star.frame, to: nil), cells = AsterFilm.still(act), ink = AsterInk.of(aster.effectiveAppearance, strong: false)
        var (off, all) = (0, 0)
        for y in 0 ..< cells.high {
            for x in 0 ..< cells.wide {
                guard let colour = ink.colour(cells[x, y]) else { continue }
                var pixel = [Int](repeating: 0, count: 5)
                picture.getPixel(&pixel, atX: Int((place.minX + (CGFloat(x) + 0.5) * aster.size.cell) * 2), y: picture.pixelsHigh - Int((place.maxY - (CGFloat(y) + 0.5) * aster.size.cell) * 2))
                all += 1
                if (0 ..< 3).contains(where: { abs(pixel[$0] - Int(colour >> UInt32(16 - $0 * 8) & 255)) > 3 }) { off += 1 }
            }
        }
        return (off, all)
    }
}

extension Tests {
    /// Aster at its place in the Chat view, in dark, light and with Increase Contrast, into build/aster.
    static func renderAsterPlace(_ store: Store) throws {
        let folder = URL(fileURLWithPath: "build/aster"), root = store.dir
        try renderAsterSettings(root)
        let run = "npm test -- --reporter dot cart receipt"
        let command: [ChatEvent] = [.text(id: "s", "I look at how the total is rounded, and run the tests."), .toolStarted(id: "r", name: "Read", kind: .read, title: "src/cart.ts"), .toolFinished(id: "r", output: "84 lines", failed: false),
                                    .toolStarted(id: "b", name: "Bash", kind: .execute, title: run), .toolInput(id: "b", "{\"command\":\"\(run)\"}")]
        let plan: ChatEvent = .plan(id: "p", [ChatTodo(text: "Find where the total is rounded", status: .done), ChatTodo(text: "Round once, at the end", status: .active), ChatTodo(text: "Run the tests", status: .pending)])
        let scenes: [(name: String, size: CGSize, events: [ChatEvent])] = [
            ("command", CGSize(width: 760, height: 520), command + [.toolUpdated(id: "b", ChatToolUpdate(status: .running))]),
            ("asks-smallest", CGSize(width: 520, height: 430), command + [.approval(id: "q", ChatApproval(tool: "b", kind: .execute, summary: "Run " + run, options: [.once, .session, .deny]))]),
            ("plan-edits", CGSize(width: 760, height: 520), [plan, .text(id: "s", "I round it once."), .toolStarted(id: "e", name: "Edit", kind: .edit, title: "src/cart.ts")]),
            ("agents-narrow", CGSize(width: 360, height: 640), [.text(id: "s", "I split this among ten agents.")] + (0 ..< 10).flatMap { [ChatEvent.toolStarted(id: "a\($0)", name: "Agent", kind: .other, title: "Check part \($0 + 1)"),
                                                                                                                                                    .toolInput(id: "a\($0)", "{\"description\":\"Check part \($0 + 1)\"}"), .toolUpdated(id: "a\($0)", ChatToolUpdate(status: .running))] }),
            ("list", CGSize(width: 440, height: 520), [.text(id: "s", "I look at"), .turnEnded(.endTurn, usage: nil)]),
            ("finished", CGSize(width: 760, height: 520), [.text(id: "s", "The total is rounded once now, at the end, and all 41 tests pass."), .turnEnded(.endTurn, usage: nil)]),
            ("went-wrong", CGSize(width: 760, height: 520), [.text(id: "s", "I look at"), .turnEnded(.error("The model refuses this request: the context is full."), usage: nil)]),
        ]
        // Scrolled up over wide things, with one Aster and with ten agents, in a wide window and in the narrowest.
        let ten = (0 ..< 10).flatMap { [ChatEvent.toolStarted(id: "a\($0)", name: "Agent", kind: .other, title: "Check part \($0 + 1)"), .toolInput(id: "a\($0)", "{\"description\":\"Check part \($0 + 1)\"}"), .toolUpdated(id: "a\($0)", ChatToolUpdate(status: .running))] }
        for (look, dark, strong) in [("dark", true, false), ("light", false, false), ("dark-contrast", true, true)] {
            ChatColumn.strong = strong
            defer { ChatColumn.strong = false }
            for (name, size, events, ups) in [("one", CGSize(width: 760, height: 520), command, [CGFloat(5), 170, 293, 647]), ("ten", CGSize(width: 760, height: 520), ten, [500, 526]), ("ten-narrow", CGSize(width: 360, height: 640), ten, [700])] where !strong || name != "ten-narrow" {
                let bench = AsterChat(root, AsterChat.mixed, size: size, dark: dark)
                bench.spin(0.4)
                Task { try? await bench.conversation.send("Check every part of the shop.") }
                bench.spin(0.4)
                bench.say(events)
                bench.spin(name == "one" ? 1.2 : 7.5)
                bench.conversation.sends += 1
                bench.spin(0.6)
                let end = bench.column.map { ChatScrollEnd($0).offset } ?? 0
                for up in ups {
                    bench.scroll(to: end - up)
                    bench.spin(0.5)
                    bench.scroll(to: end - up)
                    bench.spin(0.1)
                    try bench.save(folder.appendingPathComponent("up-\(name)-\(Int(up))-\(look).png"))
                }
                check(bench.aster?.isHidden == false && bench.patch?.lies == 1, "Drew Aster over a chat that is scrolled up: \(name), \(look): \(String(describing: bench.aster?.act)), \(bench.aster?.figures.count ?? 0) figures")
                bench.window.contentView = nil
                bench.window.close()
            }
        }
        for (look, dark, strong) in [("dark", true, false), ("light", false, false), ("dark-contrast", true, true), ("light-contrast", false, true)] {
            ChatColumn.strong = strong
            defer { ChatColumn.strong = false }
            for scene in scenes where !strong || scene.name != "plan-edits" && scene.name != "list" {
                let bench = AsterChat(root, AsterChat.turns(3, long: 1), size: scene.size, dark: dark)
                bench.spin(0.4)
                Task { try? await bench.conversation.send("The total in the cart is sometimes a cent too high. Find out why and fix it.") }
                bench.spin(0.4)
                bench.say(scene.events)
                bench.spin(1.2)
                bench.conversation.sends += 1
                // The agents come one after the other: seen anew, they stand there.
                bench.aster?.shown = false
                bench.aster?.shown = true
                bench.spin(0.5)
                if scene.name == "list" { bench.conversation.draft = "/"; bench.spin(0.5) }
                try bench.save(folder.appendingPathComponent("place-\(scene.name)-\(look).png"))
                check(bench.aster?.isHidden == (scene.name == "list"), "Drew Aster in the Chat view: \(scene.name), \(look): \(String(describing: bench.aster?.act))")
                bench.window.contentView = nil
                bench.window.close()
            }
        }
    }
}
