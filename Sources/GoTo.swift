import AppKit
import Observation

// ⌘K, Go To…: what is found for a few letters, in which order, and what going there does. The panel that shows it is
// GoToPanel.swift.
//
// The order can be said in a sentence: how well the name fits, then projects, open chats, commands and earlier chats, then the
// newest first. It learns nothing and guesses nothing. Going somewhere starts nothing: no harness, no engine, no model.

// MARK: - Words

/// What is looked for in: a name, and what stands beside it. Folded once, as it comes in, so that a letter costs no more than
/// looking: upper and lower case and accents make no difference.
struct GoToWords: Equatable, Sendable {
    private(set) var name: [UInt8] = []
    private(set) var beside: [UInt8] = []

    init() {}
    init(name: String, beside: [String]) {
        self.name = Self.folded(name)
        self.beside = Self.folded(beside.filter { !$0.isEmpty }.joined(separator: " \u{1} "))
    }
    /// One line in small letters without accents. "…" at the end of a command's name isn't typed by anybody.
    static func folded(_ text: String) -> [UInt8] {
        var text = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        if text.contains(where: \.isWhitespace) { text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        while text.hasSuffix("…") { text.removeLast() }
        return Array(text.utf8)
    }

    /// Where a word is: at the beginning of one, inside one, or nowhere.
    private enum Place { case begins, inside }
    private static func place(_ word: [UInt8], in text: [UInt8]) -> Place? {
        guard !word.isEmpty, word.count <= text.count else { return nil }
        return text.withUnsafeBytes { text in
            word.withUnsafeBytes { word -> Place? in
                guard let base = text.baseAddress, let sought = word.baseAddress else { return nil }
                var at = 0, found: Place?
                while at + word.count <= text.count, let hit = memmem(base + at, text.count - at, sought, word.count) {
                    let place = UnsafeRawPointer(hit) - base
                    if place == 0 || !letter(text[place - 1]) || !letter(text[place]) { return .begins }
                    found = .inside
                    at = place + 1
                }
                return found
            }
        }
    }
    /// A letter or a digit, or a part of one that isn't of the first 128.
    private static func letter(_ byte: UInt8) -> Bool {
        (48 ... 57).contains(byte) || (97 ... 122).contains(byte) || byte >= 128
    }

    /// How well it fits, 1 the best. Nil when one of the words is nowhere.
    func fit(_ asked: GoToQuestion) -> Int? {
        if name == asked.whole { return 1 }
        if name.starts(with: asked.whole) { return 2 }
        var fit = 3
        for word in asked.words {
            switch Self.place(word, in: name) {
            case .begins: break
            case .inside: fit = max(fit, 4)
            case nil:
                guard Self.place(word, in: beside) != nil else { return nil }
                fit = 5
            }
        }
        return fit
    }
}

/// What was typed, taken apart at the spaces.
struct GoToQuestion: Equatable, Sendable {
    let whole: [UInt8]
    let words: [[UInt8]]
    /// Nil when nothing was typed.
    init?(_ typed: String) {
        whole = GoToWords.folded(typed)
        // Nobody looks for more, and a page that was pasted would be looked for in everything.
        words = whole.split(separator: 0x20).prefix(16).map(Array.init)
        if words.isEmpty { return nil }
    }
}

// MARK: - What there is

/// An item of the menu bar whose action is the app's own, as it reads now.
@MainActor struct GoToCommand {
    let item: NSMenuItem
    let title: String
    let menu: String
    let key: String
    /// Whether it could be chosen as the panel was opened.
    let can: Bool

