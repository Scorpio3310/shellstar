import SwiftUI
import AppKit

/// How wide the reading column is at most, how far it keeps from the window's edges, and its colours, each for a light
/// and a dark window.
enum ChatColumn {
    static let width: CGFloat = 680
    static let margin: CGFloat = 24

    /// `contrast`: the colours with Increase Contrast on, where they differ.
    static func tone(_ light: NSColor, _ dark: NSColor, contrast: (light: NSColor, dark: NSColor)? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) {
            switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastDarkAqua: contrast?.dark ?? dark
            case .accessibilityHighContrastAqua: contrast?.light ?? light
            default: light
            }
        })
    }
    private static func grey(_ white: CGFloat, _ alpha: CGFloat = 1) -> NSColor { NSColor(white: white, alpha: alpha) }
    private static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    /// The page behind the column: white in light, the text background in dark, as a document is.
    static let page = Color(nsColor: .textBackgroundColor)
    /// A card on the page, a little lighter than the page in dark.
    static let card = tone(.white, rgb(0x232223))
    /// The thin line around cards.
    static let line = tone(grey(0, 0.11), grey(1, 0.11), contrast: (grey(0, 0.5), grey(1, 0.55)))
    /// Around a bubble, which only Increase Contrast draws.
    static let edge = tone(.clear, .clear, contrast: (grey(0, 0.5), grey(1, 0.55)))
    /// The ground of inline code and of a command.
    static let well = tone(grey(0, 0.055), grey(1, 0.09))
    /// The ground of output and of a diff, set into a card.
    static let inset = tone(rgb(0xF4F4F5), rgb(0x1A1919))
    static let bubble = tone(rgb(0xECECEF), rgb(0x2D2B2B))
    static let added = tone(rgb(0x196F2A), rgb(0x52CF6B))
    static let removed = tone(rgb(0xB51C21), rgb(0xFC746D))
    static let addedGround = tone(rgb(0x30C047, 0.13), rgb(0x30C047, 0.17))
    static let removedGround = tone(rgb(0xFC2125, 0.11), rgb(0xFC2B2D, 0.18))
    /// A card that asks the person: the sidebar's bell's orange.
    static let asking = tone(rgb(0xFD8208), rgb(0xFD8D0E))
    static let askingGround = tone(rgb(0xFD8208, 0.06), rgb(0xFD8D0E, 0.09))
}

/// A chat in Chat mode, in the terminal's place: its conversation in a column in the middle, the person's messages as
/// bubbles on the right and the model's words as text, and the composer under it. See `ChatBlock` for what is shown.
struct ChatConversationView: View {
    let state: PickerState
    let chat: OpenChat
    @Bindable var conversation: ChatSessionController
    /// Opens at the end of the conversation.
    @State private var position = ScrollPosition(edge: .bottom)
    /// The column keeps to its end, until the person scrolls away from it. See `ChatScrollEnd.follow`.
    @State private var pinned = true
    /// The person is scrolling the column now.
    @State private var scrolling = false

