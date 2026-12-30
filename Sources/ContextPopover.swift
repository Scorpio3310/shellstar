import AppKit
import SwiftUI

// MARK: The model

/// What the context popover says of a chat: how full its context is, what fills it, where the figures come from, and
/// what can be done about it. Worked out from the chat's `ContextReport` and what the window knows of the chat, so that
/// the checks can read every row and button without drawing anything.
struct ContextPanel: Equatable {
    /// One row: a part of the context, or under it what the part is made of.
    struct Row: Identifiable, Equatable {
        let id: String
        var title: String
        /// After the title: an MCP server's tools, or the tool calls.
        var detail = ""
        /// What the row's dot and its stretch of the bar are coloured for. Nil for a row under another.
        var kind: ContextReport.Kind?
        var tokens: Int
        /// Of the window, from 0 to 1. Nil while the window is not known.
        var share: Double?
        /// Counted, or an estimate. Nil for a row under another, which goes by its part's.
        var exact: Bool?
        /// What the part is made of, shown when the row is opened.
        var children: [Row] = []
    }
    /// One stretch of the bar, in the order the harness fills the context.
    struct Segment: Equatable {
        var kind: ContextReport.Kind
        var tokens: Int
    }
    /// A button under the rows. `help` says what it does, or why it cannot.
    struct Action: Equatable {
        var title: String
        var enabled: Bool
        var help: String
        /// The harness has something for it to do. A button that never could do anything is not shown.
        var offered = true
    }

    /// The harness and the model: "Claude Code · Qwen4-35B-A3B".
    var subtitle: String
    var total: Int
    var window: Int?
    /// 85% of the window or more, as the status bar says it.
    var crowded: Bool
    /// The total is exact while the parts are not, and a tag beside it says so.
    var totalTag: Bool
    /// What the conversation takes, in the order the harness fills the context.
    var rows: [Row]
    /// What is left of the window: the free space, and the room the harness keeps for compacting.
    var room: [Row]
    var segments: [Segment]
    /// What came before the person's first word. Nil while only the total is known, or a part of it is a guess.
    var start: Start?
    /// Where the window comes from, and when the figures were counted.
    var footer: [String]
    var compact: Action
    var mcp: Action
    var memory: Action
    /// Under the buttons, why Compact cannot be used now.
    var note: String?

    var fraction: Double? { window.flatMap { $0 > 0 ? Double(total) / Double($0) : nil } }
    /// "41%", while the window is known.
    var percent: String? { fraction.map(Self.percent) }
    /// "54,000 of 131,072 tokens", or "54,000 tokens" while the window is not known.
    var headline: String { Self.number(total) + (window.map { " of " + Self.number($0) } ?? "") + " tokens" }

    /// Every row, those under another included.
    var allRows: [Row] { (rows + room).flatMap { [$0] + $0.children } }
    func row(_ id: String) -> Row? { allRows.first { $0.id == id } }

    // MARK: Words and numbers

    static func number(_ value: Int) -> String { value.formatted(.number.locale(Locale(identifier: "en_US"))) }
    /// "14.3K", "980", "1.2M": the rows' sizes in the unit of the status bar and the rest of the app (`Chat.size`), where
    /// a K is 1,024 tokens, to a tenth. A thousand K and more are said in M, which the rows have room for: what is free of a
    /// window of 1M was cut to "1005.…".
    static func tokens(_ value: Int) -> String {
        if value >= 1_023_949 { return String(format: "%.1fM", Double(value) / 1_048_576) }
        if value >= 1_024 { return String(format: "%.1fK", Double(value) / 1_024) }
        return "\(value)"
    }
    /// "41%": a whole percent, and "<1%" for less than half of one.
    static func percent(_ share: Double) -> String {
        let value = share * 100
        return value > 0 && value < 0.5 ? "<1%" : "\(Int(value.rounded()))%"
    }
    /// "11.1%", "0.4%": a row's share of the window, to a tenth.
    static func share(_ share: Double) -> String { String(format: "%.1f%%", share * 100) }
    static func plural(_ count: Int, _ word: String) -> String { "\(count) \(word)\(count == 1 ? "" : "s")" }
    static let clock: Date.FormatStyle = .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
        .locale(Locale(identifier: "en_GB"))
}

