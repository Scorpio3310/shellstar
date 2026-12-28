import SwiftUI
import AppKit

// Window › Network History…, and Network… in an open chat's menu: what the chats sent and got over days and months, by
// harness, period and project, or for one chat. The history on disk is `NetworkHistory`'s; this window only reads it,
// through `NetworkHistoryReading`.

// MARK: What the window reads

/// One line of the history: what one chat's programs sent to one host and got from it, for one cause, on one day.
struct NetworkHistoryEntry: Sendable, Equatable {
    /// The day, at its start.
    var day: Date
    /// Nil where the history keeps only the day's sums, as it does after 30 days.
    var chat: UUID?
    /// The harness, by its id: `codex`.
    var harness: String
    /// The project's folder.
    var project: String
    /// The host, or the address where no name was known.
    var host: String
    var cause: NetCause
    /// How many connections.
    var flows = 1
    var sent: Int64 = 0
    var received: Int64 = 0
}

/// What the window asks for: the lines from a time on, of one harness, one project or one chat when it names them.
struct NetworkHistoryQuery: Sendable, Equatable {
    var since: Date
    var harness: String?
    var project: String?
    var chat: UUID?
}

/// The harnesses and the projects that the history has anything of, for the window's pickers.
struct NetworkHistoryChoices: Sendable, Equatable {
    /// By their ids.
    var harnesses: [String] = []
    /// By their folders.
    var projects: [String] = []
}

/// What the Network History window reads. The history on disk answers it; the checks and the pictures hand in a
/// stand-in.
protocol NetworkHistoryReading: Sendable {
    /// The lines from `query.since` on, of the query's harness, project and chat when it names them.
    func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry]
    /// The harnesses and the projects it has anything of.
    func choices() async throws -> NetworkHistoryChoices
}

/// A history with nothing in it, for a window opened before the history on disk is there.
struct EmptyNetworkHistory: NetworkHistoryReading {
    func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] { [] }
    func choices() async throws -> NetworkHistoryChoices { NetworkHistoryChoices() }
}

// MARK: What the window shows

/// How far back the window looks.
enum NetworkPeriod: String, CaseIterable, Identifiable {
    case today, week, month, year
    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Today"
        case .week: "7 Days"
        case .month: "30 Days"
        case .year: "12 Months"
        }
    }
    /// In the line of totals: "Codex · last 7 days · …".
    var words: String {
        switch self {
        case .today: "today"
        case .week: "last 7 days"
        case .month: "last 30 days"
        case .year: "last 12 months"
        }
    }
    /// Where it starts: the start of today, or that many days or months before today's start.
    func since(_ now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .today: return today
        case .week: return calendar.date(byAdding: .day, value: -6, to: today) ?? today
        case .month: return calendar.date(byAdding: .day, value: -29, to: today) ?? today
        case .year: return calendar.date(byAdding: .month, value: -12, to: today) ?? today
        }
    }
}

/// The chat the window was opened for, from its row.
struct NetworkHistoryChat: Equatable {
    var id: UUID
    var name: String
    /// The harness, by its id.
    var harness: String
    var folder: String
}

extension NetworkHistoryChat {
    @MainActor init(_ chat: OpenChat) { self.init(id: chat.id, name: chat.name, harness: chat.tool, folder: chat.folder) }
}

/// What the history's lines come to: the line of totals, the bars by cause, the models on this Mac apart, and the
/// busiest hosts.
struct NetworkHistorySums: Equatable {
    /// One bar: what one cause sent and got, and its busiest words: "telemetry, update, plugin marketplace".
    struct Bar: Equatable, Identifiable {
        var kind: NetCause.Kind
        var sent: Int64 = 0
        var received: Int64 = 0
        var words: [String] = []
        var id: NetCause.Kind { kind }
        var bytes: Int64 { sent + received }
    }
    /// One host: why, in how many chats, and how much each way.
    struct Host: Equatable, Identifiable {
        var name: String
        var cause: NetCause
        var runs: Int
        var sent: Int64
        var received: Int64
        var id: String { name }
        /// Its cause as the chip says it. No model on this Mac is among the hosts.
        var why: String { cause == .model ? NetCause.modelElsewhere : cause.label }
    }