    var body: some View {
        let blocks = ChatBlock.of(conversation.turns)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if blocks.isEmpty { opening }
                ForEach(blocks) { block in
                    ChatBlockView(state: state, chat: chat, conversation: conversation, block: block)
                }
                // Under the words that come: what the turn does, how fast and how long it has taken.
                if conversation.running, conversation.turnBegan != nil {
                    ChatProgressLine(state: state, chat: chat, conversation: conversation).id("progress")
                }
            }
            .frame(maxWidth: ChatColumn.width, alignment: .leading)
            .padding(.horizontal, ChatColumn.margin).padding(.top, 20).padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        // A short conversation starts at the top; a long one opens at its end, and stays there as it grows, as a card
        // comes and goes, as the window narrows and as the composer under it grows, unless the person has scrolled up to
        // read. Scrolled back to the end, it keeps to it again. A new turn brings it back to the end.
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollPosition($position)
        .onScrollPhaseChange { before, phase, context in
            let person: [ScrollPhase] = [.tracking, .interacting, .decelerating]
            scrolling = person.contains(phase)
            // The person's scroll has ended: near the end, the column keeps to it again, and goes the rest of the way.
            guard phase == .idle, person.contains(before) else { return }
            let end = ChatScrollEnd(context.geometry)
            pinned = end.reached
            if pinned, !end.exact { position.scrollTo(edge: .bottom) }
        }
        .onScrollGeometryChange(for: ChatScrollEnd.self, of: ChatScrollEnd.init) { old, new in
            let next = ChatScrollEnd.follow(old, new, pinned: pinned, scrolling: scrolling)
            pinned = next.pinned
            if next.scroll { position.scrollTo(edge: .bottom) }
        }
        .onChange(of: conversation.turns.count) { toEnd() }
        // At a turn's end the last words settle, the line under them goes and the composer's button changes: the
        // column goes to its end again once that has been laid out.
        .onChange(of: conversation.status) { if pinned { toEnd(settled: true) } }
        .onAppear { toEnd(settled: true) }
        .scrollContentBackground(.hidden)
        // The conversation stops cleanly at the toolbar, as a document's does, instead of showing through its title.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let notice = conversation.notice {
                    // On a ground of its own: the column's last lines pass under it.
                    Label(notice, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ChatColumn.line))
                }
                ChatComposer(state: state, chat: chat, conversation: conversation)
            }
            .frame(maxWidth: ChatColumn.width + 16)
            .padding(.horizontal, ChatColumn.margin - 8).padding(.top, 4).padding(.bottom, 14)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                // The column's text goes under the composer, and fades out before it.
                LinearGradient(colors: [ChatColumn.page.opacity(0), ChatColumn.page], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25))
            }
        }
        .background(ChatColumn.page)
        .dropDestination(for: URL.self) { urls, _ in
            _ = chat.drop(urls)
        }
    }

    /// Back to the end, and keeping to it. `settled`: again once what changed has been laid out, as the lazy column
    /// learns its real length only then.
    private func toEnd(settled: Bool = false) {
        pinned = true
        position.scrollTo(edge: .bottom)
        guard settled else { return }
        Task { @MainActor in
            for wait in [50, 250] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard pinned, !scrolling else { return }
                position.scrollTo(edge: .bottom)
            }
        }
    }

    /// Before the first turn: what the column is for, and that the turns from the harness's records are on their way.
    private var opening: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.largeTitle).foregroundStyle(.tertiary)
            Text(conversation.loaded ? "Ask \(chat.harness.name) anything about \(chat.name)." : "Reading the conversation…")
                .font(.title3).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 120)
        .accessibilityElement(children: .combine)
    }
}

/// Where the column is scrolled to, as far as keeping it at its end needs: how long it is with the room under it, how
/// much of it shows, and how far its end is from the bottom of what shows.
struct ChatScrollEnd: Equatable {
    var length: CGFloat
    var room: CGFloat
    var offset: CGFloat

    init(_ geometry: ScrollGeometry) {
        length = geometry.contentSize.height + geometry.contentInsets.bottom
        room = geometry.containerSize.height
        offset = geometry.contentOffset.y
    }
    init(length: CGFloat, room: CGFloat, offset: CGFloat) {
        self.length = length
        self.room = room
        self.offset = offset
    }
    /// What of the column is under the bottom of what shows: less than nothing when it is scrolled past its end.
    var gap: CGFloat { length - (offset + room) }
    /// Its end shows, or nearly: close enough to keep to it.
    var reached: Bool { gap <= 24 }
    /// Its end is at the bottom of what shows, to the point.
    var exact: Bool { abs(gap) <= 1 || length <= room }

