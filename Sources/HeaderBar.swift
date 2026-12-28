import SwiftUI
import AppKit

// The bar over a chat. At its start the chat's name, which opens the chat's menu (HeaderMenu.swift), and under it where
// the chat works: its folder, the branch and what is not committed. At its end Chat | Terminal and the button for the
// side pane (SidePane.swift). While the pane is open the bar is parted as what is under it: Chat | Terminal ends over the
// chat, and over the pane are its two pages, Browser | Network, and the button. Between them, in words and only while it is so, what a
// person should know of the chat: that its prompts leave this Mac, that the internet is blocked, that the Mac is kept awake.
// While the engine is not ready its capsule (`EngineCapsule`) is there too. What the bar has room for is worked out in
// `HeaderPlan`.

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
    /// The chat goes on without the person, until when. The Mac stays awake for it too, so the two never stand beside each other.
    case alone

    var id: Self { self }
    var words: String {
        switch self {
        case .leaves: "Prompts Leave This Mac"
        case .blocked: "Internet Blocked"
        case .awake: "Kept Awake"
        case .alone: "On Its Own"
        }
    }
    var symbol: String {
        switch self {
        case .leaves: "cloud.fill"
        case .blocked: "shield.fill"
        case .awake: KeepAwakeToggle.symbol(on: true)
        case .alone: AwayLineView.symbol
        }
    }
    /// The first two are said by the Network page while it is open beside the chat, and by the bar when it is not.
    static func all(leaves: Bool, blocked: Bool, awake: Bool, alone: Bool = false, networkOpen: Bool) -> [HeaderFact] {
        [leaves && !networkOpen ? .leaves : nil, blocked && !networkOpen ? .blocked : nil, alone ? .alone : awake ? .awake : nil].compactMap { $0 }
    }
}

// MARK: What it has room for

/// How the bar's room is shared. Kept Awake becomes its sign first, then Internet Blocked, then Prompts Leave This Mac.
/// Chat | Terminal stays in words, and then the name is cut. Only where not even a short name would be left, with the
/// engine's capsule in the narrowest window, Chat | Terminal goes to its signs, and then the capsule says only what is wrong.
struct HeaderPlan: Equatable {
    /// The most the name and its line may take.
    var title: CGFloat
    /// How many of the facts, from the first, are said in words.
    var said: Int
    /// Chat | Terminal is drawn in signs.
    var compact = false
    /// What the engine's capsule may take: all it wants, or what its short words take.
    var capsule: CGFloat = 0
    /// Browser | Network, while the pane is open.
    var pages: Pages?

    /// How the side pane's part of the bar is laid out.
    struct Pages: Equatable {
        /// Drawn in signs.
        var compact: Bool
        /// The pane's edge parts the bar: Chat | Terminal ends before it, and the pages begin after it.
        var parted: Bool
        /// The empty room between the pages and the button. Nil: they stand beside each other.
        var space: CGFloat?
    }

    /// The gap macOS leaves before the facts and after them, and before what follows the name, and the one between two items
    /// on glass. macOS 26 draws the glass wider than macOS 27.
    static let gap: CGFloat = HeaderRoom.wide ? 9 : 8, between: CGFloat = HeaderRoom.wide ? 16 : 8
    /// A name is not cut to less than this for Chat | Terminal's words.
    static let least: CGFloat = 104
    /// A name longer than this doesn't take the facts their words: it is cut.
    static let enough: CGFloat = 300
    /// Kept free, for a window that is made narrower: the bar is laid out before the name has given way.
    static let spare: CGFloat = 12
    /// Where the chat's half has less than this for the name, the bar isn't parted at the pane's edge.
    static let shortest: CGFloat = 60

    /// Between two items on glass with two of the system's spaces between them, which stand on both sides of the pane's edge;
    /// and beside an item that isn't on glass, whose place is never narrower than `small`.
    static let apart: CGFloat = HeaderRoom.wide ? 24 : 16, close: CGFloat = HeaderRoom.wide ? 8 : 4, small: CGFloat = 36
    /// What the side pane's button takes. Measured in both systems, as the gaps are.
    static let button: CGFloat = SidePaneButton.width + (HeaderRoom.wide ? 4 : 0)

