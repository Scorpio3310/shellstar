import SwiftUI
import AppKit

// What the window says of a chat's connections outside the page that lists them: sizes, how a chat stands with the network,
// for the bar and the side pane's sign, and the chips by which the history tells causes apart. The page is in
// NetworkPage.swift, which of the pane's pages shows in SidePane.swift, the history in NetworkHistoryWindow.swift.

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

/// How a chat stands with the network: its symbol, a number, its colour and its words. The bar's facts and
/// the side pane's sign say it.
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
    /// The number in the words: the hosts reached while online, the attempts stopped while offline. Nil: none.
    var count: Int?
    var symbol: String
    /// Arrows up and down in a circle, for what goes out and comes in.
    static let symbol = "arrow.up.arrow.down.circle"
    /// The tooltip, which says the totals.
    var help: String

    init(summary: NetSummary, blocked: Bool, watched: Bool, problem: String? = nil) {
        let totals = NetBytes.both(sent: summary.sent, received: summary.received)
        if blocked, let host = summary.modelHost {
            // A model of the engine's own on this Mac that it passes on elsewhere: no sandbox of the chat's holds that engine.
            // A chat does not start so, but its harness can be told to go on with such a model.
            mode = .online
            words = "Online · remote model"
            count = summary.hosts
            symbol = Self.symbol
            help = "Block Internet is on, but this chat's model is at \(host), not on this Mac: what the chat reads and writes goes there. \(totals) so far."
        } else if blocked {
            // Only what the proxy refused is counted. What the sandbox stopped is not seen, so "0 blocked" is never said.
            mode = .offline
            words = summary.blocked > 0 ? "Offline · \(summary.blocked) blocked" : "Offline"
            count = summary.blocked > 0 ? summary.blocked : nil
            symbol = Self.symbol
            help = "Block Internet is on: programs in this chat can reach only this Mac and the local model."
                + (summary.blocked > 0 ? " \(Self.attempts(summary.blocked)) to go online \(summary.blocked == 1 ? "was" : "were") stopped." : "")
        } else if !watched || problem != nil {
            mode = .unwatched
            words = "Not watched"
            count = nil
            symbol = Self.symbol
            help = "Shellstar does not see this chat's connections" + (problem.map { ": " + Self.sentence($0) } ?? ". Settings turns watching on.")
        } else if summary.hosts > 0 {
            mode = .online
            // A model on another computer is said as that, also where nothing else went out.
            let alone = summary.hosts == 1 && summary.modelHost != nil
            let said = alone ? "Online · remote model" : "Online · \(summary.hosts) \(summary.hosts == 1 ? "host" : "hosts")"
            words = said
            count = summary.hosts
            symbol = Self.symbol
            help = summary.modelHost.map { host in
                alone ? "This chat's model is at \(host), not on this Mac. Nothing else has gone online. \(totals) so far."
                    : "\(said), with this chat's model at \(host), not on this Mac. \(totals) so far."
            } ?? "\(said). \(totals) so far."
            if summary.browsed { help += " What the browser beside the chat reached is not counted." }
        } else if summary.searches > 0, !summary.browsed {
            mode = .online
            words = "Online · web search"
            count = nil
            symbol = Self.symbol
            help = "\(summary.searches == 1 ? "1 web search" : "\(summary.searches) web searches") for this chat went out by \(summary.searcher ?? "the model’s server"). The chat's programs reached nothing."
        } else if summary.browsed {
            mode = .online
            words = "Online · browser"
            count = nil
            symbol = Self.symbol
            let places = summary.pane + summary.paneNear
            help = "The browser beside this chat reached \(places == 1 ? "1 other computer" : "\(places) other computers"). The chat's programs reached none."
        } else {
            mode = .local
            words = "Local only"
            count = nil
            symbol = Self.symbol
            help = summary.unanswered > 0 ? "Nothing that this chat tried online has answered so far." : "Nothing in this chat has gone online since it was opened" + (summary.modelSent + summary.modelReceived > 0 ? ": only the local model was reached." : ".")
        }
    }

    @MainActor init(_ hub: NetworkHub, chat: UUID) {
        // A chat keeps the proxy it started with, or its lack of one, whatever the setting says since.
        let unwatched = hub.unwatched.contains(chat)
        self.init(summary: hub.summary(chat), blocked: hub.blocked.contains(chat), watched: !unwatched,
                  problem: unwatched && hub.policy.watch ? hub.reasons[chat] ?? hub.problem : nil)
        let outside = hub.outside[chat]?.count ?? 0
        if outside > 0, hub.blocked.contains(chat) { help += outside == 1 ? " 1 program from before still runs without the block." : " \(outside) programs from before still run without the block." }
    }

    /// Green while online, orange while blocked, no colour of its own otherwise.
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
    /// Other words than the cause's own: "Model · remote".
    var words: String? = nil
    /// The model is on another computer.
    var elsewhere = false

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
        .help(elsewhere ? Self.elsewhereHelp : Self.help(cause))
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
    static let elsewhereHelp = "To the chat's model, which is not on this Mac: what the chat reads and writes goes there"
    /// What each cause means, for the tooltip.
    static func help(_ cause: NetCause) -> String {
        switch cause {
        case .model: "To the chat's model on this Mac. It never leaves the Mac."
        case .harness(let what): "The harness's own" + (what.map { ": " + NetCause.said($0).lowercased() } ?? ", such as statistics or a look for updates")
        case .tool(let name): "A tool of the harness that reads the web: \(name)"
        case .command(let words): "A command the agent ran: \(words)"
        case .mcp(let name): "An MCP server: \(name)"
        case .unknown: "The reason is not known"
        }
    }
}

// MARK: Colours

/// Colours for words in the Network views: the window's ink for a warning, and a green that reads as text too, which the
/// system's does not on a light surface.
enum NetTone {
    static let green = Color(nsColor: NSColor(name: "NetGreen") {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .systemGreen : NSColor(srgbRed: 0.1, green: 0.52, blue: 0.2, alpha: 1)
    })
    static let orange = ChatInk.warning
}
