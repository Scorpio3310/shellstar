import SwiftUI
import AppKit

/// The `/` menu over the composer: the commands that match what was typed after the slash, in their groups, with the
/// match in bold. Typed with nothing after the slash it lists them all: about the conversation, settings, skills and
/// commands, and last those only the terminal has. With a word, one list of the matches, the best first.
struct ChatSlashMenu: Equatable {
    struct Row: Identifiable, Equatable {
        let command: ChatCommand
        /// The characters of the name that matched, by their place in it.
        var matched: [Int] = []
        /// The alias that matched, where the name did not.
        var alias: String?
        var id: String { command.id }
    }
    struct Section: Identifiable, Equatable {
        let title: String
        /// What it is made of, on its right: "project · user · built-in", or how many matched.
        let note: String
        let rows: [Row]
        var id: String { title }
    }

    let query: String
    let sections: [Section]
    /// How many commands there are, matched or not.
    let total: Int
    var rows: [Row] { sections.flatMap(\.rows) }

    /// What follows the slash while a command's name is being typed: the draft is a slash and a word, and nothing
    /// else. Nil when the menu has no business there.
    static func query(_ draft: String) -> String? {
        guard draft.hasPrefix("/"), !draft.hasPrefix("//") else { return nil }
        let word = draft.dropFirst()
        guard !word.contains(where: { $0.isWhitespace }) else { return nil }
        return String(word)
    }

