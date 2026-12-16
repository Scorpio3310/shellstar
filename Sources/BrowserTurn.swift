import SwiftUI
import AppKit

// Who has a chat's browser, said in the address capsule: the agent's mark at its start, with a ring that turns while
// the agent works, or the person's hand while the browser is theirs; the capsule's outline in the agent's colour while
// the agent has it; Take Over or Hand Back at its end; the popover the mark opens; and the callout under the mark for
// a few seconds after the person's words in the chat handed the browser back.

/// Whose turn it is in a chat's browser, and what its agent does there, in words.
@MainActor enum BrowserTurn {
    /// How long after a step the agent counts as at work.
    nonisolated static let lively: TimeInterval = 2

    /// What the mark and its popover say.
    enum Mode: Equatable {
        /// The agent acts in the tab the pane shows.
        case driving
        /// The agent has the browser and waits for its next step.
        case waiting
        /// The agent's tab is not the one the pane shows: what it does there in a word or two, and the tab by its
        /// title and its name. `working`: it acts now or did a moment ago; else it waits there.
        case away(verb: String?, title: String, tab: String, working: Bool = true)
        /// The person clicked in the page while the agent had it, and the agent waits for their choice.
        case paused
        /// The person took over.
        case person
        /// The person wrote in the chat while they had the browser, which handed it back a moment ago. Take Over
        /// keeps it theirs.
        case wroteBack

        var owner: BrowserOwner { self == .person ? .user : .agent }
        /// The agent is at work: a ring turns round its mark.
        var busy: Bool {
            if case .away(_, _, _, let working) = self { return working }
            return self == .driving
        }
    }

    /// Whoever has the browser now, and what the agent does.
    static func mode(_ hub: BrowserHub, _ chat: UUID, live: Bool) -> Mode {
        if hub.owner(of: chat) == .user { return .person }
        if hub.paused.contains(chat) { return .paused }
        let doing = hub.doing[chat]
        if let tab = elsewhere(hub, chat) {
            return .away(verb: doing.flatMap { $0.tab == tab ? $0.verb : nil }, title: hub.title(chat, tab), tab: tab,
                         working: doing != nil || live)
        }
        // For a few seconds after the person's words in the chat handed the browser back, and until the agent acts,
        // the mark says why the agent has it.
        if hub.wroteBack.contains(chat) { return .wroteBack }
        return doing != nil || live ? .driving : .waiting
    }

    /// The words for a mode: its sentence, what follows it in grey, the button's title and the button's help.
    nonisolated static func words(_ mode: Mode, _ harness: String) -> (text: String, aside: String, button: String, help: String) {
        let takeOver = "Use the page yourself. \(harness) can still read it, but acts in it only after you hand it back."
        switch mode {
        case .driving: return ("\(harness) is driving this tab", "", "Take Over", takeOver)
        case .waiting: return ("\(harness) has the browser", "waiting for its next step", "Take Over", takeOver)
        case .away(let verb, let title, _, let working):
            return working ? ("\(harness) is \(verb ?? "working") in \(title)", "", "Take Over", takeOver)
                : ("\(harness) has the browser", "waiting in \(title)", "Take Over", takeOver)
        case .paused: return ("\(harness) paused", "until you choose", "Take Over", takeOver)
        case .person: return ("You have the browser", "\(harness) waits", "Hand Back", "Let \(harness) use the browser again")
        case .wroteBack: return ("\(harness) has the browser again", "you wrote in the chat", "Take Over", takeOver)
        }
    }
    /// The sentence as VoiceOver reads it and the mark's help shows it, with the agent's tab by its name too.
    nonisolated static func spoken(_ mode: Mode, _ harness: String) -> String {
        let words = words(mode, harness)
        let sentence = words.aside.isEmpty ? words.text : "\(words.text), \(words.aside)"
        if case .away(_, _, let tab, _) = mode { return "\(sentence), tab \(tab)" }
        return sentence
    }
    /// The popover's heading and the line under it, which starts with a capital.
    nonisolated static func heading(_ mode: Mode, _ harness: String) -> (title: String, detail: String) {
        let words = words(mode, harness)
        return (words.text, words.aside.prefix(1).uppercased() + words.aside.dropFirst())
    }
    /// What VoiceOver says when the browser changes hands.
    nonisolated static func announcement(_ owner: BrowserOwner, _ harness: String) -> String {
        owner == .user ? "You have the browser" : "\(harness) has the browser"
    }
    /// The symbol of the button drawn for an owner: a raised hand to take over, a turn back to hand back.
    nonisolated static func symbol(_ owner: BrowserOwner) -> String { owner == .agent ? "hand.raised" : "arrow.uturn.left" }
    /// What the button drawn for an owner does. It is the owner it was drawn for that counts, not the one at the
    /// time of the click: a Take Over that the person clicks just after clicking into the page must not hand back.
    static func act(_ owner: BrowserOwner, _ hub: BrowserHub, _ chat: UUID) {
        switch owner {
        case .agent: hub.takeOver(chat)
        case .user: hub.handBack(chat)
        }
    }
    /// Whether a step came in the last two seconds.
    nonisolated static func live(since last: Date?, now: Date = .now) -> Bool {
        guard let last else { return false }
        return now.timeIntervalSince(last) < lively
    }
    /// The agent's tab while the pane shows another one, so that the mark can say where the agent is.
    static func elsewhere(_ hub: BrowserHub, _ chat: UUID) -> String? {
        guard let group = hub.groups[chat], group.order.count > 1, group.agentRecord != nil, group.agent != group.front else { return nil }
        return group.agent
    }
}