    /// The pane's part of the bar, for a pane as wide as `width`: from its edge to the last item's end. The pages begin as far
    /// after the edge as Chat | Terminal ends before it. Their names go first.
    static func part(_ width: CGFloat, _ shown: [SidePane.Page] = SidePane.always) -> (pages: Pages, taken: CGFloat) {
        func space(_ compact: Bool) -> CGFloat {
            width - HeaderRoom.margin - (apart - BrowserSplit.line) / 2 - SidePanePicker.width(compact, shown) - close * 2 - button
        }
        let compact = space(false) < small, empty = max(space(compact), small).rounded()
        return (Pages(compact: compact, parted: true, space: empty), SidePanePicker.width(compact, shown) + close * 2 + empty + button)
    }

    /// `room`: from where the name starts to the last item's end. `wanted`: what the name and its line would take.
    /// `capsule`: the engine's, 0 without one, and the least it can do with. `offered`: the chat has Chat | Terminal.
    /// `waits`: with the clock of a move. `pane`: how much of the bar is the side pane's.
    static func of(room: CGFloat, wanted: CGFloat, facts: [HeaderFact], capsule: (whole: CGFloat, least: CGFloat) = (0, 0), offered: Bool,
                   waits: Bool = false, pane: SidePaneShare = .closed, pages shown: [SidePane.Page] = SidePane.always) -> HeaderPlan {
        func plan(_ pages: Pages?, _ end: CGFloat) -> HeaderPlan {
            var plan = of(room: room, wanted: wanted, facts: facts, capsule: capsule, offered: offered, waits: waits, end: end, after: pages?.parted == true ? apart : between)
            plan.pages = pages
            return plan
        }
        /// The pages right before the button.
        func row(_ compact: Bool) -> HeaderPlan { plan(Pages(compact: compact, parted: false), SidePanePicker.width(compact, shown) + between + button) }
        switch pane {
        case .closed: return plan(nil, button)
        case .beside(let width):
            let part = part(width, shown), parted = plan(part.pages, part.taken)
            if parted.title >= min(shortest, wanted) { return parted }
        case .over: break
        }
        // One after another, the pages' names first to go.
        let named = row(false)
        return named.said == facts.count && !named.compact && named.title >= min(wanted, enough) && named.capsule == capsule.whole ? named : row(true)
    }
    /// The chat's part of the bar. `end`: what stands after Chat | Terminal, and `after`: the gap before that.
    private static func of(room: CGFloat, wanted: CGFloat, facts: [HeaderFact], capsule: (whole: CGFloat, least: CGFloat), offered: Bool, waits: Bool,
                           end: CGFloat, after: CGFloat) -> HeaderPlan {
        func left(_ said: Int, _ compact: Bool) -> CGFloat {
            var taken = end + gap + spare
            if offered { taken += (compact ? ChatSurfacePicker.compactWidth : ChatSurfacePicker.width) + (waits ? ChatSurfacePicker.clock : 0) + after }
            if capsule.whole > 0 { taken += capsule.whole + between }
            if !facts.isEmpty { taken += HeaderFacts.width(facts, said: said) + gap }
            return (room - taken).rounded(.down)
        }
        let asks = min(wanted, enough)
        let said = (0 ... facts.count).last { left($0, false) >= asks } ?? 0
        let compact = offered && left(said, false) < least
        let free = left(said, compact), given = free < least ? capsule.least : capsule.whole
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
    /// How much of the bar is the side pane's.
    let pane: SidePaneShare
    /// Opens Review for the chat.
    let review: () -> Void

    var body: some ToolbarContent {
        // Two branches with the same items: turning to the other makes new ones. The bar parted at the pane's edge has its own: from
        // one row to that, macOS 27 left Chat | Terminal and the pages lying over each other.
        let plan = plan
        if (again + (plan.pages?.parted == true ? 1 : 0)).isMultiple(of: 2) { items(plan) } else { items(plan) }
    }

    private var facts: [HeaderFact] { HeaderFact.all(leaves: state.promptsLeave(chat), blocked: blocked, awake: chat.wakeful, alone: chat.away != nil, networkOpen: networkOpen) }
    private var plan: HeaderPlan {
        let engine = ChatHeader.Facts(state)
        return HeaderPlan.of(room: room, wanted: HeaderTitle<EmptyView>.width(SidebarWords.title(chat), state.headerLine(chat)), facts: facts,
                             capsule: capsule ? (EngineCapsule.width(engine), EngineCapsule.least(engine)) : (0, 0), offered: ChatSurfacePicker.offered(chat), waits: chat.movesLater, pane: pane, pages: state.sidePane?.pages ?? SidePane.always)
    }

    @ToolbarContentBuilder private func items(_ plan: HeaderPlan) -> some ToolbarContent {
        let name = SidebarWords.title(chat), line = state.headerLine(chat), facts = facts
        ToolbarItem(placement: .navigation) {
            HeaderTitle(name: name, line: line, help: HeaderMenu.place(chat), width: plan.title) {
                HeaderMenu(state: state, chat: chat, review: review)
            }
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.flexible, placement: .primaryAction)
        if !facts.isEmpty {
            ToolbarItem(placement: .primaryAction) { HeaderFacts(state: state, chat: chat, facts: facts, said: plan.said).firstClick() }
                .sharedBackgroundVisibility(.hidden)
        }
        if capsule {
            ToolbarItem(placement: .primaryAction) { EngineCapsule(state: state, most: plan.capsule) }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        if ChatSurfacePicker.offered(chat) {
            ToolbarItem(placement: .primaryAction) { HeaderSurface(state: state, chat: chat, compact: plan.compact) }
        }
        if let pages = plan.pages {
            if pages.parted {
                // One before the pane's edge, and the next one after it.
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) { SidePanePicker(state: state, chat: chat, compact: pages.compact) }
            if let space = pages.space {
                ToolbarItem(placement: .primaryAction) { BarSpace(width: space) }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        } else {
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
    var body: some View { ChatSurfacePicker(state: state, chat: chat, compact: compact).background(ToolbarMarker(kind: .surface)).firstClick() }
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

    /// After a fact in words, between two signs alone, between a sign and its words, a sign's own place, and what follows
    /// the last one.
    static let space: CGFloat = 14, near: CGFloat = 8, step: CGFloat = 5, sign: CGFloat = 16, end: CGFloat = 6

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.element) { index, fact in
                Button { act(fact) } label: {
                    HStack(spacing: Self.step) {
                        Image(systemName: fact.symbol).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(fact == .awake || fact == .alone ? Color.accentColor : ink(fact))
                            .frame(width: Self.sign)
                        if index < said { Text(fact.words).font(Font(HeaderText.fact)).fixedSize() }
                    }
                    .foregroundStyle(ink(fact))
                    .frame(minHeight: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // On macOS 26 the tooltip of one of several buttons in an item doesn't reach VoiceOver, so its value says it.
                .accessibilityLabel(fact.words)
                .accessibilityValue(fact == .alone ? chat.away.map { "until " + LaterClock().time($0.until) } ?? "" : HeaderRoom.wide ? help(fact) : "")
                .accessibilityHint(fact == .alone ? "Click when you’re back" : "")
                .help(help(fact))
                .padding(.leading, Self.before(index, said: said))
            }
        }
        .padding(.trailing, Self.end)
        .fixedSize()
    }
    /// Orange is for what needs a look. A blocked internet is what the person chose.
    private func ink(_ fact: HeaderFact) -> Color { fact == .leaves ? ChatInk.warning : Color.primary.opacity(0.8) }

    private func act(_ fact: HeaderFact) {
        switch fact {
        case .leaves, .blocked: SidePane(chat: chat.id, network: networkStandIn ?? state.network, browsers: browserStandIn ?? state.browsers).press(.network, state)
        case .awake: state.terminals.keepAwake(chat, false)
        case .alone: chat.away?.back()
        }
    }
    private func help(_ fact: HeaderFact) -> String {
        switch fact {
        case .leaves, .blocked: NetworkStatus(networkStandIn ?? state.network, chat: chat.id).help
        case .awake: "The Mac stays awake while this chat runs. Click to let it sleep again."
        case .alone: chat.away.map { AwayWords.bar($0.record, counts: $0.counts || !$0.record.fenced && !$0.record.blocked, folder: chat.name) } ?? ""
        }
    }

    /// The room before a fact: less between two that are signs alone.
    private static func before(_ index: Int, said: Int) -> CGFloat { index == 0 ? 0 : index <= said ? space : near }
    static func width(_ facts: [HeaderFact], said: Int) -> CGFloat {
        facts.enumerated().reduce(end) {
            $0 + before($1.offset, said: said) + sign + ($1.offset < said ? step + HeaderText.width($1.element.words, HeaderText.fact) : 0)
        }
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