    /// Every such item. The menus are asked first how each of their items is, as they are when one opens. Left out are the Edit
    /// menu, which is about text, Services, Open Recent, whose folders are the projects, Go To… itself, and what macOS brings.
    static func all(in bar: NSMenu?) -> [GoToCommand] {
        guard let bar else { return [] }
        var found: [GoToCommand] = []
        for top in bar.items {
            guard let menu = top.submenu, menu.title != "Edit", menu !== NSApp?.servicesMenu else { continue }
            menu.update()
            for item in menu.items where !item.isHidden && !item.isSeparatorItem && item.submenu == nil && own(item) {
                found.append(GoToCommand(item: item, title: item.title, menu: menu.title, key: keys(item), can: item.isEnabled))
            }
        }
        return found
    }
    /// The app's own action: sent to an object of the app's, or to nobody named and known to the app's delegate. Not the windows that
    /// macOS lists in the Window menu, whose class is the app's too: the one with a project's name would stand beside the project.
    static func own(_ item: NSMenuItem) -> Bool {
        guard let action = item.action, item.tag != Command.goTo.rawValue, !(item.target is NSWindow) else { return false }
        if let target = item.target as? NSObject { return Bundle(for: type(of: target)) == Bundle(for: AppDelegate.self) && target.responds(to: action) }
        return item.target == nil && AppDelegate.instancesRespond(to: action) && !NSApplication.instancesRespond(to: action) && !NSWindow.instancesRespond(to: action)
    }
    /// Its key as the menu writes it: "⇧⌘N".
    static func keys(_ item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        var held = item.keyEquivalentModifierMask
        let key = item.keyEquivalent
        if key != key.lowercased() { held.insert(.shift) }
        let marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let arrows: [Int: String] = [NSUpArrowFunctionKey: "↑", NSDownArrowFunctionKey: "↓", NSLeftArrowFunctionKey: "←", NSRightArrowFunctionKey: "→", 13: "↩", 27: "⎋", 9: "⇥", 8: "⌫", 32: "Space"]
        let name = key.unicodeScalars.first.flatMap { arrows[Int($0.value)] } ?? key.uppercased()
        return marks.filter { held.contains($0.0) }.map(\.1).joined() + name
    }
    /// Chosen: asked once more whether it can, now that the window has the keyboard again, and whether it still does what its row said:
    /// "Load Model" is "Unload Model" once the model is there.
    func choose() {
        item.menu?.update()
        guard item.isEnabled, item.title == title, let action = item.action else { return }
        NSApp.sendAction(action, to: item.target, from: item)
    }
}

/// A row: a place to go to, or a command.
@MainActor struct GoToRow: Identifiable {
    enum What {
        case project(Project), open(OpenChat), command(GoToCommand), earlier(RolledChat, name: String, pinned: Bool)
        /// Nothing is called so: the words are looked for in what was said.
        case inside(String)
        /// Before the first project.
        case openFolder
    }
    let id: String
    let what: What

    /// The kinds in their order among rows that fit equally well.
    var kind: Int {
        switch what {
        case .project: 0
        case .open: 1
        case .command: 2
        case .earlier: 3
        case .inside, .openFolder: 4
        }
    }
    var chat: Bool { switch what { case .open, .earlier: true; default: false } }

    init(_ project: Project) { (id, what) = ("project:" + project.path, .project(project)) }
    init(_ chat: OpenChat) { (id, what) = ("open:" + chat.id.uuidString, .open(chat)) }
    init(_ command: GoToCommand, _ number: Int) { (id, what) = ("command:\(number)", .command(command)) }
    init(_ chat: RolledChat, name: String, pinned: Bool) { (id, what) = ("earlier:" + chat.id, .earlier(chat, name: name, pinned: pinned)) }
    init(inside words: String) { (id, what) = ("inside", .inside(words)) }
    init(folder: Void) { (id, what) = ("folder", .openFolder) }
}

/// A place in the window where the person was.
enum GoToPlace: Hashable { case chat(OpenChat.ID), project(String) }

// MARK: - The finding

@MainActor enum GoTo {
    /// At most so many rows, and so many places before anything is typed.
    static let most = 50, places = 8
    typealias Entry = (row: GoToRow, words: GoToWords)
    struct Found { var rows: [GoToRow] = []; var of = 0 }

    /// The entries that have all the words, the best first; among equals by their kind and then as they were given.
    static func find(_ asked: GoToQuestion, in entries: [Entry], most: Int = GoTo.most) -> Found {
        var hits: [(rank: Int, at: Int)] = []
        for (index, entry) in entries.enumerated() {
            if let fit = entry.words.fit(asked) { hits.append((fit * 8 + entry.row.kind, index)) }
        }
        hits.sort { ($0.rank, $0.at) < ($1.rank, $1.at) }
        return Found(rows: hits.prefix(most).map { entries[$0.at].row }, of: hits.count)
    }
}

extension PickerState {
    /// Remembers where the person is in the window, whichever way they came there, from now on: a run's own memory, written nowhere.
    func beginTrail() {
        trailed()
        withObservationTracking { _ = (terminals.shownID, path) } onChange: { [weak self] in Task { @MainActor in self?.beginTrail() } }
    }
    /// The place on show.
    var placeOnShow: GoToPlace? { terminals.shownID.map(GoToPlace.chat) ?? (path.isEmpty ? nil : .project(path)) }
    /// Notes the place on show as the newest. Not one that a search in the sidebar only passes while somebody types.
    func trailed(sure: Bool = false) {
        guard sure || filter.isEmpty || drafts.passing == nil, let place = placeOnShow, trail.first != place else { return }
        trail.removeAll { $0 == place }
        trail.insert(place, at: 0)
        if trail.count > 40 { trail.removeLast(trail.count - 40) }
    }