    /// Whether the column keeps to its end after it changed from `old` to `new`, and whether it goes the rest of the way
    /// to its end now. Only the person's own scroll lets go of the end: away from it, or back near it, which keeps to it
    /// again. Whatever else moves the end, such as words that come in, a card that comes or is answered, turns read from
    /// the records, a narrower or a wider window, or the lazy column learning its real length, a column that keeps to
    /// its end follows to the point: neither a line short of it nor past it, where nothing shows.
    static func follow(_ old: ChatScrollEnd, _ new: ChatScrollEnd, pinned: Bool, scrolling: Bool) -> (pinned: Bool, scroll: Bool) {
        if scrolling { return (new.reached, false) }
        let kept: Bool
        if new.length != old.length || new.room != old.room {
            kept = pinned
        } else if new.offset >= old.offset {
            // Toward the end, with nothing changed in size: the column on its way to its end, or the person's mouse
            // wheel, which the system does not call a scroll.
            kept = pinned || new.reached
        } else {
            // Away from it: the person's wheel, unless it only came back from past the end.
            kept = new.exact
        }
        return (kept, kept && !new.exact)
    }
}

/// One block of the column.
struct ChatBlockView: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let block: ChatBlock

    var body: some View {
        switch block {
        case .user(_, let message):
            ChatUserBubble(message: message, folder: conversation.folder)
        case .text(_, let text):
            ChatMarkdownView(text: text.text, streaming: text.streaming)
        case .thinking(let item, let thinking):
            ChatThinkingView(conversation: conversation, id: item.id, thinking: thinking)
        case .tools(let items):
            ChatToolGroup(conversation: conversation, items: items)
        case .approval(let item, let approval):
            ChatApprovalCard(state: state, conversation: conversation, id: item.id, approval: approval)
        case .question(let item, let question):
            ChatQuestionCard(state: state, chat: chat, conversation: conversation, id: item.id, question: question)
        case .plan(_, let todos):
            ChatPlanView(todos: todos)
        case .notice(_, let note):
            ChatNoteView(note: note)
        case .compaction(_, let compaction):
            ChatCompactionView(compaction: compaction)
        case .changes(let turn, let files):
            ChatChangesCard(conversation: conversation, id: "changes:" + turn, files: files)
        }
    }
}

/// The person's message, on the right.
struct ChatUserBubble: View {
    let message: ChatUserMessage
    let folder: String

    var body: some View {
        HStack {
            Spacer(minLength: 80)
            VStack(alignment: .trailing, spacing: 6) {
                if !message.attachments.isEmpty { ChatSentAttachments(attachments: message.attachments) }
                if !message.text.isEmpty {
                    Text(message.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13).padding(.vertical, 8)
                        .background(ChatColumn.bubble, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(ChatColumn.edge))
                }
            }
        }
        .padding(.top, 6)
        // The words, which a selectable text says as they are, and each attachment apart, to be opened.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your message")
    }
}

/// What the model thought: one line, "Thought for 9 s", that opens to the thinking itself. A summary of reasoning, as
/// Codex gives one, starts open.
struct ChatThinkingView: View {
    let conversation: ChatSessionController
    let id: String
    let thinking: ChatThinking

    var body: some View {
        let summary = thinking.summary.flatMap { $0.isEmpty ? nil : $0 }
        let open = conversation.folds.shows(id, standard: ChatFolds.opensThinking(thinking))
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(ChatMotion.snappy) { conversation.folds.flip(id) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: summary == nil ? "brain" : "text.bubble").imageScale(.small)
                    Text(summary == nil ? ChatProgress.thought(thinking, seconds: conversation.thought[id]) : "Reasoning summary")
                    Image(systemName: "chevron.right").imageScale(.small).font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .foregroundStyle(.secondary).font(.callout)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Hide thinking" : "Show thinking")
            if open {
                ChatMarkdownView(text: summary ?? thinking.text, streaming: false, secondary: true)
                    .font(.callout)
                    .padding(.leading, 11)
                    .overlay(alignment: .leading) { Capsule().fill(ChatColumn.line).frame(width: 2) }
            }
        }
    }
}

/// The model's plan, as a short list with what is done ticked.
struct ChatPlanView: View {
    let todos: [ChatTodo]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Plan", systemImage: "checklist").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(todos.enumerated()), id: \.offset) { _, todo in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: todo.status == .done ? "checkmark.circle.fill" : todo.status == .active ? "circle.dotted.circle" : "circle")
                        .foregroundStyle(todo.status == .done ? AnyShapeStyle(.green) : todo.status == .active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .imageScale(.small)
                    Text(todo.text)
                        .strikethrough(todo.status == .done, color: .secondary)
                        .foregroundStyle(todo.status == .done ? .secondary : .primary)
                }
                .font(.callout)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ChatColumn.line))
    }
}