    /// The chats the lines are of. A day the history keeps only as sums counts as one.
    var chats = 0
    /// Hosts off the Mac.
    var hosts = 0
    /// Online, both ways.
    var sent: Int64 = 0
    var received: Int64 = 0
    /// Harness, Tool and Command always, in that order; MCP, Unknown and models on other computers after them when they
    /// have anything.
    var bars: [Bar] = []
    /// To and from the models on this Mac.
    var modelSent: Int64 = 0
    var modelReceived: Int64 = 0
    /// The busiest hosts off the Mac, first the one with most bytes.
    var top: [Host] = []

    init(_ entries: [NetworkHistoryEntry], limit: Int = 10) {
        func run(_ entry: NetworkHistoryEntry) -> String {
            entry.chat?.uuidString ?? "\(entry.day.timeIntervalSince1970) \(entry.harness) \(entry.project)"
        }
        var runs = Set<String>(), bars: [NetCause.Kind: Bar] = [:], words: [NetCause.Kind: [String: Int64]] = [:]
        var hosts: [String: (cause: NetCause, weight: Int64, runs: Set<String>, sent: Int64, received: Int64)] = [:]
        for entry in entries {
            runs.insert(run(entry))
            // A server on this Mac did not go online: the model's, or a project's dev server.
            guard !NetFlow.local(entry.host) else {
                if entry.cause == .model {
                    modelSent += entry.sent
                    modelReceived += entry.received
                }
                continue
            }
            sent += entry.sent
            received += entry.received
            let kind = entry.cause.kind, bytes = entry.sent + entry.received
            bars[kind, default: Bar(kind: kind)].sent += entry.sent
            bars[kind, default: Bar(kind: kind)].received += entry.received
            if let word = entry.cause == .model ? entry.host : Self.word(entry.cause) { words[kind, default: [:]][word, default: 0] += bytes }
            var host = hosts[entry.host] ?? (entry.cause, -1, [], 0, 0)
            if host.cause == .unknown && entry.cause != .unknown || entry.cause != .unknown && bytes > host.weight {
                (host.cause, host.weight) = (entry.cause, bytes)
            }
            host.runs.insert(run(entry))
            host.sent += entry.sent
            host.received += entry.received
            hosts[entry.host] = host
        }
        chats = runs.count
        self.hosts = hosts.count
        self.bars = [NetCause.Kind.harness, .tool, .command, .mcp, .unknown, .model].compactMap { kind in
            guard var bar = bars[kind] ?? ([.harness, .tool, .command].contains(kind) ? Bar(kind: kind) : nil) else { return nil }
            bar.words = (words[kind] ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3).map(\.key)
            return bar
        }
        top = hosts.map { Host(name: $0.key, cause: $0.value.cause, runs: $0.value.runs.count, sent: $0.value.sent, received: $0.value.received) }
            .sorted { $0.sent + $0.received != $1.sent + $1.received ? $0.sent + $0.received > $1.sent + $1.received : $0.name < $1.name }
            .prefix(limit).map { $0 }
    }

    /// The word a cause adds after its kind: the harness's errand, the tool's or MCP server's name, the command's program.
    static func word(_ cause: NetCause) -> String? {
        switch cause {
        case .harness(let what): what.map { NetCause.said($0).lowercased() }
        case .tool(let name), .mcp(let name): name
        case .command(let words): words.split(separator: " ").first.map(String.init)
        case .model, .unknown: nil
        }
    }
    static func title(_ kind: NetCause.Kind) -> String {
        switch kind {
        // The models on this Mac have a line of their own.
        case .model: NetCause.modelElsewhere
        case .harness: "The harness itself"
        case .tool: "Tools"
        case .command: "Commands"
        case .mcp: "MCP servers"
        case .unknown: "Reason not known"
        }
    }
}

/// The window's choices and what they found. The choices are kept while the window is closed.
@MainActor @Observable final class NetworkHistoryModel {
    let store: any NetworkHistoryReading
    /// The harness, by its id. Nil: every harness.
    var harness: String? {
        didSet { if harness != oldValue { if chat?.harness != harness { chat = nil }; reload() } }
    }
    var period = NetworkPeriod.week {
        didSet { if period != oldValue { reload() } }
    }
    /// The project's folder. Nil: every project.
    var project: String? {
        didSet { if project != oldValue { if chat?.folder != project { chat = nil }; reload() } }
    }
    /// The chat the window shows alone. Nil: every chat of the choices above.
    var chat: NetworkHistoryChat? {
        didSet { if chat != oldValue { reload() } }
    }
    private(set) var choices = NetworkHistoryChoices()
    private(set) var sums = NetworkHistorySums([])
    /// Whether anything was found.
    private(set) var empty = true
    /// Why the history could not be read, when it could not.
    private(set) var problem: String?
    /// The engine's name, for the line of the models on this Mac. Empty when the one in use is elsewhere.
    var engine = "oMLX"
    @ObservationIgnored var now: () -> Date = { Date() }
    /// The reading under way. A newer one takes its place.
    @ObservationIgnored private var reading: Task<Void, Never>?

