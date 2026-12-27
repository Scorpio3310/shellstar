import SwiftUI
import AppKit

// What a turn does now, said once: in the line at its foot, by the mark the step will have in the column, its words and the turn's
// time. A soft light goes over the words for as long as the model or a step is at work.

/// What goes on now, for the line at the turn's foot (`ChatPhaseLine`).
struct ChatNow: Equatable, Sendable {
    var symbol: String
    var words: String
    /// What is said in the code font after them: a command, a path.
    var code = ""
    /// The command whose output the line opens to.
    var command: String?
    /// The call it is about, alone: how long it has printed nothing is said too.
    var call: String?

    /// All of it, as one says it.
    var text: String { code.isEmpty ? words : words + " " + code }

    /// What the calls of a turn that are at work do: one by its own words, "Running npm test", "Adding src/cart.ts", several by their
    /// kinds, "Reading 3 files". A call that is still being written counts: the model may write a file for a minute. Nil while none is.
    /// `folder`: the chat's.
    static func of(_ turn: ChatTurn?, folder: String = "") -> ChatNow? {
        let steps = (turn?.items.suffix(80) ?? []).compactMap { item -> ChatSteps.Step? in
            guard item.parent == nil, case .tool(let call) = item.content, !ChatToolWords.asides.contains(call.name),
                  call.status == .running || call.status == .pending && call.inputState == .streaming else { return nil }
            return ChatSteps.Step(item: item, call: call)
        }
        guard let last = steps.last else { return nil }
        let agents = steps.count { ChatToolWords.delegated($0.call) }
        if agents > 0 { return ChatNow(symbol: "person.2", words: ChatAgentWords.waiting(ChatCrew(working: agents))) }
        guard steps.count == 1 else {
            let tally = ChatRuns.Tally(steps, folder: folder)
            return ChatNow(symbol: ChatRuns.symbol(tally.order.first), words: tally.words(now: true, most: 2))
        }
        var now = said(last.call, folder: folder)
        now.call = last.id
        if last.call.kind == .execute, last.call.status == .running { now.command = last.id }
        return now
    }

    private static func said(_ call: ChatToolCall, folder: String) -> ChatNow {
        func plain(_ text: String) -> String { ChatMarks.shown(TerminalText.plain(text, limit: 200)) }
        var call = call
        let written = call.status == .pending
        call.status = .running
        let title = plain(ChatToolWords.title(call, folder: folder)), symbol = ChatRuns.symbol(ChatRuns.deeds(call, folder: folder).first?.deed)
        // A step in the browser in its own words: "Clicking Add Notebook to Cart".
        if !ChatMCPTool.steps(call, folder: folder).isEmpty, let words = ChatMCPTool.words(call, folder: folder) {
            return ChatNow(symbol: symbol, words: plain(words.title.isEmpty ? words.verb : words.verb + " " + words.title))
        }
        if let (server, tool) = ChatMCPTool.parts(call.name) { return ChatNow(symbol: symbol, words: "Using " + plain(server) + " · " + plain(tool)) }
        if ChatToolWords.guessed(call) { return ChatNow(symbol: symbol, words: "Using " + plain(call.name)) }
        switch call.kind {
        case .execute: return written || title.isEmpty ? ChatNow(symbol: symbol, words: written ? "Writing a command" : "Running a command") : ChatNow(symbol: symbol, words: "Running", code: title)
        case .read: return title.isEmpty ? ChatNow(symbol: symbol, words: "Reading a file") : ChatNow(symbol: symbol, words: "Reading", code: title)
        case .edit: return title.isEmpty ? ChatNow(symbol: symbol, words: "Editing a file") : ChatNow(symbol: symbol, words: ChatToolWords.verb(call, folder: folder), code: title)
        case .search: return title.isEmpty ? ChatNow(symbol: symbol, words: "Searching the project") : ChatNow(symbol: symbol, words: "Searching", code: title)
        case .fetch where ChatToolWords.searches.contains(call.name): return ChatNow(symbol: "magnifyingglass", words: title.isEmpty ? "Searching the web" : "Searching the web for " + title)
        case .fetch: return title.isEmpty ? ChatNow(symbol: symbol, words: "Fetching a page") : ChatNow(symbol: symbol, words: "Fetching", code: title)
        case .other where ChatToolWords.lists.contains(call.name): return ChatNow(symbol: symbol, words: "Updating the to-do list")
        case .other: return ChatNow(symbol: symbol, words: "Using " + plain(call.name.isEmpty ? "a tool" : ChatToolWords.named(call.name)))
        }
    }

