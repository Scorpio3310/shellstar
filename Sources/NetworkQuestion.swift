import SwiftUI

// The question before a site is let through although the internet is blocked. It says for whom and what it costs, and offers
// this chat or the whole project. Only then is the site tried, as its name may be a program's own words, which looking it up
// would send out. A provider that answers for its other sites as well is said, and so is a site that can't be tried: then the
// person decides once more.

struct NetQuestion: View {
    enum Scope: Equatable { case chat, always }
    enum Moment: Equatable {
        case asks
        case tries(Scope)
        case shares(Scope)
        case fails(Scope, String)
        var scope: Scope? {
            switch self {
            case .asks: nil
            case .tries(let scope), .shares(let scope), .fails(let scope, _): scope
            }
        }
    }
    let site: String
    /// Whom it is for: commands, the harness itself, or both.
    let whom: Set<NetAllowance>
    let harness: String
    /// The project that Always is said for. Nil for a chat without one.
    var project: String?
    /// Not for one chat: in the project's own sheet.
    var projectOnly = false
    /// It is stored. Else it counts only until the app quits.
    var keeps = true
    let tryOut: (String) async -> NetTry
    let allow: (_ scope: Scope, _ shares: Bool) -> Void
    let close: () -> Void
    @State var moment = Moment.asks
    /// Since when this moment is there.
    @State private var since = ContinuousClock.now

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Allow \(NetName.cut(site, 64))?").font(.system(size: 13, weight: .semibold)).help(site.count > 64 ? NetName.shown(site) : "").accessibilityAddTraits(.isHeader)
            Text(NetworkWords.question(moment, site: site, whom: whom, keeps: keeps, harness: harness)).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            switch moment {
            case .asks:
                VStack(spacing: 6) {
                    if !projectOnly {
                        Button { press { moment = .tries(.chat) } } label: { Text("Allow for This Chat").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                    if let project {
                        Button { press { moment = .tries(.always) } } label: { Text("Always in \(project)").lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity) }
                    }
                }
            case .tries:
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Trying \(NetName.cut(site, 30))…").font(.system(size: 12)).foregroundStyle(ChatInk.secondary).lineLimit(1)
                }
                .frame(minHeight: 24)
            case .shares(let scope):
                HStack(spacing: 6) {
                    wide("Cancel", close).keyboardShortcut(.cancelAction)
                    wide("Allow Anyway") { done(scope, shares: true) }
                }
            case .fails(let scope, _):
                VStack(spacing: 6) {
                    wide("Try Again") { moment = .tries(scope) }.keyboardShortcut(.defaultAction)
                    HStack(spacing: 6) {
                        wide("Cancel", close).keyboardShortcut(.cancelAction)
                        wide("Allow Anyway") { done(scope, shares: true) }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(width: 268, alignment: .leading)
        .background(TakesKeys { enter() })
        // Ends with the view: closing the question leaves nothing behind.
        .task(id: moment) {
            guard case .tries(let scope) = moment else { return }
            let found = await tryOut(site)
            guard !Task.isCancelled else { return }
            switch found {
            case .fine: done(scope, shares: false)
            case .shares: moment = .shares(scope)
            case .unreachable(let why): moment = .fails(scope, why)
            }
        }
        .onAppear { since = .now }
        .onChange(of: moment) { _, now in
            since = .now
            guard now != .asks else { return }
            if case .tries = now { AccessibilityNotification.Announcement("Trying \(NetName.cut(site))").post() } else {
                AccessibilityNotification.Announcement(NetworkWords.question(now, site: site, whom: whom, keeps: keeps, harness: harness)).post()
            }
        }
    }
    /// Return, where macOS doesn't take it to the default button by itself.
    private func enter() {
        switch moment {
        case .asks: press { moment = .tries(projectOnly ? .always : .chat) }
        case .fails(let scope, _): press { moment = .tries(scope) }
        case .tries, .shares: break
        }
    }
    private func wide(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button { press(act) } label: { Text(title).frame(maxWidth: .infinity) }
    }
    private func press(_ act: () -> Void) { if Self.meant(NSApp.currentEvent, after: .now - since) { act() } }
    /// Whether a press is one for this question. The keys come to it as it opens, and one that was on its way to the message being
    /// written, or is still held down from there, answers nothing. A click is always meant.
    static func meant(_ event: NSEvent?, after time: Duration) -> Bool {
        guard let event, event.type == .keyDown || event.type == .keyUp else { return true }
        return time >= .milliseconds(800) && !(event.type == .keyDown && event.isARepeat)
    }
    private func done(_ scope: Scope, shares: Bool) {
        allow(scope, shares)
        close()
    }
}

extension NetworkWords {
    static func question(_ moment: NetQuestion.Moment, site: String, whom: Set<NetAllowance>, keeps: Bool = true, harness: String) -> String {
        let whole = site, site = NetName.cut(site)
        return switch moment {
        case .asks, .tries: "For \(audience(whom, harness)). Anything the chat can read could be sent there. It counts " + (keeps ? "until you take it back, also after a quit." : "only until \(appName) quits, as the Keychain can’t be used.")
        case .shares: "The provider of \(site) answers for its other sites too, so those can be reached through it as well."
        case .fails(_, let why): NetName.words(why.replacingOccurrences(of: whole, with: site), 240) + (why.last.map(".?!".contains) == true ? "" : ".") + " So it isn’t known what else could be reached through \(site)."
        }
    }
    static func audience(_ whom: Set<NetAllowance>, _ harness: String) -> String {
        switch (whom.contains(where: \.commands), whom.contains { !$0.commands }) {
        case (true, false): "commands the agent runs"
        case (false, true): "\(harness) itself and its tools"
        default: "\(harness) and the commands it runs"
        }
    }
}

/// Gives the keys to the popover it stands in. One without a text field leaves them with the window behind it, so that Return
/// would go to the message being written there.
private struct TakesKeys: NSViewRepresentable {
    let enter: () -> Void
    func makeNSView(context: Context) -> Taker { Taker() }
    func updateNSView(_ view: Taker, context: Context) { view.enter = enter }
    final class Taker: NSView {
        var enter: () -> Void = {}
        // Without a view that takes keys a popover has none to give them to.
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            if [36, 76].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) { enter() } else { super.keyDown(with: event) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Once it is up, which takes macOS a moment. One that can't be seen, as in the checks, takes none, and neither does one
            // over a window that has lost the keys meanwhile.
            Task { [weak self] in
                for _ in 0 ..< 40 {
                    guard let window = self?.window else { return }
                    if window.isVisible, let under = window.parent {
                        if under.isKeyWindow {
                            window.makeFirstResponder(self)
                            window.makeKey()
                        }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(25))
                }
            }
        }
    }
}
