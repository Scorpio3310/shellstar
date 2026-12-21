import SwiftUI
import AppKit

// The cards of the reading column: tool calls in groups, a short diff, an approval and a question in the flow of the
// conversation, and what a turn changed.

/// Tool calls one after another, in one card with a line each. One of them is open at most (see `ChatFolds`).
struct ChatToolGroup: View {
    let conversation: ChatSessionController
    let items: [ChatItem]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if case .tool(let call) = item.content {
                    if index > 0 { Divider().padding(.leading, 12) }
                    ChatToolRow(conversation: conversation, id: item.id, call: call,
                                open: conversation.folds.opens(item.id, in: items),
                                children: conversation.items.count(where: { $0.parent == item.id })) {
                        withAnimation(ChatMotion.snappy) { conversation.folds.toggle(item.id, in: items) }
                    }
                }
            }
        }
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ChatColumn.line))
    }
}

/// One tool call: what it is, what it was about and how it went, and opened, its output or its diff.
struct ChatToolRow: View {
    let conversation: ChatSessionController
    let id: String
    let call: ChatToolCall
    let open: Bool
    /// Steps of an agent the call started.
    var children = 0
    let toggle: () -> Void
    /// What the open call shows first.
    var start = ChatToolTab.shown
    /// What the open call shows: its output or diff, or its input and output as the harness gave them.
    @State private var tab: ChatToolTab?

    var body: some View {
        let opens = ChatToolWords.opens(call)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                line(opens: opens).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(opens)
            .contextMenu { ChatToolMenu(call: call, harness: conversation.harness, folder: conversation.folder) }
            .accessibilityLabel(ChatToolWords.verb(call) + " " + ChatToolWords.title(call, folder: conversation.folder))
            .accessibilityValue(ChatToolSummary.of(call, harness: conversation.harness)?.text ?? "")
            .accessibilityHint(opens ? (open ? "Hides the output" : "Shows the output") : "")
            if open {
                let tabs = ChatToolTab.tabs(call), chosen = tab ?? start, shown = tabs.contains(chosen) ? chosen : tabs.first ?? .input
                VStack(alignment: .leading, spacing: 7) {
                    if tabs.count > 1 {
                        Picker("Show", selection: Binding(get: { shown }, set: { tab = $0 })) {
                            ForEach(tabs, id: \.self) { Text($0.title(call)).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                        .accessibilityLabel("What the call shows")
                    }
                    switch shown {
                    case .shown where call.kind == .edit && !call.diffs.isEmpty:
                        VStack(spacing: 8) {
                            ForEach(Array(call.diffs.enumerated()), id: \.offset) { _, diff in ChatDiffView(diff: diff) }
                        }
                    case .shown, .output:
                        ChatOutputView(output: call.output, failed: call.status == .failed, tail: call.kind == .execute,
                                       command: ChatToolWords.command(call, harness: conversation.harness))
                    case .input:
                        ChatOutputView(output: ChatToolTab.input(call))
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
        }
    }

    private func line(opens: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ChatToolWords.symbol(call.kind))
                .font(.callout).foregroundStyle(.secondary).frame(width: 16)
            Text(ChatToolWords.verb(call)).fontWeight(.semibold).fixedSize()
            Text(ChatToolWords.title(call, folder: conversation.folder))
                .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            if children > 0 {
                Text(children == 1 ? "1 step" : "\(children) steps").foregroundStyle(.secondary).fixedSize()
            }
            if call.status == .running || call.status == .pending && call.inputState == .streaming {
                ProgressView().controlSize(.mini)
            } else if call.status == .pending {
                Text("Waiting").foregroundStyle(ChatColumn.asking).fixedSize()
            }
            if call.kind == .edit, call.status != .failed, !call.diffs.isEmpty {
                ChatCounts(added: call.diffs.reduce(0) { $0 + $1.added }, removed: call.diffs.reduce(0) { $0 + $1.removed })
            } else if let summary = ChatToolSummary.of(call, harness: conversation.harness) {
                Text(summary.text).monospacedDigit().fixedSize()
                    .foregroundStyle(summary.tone == .bad ? AnyShapeStyle(ChatColumn.removed) : summary.tone == .good ? AnyShapeStyle(ChatColumn.added) : AnyShapeStyle(.secondary))
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(open ? 90 : 0))
                .opacity(opens ? 1 : 0)
        }
        .font(.callout)
        .padding(.horizontal, 12).frame(minHeight: 32)
    }
}

/// "+2 −1", in green and red.
struct ChatCounts: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 5) {
            Text("+\(added)").foregroundStyle(ChatColumn.added)
            Text("−\(removed)").foregroundStyle(ChatColumn.removed)
        }
        .monospacedDigit().fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(added) lines added, \(removed) removed")
    }
}