    /// What the newest thought is about, by the heading that a summary of it begins with, as Codex's do: "**Reading the cart**".
    static func heading(_ thinking: ChatThinking?) -> String? {
        guard let summary = thinking?.summary, let found = summary.matches(of: /(?m)^[ \t]*(?:\*\*([^*\n]{2,80})\*\*|#{1,4} +([^\n]{2,80}))/).last else { return nil }
        let words = (found.1 ?? found.2 ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " .:#"))
        return words.isEmpty ? nil : ChatMarks.shown(TerminalText.plain(words, limit: 80))
    }
}

// MARK: The light

/// Words with a soft light that goes over them while something works. It stands still with Reduce Motion, in Low Power Mode, with
/// Increase Contrast, and while nothing of the window can be seen. `key`: what the words say; they are drawn a second time only as
/// that changes.
struct ChatLit<Words: View>: View {
    let key: String
    @ViewBuilder let words: () -> Words
    @Environment(\.chatType) private var type
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The words themselves say everything and stay as they are; the light is drawn over them, a hair wider, so that rounding cuts none.
        words().overlay(alignment: .leading) {
            ChatLightLayer(key: "\(key)|\(type.words)|\(scheme)", words: words()).padding(.trailing, -2).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct ChatLightLayer<Words: View>: NSViewRepresentable {
    let key: String
    let words: Words

    func makeNSView(context: Context) -> ChatLightView { ChatLightView() }
    func updateNSView(_ view: ChatLightView, context: Context) {
        view.show(key) { AnyView(words.foregroundStyle(Color(nsColor: ChatLightView.color)).frame(maxWidth: .infinity, alignment: .leading).environment(\.self, context.environment)) }
    }
}

/// The words in the light's colour, of which only a band shows that goes from their beginning to their end, and
/// then nothing for a while. Each time Core Animation is given the way once, in a few places: an animation that goes on for good has
/// the window server look at every frame, also while it stands still, on a Mac that works for the model (see Breathing.swift).
final class ChatLightView: NSView {
    /// The animation's name on the band.
    static let name = "light"
    /// From one light to the next; how wide the band is, and how many places and points it goes a second.
    static let period = 5.0, band: CGFloat = 110, rate = 12.0, speed: CGFloat = 400
    /// How long it is on its way over so many points: no flash over a short word, and at most two seconds over a long line.
    static func way(_ across: CGFloat) -> Double { min(max(Double((across + band) / speed), 1.1), 2) }

    /// Lighter than the words: a quiet grey in light, white in dark.
    static let color = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.92) : NSColor(white: 0.8, alpha: 1) }

    /// Whether the Mac wants things still. The checks set it.
    @MainActor static var still: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast || ProcessInfo.processInfo.isLowPowerModeEnabled
    }
    /// Whether anything of a window can be seen.
    @MainActor static var seen: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }

    private let words = NSHostingView(rootView: AnyView(EmptyView()))
    private let light = CAGradientLayer()
    private var key: String?
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    /// How often the words were drawn, for the checks.
    private(set) var drawn = 0
    private var clock: Timer?
    /// Whether a light comes from time to time.
    var shines: Bool { clock != nil }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        words.sizingOptions = []
        addSubview(words)
        let (clear, full) = (NSColor.clear.cgColor, NSColor.black.cgColor)
        light.colors = [clear, full, clear]
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.actions = ["position": NSNull(), "bounds": NSNull()]
        isHidden = true
        setAccessibilityElement(false)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }

    func show(_ key: String, _ made: () -> AnyView) {
        guard key != self.key else { return }
        self.key = key
        drawn += 1
        words.rootView = made()
    }

    override func layout() {
        super.layout()
        words.frame = bounds
        shine()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for (center, watcher) in watchers { center.removeObserver(watcher) }
        watchers = []
        if let window {
            for (center, name, object) in [(NotificationCenter.default, NSWindow.didChangeOcclusionStateNotification, window as Any?), (.default, .NSProcessInfoPowerStateDidChange, nil),
                                           (NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, nil)] {
                watchers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.shine() } }))
            }
        }
        shine()
    }

    /// Lets the light come from time to time, or takes it away with all that it costs.
    private func shine() {
        guard let window, let layer, bounds.width > 4, !Self.still(), Self.seen(window) else {
            isHidden = true
            clock?.invalidate()
            clock = nil
            light.removeAnimation(forKey: Self.name)
            layer?.mask = nil
            return
        }
        guard clock == nil else { return }
        isHidden = false
        light.position = CGPoint(x: -Self.band, y: bounds.midY)
        layer.mask = light
        // The same moments for every line there is, so that steps that follow each other quickly don't bring a light each.
        let now = Date.timeIntervalSinceReferenceDate
        let clock = Timer(fire: Date(timeIntervalSinceReferenceDate: (now / Self.period).rounded(.up) * Self.period), interval: Self.period, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pass() }
        }
        clock.tolerance = 0.2
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
    }
    /// One light over the words, as wide as they are now.
    func pass() {
        let places = Int(Self.way(bounds.width) * Self.rate), across = bounds.width + Self.band
        light.bounds.size = CGSize(width: Self.band, height: bounds.height)
        light.position = CGPoint(x: -Self.band, y: bounds.midY)
        let go = CAKeyframeAnimation(keyPath: "position.x")
        go.values = (0 ... places).map { across * CGFloat($0) / CGFloat(places) - Self.band / 2 }
        go.calculationMode = .discrete
        go.duration = Double(places + 1) / Self.rate
        light.add(go, forKey: Self.name)
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); shine() }
    // Clicks and the pointer go to what it lies on.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: For VoiceOver

/// Says what a chat before the person does as it changes: a new step once it has gone on for a second, quietly, after whatever is
/// being said, and a step that failed at once. Nothing without VoiceOver.
@MainActor final class ChatSpoken {
    static var listens: () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }
    static var says: (_ words: String, _ first: Bool) -> Void = { words, first in
        var said = AttributedString(words)
        said.accessibilitySpeechAnnouncementPriority = first ? .default : .low
        AccessibilityNotification.Announcement(said).post()
    }
    /// So long a step has to go on to be said.
    static var patience = Duration.seconds(1)
    private var waits: Task<Void, Never>?

    func now(_ words: String?) {
        waits?.cancel()
        guard let words, Self.listens() else { return }
        waits = Task { @MainActor in
            try? await Task.sleep(for: Self.patience)
            if !Task.isCancelled { Self.says(words, false) }
        }
    }
    func failed(_ call: ChatToolCall, folder: String) {
        guard Self.listens() else { return }
        let what = (ChatToolWords.verb(call, folder: folder) + " " + ChatToolWords.title(call, folder: folder)).trimmingCharacters(in: .whitespaces)
        Self.says([what + ", " + (ChatToolWords.fell(call) ?? "failed"), ChatToolWords.why(call)].compactMap { $0 }.joined(separator: ". "), true)
    }
    func hush() { waits?.cancel() }
}