extension ContextPanel {
    /// What the harness, the project's instructions and the app send before the person's first message: the rows over Messages together,
    /// and how long the model takes to read that where its speed was measured.
    struct Start: Equatable {
        var tokens: Int
        /// The harness counted all of it.
        var exact: Bool
        /// From two seconds on.
        var time: String?
        var help: String

        /// "Before your first word: ≈ 10.2K, about 13 s to read"
        var words: String { short + (time.map { ", about \($0) to read" } ?? "") }
        /// The same without the time, where there is no room for it.
        var short: String { "Before your first word: " + (exact ? "" : "≈ ") + ContextPanel.tokens(tokens) }

        /// `speed`: how many tokens the model reads in a second.
        init?(_ rows: [Row], harness: String, speed: Double?) {
            let before = rows.filter { $0.kind != .messages }, all = before.reduce(0) { $0 + $1.tokens }
            guard all > 0 else { return nil }
            let speed = speed ?? 0, seconds = speed > 0 ? Double(all) / speed : 0, said = (2 ..< 86_400).contains(seconds) ? Self.time(Int(seconds.rounded())) : nil
            tokens = all
            exact = before.allSatisfy { $0.exact == true }
            time = said
            help = "What \(harness), your instructions and Shellstar send before your first message. An engine with a cache reads it once, for as long as it keeps it."
                + (said.map { " \($0) at \(ContextPanel.number(Speed.whole(speed))) tokens a second, as measured on this Mac." } ?? "")
        }
        /// "19 s", "1 min 20 s", "2 min".
        static func time(_ seconds: Int) -> String {
            seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min" + (seconds % 60 == 0 ? "" : " \(seconds % 60) s")
        }
    }

    /// What the window knows of a chat beside its report.
    struct Facts {
        /// The harness, by the app's id for it, and the model the status bar names.
        var tool: String
        var model: String
        /// The engine the chat runs on, by its name, and the window its list gives the model.
        var engine: String
        var engineWindow: Int?
        /// The tokens the status bar shows, for a chat whose report has not been read yet.
        var tokens = 0
        var folder: String
        /// The program runs, in its terminal or in the Chat view.
        var running = true
        /// In the Chat view rather than its terminal.
        var chatMode = false
        /// In the Chat view, the harness compacts when asked (`ChatSessionController.compacts`).
        var compacts = false
        /// The program is at work or waits for the person.
        var busy = false
        /// In the Chat view, the harness has compacted, and nothing has counted since.
        var compacted = false
        /// How many tokens of a prompt the chat's model reads in a second, where that was measured on this Mac.
        var reads: Double?
        /// The project's memory file and the file of MCP servers, where they are there (see `ContextFiles`).
        var memoryFile: String?
        var mcpFile: String?
    }