    /// Before anything is typed: where the person was in this run, the newest first, without the place on show. After a fresh start
    /// the open chats as the sidebar has them, then the newest projects.
    func goToPlaces() -> [GoToRow] {
        let here = placeOnShow
        var rows = trail.filter { $0 != here }.compactMap { place -> GoToRow? in
            switch place {
            case .chat(let id): terminals.chats.first { $0.id == id }.map { GoToRow($0) }
            case .project(let path): projects.first { $0.path == path }.map { GoToRow($0) }
            }
        }
        if rows.isEmpty {
            let open = sidebar.flatMap(\.chats).filter { here != .chat($0.id) }.map { GoToRow($0) }
            rows = open + recentFolders.filter { here != .project($0.path) }.map { GoToRow($0) }
        }
        return Array(rows.prefix(GoTo.places))
    }

    /// All there is to find, each kind in its own order: projects as in the sidebar, open chats with those that need the person first
    /// and then the one seen last, commands as in the menus, earlier chats the pinned ones first and then the newest.
    func goToEntries(_ commands: [GoToCommand]) -> [GoTo.Entry] {
        var entries: [GoTo.Entry] = []
        // The sidebar's groups in their order, then the projects it leaves out.
        let groups = sidebar, shown = Set(groups.map(\.project.path))
        let ordered = (filter.isEmpty ? groups.filter { !$0.unlisted }.map(\.project) : []) + recentFolders.filter { !filter.isEmpty || !shown.contains($0.path) }
        entries += ordered.map { (GoToRow($0), GoToWords(name: $0.name, beside: [shortened($0.path)])) }
        let seen = Dictionary(trail.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let open = terminals.chats.reversed().enumerated().map { (index, chat) in (chat, SidebarMood.of(chat).calls ? 0 : 1, seen[.chat(chat.id)] ?? 1_000 + index) }
            .sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
        entries += open.map { (GoToRow($0), openWords($0)) }
        entries += commands.enumerated().filter(\.element.can).map { (GoToRow($1, $0), GoToWords(name: $1.title, beside: [$1.menu])) }
        return entries + earlierEntries()
    }
    private func openWords(_ chat: OpenChat) -> GoToWords {
        GoToWords(name: SidebarWords.title(chat), beside: [Project(path: sidebarPlace(of: chat.folder)).name, SidebarWorktree.of(chat.folder)?.branch ?? "", chat.harness.name,
                                                           SidebarWords.given(chat) ?? ""])
    }
    /// The earlier chats of every project: none that is open, and none that is hidden.
    func earlierEntries() -> [GoTo.Entry] {
        let labels = labels.of, open = Set(terminals.chats.compactMap { chat in chat.conversationID.map { chat.tool + "/" + $0 } })
        var pinned: [GoTo.Entry] = [], rest: [GoTo.Entry] = []
        rest.reserveCapacity(roll.chats.count)
        for chat in roll.chats where !open.contains(chat.id) {
            guard let label = labels[chat.id] else { rest.append((GoToRow(chat, name: chat.chat.title, pinned: false), chat.words)); continue }
            guard !label.hidden else { continue }
            // By the person's name, and by the harness's too.
            let words = label.name.map { GoToWords(name: $0, beside: [Project(path: chat.place).name, chat.branch ?? "", Harness.named(chat.chat.harness).name, chat.chat.title]) } ?? chat.words
            let entry = (GoToRow(chat, name: label.name ?? chat.chat.title, pinned: label.pinned), words)
            if label.pinned { pinned.append(entry) } else { rest.append(entry) }
        }
        return pinned + rest
    }

    /// How many earlier chats have the words in the sidebar's search. Nil: none, as far as is known. Its number is nil until all have
    /// been read.
    struct EarlierFound: Equatable { var count: Int? }
    var earlierFound: EarlierFound? {
        guard let asked = GoToQuestion(filter) else { return nil }
        let basis = GoToModel.Basis(self)
        if earlierLast?.basis != basis || earlierLast?.asked != asked {
            earlierLast = (basis, asked, GoTo.find(asked, in: earlierEntries(), most: 0).of)
        }
        guard let found = earlierLast?.count, found > 0 else { return nil }
        return EarlierFound(count: roll.whole && !roll.busy ? found : nil)
    }

    // MARK: Going there

    /// A project's page, with the cursor in its field.
    func go(toProject path: String) {
        guard closeRequest == nil, let project = projects.first(where: { $0.path == path }) else { return }
        search = ""
        visit(project, click: true)
    }
    /// An open chat, at its question where it has one.
    func go(toOpen chat: OpenChat) {
        search = ""
        show(chat, focus: true)
    }
    /// An earlier chat in the Chat view as it was left: its turns are read from its harness's record, and nothing starts until a
    /// message is sent, as for a row of In Chats. One that was last in its terminal opens here too, and ⌘J takes it there.
    func go(toEarlier rolled: RolledChat) {
        search = ""
        if let known = terminals.chats.last(where: { $0.tool == rolled.chat.harness && $0.conversationID == rolled.chat.id }) { return show(known, focus: true) }
        if let project = projects.first(where: { $0.path == rolled.folder }) { select(project) } else { choose(rolled.folder) }
        guard path == rolled.folder else { return }
        reopen(rolled.chat)
    }
    /// Whether an earlier chat's harness still has it. One that is gone leaves the list, and so do the notes on it.
    func stillHas(_ rolled: RolledChat) async -> Bool {
        guard let places = roll.places else { return true }
        let chat = rolled.chat, folder = rolled.folder
        let look = await Histories.reading { ChatRecords.look(chat.harness, chat.id, folder: folder, places: places) }
        guard look == .gone else { return true }
        roll.forget(rolled.id)
        if let label = labels.label(rolled.id) { forgetLabels([(label, .gone)]) }
        return false
    }
    /// Whether the place of an earlier chat's record isn't there now, as with a disk that is away: opened, it would be a chat in which
    /// nothing was ever said.
    func isAway(_ harness: String, _ session: String, folder: String) async -> Bool {
        guard let places = roll.places else { return false }
        return await Histories.reading { ChatRecords.look(harness, session, folder: folder, places: places) } == .away
    }
    /// Its project instead, and why.
    func show(away name: String, of harness: String, in project: String) {
        go(toProject: project)
        notice = "“\(name)” can’t be read right now: the project’s folder or \(self.harness(harness).name)’s own isn’t there."
    }
}

// MARK: - The panel's own state

@MainActor @Observable final class GoToModel {
    let state: PickerState
    /// What is in the field.
    var typed = "" { didSet { if typed != oldValue { find(anew: true) } } }
    private(set) var rows: [GoToRow] = []
    /// How many there are in all, where more were found than are shown.
    private(set) var of = 0
    private(set) var chosen: GoToRow.ID?
    /// In the rows' place, where there are none.
    private(set) var nothing: String?
    /// A chat that was chosen is gone.
    private(set) var gone: String?
    /// Between the choice of an earlier chat and the word of its harness's record.
    private(set) var going = false
    /// Which opening of the panel this is. A choice that still waits for its record's word belongs to the one it was made in.
    @ObservationIgnored private var opening = 0
    @ObservationIgnored private var commands: [GoToCommand] = []
    @ObservationIgnored private var entries: [GoTo.Entry] = []
    @ObservationIgnored private var made: Basis?
    /// Takes the panel away, and gives the window the keyboard. The panel sets it.
    @ObservationIgnored var close: () -> Void = {}
    /// Says a line to VoiceOver.
    @ObservationIgnored var say: (String) -> Void = { _ in }

