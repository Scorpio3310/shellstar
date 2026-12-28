import AppKit
import SwiftUI

// What Undo a Turn shows: the card a turn ends with, the sheet "Undo This Turn?", the line under a message that told
// the harness, the line over the composer of a folder without Undo, and the row in Settings.

/// The card a turn ends with: what it changed, and what can be done with that. One file is named on the first line, and
/// has no line of its own under it. `extra` are more buttons after Undo and Review, which go into the menu with Undo where
/// the column is narrow; `check` is a line of its own at the foot, set off by a divider.
struct ChatTurnCard<Extra: View, Check: View>: View {
    let changes: ChatTurnChanges
    let folder: String
    var open = false
    /// The changes read for the files whose harness did not say them.
    var read: [UndoPath: DiffModel] = [:]
    let toggle: () -> Void
    let undo: () -> Void
    let redo: () -> Void
    /// Nil when there is nothing to review.
    var review: (() -> Void)?
    /// What the buttons of `extra` say, for the room they take.
    var extras: [String] = []
    @ViewBuilder var extra: Extra
    @ViewBuilder var check: Check
    @Environment(\.chatType) private var type
    @State private var width: CGFloat?

    /// The one file, for the line itself. Not where there may be more: the line says how many are known then.
    private var one: ChatTurnChanges.Row? { changes.rows.count == 1 && changes.more == 0 && changes.undo != .partly && (changes.least.isEmpty || changes.undo == .undone) ? changes.rows[0] : nil }
    private func shown(_ row: ChatTurnChanges.Row) -> String { row.diff.map { ChatToolWords.short($0.path, folder: folder) } ?? row.path }

