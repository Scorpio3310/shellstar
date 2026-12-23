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
    /// Sites that go with it, such as the one a font service has its files on. They are let through or not together.
    var others: [String] = []
    /// It is for the browser beside the chat, and for nothing else.
    var browser = false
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
    /// The choice that Return takes. Tab and the arrows change it.
    @State private var pick: Scope?
    /// Since when this moment is there.
    @State private var since = ContinuousClock.now

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Allow \(others.isEmpty ? NetName.cut(site, 64) : BrowserMissingLine.named(all))?").font(.system(size: 13, weight: .semibold)).help(site.count > 64 ? NetName.shown(site) : "").accessibilityAddTraits(.isHeader)
            Text(words(moment)).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            switch moment {
            case .asks:
                VStack(spacing: 6) {
                    ForEach(scopes, id: \.self) { scope in
                        let button = Button { moment = .tries(scope) } label: { Text(title(scope)).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity) }
                        // The one that Return presses.
                        if scope == picked { button.buttonStyle(.borderedProminent) } else { button }
                    }
                }
            case .tries:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small)
                        Text("Trying \(NetName.cut(site, 30))…").font(.system(size: 12)).foregroundStyle(ChatInk.secondary).lineLimit(1)
                    }
                    .frame(minHeight: 24)
                    // On a network that never answers the search for the name alone takes macOS half a minute.
                    wide("Cancel", close)
                }
            case .shares(let scope):
                HStack(spacing: 6) {
                    wide("Cancel", close)
                    wide("Allow Anyway") { done(scope, shares: true) }
                }
            case .fails(let scope, _):
                VStack(spacing: 6) {
                    wide("Try Again") { moment = .tries(scope) }
                    HStack(spacing: 6) {
                        wide("Cancel", close)
                        wide("Allow Anyway") { done(scope, shares: true) }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14).frame(width: 268, alignment: .leading)
        .background(QuestionKeys(key: key))
        // Ends with the view: closing the question leaves nothing behind.
        .task(id: moment) {
            guard case .tries(let scope) = moment else { return }
            // The worst word counts for all of them.
            var found = NetTry.fine
            for name in all {
                let one = await tryOut(name)
                guard !Task.isCancelled else { return }
                if case .unreachable = one { found = one; break }
                if one == .shares { found = one }
            }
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
                AccessibilityNotification.Announcement(words(now)).post()
            }
        }
    }
    private var all: [String] { [site] + others }
    private func words(_ moment: Moment) -> String {
        browser ? NetworkWords.browser(moment, sites: all, keeps: keeps, harness: harness) : NetworkWords.question(moment, site: site, whom: whom, keeps: keeps, harness: harness)
    }
    private var scopes: [Scope] { (projectOnly ? [] : [.chat]) + (project == nil ? [] : [.always]) }
    private var picked: Scope? { pick ?? scopes.first }
    private func title(_ scope: Scope) -> String { scope == .chat ? "Allow for This Chat" : "Always in \(project ?? "")" }
    /// A key that came while the question is up and nothing was typed since. True: it was for the question.
    private func key(_ event: NSEvent) -> Bool {
        guard Self.meant(event, after: .now - since) else { return event.isARepeat }
        switch (moment, QuestionKeys.Key(event)) {
        case (_, nil): return false
        case (.asks, .enter): if let picked { moment = .tries(picked) }
        case (.asks, .next): pick = scopes.first { $0 != picked } ?? picked
        case (.fails(let scope, _), .enter): moment = .tries(scope)
        // Nothing here is chosen for the person, and it isn't the composer's either.
        case (.tries, _), (.shares, _), (.fails, .next): break
        }
        return true
    }
    /// Whether a key is one for this question. One that was on its way to the message being written as the question opened stays
    /// that one's, and one that is still held down from there answers nothing.
    static func meant(_ event: NSEvent, after time: Duration) -> Bool { time >= .milliseconds(800) && !event.isARepeat }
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
        let whole = site, site = NetName.cut(site)
        return switch moment {
        case .asks, .tries: "For \(audience(whom, harness)). Anything the chat can read could be sent there. It counts " + (keeps ? "until you take it back, also after a quit." : "only until \(appName) quits, as the Keychain can’t be used.")
        case .shares: "The provider of \(site) answers for its other sites too, so those can be reached through it as well."
        case .fails(_, let why): NetName.words(why.replacingOccurrences(of: whole, with: site), 240) + (why.last.map(".?!".contains) == true ? "" : ".") + " So it isn’t known what else could be reached through \(site)."
        }
    }
    /// The same for the browser beside the chat.
    static func browser(_ moment: NetQuestion.Moment, sites: [String], keeps: Bool = true, harness: String) -> String {
        let names = BrowserMissingLine.named(sites), several = sites.count > 1
        return switch moment {
        case .asks, .tries: (several ? "The page needs both. " : "") + "Only the browser beside this chat gets there, not \(harness) or its commands. Anything the chat can read could be sent there. It counts "
            + (keeps ? "until you take it back, also after a quit." : "only until \(appName) quits, as the Keychain can’t be read.")
        case .shares: "The provider of \(names) answers for its other sites too, so those can be reached through \(several ? "them" : "it") as well."
        // Which of them it was stands in the reason.
        case .fails(_, let why) where several: NetName.words(why, 240) + (why.last.map(".?!".contains) == true ? "" : ".") + " So it isn’t known what else could be reached through \(names)."
        case .fails: question(moment, site: sites[0], whom: [], keeps: keeps, harness: harness)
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

/// The keys that answer a question in a popover. macOS leaves them with the window behind it, where the composer has them, so the
/// app hands them on before that one gets them, as it does with Escape (`PopoverEscape`). Once something else is typed the keys
/// are the composer's again: the Return after it sends what was written there, and allows nothing.
struct QuestionKeys: NSViewRepresentable {
    enum Key {
        case enter, next
        init?(_ event: NSEvent) {
            switch event.keyCode {
            case 36, 76: self = .enter
            case 48, 125, 126: self = .next
            default: return nil
            }
        }
    }
    let key: (NSEvent) -> Bool
    func makeNSView(context: Context) -> Watcher { Watcher(key) }
    func updateNSView(_ view: Watcher, context: Context) { view.key = key }

    final class Watcher: NSView {
        var key: (NSEvent) -> Bool
        var typed = false
        init(_ key: @escaping (NSEvent) -> Bool) {
            self.key = key
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            QuestionKeys.up.removeAll { $0.view == nil || $0.view === self }
            if window != nil { QuestionKeys.up.append(Place(view: self)) }
        }
    }
    private struct Place { weak var view: Watcher? }
    private static var up: [Place] = []

    /// Takes a key that came to a window with a question over it, or in it.
    static func takes(_ event: NSEvent, in source: NSWindow?) -> Bool {
        // A key that the agent pressed in the page, which the page had no use for and WebKit handed back, is no answer of the person's.
        guard !SyntheticInput.made(event) else { return false }
        guard let asks = up.last(where: { place in
            guard let window = place.view?.window else { return false }
            let (seen, over) = PopoverEscape.look(window)
            return seen && (source === window || over != nil && source === over)
        })?.view, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if Key(event) == nil || event.modifierFlags.contains(.shift) { asks.typed = true }
        return !asks.typed && asks.key(event)
    }
}