    /// What the entries were made of.
    struct Basis: Equatable {
        let roll, labels: Int, projects: [String], open: [OpenChat.ID]
        @MainActor init(_ state: PickerState) {
            (roll, labels, projects, open) = (state.roll.version, state.labels.version, state.projects.map(\.path), state.terminals.chats.map(\.id))
        }
    }
    init(_ state: PickerState) { self.state = state }

    /// The panel opens, empty or with words from the sidebar's search. It waits for nothing: what the records say comes under it.
    func open(_ words: String = "", commands: [GoToCommand]) {
        self.commands = commands
        left()
        (gone, made) = (nil, nil)
        state.trailed(sure: true)
        state.roll.look()
        if typed != words { typed = words } else { find(anew: true) }
    }
    /// The panel went, or opens anew: a chat that was chosen before and still waits isn't gone to any more.
    func left() { (opening, going) = (opening + 1, false) }
    /// The list of earlier chats went on, or something in the window changed. What was found for the same letters stays where it is,
    /// and what comes stands under it.
    func more() { find(anew: false) }

    private func find(anew: Bool) {
        if anew { gone = nil }
        guard let asked = GoToQuestion(typed) else {
            if anew || rows.isEmpty { rows = state.goToPlaces() } else { rows = rows.filter(there) }
            of = rows.count
            nothing = nil
            if rows.isEmpty, state.projects.isEmpty, state.terminals.chats.isEmpty { (rows, nothing) = ([GoToRow(folder: ())], "No projects yet.") }
            return choose(anew)
        }
        let basis = Basis(state)
        if made != basis { (entries, made) = (state.goToEntries(commands), basis) }
        let found = GoTo.find(asked, in: entries)
        if anew { rows = found.rows } else {
            // By what they are now: a name may have changed. One that is gone leaves.
            let now = Dictionary(GoTo.find(asked, in: entries, most: .max).rows.map { ($0.id, $0) }) { first, _ in first }
            let stay = rows.compactMap { now[$0.id] }, there = Set(stay.map(\.id))
            rows = Array((stay + found.rows.filter { !there.contains($0.id) }).prefix(GoTo.most))
        }
        of = found.of
        nothing = rows.isEmpty ? none(asked) : nil
        if rows.isEmpty, !state.roll.busy, state.inside.on { rows = [GoToRow(inside: typed.trimmingCharacters(in: .whitespacesAndNewlines))] }
        choose(anew)
    }
    private func there(_ row: GoToRow) -> Bool {
        switch row.what {
        case .project(let project): state.projects.contains { $0.path == project.path }
        case .open(let chat): state.terminals.chats.contains { $0 === chat }
        default: true
        }
    }
    private func choose(_ first: Bool) {
        if first || chosen == nil || !rows.contains(where: { $0.id == chosen }) { chosen = rows.first?.id }
    }
    /// Nothing is called so. Never said while earlier chats are still being read.
    private func none(_ asked: GoToQuestion) -> String {
        if state.roll.busy { return "Nothing yet." }
        // A command that can't be used now is no row, but whoever typed its name hears why there is none.
        let off = commands.enumerated().filter { !$0.element.can }.compactMap { index, command in
            GoToWords(name: command.title, beside: []).fit(asked).map { (fit: $0, index: index, command: command) }
        }.min { ($0.fit, $0.index) < ($1.fit, $1.index) }?.command
        if let off { return "“\(off.title)” is in the \(off.menu) menu, but can’t be used right now." }
        return "Nothing is called “\(typed.trimmingCharacters(in: .whitespacesAndNewlines))”."
    }