/// A tool call's output, in a well. A command's shows its end, where the result is; other output its start. Lines that
/// a test runner marks as failed or passed are coloured. Long output opens to all of it, up to `most` lines; Copy, in
/// the corner while the pointer is over it, takes the whole.
struct ChatOutputView: View {
    let output: String
    var failed = false
    var tail = false
    /// The command it is the output of, for Copy Command.
    var command: String? = nil
    static let lines = 40
    /// The most lines an output shows opened. Copy takes all of it.
    static let most = 2_000
    @State private var all = false
    @State private var hovering = false

    var body: some View {
        let every = output.split(separator: "\n", omittingEmptySubsequences: false)
        let limit = all ? Self.most : Self.lines
        let shown = tail ? every.suffix(limit) : every.prefix(limit)
        let left = every.count - shown.count
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                if tail, left > 0 { more(left) }
                Text(Self.styled(shown.joined(separator: "\n")))
                    .font(.system(size: 11.5, design: .monospaced))
                    .lineSpacing(2).fixedSize().textSelection(.enabled)
                if !tail, left > 0 { more(left) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: all ? 520 : 240)
        .fixedSize(horizontal: false, vertical: true)
        .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                if every.count > Self.lines {
                    Button(all ? "Show Less" : "Show All \(every.count) Lines") { withAnimation(ChatMotion.snappy) { all.toggle() } }
                        .buttonStyle(ChatActionStyle(floating: true)).font(.caption)
                }
                ChatCopyButton(text: output, label: "Copy Output", floating: true)
            }
            .padding(6)
            .opacity(hovering ? 1 : 0)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy Output") { ChatCopy.put(output) }
            if let command { Button("Copy Command") { ChatCopy.put(command) } }
        }
    }

    private func more(_ count: Int) -> some View {
        Text(count == 1 ? "1 more line" : "\(count) more lines").font(.caption).foregroundStyle(.tertiary).padding(.vertical, 2)
            .padding(.horizontal, 4)
    }

    /// Test runners' marks for what failed and passed, and their counts, in red and green.
    static func styled(_ text: String) -> AttributedString {
        var styled = AttributedString(text)
        var lineStart = styled.startIndex
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let end = styled.index(lineStart, offsetByCharacters: line.count)
            let trimmed = line.drop(while: { $0 == " " })
            if trimmed.hasPrefix("×") || trimmed.hasPrefix("✗") || trimmed.hasPrefix("✕") || trimmed.hasPrefix("FAIL") {
                styled[lineStart ..< end].foregroundColor = ChatColumn.removed
            } else if trimmed.hasPrefix("✓") || trimmed.hasPrefix("✔") || trimmed.hasPrefix("PASS") {
                styled[lineStart ..< end].foregroundColor = ChatColumn.added
            }
            lineStart = end < styled.endIndex ? styled.index(afterCharacter: end) : end
        }
        for (word, colour) in [("failed", ChatColumn.removed), ("passed", ChatColumn.added)] {
            for found in text.ranges(of: try! Regex("[0-9]+ \(word)")) {
                let from = text.distance(from: text.startIndex, to: found.lowerBound), length = text.distance(from: found.lowerBound, to: found.upperBound)
                let start = styled.index(styled.startIndex, offsetByCharacters: from)
                styled[start ..< styled.index(start, offsetByCharacters: length)].foregroundColor = colour
            }
        }
        return styled
    }
}

