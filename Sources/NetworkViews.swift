import SwiftUI
import AppKit

// What the person sees of a chat's connections: the toolbar's Network button and its popover, with the busiest hosts,
// Block Internet and Quiet; and the chips that say why a connection was made, which the Network tab and the history
// share. The tab is in NetworkTab.swift, the history in NetworkHistoryWindow.swift.

// MARK: Words and numbers

/// Bytes as the Network views say them: in the disk's units, as Finder says sizes, with one decimal while it tells
/// something: 1.9 KB, 316 KB, 11.6 MB.
enum NetBytes {
    static func text(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(max(0, bytes)), unit = 0
        // 999.6 KB is said as 1 MB, not as 1000 KB.
        while value >= 999.5 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        guard unit > 0 else { return "\(Int(value)) B" }
        let decimal = value < 9.95 || unit >= 2 && value < 99.95
        var text = decimal ? String(format: "%.1f", value) : String(Int(value.rounded()))
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text + " " + units[unit]
    }
    /// "↑ 412 KB ↓ 11.6 MB".
    static func both(sent: Int64, received: Int64) -> String { "↑ \(text(sent)) ↓ \(text(received))" }
    /// The same for VoiceOver, which reads arrows as arrows.
    static func spoken(sent: Int64, received: Int64) -> String { "sent \(text(sent)), received \(text(received))" }
}

/// What the toolbar's Network button says about a chat: its symbol, the number on it, its colour and its words.
struct NetworkStatus: Equatable {
    enum Mode: Equatable {
        /// Block Internet is on: only this Mac and the local model can be reached.
        case offline
        /// The app cannot watch the chat's connections, or was told not to.
        case unwatched
        /// Something went to a host off the Mac.
        case online
        /// Nothing went further than this Mac.
        case local
    }
    var mode: Mode
    /// "Online · 5 hosts", "Offline · 3 blocked", "Local only", "Not watched".
    var words: String
    /// The number on the button: the hosts reached while online, the attempts stopped while offline. Nil: none.
    var count: Int?
    var symbol: String
    /// The tooltip, which says the totals.
    var help: String

    init(summary: NetSummary, blocked: Bool, watched: Bool, problem: String? = nil) {
        let totals = NetBytes.both(sent: summary.sent, received: summary.received)
        if blocked {
            // Only what the proxy refused is counted. What the sandbox stopped is not seen, so "0 blocked" is never said.
            mode = .offline
            words = summary.blocked > 0 ? "Offline · \(summary.blocked) blocked" : "Offline"
            count = summary.blocked > 0 ? summary.blocked : nil
            symbol = "network.slash"
            help = "Block Internet is on: programs in this chat can reach only this Mac and the local model."
                + (summary.blocked > 0 ? " \(Self.attempts(summary.blocked)) to go online \(summary.blocked == 1 ? "was" : "were") stopped." : "")
        } else if !watched || problem != nil {
            mode = .unwatched
            words = "Not watched"
            count = nil
            symbol = "network"
            help = "Shellstar does not see this chat's connections" + (problem.map { ": " + Self.sentence($0) } ?? ". Settings turns watching on.")
        } else if summary.hosts > 0 {
            mode = .online
            words = "Online · \(summary.hosts) \(summary.hosts == 1 ? "host" : "hosts")"
            count = summary.hosts
            symbol = "network"
            help = "\(words). \(totals) so far."
        } else {
            mode = .local
            words = "Local only"
            count = nil
            symbol = "network"
            help = "Nothing in this chat has gone online so far" + (summary.modelSent + summary.modelReceived > 0 ? ": only the local model was reached." : ".")
        }
    }

    @MainActor init(_ hub: NetworkHub, chat: UUID) {
        // A chat keeps the proxy it started with, or its lack of one, whatever the setting says since.
        let unwatched = hub.unwatched.contains(chat)
        self.init(summary: hub.summary(chat), blocked: hub.blocked.contains(chat), watched: !unwatched,
                  problem: unwatched && hub.policy.watch ? hub.problem : nil)
    }

    /// Green while online, orange while blocked, the toolbar's own colour otherwise.
    var tint: Color? {
        switch mode {
        case .online: .green
        case .offline: .orange
        case .unwatched, .local: nil
        }
    }

    private static func attempts(_ count: Int) -> String { count == 1 ? "1 attempt" : "\(count) attempts" }
    private static func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }
}

// MARK: Why

/// Why a connection was made, as a small capsule with a dot: Model green, Harness orange, Tool violet, Command yellow,
/// MCP teal. The colour is never all that says it: the words lead with the cause.
struct NetCauseChip: View {
    let cause: NetCause
    /// Other words than the cause's own, as the popover has for the local model: "Model · oMLX, local".
    var words: String? = nil

