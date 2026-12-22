import SwiftUI
import AppKit

// The bar over a chat. At its start the chat's name, which opens the chat's menu (HeaderMenu.swift), and under it where
// the chat works: its folder, the branch and what is not committed. At its end Chat | Terminal and the one button for the
// side pane. Between them, in words and only while it is so, what a person should know of the chat: that its prompts leave
// this Mac, that the internet is blocked, that the Mac is kept awake. While the engine is not ready its capsule
// (`EngineCapsule`) is there too. What the bar has room for is worked out in `HeaderPlan`.

// MARK: What it says

/// The line under the name: where the chat works. What the bar has no room for goes whole, never half a word: first the
/// model, then the branch, then the changes. The place stays.
struct HeaderLine: Equatable {
    /// The project's name, or "Chats" for a chat without one.
    var place: String
    /// All of the chat is kept to its folder, and macOS says so (`PickerState.locked`). Never for a setting alone.
    var kept = false
    /// How many of its programs still run outside the fence, from before it. There is no lock then.
    var loose = 0
    var branch: String?
    /// How many files are not committed. Nil while nobody has counted, and nothing is said of none.
    var changes: Int?
    /// The chat's model, while the status bar, which says it, is hidden.
    var model: String?

    /// The line as it is, and with less and less of it.
    var shorter: [HeaderLine] {
        var line = self, all = [self]
        func drop(_ part: WritableKeyPath<HeaderLine, String?>) {
            guard line[keyPath: part] != nil else { return }
            line[keyPath: part] = nil
            all.append(line)
        }
        drop(\.model)
        drop(\.branch)
        if line.count != nil { line.changes = nil; all.append(line) }
        return all
    }
    /// "3 changes". Nil when there is nothing to say.
    var count: String? { changes.flatMap { $0 == 0 ? nil : $0 == 1 ? "1 change" : "\($0) changes" } }
    /// What follows the place.
    var rest: [String] { [branch, count, model].compactMap { $0 } }
    /// The whole line in words, without the lock.
    var words: String { ([place] + rest).joined(separator: " · ") }
    /// What VoiceOver says of it.
    var spoken: String {
        [kept ? "\(place), kept to this folder" : loose > 0 ? "\(place), \(FenceWords.loose(loose))" : place, branch.map { "branch \($0)" }, count, model.map { "model \($0)" }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Something about the chat that a person should know and did not ask for, said in the bar only while it is so.
enum HeaderFact: Equatable, CaseIterable, Identifiable {
    /// The chat's model is not on this Mac.
    case leaves
    /// Block Internet is on.
    case blocked
    /// The chat keeps the Mac awake.
    case awake

    var id: Self { self }
    var words: String {
        switch self {
        case .leaves: "Prompts Leave This Mac"
        case .blocked: "Internet Blocked"
        case .awake: "Kept Awake"
        }
    }
    var symbol: String {
        switch self {
        case .leaves: "cloud.fill"
        case .blocked: "shield.fill"
        case .awake: KeepAwakeToggle.symbol(on: true)
        }
    }
    /// The first two are said by the Network page while it is open beside the chat, and by the bar when it is not.
    static func all(leaves: Bool, blocked: Bool, awake: Bool, networkOpen: Bool) -> [HeaderFact] {
        [leaves && !networkOpen ? .leaves : nil, blocked && !networkOpen ? .blocked : nil, awake ? .awake : nil].compactMap { $0 }
    }
}

// MARK: What it has room for

/// How the bar's room is shared. Kept Awake becomes its sign first, then Internet Blocked, then Prompts Leave This Mac.
/// Chat | Terminal stays in words, and then the name is cut. Only where not even a short name would be left, with the
/// engine's capsule in the narrowest window, Chat | Terminal goes to its signs, and then the capsule's words are shortened.
struct HeaderPlan: Equatable {
    /// The most the name and its line may take.
    var title: CGFloat
    /// How many of the facts, from the first, are said in words.
    var said: Int
    /// Chat | Terminal is drawn in signs.
    var compact = false
    /// The most the engine's capsule may take.
    var capsule: CGFloat = 0

    /// The gap macOS leaves before the facts and after them, and before what follows the name; the one between two items on
    /// glass; and the side pane's button. macOS 26 draws the glass wider than macOS 27.
    static let gap: CGFloat = HeaderRoom.wide ? 9 : 8, between: CGFloat = HeaderRoom.wide ? 16 : 8, pane: CGFloat = HeaderRoom.wide ? 39 : 36
    /// A name is not cut to less than this for Chat | Terminal's words.
    static let least: CGFloat = 104
    /// A name longer than this doesn't take the facts their words: it is cut.
    static let enough: CGFloat = 300
    /// Kept free, for a window that is made narrower: the bar is laid out before the name has given way.
    static let spare: CGFloat = 12

    /// `room`: from where the name starts to the last item's end. `wanted`: what the name and its line would take.
    /// `capsule`: the engine's, 0 without one, and the least it can do with. `offered`: the chat has Chat | Terminal.
    /// `waits`: with the clock of a move.
    static func of(room: CGFloat, wanted: CGFloat, facts: [HeaderFact], capsule: (whole: CGFloat, least: CGFloat) = (0, 0), offered: Bool,
                   waits: Bool = false) -> HeaderPlan {
        func left(_ said: Int, _ compact: Bool) -> CGFloat {
            var taken = pane + gap + spare
            if offered { taken += (compact ? ChatSurfacePicker.compactWidth : ChatSurfacePicker.width) + (waits ? ChatSurfacePicker.clock : 0) + between }
            if capsule.whole > 0 { taken += capsule.whole + between }
            if !facts.isEmpty { taken += HeaderFacts.width(facts, said: said) + gap }
            return (room - taken).rounded(.down)
        }
        let asks = min(wanted, enough)
        let said = (0 ... facts.count).last { left($0, false) >= asks } ?? 0
        let compact = offered && left(said, false) < least
        let free = left(said, compact), given = max(min(capsule.whole, capsule.whole - (least - free)), capsule.least)
        return HeaderPlan(title: max(min(free + capsule.whole - given, wanted), 40), said: said, compact: compact, capsule: given)
    }
}

// MARK: The bar

/// The bar's items for the chat that is shown. The sidebar's own are before them while it is hidden.
struct HeaderToolbar: ToolbarContent {
    let state: PickerState
    let chat: OpenChat
    /// From where the name starts to the last item's end, and how many times the items were made again (`HeaderRoom`).
    let room: CGFloat
    let again: Int
    /// The engine's capsule shows.
    let capsule: Bool
    let networkOpen: Bool, blocked: Bool
    /// Opens Review for the chat.
    let review: () -> Void

    var body: some ToolbarContent {
        // Two branches with the same items: turning to the other makes new ones.
        if again.isMultiple(of: 2) { items } else { items }
    }

    @ToolbarContentBuilder private var items: some ToolbarContent {
        let name = SidebarWords.title(chat), line = state.headerLine(chat)
        let facts = HeaderFact.all(leaves: state.promptsLeave(chat), blocked: blocked, awake: chat.wakeful, networkOpen: networkOpen)
        let engine = ChatHeader.Facts(state)
        let plan = HeaderPlan.of(room: room, wanted: HeaderTitle<EmptyView>.width(name, line), facts: facts,
                                 capsule: capsule ? (EngineCapsule.width(engine), EngineCapsule.least(engine)) : (0, 0), offered: ChatSurfacePicker.offered(chat), waits: chat.movesLater)
        ToolbarItem(placement: .navigation) {
            HeaderTitle(name: name, line: line, help: HeaderMenu.place(chat), width: plan.title) {
                HeaderMenu(state: state, chat: chat, review: review)
            }
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .primaryAction)
        if !facts.isEmpty {
            ToolbarItem(placement: .primaryAction) { HeaderFacts(state: state, chat: chat, facts: facts, said: plan.said) }
                .sharedBackgroundVisibility(.hidden)
        }
        if capsule {
            ToolbarItem(placement: .primaryAction) { EngineCapsule(state: state, most: plan.capsule) }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        if ChatSurfacePicker.offered(chat) {
            ToolbarItem(placement: .primaryAction) { HeaderSurface(state: state, chat: chat, compact: plan.compact) }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) { SidePaneButton(state: state, chat: chat) }
    }
}

/// The way between the chat's two views. How it looks is decided here alone: the pair, which says where the chat is and
/// where it can go.
struct HeaderSurface: View {
    let state: PickerState
    let chat: OpenChat
    var compact = false
    var body: some View { ChatSurfacePicker(state: state, chat: chat, compact: compact) }
}

/// The chat's name with a small arrow, and under it where the chat works. A click opens the menu. On no glass, as the
/// system's own titles are.
struct HeaderTitle<Items: View>: View {
    let name: String
    let line: HeaderLine
    let help: String
    /// The most it may take of the bar.
    let width: CGFloat
    @ViewBuilder let menu: Items
    @State private var hovering = false

    var body: some View {
        Menu { menu } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: HeaderText.step) {
                    Text(name).font(Font(HeaderText.name)).foregroundStyle(.primary).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(ChatInk.secondary)
                        .accessibilityHidden(true)
                }
                ViewThatFits(in: .horizontal) {
                    let shorter = line.shorter
                    ForEach(shorter.indices, id: \.self) { HeaderLineView(line: shorter[$0]).fixedSize() }
                    // A place whose name alone is too long is shortened in its middle.
                    Text(line.place).lineLimit(1).truncationMode(.middle)
                }
                .font(Font(HeaderText.line)).foregroundStyle(ChatInk.secondary)
            }
            .frame(maxWidth: max(0, width - HeaderText.edge * 2), alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, HeaderText.edge).padding(.vertical, 3)
            .background { if hovering { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)) } }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        // One element for VoiceOver. It reads a menu button's value and not always its label, so the name is in the value.
        .accessibilityLabel("Chat").accessibilityValue("\(name), \(line.spoken)")
        .onHover { hovering = $0 }
        .help(help)
        .background(ToolbarMarker(kind: .title))
    }

