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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Allow \(ChatMarks.shown(site))?").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(NetworkWords.question(moment, site: ChatMarks.shown(site), whom: whom, keeps: keeps, harness: harness)).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            switch moment {
            case .asks:
                VStack(spacing: 6) {
                    if !projectOnly {
                        Button { moment = .tries(.chat) } label: { Text("Allow for This Chat").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                    if let project {
                        Button { moment = .tries(.always) } label: { Text("Always in \(project)").lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity) }
                    }
                }
            case .tries:
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Trying \(ChatMarks.shown(site))…").font(.system(size: 12)).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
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
        .background(TakesKeys())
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
        .onChange(of: moment) { _, now in
            guard now != .asks else { return }
            if case .tries = now { AccessibilityNotification.Announcement("Trying \(site)").post() } else {
                AccessibilityNotification.Announcement(NetworkWords.question(now, site: site, whom: whom, keeps: keeps, harness: harness)).post()
            }
        }
    }
    private func wide(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).frame(maxWidth: .infinity) }
    }
    private func done(_ scope: Scope, shares: Bool) {
        allow(scope, shares)
        close()
    }
}

extension NetworkWords {
    static func question(_ moment: NetQuestion.Moment, site: String, whom: Set<NetAllowance>, keeps: Bool = true, harness: String) -> String {
        switch moment {
        case .asks, .tries: "For \(audience(whom, harness)). Anything the chat can read could be sent there. It counts " + (keeps ? "until you take it back, also after a quit." : "only until \(appName) quits, as the Keychain can’t be used.")
        case .shares: "The provider of \(site) answers for its other sites too, so those can be reached through it as well."
        case .fails(_, let why): why + (why.last.map(".?!".contains) == true ? "" : ".") + " So it isn’t known what else could be reached through \(site)."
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
    func makeNSView(context: Context) -> Taker { Taker() }
    func updateNSView(_ view: Taker, context: Context) {}
    final class Taker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Once it is up. One that can't be seen, as in the checks, takes none.
            Task { [weak self] in
                guard let window = self?.window, window.isVisible, window.parent?.isKeyWindow == true else { return }
                window.makeKey()
            }
        }
    }
}