/// A short diff: each line with its number, removed lines on red and added ones on green.
struct ChatDiffView: View {
    let diff: DiffModel
    var path: Bool = false
    /// The most lines it shows.
    var limit = 80

    var body: some View {
        let (lines, more) = ChatDiffLine.lines(diff, limit: limit)
        VStack(alignment: .leading, spacing: 0) {
            if path {
                ChatPathLink(path: diff.path).font(.caption.monospaced()).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 5)
            }
            if diff.binary {
                Text("A binary file changed.").font(.callout).foregroundStyle(.secondary).padding(8)
            }
            ForEach(lines) { row in
                if let line = row.line {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(row.number.map(String.init) ?? "").foregroundStyle(.tertiary)
                            .frame(width: 34, alignment: .trailing).padding(.trailing, 8)
                        Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ")
                            .foregroundStyle(line.kind == .added ? ChatColumn.added : line.kind == .removed ? ChatColumn.removed : .secondary)
                            .frame(width: 14, alignment: .leading)
                        // An empty line is as tall as the others.
                        Text(ChatSyntax.line(line.text.isEmpty ? " " : line.text, path: diff.path)).lineLimit(1).fixedSize()
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 1.5)
                    .background(line.kind == .added ? ChatColumn.addedGround : line.kind == .removed ? ChatColumn.removedGround : .clear)
                } else {
                    Text("⋯").foregroundStyle(.tertiary).padding(.leading, 30).padding(.vertical, 1)
                }
            }
            if more > 0 {
                Text(more == 1 ? "1 more line" : "\(more) more lines").font(.caption).foregroundStyle(.tertiary).padding(8)
            }
        }
        .font(.system(size: 11.5, design: .monospaced))
        .textSelection(.enabled)
        .padding(.vertical, 5)
        // As wide as the column, however long a line: what does not fit is cut at its edge.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: Asking the person

/// The orange of a card that asks the person, as the sidebar's bell is.
private struct AskingCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChatColumn.askingGround, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ChatColumn.asking.opacity(0.5)))
    }
}

/// An approval in the flow of the conversation: what the harness would do, and the answers it takes, in the harness's
/// own words where it has them. The person can deny with a note of what to do instead. The first card that waits takes
/// the keys: ⌘↩ allows once, ⌥⌘↩ gives the answer that is remembered, Esc denies. A subagent's card names the agent.
/// Once answered it is one line.
struct ChatApprovalCard: View {
    let state: PickerState
    let conversation: ChatSessionController
    let id: String
    let approval: ChatApproval
    @State private var note = ""
    @State private var sending = false

    var body: some View {
        if approval.pending { card } else { answered }
    }

    private var call: ChatToolCall? {
        guard let tool = approval.tool, case .tool(let call)? = conversation.transcript.item(tool)?.content else { return nil }
        return call
    }