    /// What a name and its line take, drawn whole.
    static func width(_ name: String, _ line: HeaderLine) -> CGFloat {
        let first = HeaderText.width(name, HeaderText.name) + HeaderText.step + HeaderText.arrow
        let second = HeaderText.width(line.words, HeaderText.line) + (line.kept ? HeaderText.lock : 0)
        return (max(first, second) + HeaderText.edge * 2).rounded(.up) + 1
    }
}

/// The line's words, with the lock beside the place.
private struct HeaderLineView: View {
    let line: HeaderLine
    var body: some View {
        HStack(spacing: 0) {
            Text(line.place)
            if line.kept { Image(systemName: Fence.lockSymbol + ".fill").font(.system(size: 9, weight: .semibold)).padding(.leading, 4) }
            if !line.rest.isEmpty { Text(" · " + line.rest.joined(separator: " · ")) }
        }
        .lineLimit(1)
    }
}

/// The bar's fonts and what its words take.
@MainActor enum HeaderText {
    /// As the system draws a window's title and its subtitle.
    static let name = NSFont.systemFont(ofSize: 13, weight: .bold), line = NSFont.systemFont(ofSize: 11)
    static let fact = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .medium)
    /// From the name's edge to where the pointer's ground ends, the space before the arrow, the arrow, and the lock with its space.
    static let edge: CGFloat = 8, step: CGFloat = 5, arrow: CGFloat = 10, lock: CGFloat = 12

    static func width(_ words: String, _ font: NSFont) -> CGFloat { (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
}

/// The facts, on no glass, as many of them in words as the plan has room for. Each can be pressed: the first two open the
/// Network page, which says more and has the switch, and the last lets the Mac sleep again.
struct HeaderFacts: View {
    let state: PickerState
    let chat: OpenChat
    let facts: [HeaderFact]
    let said: Int
    @Environment(\.networkHub) private var networkStandIn
    @Environment(\.browserHub) private var browserStandIn

    /// Between two facts, between a sign and its words, a sign's own place, and what follows the last one.
    static let space: CGFloat = 14, step: CGFloat = 5, sign: CGFloat = 16, end: CGFloat = 6

    var body: some View {
        HStack(spacing: Self.space) {
            ForEach(Array(facts.enumerated()), id: \.element) { index, fact in
                Button { act(fact) } label: {
                    HStack(spacing: Self.step) {
                        Image(systemName: fact.symbol).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(fact == .awake ? Color.accentColor : ink(fact))
                            .frame(width: Self.sign)
                        if index < said { Text(fact.words).font(Font(HeaderText.fact)).fixedSize() }
                    }
                    .foregroundStyle(ink(fact))
                    .frame(minHeight: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // On macOS 26 the tooltip of one of several buttons in an item doesn't reach VoiceOver, so its value says it.
                .accessibilityLabel(fact.words)
                .accessibilityValue(HeaderRoom.wide ? help(fact) : "")
                .help(help(fact))
            }
        }
        .padding(.trailing, Self.end)
        .fixedSize()
    }
    /// Orange is for what needs a look. A blocked internet is what the person chose.
    private func ink(_ fact: HeaderFact) -> Color { fact == .leaves ? ChatInk.warning : Color.primary.opacity(0.8) }

    private func act(_ fact: HeaderFact) {
        switch fact {
        case .leaves, .blocked: NetworkTab.show(chat.id, true, network: networkStandIn ?? state.network, browsers: browserStandIn ?? state.browsers)
        case .awake: state.terminals.keepAwake(chat, false)
        }
    }
    private func help(_ fact: HeaderFact) -> String {
        switch fact {
        case .leaves, .blocked: NetworkStatus(networkStandIn ?? state.network, chat: chat.id).help
        case .awake: "The Mac stays awake while this chat runs. Click to let it sleep again."
        }
    }

    static func width(_ facts: [HeaderFact], said: Int) -> CGFloat {
        facts.enumerated().reduce(end + space * CGFloat(max(0, facts.count - 1))) {
            $0 + sign + ($1.offset < said ? step + HeaderText.width($1.element.words, HeaderText.fact) : 0)
        }
    }
}

/// The one button for the pane beside the chat, at the bar's end, where the pane is. It opens the page the pane last had,
/// the browser at first. As the sidebar's own button it doesn't change while the pane is open: the pane says so. A dot in
/// the agent's colour while the agent works in the browser and nobody sees it.
struct SidePaneButton: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var networkStandIn
    @Environment(\.browserHub) private var browserStandIn

    var body: some View {
        let network = networkStandIn ?? state.network, browsers = browserStandIn ?? state.browsers
        let pane = SidePane(chat: chat.id, network: network, browsers: browsers)
        Button { pane.toggle(state) } label: {
            Label { Text(SidePane.title) } icon: {
                Image(systemName: "sidebar.right")
                    .overlay(alignment: .topTrailing) { BrowserBusyDot(chat: chat, hub: browsers, seen: pane.page == .browser).offset(x: 5, y: -4) }
            }
        }
        // VoiceOver reads it as a switch, with the page as its value.
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(pane.page?.rawValue ?? "Closed")
        .help(pane.help(harness: chat.harness.name))
        .background(ToolbarMarker(kind: .tools))
    }
}

/// The agent's colour as a dot, while the agent works in a browser that isn't in view, and a little after.
struct BrowserBusyDot: View {
    let chat: OpenChat
    let hub: BrowserHub
    /// The browser is in view, and says itself what the agent does.
    let seen: Bool
    @State private var lively = false
    /// How long after a step the dot stays: a model thinks between two steps.
    static let linger = Duration.seconds(20)

    static func latest(_ hub: BrowserHub, _ chat: UUID) -> Date? {
        guard hub.frontTab(chat) != nil, hub.owner(of: chat) == .agent else { return nil }
        return hub.steps[chat]?.last?.time
    }

    var body: some View {
        let last = Self.latest(hub, chat.id)
        ZStack { if lively && !seen { Circle().fill(AgentTint.color).frame(width: 7, height: 7) } }
            .accessibilityHidden(true)
            .task(id: last) {
                guard let last, case let left = Self.linger - .seconds(Date.now.timeIntervalSince(last)), left > .zero else { lively = false; return }
                lively = true
                try? await Task.sleep(for: left)
                if !Task.isCancelled { lively = false }
            }
    }
}