/// Something the program or the app said about the chat.
struct ChatNoteView: View {
    let note: ChatNote

    var body: some View {
        if note.level == .info, note.text.contains("\n") { ChatReportView(text: note.text) } else { line }
    }

    private var line: some View {
        Label {
            Text(words).textSelection(.enabled)
        } icon: {
            Image(systemName: note.level == .error ? "xmark.octagon.fill" : note.level == .warning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(note.level == .error ? AnyShapeStyle(.red) : note.level == .warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private var words: String {
        guard let retry = note.retry else { return note.text }
        let attempt = retry.attempts.map { "attempt \(retry.attempt) of \($0)" } ?? "attempt \(retry.attempt)"
        return note.text + " (" + attempt + ")"
    }
}

/// What the harness says of itself rather than as the model, such as Claude Code's answer to /context or /cost: a quiet
/// block in the flow. Markdown is shown as Markdown, its tables as tables; other words keep their columns.
struct ChatReportView: View {
    let text: String

    var body: some View {
        Group {
            if Self.markdown(text) {
                ChatMarkdownView(text: text, compact: true)
            } else {
                Text(text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ChatColumn.line))
    }

    /// Words with a heading or a table in them are Markdown.
    static func markdown(_ text: String) -> Bool {
        text.components(separatedBy: "\n").contains { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix("#") || line.hasPrefix("|")
        }
    }
}

/// The conversation was made shorter to fit the model's context window.
struct ChatCompactionView: View {
    let compaction: ChatCompaction

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(ChatColumn.line).frame(height: 1)
            Text(compaction.done ? "Conversation compacted" : "Compacting the conversation…")
                .font(.caption).foregroundStyle(.secondary).fixedSize()
            Rectangle().fill(ChatColumn.line).frame(height: 1)
        }
        .padding(.vertical, 4)
    }
}

// MARK: The model's words

/// Markdown as the model writes it: paragraphs, headings, lists, quotes and code blocks, with bold, italics, links and
/// inline code in a paragraph. What is not Markdown shows as it was written.
enum ChatMarkdown {
    enum Block: Equatable {
        case paragraph(String)
        case heading(Int, String)
        case bullet(String, depth: Int)
        case numbered(String, String)
        case quote(String)
        case code(String)
        case rule
        /// A table: its header's cells, and each row's.
        case table([String], [[String]])
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]?, fence = "", table: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        // Lines that start with a bar are a table when the second is the line under its header; else they are words.
        func cells(_ line: String) -> [String] {
            var inner = Substring(line)
            if inner.hasPrefix("|") { inner = inner.dropFirst() }
            if inner.hasSuffix("|") { inner = inner.dropLast() }
            return inner.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        func closeTable() {
            defer { table = [] }
            guard !table.isEmpty else { return }
            if table.count >= 2, table[1].allSatisfy({ "|-: ".contains($0) }), table[1].contains("-") {
                blocks.append(.table(cells(table[0]), table.dropFirst(2).map(cells)))
            } else {
                paragraph.append(contentsOf: table); flush()
            }
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if code == nil, line.hasPrefix("|") {
                flush(); table.append(line); continue
            }
            closeTable()
            if var open = code {
                if line.hasPrefix(fence) && line.drop(while: { $0 == fence.first }).isEmpty {
                    blocks.append(.code(open.joined(separator: "\n"))); code = nil
                } else {
                    open.append(raw); code = open
                }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush(); code = []; fence = String(line.prefix(3)); continue
            }
            if line.isEmpty { flush(); continue }
            if line == "---" || line == "***" || line == "___" { flush(); blocks.append(.rule); continue }
            if let hashes = line.firstIndex(where: { $0 != "#" }), line.hasPrefix("#"), line[hashes] == " " {
                let level = line.distance(from: line.startIndex, to: hashes)
                if level <= 6 { flush(); blocks.append(.heading(level, String(line[hashes...]).trimmingCharacters(in: .whitespaces))); continue }
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                let depth = (raw.prefix(while: { $0 == " " }).count) / 2
                flush(); blocks.append(.bullet(String(line.dropFirst(2)), depth: min(depth, 3))); continue
            }
            if let dot = line.firstIndex(where: { !$0.isNumber }), dot > line.startIndex, line[dot...].hasPrefix(". ") || line[dot...].hasPrefix(") ") {
                flush(); blocks.append(.numbered(String(line[..<dot]), String(line[line.index(dot, offsetBy: 2)...]))); continue
            }
            if line.hasPrefix(">") {
                flush(); blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))); continue
            }
            paragraph.append(line)
        }
        closeTable()
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// A paragraph's text with its inline Markdown, inline code on a ground of its own.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard var styled = try? AttributedString(markdown: text, options: options) else { return AttributedString(text) }
        for run in styled.runs where run.inlinePresentationIntent?.contains(.code) == true {
            styled[run.range].font = .system(size: NSFont.systemFontSize * 0.92, design: .monospaced)
            styled[run.range].backgroundColor = ChatColumn.well
        }
        return styled
    }
}