    /// At the foot, at the left: one thing, the first that is true.
    var foot: String? {
        if let gone { return gone }
        if let reading = state.roll.reading { return "Reading earlier chats: \(ChatCounts.words(reading.done)) of \(ChatCounts.words(reading.of))" }
        if !state.roll.unsure.isEmpty { return Phrase.list(state.roll.unsure.map { Harness.named($0).name + "’s" }) + " chats can’t be read right now." }
        return of > rows.count ? "\(rows.count) of \(ChatCounts.words(of))" : nil
    }

    // MARK: Keys

    func move(_ step: Int) {
        guard let at = rows.firstIndex(where: { $0.id == chosen }) else { chosen = rows.first?.id; return }
        chosen = rows[min(max(at + step, 0), rows.count - 1)].id
    }
    func point(_ id: GoToRow.ID) { if chosen != id { chosen = id } }

    /// Return, or a click; with ⌘ the project of a chat instead of the chat.
    func go(_ id: GoToRow.ID? = nil, project: Bool = false) {
        guard !going, let row = rows.first(where: { $0.id == id ?? chosen }) else { return }
        guard !project || row.chat else { return }
        switch row.what {
        case .project(let project): close(); state.go(toProject: project.path)
        case .open(let chat):
            close()
            if project { state.go(toProject: state.sidebarPlace(of: chat.folder)) } else { state.go(toOpen: chat) }
        case .command(let command): close(); command.choose()
        case .earlier(let chat, let name, _):
            if project { close(); return state.go(toProject: chat.place) }
            going = true
            let mine = opening
            Task {
                let there = await state.stillHas(chat), away = there ? await state.isAway(chat.chat.harness, chat.chat.id, folder: chat.folder) : false
                guard opening == mine else { return }
                going = false
                guard there else {
                    gone = "That chat is gone. \(state.harness(chat.chat.harness).name) doesn’t have it any more."
                    return
                }
                close()
                if away { state.show(away: name, of: chat.chat.harness, in: chat.place) } else { state.go(toEarlier: chat) }
            }
        case .inside(let words):
            close()
            state.columns = .all
            state.searching = true
            state.search = words
        case .openFolder: close(); state.perform(.openFolder)
        }
    }
}
