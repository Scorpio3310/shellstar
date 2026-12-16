import SwiftUI
import AppKit

/// The question over a chat's page when its agent wants a site that is not allowed yet: the page dims, and a dialog in
/// the middle of it names the site and asks for how long to allow it. The toolbar and the tabs above stay usable. With
/// several questions in the chat, one per tab, the oldest shows. It shows over the empty card too, before any page.
///
/// Return allows with the chosen scope and Escape does not allow, when the keyboard is in the page (`BrowserHub.holds`)
/// or in the window (`PickerState.key`). The buttons carry no shortcut of their own: with the keyboard in the terminal
/// or a field, Return and Escape stay theirs, and a person typing to the agent must not allow a site by it.
struct BrowserSiteQuestion: View {
    let hub: BrowserHub
    let chat: OpenChat
    /// The moment the time left is counted from. Nil: now, as it passes. The pictures fix it.
    var now: Date? = nil
    @Environment(\.colorScheme) private var scheme

    /// The dialog's width in a page card of this width: 360 points, less in a narrow pane, 16 points from the pane's edges.
    static func width(inCard card: CGFloat) -> CGFloat { max(200, min(360, card - 16)) }

    var body: some View {
        let approval = hub.policy.enabled ? hub.approvals[chat.id] : nil
        GeometryReader { proxy in
            ZStack {
                if let approval {
                    // The page dims under the question. It gets nothing meanwhile: the hub keeps every press from it.
                    Rectangle().fill(.black.opacity(scheme == .dark ? 0.42 : 0.22))
                        .accessibilityHidden(true)
                    let dialog = card(approval, width: Self.width(inCard: proxy.size.width))
                    // A short card scrolls rather than cut the dialog off.
                    ViewThatFits(in: .vertical) {
                        dialog.padding(.vertical, 12)
                        ScrollView(.vertical) { dialog.padding(.vertical, 12).frame(maxWidth: .infinity) }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(approval != nil)
        .animation(.easeOut(duration: 0.15), value: approval?.id)
    }

    private func card(_ approval: BrowserApproval, width: CGFloat) -> some View {
        BrowserSiteQuestionCard(approval: approval, harness: chat.harness.name,
                                tab: hub.records(chat.id).count > 1 ? approval.tab : nil,
                                project: URL(fileURLWithPath: chat.folder).lastPathComponent,
                                icon: hub.icon(chat.id, of: approval.url),
                                patience: BrowserHub.interval(hub.patience),
                                scope: Binding(get: { hub.scope(of: approval) }, set: { hub.scopes[approval.id] = $0 }),
                                allow: { hub.answerSite(chat.id, allowing: true) },
                                deny: { hub.answerSite(chat.id, allowing: false) }, now: now)
            .frame(width: width)
            .id(approval.id)
    }
}

/// The dialog itself, apart from the hub, so that it can be drawn and answered with any question: the site's tile with
/// the agent's mark, who wants to open what, the scope, Don't Allow and Allow, and the time left to answer.
struct BrowserSiteQuestionCard: View {
    let approval: BrowserApproval
    let harness: String
    /// The tab that asks, named while the chat has two tabs or more.
    var tab: String? = nil
    /// The project folder's name, for Always.
    let project: String
    /// The site's icon, where a tab of the chat has shown it.
    var icon: NSImage? = nil
    /// The whole time a question waits, for the ring.
    var patience: TimeInterval = 120
    @Binding var scope: BrowserApproval.Answer
    let allow: () -> Void
    let deny: () -> Void
    /// The moment the time left is counted from. Nil: now, as it passes. The checks and the pictures fix it.
    var now: Date? = nil
    @Environment(\.colorScheme) private var scheme

    /// One of the scopes Allow can have, as a row of the dialog.
    struct Scope: Identifiable, Equatable {
        let answer: BrowserApproval.Answer
        let title: String
        /// What the row says when the pointer rests on it.
        let help: String
        var id: String { title }
    }

    /// The scopes in their order. The first is chosen at first.
    static func scopes(harness: String, site: String, project: String) -> [Scope] {
        [Scope(answer: .once, title: "Only this time", help: "\(harness) opens \(site) now, and asks again next time"),
         Scope(answer: .always, title: "Always for \(site) in \(project)",
               help: "\(harness) opens \(site) now, and from now on in \(project) without asking. Settings › Browser for Agents › Allowed Sites lists it."),
         Scope(answer: .anySite, title: "Any site, until this chat closes",
               help: "\(harness) opens any site beyond this Mac without asking you, until this chat closes, wherever a page points it. "
               + "The button at the start of the address shows it, and Ask Again there ends it. "
               + "Settings › Browser for Agents › Open Any Site Without Asking does it for every chat.")]
    }
    /// The line over the site.
    static func title(harness: String, tab: String?) -> String { "\(tab.map { "In \($0), " } ?? "")\(harness) wants to open" }
    /// What the dialog is called, for VoiceOver.
    static func label(harness: String, site: String) -> String { "\(harness) wants to open \(site)" }
    static func allowHelp(_ harness: String, _ site: String) -> String { "\(harness) opens \(site), for as long as chosen above (Return)" }
    static func denyHelp(_ harness: String, _ site: String) -> String { "\(harness) does not open \(site), and is told that you said no (Escape)" }
    /// The time left in minutes and seconds, such as 1:52, never below 0:00.
    static func clock(_ remaining: TimeInterval) -> String {
        let seconds = max(0, Int(remaining.rounded(.up)))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
    static func countdown(_ remaining: TimeInterval) -> String { "Unanswered, it counts as Don't Allow in \(clock(remaining))" }

    var body: some View {
        let scopes = Self.scopes(harness: harness, site: approval.site, project: project)
        VStack(spacing: 14) {
            BrowserSiteTile(icon: icon)
            VStack(spacing: 3) {
                Text(Self.title(harness: harness, tab: tab)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Text(approval.site).font(.system(size: 18, weight: .bold))
                    .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                // The whole address, so that the person sees the page as well as the site.
                Text(approval.url.absoluteString).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(approval.url.absoluteString)
                    .padding(.top, 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(scopes) { row($0) }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(scheme == .dark ? .white.opacity(0.06) : .black.opacity(0.035))
                    .strokeBorder(scheme == .dark ? .white.opacity(0.07) : .black.opacity(0.05), lineWidth: 0.5)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Allow")
            // Side by side with their keys, then without them, then one over the other in a narrow pane.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { denyButton(keys: true); allowButton(keys: true) }
                HStack(spacing: 8) { denyButton(keys: false); allowButton(keys: false) }
                VStack(spacing: 8) { allowButton(keys: false); denyButton(keys: false) }
            }
            if let deadline = approval.deadline {
                if let now {
                    countdown(deadline, at: now)
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { countdown(deadline, at: $0.date) }
                }
            }
        }
        .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 16)
        .background {
            RoundedRectangle(cornerRadius: 21, style: .continuous)
                .fill(scheme == .dark ? Color(white: 0.19) : .white)
                .strokeBorder(scheme == .dark ? .white.opacity(0.14) : .black.opacity(0.10), lineWidth: 0.75)
                .shadow(color: .black.opacity(scheme == .dark ? 0.55 : 0.18), radius: 18, y: 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(Self.label(harness: harness, site: approval.site))
        .accessibilityAction(.escape, deny)
        .onAppear {
            AccessibilityNotification.Announcement(Self.label(harness: harness, site: approval.site)).post()
        }
    }

    /// A scope as a radio row: the circle, and its words, which wrap in a narrow pane.
    private func row(_ choice: Scope) -> some View {
        let chosen = scope == choice.answer
        return Button { scope = choice.answer } label: {
            HStack(alignment: .top, spacing: 9) {
                BrowserRadio(on: chosen).padding(.top, 1)
                words(choice).font(.system(size: 12.5)).foregroundStyle(.primary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11).padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(choice.help)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
    /// The row's words, with the site in the weight it has over them.
    private func words(_ choice: Scope) -> Text {
        guard choice.answer == .always else { return Text(choice.title) }
        return Text("Always for \(Text(approval.site).fontWeight(.semibold)) in \(project)")
    }

    private func denyButton(keys: Bool) -> some View {
        Button(action: deny) {
            HStack(spacing: 6) {
                Text("Don't Allow")
                if keys { Text("esc").font(.system(size: 10.5, weight: .semibold)).opacity(0.5) }
            }
        }
        .buttonStyle(BrowserQuestionButtonStyle(prominent: false))
        .help(Self.denyHelp(harness, approval.site))
        .accessibilityLabel("Don't Allow")
    }
    private func allowButton(keys: Bool) -> some View {
        Button(action: allow) {
            HStack(spacing: 6) {
                Text("Allow")
                if keys { Image(systemName: "return").font(.system(size: 10.5, weight: .semibold)).opacity(0.75) }
            }
        }
        .buttonStyle(BrowserQuestionButtonStyle(prominent: true))
        .help(Self.allowHelp(harness, approval.site))
        .accessibilityLabel("Allow")
    }

    /// The time left, with a ring that empties as it runs out.
    private func countdown(_ deadline: Date, at now: Date) -> some View {
        let remaining = max(0, deadline.timeIntervalSince(now))
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.28), lineWidth: 2)
                Circle().trim(from: 0, to: patience > 0 ? min(1, remaining / patience) : 0)
                    .stroke(AgentTint.color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 11, height: 11)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            .accessibilityHidden(true)
            Text(Self.countdown(remaining)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The site's tile: its page's icon on a round tile, or a globe, with the agent's mark on its corner.
struct BrowserSiteTile: View {
    var icon: NSImage?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Circle()
            .fill(LinearGradient(colors: dark ? [Color(white: 0.34), Color(white: 0.27)] : [.white, Color(white: 0.93)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(Circle().strokeBorder(dark ? .white.opacity(0.12) : .black.opacity(0.09), lineWidth: 0.75))
            .overlay {
                if let icon {
                    Image(nsImage: icon).resizable().interpolation(.high)
                        .frame(width: 28, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "globe").font(.system(size: 25, weight: .regular)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 54, height: 54)
            .shadow(color: .black.opacity(dark ? 0.35 : 0.08), radius: 3, y: 1)
            .overlay(alignment: .bottomTrailing) {
                BrowserAgentBadge(paused: false, size: 20)
                    .background(Circle().fill(dark ? Color(white: 0.19) : .white).padding(-2))
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)
    }
}

/// A radio button's circle, as the system draws one: filled with the accent colour and a white dot when it is on.
struct BrowserRadio: View {
    let on: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if on {
                Circle().fill(LinearGradient(colors: [Color.accentColor.mix(with: .white, by: 0.12), .accentColor], startPoint: .top, endPoint: .bottom))
                Circle().fill(.white).frame(width: 5.5, height: 5.5)
            } else {
                Circle().fill(dark ? .white.opacity(0.10) : .white)
                Circle().strokeBorder(dark ? .white.opacity(0.28) : .black.opacity(0.22), lineWidth: 0.75)
            }
        }
        .frame(width: 14, height: 14)
    }
}

/// The top of the site button's popover while the chat's agent may open any site: why, and the way to end it.
struct BrowserAnySiteNotice: View {
    let harness: String
    /// Any site was allowed in this chat's question, until it closes.
    let chat: Bool
    /// Settings › Browser for Agents › Open Any Site Without Asking is on.
    let settings: Bool
    /// Ask Again: the chat's agent asks before each site again.
    let stop: () -> Void
    /// Opens Settings at the browser's pane, where the switch is.
    var openSettings: (() -> Void)? = nil

    static let title = "Any Site Allowed"
    static func line(harness: String, chat: Bool, settings: Bool) -> String {
        let setting = "Settings › Browser for Agents › Open Any Site Without Asking"
        if chat {
            return "\(harness) opens sites beyond this Mac without asking you, until this chat closes."
                + (settings ? " \(setting) is on as well." : "")
        }
        return "Agents open sites beyond this Mac without asking you, in every chat: \(setting) is on."
    }
    static let stopHelp = "Sites beyond this Mac ask you first again in this chat"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "globe").foregroundStyle(AgentTint.color).accessibilityHidden(true)
                Text(Self.title).font(.headline)
            }
            Text(Self.line(harness: harness, chat: chat, settings: settings))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if settings, let openSettings { Button("Settings…", action: openSettings) }
                if chat { Button("Ask Again", action: stop).help(Self.stopHelp) }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