    /// What the first line has room for.
    struct Room: Equatable {
        /// The sum of the counts shows.
        var counts = true
        /// Undo and `extra` are in a menu.
        var menu = false
        /// A single file is named on the line, and not under it.
        var named = false
    }
    /// The first line in a card as wide as `width`. In a narrow column the sum of the counts gives way first, as each file has
    /// its own below, and only then Undo and the rest, into a menu. Review stays. A single file goes under the line when its
    /// name has no room beside the buttons.
    ///
    /// Worked out from the card's measured width, which nothing in the card changes, and not left to `ViewThatFits`, which
    /// chooses anew each time the column's lazy stack measures the card.
    func room(_ width: CGFloat?) -> Room {
        guard let width else { return Room(named: one != nil) }
        func wide(_ text: String, _ font: NSFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
        let step = NSFont.systemFont(ofSize: type.step), gap: CGFloat = 8
        // The mark, the chevron, and what stands between the words and the buttons.
        let fixed = ChatStep.mark + gap + gap + 10 + gap + 4 + gap + (changes.slow ? 16 + gap : 0)
        let counted = changes.counts ? [changes.added > 0 || changes.removed == 0 ? "+" + ChatCounts.words(changes.added) : nil, changes.removed > 0 ? "−" + ChatCounts.words(changes.removed) : nil].compactMap(\.self) : []
        let counts = changes.added + changes.removed > 0 ? counted.reduce(gap) { $0 + wide($1, .monospacedDigitSystemFont(ofSize: type.step, weight: .regular)) + 5 } : 0
        func buttons(_ titles: [String]) -> CGFloat { titles.reduce(0) { $0 + wide($1, .systemFont(ofSize: NSFont.smallSystemFontSize)) + 23 + gap } }
        let reviews = review != nil && changes.undo != .undone ? ["Review"] : [], undoes = changes.undo == .none ? [] : [changes.undo == .preparing ? ChatTurnChanges.prepares : changes.undo == .can ? "Undo" : "Redo"]
        let all = buttons(reviews + undoes + (changes.undo == .undone ? [] : extras)), short = buttons(reviews) + 34 + gap + (changes.undo == .preparing ? 16 + gap : 0)
        let bold = NSFont.systemFont(ofSize: type.step, weight: .medium), left = width - 24 - fixed
        if let one {
            let badge = one.badge.map { wide($0, .preferredFont(forTextStyle: .caption1)) + 14 + gap } ?? 0
            // A long path is cut in its middle before a button gives way, to as little as this.
            let name = wide(changes.undo == .undone ? "Undone" : "Changed", bold) + gap + min(130, wide(shown(one), .monospacedSystemFont(ofSize: type.code - 0.5, weight: .regular))) + badge
            if name + counts + all <= left { return Room(named: true) }
            if name + all <= left { return Room(counts: false, named: true) }
            if name + short <= left { return Room(counts: false, menu: true, named: true) }
        }
        let heading = wide(changes.heading, bold)
        if heading + counts + all <= left { return Room() }
        if heading + all <= left { return Room(counts: false) }
        return Room(counts: heading + counts + short <= left, menu: true)
    }

    var body: some View {
        // The cards of a column are all as wide: one that comes in is right from its first moment, by the one before it.
        let room = room(width ?? ChatTurnCardWidth.last), named = room.named ? one : nil
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                top(counts: room.counts, menu: room.menu, naming: named)
                if named == nil || changes.foot != nil {
                    VStack(alignment: .leading, spacing: 4) {
                        if named == nil { ForEach(changes.rows) { line($0) } }
                        if changes.more > 0 { Text("And " + ChatCounts.words(changes.more) + " more").foregroundStyle(ChatInk.secondary) }
                        if let foot = changes.foot {
                            Text(foot).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                        }
                    }
                    .padding(.leading, ChatStep.indent)
                    .opacity(changes.undo == .undone ? 0.5 : 1)
                }
                if let trouble = changes.trouble { ChatUndoTrouble(words: trouble).padding(.leading, ChatStep.indent) }
                if open {
                    ForEach(changes.rows) { row in
                        if let diff = row.kept.flatMap({ read[$0] }) ?? row.diff { ChatDiffView(diff: diff, path: true, folder: folder) }
                    }
                }
            }
            .padding(12)
            check
        }
        .font(type.stepFont)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0; ChatTurnCardWidth.last = $0 }
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
    }

    private func line(_ row: ChatTurnChanges.Row) -> some View {
        HStack {
            ChatPathLink(path: row.diff?.path ?? row.path, shown: shown(row))
                .font(type.codeFont).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
            if let badge = row.badge { ChatFileBadge(words: badge) }
            Spacer(minLength: 8)
            // A new file with nothing in it, or a change of who may run it, has no lines to count.
            if let added = row.added, let removed = row.removed, added + removed > 0 { ChatCounts(added: added, removed: removed) }
        }
    }
    private func top(counts: Bool, menu: Bool, naming one: ChatTurnChanges.Row?) -> some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(systemName: "plusminus").foregroundStyle(ChatInk.secondary).frame(width: ChatStep.mark).accessibilityHidden(true)
                    if let one {
                        Text(changes.undo == .undone ? "Undone" : "Changed").fontWeight(.medium).fixedSize()
                        // A long path gives way before the buttons do.
                        Text(shown(one)).font(type.outputFont).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
                            .opacity(changes.undo == .undone ? 0.5 : 1)
                    } else {
                        Text(changes.heading).fontWeight(.medium).lineLimit(menu ? 2 : 1).multilineTextAlignment(.leading)
                            .help(changes.undo == .undone ? "" : changes.least.joined(separator: " "))
                    }
                    if counts, changes.counts, changes.added + changes.removed > 0 {
                        ChatCounts(added: changes.added, removed: changes.removed)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Hides the changes" : "Shows the changes")
            if let badge = one?.badge { ChatFileBadge(words: badge).fixedSize() }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                if changes.slow { ProgressView().controlSize(.mini).accessibilityLabel("At work") }
                if menu {
                    // Without room for the words they are the mark's.
                    if changes.undo == .preparing { ProgressView().controlSize(.mini).help(ChatTurnChanges.prepares).accessibilityLabel(ChatTurnChanges.prepares) }
                    reviewing
                    if changes.undo != .preparing || !extras.isEmpty {
                        Menu {
                            if changes.undo != .preparing { undoing }
                            extra
                        } label: {
                            Label("More", systemImage: "ellipsis").labelStyle(.iconOnly)
                        }
                        .menuIndicator(.hidden)
                    }
                } else {
                    undoing
                    reviewing
                    if changes.undo != .undone { extra }
                }
            }
            .controlSize(.small).fixedSize()
        }
    }
    @ViewBuilder private var undoing: some View {
        switch changes.undo {
        case .none: EmptyView()
        // No button that is only grey: it says what it waits for.
        case .preparing: Text(ChatTurnChanges.prepares).foregroundStyle(ChatInk.secondary).help("The files as they are after this turn are still being copied")
        case .can: Button("Undo", action: undo).disabled(changes.blocked != nil).help(help ?? "Put the files this turn changed back as they were before it")
        case .undone, .partly: Button("Redo", action: redo).disabled(changes.blocked != nil).help(help ?? "Put this turn’s changes back")
        }
    }
    private var help: String? { changes.blocked.flatMap { $0.isEmpty ? nil : $0 } }
    @ViewBuilder private var reviewing: some View {
        if let review, changes.undo != .undone {
            Button("Review", action: review).help("Read what the chat changed, and take back what you don’t want")
        }
    }
}