    private var card: some View {
        let call = self.call, harness = conversation.harness
        let command = ChatToolWords.command(call, harness: harness), purpose = ChatToolWords.purpose(call)
        let detail = ChatApprovalWords.detail(approval, apart: [purpose, command])
        let answers = ChatApprovalWords.answers(approval, harness: harness)
        // Only the first card that waits takes the keys, and Esc is find's while its bar is up.
        let keys = conversation.transcript.pendingApproval?.id == id
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "bell.fill").foregroundStyle(ChatColumn.asking).accessibilityHidden(true)
                Text(ChatApprovalWords.headline(approval)).fontWeight(.semibold)
                Spacer(minLength: 8)
                // The tool by its own name, as Claude Code's are; Codex's are said in the headline.
                if let name = call?.name, name.first?.isUppercase == true { Text(name).font(.callout).foregroundStyle(.secondary) }
            }
            if let agent = conversation.asker(of: id) {
                Label(agent, systemImage: "person.2")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .help("A subagent asks: \(agent)")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(command.map { "$ " + $0 } ?? ChatToolWords.short(ChatApprovalWords.summary(approval, call: call), folder: conversation.folder))
                    .font(.system(.callout, design: command == nil ? .default : .monospaced))
                    .lineLimit(4).textSelection(.enabled)
                Spacer(minLength: 8)
                if let purpose { Text(purpose).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing) }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            if let detail {
                Text(ChatToolWords.short(detail, folder: conversation.folder)).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(6).textSelection(.enabled)
            }
            // Where an answer that is remembered is kept.
            if let kept = ChatApprovalWords.note(approval, harness: harness) {
                Text(kept).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if answers.deny != nil {
                TextField("Or tell \(ChatApprovalWords.name(harness)) what to do instead…", text: $note, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1 ... 4)
                    .onSubmit { if !words.isEmpty, let deny = answers.deny { answer(deny) } }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel("What to do instead")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(answers, keys: keys, words: words) }
                VStack(alignment: .trailing, spacing: 6) { buttons(answers, keys: keys, words: words) }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .controlSize(.regular)
            .disabled(sending)
        }
        .modifier(AskingCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ChatApprovalWords.headline(approval))
    }

    @ViewBuilder
    private func buttons(_ answers: ChatApprovalWords.Answers, keys: Bool, words: String) -> some View {
        if let deny = answers.deny {
            let help = words.isEmpty ? deny.help : "Deny, and tell \(ChatApprovalWords.name(conversation.harness)) what you wrote"
            let button = Button(deny.title) { answer(deny) }.help(keys && words.isEmpty ? help + " (Esc)" : help)
            if !words.isEmpty {
                button.buttonStyle(.borderedProminent)
            } else if keys, !conversation.find.shown {
                button.keyboardShortcut(.cancelAction)
            } else {
                button
            }
        }
        Spacer(minLength: 8)
        if !answers.more.isEmpty {
            Menu {
                ForEach(answers.more) { more in
                    Button {
                        answer(more)
                    } label: {
                        Text(more.title)
                        if let help = more.keeps { Text(help) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More answers")
            .accessibilityLabel("More answers")
        }
        ForEach(answers.buttons) { button in
            let remembered = button.id == answers.remembered?.id, once = button.id == answers.once?.id
            let shortcut = !keys ? nil : once ? " (⌘↩)" : remembered ? " (⌥⌘↩)" : nil
            let made = Button(button.title) { answer(button) }.help(button.help + (shortcut ?? ""))
            switch (once, keys) {
            case (true, true): made.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
            case (true, false): made.buttonStyle(.borderedProminent)
            case (false, true) where remembered: made.keyboardShortcut(.return, modifiers: [.command, .option])
            default: made
            }
        }
    }

    private var answered: some View {
        let allowed = approval.taken.map(\.kind.allows) ?? false
        let said = conversation.feedback[id].map { " · “\($0)”" } ?? ""
        return Label {
            // The harness's own words for the answer that was given, where it has them.
            Text((approval.taken?.label ?? ChatApprovalWords.resolved(approval, harness: conversation.harness)) + ": "
                 + ChatToolWords.short(ChatApprovalWords.summary(approval, call: call), folder: conversation.folder) + said)
                .lineLimit(1).truncationMode(.middle)
        } icon: {
            Image(systemName: allowed ? "checkmark.circle" : "xmark.circle")
                .foregroundStyle(allowed ? AnyShapeStyle(ChatColumn.added) : AnyShapeStyle(.secondary))
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private func answer(_ answer: ChatApprovalWords.Answer) {
        let id = id, words = answer.option == .deny ? note : ""
        sending = true
        Task {
            do {
                try await conversation.answer(id, choosing: answer.id, option: answer.option, saying: words, own: !approval.choices.isEmpty)
            } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            sending = false
        }
    }
}

/// What a tool call's menu does: copies its command, its output and its input, and opens, shows or attaches the file it
/// was about.
struct ChatToolMenu: View {
    let call: ChatToolCall
    let harness: String
    var folder = ""

    var body: some View {
        if let command = ChatToolWords.command(call, harness: harness) {
            Button("Copy Command") { ChatCopy.put(command) }
        }
        if !call.output.isEmpty {
            Button("Copy Output") { ChatCopy.put(call.output) }
        }
        if !call.input.isEmpty {
            Button("Copy Input") { ChatCopy.put(ChatToolTab.input(call)) }
        }
        if let file = ChatToolWords.file(call, folder: folder) {
            Divider()
            ChatFileMenu(url: file.url, line: file.line)
        } else if let path = call.locations.first?.path ?? (call.kind == .read || call.kind == .edit ? (call.arguments?["file_path"] as? String) : nil) {
            Button("Copy Path") { ChatCopy.put(path) }
        }
    }
}

/// What an open tool call shows: what the column makes of it (its output, or an edit's diff), or what the harness
/// gave: the input as the model wrote it, and the output as it came.
enum ChatToolTab: Hashable, Sendable {
    case shown, input, output

    /// The call's tabs, in their order. A call with nothing but its input shows that alone.
    static func tabs(_ call: ChatToolCall) -> [ChatToolTab] {
        let edit = call.kind == .edit && !call.diffs.isEmpty
        let input = call.inputState != .streaming && !call.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var tabs: [ChatToolTab] = []
        if edit || !call.output.isEmpty { tabs.append(.shown) }
        if input { tabs.append(.input) }
        if edit, !call.output.isEmpty { tabs.append(.output) }
        return tabs
    }

    func title(_ call: ChatToolCall) -> String {
        switch self {
        case .shown: call.kind == .edit && !call.diffs.isEmpty ? "Changes" : "Output"
        case .input: "Input"
        case .output: "Output"
        }
    }

    /// The input as JSON set out over lines, or as it came where it is not JSON.
    static func input(_ call: ChatToolCall) -> String {
        guard let data = call.input.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return call.input }
        return String(decoding: pretty, as: UTF8.self)
    }
}

/// A plan the model asks to start on, as Claude Code's ExitPlanMode asks: the plan in Markdown, room to say what to
/// change, and the answers, each naming the mode the work goes on in. Once answered it is one line, which opens to the
/// plan again.
struct ChatPlanCard: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let id: String
    let approval: ChatApproval
    let plan: String
    @State private var feedback = ""
    @State private var sending = false
    @FocusState private var writing: Bool

    /// A plan longer than this scrolls inside the card.
    static let tallest: CGFloat = 360

    var body: some View {
        if approval.pending {
            card
        } else {
            ChatPlanLine(conversation: conversation, id: id,
                         words: ChatApprovalWords.planned(approval, feedback: conversation.feedback[id]),
                         accepted: approval.resolution.map { if case .chosen(let option) = $0 { option != .deny } else { false } } ?? false,
                         plan: plan)
        }
    }

    private var card: some View {
        let words = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "list.bullet.clipboard").foregroundStyle(ChatColumn.asking).accessibilityHidden(true)
                Text("Start on this plan?").fontWeight(.semibold)
                Spacer(minLength: 8)
                Text("\(chat.harness.name) has a plan").font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                ChatMarkdownView(text: plan)
                    .padding(.horizontal, 14).padding(.vertical, 12)
            }
            .frame(maxHeight: Self.tallest)
            .fixedSize(horizontal: false, vertical: true)
            .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ChatColumn.line))
            TextField("Or tell \(chat.harness.name) what to change, and keep planning…", text: $feedback, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1 ... 5)
                .focused($writing)
                .onSubmit { if !words.isEmpty { answer(.deny) } }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack(spacing: 8) {
                let options = ChatApprovalWords.planning(approval)
                // Only the first card that waits takes the keys, and Esc is find's while its bar is up.
                let keys = conversation.transcript.pendingApproval?.id == id
                if options.contains(.deny) {
                    let help = ChatApprovalWords.planHelp(.deny, harness: conversation.harness)
                    let button = Button(ChatApprovalWords.plan(.deny)) { answer(.deny) }
                    if !words.isEmpty {
                        button.buttonStyle(.borderedProminent).help(help)
                    } else if keys, !conversation.find.shown {
                        button.keyboardShortcut(.cancelAction).help(help + " (Esc)")
                    } else {
                        button.help(help)
                    }
                }
                Spacer(minLength: 8)
                ForEach(options.filter { $0 != .deny }, id: \.self) { option in
                    let help = ChatApprovalWords.planHelp(option, harness: conversation.harness)
                    let button = Button(ChatApprovalWords.plan(option)) { answer(option) }
                    // Accept Edits is the default, as in Claude Code's terminal, until the person writes what to change.
                    if option == .session, words.isEmpty {
                        if keys {
                            button.buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command).help(help + " (⌘↩)")
                        } else {
                            button.buttonStyle(.borderedProminent).help(help)
                        }
                    } else if option == .once, keys {
                        button.keyboardShortcut(.return, modifiers: [.command, .option]).help(help + " (⌥⌘↩)")
                    } else {
                        button.help(help)
                    }
                }
            }
            .controlSize(.regular)
            .disabled(sending)
        }
        .modifier(AskingCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Start on this plan?")
    }

    private func answer(_ option: ChatApproval.Option) {
        let id = id, words = feedback
        sending = true
        Task {
            do {
                try await conversation.decide(id, option, feedback: option == .deny ? words : "")
            } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            sending = false
        }
    }
}