/// What the address shows of whose turn it is, once the chat has a tab: the mode, the harness's name for the words,
/// and the agent's latest step for the popover.
struct BrowserTurnShown: Equatable {
    let mode: BrowserTurn.Mode
    let harness: String
    var step: BrowserStep? = nil

    /// What the toolbar shows for a chat: nothing before it has a tab, as nobody has the browser yet.
    @MainActor static func of(_ hub: BrowserHub, _ chat: OpenChat, live: Bool) -> BrowserTurnShown? {
        guard hub.frontTab(chat.id) != nil else { return nil }
        return BrowserTurnShown(mode: BrowserTurn.mode(hub, chat.id, live: live), harness: chat.harness.name, step: hub.steps[chat.id]?.last)
    }
}

// MARK: The mark

/// The agent's round mark, or the person's hand, at the start of the address. A ring turns round the agent's while it
/// works, still with Reduce Motion; a pause sign shows while it waits for the person's choice. A click opens the
/// popover that says who has the browser, the agent's latest step and the other one's turn.
struct BrowserTurnMark: View {
    let turn: BrowserTurnShown
    let hub: BrowserHub
    let chat: UUID
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var still

    /// The orb's width, and the square it is drawn in with its ring: as round as the capsule's end, about its middle.
    static let orb: CGFloat = 17, side: CGFloat = 24

    var body: some View {
        let mode = turn.mode
        Button { open.toggle() } label: {
            BrowserTurnOrb(mode: mode, size: Self.orb, turning: !still)
                .frame(width: Self.side, height: Self.side)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // Its help, on hover and to VoiceOver, is the sentence; a hint would take help's place in VoiceOver's tree.
        .help(BrowserTurn.spoken(mode, turn.harness))
        .accessibilityLabel(BrowserTurn.spoken(mode, turn.harness))
        .popover(isPresented: $open, arrowEdge: .bottom) {
            BrowserTurnPopover(turn: turn, hub: hub, chat: chat) { open = false }
        }
    }
}

/// The orb for a mode: the agent's, with its ring while it works and its pause while it waits for the person, a little
/// quieter while it waits for its next step; or the person's hand.
struct BrowserTurnOrb: View {
    let mode: BrowserTurn.Mode
    var size: CGFloat = 18
    var turning = true

    var body: some View {
        if mode.owner == .agent {
            AgentOrb(size: size, working: mode.busy, paused: mode == .paused, turning: turning)
                .opacity(mode.busy || mode == .paused ? 1 : 0.85)
        } else {
            PersonOrb(size: size)
        }
    }
}

// MARK: The button at the address's end

/// Take Over while the agent has the browser, Hand Back while the person has it: a small capsule at the end of the
/// address. In a narrow pane it is its symbol alone, and says its words as help and to VoiceOver. Hand Back is filled
/// with the agent's deeper colour: while the person has the browser the agent waits, so it is the thing to do next.
struct BrowserTurnButton: View {
    let turn: BrowserTurnShown
    /// The symbol alone.
    var compact = false
    let hub: BrowserHub
    let chat: UUID
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    static let height: CGFloat = 22

    var body: some View {
        // Drawn for this owner, it acts for this owner, whoever has the browser by the time of the click.
        let owner = turn.mode.owner, words = BrowserTurn.words(turn.mode, turn.harness)
        let prominent = owner == .user, deep = AgentTint.deep
        Button { BrowserTurn.act(owner, hub, chat) } label: {
            Group {
                if compact {
                    Image(systemName: BrowserTurn.symbol(owner)).font(.system(size: 11, weight: .semibold))
                        .frame(width: Self.height)
                } else {
                    Text(words.button).font(.system(size: 11.5, weight: .semibold)).padding(.horizontal, 9)
                }
            }
            .lineLimit(1)
            .frame(height: Self.height)
            // The label's own colours: glass otherwise makes them vibrant, which it can only work out on screen.
            .foregroundStyle(prominent ? Color.white : Color(nsColor: .labelColor))
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [deep.mix(with: .white, by: hovered ? 0.2 : 0.12), deep], startPoint: .top, endPoint: .bottom))
                        .shadow(color: deep.opacity(0.3), radius: 2, y: 1)
                } else {
                    Capsule().fill(Color.primary.opacity((scheme == .dark ? 0.13 : 0.07) + (hovered ? 0.05 : 0)))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(BrowserTurnPress())
        .onHover { hovered = $0 }
        .help(compact ? "\(words.button): \(words.help)" : words.help)
        .accessibilityLabel(words.button)
    }
}

/// A press dims a button a little, as the chrome's do.
private struct BrowserTurnPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.6 : 1) }
}