    /// The panel for a chat. Without a report the status bar's tokens stand in, with nothing on what fills them.
    static func make(_ report: ContextReport?, _ chat: Facts) -> ContextPanel {
        let harness = Harness.named(chat.tool)
        let report = report ?? ContextReport.total(chat.tokens, window: chat.engineWindow, at: .distantPast)
        let window = report?.window ?? chat.engineWindow, total = report?.total ?? chat.tokens
        func share(_ tokens: Int) -> Double? { window.flatMap { $0 > 0 ? Double(tokens) / Double($0) : nil } }
        let parts = report?.categories ?? []
        var rows: [Row] = [], room: [Row] = [], segments: [Segment] = []
        func list(_ items: [ContextReport.Item], in part: ContextReport.Part, detail: (Int) -> String = { _ in "" }) -> [Row] {
            items.map { Row(id: "\(part.kind).\($0.name)", title: Self.name($0.name, in: chat.folder), detail: $0.count.map(detail) ?? "",
                            tokens: $0.tokens, share: share($0.tokens)) }
        }
        for part in parts {
            switch part.kind {
            case .messages, .toolResults:
                // The messages and their tool results are one row, as the harness sends them, with what they are under it.
                guard !rows.contains(where: { $0.id == "messages" }) else { continue }
                let messages = parts.first { $0.kind == .messages }, results = parts.first { $0.kind == .toolResults }
                let tokens = (messages?.tokens ?? 0) + (results?.tokens ?? 0)
                var children: [Row] = []
                if let results { children.append(Row(id: "messages.results", title: "Tool results", tokens: results.tokens, share: share(results.tokens))) }
                if let messages {
                    let items = list(messages.items, in: messages) { Self.plural($0, "call") }
                    children += items.isEmpty && !children.isEmpty
                        ? [Row(id: "messages.talk", title: "Prompts, replies and tool calls", tokens: messages.tokens, share: share(messages.tokens))]
                        : items
                }
                rows.append(Row(id: "messages", title: "Messages", kind: .messages, tokens: tokens, share: share(tokens),
                                exact: (messages?.exact ?? true) && (results?.exact ?? true), children: children))
                segments.append(Segment(kind: .messages, tokens: tokens))
            case .freeSpace, .autoCompactBuffer:
                room.append(Row(id: "\(part.kind)", title: part.kind.title, kind: part.kind, tokens: part.tokens, share: share(part.tokens), exact: part.exact))
            default:
                let title = part.kind == .other && !part.includes.isEmpty ? "System prompt and tools" : part.kind.title
                let children = part.kind == .mcpTools ? list(part.items, in: part) { Self.plural($0, "tool") } : list(part.items, in: part)
                rows.append(Row(id: "\(part.kind)", title: title, kind: part.kind, tokens: part.tokens, share: share(part.tokens),
                                exact: part.exact, children: children))
                segments.append(Segment(kind: part.kind, tokens: part.tokens))
            }
        }
        // While nobody has said what fills the window, the bar has the total alone, in the blue of the status bar's.
        if segments.isEmpty, total > 0 { segments.append(Segment(kind: .messages, tokens: total)) }
        // Free space first, the room kept for compacting at the window's end.
        room.sort { $0.kind == .freeSpace && $1.kind != .freeSpace }
        segments += room.map { Segment(kind: $0.kind ?? .freeSpace, tokens: $0.tokens) }

        // The footer: where the window comes from, when compacting starts, what is exact, and when it was counted.
        var footer: [String] = []
        if let window {
            let engine = chat.engineWindow
            if let claimed = report?.claimed {
                // The engine refuses past its own window, which is smaller than the one the harness counts against.
                footer.append("Window \(number(window)) tokens, the most \(chat.engine) takes; \(harness.name) counts against \(number(claimed)).")
            } else if let usable = report?.usable {
                // Codex fills only part of the model's window: the status bar's window, with Codex's part of it.
                footer.append("Window \(number(window)) tokens from \(chat.engine); \(harness.name) uses \(number(usable)).")
            } else if report?.harnessWindow == true {
                footer.append(engine == nil ? "Window \(number(window)) tokens from \(harness.name)."
                              : engine == window ? "Window \(number(window)) tokens from \(chat.engine); \(harness.name) agrees."
                              : "Window \(number(window)) tokens from \(harness.name); \(chat.engine) lists \(number(engine ?? 0)).")
            } else {
                footer.append("Window \(number(window)) tokens from \(chat.engine).")
            }
        } else {
            footer.append("The model's context window is not known.")
        }
        var second: [String] = [], why: String?
        // Where Claude Code and Mistral Vibe compact: "about" there where Claude Code's rule gives the point, rather than its own count.
        if let window, let point = report?.compactsAt, point < window {
            let about = parts.first { $0.kind == .autoCompactBuffer }?.exact == false ? "about " : ""
            second.append("Auto-compact at \(about)\(number(point)) (\(percent(Double(point) / Double(window))))")
        }
        switch report?.source {
        case .claudeTranscript?, .codexRollout?: why = "Only the total is exact; parts are estimated"
        case .chat?: why = "Only the total is exact; parts are estimated"
        case .grown?:
            // The parts of the last count stand while a turn works, and the messages take the rest of the total.
            why = "\(harness.name) counted all but the messages" + (report?.countedAt.map { " at \($0.formatted(clock))" } ?? "")
        case .total?:
            // The app has none of the chat's text: not yet, or its harness's records in the terminal have none.
            why = chat.compacted ? "Compacted, counted again with the next message"
                : chat.chatMode || ["claude", "codex"].contains(chat.tool) ? "What fills it is read after the next reply"
                : "\(harness.name)’s records of this chat say only the total"
        case .claudeCode?, nil: break
        }
        // What is exact shares the line with the time, unless the auto-compact point is there: then it has a line of its own.
        if let reason = why, second.isEmpty { second.append(reason); why = nil }
        let time = report.flatMap { $0.measuredAt > .distantPast && !($0.source == .total && chat.compacted) ? $0.measuredAt.formatted(clock) : nil }
        if report?.source == .claudeCode {
            second.append("counted by \(harness.name)" + (time.map { " at \($0)" } ?? ""))
        } else if let time {
            second.append("updated " + time)
        }
        if !second.isEmpty { footer.append(second.joined(separator: " · ")) }
        if let why { footer.append(why) }
        if let doubt = report?.doubt { footer.append(doubt.rawValue) }
        if total == 0, chat.compacted { footer.append("Compacted, counted again with the next message.") }

        // The buttons, and why Compact cannot be used now. In the Chat view the harness compacts at once, its program
        // started first if it rests; in the terminal its command waits there for Return.
        let command = harness.compact
        var note: String?
        if chat.chatMode {
            if !chat.compacts { note = "\(harness.name) cannot compact in the Chat view." }
            else if chat.busy { note = "Compact works when the chat is idle." }
        }
        else if !chat.running { note = "Compact works while the chat runs." }
        else if command.isEmpty { note = "\(harness.name) has no command to compact with." }
        else if chat.busy { note = "Compact works when the chat is idle." }
        let compact = Action(title: "Compact", enabled: note == nil, help: note ?? (chat.chatMode
            ? "Has \(harness.name) summarize the conversation so far, and the summary takes its place in the context."
            : "Types \(command) into the chat, which has \(harness.name) summarize the conversation so far. Press Return to send it."),
                             offered: chat.chatMode ? chat.compacts : !command.isEmpty)
        let mcp = Action(title: "MCP Settings…", enabled: chat.mcpFile != nil, help: chat.mcpFile.map {
            "Opens \(Self.name($0, in: chat.folder)), where \(harness.name) keeps the MCP servers it starts"
        } ?? "\(harness.name) has no file of MCP servers for this project", offered: ContextFiles.keepsServers(chat.tool))
        // The project's instructions: the same sheet as the project page's, with what each harness reads of them.
        let memory = Action(title: "Instructions…", enabled: chat.folder.hasPrefix("/"), help: chat.memoryFile.map {
            "Shows \(Self.name($0, in: chat.folder)) and what each harness reads in this project. New chats get the changes."
        } ?? "Write what every agent should know about this project, once. New chats get it.")
        return ContextPanel(subtitle: [harness.name, chat.model].filter { !$0.isEmpty }.joined(separator: " · "), total: total, window: window,
                            crowded: StatusItem.crowded(tokens: total, limit: window),
                            totalTag: report.map { !$0.exact && $0.source != .total } ?? false,
                            rows: rows, room: room, segments: segments, start: report?.doubt == nil ? Start(rows, harness: harness.name, speed: chat.reads) : nil, footer: footer, compact: compact, mcp: mcp, memory: memory, note: note)
    }