    var body: some View {
        let colour = Self.colour(cause.kind)
        HStack(spacing: 5) {
            Circle().fill(colour).frame(width: 6, height: 6)
            Text(words ?? cause.label).lineLimit(1).truncationMode(.tail)
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.leading, 7).padding(.trailing, 8).frame(height: 20)
        .background(Capsule().fill(colour.opacity(0.16)))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(words ?? cause.label)
        .help(Self.help(cause))
    }

    static func colour(_ kind: NetCause.Kind) -> Color {
        switch kind {
        case .model: .green
        case .harness: .orange
        // Violet, as the agent's own colour is; the agent's falls back to coral where the accent is purple, this stays.
        case .tool: Color(nsColor: .systemPurple)
        case .command: .yellow
        case .mcp: .teal
        case .unknown: .gray
        }
    }
    /// What each cause means, for the tooltip.
    static func help(_ cause: NetCause) -> String {
        switch cause {
        case .model: "To the chat's model on this Mac. It never leaves the Mac."
        case .harness(let what): "The harness's own" + (what.map { ": \($0)" } ?? ", such as telemetry or an update check")
        case .tool(let name): "A tool of the harness that reads the web: \(name)"
        case .command(let words): "A command the agent ran: \(words)"
        case .mcp(let name): "An MCP server: \(name)"
        case .unknown: "Why is not known"
        }
    }
}

/// The network symbol with the number on it, in the status's colour.
struct NetworkGlyph: View {
    let status: NetworkStatus

    var body: some View {
        symbol
            .overlay(alignment: .topTrailing) {
                if let count = status.count, let tint = status.tint {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.system(size: 8.5, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .frame(minWidth: 12, minHeight: 12)
                        .background(Capsule().fill(tint))
                        .fixedSize()
                        .offset(x: 8, y: -6)
                }
            }
            .accessibilityHidden(true)
    }

    /// Plain, it takes the colour of the toolbar's other symbols.
    @ViewBuilder private var symbol: some View {
        if let tint = status.tint {
            Image(systemName: status.symbol).foregroundStyle(tint)
        } else {
            Image(systemName: status.symbol)
        }
    }
}

// MARK: The toolbar's button

/// The toolbar's Network button for the chat that is shown: green with the hosts reached while it is online, orange
/// with the attempts stopped while Block Internet is on, plain otherwise. It opens the popover.
struct NetworkButton: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var standIn
    @State private var shown = false

    var body: some View {
        let hub = standIn ?? state.network
        let status = NetworkStatus(hub, chat: chat.id)
        Button { shown.toggle() } label: {
            Label { Text("Network") } icon: { NetworkGlyph(status: status) }
        }
        .help(status.help)
        .accessibilityValue(status.words)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            NetworkPopover(state: state, chat: chat, close: { shown = false })
                .environment(\.networkHub, hub)
        }
    }
}

// MARK: The popover

/// One host in the popover: what a chat's connections to it came to, and why the busiest of them was made.
struct NetHost: Equatable, Identifiable {
    var name: String
    var cause: NetCause
    var sent: Int64 = 0
    var received: Int64 = 0
    /// Attempts that Block Internet stopped.
    var blocked = 0
    var id: String { name }

    /// The hosts off the Mac, the busiest first, at most `limit`; and the local model, in a row of its own.
    static func top(_ flows: [NetFlow], limit: Int = 6) -> (hosts: [NetHost], model: NetHost?) {
        var hosts: [String: NetHost] = [:], weight: [String: Int64] = [:], model: NetHost?
        for flow in flows {
            if flow.cause == .model {
                var row = model ?? NetHost(name: flow.address, cause: .model)
                row.sent += flow.sent
                row.received += flow.received
                model = row
                continue
            }
            guard flow.online else { continue }
            let bytes = flow.sent + flow.received
            var row = hosts[flow.name] ?? NetHost(name: flow.name, cause: flow.cause)
            // The host's cause is that of its busiest connection, a known one before one that is not.
            if row.cause == .unknown && flow.cause != .unknown || flow.cause != .unknown && bytes > weight[flow.name, default: -1] {
                row.cause = flow.cause
                weight[flow.name] = bytes
            }
            if flow.outcome == .blocked { row.blocked += 1 }
            row.sent += flow.sent
            row.received += flow.received
            hosts[flow.name] = row
        }
        let sorted = hosts.values.sorted {
            let (a, b) = ($0.sent + $0.received, $1.sent + $1.received)
            if a != b { return a > b }
            if $0.blocked != $1.blocked { return $0.blocked > $1.blocked }
            return $0.name < $1.name
        }
        return (Array(sorted.prefix(limit)), model)
    }
}

