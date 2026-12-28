import SwiftUI
import AppKit

/// The `/` menu over the composer: the commands that match what was typed after the slash, in their groups, with the
/// match in bold. Typed with nothing after the slash it lists them all: the prompts the person kept, the commands about the
/// conversation, settings, skills and commands, and last those only the terminal has. With a word, one list of the matches,
/// the best first.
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
                let note = group == .skills ? Self.sources(members) : group == .kept ? Self.places(members) : ""
                return Section(title: group.title, note: note, rows: members.map { Row(command: $0) })
            }
            return
        }
        let found = commands.enumerated().compactMap { index, command -> (Row, Int, Int)? in
            guard let match = Self.match(command, word) else { return nil }
            return (Row(command: command, matched: match.matched, alias: match.alias), match.score, index)
        }
        // A prompt whose name the harness has too, also as an alias or in its terminal alone, stands right behind that command,
        // however much of the name is typed: the name is the harness's.
        var owners: [String: Int] = [:]
        for (at, one) in found.enumerated() where one.0.command.kind != .kept {
            for name in [one.0.command.name] + one.0.command.aliases where owners[name.lowercased()] == nil { owners[name.lowercased()] = at }
        }
        let places = found.map { one -> Place in
            guard one.0.command.kind == .kept, KeptRule.harness.holds, KeptRule.behind.holds || one.1 < 0,
                  let theirs = owners[one.0.command.name.lowercased()].map({ found[$0] }) else { return Place(one.0.command, one.1, one.2) }
            return Place(theirs.0.command, theirs.1, theirs.2, behind: true)
        }
        let sorted = zip(found, places).sorted { $0.1 < $1.1 }.map(\.0)
        sections = sorted.isEmpty ? [] : [Section(title: "Matches", note: "\(sorted.count) of \(commands.count)", rows: sorted.map(\.0))]
    }

    /// Where a match stands: one whose name is typed in full before longer names that begin so, then what only the terminal has last,
    /// the better match first, and among equals by group and as they were listed.
    private struct Place: Comparable {
        let key: [Int]
        init(_ command: ChatCommand, _ score: Int, _ index: Int, behind: Bool = false) {
            key = score < 0 ? [0, command.kind == .kept ? (KeptRule.harness.holds ? 1 : -1) : 0, command.kind == .terminal ? 1 : 0, score, command.group.rawValue, index, behind ? 1 : 0]
                : [1, command.kind == .terminal ? 1 : 0, score, command.group.rawValue, index, behind ? 1 : 0]
        }
        static func < (a: Place, b: Place) -> Bool { a.key.lexicographicallyPrecedes(b.key) }
    }

    /// The row that Return takes before the person has chosen one: the first whose name, or another name of it, begins with what is
    /// typed. One that only has the letters somewhere is another command than the one that is typed, and is listed and not chosen:
    /// Return on the whole name of one that isn't there ran it.
    var first: Int? {
        let rows = rows, word = query.lowercased()
        guard !word.isEmpty, KeptRule.letters.holds else { return rows.isEmpty ? nil : 0 }
        return rows.firstIndex { Self.begins($0.command, word) }
    }
    /// Whether what is typed is the command's whole name, or another name of it.
    func names(_ command: ChatCommand) -> Bool { Self.match(command, query.lowercased()).map { $0.score < 0 } == true }
    /// A plugin's command is called by what follows the plugin's name too, and one in a folder by what follows that: "deploy" of
    /// "cloud:deploy", "commit" of "git/commit".
    static func begins(_ command: ChatCommand, _ word: String) -> Bool {
        ([command.name] + command.aliases).contains { name in
            let name = name.lowercased()
            return name.hasPrefix(word) || name.indices.contains { (name[$0] == ":" || name[$0] == "/" && KeptRule.inner.holds) && name[name.index(after: $0)...].hasPrefix(word) }
        }
    }

    /// How well a command matches a word, lower being better, and what of its name matched: the whole of it, the start of its name,
    /// the start of an alias, a part of its name, a part of an alias, and last its name's letters in order.
    static func match(_ command: ChatCommand, _ word: String) -> (score: Int, matched: [Int], alias: String?)? {
        let name = command.name.lowercased()
        if name == word { return (-2, Array(0..<word.count), nil) }
        if let alias = command.aliases.first(where: { $0.lowercased() == word }) { return (-1, [], alias) }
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
            // As they were read: the project's, then the rest, each by name.
            case .kept, .terminal: 0
            }
        }
        return commands.enumerated().sorted { a, b in
            let ra = rank(a.element), rb = rank(b.element)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// For whom the kept prompts are: "this project · every project".
    static func places(_ commands: [ChatCommand]) -> String {
        [(ChatCommand.Source.project, "this project"), (.user, "every project")].filter { place in commands.contains { $0.source == place.0 } }.map(\.1).joined(separator: " · ")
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
    /// The argument hint as the row shows it: its first part, in brackets, with a long list of choices shortened,
    /// "[low|…|max]", "[model]". Empty when even that is longer than `longestHint`: the row's tooltip has it whole,
    /// and a hint is never cut.
    var shortHint: String {
        var hint = argumentHint.trimmingCharacters(in: .whitespaces)
        guard !hint.isEmpty else { return "" }
        if let close = hint.firstIndex(where: { $0 == "]" || $0 == ">" }), hint.first == "[" || hint.first == "<" {
            hint = "[" + hint.dropFirst()[..<close] + "]"
        }
        let choices = hint.dropFirst().dropLast().split(separator: "|")
        if hint.first == "[", choices.count > 3, let first = choices.first, let last = choices.last {
            hint = "[\(first)|…|\(last)]"
        }
        return hint.count > Self.longestHint ? "" : hint
    }
    static let longestHint = 14

    /// What the row's tooltip says: the description whole, and what may follow the name; of a kept prompt its text.
    var tooltip: String {
        if kind == .kept { return text }
        let hint = argumentHint.trimmingCharacters(in: .whitespaces)
        return ["/" + name + (hint.isEmpty ? "" : " " + hint), description].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

// MARK: The look

/// What can be done with a kept prompt in the list, beside writing it into the field.
struct ChatKeptActions {
    var edit: @MainActor (ChatCommand) -> Void
    /// ⌘E: the one that is chosen when the key is pressed, not as the list was drawn.
    var editChosen: @MainActor () -> Void
    var show: @MainActor (ChatCommand) -> Void
    var trash: @MainActor (ChatCommand) -> Void
}

/// The menu as mock A has it: a card over the composer with the groups, each row a command with its symbol, its name
/// in bold, what may follow it and its description, and the keys under it. A command only the terminal has says so
/// with a symbol on the right.
struct ChatSlashMenuView: View {
    let menu: ChatSlashMenu
    /// What it says without a row, in the place of its own words.
    var none: String?
    /// The row the keys move, by its place among all the rows. -1 while none is chosen.
    let selected: Int
    /// The room for the whole menu: all it wants over a composer, and under one what is left of the page.
    var room: CGFloat = .infinity
    var hover: (Int) -> Void = { _ in }
    var choose: (Int) -> Void = { _ in }
    var keeps: ChatKeptActions?
    /// Over a narrow composer, beside the browser.
    @State private var narrow = false

    static let width: CGFloat = 500
    static let rowHeight: CGFloat = 26
    static let headerHeight: CGFloat = 24
    static let tallest: CGFloat = 340
    /// How tall a list of rows is in this much room. The keys' line takes its part, and three rows always show.
    static func tall(_ height: CGFloat, in room: CGFloat) -> CGFloat { min(tallest, height, max(rowHeight * 3 + 12, room - 32)) }

    var body: some View {
        let rows = menu.rows, chosen = rows.indices.contains(selected) ? rows[selected].command : nil, kept = chosen?.kind == .kept && chosen?.unusable == false
        VStack(spacing: 0) {
            if rows.isEmpty {
                Text(none ?? (menu.query.isEmpty ? "No commands" : "No command matches “/\(menu.query)”. Return sends it as it is."))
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
                                    ChatSlashRow(row: row, selected: index == selected, lead: narrow ? Self.least : Self.lead, keeps: row.command.kind == .kept ? keeps : nil)
                                        .id(row.id)
                                        .onContinuousHover { if case .active = $0 { hover(index) } }
                                        .onTapGesture { choose(index) }
                                        // The gesture alone gives an assistive app nothing to press.
                                        .accessibilityAction { choose(index) }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .scrollIndicators(.automatic)
                    .frame(height: Self.tall(height, in: room))
                    .onChange(of: selected, initial: true) { before, now in
                        // It can stand further down as the list comes up.
                        guard rows.indices.contains(now), before != now || now > 0 else { return }
                        proxy.scrollTo(rows[now].id)
                    }
                }
            }
            Divider().opacity(0.6)
            ChatKeyHints(hints: rows.isEmpty || chosen != nil ? Self.keys(kept: kept, unusable: chosen?.unusable == true, narrow: narrow) : Self.unchosen(narrow: narrow))
        }
        .background {
            if kept, let keeps {
                Button("") { keeps.editChosen() }.keyboardShortcut("e", modifiers: .command).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: Self.width)
        .onGeometryChange(for: Bool.self) { $0.size.width < 400 } action: { narrow = $0 }
        .chatPopoverCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }

    /// What the keys do with the chosen row.
    static func keys(kept: Bool, unusable: Bool = false, narrow: Bool) -> [(key: String, what: String)] {
        if unusable { return [("↑↓", "Choose"), ("esc", "Close")] }
        guard kept else { return [("↑↓", "Choose"), ("⇥", "Insert"), ("↩", "Run"), ("esc", "Close")] }
        let own: [(key: String, what: String)] = [("↩", "Insert"), ("⌘E", "Edit"), ("esc", "Close")]
        return narrow ? own : [("↑↓", "Choose")] + own
    }

    /// While none is chosen: Return leaves them all alone.
    static func unchosen(narrow: Bool) -> [(key: String, what: String)] {
        [("↑↓", "Choose"), ("↩", "Send as it is")] + (narrow ? [] : [("esc", "Close")])
    }

    /// The name and its hint, in every row of every list: the descriptions start at one place, whatever is listed.
    static let lead: CGFloat = 180
    /// In a narrow menu: the hint gives way, so that a few words of what a command does can be read.
    static let least: CGFloat = 112

    /// The list's height with nothing cut: its headers, rows and margins.
    var height: CGFloat {
        CGFloat(menu.sections.count) * Self.headerHeight + CGFloat(menu.rows.count) * Self.rowHeight + 12
    }
}

/// One command in the menu.
struct ChatSlashRow: View {
    let row: ChatSlashMenu.Row
    let selected: Bool
    var lead = ChatSlashMenuView.lead
    /// Of a kept prompt.
    var keeps: ChatKeptActions?

    var body: some View {
        if let keeps {
            // Its sign to change it stands only on the chosen row, and is a button of its own there.
            words.overlay(alignment: .trailing) {
                if selected, !row.command.unusable {
                    Button { keeps.edit(row.command) } label: {
                        Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(.white).frame(width: 28, height: ChatSlashMenuView.rowHeight).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Edit (⌘E)").accessibilityHidden(true)
                }
            }
            .contextMenu {
                if !row.command.unusable { Button("Edit…") { keeps.edit(row.command) } }
                Button("Show in Finder") { keeps.show(row.command) }
                Divider()
                Button("Move to Trash") { keeps.trash(row.command) }
            }
            .accessibilityActions {
                if !row.command.unusable { Button("Edit") { keeps.edit(row.command) } }
                Button("Show in Finder") { keeps.show(row.command) }
                Button("Move to Trash") { keeps.trash(row.command) }
            }
        } else { words }
    }

    private var words: some View {
        let command = row.command
        return HStack(spacing: 7) {
            Image(systemName: command.symbol)
                .font(.system(size: 12))
                .frame(width: 18)
                .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(ChatInk.secondary))
            // The name and its hint, in the menu's one column: the hint gives way first.
            HStack(spacing: 6) {
                Text(Self.name(command.name, matched: command.unusable ? [] : row.matched, selected: selected, quiet: command.unusable))
                    .layoutPriority(1)
                if !command.shortHint.isEmpty, lead == ChatSlashMenuView.lead {
                    Text(command.shortHint)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(ChatInk.secondary))
                }
            }
            .frame(width: lead, alignment: .leading)
            // What it does, from one place in every row, and the alias that matched after it.
            (Text(command.description) + Text(row.alias.map { "  (/\($0))" } ?? "").foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.tertiary)))
                .truncationMode(.tail)
                .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(ChatInk.secondary))
                .frame(maxWidth: .infinity, alignment: .leading)
            if command.kind == .terminal {
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(ChatInk.secondary))
                    .help("Opens in the terminal")
            }
            // Room for the pencil.
            if keeps != nil, selected, !command.unusable { Color.clear.frame(width: 18, height: 1) }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: ChatSlashMenuView.rowHeight)
        .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        .contentShape(Rectangle())
        .help(command.tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("/" + command.name + (command.kind == .kept ? ", kept prompt" + (command.unusable ? " that can’t be used" : "") : "") + (command.description.isEmpty ? "" : ", " + command.description)
                            + (command.kind == .terminal ? ", opens in the terminal" : ""))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// "/name": with nothing typed in its row's weight; with a query, the characters that matched in the primary ink
    /// and semibold, and the rest of the name quieter, as the `@` list marks its matches.
    static func name(_ name: String, matched: [Int], selected: Bool = false, quiet unusable: Bool = false) -> AttributedString {
        let plain: Color = selected ? .white : .primary
        let quiet: Color = selected ? .white.opacity(0.75) : ChatInk.secondary
        var text = AttributedString("/" + name)
        text.font = .system(size: 13, weight: .medium)
        text.foregroundColor = unusable ? quiet : plain
        guard !matched.isEmpty else { return text }
        text = AttributedString("/")
        text.font = .system(size: 13, weight: .medium)
        text.foregroundColor = quiet
        let marked = Set(matched)
        for (place, character) in name.enumerated() {
            var piece = AttributedString(String(character))
            piece.font = .system(size: 13, weight: marked.contains(place) ? .semibold : .medium)
            piece.foregroundColor = marked.contains(place) ? plain : quiet
            text += piece
        }
        return text
    }
}

/// A group's title in a popover over the composer, with what it holds on the right.
struct ChatPopoverHeader: View {
    let title: String
    var note = ""

    var body: some View {
        HStack {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(ChatInk.secondary)
            Spacer(minLength: 8)
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(1) }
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
                        .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                    Text(hint.what)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.caption).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, 12).frame(height: 30)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The card of a popover over the composer, lifted off the conversation as the composer is (`ChatLift`).
    func chatPopoverCard() -> some View { chatLifted(radius: ChatRadius.card) }
}
