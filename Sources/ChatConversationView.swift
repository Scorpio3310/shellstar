import SwiftUI
import AppKit

/// How wide the reading column is at most, how far it keeps from the window's edges, and its colours, each for a light
/// and a dark window.
enum ChatColumn {
    static let width: CGFloat = 680
    static let margin: CGFloat = 24
    /// The room over the first row.
    static let over: CGFloat = 20
    /// And under the last one: with Aster on, as much as it stands over the composer's edge, whatever it does and also while it
    /// hides. So it never stands over words, and the text never moves for it. The dock begins 4 points over its first card.
    static func under(aster: AsterSize?) -> CGFloat { aster.map { $0.box.height - 4 } ?? 12 }

    /// `contrast`: the colours with Increase Contrast on, where they differ.
    static func tone(_ light: NSColor, _ dark: NSColor, contrast: (light: NSColor, dark: NSColor)? = nil) -> Color {
        Color(nsColor: shade(light, dark, contrast: contrast))
    }
    static func shade(_ light: NSColor, _ dark: NSColor, contrast: (light: NSColor, dark: NSColor)? = nil) -> NSColor {
        NSColor(name: nil) {
            #if TESTING
            if strong, let contrast { return $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? contrast.dark : contrast.light }
            #endif
            return switch $0.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: dark
            case .accessibilityHighContrastDarkAqua: contrast?.dark ?? dark
            case .accessibilityHighContrastAqua: contrast?.light ?? light
            default: light
            }
        }
    }
    #if TESTING
    /// The colours of Increase Contrast, for a check and a picture: macOS hands out its appearances only while the
    /// setting is on.
    nonisolated(unsafe) static var strong = ProcessInfo.processInfo.environment["SHELLSTAR_RENDER_CONTRAST"] != nil
    #endif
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
    static var lineColor: NSColor { shade(grey(0, 0.11), grey(1, 0.11), contrast: (grey(0, 0.5), grey(1, 0.55))) }
    /// The bar beside a quote and beside thinking.
    static let bar = Color(nsColor: barColor)
    static var barColor: NSColor { shade(grey(0, 0.16), grey(1, 0.2), contrast: (grey(0, 0.5), grey(1, 0.55))) }
    /// Around a bubble, which only Increase Contrast draws.
    static let edge = tone(.clear, .clear, contrast: (grey(0, 0.5), grey(1, 0.55)))
    /// The ground of inline code and of a command.
    static let well = tone(grey(0, 0.055), grey(1, 0.09))
    static var wellColor: NSColor { shade(grey(0, 0.055), grey(1, 0.09)) }
    /// The ground of output and of a diff, set into a card.
    static let inset = tone(rgb(0xF4F4F5), grey(1, 0.05))
    static let bubble = tone(rgb(0xECECEF), rgb(0x333336))
    static let addedColor = shade(rgb(0x196F2A), rgb(0x52CF6B)), added = Color(nsColor: addedColor)
    static let removedColor = shade(rgb(0xB51C21), rgb(0xFC746D)), removed = Color(nsColor: removedColor)
    static let addedGroundColor = shade(rgb(0x30C047, 0.13), rgb(0x30C047, 0.17)), addedGround = Color(nsColor: addedGroundColor)
    static let removedGroundColor = shade(rgb(0xFC2125, 0.11), rgb(0xFC2B2D, 0.18)), removedGround = Color(nsColor: removedGroundColor)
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
    /// Keeps the column at its end, until the person scrolls away from it.
    @State private var scroll: ChatScroll
    /// The turn whose end the person has had in view, once it was over.
    @State private var ended: String?
    /// The turn the pointer is over, whose reply's actions show; and a count that lets a move to the next block keep
    /// them, so that they do not flicker in the room between blocks.
    @State private var hovered: String?
    @State private var hovers = 0
    /// Where the conversation ends in the window's content (see `chatFoot`).
    @State private var foot: CGFloat?

    init(state: PickerState, chat: OpenChat, conversation: ChatSessionController) {
        self.state = state
        self.chat = chat
        self.conversation = conversation
        _scroll = State(initialValue: ChatScroll(rows: conversation.rows))
    }

    var body: some View {
        let pinnedPlan = conversation.pinnedPlan
        let shown = shown(without: pinnedPlan?.id), placed = shown.placed, blocks = placed.map(\.block)
        let (looking, matches, chosen, found) = (conversation.find.looking, shown.matches, shown.chosen, shown.found), folds = conversation.folds
        // The newest reply's actions always show; the others' while the pointer is over their turn.
        let newest = placed.last { if case .footer = $0.block { true } else { false } }?.turn
        let changed = Self.changed(placed)
        // While an earlier message is written again, it is marked, and what sending it takes back is dimmed.
        let edited = conversation.editing.flatMap { conversation.target(of: $0)?.item.id }
        let going = edited.flatMap { id in placed.firstIndex { $0.id == id } }.map { Set(placed[$0...].map(\.id)) } ?? []
        // Where the turns from before this start of the app end.
        let seam = conversation.seam.flatMap { turn in placed.last { $0.turn == turn }?.id }
        let opens = ChatDock.opens(conversation, empty: blocks.isEmpty)
        // Where a turn ends that was kept out of something.
        let keptOut = conversation.keptOut, kept = keptOut.isEmpty ? [:]
            : Dictionary(keptOut.keys.compactMap { turn in placed.last { $0.turn == turn }.map { ($0.id, turn) } }) { $1 }
        let next = shown.lined ? Self.next(placed, in: conversation.openTurn) : nil
        let rows = conversation.rows
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if blocks.isEmpty, !conversation.loaded { reading }
                // Each block has its own room over it (see `ChatRhythm`). Not a `LazyVStack`: see ChatRows.swift.
                ChatRows(heights: rows.heights) { ForEach(rows.rows(of: placed, type: .beside(terminal: state.terminals.fontSize))) { row in
                    let entry = row.entry
                    VStack(alignment: .leading, spacing: 14) {
                        block(entry, folds: folds, newest: newest, next: next, found: found, changed: changed)
                            .environment(\.chatFindMark, ChatFinding.mark(entry.id, query: looking, chosen: chosen))
                            .environment(\.chatEditing, edited)
                            .opacity(going.contains(entry.id) && entry.id != edited ? 0.4 : 1)
                            .onHover { inside in hover(entry.turn, inside) }
                        if let turn = kept[entry.id], let places = keptOut[turn] { FenceKeptOut(refusals: places) }
                        if entry.id == seam { ChatSeam(text: "Earlier, from the last session") }
                    }
                    .padding(.top, entry.above)
                    .layoutValue(key: ChatRowPlace.self, value: ChatRowPlace(id: entry.id, place: row.place))
                } }
                // Under the words that come: what the turn does and how long it has taken (see ChatTurnMeter.swift). A finished turn's figures are in its reply's row.
                if shown.lined {
                    ChatPhaseLine(state: state, chat: chat, conversation: conversation, thought: shown.thought)
                        .padding(.top, ChatRhythm.live(after: blocks.last)).id("progress")
                }
                // Where a chat without a project went on, at its end.
                GoneOnLine(state: state, chat: chat).id("went")
                if conversation.fromSearch, conversation.phase == .resting, !blocks.isEmpty, state.available(chat.folder) { ChatRestingLine(harness: chat.harness.name).padding(.top, 14) }
            }
            .chatColumn(rows.heights, under: ChatColumn.under(aster: state.aster ? state.asterSize : nil))
            .environment(\.chatScroll, scroll)
            .background(ChatScrollWatch(scroll: scroll))
        }
        // A short conversation starts at the top; a long one opens at its end, and stays there as it grows, as a card
        // comes and goes, as the window narrows and as the composer under it grows, unless the person has scrolled up to
        // read: then a button takes it to the latest. Scrolled back to the end, it keeps to it again. A message the
        // person sends brings it back to the end. See `ChatScroll`.
        .defaultScrollAnchor(.top, for: .alignment)
        // What the column is inset by changes with the bars over the composer, and AppKit says nothing of it.
        .onScrollGeometryChange(for: EdgeInsets.self, of: \.contentInsets) { _, _ in scroll.settle() }
        // The turns read from the records come after the column has appeared, all at once. A later turn follows the end
        // only where the column keeps to it: one that begins by itself, as a queued message's at a turn's end, leaves the
        // person where they read.
        .onChange(of: conversation.turns.count) { before, _ in if before == 0 { open() } }
        .onAppear { open() }
        // What asks the person is never pushed out of view, and the bell and the chat's row lead to it.
        .onChange(of: conversation.question, initial: true) { _, row in scroll.asks(row, above: placed.first { $0.id == row }?.above ?? 0) }
        .onChange(of: conversation.leads) { scroll.toQuestion() }
        // A message the person sent, from the composer or with Send Now: to the end, wherever they had scrolled.
        .onChange(of: conversation.sends) { scroll.toEnd() }
        // The chosen match comes into view, in the middle of the column; the column lets go of its end for it.
        .onChange(of: Target(match: chosen, step: shown.step?.id)) {
            // A chat that a search opened goes to the match at its place, not to the first (see `go`).
            guard let chosen, conversation.sought == nil else { return }
            // The work that opened for the match stays open.
            if let found, !folds.watched.contains(found) { conversation.folds.unfold(found) }
            reveal(chosen, shown.step, live: found.map(folds.watched.contains) ?? false)
        }
        .onChange(of: conversation.find.shown) { scroll.bar() }
        // What opened by itself in a turn stays open while the person may be reading it: until they send a message, or
        // open the chat again.
        .onChange(of: conversation.openTurn, initial: true) { _, open in
            if let open { conversation.folds.watch(open) }
        }
        .onChange(of: conversation.sends) { conversation.folds.settle(but: conversation.openTurn) }
        // A queued message that goes by itself is their next one too, unless they have scrolled up to read what is before
        // it. A turn that the harness begins without a message is none.
        .onChange(of: ChatFolds.newest(conversation.turns)) { _, message in
            if message != nil, scroll.pinned { conversation.folds.settle(but: conversation.openTurn) }
        }
        .onAppear { conversation.folds.settle(but: conversation.openTurn) }
        .onChange(of: scroll.pinned && conversation.transcript.openTurn == nil ? conversation.turns.last?.id : nil, initial: true) { _, turn in
            if let turn, scroll.pinned { ended = turn }
        }
        // Opened from a search inside the chats: to where the words were said, once the turns are there.
        .onChange(of: blocks.isEmpty ? nil : conversation.sought, initial: true) { _, spot in
            if let spot { go(to: spot, matches: matches) }
        }
        .scrollContentBackground(.hidden)
        // Scrolled up to read, over the composer and the bars docked on it: the way back to the latest.
        .overlay(alignment: .bottom) {
            ChatLatestPlace(scroll: scroll, below: below)
        }
        // The conversation stops cleanly at the toolbar, as a document's does, instead of showing through its title.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaInset(edge: .top, spacing: 0) {
            if conversation.find.shown {
                ChatFindBar(conversation: conversation, matches: matches)
                    .frame(maxWidth: ChatColumn.width)
                    .padding(.horizontal, ChatColumn.margin).padding(.top, 8).padding(.bottom, 4)
                    .frame(maxWidth: .infinity)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !opens {
                ChatDock(state: state, chat: chat, conversation: conversation, opens: false, aster: AsterPlace(state: state, chat: chat, conversation: conversation, scroll: scroll))
                // The docked bars and the composer keep to the conversation's column: one edge on each side for all.
                .frame(maxWidth: ChatColumn.width)
                // Over the column and under the dock with its shadow: what Aster stands before while words pass there.
                .background(alignment: .topTrailing) {
                    if state.aster { AsterGroundFigure(ground: scroll.ground, size: state.asterSize).offset(x: -AsterPlace.end, y: -state.asterSize.box.height).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .padding(.horizontal, ChatColumn.margin).padding(.top, 4).padding(.bottom, 14)
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    // The column's text goes under the composer, and fades out before it.
                    LinearGradient(colors: [ChatColumn.page.opacity(0), ChatColumn.page], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25))
                }
            }
        }
        // Before the first message the same stands at the top, where the project's page has it.
        .overlay(alignment: .top) {
            if opens {
                ChatDock(state: state, chat: chat, conversation: conversation, opens: true)
                    .frame(maxWidth: ChatColumn.width)
                    .padding(.horizontal, ChatColumn.margin).padding(.top, ProjectPage.least)
            }
        }
        .animation(ChatMotion.snappy, value: conversation.find.shown)
        .background(ChatColumn.page)
        .dropDestination(for: URL.self) { urls, _ in
            _ = chat.drop(urls)
        }
        .environment(\.chatLinks, links)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { foot = $0 }
        .environment(\.chatFoot, foot)
        .coordinateSpace(.named(AsterPlace.chat))
        .modifier(AsterRoom(state: state))
        // ⌘+, ⌘− and ⌘0 are of both views of a chat.
        .environment(\.chatType, .beside(terminal: state.terminals.fontSize))
    }

    /// A row's block. `newest`: the turn of the newest reply, `next` the block that the next steps go into, `found` the turn
    /// that find's match is in, and `changed` the one of the newest card of changes.
    private func block(_ entry: ChatBlock.Placed, folds: ChatFolds, newest: String?, next: String?, found: String?, changed: String?) -> ChatBlockView {
        ChatBlockView(state: state, chat: chat, conversation: conversation, block: entry.block,
                      shown: entry.turn == hovered || entry.turn == newest,
                      live: folds.watched.contains(entry.turn), going: entry.id == next, headed: entry.headed,
                      unfolded: entry.turn == found || folds.shows(ChatWork.id(entry.turn), standard: false),
                      last: entry.turn == changed)
    }

    /// The chat has come into the window, or its turns from the records have: it shows what was asked last and the answer
    /// from its first word. One that asks shows the question, one at work and one whose last turn went wrong their end. An
    /// open chat never moves by itself.
    private func open() {
        // One that a search opened goes to where the words were said, once its turns are there.
        guard conversation.sought == nil else { return }
        let placed = shown(without: conversation.pinnedPlan?.id).placed
        if let row = conversation.question {
            scroll.asks(row, above: placed.first { $0.id == row }?.above ?? 0)
            return scroll.toQuestion()
        }
        guard conversation.transcript.openTurn == nil, let start = ChatBelow.start(placed, of: conversation.turns.last),
              let first = placed.first(where: { $0.id == start }) else { return scroll.toEnd() }
        ended = nil
        scroll.open(at: start, above: first.above)
    }
    /// What the button to the latest says of the column's end.
    private var below: ChatBelow {
        let last = conversation.turns.last
        return ChatBelow.of(last, running: conversation.transcript.openTurn != nil, asks: [.waitingApproval, .waitingQuestion].contains(conversation.status),
                            seen: last?.id == conversation.restoredTurn ? last?.id : ended)
    }

    /// Where find goes: a match, and the step it is in. The first match of other words can have the same number in the same group.
    private struct Target: Equatable {
        var match: ChatFindMatch?
        var step: String?
    }
    /// What the column shows now.
    private struct Shown {
        var placed: [ChatBlock.Placed]
        /// Under the column a line says what goes on, but for while a card asks. A thought that comes in is that line's.
        var lined: Bool
        var thought: (id: String, thinking: ChatThinking)?
        /// What find found, the chosen one, and the turn it is in, whose work is open for it.
        var matches: [ChatFindMatch] = []
        var chosen: ChatFindMatch?
        var found: String?
        /// The step whose row has the chosen match, and its group.
        var step: (id: String, group: [ChatItem])?
    }
    /// The block that the next steps of the turn that runs go into: its last, but for a warning or a plan that stands under the steps.
    /// Nil while a card asks: no line at the turn's foot says then what goes on, and the steps that run have their rows.
    static func next(_ placed: [ChatBlock.Placed], in turn: String?) -> String? {
        placed.last { switch $0.block { case .notice, .plan: false; default: true } }.flatMap { $0.turn == turn ? $0.id : nil }
    }
    /// The turn with the newest card of changes.
    static func changed(_ placed: [ChatBlock.Placed]) -> String? { placed.last { if case .changes = $0.block { true } else { false } }?.turn }
    /// `plan`: the plan of steps that shows over the composer, which is not shown in the column too.
    private func shown(without plan: String?) -> Shown {
        let undoable = conversation.undo.carded, checked = conversation.checker.map { Set($0.runs.keys) } ?? []
        func column(_ work: (String) -> ChatWork.Shown) -> [ChatBlock.Placed] {
            let made = ChatBlock.placed(conversation.said, folder: conversation.folder, reverted: conversation.reverted,
                                         undoable: undoable, checked: checked, emptied: conversation.emptied, kept: conversation.blocks, work: work)
            var all = ChatBlock.ending(made.filter { $0.id != plan }, phase: conversation.phase, setup: conversation.setup,
                                        unfollowed: conversation.unfollowed)
            ChatRhythm.settle(&all)
            return all
        }
        var shown = Shown(placed: [], lined: conversation.running && conversation.turnBegan != nil
                          && ![.waitingApproval, .waitingQuestion].contains(conversation.status))
        // Find looks through all that was said, folded or not.
        if let looking = conversation.find.looking {
            let every = column { _ in .whole }
            shown.matches = ChatFinding.matches(every.map(\.block), looking, folder: conversation.folder, kept: conversation.found)
            shown.chosen = shown.matches.isEmpty ? nil : shown.matches[min(conversation.find.current, shown.matches.count - 1)]
            let entry = shown.chosen.flatMap { match in every.first { $0.id == match.block } }
            shown.found = entry?.turn
            if let chosen = shown.chosen, case .tools(let items)? = entry?.block {
                shown.step = ChatRuns.found(chosen.index, looking, in: items, folder: conversation.folder).map { ($0, items) }
            }
        }
        let folds = conversation.folds
        shown.placed = column { turn in
            if folds.watched.contains(turn) { return .whole }
            return turn == shown.found || folds.shows(ChatWork.id(turn), standard: false) ? .opened : .folded
        }
        // One that is over stays with it until it is known what comes after: with a step it has no line of its own.
        if shown.lined, case .thinking(let item, let thinking)? = shown.placed.last?.block {
            shown.thought = (item.id, thinking)
            shown.placed.removeLast()
        }
        return shown
    }

    /// Find's match comes into view, with the line of several steps open that it is in. That stays open.
    private func reveal(_ match: ChatFindMatch, _ step: (id: String, group: [ChatItem])?, live: Bool) {
        guard let step else { return scroll.find(match.block) }
        // An agent's task is in its frame, which opens to all of them.
        if let frame = ChatCrewPart.frame(of: step.id, in: step.group, told: conversation.agents), !conversation.folds.shows(frame, standard: false) { conversation.folds.flip(frame) }
        func look() -> ChatRuns.Look { ChatRuns.Look(conversation, live: live, going: false) }
        if let hides = ChatRuns.hides(step.id, in: step.group, look()) { conversation.folds.run(hides.run, open: true, hides.sort) }
        scroll.find(match.block, part: ChatRuns.place(of: step.id, in: step.group, look()))
    }

    /// Files open in the person's editor; a page of a server on this Mac in the browser beside the chat, where the
    /// browser is on.
    private var links: ChatLinks {
        ChatLinks(folder: conversation.folder, editor: state.editor, local: { [state, chat] url in state.opensLink(url, in: chat) }, attach: { [conversation] url in ChatAdding.add(to: conversation) { await conversation.attach([url]) } })
    }

    /// The pointer went into a turn's block, or out of it. Out of one, the actions stay a moment, in case it goes into
    /// the next block of the same turn.
    private func hover(_ turn: String, _ inside: Bool) {
        hovers += 1
        if inside {
            hovered = turn
            return
        }
        let count = hovers
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            if hovers == count, hovered == turn { hovered = nil }
        }
    }

    /// To where a search found the words, with the find bar's match there, as find goes to a match. Where the place is not
    /// there any more, the chat opens as any other does.
    private func go(to spot: ChatSpot, matches: [ChatFindMatch]) {
        Task { @MainActor in
            // The find bar begins at its first match when its words change.
            await Task.yield()
            conversation.sought = nil
            guard let found = conversation.open(at: spot, matches: matches) else { return open() }
            if let match = found.match { conversation.find.current = match }
            scroll.find(found.block)
        }
    }

    /// The turns from the harness's records are on their way. A new chat's opening stands over the composer (`ChatOpening`).
    private var reading: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Reading the conversation…").foregroundStyle(ChatInk.secondary)
        }
        .frame(maxWidth: .infinity).padding(.top, 120)
        .accessibilityElement(children: .combine)
    }
}

