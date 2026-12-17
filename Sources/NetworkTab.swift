import SwiftUI
import AppKit

// The pane beside a chat's terminal holds the browser and the chat's connections, one at a time, with a switch between
// them on top: [Browser | Network]. With the browser off in Settings it holds the connections alone.

// MARK: Which tab, and the switch

extension NetworkTab {
    /// Whether the pane beside the chat's terminal is open at all: for the browser, or for the Network tab.
    @MainActor static func open(_ chat: UUID, network: NetworkHub, browsers: BrowserHub) -> Bool {
        browsers.policy.enabled && browsers.shown.contains(chat) || network.tabs.contains(chat)
    }
    /// Whether the pane shows the Network tab.
    @MainActor static func shown(_ chat: UUID, network: NetworkHub, browsers: BrowserHub) -> Bool { network.tabs.contains(chat) }
    /// Shows the Network tab in the pane, opening the pane if it is closed; or closes the pane. The browser, while it is
    /// on, keeps its place behind the tab, so that the switch on top brings it back.
    @MainActor static func show(_ chat: UUID, _ on: Bool, network: NetworkHub, browsers: BrowserHub) {
        if on {
            network.tabs.insert(chat)
            if browsers.policy.enabled { browsers.shown.insert(chat) }
        } else {
            network.tabs.remove(chat)
            browsers.shown.remove(chat)
        }
    }
}

/// The pane beside a chat's terminal: the switch between the browser and the chat's connections on top, and the one
/// chosen under it. A question about a site, which only the browser can show, brings the browser to the front.
struct ChatSidePane: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var browserStandIn
    @Environment(\.networkHub) private var networkStandIn
    /// Which connections the Network tab lists. Online at first: what left the Mac.
    @State private var filter = NetFilter.standard

    var body: some View {
        let browsers = browserStandIn ?? state.browsers, network = networkStandIn ?? state.network
        let front = network.tabs.contains(chat.id)
        VStack(spacing: 0) {
            SidePaneBar(chat: chat.id, network: network, browsers: browsers, filter: front ? $filter : nil)
            if front {
                NetworkTab(state: state, chat: chat, filter: $filter)
            } else {
                BrowserPane(state: state, chat: chat)
            }
        }
        .background(BrowserSurface.colour)
        .onChange(of: browsers.approvals[chat.id] != nil) { _, asking in
            if asking { network.tabs.remove(chat.id) }
        }
    }
}

/// The row on top of the pane: [Browser | Network], and the Network tab's filter. With the browser off in Settings, the
/// tab's name and a button that closes it.
struct SidePaneBar: View {
    enum Tab: Hashable { case browser, network }
    let chat: UUID
    let network: NetworkHub
    let browsers: BrowserHub
    /// The Network tab's filter, while the tab shows.
    var filter: Binding<NetFilter>?

