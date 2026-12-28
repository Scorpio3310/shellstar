import Foundation
import Observation

/// Search Inside Chats as the window and Settings show it: whether it is on, what the words typed in the sidebar's
/// search were said in, and how the index stands. The index itself is `ChatIndex`. It is off until the person says yes
/// to the question (`turnOn`), and off again once the index is deleted: that the index's folder is there is the only
/// record of it, so that there is never an index that nobody turned on.
@MainActor @Observable final class ChatSearch {
    /// What the app tells when it is asked.
    struct Source {
        /// The folders of the projects that the app lists, with the worktrees it made.
        var folders: @MainActor () -> [String]
        /// The Chat view's conversations, which some harnesses' lists leave out.
        var views: @MainActor () -> [ViewChat]
        /// Whether a project's name has these words: then Return is the project's, not the first row's here.
        var named: @MainActor (String) -> Bool = { _ in false }
        /// The person's own name for a conversation, and the conversations they hid, by `ChatHit.id` (`ChatLabels`).
        var called: @MainActor (String) -> String? = { _ in nil }
        var hidden: @MainActor () -> Set<String> = { [] }
    }
    /// How many chats the sidebar shows, and how many Show All does.
    static let few = 5, many = 200
    /// The row that offers it was put away for good.
    static let putAway = "SearchInsideChatsPutAway"

    private(set) var on = false
    /// Whether the sidebar may offer it while it is off.
    private(set) var offered: Bool
    private(set) var standing = ChatIndex.Standing()
    /// What is looked for, without the space around it.
    private(set) var typed = ""
    /// What was found for the words typed last, or, until that is known, for those before them.
    private(set) var answer: ChatIndex.Answer?
    /// The row the keyboard is on: the first one, unless a project has the words in its name. Nil while it is on a
    /// project or a chat of the list above.
    var chosen: ChatHit.ID?
    /// The index is being deleted.
    private(set) var deleting = false
    /// The index could not be deleted.
    private(set) var stuck = false
    /// Every chat found, for Show All. Nil while its list is closed.
    private(set) var all: ChatIndex.Answer?

    @ObservationIgnored var source: Source
    @ObservationIgnored private let folder: URL?
    @ObservationIgnored private let places: ChatRecords.Places?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let free: @Sendable (URL) -> Int64
    /// How long after the last key the question is asked.
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private var index: ChatIndex?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var again: Task<Void, Never>?
    @ObservationIgnored private(set) var working = false
    /// The words for which a row was chosen: someone who left the rows is not brought back as more are found.
    @ObservationIgnored private var placed = ""
    /// The folders of the last look, and when it was.
    @ObservationIgnored private var looked: (folders: [String], at: ContinuousClock.Instant)?

    /// Without a folder or without places there is nothing to search: the row is not offered and Settings' switch is off.
    init(folder: URL?, places: ChatRecords.Places?, defaults: UserDefaults, pause: Duration = .milliseconds(80),
         free: @escaping @Sendable (URL) -> Int64 = ChatIndex.freeSpace, source: Source = Source(folders: { [] }, views: { [] })) {
        self.folder = places == nil ? nil : folder
        self.places = places
        self.defaults = defaults
        self.pause = pause
        self.free = free
        self.source = source
        offered = !defaults.bool(forKey: ChatSearch.putAway)
    }
    /// The app's own. In the checks it has no records to look in: they hand theirs in.
    static func standard() -> ChatSearch {
        #if TESTING
        ChatSearch(folder: nil, places: nil, defaults: .standard)
        #else
        ChatSearch(folder: ChatIndex.standardFolder, places: .standard, defaults: .standard)
        #endif
    }

    var available: Bool { folder != nil }

    // MARK: On and off

    /// As the app starts: one that is on goes through the records, so that what is gone from them is gone here, and one
    /// that was not finished goes on where it was.
    func begin() {
        guard let folder, index == nil, ChatIndex.there(folder) else { return }
        open(folder)
        index?.wake()
        look()
    }
    /// The person said yes to the question.
    func turnOn() {
        guard let folder, !on else { return }
        stuck = false
        open(folder)
        look(make: true)
        ask()
    }
    /// Deletes the index. The switch stays on while it could not be deleted.
    func turnOff() async {
        guard let folder, on, !deleting else { return }
        deleting = true
        clear()
        let gone = if let index { await index.delete() } else { ChatIndex.wipe(folder) }
        index = nil
        looked = nil
        standing = ChatIndex.Standing()
        deleting = false
        on = !gone
        stuck = !gone
        if !gone { open(folder); index?.wake() }
    }
    /// ✕ on the row that offers it.
    func dismiss() {
        offered = false
        defaults.set(true, forKey: ChatSearch.putAway)
    }
    /// Make It Again, beside "The index could not be read."
    func remake() {
        standing = ChatIndex.Standing()
        answer = nil
        index?.remake(source.folders(), views: source.views())
    }
    private func open(_ folder: URL) {
        guard let places else { return }
        let index = ChatIndex(folder: folder, places: places, free: free) { [weak self] standing in
            Task { @MainActor in self?.heard(standing) }
        }
        index.hold(working)
        self.index = index
        on = true
    }