/// Where the button to the latest stands. While the person is asked and the question is out of view, it is the way to that.
/// A view of its own, so that the column is not made anew when it comes or goes.
struct ChatLatestPlace: View {
    let scroll: ChatScroll
    let below: ChatBelow

    var body: some View {
        let away = [.above, .below].contains(scroll.standing)
        ZStack {
            if away || !scroll.pinned {
                // With the question before their eyes nothing at the end waits for them.
                ChatLatestButton(below: away ? .waiting : scroll.standing == .inView ? .plain : below, up: scroll.standing == .above) {
                    if away { scroll.toQuestion() } else { scroll.toEnd() }
                }
                // Aster's small ones make room for it.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(AsterPlace.chat)).maxX.rounded(.up) } action: { scroll.ground.button = $0 }
                .onDisappear { scroll.ground.button = nil }
                .padding(.bottom, 10)
                .transition(ChatMotion.chip(reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
            }
        }
        .animation(ChatMotion.snappy, value: away || !scroll.pinned)
    }
}

/// The button over the composer while the person is away from the column's end: back to the latest. When something there
/// is for them, a card that waits or the end of a turn, it says so. Lifted off the page as the composer is (`ChatLift`).
struct ChatLatestButton: View {
    var below = ChatBelow.plain
    /// What it goes to is above what shows.
    var up = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.chatType) private var type

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let words = below.words {
                    Image(systemName: below.symbol).imageScale(.small).foregroundStyle(below.ink)
                    Text(words).foregroundStyle(.primary)
                }
                Image(systemName: up ? "arrow.up" : "arrow.down").font(.system(size: below == .plain ? 13 : 11, weight: .semibold)).foregroundStyle(ChatInk.secondary)
            }
            .font(type.stepFont.weight(.medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, below == .plain ? 0 : 12)
            .frame(minWidth: 30, minHeight: 30)
            .background(ChatLift.ground, in: Capsule())
            .overlay(Capsule().strokeBorder(ChatLift.edge, lineWidth: scheme == .dark ? 0.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.12), radius: scheme == .dark ? 12 : 8, y: scheme == .dark ? 4 : 2)
        .help(below == .waiting ? "Go to what it asks" : "Jump to the latest")
        .accessibilityLabel(below == .waiting ? Self.asks : Self.words)
        .accessibilityValue((below.words ?? "") + (below == .waiting ? up ? ", above" : ", below" : ""))
        .animation(ChatMotion.snappy, value: below)
    }