/// How wide the card was that was measured last.
@MainActor enum ChatTurnCardWidth { static var last: CGFloat? }

/// What went wrong with an undo.
struct ChatUndoTrouble: View {
    let words: String

    var body: some View {
        Label { Text(words).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
    }
}

/// "Undo This Turn?": asked when it is not sure whose changes all of the files are. It stays open to say what could not
/// be put back.
struct ChatUndoSheet: View {
    let ask: ChatUndoAsk
    let project: String
    let harness: String
    var working = false
    var slow = false
    let undo: (Set<UndoPath>) -> Void
    let close: () -> Void
    @State private var ticked: Set<UndoPath>

    init(ask: ChatUndoAsk, project: String, harness: String, working: Bool = false, slow: Bool = false, undo: @escaping (Set<UndoPath>) -> Void, close: @escaping () -> Void) {
        self.ask = ask
        self.project = project
        self.harness = harness
        self.working = working
        self.slow = slow
        self.undo = undo
        self.close = close
        _ticked = State(initialValue: ask.plan.ticked)
    }

    /// Some of it was done: nothing is left to ask.
    private var over: Bool { ask.done > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Undo This Turn?").font(.title2.bold())
                Spacer()
                Text(project).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .padding([.top, .horizontal], 18)
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(maxHeight: 460)
            Divider()
            HStack(spacing: 8) {
                Spacer()
                if slow { ProgressView().controlSize(.small).accessibilityLabel("At work") }
                if over {
                    Button("Done", action: close).buttonStyle(.borderedProminent).closesSheet(close)
                } else {
                    Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(working)
                    Button("Undo") { undo(ticked) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(working || ticked.isEmpty)
                }
            }
            .padding(16)
        }
        .frame(width: 540)
        .interactiveDismissDisabled(working)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !over { quiet(ask.intro(ticked.count, harness: harness)) }
            if let trouble = ask.trouble { ChatUndoTrouble(words: trouble).font(.callout) }
            if !over {
                let said = ask.plan.files(.said), unsaid = ask.plan.files(.unsaid), since = ask.plan.files(.since)
                if said.count + unsaid.count > Self.few { every(Set((said + unsaid).map(\.path))) }
                if !said.isEmpty { box(said) }
                if !unsaid.isEmpty { group("Changed without \(harness) saying so", company, unsaid) }
                if !since.isEmpty { group("Changed again since", AttributedString("These stay as they are."), since) }
                quiet(ask.stays)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
    }
    /// So many files are ticked one by one soon enough.
    private static let few = 10
    /// One box for all that can go back, also the files that are not drawn. Neither on nor off while only some are ticked:
    /// pressed then, it ticks the rest.
    private func every(_ files: Set<UndoPath>) -> some View {
        func all(_ on: Bool) { if on { ticked.formUnion(files) } else { ticked.subtract(files) } }
        let some = Binding(get: { !ticked.isDisjoint(with: files) }, set: all), whole = Binding(get: { ticked.isSuperset(of: files) }, set: all)
        return Toggle(sources: [some, whole], isOn: \.self) { Text("All \(ChatCounts.words(files.count)) files").font(.callout).padding(.leading, 2) }
            .toggleStyle(.checkbox).controlSize(.small).disabled(working)
            .keyboardShortcut("a").help("Tick all files, or none (⌘A)")
            .padding(.horizontal, 10)
    }
    /// The names of the other chats in italics.
    private var company: AttributedString {
        var words = AttributedString(ask.company)
        for name in ask.plan.turn.others { if let range = words.range(of: name) { words[range].inlinePresentationIntent = .emphasized } }
        return words
    }
    private func quiet(_ words: String) -> some View {
        Text(words).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func group(_ title: String, _ detail: AttributedString, _ files: [UndoFile]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let name = Text(title).fontWeight(.medium), more = Text(detail).font(.callout).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { name; more }.lineLimit(1)
                VStack(alignment: .leading, spacing: 2) { name; more.fixedSize(horizontal: false, vertical: true) }
            }
            box(files)
        }
    }
    /// Only a list so long that it has to be scrolled anyway builds no more than what shows of it.
    private func box(_ files: [UndoFile]) -> some View {
        Group {
            if files.count > 40 {
                LongRows(items: files, id: { "\($0.id)" }, guess: { _ in 28 }) { file in
                    VStack(alignment: .leading, spacing: 0) {
                        if file.id != files.first?.id { Divider().padding(.leading, 34) }
                        row(file)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) { rows(files) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    private func rows(_ files: [UndoFile]) -> some View {
        ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
            if index > 0 { Divider().padding(.leading, 34) }
            row(file)
        }
    }
    private func row(_ file: UndoFile) -> some View {
        HStack(spacing: 8) {
            if file.group == .since {
                Image(systemName: "minus").foregroundStyle(.tertiary).frame(width: 14).accessibilityHidden(true)
            } else {
                Toggle(file.shown, isOn: Binding(get: { ticked.contains(file.path) }, set: { tick(file, $0) })).toggleStyle(.checkbox).labelsHidden().controlSize(.small)
                    .disabled(working)
            }
            Text(file.shown).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle).help(file.shown)
            if file.kind != .changed { ChatFileBadge(words: file.kind == .new ? "New" : "Deleted") }
            Spacer(minLength: 8)
            if let added = file.added, let removed = file.removed, added + removed > 0 { ChatCounts(added: added, removed: removed).font(.callout) }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .opacity(file.group == .since ? 0.55 : 1)
        .accessibilityElement(children: .combine)
    }
    /// A file and the ones that can only go with it.
    private func tick(_ file: UndoFile, _ on: Bool) {
        let all = [file.path] + file.tied
        if on { ticked.formUnion(all) } else { ticked.subtract(all) }
    }
}

/// The quiet line under a message with which the harness was told of files that were undone or redone.
struct ChatUndoTold: View {
    /// One line each, as `ChatUndo.parted` gives them.
    let notes: [String]
    @Environment(\.chatType) private var type

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .trailing, spacing: 4) {
                ForEach(notes, id: \.self) { note in
                    Label { Text(note) } icon: { Image(systemName: "arrow.uturn.backward").imageScale(.small) }
                }
            }
            .font(type.metaFont).foregroundStyle(ChatInk.secondary).lineLimit(2).multilineTextAlignment(.trailing)
            .padding(.top, 2)
            .help("The message told the harness of this, so that it reads those files again")
        }
    }
}

/// Said once in a chat whose folder has no Undo.
struct ChatUndoOff: View {
    let reason: UndoReason
    let close: () -> Void