    /// The command and the words after it in a draft that begins with one: "/rename Cart fix" → ("rename", "Cart fix").
    static func split(_ draft: String) -> (name: String, arguments: String)? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("/"), !text.hasPrefix("//") else { return nil }
        let body = text.dropFirst()
        guard let space = body.firstIndex(where: { $0.isWhitespace }) else { return body.isEmpty ? nil : (String(body), "") }
        let name = String(body[..<space])
        return name.isEmpty ? nil : (name, body[space...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    init(commands: [ChatCommand], query: String) {
        self.query = query
        total = commands.count
        let word = query.lowercased()
        guard !word.isEmpty else {
            sections = ChatCommand.Group.allCases.compactMap { group in
                let members = Self.ordered(commands.filter { $0.group == group }, in: group)
                guard !members.isEmpty else { return nil }
                let note = group == .skills ? Self.sources(members) : ""
                return Section(title: group.title, note: note, rows: members.map { Row(command: $0) })
            }
            return
        }
        let found = commands.enumerated().compactMap { index, command -> (Row, Int, Int)? in
            guard let match = Self.match(command, word) else { return nil }
            return (Row(command: command, matched: match.matched, alias: match.alias), match.score, index)
        }
        let sorted = found.sorted { a, b in
            let lastA = a.0.command.kind == .terminal, lastB = b.0.command.kind == .terminal
            if lastA != lastB { return lastB }
            if a.1 != b.1 { return a.1 < b.1 }
            if a.0.command.group != b.0.command.group { return a.0.command.group < b.0.command.group }
            return a.2 < b.2
        }
        sections = sorted.isEmpty ? [] : [Section(title: "Matches", note: "\(sorted.count) of \(commands.count)", rows: sorted.map(\.0))]
    }

    /// How well a command matches a word, lower being better, and what of its name matched: the start of its name,
    /// the start of an alias, a part of its name, a part of an alias, and last its name's letters in order.
    static func match(_ command: ChatCommand, _ word: String) -> (score: Int, matched: [Int], alias: String?)? {
        let name = command.name.lowercased()
        if name.hasPrefix(word) { return (0, Array(0..<word.count), nil) }
        if let alias = command.aliases.first(where: { $0.lowercased().hasPrefix(word) }) { return (1, [], alias) }
        if let range = name.range(of: word) {
            let start = name.distance(from: name.startIndex, to: range.lowerBound)
            return (2, Array(start..<start + word.count), nil)
        }
        if let alias = command.aliases.first(where: { $0.lowercased().contains(word) }) { return (3, [], alias) }
        guard word.count > 1 else { return nil }
        var places: [Int] = [], wanted = word.startIndex
        for (place, character) in name.enumerated() where wanted < word.endIndex && character == word[wanted] {
            places.append(place)
            wanted = word.index(after: wanted)
        }
        return wanted == word.endIndex ? (4, places, nil) : nil
    }

    /// A group's commands in the menu's order: the conversation's and the settings in the order the app lists them,
    /// skills and commands the project's first, then the person's, plugins' and the harness's own.
    static func ordered(_ commands: [ChatCommand], in group: ChatCommand.Group) -> [ChatCommand] {
        func rank(_ command: ChatCommand) -> Int {
            switch group {
            case .conversation: ChatCommand.conversationNames.firstIndex(of: command.name) ?? 100
            case .settings: ChatCommand.settingsNames.firstIndex(of: command.name) ?? 100
            case .skills: Self.sourceOrder.firstIndex(of: command.source) ?? 100
            case .terminal: 0
            }
        }
        return commands.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    static let sourceOrder: [ChatCommand.Source] = [.project, .user, .plugin, .builtIn, .system]

    /// Where a group's commands come from, in the menu's order: "project · user · built-in".
    static func sources(_ commands: [ChatCommand]) -> String {
        sourceOrder.filter { source in commands.contains { $0.source == source } }.map { source in
            switch source {
            case .project: "project"
            case .user: "user"
            case .plugin: "plugin"
            case .builtIn: "built-in"
            case .system: "system"
            }
        }.joined(separator: " · ")
    }
}

extension ChatCommand {
    /// The argument hint as the menu has room for it: its first part, with a long list of choices shortened,
    /// "[low|…|max]".
    var shortHint: String {
        var hint = argumentHint.trimmingCharacters(in: .whitespaces)
        guard !hint.isEmpty else { return "" }
        if let close = hint.firstIndex(where: { $0 == "]" || $0 == ">" }), hint.first == "[" || hint.first == "<" {
            hint = String(hint[...close])
        }
        let choices = hint.dropFirst().dropLast().split(separator: "|")
        if choices.count > 3, let open = hint.first, let close = hint.last, let first = choices.first, let last = choices.last {
            hint = "\(open)\(first)|…|\(last)\(close)"
        }
        // Short, so that the descriptions start at one place in every row: `<optional cust…>`.
        guard hint.count > Self.longestHint else { return hint }
        let close = hint.last.map(String.init).flatMap { "]>".contains($0) ? $0 : nil } ?? ""
        return String(hint.prefix(Self.longestHint - 1 - close.count)) + "…" + close
    }
    static let longestHint = 16
}

// MARK: The look

/// The menu as mock A has it: a card over the composer with the groups, each row a command with its symbol, its name
/// in bold, what may follow it, its description and a tag that says what choosing it does, and the keys under it.
struct ChatSlashMenuView: View {
    let menu: ChatSlashMenu
    /// The row the keys move, by its place among all the rows.
    let selected: Int
    var hover: (Int) -> Void = { _ in }
    var choose: (Int) -> Void = { _ in }

    static let width: CGFloat = 500
    static let rowHeight: CGFloat = 26
    static let headerHeight: CGFloat = 24
    static let tallest: CGFloat = 340

    var body: some View {
        let rows = menu.rows
        VStack(spacing: 0) {
            if rows.isEmpty {
                Text(menu.query.isEmpty ? "No commands" : "No command matches “/\(menu.query)”. Return sends it as it is.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).frame(height: 40)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(menu.sections) { section in
                                ChatPopoverHeader(title: section.title, note: section.note)
                                ForEach(section.rows) { row in
                                    let index = rows.firstIndex(of: row) ?? 0
                                    ChatSlashRow(row: row, selected: index == selected, column: column)
                                        .id(row.id)
                                        .onHover { if $0 { hover(index) } }
                                        .onTapGesture { choose(index) }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.automatic)
                    .frame(height: min(Self.tallest, height))
                    .onChange(of: selected) { _, now in
                        guard rows.indices.contains(now) else { return }
                        proxy.scrollTo(rows[now].id)
                    }
                }
            }
            Divider().opacity(0.6)
            ChatKeyHints(hints: [("↑↓", "Choose"), ("⇥", "Insert"), ("↩", "Run"), ("esc", "Close")])
        }
        .frame(width: Self.width)
        .chatPopoverCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }

    /// Where every row's description starts: after the widest name and hint of the list, at most `widestLead`.
    var column: CGFloat { ChatPopoverColumn.width(menu.rows.map { ChatSlashRow.lead($0.command) }, most: Self.widestLead) }
    static let widestLead: CGFloat = 210

    /// The list's height with nothing cut: its headers, rows and margins.
    var height: CGFloat {
        CGFloat(menu.sections.count) * Self.headerHeight + CGFloat(menu.rows.count) * Self.rowHeight + 12
    }
}

/// One command in the menu.
struct ChatSlashRow: View {
    let row: ChatSlashMenu.Row
    let selected: Bool
    /// The width of the name and its hint: the description starts after it, in every row of the list.
    var column: CGFloat = ChatSlashMenuView.widestLead

    var body: some View {
        let command = row.command, aside = command.kind == .terminal && !selected
        HStack(spacing: 7) {
            Image(systemName: command.symbol)
                .font(.system(size: 12))
                .frame(width: 18)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
            // The name and its hint, in a column as wide as the list's widest: the hint gives way first.
            HStack(spacing: 6) {
                Text(Self.name(command.name, matched: row.matched))
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .layoutPriority(1)
                if !command.shortHint.isEmpty {
                    Text(command.shortHint)
                        .font(.system(size: 11, design: .monospaced))
                        .truncationMode(.tail)
                        .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.tertiary))
                }
            }
            .frame(width: column, alignment: .leading)
            // What it does, from one place in every row.
            HStack(spacing: 6) {
                if let alias = row.alias {
                    Text("also /" + alias)
                        .font(.caption)
                        .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                        .layoutPriority(1)
                }
                Text(command.description)
                    .truncationMode(.tail)
                    .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let tag = command.tag { ChatCommandTag(tag: tag, selected: selected) }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: ChatSlashMenuView.rowHeight)
        .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .opacity(aside ? 0.55 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("/" + command.name + (command.description.isEmpty ? "" : ", " + command.description))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// How wide the name and its hint are, the name all in bold, as the widest it can be drawn.
    static func lead(_ command: ChatCommand) -> CGFloat {
        let name = ChatPopoverColumn.measure("/" + command.name, .systemFont(ofSize: 13, weight: .bold))
        let hint = command.shortHint
        return hint.isEmpty ? name : name + 6 + ChatPopoverColumn.measure(hint, .monospacedSystemFont(ofSize: 11, weight: .regular))
    }

    /// "/name" in the row's weight, with the characters that matched in bold.
    static func name(_ name: String, matched: [Int]) -> AttributedString {
        var text = AttributedString("/")
        text.font = .system(size: 13, weight: .medium)
        let marked = Set(matched)
        for (place, character) in name.enumerated() {
            var piece = AttributedString(String(character))
            piece.font = .system(size: 13, weight: marked.contains(place) ? .bold : .medium)
            text += piece
        }
        return text
    }
}

/// What choosing a command does, on the right of its row: Menu, Panel, Prompt, Skill, Terminal.
struct ChatCommandTag: View {
    let tag: ChatCommand.Tag
    var selected = false

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: tag.symbol).font(.system(size: 9, weight: .medium))
            Text(tag.rawValue).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        .padding(.horizontal, 6).frame(height: 18)
        .background(selected ? AnyShapeStyle(.white.opacity(0.2)) : AnyShapeStyle(ChatColumn.well), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .fixedSize()
    }
}

/// The first column of a list over the composer, as wide as its widest entry within bounds, so that what follows it
/// starts at one place in every row.
enum ChatPopoverColumn {
    static func width(_ widths: [CGFloat], least: CGFloat = 80, most: CGFloat) -> CGFloat {
        min(most, max(least, ((widths.max() ?? 0) + 1).rounded(.up)))
    }
    static func measure(_ text: String, _ font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }
}

/// A group's title in a popover over the composer, with what it holds on the right.
struct ChatPopoverHeader: View {
    let title: String
    var note = ""

    var body: some View {
        HStack {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.tertiary).lineLimit(1) }
        }
        .padding(.horizontal, 8)
        .frame(height: ChatSlashMenuView.headerHeight, alignment: .bottom)
        .padding(.bottom, 2)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The keys a popover over the composer answers, in a line at its foot.
struct ChatKeyHints: View {
    let hints: [(key: String, what: String)]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(hints, id: \.key) { hint in
                HStack(spacing: 5) {
                    Text(hint.key)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 15)
                        .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(hint.what)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(.horizontal, 12).frame(height: 30)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The card of a popover over the composer: the composer's own ground and edge, and a shadow that lifts it off the
    /// conversation.
    func chatPopoverCard() -> some View {
        background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ChatColumn.line))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
    }
}