    /// A file as short as it can be said: inside the chat's folder from there, else from the home folder.
    static func name(_ path: String, in folder: String) -> String {
        guard path.hasPrefix("/") else { return path }
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : shortened(path)
    }
}

/// The files the popover speaks of: a project's instructions and the file a harness keeps its MCP servers in.
enum ContextFiles {
    /// CLAUDE.md for Claude Code, AGENTS.md for the others.
    static func memoryName(_ tool: String) -> String { tool == "claude" ? "CLAUDE.md" : "AGENTS.md" }
    /// The project's own instructions, where they are there: Claude Code's CLAUDE.md or `.claude/CLAUDE.md`, else the
    /// AGENTS.md that it and every other harness read in the app's chats (see `ProjectInstructions`).
    static func memory(_ tool: String, folder: String) -> String? {
        let base = URL(fileURLWithPath: folder, isDirectory: true)
        let names = tool == "claude" ? ["CLAUDE.md", ".claude/CLAUDE.md", "AGENTS.md"] : ["AGENTS.md"]
        return names.map { base.appendingPathComponent($0).path }.first(where: regular)
    }
    /// The harnesses whose file of MCP servers the app knows.
    static func keepsServers(_ tool: String) -> Bool { ["claude", "codex"].contains(tool) }
    /// Where the harness keeps the MCP servers it starts in this project: for Claude Code the project's `.mcp.json`, else
    /// its own `.claude.json` (in `CLAUDE_CONFIG_DIR` when that is set), where `claude mcp add` writes; for Codex its
    /// `config.toml`. Nil when there is none.
    static func mcp(_ tool: String, folder: String, claude: URL = claudeFile, codex: URL = CodexStore.root) -> String? {
        let found: [String] = switch tool {
        case "claude": [URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(".mcp.json").path, claude.path]
        case "codex": [codex.appendingPathComponent("config.toml").path]
        default: []
        }
        return found.first(where: regular)
    }
    /// Claude Code's own settings, with the MCP servers of the person and of each project.
    static var claudeFile: URL {
        let custom = env["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath }
        return (custom.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? homeURL).appendingPathComponent(".claude.json")
    }
    private static func regular(_ path: String) -> Bool {
        (try? fm.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeRegular
    }
}

extension OpenChat {
    /// Compact, from the context popover or the strip over the Chat view's composer, while the chat is not at work. In
    /// the Chat view the harness compacts at once, and what goes wrong is said under the chat. In the terminal its
    /// own command is typed there, for the person to send with Return.
    func compactContext() -> Bool {
        if let conversation {
            guard conversation.compacts, !conversation.busy, !ContextPanel.busy(activity) else { return false }
            Task { @MainActor in await conversation.asked { try await conversation.compact() } }
            return true
        }
        guard running, !harness.compact.isEmpty, !ContextPanel.busy(activity) else { return false }
        view.send(txt: harness.compact)
        return true
    }
}

extension ContextPanel {
    /// At work, or waiting for the person: what is typed now would go to the model's turn or to the question.
    static func busy(_ activity: ChatActivity?) -> Bool {
        switch activity {
        case .working?, .waiting?: true
        default: false
        }
    }
}

// MARK: The colours

extension ContextReport.Kind {
    /// The part's colour in the popover's bar and dots.
    var tint: Color {
        switch self {
        case .systemPrompt, .other: Color(nsColor: .systemGray)
        case .systemTools: .indigo
        case .mcpTools: .teal
        case .memoryFiles: .orange
        case .skills: .pink
        case .messages, .toolResults: .blue
        case .freeSpace, .autoCompactBuffer: Color.primary.opacity(0.1)
        }
    }
}

// MARK: The status bar's item

/// The small bar after the context's figure in the status bar: blue on grey, orange once the context is almost full.
struct ContextMeter: View {
    let fraction: Double
    var warning = false

    static let width: CGFloat = 34

    var body: some View {
        Capsule().fill(Color.primary.opacity(0.12))
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(warning ? Color.orange : Color.accentColor)
                        .frame(width: fraction > 0 ? max(3, proxy.size.width * min(1, fraction)) : 0)
                }
            }
            .frame(width: Self.width, height: 4)
            .accessibilityHidden(true)
    }
}