    static let words = "Jump to the Latest", asks = "Go to the Question"
}

/// One block of the column.
struct ChatBlockView: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let block: ChatBlock
    /// The pointer is over the block's turn, or it is the newest: its reply's actions show.
    var shown = false
    /// The block's turn runs, or ended before the person's eyes (`ChatFolds.watched`).
    var live = false
    /// The turn runs, and the steps that come next in it go into this block.
    var going = false
    /// The line of the turn's work says its time.
    var headed = false
    /// The turn's work is open under its line.
    var unfolded = false
    /// The card of changes is the chat's newest.
    var last = true

    var body: some View {
        switch block {
        case .user(let item, let message):
            if CheckMessage.isOne(message.text) {
                ChatSentBackLine(tries: conversation.checker?.tries(of: message.text))
            } else {
                ChatUserBubble(message: message, folder: conversation.folder, id: item.id, conversation: conversation, keep: { state.keep($0, of: conversation) })
            }
        case .text(_, let text):
            if !text.streaming, ChatCheck.toolAsText(text.text) {
                ChatCallAsText(text: text.text)
            } else {
                ChatMarkdownView(text: text.text, streaming: text.streaming,
                                 conversation: { ChatCopy.conversation(conversation.turns) })
            }
        case .thinking(let item, let thinking):
            ChatThinkingView(conversation: conversation, id: item.id, thinking: thinking)
        case .tools(let items):
            ChatToolGroup(conversation: conversation, items: items, live: live, going: going)
        case .approval(let item, let approval):
            if let plan = approval.plan {
                ChatPlanCard(state: state, chat: chat, conversation: conversation, id: item.id, approval: approval, plan: plan)
            } else {
                ChatApprovalCard(state: state, conversation: conversation, id: item.id, approval: approval)
            }
        case .question(let item, let question):
            ChatQuestionCard(state: state, chat: chat, conversation: conversation, id: item.id, question: question)
        case .plan(_, let todos):
            ChatPlanView(todos: todos)
        case .notice(let item, let note):
            if let line = note.git {
                GitLineView(line: line, act: item.id != conversation.gitLine ? nil : {
                    guard let step = line.step, let chat = state.terminals.chats.first(where: { $0.conversation === conversation }) else { return }
                    state.git.go(step, state.gitChat(chat))
                })
            } else if note.away != nil {
                AwayLineView(state: state, chat: state.chat(of: conversation), note: note)
            } else { ChatNoteView(note: note, stop: note.running.map { id in { Task { await conversation.end(command: id) } } }) }
        case .compaction(_, let compaction):
            ChatCompactionView(compaction: compaction)
        case .changes(let turn, let files):
            ChatChangesCard(state: state, conversation: conversation, turn: turn, files: files, busy: conversation.busy, last: last)
        case .check(let turn):
            if let checker = conversation.checker, let run = checker.runs[turn] {
                ChatCheckCard(run: run, open: conversation.checkOpen(turn), acts: checker.acts(turn), sends: checker.sends, actions: conversation.checkActions(turn, state))
            }
        case .planned(let item, let text):
            ChatPlannedCard(state: state, conversation: conversation, id: item.id, text: text)
        case .proposal(let item, let plan, let call):
            ChatPlanLine(conversation: conversation, id: item.id, words: ChatApprovalWords.planned(call),
                         accepted: call.status == .done, plan: plan)
        case .footer(let turn, let words):
            ChatReplyFooter(conversation: conversation, turn: turn, words: words, shown: shown, headed: headed,
                            more: LooseChats.is(conversation.folder) ? nil : ChatKeepMenu(state: state, chat: chat, conversation: conversation, turn: turn))
                .modifier(ChatUnreadMenu(state: state, chat: chat, unread: conversation.following.turns[turn]))
        case .work(let turn, let work):
            ChatWorkLine(conversation: conversation, turn: turn, work: work, open: unfolded)
        case .problem(let turn, let problem):
            ChatProblemCard(state: state, chat: chat, conversation: conversation, turn: turn, problem: problem)
        }
    }
}