/// What the toolbar's Network button opens: the chat's status with its totals, the busiest hosts with why, the local
/// model apart, Block Internet and Quiet, and Show Network.
struct NetworkPopover: View {
    let state: PickerState
    let chat: OpenChat
    var close: () -> Void = {}
    @Environment(\.networkHub) private var standIn
    @Environment(\.browserHub) private var browserStandIn

    static let width: CGFloat = 340
    static let blockLine = "Only the local model stays reachable. Switching restarts the chat."
    static let quietLine = "Asks the harness not to send telemetry or look for updates. Switching restarts the chat."
    /// Block Internet's line for a harness, with what it does not reach of that harness.
    static func blockWords(_ harness: String) -> String {
        [blockLine, NetworkHub.blockGaps[harness], NetworkHub.gap(of: harness)].compactMap { $0 }.joined(separator: " ")
    }
    /// Quiet's line for a harness, with what its own switches leave on.
    static func quietWords(_ harness: String) -> String {
        [quietLine, NetworkHub.quietGaps[harness]].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        let hub = standIn ?? state.network, browsers = browserStandIn ?? state.browsers
        let status = NetworkStatus(hub, chat: chat.id), summary = hub.summary(chat.id)
        let top = NetHost.top(hub.latest(chat.id))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                NetworkGlyph(status: status.withoutCount).font(.system(size: 15))
                Text(status.words).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if summary.sent + summary.received > 0 {
                    Text(NetBytes.both(sent: summary.sent, received: summary.received))
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                        .accessibilityLabel(NetBytes.spoken(sent: summary.sent, received: summary.received))
                } else if status.mode == .offline {
                    Text("This chat").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            .help(status.help)
            Divider().padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 10) {
                if status.mode == .unwatched {
                    Text(status.help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if top.hosts.isEmpty && top.model == nil {
                    Text("Nothing has gone out yet.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(top.hosts) { host in HostRow(host: host) }
                if let model = top.model {
                    HostRow(host: model, words: "Model · \(state.engine.name), local")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            Divider().padding(.horizontal, 14)
            VStack(alignment: .leading, spacing: 12) {
                NetworkSwitch(title: "Block Internet", line: Self.blockWords(chat.tool), on: hub.blocked.contains(chat.id)) {
                    hub.change(chat.id, blocked: $0, quiet: hub.quiet.contains(chat.id))
                }
                NetworkSwitch(title: "Quiet", line: Self.quietWords(chat.tool), on: hub.quiet.contains(chat.id)) {
                    hub.change(chat.id, blocked: hub.blocked.contains(chat.id), quiet: $0)
                }
                HStack {
                    Spacer()
                    let tab = NetworkTab.shown(chat.id, network: hub, browsers: browsers)
                    Button(tab ? "Hide Network" : "Show Network") {
                        NetworkTab.show(chat.id, !tab, network: hub, browsers: browsers)
                        close()
                    }
                    .help(tab ? "Hide the chat's connections beside its terminal" : "Show each of the chat's connections beside its terminal")
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 14)
        }
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Network")
    }

    /// A host: its name over why, and what went out and came in; or how often Block Internet stopped it.
    private struct HostRow: View {
        let host: NetHost
        var words: String? = nil

        var body: some View {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(host.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    NetCauseChip(cause: host.cause, words: words)
                }
                .layoutPriority(1)
                Spacer(minLength: 6)
                if host.blocked > 0 && host.sent + host.received == 0 {
                    Text(host.blocked == 1 ? "Blocked" : "Blocked ×\(host.blocked)")
                        .font(.callout.weight(.medium)).foregroundStyle(NetTone.orange)
                } else {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("↑ " + NetBytes.text(host.sent))
                        Text("↓ " + NetBytes.text(host.received))
                    }
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    .fixedSize()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel(host.name)
            .accessibilityValue([words ?? host.cause.label,
                                 host.blocked > 0 && host.sent + host.received == 0
                                    ? "blocked \(host.blocked == 1 ? "once" : "\(host.blocked) times")"
                                    : NetBytes.spoken(sent: host.sent, received: host.received)].joined(separator: ", "))
        }
    }
}

extension NetworkStatus {
    /// The same, without the number: the popover's heading says it in words.
    var withoutCount: NetworkStatus {
        var copy = self
        copy.count = nil
        return copy
    }
}

/// A switch with its name and a line under it that says what it does, the switch at the trailing edge.
struct NetworkSwitch: View {
    let title: String
    let line: String
    let on: Bool
    let set: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(line).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(title, isOn: Binding(get: { on }, set: { set($0) }))
                .toggleStyle(.switch).labelsHidden()
                .accessibilityHint(line)
                .help(line)
        }
    }
}