/// What the popover's buttons do. The window hands them in.
struct ContextActions {
    var compact: () -> Void = {}
    var mcp: () -> Void = {}
    var memory: () -> Void = {}
}

/// Off screen a popover is not drawn: the pictures of the window ask the status bar to draw its context item as open
/// (`card` false), or to draw the popover's content where the popover would be.
struct ContextStandIn: Equatable {
    var card = true
    /// The rows that are opened.
    var open: Set<String> = []
}

extension EnvironmentValues {
    @Entry var contextStandIn: ContextStandIn? = nil
}

/// Where the context item is in the status bar, for the popover's arrow.
struct ContextAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The context item: its symbol, its figure and the small bar, on a rounded well while its popover is open.
struct ContextStatusLabel: View {
    let item: StatusItem
    var open = false
    /// It opens the popover. Only then does it light up under the pointer: what lights up can be pressed.
    var presses = true
    /// Without its word, "Context", in a bar with little room.
    var tight = false
    /// Its short form, "8K" for "8K of 128K", in a bar too narrow for the whole. It is never cut.
    var short = false
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            // The small bar after the figure says what it is; a context that is almost full has the mark of a warning.
            if item.marked { Image(systemName: item.symbol).imageScale(.small).accessibilityHidden(true) }
            Text(item.said(tight: tight, short: short)).fixedSize()
            if let fraction = item.fraction {
                ContextMeter(fraction: fraction, warning: item.pressure != .normal).padding(.leading, 3)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(open ? 0.1 : hovered && presses ? 0.05 : 0))
        }
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