// MARK: The popover

/// What the mark opens: who has the browser and what the agent does, in a heading and a line under it; the agent's
/// latest step; Show while the agent works in another tab; and Take Over or Hand Back.
struct BrowserTurnPopover: View {
    let turn: BrowserTurnShown
    let hub: BrowserHub
    let chat: UUID
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    static let width: CGFloat = 264

    var body: some View {
        let mode = turn.mode, owner = mode.owner
        let heading = BrowserTurn.heading(mode, turn.harness), words = BrowserTurn.words(mode, turn.harness)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrowserTurnOrb(mode: mode, size: 26, turning: !still).frame(width: 34, height: 34)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(heading.title).font(.system(size: 13, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if !heading.detail.isEmpty {
                        Text(heading.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let step = turn.step {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: step.ok ? BrowserStepRow.symbol(step.command) : "exclamationmark.triangle")
                        .foregroundStyle(step.ok ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Latest step").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.tertiary)
                        Text(step.line).lineLimit(2).truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(step.summary)
                    }
                }
                .font(.system(size: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Latest step: " + step.summary + (step.ok ? "" : ", did not work"))
            }
            Divider().padding(.horizontal, -12)
            VStack(spacing: 2) {
                if case .away(_, let title, let tab, _) = mode {
                    BrowserTurnRow(title: "Show \(title)", symbol: "arrow.up.right.square") {
                        hub.follow(chat)
                        close()
                    }
                    .help("Show \(title) (\(tab)), where \(turn.harness) is, and follow it from tab to tab")
                }
                BrowserTurnRow(title: words.button, symbol: BrowserTurn.symbol(owner)) {
                    BrowserTurn.act(owner, hub, chat)
                    close()
                }
                .help(words.help)
            }
            .padding(.horizontal, -6)
        }
        .padding(12)
        .frame(width: Self.width, alignment: .leading)
        .background(BrowserPopoverEscape(close: close))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Who has the browser")
    }
}

/// An action in the popover, as a menu's item: a symbol and its words, a well under them while the pointer is on them.
struct BrowserTurnRow: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 12.5, weight: .medium)).frame(width: 18).accessibilityHidden(true)
                Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.primary.opacity(hovered ? 0.09 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(BrowserTurnPress())
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
    }
}

// MARK: The callout after the person wrote in the chat

/// Under the mark for a few seconds after the person's words in the chat handed the browser back: that the agent has
/// it again and why, with Take Over to keep it. It is part of the window, not a popover of its own, so that it never
/// takes the keyboard from the terminal the person is writing in.
struct BrowserTurnCallout: View {
    let turn: BrowserTurnShown
    let hub: BrowserHub
    let chat: UUID
    /// Where the arrow points, from the callout's leading edge.
    var arrow: CGFloat = 24
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let heading = BrowserTurn.heading(turn.mode, turn.harness), dark = scheme == .dark
        let shape = BrowserCalloutShape(arrow: arrow)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(heading.title).font(.system(size: 12, weight: .semibold))
                Text(heading.detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(BrowserTurn.spoken(turn.mode, turn.harness))
            BrowserTurnButton(turn: turn, hub: hub, chat: chat)
                .fixedSize()
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .padding(.top, 8 + BrowserCalloutShape.tip).padding(.bottom, 8)
        .background {
            shape.fill(Color(nsColor: dark ? .controlBackgroundColor : .windowBackgroundColor))
                .overlay(shape.strokeBorder(Color.primary.opacity(dark ? 0.2 : 0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(dark ? 0.45 : 0.16), radius: 9, y: 3)
        }
        .accessibilityElement(children: .contain)
    }
}

/// A rounded box with a small arrow on its top edge, as a popover has, pointing up at what it belongs to.
struct BrowserCalloutShape: InsettableShape {
    /// Where the arrow's tip is, from the leading edge.
    var arrow: CGFloat
    var inset: CGFloat = 0
    static let tip: CGFloat = 6, corner: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let box = CGRect(x: rect.minX + inset, y: rect.minY + Self.tip + inset, width: rect.width - inset * 2, height: rect.height - Self.tip - inset * 2)
        let radius = min(Self.corner, box.height / 2), half = Self.tip + 1.5
        let x = min(max(rect.minX + arrow, box.minX + radius + half), box.maxX - radius - half)
        var path = Path()
        path.move(to: CGPoint(x: box.minX + radius, y: box.minY))
        path.addLine(to: CGPoint(x: x - half, y: box.minY))
        path.addQuadCurve(to: CGPoint(x: x, y: rect.minY + inset), control: CGPoint(x: x - half * 0.35, y: box.minY - Self.tip * 0.55))
        path.addQuadCurve(to: CGPoint(x: x + half, y: box.minY), control: CGPoint(x: x + half * 0.35, y: box.minY - Self.tip * 0.55))
        path.addLine(to: CGPoint(x: box.maxX - radius, y: box.minY))
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.minY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: radius)
        path.closeSubpath()
        return path
    }
    func inset(by amount: CGFloat) -> BrowserCalloutShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}