    var body: some View {
        HStack(spacing: 10) {
            if browsers.policy.enabled {
                Picker("Pane", selection: Binding(get: { network.tabs.contains(chat) ? Tab.network : .browser }, set: choose)) {
                    Text("Browser").tag(Tab.browser)
                    Text("Network").tag(Tab.network)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Show the browser or the chat's connections")
            } else {
                Text("Network").font(.headline).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 6)
            if let filter {
                NetFilterPicker(filter: filter)
            }
            if !browsers.policy.enabled {
                Button("Hide Network", systemImage: "xmark") { NetworkTab.show(chat, false, network: network, browsers: browsers) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Hide Network")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, BrowserTabStrip.inset).padding(.top, 8).padding(.bottom, filter == nil ? 0 : 8)
    }

    private func choose(_ tab: Tab) {
        if tab == .network { network.tabs.insert(chat) } else {
            network.tabs.remove(chat)
            browsers.shown.insert(chat)
        }
    }
}

// MARK: Filters

/// Which of the chat's connections the Network tab lists.
enum NetFilter: String, CaseIterable, Identifiable {
    case all, online, harness, tools, commands, model
    /// What the tab lists at first: what left the Mac.
    static let standard = NetFilter.online
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .online: "Online"
        case .harness: "Harness"
        case .tools: "Tools"
        case .commands: "Commands"
        case .model: "Model"
        }
    }
    var help: String {
        switch self {
        case .all: "Every connection, the local model's too"
        case .online: "What left the Mac, or tried to"
        case .harness: "The harness's own: telemetry, update checks, model lists"
        case .tools: "The harness's web tools and MCP servers"
        case .commands: "Commands the agent ran, such as npm install"
        case .model: "The chat's model, on this Mac"
        }
    }

    func admits(_ flow: NetFlow) -> Bool {
        switch self {
        case .all: true
        case .online: flow.online
        case .harness: flow.cause.kind == .harness
        case .tools: flow.cause.kind == .tool || flow.cause.kind == .mcp
        case .commands: flow.cause.kind == .command
        case .model: flow.cause == .model
        }
    }
}

/// The filters as a row of words, the chosen one in a capsule, as a scope bar has them; in a narrow pane, a menu.
struct NetFilterPicker: View {
    @Binding var filter: NetFilter

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                ForEach(NetFilter.allCases) { each in
                    Button { filter = each } label: {
                        Text(each.title)
                            .font(.callout.weight(each == filter ? .semibold : .regular))
                            .foregroundStyle(each == filter ? .primary : .secondary)
                            .padding(.horizontal, 9).frame(height: 22)
                            .background { if each == filter { Capsule().fill(.quaternary) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(each.help)
                    .accessibilityAddTraits(each == filter ? .isSelected : [])
                }
            }
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Show")
            Picker("Show", selection: $filter) {
                ForEach(NetFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .help("Which connections to list")
        }
    }
}

// MARK: The tab

/// Colours for words in the Network views. The system's green and orange read well on a dark surface; on a light one
/// they are too pale for text, and deeper shades say the same.
enum NetTone {
    static let green = Color(nsColor: NSColor(name: "NetGreen") {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemGreen : NSColor(srgbRed: 0.1, green: 0.52, blue: 0.2, alpha: 1)
    })
    static let orange = Color(nsColor: NSColor(name: "NetOrange") {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemOrange : NSColor(srgbRed: 0.76, green: 0.36, blue: 0, alpha: 1)
    })
    static let red = Color(nsColor: NSColor(name: "NetRed") {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemRed : NSColor(srgbRed: 0.8, green: 0.13, blue: 0.1, alpha: 1)
    })
}

/// Each of the chat's connections, the newest first: when, where to and by which program, why, how much each way, and
/// whether it is still open. A row opens to show the programs that led to it and the command or tool call that made
/// it. Under the list, what went online in all, and apart, what went to the local model.
struct NetworkTab: View {
    let state: PickerState
    let chat: OpenChat
    @Binding var filter: NetFilter
    @Environment(\.networkHub) private var standIn
    @Environment(\.colorScheme) private var scheme
    /// The rows that are open.
    @State private var opened: Set<Int64> = []
    /// The list's width, which says how its rows are laid out.
    @State private var width: CGFloat = 600

    /// How the rows fit the list's width.
    enum Layout: Equatable {
        /// Columns, the time first.
        case columns
        /// Columns, with the time beside the program.
        case timeless
        /// Two lines a row.
        case lines
    }
    /// The list has columns from this width on, and the time in a column of its own from the next.
    static let columnsFrom: CGFloat = 560, timeFrom: CGFloat = 640
    static func layout(_ width: CGFloat) -> Layout { width >= timeFrom ? .columns : width >= columnsFrom ? .timeless : .lines }

    /// The widths of the columns: the time, why, out, in and how it ended. The host takes the rest.
    enum Column {
        static let time: CGFloat = 64, why: CGFloat = 168, out: CGFloat = 58, into: CGFloat = 62, end: CGFloat = 50
        static let gap: CGFloat = 8, edge: CGFloat = 10, chevron: CGFloat = 10
    }

    var body: some View {
        let hub = standIn ?? state.network
        let flows = hub.latest(chat.id), listed = flows.filter(filter.admits)
        let status = NetworkStatus(hub, chat: chat.id), layout = Self.layout(width)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if status.mode == .unwatched && flows.isEmpty {
                    empty(status.help)
                } else if listed.isEmpty {
                    empty(flows.isEmpty ? "Nothing has gone out yet." : "No connections under \(filter.title).", all: !flows.isEmpty)
                } else {
                    if layout != .lines { header(layout) }
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(listed) { flow in
                                NetFlowRow(flow: flow, layout: layout, open: opened.contains(flow.id)) {
                                    if opened.contains(flow.id) { opened.remove(flow.id) } else { opened.insert(flow.id) }
                                }
                            }
                            if let dropped = hub.dropped[chat.id], dropped > 0 {
                                Text("\(dropped) older connection\(dropped == 1 ? " is" : "s are") not listed.")
                                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 10)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Connections")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            }
            .background {
                // The card's shadow, as the browser's page has.
                RoundedRectangle(cornerRadius: BrowserPageContainer.corner, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.09), radius: 2.5, y: 1)
            }
            .padding(.horizontal, BrowserPane.cardMargin)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            NetworkFooter(summary: hub.summary(chat.id), status: status)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Network")
    }

    private func header(_ layout: Layout) -> some View {
        HStack(spacing: Column.gap) {
            Color.clear.frame(width: Column.chevron, height: 1)
            if layout == .columns { Text("Time").frame(width: Column.time, alignment: .leading) }
            Text("Host · Process").frame(maxWidth: .infinity, alignment: .leading)
            Text("Why").frame(width: Column.why, alignment: .leading)
            Text("↑ Out").frame(width: Column.out, alignment: .trailing)
            Text("↓ In").frame(width: Column.into, alignment: .trailing)
            Color.clear.frame(width: Column.end, height: 1)
        }
        .font(.system(size: 10, weight: .semibold)).textCase(.uppercase).foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, Column.edge).frame(height: 26)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityHidden(true)
    }

    private func empty(_ line: String, all: Bool = false) -> some View {
        VStack(spacing: 10) {
            Text(line).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if all {
                Button("Show All") { filter = .all }.controlSize(.small)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One connection. The row is a button that opens and closes its details.
struct NetFlowRow: View {
    let flow: NetFlow
    let layout: NetworkTab.Layout
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false
    typealias Column = NetworkTab.Column

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                Group {
                    if layout == .lines { lines } else { columns }
                }
                .padding(.horizontal, Column.edge).padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.spoken(flow))
            .accessibilityValue(open ? "Open" : "")
            .accessibilityHint(open ? "Hides the details" : "Shows the programs and the command")
            if open {
                NetFlowDetails(flow: flow)
                    .padding(.leading, Column.edge + Column.chevron + Column.gap + (layout == .columns ? Column.time + Column.gap : 0))
                    .padding(.trailing, Column.edge).padding(.bottom, 10)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(open ? 0.05 : hovering ? 0.035 : 0))
                .padding(.horizontal, 4)
        }
        .onHover { hovering = $0 }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
            .rotationEffect(.degrees(open ? 90 : 0))
            .frame(width: Column.chevron)
    }

    private var columns: some View {
        HStack(spacing: Column.gap) {
            chevron
            if layout == .columns {
                Text(Self.time(flow.started)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    .fixedSize().frame(width: Column.time, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 1) {
                host
                if layout == .columns {
                    Text(flow.process).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    processAndTime
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NetCauseChip(cause: flow.cause).frame(maxWidth: Column.why, alignment: .leading).frame(width: Column.why, alignment: .leading)
            Text(NetBytes.text(flow.sent)).frame(width: Column.out, alignment: .trailing)
            Text(NetBytes.text(flow.received)).frame(width: Column.into, alignment: .trailing)
            end.frame(width: Column.end, alignment: .trailing)
        }
        .font(.system(size: 12, design: .monospaced)).lineLimit(1)
    }

    private var lines: some View {
        HStack(alignment: .top, spacing: Column.gap) {
            chevron.padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    host.layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(NetBytes.both(sent: flow.sent, received: flow.received))
                        .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
                HStack(spacing: 6) {
                    NetCauseChip(cause: flow.cause).layoutPriority(1)
                    processAndTime
                    Spacer(minLength: 0)
                    end.font(.system(size: 11.5))
                }
            }
        }
    }

    /// The program, shortened if it must be, and when it connected, always whole.
    private var processAndTime: some View {
        HStack(spacing: 0) {
            if !flow.process.isEmpty { Text(flow.process + " · ").lineLimit(1) }
            Text(Self.time(flow.started)).fixedSize()
        }
        .font(.system(size: 11.5)).foregroundStyle(.secondary)
    }

    private var host: some View {
        HStack(spacing: 5) {
            Text(flow.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            if flow.seenBy == .socket {
                Text("direct")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(NetTone.red)
                    .padding(.horizontal, 5).frame(height: 15)
                    .overlay(Capsule().strokeBorder(NetTone.red.opacity(0.7), lineWidth: 1))
                    .fixedSize()
                    .help("It went around the chat's proxy: Shellstar saw its address, and the name only if the proxy had looked it up")
            }
        }
    }

    private var end: some View {
        let (words, tone) = Self.ending(flow.outcome)
        return Text(words).foregroundStyle(tone).lineLimit(1)
            .help(Self.endHelp(flow.outcome))
    }

    static func time(_ date: Date) -> String { timeFormat.string(from: date) }
    private static let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm:ss"
        return format
    }()

    /// How the connection ended, in a word, and its colour.
    static func ending(_ outcome: NetOutcome) -> (String, AnyShapeStyle) {
        switch outcome {
        case .open: ("open", AnyShapeStyle(NetTone.green))
        case .closed: ("done", AnyShapeStyle(.secondary))
        case .refused: ("refused", AnyShapeStyle(.secondary))
        case .blocked: ("blocked", AnyShapeStyle(NetTone.orange))
        case .failed: ("failed", AnyShapeStyle(NetTone.red))
        }
    }
    static func endHelp(_ outcome: NetOutcome) -> String {
        switch outcome {
        case .open: "Still open"
        case .closed: "Closed"
        case .refused: "Refused by the far end, or there is no such host"
        case .blocked: "Stopped by Block Internet"
        case .failed(let why): why.isEmpty ? "Failed" : "Failed: " + why
        }
    }

    /// The row in words, for VoiceOver.
    static func spoken(_ flow: NetFlow) -> String {
        var parts = [flow.name + (flow.seenBy == .socket ? ", direct" : ""), flow.process, flow.cause.label]
        if flow.outcome == .blocked { parts.append("blocked") } else {
            parts.append(NetBytes.spoken(sent: flow.sent, received: flow.received))
            parts.append(endHelp(flow.outcome).lowercased())
        }
        parts.append("at " + time(flow.started))
        return parts.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// An open row: the programs from the harness down to the one that connected, the command or the tool call that made
/// the connection, and where it went.
struct NetFlowDetails: View {
    let flow: NetFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if flow.chain.count > 1 {
                Text(flow.chain.joined(separator: " › "))
                    .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                    .accessibilityLabel("Programs: " + flow.chain.joined(separator: ", then "))
            }
            if let detail = flow.detail, !detail.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.kind(flow.cause)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Text(detail).font(.system(size: 12, design: .monospaced))
                        .lineLimit(6).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Text(Self.facts(flow)).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the detail is, by the cause: "Command", "Tool call".
    static func kind(_ cause: NetCause) -> String {
        switch cause.kind {
        case .command: "Command"
        case .tool: "Tool call"
        case .mcp: "MCP server"
        case .harness: "Harness"
        case .model: "Model"
        case .unknown: "Detail"
        }
    }

    /// Where it went, how it was seen, and for how long.
    static func facts(_ flow: NetFlow) -> String {
        var parts = [flow.address]
        parts.append(flow.seenBy == .proxy ? "through the chat's proxy" : "seen as a socket, around the proxy")
        if let ended = flow.ended {
            parts.append("took " + Self.duration(ended.timeIntervalSince(flow.started)))
        } else if flow.outcome == .open {
            parts.append("open since " + NetFlowRow.time(flow.started))
        }
        if case .failed(let why) = flow.outcome, !why.isEmpty { parts.append(why) }
        return parts.joined(separator: " · ")
    }
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "\(max(1, Int((seconds * 1000).rounded()))) ms" }
        if seconds < 60 { return String(format: seconds < 10 ? "%.1f s" : "%.0f s", seconds) }
        let minutes = Int(seconds) / 60
        return minutes < 60 ? "\(minutes) min \(Int(seconds) % 60) s" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

/// Under the list: what went online, and apart from it, what went to the local model.
struct NetworkFooter: View {
    let summary: NetSummary
    let status: NetworkStatus

    var body: some View {
        let online = status.mode == .online
            ? "Online: \(summary.hosts) \(summary.hosts == 1 ? "host" : "hosts") · " + NetBytes.both(sent: summary.sent, received: summary.received)
            : status.words
        let model = summary.modelSent + summary.modelReceived > 0
            ? "Model (local): " + NetBytes.both(sent: summary.modelSent, received: summary.modelReceived) : nil
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(online).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let model { Text(model).foregroundStyle(NetTone.green) }
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(online).foregroundStyle(.secondary)
                if let model { Text(model).foregroundStyle(NetTone.green) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout).monospacedDigit().lineLimit(1)
        .padding(.horizontal, BrowserTabStrip.inset + 4).padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .help(status.help)
    }
}