// MARK: The popover

/// What the context item opens: how full the context is, a bar of what fills it, a row for each part with its tokens,
/// its share of the window and whether it was counted or estimated, where the figures come from, and Compact, MCP
/// Settings… and Open CLAUDE.md (Open AGENTS.md for Codex).
struct ContextPopover: View {
    let panel: ContextPanel
    var actions = ContextActions()
    var close: () -> Void = {}
    /// Over the Chat view's composer it is no wider than that, which beside the browser is less than its own width.
    var yields = false
    @State private var open: Set<String>

    static let width: CGFloat = 392

    init(panel: ContextPanel, actions: ContextActions = ContextActions(), open: Set<String> = [], yields: Bool = false,
         close: @escaping () -> Void = {}) {
        self.panel = panel
        self.yields = yields
        self.actions = actions
        self.close = close
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            ContextBar(panel: panel).padding(.top, 8).padding(.bottom, 10)
            VStack(spacing: 1) {
                ForEach(panel.rows) { row in rows(row) }
                if !panel.room.isEmpty {
                    Divider().padding(.vertical, 5)
                    ForEach(panel.room) { row in rows(row) }
                }
            }
            if !panel.footer.isEmpty || panel.start != nil {
                VStack(alignment: .leading, spacing: 1) {
                    if let start = panel.start {
                        // Beside the browser there may be no room for the time.
                        ViewThatFits(in: .horizontal) { Text(start.words).fixedSize(); Text(start.short) }
                            .help(start.help).accessibilityLabel(start.words).accessibilityHint(start.help)
                    }
                    ForEach(panel.footer, id: \.self) { Text($0) }
                }
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            }
            Divider().padding(.horizontal, -14).padding(.top, 12)
            buttons.padding(.top, 10)
            if let note = panel.note {
                Label(note, systemImage: "info.circle")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .labelStyle(ContextNoteLabel())
                    .padding(.top, 6)
            }
        }
        .padding(14)
        .frame(minWidth: yields ? 0 : Self.width, idealWidth: Self.width, maxWidth: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Context")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Context").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(panel.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let percent = panel.percent {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if panel.crowded {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).accessibilityHidden(true)
                        }
                        Text(percent).font(.system(size: 24, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(panel.crowded ? AnyShapeStyle(ChatInk.warning) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                }
                Text(panel.headline).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if panel.totalTag {
                    HStack(spacing: 4) {
                        Text("total").font(.system(size: 10)).foregroundStyle(.tertiary)
                        ContextTag(exact: true)
                    }
                    .help("The total is the harness's own count of its newest request")
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel((panel.percent.map { $0 + " full, " } ?? "") + panel.headline + (panel.crowded ? ", almost full" : ""))
        }
    }

    @ViewBuilder private func rows(_ row: ContextPanel.Row) -> some View {
        let opened = open.contains(row.id)
        ContextRowView(row: row, opened: opened) {
            withAnimation(.snappy(duration: 0.2)) {
                if opened { open.remove(row.id) } else { open.insert(row.id) }
            }
        }
        if opened {
            ForEach(row.children) { child in ContextRowView(row: child, opened: false, under: true) }
        }
    }

    private var buttons: some View {
        // One under the other where they don't fit beside each other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { choices }
            VStack(alignment: .leading, spacing: 8) { choices }
        }
        .controlSize(.regular)
    }
    private var choices: some View {
        Group {
            if panel.compact.offered {
                Button(panel.compact.title) { actions.compact(); close() }
                    .disabled(!panel.compact.enabled).help(panel.compact.help)
            }
            if panel.mcp.offered {
                Button(panel.mcp.title) { actions.mcp(); close() }
                    .disabled(!panel.mcp.enabled).help(panel.mcp.help)
            }
            Button(panel.memory.title) { actions.memory(); close() }
                .disabled(!panel.memory.enabled).help(panel.memory.help)
        }
        .fixedSize()
    }
}

/// One row: a disclosure mark where it has rows under it, its dot, its name, its tokens, its share of the window, and
/// Exact or ≈ Estimate.
private struct ContextRowView: View {
    let row: ContextPanel.Row
    let opened: Bool
    var under = false
    var toggle: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if !row.children.isEmpty {
                    Button(action: toggle) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(opened ? 90 : 0))
                            .frame(width: 12, height: 16).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(opened ? "Hide what \(row.title) holds" : "Show what \(row.title) holds")
                } else {
                    Color.clear.frame(width: 12, height: 16)
                }
            }
            if let kind = row.kind {
                ContextDot(kind: kind)
            } else {
                Color.clear.frame(width: 8, height: 8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(row.title).lineLimit(1).truncationMode(.middle)
                    .font(.system(size: under ? 11.5 : 12))
                    .foregroundStyle(under ? AnyShapeStyle(HierarchicalShapeStyle.secondary) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                if !row.detail.isEmpty {
                    Text(row.detail).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1).fixedSize()
                }
            }
            .padding(.leading, under ? 4 : 0)
            Spacer(minLength: 6)
            Text(ContextPanel.tokens(row.tokens)).monospacedDigit()
                .foregroundStyle(under ? AnyShapeStyle(HierarchicalShapeStyle.secondary) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                .frame(width: 46, alignment: .trailing)
            Text(row.share.map(ContextPanel.share) ?? "").monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
            Group {
                if let exact = row.exact { ContextTag(exact: exact) } else { Color.clear }
            }
            .frame(width: 62, alignment: .trailing)
        }
        .font(.system(size: 12))
        .frame(height: 19)
        .contentShape(Rectangle())
        .onTapGesture { if !row.children.isEmpty { toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.title + (row.detail.isEmpty ? "" : ", " + row.detail) + ": " + ContextPanel.number(row.tokens) + " tokens"
            + (row.share.map { ", " + ContextPanel.share($0) + " of the window" } ?? "")
            + (row.exact.map { $0 ? ", exact" : ", estimated" } ?? ""))
    }
}