    var body: some View {
        ChatBanner(symbol: "arrow.uturn.backward", title: "Undo is off in this folder", text: reason.words, close: close)
    }
}

/// The row under Undo in the Chats pane of Settings: whether copies are kept, how much they take, and the way to be rid of
/// them.
struct UndoCopiesLine: View {
    let text: SettingText
    @Binding var keeps: Bool
    /// Nil until it is known.
    var size: Int64?
    var delete: () -> Void
    @State private var asking = false

    static let question = "Delete the copies kept for Undo?"
    static let message = "Turns so far can’t be undone after this. Your files stay as they are."

    static func detail(_ words: String, _ size: Int64?) -> String {
        size.map { words + ($0 == 0 ? "" : " " + UndoReason.size($0) + " now.") } ?? words
    }

    var body: some View {
        SettingLine(text: SettingText(id: text.id, pane: text.pane, section: text.section, title: text.title, detail: Self.detail(text.detail, size), help: text.help, keywords: text.keywords)) {
            HStack(spacing: 12) {
                // Without copies there is nothing to delete, and the line has the room.
                if size ?? 0 > 0 { Button("Delete Copies…") { asking = true } }
                Toggle(text.title, isOn: $keeps).labelsHidden()
            }
        }
        .alert(Self.question, isPresented: $asking) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.message)
        }
    }

    /// The row's words, for the catalog.
    nonisolated static let words = SettingText(id: "undo-copies", pane: .chats, section: "Undo", title: "Keep Copies for Undo",
                                   detail: "Keeps the files each turn changed for 7 days, so it can be undone.",
                                   help: "Before each message in the Chat view, and at the end of each turn, \(appName) keeps a copy of what changed in the project, on this Mac and for your account only, and in no backup. Files that git ignores, files whose names say that they hold secrets, such as .env, and files over 20 MB are never copied. Copies go after 7 days, or sooner when they take more than 5 GB together.",
                                   keywords: ["undo", "redo", "revert", "restore", "copies", "snapshot", "checkpoint", "disk", "delete"])
}