    init(store: any NetworkHistoryReading) { self.store = store }

    /// What the window was asked to show: one chat, or every chat of the choices made before.
    func show(_ chat: NetworkHistoryChat?) {
        if let chat {
            // Its harness and project are set first, so that they do not clear the chat.
            self.chat = chat
            harness = chat.harness
            project = chat.folder
        } else {
            self.chat = nil
        }
        reload()
    }

    /// The query for the choices as they are.
    var query: NetworkHistoryQuery {
        NetworkHistoryQuery(since: period.since(now()), harness: harness, project: project, chat: chat?.id)
    }

    func reload() {
        reading?.cancel()
        let query = query, store = store
        reading = Task { [weak self] in
            do {
                async let found = store.entries(query)
                async let kept = store.choices()
                let (entries, choices) = try await (found, kept)
                guard !Task.isCancelled, let self else { return }
                self.choices = choices
                self.sums = NetworkHistorySums(entries)
                self.empty = entries.isEmpty
                self.problem = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.problem = "The network history could not be read. " + error.localizedDescription
            }
        }
    }
    /// Waits for the reading under way. For the checks and the pictures.
    func settled() async { await reading?.value }

    /// Where there is no line. The history knows a chat by its row, which is a new one each time a conversation is opened.
    var nothing: String {
        chat == nil ? "Nothing went out in this time." : "Nothing went out in this time since this chat was opened.\nAnything from before is under Show All Chats."
    }

    /// "Codex · last 7 days · 14 chats · 9 hosts · ↑ 1.1 MB ↓ 53.6 MB online".
    var line: String {
        var parts: [String] = []
        if let chat {
            parts.append(chat.name + ", " + Harness.named(chat.harness).name)
        } else {
            parts.append(harness.map { Harness.named($0).name } ?? "All harnesses")
            if let project { parts.append(URL(fileURLWithPath: project).lastPathComponent) }
        }
        parts.append(period.words + (chat == nil ? "" : ", since it was opened"))
        if chat == nil { parts.append(sums.chats == 1 ? "1 chat" : "\(sums.chats) chats") }
        parts.append(sums.hosts == 1 ? "1 site" : "\(sums.hosts) sites")
        parts.append(NetBytes.both(sent: sums.sent, received: sums.received) + " online")
        return parts.joined(separator: " · ")
    }
}

// MARK: The window

@MainActor enum NetworkHistoryWindow {
    static let title = "Network History"
    static let menuTitle = "Network History…"
    static let size = CGSize(width: 760, height: 580)
    static let minimum = CGSize(width: 560, height: 420)
    static let autosave = "ShellstarNetworkHistory"

    static func make(model: NetworkHistoryModel) -> NSWindow {
        let window = LauncherWindow.make(root: NetworkHistoryView(model: model), size: size, minimum: minimum)
        window.title = title
        // The title is the content's own, large, as the window's heading.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.center()
        window.setFrameAutosaveName(autosave)
        return window
    }
}

struct NetworkHistoryView: View {
    let model: NetworkHistoryModel