/// The person's message, on the right. The pointer over it shows when it was sent, Copy and, where the harness can go
/// back to before it, Edit; a long one shows its start until it is opened.
struct ChatUserBubble: View {
    let message: ChatUserMessage
    let folder: String
    var id = ""
    var conversation: ChatSessionController? = nil
    /// Keep as a Prompt….
    var keep: (KeepablePrompt) -> Void = { _ in }
    @State private var hovering = false
    @State private var opened = false
    @Environment(\.chatScroll) private var scroll
    @Environment(\.chatFindMark) private var mark
    @Environment(\.chatEditing) private var edited
    @Environment(\.chatType) private var type

    /// More lines than this, or this many characters, and the message shows its start.
    static let longLines = 12
    static let longCharacters = 1_200
    static func long(_ text: String) -> Bool {
        text.count > longCharacters || text.split(separator: "\n", omittingEmptySubsequences: false).count > longLines
    }

    var body: some View {
        // What the app told the harness after the person's words, of files taken back, undone or redone, shows apart and
        // quietly.
        let parted = ChatUndo.parted(message.text, harness: conversation.map { Harness.named($0.harness).name } ?? "The harness")
        let said = parted.text
        let long = Self.long(said)
        // A match of find inside it opens it.
        let open = opened || !long || (mark.map { !ChatFinding.ranges(of: $0.query, in: said).isEmpty } ?? false)
        // Matches in the notes come before those in the words.
        let before = mark.map { mark in parted.onLines.reduce(0) { $0 + ChatFinding.ranges(of: mark.query, in: $1.words).count } } ?? 0
        let editable = conversation?.editable(id) ?? false, editing = !id.isEmpty && edited == id
        let keepable = conversation != nil && !said.isEmpty && !CheckMessage.isOne(message.text)
        let own = [ChatBubbleItem(title: "Copy Message") { ChatCopy.put(parted.whole) }]
            + (editable ? [ChatBubbleItem(title: "Edit Message") { conversation?.edit(id) }] : [])
            + (keepable ? [ChatBubbleItem(title: KeepablePrompt.title) { if let prompt = KeepablePrompt(message) { keep(prompt) } }] : [])
        let more = conversation.map { conversation in [ChatBubbleItem(title: "Copy Conversation as Markdown") { ChatCopy.put(ChatCopy.conversation(conversation.turns)) }] } ?? []
        HStack(alignment: .bottom, spacing: 6) {
            Spacer(minLength: 80)
            HStack(spacing: 2) {
                if let time = conversation?.seen[id] {
                    Text(ChatTimes.short(time)).font(type.metaFont).foregroundStyle(ChatInk.secondary).padding(.trailing, 4)
                        .help(time.formatted(date: .complete, time: .shortened))
                }
                ChatCopyButton(text: parted.whole, label: "Copy Message")
                if editable {
                    ChatIconButton(symbol: "pencil", label: "Edit Message") { conversation?.edit(id) }
                }
            }
            .opacity(hovering ? 1 : 0)
            .padding(.bottom, 4)
            VStack(alignment: .trailing, spacing: 6) {
                if !message.attachments.isEmpty { ChatSentAttachments(attachments: message.attachments) }
                if !said.isEmpty || !parted.onLines.isEmpty {
                    ChatNotedWords(notes: parted.onLines, folder: folder, mark: mark, rest: !said.isEmpty) {
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(ChatFinding.marked(said, mark, first: before))
                                .font(type.wordsFont).lineSpacing(3)
                                .textSelection(.enabled)
                                .lineLimit(open ? nil : 10)
                                .overlay { ChatBubbleMenu(own: own + [nil] + more).accessibilityHidden(true) }
                            if long {
                                Button(open ? "Show Less" : "Show More") { scroll.fold(opens: !open) { opened.toggle() } }
                                    .buttonStyle(.link).font(type.metaFont)
                            }
                        }
                    }
                    .padding(.horizontal, 13).padding(.vertical, 8)
                    .background(ChatColumn.bubble, in: RoundedRectangle(cornerRadius: ChatRadius.bubble, style: .circular))
                    // The message written again has a ring in the accent colour, as a field with the focus has. Circular
                    // corners: a one-line bubble is lower than continuous corners of this radius need, and their ring kinks.
                    .overlay {
                        if editing {
                            RoundedRectangle(cornerRadius: ChatRadius.bubble, style: .circular).strokeBorder(.tint, lineWidth: 2)
                        } else {
                            RoundedRectangle(cornerRadius: ChatRadius.bubble, style: .circular).strokeBorder(ChatColumn.edge)
                        }
                    }
                }
                ChatUndoTold(notes: parted.notes)
                if let line = parted.midway { ChatMidwayNote(line: line, read: conversation?.wentOn(after: id) ?? true) }
                if editing {
                    Label("Editing", systemImage: "pencil").font(type.metaFont).foregroundStyle(.tint)
                }
            }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            ForEach(own, id: \.title) { item in Button(item.title, action: item.act) }
            if !more.isEmpty { Divider() }
            ForEach(more, id: \.title) { item in Button(item.title, action: item.act) }
        }
        // The words, which a selectable text says as they are, the note, and each attachment apart, to be opened.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your message")
        .accessibilityActions { ForEach(own, id: \.title) { item in Button(item.title, action: item.act) } }
    }
}

