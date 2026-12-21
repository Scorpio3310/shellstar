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

extension Tests {
    /// Part of SHELLSTAR_TEST_ONLY=chatmodel.
    @MainActor static func chatSpeed(_ root: URL) async throws {
        try await chatSpeedCode()
        try await chatSpeedMarks()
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
        let (host, window) = stage(HStack { Image(systemName: "sparkle").breathing(still: false); Text("Writing · 0:12") })
        defer { close(window) }
        try await Task.sleep(for: .milliseconds(300))
        host.layouts = 0
        try await Task.sleep(for: .milliseconds(1_000))
        let fade = within(host, BreathingView.self).first?.layer?.animation(forKey: BreathingView.name) as? CABasicAnimation
        check(host.layouts <= 3, "A mark that breathes draws nothing of the window again, frame by frame: \(host.layouts) layouts in a second")
        check(fade?.keyPath == "opacity" && fade?.repeatCount == .infinity && fade?.toValue as? Double == 0.3, "It does breathe, for as long as it shows")
        let chat = OpenChat.still(folder: "/tmp", model: large, tool: "claude", mode: .resume, phase: .running, activity: .working)
        let (row, side) = stage(SidebarMark(chat: chat))
        defer { close(side) }
        try await Task.sleep(for: .milliseconds(300))
        row.layouts = 0
        try await Task.sleep(for: .milliseconds(1_000))
        check(SidebarMood.of(chat) == .working && row.layouts <= 3, "Nor does the sidebar's mark of a chat at work: \(row.layouts) layouts in a second")
        let (still, last) = stage(Image(systemName: "sparkle").breathing(still: true))
        defer { close(last) }
        check(within(still, BreathingView.self).isEmpty, "With Reduce Motion the mark stays still")
    }
}