    var body: some View {
        @Bindable var model = model
        let sums = model.sums
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(NetworkHistoryWindow.title).font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                pickers
            }
            .padding(.bottom, 8)
            HStack(spacing: 8) {
                Text(model.line).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if model.chat != nil {
                    Button("Show All Chats") { model.chat = nil }.controlSize(.small)
                        .help("Show every chat of this harness and project")
                }
            }
            .padding(.bottom, 16)
            if let problem = model.problem {
                placeholder(problem)
            } else if model.empty {
                placeholder(model.nothing)
            } else {
                causes(sums)
                Divider().padding(.vertical, 14)
                hosts(sums)
            }
        }
        .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .task { model.reload() }
    }

    /// The harness, the period and the project, as menus at the heading's end.
    private var pickers: some View {
        @Bindable var model = model
        return HStack(spacing: 8) {
            Picker("Harness", selection: $model.harness) {
                Text("All Harnesses").tag(String?.none)
                Divider()
                ForEach(Self.listed(model.choices.harnesses, model.harness), id: \.self) { Text(Harness.named($0).name).tag(Optional($0)) }
            }
            .help("Which harness's chats")
            Picker("Period", selection: $model.period) {
                ForEach(NetworkPeriod.allCases) { Text($0.title).tag($0) }
            }
            .help("How far back")
            Picker("Project", selection: $model.project) {
                Text("All Projects").tag(String?.none)
                Divider()
                ForEach(Self.listed(model.choices.projects, model.project), id: \.self) { Text(URL(fileURLWithPath: $0).lastPathComponent).tag(Optional($0)) }
            }
            .help("Which project's chats")
        }
        .pickerStyle(.menu).labelsHidden().fixedSize()
    }

    /// The choices, with the one chosen among them even when the history no longer has it.
    static func listed(_ all: [String], _ chosen: String?) -> [String] {
        guard let chosen, !all.contains(chosen) else { return all }
        return all + [chosen]
    }

    private func placeholder(_ line: String) -> some View {
        Text(line).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The bars by cause, as long as their share of the busiest, and the models on this Mac apart: that never left it.
    private func causes(_ sums: NetworkHistorySums) -> some View {
        let most = max(1, sums.bars.map(\.bytes).max() ?? 1)
        return Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            ForEach(sums.bars) { bar in
                GridRow {
                    NetCauseChip(cause: Self.chip(bar.kind), words: NetworkHistorySums.title(bar.kind), elsewhere: bar.kind == .model)
                        .accessibilityHidden(true)
                    GeometryReader { space in
                        Capsule().fill(NetCauseChip.colour(bar.kind).opacity(bar.bytes > 0 ? 0.85 : 0))
                            .frame(width: bar.bytes > 0 ? max(4, space.size.width * Double(bar.bytes) / Double(most)) : 0, height: 8)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(minWidth: 60, maxWidth: .infinity).frame(height: 20)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel(NetworkHistorySums.title(bar.kind))
                    .accessibilityValue(Self.barWords(bar))
                    Text(Self.barWords(bar)).foregroundStyle(bar.bytes > 0 ? .primary : .secondary).monospacedDigit()
                        .lineLimit(1).truncationMode(.tail)
                        .accessibilityHidden(true)
                }
            }
            GridRow {
                NetCauseChip(cause: .model)
                Text(sums.modelSent + sums.modelReceived > 0
                     ? "\(NetBytes.text(sums.modelSent + sums.modelReceived)), local only\(model.engine.isEmpty ? "" : " (\(model.engine))"), never left the Mac"
                     : "Nothing, or not counted")
                    .foregroundStyle(NetTone.green).monospacedDigit().lineLimit(1)
                    .gridCellColumns(2)
                    .help(NetBytes.both(sent: sums.modelSent, received: sums.modelReceived) + " to and from the chats' models on this Mac")
            }
        }
    }
    static func chip(_ kind: NetCause.Kind) -> NetCause {
        switch kind {
        case .model: .model
        case .harness: .harness(nil)
        case .tool: .tool("")
        case .command: .command("")
        case .mcp: .mcp("")
        case .unknown: .unknown
        }
    }
    static func barWords(_ bar: NetworkHistorySums.Bar) -> String {
        guard bar.bytes > 0 else { return "Nothing" }
        return NetBytes.text(bar.bytes) + (bar.words.isEmpty ? "" : " · " + bar.words.joined(separator: ", "))
    }

    /// The busiest hosts: why, in how many chats, and how much each way.
    private func hosts(_ sums: NetworkHistorySums) -> some View {
        ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                ForEach(sums.top) { host in
                    GridRow {
                        Text(host.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        NetCauseChip(cause: host.cause, words: host.why, elsewhere: host.cause == .model)
                        Text(host.runs == 1 ? "1 run" : "\(host.runs) runs").foregroundStyle(.secondary).monospacedDigit()
                            .help("The chats that reached it")
                        Group {
                            Text("↑ " + NetBytes.text(host.sent)).gridColumnAlignment(.trailing)
                            Text("↓ " + NetBytes.text(host.received)).gridColumnAlignment(.trailing)
                        }
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 13))
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel(host.name)
                    .accessibilityValue("\(host.why), \(host.runs == 1 ? "1 run" : "\(host.runs) runs"), "
                                        + NetBytes.spoken(sent: host.sent, received: host.received))
                }
            }
            .font(.system(size: 12.5, design: .monospaced))
            .padding(.trailing, 2)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