/// What can be done with a message, in its menu.
struct ChatBubbleItem {
    let title: String
    let act: @MainActor () -> Void
}

/// Over the words of the person's message: a click for a menu there has the message's items on top and macOS's own for a text below
/// them, as in a reply. macOS alone would show only its own, which knows nothing of the message.
struct ChatBubbleMenu: NSViewRepresentable {
    /// The message's items. Nil is a line between them.
    let own: [ChatBubbleItem?]

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.own = own }

    final class Catcher: NSView {
        var own: [ChatBubbleItem?] = []
        /// The click that is looked for. The checks say which.
        var event: () -> NSEvent? = { NSApp.currentEvent }
        /// While the text under it is asked.
        private var steps = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard KeptRule.menu.holds, !steps, let event = event(), AsterView.asks(event), bounds.contains(convert(point, from: superview)) else { return nil }
            return self
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = theirs(event) ?? NSMenu()
            var place = 0
            for item in own + [nil] {
                menu.insertItem(item.map { ChatBubbleChoice($0) } ?? .separator(), at: place)
                place += 1
            }
            if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
            return menu
        }
        /// The menu that macOS has for the text at the click; macOS 26 has none before something is selected. What it leaves to whoever has the keyboard is the text's: the field keeps
        /// the keyboard, and Copy would take what is chosen there.
        private func theirs(_ event: NSEvent) -> NSMenu? {
            steps = true
            defer { steps = false }
            guard let all = window?.contentView, let text = all.hitTest(all.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow), text !== self,
                  let menu = text.menu(for: event), !menu.items.contains(where: { item in own.contains { $0?.title == item.title } }) else { return nil }
            func give(_ menu: NSMenu) {
                for item in menu.items {
                    if let below = item.submenu { give(below) } else if item.action != nil, item.target == nil { item.target = text }
                }
            }
            give(menu)
            return menu
        }
    }
}
/// An item that does its own.
private final class ChatBubbleChoice: NSMenuItem {
    private let act: @MainActor () -> Void
    init(_ item: ChatBubbleItem) {
        act = item.act
        super.init(title: item.title, action: #selector(choose), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("made in code") }
    @MainActor @objc private func choose() { act() }
}

/// Under a message that the model read while it worked: a click, or the pointer over it, has the line that went along with it.
struct ChatMidwayNote: View {
    let line: String
    var read = true
    @State private var opened = false
    @Environment(\.chatType) private var type

    var body: some View {
        Button { opened.toggle() } label: {
            Text(opened ? line : ChatMidway.caption(line[...], read: read))
                .font(type.metaFont).foregroundStyle(ChatInk.secondary).multilineTextAlignment(.trailing)
        }
        .buttonStyle(.plain)
        .help(opened ? "The model read this with your message" : line)
        .accessibilityLabel(opened ? line : ChatMidway.caption(line[...], read: read))
        .accessibilityHint("Shows the line that went to the model with your message")
    }
}

/// The one row under a reply: Copy for all it said, when it ended, how long the turn took and how fast the model
/// wrote, "4:51 PM · 12 s · 38 tok/s"; the rest of the turn's figures in its tooltip (see ChatTurnMeter.swift). Where a minute or
/// more of it went to one thing that is known, a sentence says so at its end (see ChatTurnLoss.swift).
struct ChatReplyFooter: View {
    let conversation: ChatSessionController
    let turn: String
    let words: String
    let shown: Bool
    /// The line of the turn's work, over the answer, says how long it took.
    var headed = false
    /// What else can be done with the turn, beside Copy Reply.
    var more: ChatKeepMenu?
    @Environment(\.chatType) private var type

    var body: some View {
        HStack(spacing: ChatStep.gap) {
            // Stopped, whether or not the pointer is over it: a reply cut short reads as whole otherwise.
            if Self.stopped(turn, in: conversation) {
                HStack(spacing: ChatStep.gap) {
                    Image(systemName: "stop.circle").font(type.stepFont).frame(width: ChatStep.mark).accessibilityHidden(true)
                    Text("Stopped").font(type.metaFont).fixedSize()
                }
                .foregroundStyle(ChatInk.secondary)
                .help("You stopped this turn")
            }
            HStack(spacing: ChatStep.gap) {
                // Its mark stands in the steps' column, and its ground under the pointer around it.
                if !words.isEmpty { ChatCopyButton(text: words, label: "Copy Reply").padding(.horizontal, (ChatStep.mark - 24) / 2) }
                more
                if let began = conversation.seen[turn] {
                    let took = conversation.took[turn], figures = conversation.meter.figures[turn]
                    let parts = [ChatTimes.short(began.addingTimeInterval(took ?? 0)), headed ? nil : took.map(ChatTimes.length), figures?.speed]
                    let row = parts.compactMap { $0 }.joined(separator: " · ")
                    facts(Self.rows(row, figures?.loss), took: took, figures: figures)
                        .font(type.metaFont).monospacedDigit().foregroundStyle(ChatInk.secondary)
                }
            }
            .opacity(shown ? 1 : 0)
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 20)
        .animation(.easeOut(duration: 0.12), value: shown)
    }

    /// The row's text, in one line always. With a sentence at its end it is the first of these that has the room, and what that leaves
    /// out begins its tooltip; VoiceOver reads the whole. Without one nothing is measured.
    @ViewBuilder private func facts(_ rows: [Row], took: TimeInterval?, figures: ChatTurnFigures?) -> some View {
        if rows.count == 1 {
            Text(rows[0].text).lineLimit(1).help(ChatReplyFooter.help(took: took, figures: figures))
        } else {
            ViewThatFits(in: .horizontal) {
                ForEach(rows) { said in
                    Text(said.text).lineLimit(1).help(ChatReplyFooter.help(took: took, figures: figures, whole: said.whole))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rows[0].text)
            .accessibilityHint(ChatReplyFooter.help(took: took, figures: figures))
            .accessibilityAddTraits(.isStaticText)
        }
    }

    /// Whether the person stopped the turn.
    static func stopped(_ turn: String, in conversation: ChatSessionController) -> Bool {
        conversation.turns.last { $0.id == turn }?.stop == .cancelled
    }

    /// The row, and whether all that is known is in it.
    struct Row: Identifiable, Equatable {
        var text: String
        var whole: Bool
        var id: String { text }
    }
    /// The row with what its time went to, from the whole sentence down to none of it.
    static func rows(_ row: String, _ loss: ChatTurnLoss?) -> [Row] {
        guard let loss else { return [Row(text: row, whole: true)] }
        let less = loss.change == nil ? [loss.short] : [loss.middle, loss.short]
        return [Row(text: row + " · " + loss.long, whole: true)] + less.map { Row(text: row + " · " + $0, whole: false) } + [Row(text: row, whole: false)]
    }

    /// "The turn took 12 s. First word after 2.1 s · wrote 1,204 tokens at 38 tok/s", and what is known of a loss. The sentence that the
    /// row has no room for goes before it.
    static func help(took: TimeInterval?, figures: ChatTurnFigures?, whole: Bool = true) -> String {
        let detail = figures.flatMap { $0.detail.isEmpty ? nil : $0.detail }
        let parts = [took.map { "The turn took " + ChatTimes.length($0) + "." }, detail].compactMap { $0 }.joined(separator: " ")
        return [whole ? nil : figures?.loss?.sentence, parts, figures?.loss?.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Times beside the messages: "14:32" today, "Dec 20, 14:32" before; and how long something took, "41 s", "2 min 5 s".
enum ChatTimes {
    static func short(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
    static func length(_ seconds: TimeInterval) -> String {
        let whole = max(1, Int(seconds.rounded()))
        if whole < 60 { return "\(whole) s" }
        if whole < 3600 { return "\(whole / 60) min" + (whole % 60 > 0 ? " \(whole % 60) s" : "") }
        return "\(whole / 3600) h" + (whole / 60 % 60 > 0 ? " \(whole / 60 % 60) min" : "")
    }
}

/// A small button with a symbol, as message actions are: grey until the pointer is over it.
struct ChatIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 24, height: 22)
        }
        .buttonStyle(ChatActionStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Copy, which says so for a moment once it has copied.
struct ChatCopyButton: View {
    let text: String
    var label = "Copy"
    /// On a card of its own, for over code.
    var floating = false
    /// What it does in place of putting `text` on the pasteboard.
    var copies: (@MainActor () -> Void)? = nil
    @State private var copied = false

    var body: some View {
        Button {
            if let copies { copies() } else { ChatCopy.put(text) }
            copied = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: floating ? 11 : 12, weight: .medium))
                if floating { Text(copied ? "Copied" : "Copy").font(.caption) }
            }
            .frame(minWidth: 24, minHeight: 22)
            .padding(.horizontal, floating ? 6 : 0)
        }
        .buttonStyle(ChatActionStyle(floating: floating))
        .help(copied ? "Copied" : label)
        .accessibilityLabel(copied ? "Copied" : label)
    }
}

/// The look of the column's small buttons: plain and grey, with a ground under the pointer; or, `floating`, on a card.
struct ChatActionStyle: ButtonStyle {
    var floating = false

    func makeBody(configuration: Configuration) -> some View {
        ChatActionLabel(configuration: configuration, floating: floating)
    }
}

private struct ChatActionLabel: View {
    let configuration: ButtonStyleConfiguration
    let floating: Bool
    @State private var over = false

    var body: some View {
        configuration.label
            .foregroundStyle(over || configuration.isPressed ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
            .background {
                RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous)
                    .fill(floating ? AnyShapeStyle(ChatColumn.card) : AnyShapeStyle(over ? ChatColumn.well : Color.clear))
                    .overlay {
                        if floating { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(ChatColumn.line) }
                    }
                    .opacity(configuration.isPressed ? 0.7 : 1)
            }
            .contentShape(Rectangle())
            .onHover { over = $0 }
    }
}

/// What the model thought: one line, "Thought for 9 s", that opens to the thinking itself. A summary of reasoning, as
/// Codex gives one, starts open.
struct ChatThinkingView: View {
    let conversation: ChatSessionController
    let id: String
    let thinking: ChatThinking
    /// What keeps it open, where it is not its own line but in the step after it.
    var fold: String? = nil
    @Environment(\.chatScroll) private var scroll

    var body: some View {
        let summary = thinking.summary.flatMap { $0.isEmpty ? nil : $0 }
        let open = conversation.folds.shows(fold ?? id, standard: ChatFolds.opensThinking(thinking))
        VStack(alignment: .leading, spacing: 0) {
            Button {
                scroll.fold(opens: !open) { conversation.folds.flip(fold ?? id) }
            } label: {
                ChatStepLine(symbol: summary == nil ? "brain" : "text.bubble", open: open) {
                    Text(summary == nil ? ChatProgress.thought(thinking, seconds: conversation.thought[id]) : "Reasoning summary").lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Hide thinking" : "Show thinking")
            if open { ChatThoughtText(thinking: thinking) }
        }
    }
}

/// The model's plan, as a short list with what is done ticked.
struct ChatPlanView: View {
    let todos: [ChatTodo]
    @Environment(\.chatType) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Plan", systemImage: "checklist").font(type.stepFont.weight(.semibold)).foregroundStyle(ChatInk.secondary)
            ForEach(Array(todos.enumerated()), id: \.offset) { _, todo in
                ChatTodoRow(todo: todo).font(type.stepFont)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
    }
}

/// One step of a plan, ticked when done.
struct ChatTodoRow: View {
    let todo: ChatTodo
    /// Under the plan's line over the composer, the marks and the words stand under that line's.
    @Environment(\.chatDocked) private var docked

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: docked ? 10 : 7) {
            Image(systemName: todo.status == .done ? "checkmark.circle.fill" : todo.status == .active ? "circle.dotted.circle" : "circle")
                .foregroundStyle(todo.status == .done ? AnyShapeStyle(ChatColumn.added) : todo.status == .active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .imageScale(.small).frame(width: docked ? 18 : nil)
            Text(todo.text)
                .fontWeight(todo.status == .active ? .medium : .regular)
                .strikethrough(todo.status == .done, color: .secondary)
                .foregroundStyle(todo.status == .done ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(todo.status == .done ? "Done" : todo.status == .active ? "In progress" : "To do")
    }
}

/// How much of a whole is done, as a small ring.
struct ChatProgressRing: View {
    let part: Double

    var body: some View {
        ZStack {
            Circle().stroke(ChatColumn.line, lineWidth: 2)
            Circle().trim(from: 0, to: part).stroke(ChatColumn.added, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }
}

/// A line across the column with a few words on it: where the turns read from the harness's records end.
struct ChatSeam: View {
    let text: String
    @Environment(\.chatType) private var type

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(ChatColumn.line).frame(height: 1)
            Text(text).font(type.metaFont).foregroundStyle(ChatInk.secondary).fixedSize()
            Rectangle().fill(ChatColumn.line).frame(height: 1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A reply that is a tool call written as text, which a local model's engine did not parse, so nothing ran: a row that
/// says so, folded, and opens to the text as the model wrote it. The check's note under it says what helps.
struct ChatCallAsText: View {
    let text: String
    @State private var open = false
    @Environment(\.chatType) private var type
    @Environment(\.chatScroll) private var scroll

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                scroll.fold(opens: !open) { open.toggle() }
            } label: {
                ChatStepLine(symbol: "curlybraces", open: open) { Text("The model wrote a tool call as text") }
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Open" : "Closed")
            if open {
                ScrollView(.horizontal) {
                    Text(text.trimmingCharacters(in: .whitespacesAndNewlines))
                        .font(type.codeFont).textSelection(.enabled)
                        .fixedSize().padding(12)
                        .shadedSideways()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .chatInset()
            }
        }
    }
}

/// The grid of every line that is not the model's words: thinking, tool calls, notes, a reply's figures. A mark in a
/// column of its own at the text's left edge, and the words after it, all at one place.
enum ChatStep {
    static let mark: CGFloat = 16
    static let gap: CGFloat = 8
    static var indent: CGFloat { mark + gap }
    /// How far the ground under the pointer reaches past the column's edges.
    static let reach: CGFloat = 8
    static func height(_ type: ChatType) -> CGFloat { type.step + 14 }
}

/// A line of the work: its mark, its words, and under the pointer a ground and, where it opens, a chevron, which stays
/// while it is open, or always on a line that stands for others (`holds`).
struct ChatStepLine<Words: View>: View {
    let symbol: String
    var open = false
    var opens = true
    var holds = false
    /// Its words may go on two lines.
    var wraps = false
    /// A second line under the words, never more than one: what is under it stays where it is as this changes.
    var under: String? = nil
    @ViewBuilder let words: () -> Words
    @State private var over = false
    @Environment(\.chatType) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: wraps ? .firstTextBaseline : .center, spacing: ChatStep.gap) {
                Image(systemName: symbol).frame(width: ChatStep.mark).accessibilityHidden(true)
                words()
                Image(systemName: "chevron.right").font(.system(size: type.step - 3, weight: .semibold)).offset(y: wraps ? -1 : 0)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .opacity(opens && (open || over || holds) ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, wraps ? 5 : 0)
            .frame(minHeight: ChatStep.height(type))
            if let under {
                Text(under).font(type.metaFont).lineLimit(1).truncationMode(.tail)
                    .contentTransition(.opacity).animation(ChatMotion.snappy, value: under)
                    .padding(.leading, ChatStep.indent).padding(.top, -4).padding(.bottom, 6)
            }
        }
        .font(type.stepFont).foregroundStyle(ChatInk.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if opens, over {
                RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).fill(ChatColumn.well).padding(.horizontal, -ChatStep.reach)
            }
        }
        .contentShape(Rectangle())
        .onHover { over = $0 }
    }
}

/// Something the program or the app said about the chat.
struct ChatNoteView: View {
    let note: ChatNote
    /// Ends the command that the note is about.
    var stop: (() -> Void)?
    @Environment(\.chatType) private var type

    var body: some View {
        if note.level == .info, note.text.contains("\n") { ChatReportView(text: note.text) } else { line }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: ChatStep.gap) {
            Image(systemName: note.level == .error ? "xmark.octagon.fill" : note.level == .warning ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(note.level == .error ? ChatInk.critical : note.level == .warning ? ChatInk.warning : ChatInk.secondary)
                .frame(width: ChatStep.mark)
            Text(words).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let stop { Button("Stop", action: stop).buttonStyle(.plain).foregroundStyle(Color(nsColor: .linkColor)).fixedSize() }
        }
        .font(type.stepFont).foregroundStyle(ChatInk.secondary)
        .padding(.vertical, 5)
        .accessibilityElement(children: stop == nil ? .combine : .contain)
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
    @Environment(\.chatType) private var type

    var body: some View {
        Group {
            if Self.markdown(text) {
                ChatMarkdownView(text: text, compact: true, size: type.step)
            } else {
                Text(text).font(type.codeFont).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .chatInset(radius: ChatRadius.card)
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
    @Environment(\.chatType) private var type

    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(ChatColumn.line).frame(height: 1)
            Text(compaction.failed ? "Conversation not compacted" : compaction.done ? "Conversation compacted" : "Compacting the conversation…")
                .font(type.metaFont).foregroundStyle(ChatInk.secondary).fixedSize()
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
        case table([String], [[String]], [NSTextAlignment] = [])

        var heads: Bool { if case .heading = self { true } else { false } }
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]?, fence = "", table: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        // Lines that start with a bar are a table when the second is the line under its header; else they are words.
        func cells(_ line: String) -> [String] {
            // "\\|" is a bar in a cell's words and parts no cells.
            var inner = Substring(line.replacingOccurrences(of: "\\|", with: "\u{1}"))
            if inner.hasPrefix("|") { inner = inner.dropFirst() }
            if inner.hasSuffix("|") { inner = inner.dropLast() }
            return inner.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1}", with: "|") }
        }
        func side(_ cell: String) -> NSTextAlignment { cell.count < 2 || !cell.hasSuffix(":") ? .natural : cell.hasPrefix(":") ? .center : .right }
        func closeTable() {
            defer { table = [] }
            guard !table.isEmpty else { return }
            if table.count >= 2, table[1].allSatisfy({ "|-: ".contains($0) }), table[1].contains("-") {
                let sides = cells(table[1]).map(side)
                blocks.append(.table(cells(table[0]).map(ChatTable.broken), table.dropFirst(2).map { cells($0).map(ChatTable.broken) }, sides.allSatisfy { $0 == .natural } ? [] : sides))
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
            // Each line is added where the others are: a copy of them all for each took a long block's time by its length's square.
            if code != nil {
                if line.hasPrefix(fence) && line.drop(while: { $0 == fence.first }).isEmpty {
                    blocks.append(.code(code?.joined(separator: "\n") ?? "")); code = nil
                } else {
                    code?.append(raw)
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
    static func inline(_ text: String, size: CGFloat = NSFont.systemFontSize) -> AttributedString {
        var styled = parsed(text)
        for run in styled.runs where run.inlinePresentationIntent?.contains(.code) == true {
            styled[run.range].font = .system(size: size * 0.92, design: .monospaced)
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
    /// The text's size: the words' when it is nil, or the steps' in thinking and reports.
    var size: CGFloat? = nil
    /// The whole conversation, for the text's Copy Conversation.
    var conversation: (@MainActor () -> String)? = nil
    @Environment(\.chatFindMark) private var mark
    @Environment(\.chatLinks) private var links
    @Environment(\.chatType) private var type

    var body: some View {
        let segments = ChatMarkdown.segments(text), size = size ?? type.words
        // Each part's matches are counted on from the parts before it, as find counts them.
        let firsts = segments.reduce(into: [0]) { counts, segment in
            counts.append(counts.last! + (mark.map { mark in segment.searchable.map { ChatFinding.ranges(of: mark.query, in: $0).count } ?? 0 } ?? 0))
        }
        VStack(alignment: .leading, spacing: ChatProse.partSpacing) {
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                switch segment {
                case .prose(let blocks):
                    ChatProseText(content: ChatProseText.Content(
                        blocks: blocks, style: ChatProse.Style(size: size, secondary: secondary, compact: compact),
                        caret: streaming && index == segments.count - 1, mark: mark, first: firsts[index],
                        // Words that still come link their files once they have come.
                        folder: streaming ? nil : links?.folder),
                        markdown: text, conversation: conversation, links: links)
                        // The text view has the room for the grounds of code at a line's ends besides the column's width.
                        .padding(.horizontal, -ChatProse.codeEdge)
                        // A heading after code or a table stands apart from it too.
                        .padding(.top, index > 0 && blocks.first?.heads == true ? 8 : 0)
                case .code(let code):
                    ChatCodeBlock(code: code, mark: mark, first: firsts[index], markdown: text)
                case .table(let header, let rows, let sides):
                    ChatTableView(content: ChatTableText.Content(
                        header: header, rows: rows, sides: sides, size: size - 1, secondary: secondary, live: streaming && index == segments.count - 1,
                        mark: mark, first: firsts[index], folder: streaming ? nil : links?.folder),
                        markdown: text, conversation: conversation, links: links)
                        .padding(.vertical, 2)
                case .rule:
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A code block: the header every box has, with its language and Copy, then its lines in the monospaced font, scrolled
/// sideways when they are long, on an inset.
struct ChatCodeBlock: View {
    let code: String
    var mark: ChatFindMark? = nil
    var first = 0
    /// The text the block is in, whose fence names the block's language.
    var markdown = ""
    @Environment(\.chatType) private var type

    var body: some View {
        let language = ChatSyntax.fenced(markdown)[code] ?? ChatSyntax.guess(code)
        VStack(alignment: .leading, spacing: 0) {
            ChatWellHeader {
                Text(language.map(ChatCodeBlock.named) ?? "Code")
            } trailing: {
                ChatCopyButton(text: code, label: "Copy Code")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                ChatCodeText(content: ChatCodeText.Content(code: code, language: language, mark: mark, first: first, size: type.code))
                    .fixedSize().padding(.horizontal, 12).padding(.vertical, 9)
                    .shadedSideways()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .chatInset()
        .contextMenu { Button("Copy Code") { ChatCopy.put(code) } }
    }

    /// A fence's word as people write the language: "TypeScript" for "ts", "Shell" for "sh".
    static func named(_ word: String) -> String {
        let names = ["ts": "TypeScript", "typescript": "TypeScript", "tsx": "TSX", "js": "JavaScript", "javascript": "JavaScript",
                     "jsx": "JSX", "py": "Python", "python": "Python", "sh": "Shell", "bash": "Bash", "zsh": "Zsh", "shell": "Shell",
                     "swift": "Swift", "rb": "Ruby", "ruby": "Ruby", "go": "Go", "rs": "Rust", "rust": "Rust", "json": "JSON",
                     "yaml": "YAML", "yml": "YAML", "toml": "TOML", "html": "HTML", "css": "CSS", "md": "Markdown",
                     "markdown": "Markdown", "sql": "SQL", "diff": "Diff", "c": "C", "cpp": "C++", "java": "Java", "kt": "Kotlin",
                     "php": "PHP", "ini": "INI", "dockerfile": "Dockerfile", "makefile": "Makefile", "xml": "XML"]
        return names[word.lowercased()] ?? word
    }
}

extension View {
    /// The ground of code, output and a diff set into the column or a card: a light grey in light; in dark a veil of
    /// white over what is under it, with a thin line, so that it shows on a card as on the page.
    func chatInset(radius: CGFloat = ChatRadius.well) -> some View {
        modifier(ChatInsetGround(radius: radius))
    }
}

private struct ChatInsetGround: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(ChatColumn.inset, in: shape)
            .clipShape(shape)
            .overlay { if scheme == .dark { shape.strokeBorder(ChatColumn.line, lineWidth: 0.5) } }
    }
}