    /// What the index says of itself.
    private func heard(_ now: ChatIndex.Standing) {
        guard on, !deleting else { return }
        guard now.trouble != .gone else {
            // Another copy of the app deleted it.
            index = nil
            on = false
            looked = nil
            standing = ChatIndex.Standing()
            answer = nil
            return
        }
        let last = standing
        if standing != now { standing = now }
        // What is read can be found already: while something is looked for, it is asked again, now and then.
        guard !typed.isEmpty, now.chats != last.chats || now.made != last.made, again == nil else { return }
        again = Task { [weak self] in
            try? await Task.sleep(for: now.made ? .zero : .seconds(1))
            guard let self, !Task.isCancelled else { return }
            self.again = nil
            self.ask(after: .zero)
        }
    }

    // MARK: Looking at the records

    /// Asks the index to go through the records.
    func look(make: Bool = false) {
        guard let index else { return }
        let folders = source.folders()
        looked = (folders, .now)
        index.look(folders, views: source.views(), make: make)
    }
    /// A chat works, or none does any more.
    func hold(_ working: Bool) {
        guard self.working != working else { return }
        self.working = working
        index?.hold(working)
    }
    /// A turn ended in a chat of the Chat view.
    func ended(harness: String, session: String, folder: String, title: String) {
        index?.ended(harness: harness, session: session, folder: folder, title: title)
    }
    func quit() {
        asking?.cancel()
        index?.stop()
    }

    // MARK: Looking for words

    /// The words in the sidebar's search changed.
    func type(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words != typed else { return }
        let began = typed.isEmpty
        typed = words
        (chosen, placed) = (nil, "")
        guard on, !words.isEmpty else { return clear() }
        // The records that changed since are read as a search begins, at most once in a while unless the folders changed.
        if began, looked.map({ $0.folders != source.folders() || $0.at.duration(to: .now) > .seconds(20) }) ?? true { look() }
        guard ChatWords.enough(words) else {
            asking?.cancel()
            index?.quiet()
            answer = nil
            return
        }
        ask()
    }
    private func clear() {
        asking?.cancel()
        again?.cancel()
        again = nil
        index?.quiet()
        answer = nil
        all = nil
        chosen = nil
    }
    private func ask(after wait: Duration? = nil) {
        asking?.cancel()
        guard on, let index, ChatWords.enough(typed) else { return }
        let words = typed, folders = source.folders(), hidden = source.hidden(), wait = wait ?? pause
        asking = Task { [weak self] in
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard !Task.isCancelled, let answer = await index.find(words, in: folders, most: ChatSearch.few, leaving: hidden) else { return }
            guard let self, !Task.isCancelled, self.typed == words, self.on else { return }
            self.show(answer)
        }
    }
    /// With the person's own names. Never with one that was hidden while the question was out.
    private func called(_ answer: ChatIndex.Answer) -> ChatIndex.Answer {
        var answer = answer
        let hidden = source.hidden(), count = answer.hits.count
        answer.hits.removeAll { hidden.contains($0.id) }
        answer.chats -= count - answer.hits.count
        for index in answer.hits.indices { answer.hits[index].named = source.called(answer.hits[index].id) }
        return answer
    }
    /// A chat was named, or hidden, or shown again: the rows on show say so at once, and the number with them.
    func relabelled() {
        guard on, answer != nil || all != nil else { return }
        if let answer { self.answer = called(answer) }
        if let all { self.all = called(all) }
        if let chosen, !(all?.hits ?? hits).contains(where: { $0.id == chosen }) { self.chosen = nil }
        ask(after: .zero)
    }
    private func show(_ found: ChatIndex.Answer) {
        let answer = called(found)
        if self.answer != answer { self.answer = answer }
        if let chosen, !answer.hits.contains(where: { $0.id == chosen }) { self.chosen = answer.hits.first?.id }
        guard placed != typed, let first = answer.hits.first else { return }
        placed = typed
        if chosen == nil, !source.named(typed) { chosen = first.id }
    }
    /// Returns when the words typed last are answered. Only the checks wait for it.
    func settled() async {
        while let asking, !asking.isCancelled {
            await asking.value
            if asking == self.asking { return }
        }
    }
    /// The index's own work, for the checks.
    func rested() async { await index?.settled() }

    /// Show All: every chat it was said in.
    func showAll() async {
        guard on, let index else { return }
        let words = typed
        guard let found = await index.find(words, in: source.folders(), most: ChatSearch.many, all: true, leaving: source.hidden()), typed == words else { return }
        let answer = called(found)
        all = answer
        if chosen == nil || !answer.hits.contains(where: { $0.id == chosen }) { chosen = answer.hits.first?.id }
    }
    func closeAll() { all = nil }

