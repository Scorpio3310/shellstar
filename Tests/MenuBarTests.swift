import AppKit

/// The menu bar's mark while a chat works: that it looks as drawn in one piece, and that the app has nothing to do for its turning.
/// Nothing here comes near a menu bar: the button stands in a window that is never shown.
@MainActor private final class BarButton: NSButton {
    var pictures = 0, drawings = 0
    override var image: NSImage? { didSet { pictures += 1 } }
    override func draw(_ rect: NSRect) { drawings += 1; super.draw(rect) }
}

extension Tests {
    static func menuBarMark(_ root: URL) async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 24), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let button = BarButton(frame: NSRect(x: 10, y: 1, width: 40, height: 22))
        button.isBordered = false
        window.contentView?.wantsLayer = true
        window.contentView?.addSubview(button)
        let state = PickerState(store: Store(root.appendingPathComponent("menubar")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, setup: ChatSetup())
        var left = 0
        let item = MenuBarItem(state: state, place: { MenuBarItem.Place(button: button, leave: { left += 1 }) })
        item.begin()
        /// What shows of the button, two pixels to a point: how dense each is.
        func pixels() -> [Int] {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let wide = Int(button.bounds.width) * 2, high = Int(button.bounds.height) * 2
            guard let layer = button.layer, let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return [] }
            context.translateBy(x: 0, y: CGFloat(high))
            context.scaleBy(x: 2, y: -2)
            layer.render(in: context)
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            return (0 ..< wide * high).map { Int(bytes[$0 * 4 + 3]) }
        }
        func apart(_ a: [Int], _ b: [Int]) -> Int { a.isEmpty || a.count != b.count ? .max : zip(a, b).map { abs($0 - $1) }.max() ?? .max }
        var star: MenuBarStar? { button.subviews.compactMap { $0 as? MenuBarStar }.first }
        let calm = pixels()
        check(calm.contains { $0 > 100 } && star == nil && item.shown, "With no chat at work the button's picture is the whole mark")

        let working = OpenChat.still(folder: "/tmp/coffee-store", model: large, phase: .running, title: "Refactor the parser", activity: .working)
        state.terminals.add(working)
        check(await until { star != nil } && item.tally.working == 1, "While a chat works the asterisk is drawn on its own")
        guard let turning = star else { return }
        let whole = pixels()
        check(apart(calm, whole) <= 8, "Upright, it looks as the mark in one piece: \(apart(calm, whole))")
        // Each step as it was drawn before, by the picture that has it turned.
        var off: [String] = []
        for frame in 0 ..< MenuBarMark.frames {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            turning.shape.path = MenuBarMark.asterisk(frame: frame)
            CATransaction.commit()
            let split = pixels()
            let bare = button.image
            button.image = MenuBarMark.image(item.tally, frame: frame)
            turning.isHidden = true
            let one = pixels()
            button.image = bare
            turning.isHidden = false
            if apart(split, one) > 8 { off.append("\(frame): \(apart(split, one))") }
        }
        check(off.isEmpty, "And so at each of its steps: \(off.joined(separator: ", "))")
        let turn = turning.shape.animation(forKey: MenuBarStar.name) as? CAKeyframeAnimation
        check(turn?.values?.count == MenuBarMark.frames && turn?.duration == 1 && turn?.repeatCount == .infinity && turn?.calculationMode == .discrete,
              "Core Animation turns it, ten steps a second")
        _ = pixels()
        let before = (button.pictures, button.drawings)
        for _ in 0 ..< 12 {
            try await Task.sleep(for: .milliseconds(100))
            window.displayIfNeeded()
        }
        check(button.pictures == before.0 && button.drawings == before.1,
              "While it turns the button gets no new picture and is not drawn: \(button.pictures - before.0) pictures, \(button.drawings - before.1) drawings in 1.2 seconds")

        // A chat that waits beside it: the badge makes the picture wider.
        turning.shape.path = MenuBarMark.asterisk(frame: 0)
        let waiting = OpenChat.still(folder: "/tmp/coffee-store", model: large, phase: .running, attention: true)
        state.terminals.add(waiting)
        check(await until { item.tally.waiting == 1 }, "A chat waits too")
        for wide in [40.0, 57.0] {
            button.setFrameSize(NSSize(width: wide, height: 22))
            let split = pixels(), bare = button.image
            button.image = MenuBarMark.image(item.tally)
            turning.isHidden = true
            let one = pixels()
            button.image = bare
            turning.isHidden = false
            check(apart(split, one) <= 8, "With the badge, \(Int(wide)) wide, the asterisk stands where the mark has it: \(apart(split, one))")
        }
        for chat in [working, waiting] { state.terminals.close(chat) }
        check(await until { item.tally == ChatTally() && star == nil }, "Once none works, the picture is whole again")
        button.setFrameSize(NSSize(width: 40, height: 22))
        check(apart(calm, pixels()) == 0, "And as it was")
        MenuBarMark.show(ChatTally(running: 1, working: 1), still: true, in: button)
        check(star == nil, "For whoever wants less motion nothing turns")
        state.setMenuBar(false)
        check(await until { left == 1 && !item.shown }, "Turned off, the item leaves its place")
        window.contentView = nil
        window.close()
    }
}