/// A part's colour: a dot, hatched for the room kept for compacting, an outline for the free space.
private struct ContextDot: View {
    let kind: ContextReport.Kind

    var body: some View {
        Group {
            switch kind {
            case .freeSpace:
                RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color.primary.opacity(0.3), lineWidth: 1)
            case .autoCompactBuffer:
                RoundedRectangle(cornerRadius: 2.5).fill(ContextHatch()).overlay(RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color.primary.opacity(0.3), lineWidth: 1))
            default:
                RoundedRectangle(cornerRadius: 2.5).fill(kind.tint)
            }
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

/// Exact, on a grey well, or ≈ Estimate, in an outline.
struct ContextTag: View {
    let exact: Bool

    var body: some View {
        Text(exact ? "Exact" : "≈ Estimate")
            .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 5).frame(height: 15)
            .background {
                if exact {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.07))
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.75)
                }
            }
            .fixedSize()
            .help(exact ? "Counted by the harness, or worked out from its counts alone" : "Estimated from the conversation's text")
    }
}

/// The parts side by side over the window, the free space as the track and the room kept for compacting hatched at the
/// end. Without a window, the parts over the total. Where only the total is known, one stretch for it.
struct ContextBar: View {
    let panel: ContextPanel

    var body: some View {
        let whole = Double(max(1, panel.window ?? panel.total)), gap: CGFloat = 1.5
        // A part of no tokens, as the free space of a full window, takes no room.
        let segments = panel.segments.filter { $0.tokens > 0 }
        GeometryReader { proxy in
            let width = proxy.size.width
            // The gaps between the parts are taken from their room, so that the bar ends where the window does.
            let unit = max(0, width - gap * CGFloat(max(0, segments.count - 1))) / whole
            HStack(spacing: gap) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    let span = max(2, unit * Double(segment.tokens))
                    switch segment.kind {
                    case .freeSpace: Color.clear.frame(width: span)
                    case .autoCompactBuffer: Rectangle().fill(ContextHatch()).frame(width: span)
                    default: Rectangle().fill(segment.kind.tint).frame(width: span)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(height: 8)
        .background(Color.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Grey diagonal stripes: the room the harness keeps for compacting.
struct ContextHatch: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        let dark = environment.colorScheme == .dark
        return ImagePaint(image: Image(nsImage: Self.tile(dark)), scale: 0.5)
    }
    private static func tile(_ dark: Bool) -> NSImage {
        NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            (dark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.05)).setFill()
            rect.fill()
            let stripe = NSBezierPath()
            stripe.lineWidth = 1.6
            for offset in stride(from: -8.0, through: 8.0, by: 4.0) {
                stripe.move(to: NSPoint(x: offset, y: 0))
                stripe.line(to: NSPoint(x: offset + 8, y: 8))
            }
            (dark ? NSColor(white: 1, alpha: 0.32) : NSColor(white: 0, alpha: 0.28)).setStroke()
            stripe.stroke()
            return true
        }
    }
}

private struct ContextNoteLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}

/// The popover's content drawn where the popover would be, with its edge and arrow, for the pictures of the window.
struct ContextPopoverCard: View {
    let panel: ContextPanel
    var open: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            ContextPopover(panel: panel, open: open)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.22), radius: 14, y: 4)
                }
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            ContextArrow().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 18, height: 8)
                .overlay(ContextArrow().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                .offset(y: -0.5)
        }
        .fixedSize()
    }
}

private struct ContextArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