    /// Before a row is opened its conversation is looked at again. False when it is gone: it leaves the index at once,
    /// and the rows.
    func stillThere(_ hit: ChatHit) async -> Bool {
        guard let places else { return false }
        let look = await Histories.reading { ChatRecords.look(hit.harness, hit.session, folder: hit.folder, places: places) }
        guard look == .gone else { return true }
        index?.forget(harness: hit.harness, session: hit.session)
        func without(_ answer: ChatIndex.Answer?) -> ChatIndex.Answer? {
            guard var answer, let at = answer.hits.firstIndex(where: { $0.id == hit.id }) else { return answer }
            answer.hits.remove(at: at)
            answer.chats -= 1
            return answer
        }
        answer = without(answer)
        all = without(all)
        if chosen == hit.id { chosen = nil }
        return false
    }

    // MARK: What the sidebar shows

    /// What stands under the sidebar's own results.
    enum Below: Equatable {
        case nothing
        /// "Search inside chats too", with Turn On… and ✕.
        case offer
        /// The section In Chats.
        case chats
    }
    var below: Below {
        guard available, !typed.isEmpty, !deleting else { return .nothing }
        return on ? ChatWords.enough(typed) ? .chats : .nothing : offered ? .offer : .nothing
    }
    /// The index is being made for the first time, and how far it is, from 0 to 1.
    var making: Double? {
        guard on, !standing.made, standing.trouble == nil else { return nil }
        return Double(standing.done) / Double(max(standing.of, 1))
    }
    /// In how many chats the words were said: "Found in 3 Chats". Nil when in none, and where that is not known yet.
    var found: String? {
        guard !hits.isEmpty, let answer else { return nil }
        // Of words that were said very often only the newest places were weighed (`ChatIndex.weighed`).
        return answer.capped ? "Found in Chats" : answer.chats == 1 ? "Found in 1 Chat" : "Found in \(answer.chats.formatted(.number.locale(Locale(identifier: "en_US")))) Chats"
    }
    var hits: [ChatHit] { below == .chats ? answer?.hits ?? [] : [] }
    var hit: ChatHit? { (all?.hits ?? hits).first { $0.id == chosen } }

    /// The arrows, in the rows of the section. False when there is none that way: above the first is the list of
    /// projects, and the last is the end.
    func move(_ step: Int) -> Bool {
        let ids = (all?.hits ?? hits).map(\.id)
        guard let at = chosen.flatMap(ids.firstIndex) else {
            guard step > 0, let first = ids.first else { return false }
            chosen = first
            return true
        }
        guard ids.indices.contains(at + step) else {
            if step < 0, all == nil { chosen = nil; return false }
            return true
        }
        chosen = ids[at + step]
        return true
    }

    #if TESTING
    /// The pictures' made-up states.
    func pretend(on: Bool, typed: String, answer: ChatIndex.Answer?, standing: ChatIndex.Standing, all: ChatIndex.Answer? = nil, chosen: ChatHit.ID? = nil) {
        (self.on, self.typed, self.answer, self.standing, self.all, self.chosen) = (on, typed, answer, standing, all, chosen)
    }
    #endif
}

// MARK: The place in the chat

extension ChatFinding {
    /// Where a place that was found is in the conversation as it is open now: its block, and which of the find bar's
    /// matches is there, or comes next where ⌘F marks none in it. The block's id alone does not say it: a chat that is
    /// open has other ids than the same one read from its records. So the block is the one with the same words at its
    /// beginning, of several the one with the same id, or else the nearest to where it was. Nil when none is like it.
    static func spot(_ spot: ChatSpot, in blocks: [ChatBlock], matches: [ChatFindMatch]) -> (block: String, match: Int?)? {
        guard !blocks.isEmpty else { return nil }
        func found(_ block: ChatBlock) -> (String, Int?) {
            let from = blocks.firstIndex { $0.id == block.id } ?? 0, later = Set(blocks[from...].map(\.id))
            return (block.id, matches.firstIndex { $0.block == block.id } ?? matches.firstIndex { later.contains($0.block) })
        }
        let own = blocks.first { $0.id == spot.block }
        if spot.files { return own.map(found) }
        let words = blocks.map { ChatPiece.texts($0).joined(separator: "\n") }, said = words.indices.filter { !words[$0].isEmpty }
        let alike = said.enumerated().filter { !spot.text.isEmpty && words[$0.element].hasPrefix(spot.text) }
        let place = alike.first { blocks[$0.element].id == spot.block } ?? alike.min { abs($0.offset - spot.at) < abs($1.offset - spot.at) }
        return (place.map { blocks[$0.element] } ?? own).map(found)
    }
}