/// A plan that was answered, or one from the records: how it went, in a line that opens to the plan.
struct ChatPlanLine: View {
    let conversation: ChatSessionController
    let id: String
    let words: String
    let accepted: Bool
    let plan: String
    @Environment(\.chatFindMark) private var mark

    var body: some View {
        // A match of find inside the plan opens it.
        let found = mark.map { mark in ChatMarkdown.segments(plan).contains { $0.searchable.map { !ChatFinding.ranges(of: mark.query, in: $0).isEmpty } ?? false } } ?? false
        let open = conversation.folds.shows(id, standard: false) || found
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(ChatMotion.snappy) { conversation.folds.flip(id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: accepted ? "checkmark.circle" : "list.bullet.clipboard")
                        .foregroundStyle(accepted ? AnyShapeStyle(ChatColumn.added) : AnyShapeStyle(.secondary))
                    Text(words).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.right").imageScale(.small).font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.callout).foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words)
            .accessibilityHint(open ? "Hides the plan" : "Shows the plan")
            if open {
                ChatMarkdownView(text: plan)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ChatColumn.line))
            }
        }
    }
}

/// A plan the model wrote that asks nothing, as Codex writes one in plan mode: the plan card's look, with the plan as
/// Markdown and Copy, and no answers. What comes of it is the person's next message.
struct ChatPlannedCard: View {
    let conversation: ChatSessionController
    let id: String
    let text: ChatText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "list.bullet.clipboard").foregroundStyle(.secondary).accessibilityHidden(true)
                Text("Plan").fontWeight(.semibold)
                if text.streaming {
                    Text("Writing…").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if !text.streaming {
                    ChatCopyButton(text: text.text, label: "Copy Plan")
                }
            }
            ScrollView {
                ChatMarkdownView(text: text.text, streaming: text.streaming)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: ChatPlanCard.tallest)
            .fixedSize(horizontal: false, vertical: true)
            .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ChatColumn.line))
            if !text.streaming {
                Text("Ask \(Harness.named(conversation.harness).name) to start on it, or say what to change.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatColumn.well.opacity(0.5), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ChatColumn.line))
        .contextMenu {
            Button("Copy Plan") { ChatCopy.put(text.text) }
            Divider()
            Button("Copy Conversation as Markdown") { ChatCopy.put(ChatCopy.conversation(conversation.turns)) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Plan")
    }
}

/// A question the harness asks, with its choices as radio buttons or checkboxes, room for the person's own answer, and
/// Skip and Answer.
struct ChatQuestionCard: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let id: String
    let question: ChatQuestion
    @State private var form: ChatAnswers?

    var body: some View {
        if question.pending { card } else {
            Label(ChatAnswers.resolved(question), systemImage: "questionmark.bubble")
                .font(.callout).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    private var answers: ChatAnswers { form ?? ChatAnswers(question) }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "bell.fill").foregroundStyle(ChatColumn.asking).accessibilityHidden(true)
                // A subagent's question says which agent asks.
                Text(conversation.asker(of: id).map { $0 + " asks" } ?? "\(chat.harness.name) asks")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            ForEach(Array(question.parts.enumerated()), id: \.offset) { index, part in
                VStack(alignment: .leading, spacing: 7) {
                    Text(part.text).font(.headline).fixedSize(horizontal: false, vertical: true)
                    ForEach(part.choices, id: \.label) { choice in
                        Button {
                            var next = answers
                            next.choose(index, choice.label)
                            form = next
                        } label: {
                            choiceRow(part, picked: answers.picked(index, choice.label), choice.label, choice.detail)
                        }
                        .buttonStyle(.plain)
                    }
                    HStack(alignment: .center, spacing: 8) {
                        mark(part, picked: answers.writing[index])
                        TextField("Other…", text: Binding(get: { answers.other[index] }, set: { words in
                            var next = answers
                            next.other[index] = words
                            next.write(index, !words.isEmpty || next.writing[index])
                            form = next
                        }))
                        .textFieldStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Skip") { send(nil) }
                Button("Answer") { send(answers) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!answers.ready)
            }
        }
        .modifier(AskingCard())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(chat.harness.name) asks")
    }

    private func choiceRow(_ part: ChatQuestion.Part, picked: Bool, _ label: String, _ detail: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            mark(part, picked: picked)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }

    private func mark(_ part: ChatQuestion.Part, picked: Bool) -> some View {
        Image(systemName: part.multiple ? (picked ? "checkmark.square.fill" : "square") : (picked ? "largecircle.fill.circle" : "circle"))
            .foregroundStyle(picked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            .font(.body)
            .accessibilityHidden(true)
    }

    private func send(_ answers: ChatAnswers?) {
        let id = id, question = question
        Task {
            do { try await conversation.answer(id, answers, question: question) } catch {
                state.notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// What a finished turn changed: how many files, the lines added and removed, each file, and Review to see the diffs.
struct ChatChangesCard: View {
    let conversation: ChatSessionController
    let id: String
    let files: [DiffModel]

    var body: some View {
        let open = conversation.folds.shows(id, standard: false)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "plusminus").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(files.count == 1 ? "1 file" : "\(files.count) files").fontWeight(.semibold)
                ChatCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
                Spacer()
                Button(open ? "Hide" : "Review") {
                    withAnimation(ChatMotion.snappy) { conversation.folds.flip(id) }
                }
                .controlSize(.small)
            }
            .font(.callout)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(files, id: \.path) { file in
                    HStack {
                        ChatPathLink(path: file.path, shown: ChatToolWords.short(file.path, folder: conversation.folder))
                            .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        ChatCounts(added: file.added, removed: file.removed).font(.callout)
                    }
                }
            }
            .padding(.leading, 24)
            if open {
                ForEach(files, id: \.path) { file in ChatDiffView(diff: file, path: true) }
            }
        }
        .padding(12)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ChatColumn.line))
    }
}
