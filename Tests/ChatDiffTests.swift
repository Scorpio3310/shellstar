import SwiftUI
import AppKit

/// The boxes of a diff, and the sheet of a chat's changes with many of them: that a step of the scroll draws the strip that comes
/// into view and nothing else, that no file is missing where one was folded, and the shades at the sides.
extension Tests {
    private static func python(_ count: Int, seed: Int = 0) -> [DiffModel.Line] {
        (0 ..< count).map { index in
            let n = index + seed * 31
            let text = switch n % 5 {
            case 0: "def price_\(n)(items, rate=0.22):"
            case 1: n % 45 == 1 ? "    ROWS = [" + (0 ..< 20).map { "(\"item-\($0)\", \($0 * 7).50, True)" }.joined(separator: ", ") + "]" : "    total = sum(i.price for i in items)"
            case 2: "    # Rounded once, at the end."
            case 3: ""
            default: "    return total * (1 + rate)"
            }
            return DiffModel.Line(kind: .added, text: text)
        }
    }
    @MainActor private static func within<Kind: NSView>(_ view: NSView, _ kind: Kind.Type) -> [Kind] { ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { within($0, kind) } }
    @MainActor private static func shown(_ view: some View, _ size: CGSize, _ look: NSAppearance.Name = .aqua) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: look)
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        window.contentView = host
        return window
    }
    @MainActor private static func close(_ window: NSWindow) { window.contentView = nil; window.close() }

    /// Part of SHELLSTAR_TEST_ONLY=scrolling, and all of SHELLSTAR_TEST_ONLY=diffs. `alive`: the main thread has come round.
    @MainActor static func chatDiffs(_ root: URL, alive: @escaping () -> Void = {}) async throws {
        func rest(_ window: NSWindow, _ times: Int = 8) async throws {
            for _ in 0 ..< times {
                try await Task.sleep(for: .milliseconds(12))
                window.contentView?.layoutSubtreeIfNeeded()
                window.contentView?.displayIfNeeded()
                CATransaction.flush()
                alive()
            }
        }
        try await chatDiffBox(rest)
        try await chatDiffShades(rest)
        try await chatReviewScroll(root, rest)
    }

    // MARK: One box

    @MainActor private static func chatDiffBox(_ rest: (NSWindow, Int) async throws -> Void) async throws {
        let lines: [DiffModel.Line] = [.init(kind: .context, text: "func total() -> Int {"), .init(kind: .removed, text: "\tlet name = \"stara vrednost\""), .init(kind: .added, text: "\tlet name = \"新しい値 🎉 čšž\""),
                                       .init(kind: .added, text: ""), .init(kind: .added, text: "\treturn 1\r"), .init(kind: .context, text: "}")]
        let diff = DiffModel(path: "/p/Total.swift", hunks: [DiffModel.Hunk(oldStart: 41, newStart: 41, lines: lines), DiffModel.Hunk(oldStart: 1_234, newStart: 1_235, lines: [.init(kind: .added, text: "let last = 0")])])
        let window = shown(ChatDiffView(diff: diff).frame(width: 420).frame(maxHeight: .infinity, alignment: .top), CGSize(width: 420, height: 240))
        defer { close(window) }
        try await rest(window, 6)
        guard let box = within(window.contentView!, ChatDiffBox.self).first, let layout = box.text.layoutManager, let storage = box.text.textStorage else { return check(false, "A diff is one view") }
        let line = box.measures.line, words = storage.string as NSString
        var starts = [0]
        words.enumerateSubstrings(in: NSRange(location: 0, length: words.length), options: [.byParagraphs, .substringNotRequired]) { _, _, whole, _ in starts.append(NSMaxRange(whole)) }
        let tops = starts.dropLast().map { layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: min($0, words.length - 1)), effectiveRange: nil).minY / line }
        let bases = starts.dropLast().filter { $0 < words.length && words.character(at: $0) != 10 }.map { layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: $0)).y }
        check(starts.count == 9 && zip(tops, 0...).allSatisfy { abs($0 - CGFloat($1)) < 0.01 } && Set(bases.map { ($0 * 10).rounded() }).count == 1 && line == 17 && box.frame.height == 8 * line + 10,
              "Every line stands beside its number and is as tall as the others, whatever letters are in it: \(tops), \(bases), \(box.frame.height)")
        check(words.contains("return 1‹U+000D›") && !words.contains("\n+") && !words.contains("42"), "What does not show is marked, and the numbers and signs are not in the text")
        box.text.setSelectedRange(NSRange(location: starts[0], length: starts[2] - 1))
        let board = NSPasteboard(name: NSPasteboard.Name("shellstar-diff-\(getpid())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        // As Copy does it, on a pasteboard of its own.
        board.declareTypes(box.text.writablePasteboardTypes, owner: nil)
        let wrote = box.text.writeSelection(to: board, types: box.text.writablePasteboardTypes), copied = board.string(forType: .string) ?? ""
        check(wrote && copied == "func total() -> Int {\n\tlet name = \"stara vrednost\"", "Several lines are selected and copied at once, as the code they are: \(wrote) \(copied.debugDescription) \(box.text.writablePasteboardTypes.map(\.rawValue))")
        let keyword = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, plain = storage.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? NSColor
        check(keyword == ChatSyntax.inks[.keyword] && keyword != plain, "The code has its colours")
        let said = (box.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityValue() as? String }
        check(said.count == 8 && said[0] == "Line 41: func total() -> Int {" && said[1].hasPrefix("Removed line 42: ") && said[3] == "Added line 43: empty" && said[6] == "More of the file between" && said[7] == "Added line 1235: let last = 0",
              "VoiceOver hears each line with its number and what became of it: \(said)")
        check(!box.text.canBecomeKeyView && box.text.acceptsFirstResponder, "Tab goes past the code, and a click takes the keys")

        final class Keys: NSView { var got: [UInt16] = []; override func keyDown(with event: NSEvent) { got.append(event.keyCode) } }
        let above = Keys(frame: NSRect(x: 0, y: 0, width: 100, height: 40)), code = ChatDiffTextView.make()
        above.addSubview(code)
        for (key, letter) in [(UInt16(36), "\r"), (76, "\u{3}")] {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: key) { code.keyDown(with: event) }
        }
        check(above.got == [36, 76], "Return in the code is for the button that Return presses: \(above.got)")

        // What a gesture moves: the box sideways, and what it stands in up and down.
        final class Around: NSView { var got = 0; override func scrollWheel(with event: NSEvent) { got += 1 } }
        func wheel(_ x: Int32, _ y: Int32, lines: Bool = false, shift: Bool = false) -> NSEvent? {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: lines ? .line : .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)
            if shift { event?.flags = .maskShift }
            return event.flatMap(NSEvent.init(cgEvent:))
        }
        let around = Around(frame: NSRect(x: 0, y: 0, width: 300, height: 60)), wide = NSView(frame: .zero), side = ChatSideways(wide)
        around.addSubview(side)
        side.frame = around.bounds
        side.show(CGSize(width: 900, height: 60))
        guard let down = wheel(0, -12), let across = wheel(-12, 0) else { return check(false, "A wheel is made up") }
        side.scrollWheel(with: down)
        let first = around.got
        side.scrollWheel(with: across)
        let second = around.got
        // macOS turns the wheel of a mouse sideways with Shift.
        if let turned = wheel(0, -3, lines: true, shift: true) { side.scrollWheel(with: turned) }
        check(around.got == second, "A mouse's wheel with Shift goes sideways too")
        side.show(CGSize(width: 200, height: 60))
        side.scrollWheel(with: across)
        check(first == 1 && second == 1 && around.got == 2, "Up and down goes on to what the box stands in, sideways stays, and where all shows that goes on too: \(first), \(second), \(around.got)")
    }

    // MARK: The shades

    @MainActor private static func chatDiffShades(_ rest: (NSWindow, Int) async throws -> Void) async throws {
        let long = "let discounts = [" + (0 ..< 14).map { "\"CODE\($0)\": 0.\($0)" }.joined(separator: ", ") + "]"
        let diff = DiffModel(path: "/p/Total.swift", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .added, text: long), .init(kind: .added, text: "}"), .init(kind: .context, text: "")])])
        let boxes: [(String, AnyView)] = [("a diff", AnyView(ChatDiffView(diff: diff))), ("a code block", AnyView(ChatCodeBlock(code: long))), ("an output", AnyView(ChatOutputView(output: long + "\nTests  3 passed (3)")))]
        for (name, box) in boxes {
            let window = shown(box.frame(width: 420).frame(maxHeight: .infinity, alignment: .top), CGSize(width: 420, height: 160))
            defer { close(window) }
            try await rest(window, 8)
            guard let scroll = within(window.contentView!, NSScrollView.self).first(where: { $0.documentView!.frame.width > $0.contentView.bounds.width + 40 }) else { check(false, "\(name) scrolls sideways"); continue }
            let clip = scroll.contentView, far = scroll.documentView!.frame.width - clip.bounds.width
            /// How much of the text shows at the very edges, from 0 to 1.
            func edges() -> (left: CGFloat, right: CGFloat) {
                guard let mask = clip.layer?.mask as? CAGradientLayer, let colours = mask.colors as? [CGColor], colours.count == 4, mask.frame.width == clip.bounds.width, mask.frame.minX == clip.bounds.minX else { return (1, 1) }
                return (colours[0].alpha, colours[3].alpha)
            }
            var seen: [(CGFloat, CGFloat)] = []
            for place in [0, 14, far / 2, far - 14, far] {
                clip.scroll(to: NSPoint(x: place, y: clip.bounds.minY))
                scroll.reflectScrolledClipView(clip)
                try await rest(window, 2)
                seen.append(edges())
            }
            let wanted: [(CGFloat, CGFloat)] = [(1, 0), (0.5, 0), (0, 0), (0, 0.5), (0, 1)]
            check(zip(seen, wanted).allSatisfy { abs($0.0 - $1.0) < 0.05 && abs($0.1 - $1.1) < 0.05 }, "The text of \(name) fades at each side where it goes on, and only there: \(seen)")
        }
        // The grounds and the numbers are not of what scrolls.
        let window = shown(ChatDiffView(diff: diff).frame(width: 420).frame(maxHeight: .infinity, alignment: .top), CGSize(width: 420, height: 80))
        defer { close(window) }
        try await rest(window, 8)
        guard let box = within(window.contentView!, ChatDiffBox.self).first else { return check(false, "A diff is one view") }
        func pixels() -> (Int, Int) -> [Int] {
            let context = CGContext(data: nil, width: 840, height: 160, bitsPerComponent: 8, bytesPerRow: 3_360, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: 2, y: 2)
            if !window.contentView!.isFlipped { context.translateBy(x: 0, y: 80); context.scaleBy(x: 1, y: -1) }
            window.contentView!.layer!.render(in: context)
            let bytes = Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 160 * 3_360))
            return { x, y in (0 ..< 3).map { Int(bytes[(159 - y) * 3_360 + x * 4 + $0]) } }
        }
        func strip(_ picture: (Int, Int) -> [Int], _ columns: Range<Int>) -> [[Int]] { stride(from: 12, to: 100, by: 1).flatMap { y in columns.map { picture($0, y) } } }
        let start = pixels(), clip = box.side.contentView
        clip.scroll(to: NSPoint(x: 200, y: 0))
        box.side.reflectScrolledClipView(clip)
        try await rest(window, 3)
        let moved = pixels(), gutter = Int(box.gutter) * 2 - 2
        check(strip(start, 0 ..< gutter) == strip(moved, 0 ..< gutter) && strip(start, gutter + 40 ..< 700) != strip(moved, gutter + 40 ..< 700), "The numbers and the signs stay as the code goes sideways")
        // Row 1 is "}": green, with nothing in it at the right.
        let rows = (start(836, 14), start(836, 60), start(500, 60))
        check(rows.1 == rows.2 && rows.0[1] > rows.0[0] && zip(rows.0, rows.2).allSatisfy { abs($0 - $1) <= 3 }, "The green goes on to the edge, also behind the text that fades there: \(rows)")
        let brief = shown(ChatDiffView(diff: DiffModel(path: "a.py", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .added, text: "x = 1")])])).frame(width: 420), CGSize(width: 420, height: 60))
        defer { close(brief) }
        try await rest(brief, 6)
        check(within(brief.contentView!, ChatDiffBox.self).first.map { $0.side.contentView.layer?.mask == nil } == true, "Where all of it shows there is no mask")
    }

    // MARK: The sheet

    @MainActor private static func chatReviewScroll(_ root: URL, _ rest: (NSWindow, Int) async throws -> Void) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("diffs")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        func sheet(_ files: [DiffModel]) async throws -> (NSWindow, NSScrollView, ChatSessionController)? {
            let fake = FakeChatEngine(), conversation = ChatSessionController(harness: "claude", folder: "/tmp/coffee-store", model: large, session: nil) { _ in fake }
            var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/tmp/coffee-store", model: large, permission: .ask))
            chat.apply(.turnStarted(id: "turn"))
            for (index, file) in files.enumerated() {
                chat.apply(.toolStarted(id: "edit-\(index)", name: "Write", kind: .edit, title: file.path))
                chat.apply(.toolUpdated(id: "edit-\(index)", ChatToolUpdate(diffs: [file])))
                chat.apply(.toolFinished(id: "edit-\(index)", output: "", failed: false))
            }
            chat.apply(.turnEnded(.endTurn, usage: nil))
            conversation.load(ChatHistory(turns: chat.turns))
            let window = shown(ChatReviewSheet(state: state, conversation: conversation).frame(width: 760, height: 620), CGSize(width: 760, height: 620))
            try await rest(window, 12)
            guard let list = within(window.contentView!, ScrollKeys.Watcher.self).first?.enclosingScrollView else { check(false, "The sheet scrolls"); return nil }
            return (window, list, conversation)
        }
        func layers(_ layer: CALayer?) -> Int { layer.map { 1 + ($0.sublayers ?? []).reduce(0) { $0 + layers($1) } } ?? 0 }
        func file(_ name: String, _ count: Int, _ seed: Int, hunks: Int = 1) -> DiffModel {
            DiffModel(path: "/tmp/coffee-store/tools/\(name).py", hunks: (0 ..< hunks).map { DiffModel.Hunk(oldStart: $0 * 300 + 1, newStart: $0 * 300 + 1, lines: python(count / hunks, seed: seed + $0)) }, created: hunks == 1)
        }

        // One long file among others.
        guard let (window, list, conversation) = try await sheet([file("long", 1_500, 1)] + (0 ..< 11).map { file("part_\($0)", 60 + $0 * 7, $0, hunks: $0 % 4 == 3 ? 4 : 1) }) else { return }
        let clip = list.contentView, sheetView = window.contentView!
        func go(_ place: CGFloat, _ times: Int = 1) async throws { clip.scroll(to: NSPoint(x: 0, y: place)); list.reflectScrolledClipView(clip); try await rest(window, times) }
        var most = 0, lengths: Set<CGFloat> = [], drawn = 0, strips: CGFloat = 0, steps = 0
        for _ in 0 ..< 60 {
            let boxes = within(sheetView, ChatDiffBox.self), before = boxes.map { ($0.drawn, $0.text.drawn) }
            try await go(clip.bounds.minY + 40)
            for (box, was) in zip(boxes, before) { drawn += box.drawn - was.0; strips += box.text.drawn - was.1 }
            steps += 1
        }
        check(drawn <= steps * 6 && strips <= CGFloat(steps) * 60, "A step of 40 in a file of 1,500 lines draws the lines that come into view: \(drawn) lines and \(Int(strips)) points of text in \(steps) steps")
        try await go(0, 3)
        while clip.bounds.maxY < list.documentView!.frame.height - 1 {
            try await go(min(clip.bounds.minY + 400, list.documentView!.frame.height - clip.bounds.height))
            most = max(most, layers(sheetView.layer))
            lengths.insert(list.documentView!.frame.height)
        }
        check(most < 500, "All of the sheet scrolled through, there are never more than some hundred layers: \(most)")
        check((lengths.max() ?? 0) - (lengths.min() ?? 0) <= 12, "A file that comes into view is as tall as it was taken for, so that nothing jumps: \(lengths.sorted())")

        // In the middle of the long file.
        try await go(9_000, 4)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        try await rest(window, 4)
        func frame(_ element: Element) -> NSRect {
            let object = element.object, asked = NSSelectorFromString("accessibilityFrame")
            guard object.responds(to: asked) else { return .zero }
            typealias Ask = @convention(c) (AnyObject, Selector) -> NSRect
            return window.convertFromScreen(unsafeBitCast(object.method(for: asked), to: Ask.self)(object, asked))
        }
        let top = clip.convert(clip.bounds, to: nil).maxY
        let head = elements(window).first { $0.text.contains("tools/long.py") }.map(frame)
        check(head.map { $0.maxY <= top + 1 && $0.minY > top - 60 } == true, "Inside a long file its name stays at the top: \(head ?? .zero) under \(top)")

        // Folded by its head up there, the file stays where the person looks.
        if let fold = elements(window).first(where: { $0.text == "Hide the changes" && frame($0).maxY <= top + 1 && frame($0).minY > top - 60 }) {
            _ = fold.press()
            try await rest(window, 25)
            let after = elements(window).first { $0.text.contains("tools/long.py") }.map(frame)
            check(after.map { $0.maxY <= top + 1 && $0.minY > top - 80 } == true, "Folded by the head at the top, a file stays in view: \(after ?? .zero) under \(top)")
            if let open = elements(window).first(where: { $0.text == "Show the changes" }) { _ = open.press() }
            try await rest(window, 25)
            try await go(9_000, 6)
        } else { check(false, "The head at the top folds its file") }

        // A selection drawn past the lower edge takes the sheet along.
        if let code = within(sheetView, ChatDiffTextView.self).first(where: { !$0.visibleRect.isEmpty }) {
            let under = clip.convert(NSPoint(x: 200, y: clip.bounds.maxY + 30), to: nil), was = clip.bounds.minY
            let drag = NSEvent.mouseEvent(with: .leftMouseDragged, location: under, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            let went = drag.map { code.autoscroll(with: $0) }
            try await rest(window, 2)
            check(went == true && clip.bounds.minY > was, "A selection drawn past the edge scrolls the sheet: \(clip.bounds.minY - was)")
        }

        // The keys.
        guard let keys = within(sheetView, ScrollKeys.Watcher.self).first else { return check(false, "The sheet takes keys") }
        let far = list.documentView!.frame.height - clip.bounds.height
        func press(_ key: UInt16, _ flags: NSEvent.ModifierFlags = []) async throws -> CGFloat {
            check(keys.take(key, flags, held: true), "The sheet takes the key \(key)")
            try await rest(window, 2)
            return clip.bounds.minY
        }
        let places = [try await press(115), try await press(125), try await press(121), try await press(116), try await press(126), try await press(119), try await press(126, .command)], page = clip.bounds.height - 40
        check(places == [0, 51, 51 + page, 51, 0, far, 0], "The arrows, Page Up and Down, Home and End scroll it: \(places)")
        check(!keys.take(125, .shift) && !keys.take(0), "and every other key goes on")
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        sheetView.addSubview(field)
        window.makeFirstResponder(field)
        check(!keys.take(125), "A field that is written in keeps its arrows")
        field.removeFromSuperview()
        close(window)
        await conversation.end()

        // Folding, with nothing scrolled.
        let six = [38, 90, 64, 72, 51, 59].enumerated().map { file("part_\($0)", $1, $0) }
        guard let (folding, sheetList, talk) = try await sheet(six) else { return }
        func named() -> [String] { (0 ..< 6).map { "tools/part_\($0).py" }.filter { name in elements(folding).contains { $0.text.contains(name) } } }
        func press(_ words: String) async throws {
            guard let button = elements(folding).first(where: { $0.text == words && $0.role == "AXButton" }) else { return check(false, "There is \(words)") }
            _ = button.press()
            try await rest(folding, 25)
        }
        let whole = sheetList.documentView!.frame.height
        var gaps: [String] = []
        for time in 1 ... 5 {
            try await press("Hide the changes")
            // Folded, a card is 50 with the room under it: the next open one shows as long as there is one.
            let boxes = within(folding.contentView!, ChatDiffBox.self).filter { !$0.visibleRect.isEmpty }
            if time < 6, boxes.isEmpty { gaps.append("\(time) folded: \(named())") }
        }
        check(gaps.isEmpty && named().count == 6, "Folded one after the other from the top, the files under them come into view: \(gaps), \(named().count) names")
        try await press("Fold All")
        let shut = (named().count, within(folding.contentView!, ChatDiffBox.self).count, sheetList.documentView!.frame.height)
        try await press("Open All")
        check(shut.0 == 6 && shut.1 == 0 && shut.2 <= 621 && sheetList.documentView!.frame.height == whole && !within(folding.contentView!, ChatDiffBox.self).isEmpty,
              "Fold All leaves the six names, and Open All has all of it again: \(shut), \(sheetList.documentView!.frame.height) of \(whole)")
        close(folding)
        await talk.end()
    }
}