struct ChatMarkdownView: View {
    let text: String
    var streaming = false
    var secondary = false
    /// Headings a step smaller, as in a report inside the column.
    var compact = false

    var body: some View {
        let blocks = ChatMarkdown.blocks(text)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(block, last: streaming && index == blocks.count - 1)
            }
        }
        .foregroundStyle(secondary ? .secondary : .primary)
        .textSelection(.enabled)
        .lineSpacing(2.5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(_ block: ChatMarkdown.Block, last: Bool) -> some View {
        switch block {
        case .paragraph(let words):
            if last {
                // A thin caret after the last word, kept on its line.
                Text("\(ChatMarkdown.inline(words))\(Text("\u{2060}▏").foregroundStyle(.tint))")
            } else {
                Text(ChatMarkdown.inline(words))
            }
        case .heading(let level, let words):
            Text(ChatMarkdown.inline(words))
                .font(compact ? (level <= 2 ? .headline : .subheadline.bold()) : level == 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 4)
        case .bullet(let words, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(depth == 0 ? "•" : "◦").foregroundStyle(.secondary)
                Text(ChatMarkdown.inline(words))
            }
            .padding(.leading, CGFloat(depth) * 16 + 2)
        case .numbered(let number, let words):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number + ".").monospacedDigit().foregroundStyle(.secondary)
                Text(ChatMarkdown.inline(words))
            }
        case .quote(let words):
            Text(ChatMarkdown.inline(words)).foregroundStyle(.secondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(ChatColumn.line).frame(width: 3) }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(ChatSyntax.code(code, in: text)).font(.system(size: 12, design: .monospaced)).fixedSize().padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .rule:
            Divider()
        case .table(let header, let rows):
            ChatTableView(header: header, rows: rows)
        }
    }
}

/// A Markdown table: its header in bold over a line, and columns of figures at the right.
struct ChatTableView: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 3) {
            GridRow {
                ForEach(0 ..< columns, id: \.self) { column in
                    Text(ChatMarkdown.inline(cell(header, column))).fontWeight(.semibold)
                        .gridColumnAlignment(Self.figures(rows, column) ? .trailing : .leading)
                }
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(0 ..< columns, id: \.self) { column in
                        Text(ChatMarkdown.inline(cell(row, column))).monospacedDigit()
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ row: [String], _ column: Int) -> String { column < row.count ? row[column] : "" }

    /// A column whose cells are all figures: "1.9k", "~480", "0.2%", "$0.07".
    static func figures(_ rows: [[String]], _ column: Int) -> Bool {
        let cells = rows.compactMap { column < $0.count ? $0[column] : nil }.filter { !$0.isEmpty }
        return !cells.isEmpty && cells.allSatisfy { cell in
            cell.trimmingCharacters(in: CharacterSet(charactersIn: "~$%<>≈ ")).first?.isNumber == true
        }
    }
}
