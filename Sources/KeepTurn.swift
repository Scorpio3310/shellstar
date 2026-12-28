import Foundation

// Keep as Benchmark Task in a chat: the item under a reply and in the Chat menu, and what its sheet needs of the chat and of
// the app (see BenchOwn.swift and KeepTaskSheet.swift).

/// The person's own tasks as the benchmark's window has them, for a chat that adds one. The app fills it in; without it
/// nothing is kept.
@MainActor struct OwnDesk {
    /// Tries a task and keeps it, in the benchmark's place and shut in as there.
    var keep: @MainActor (OwnDraft, CheckStop, @escaping @Sendable (OwnTrial.Step) async -> Void) async -> BenchOwn.Outcome = { _, _, _ in
        .refused(OwnRefusal("Not kept", "The benchmark is not there."))
    }
    var count: @MainActor () -> Int = { 0 }
    /// The benchmark's window with My Tasks chosen.
    var open: @MainActor () -> Void = {}
}

extension OwnDesk {
    /// `model` makes the benchmark when it is first asked for. A turn is tried there, where a benchmark would check it.
    init(model: @escaping @MainActor () -> BenchWindowModel?, show: @escaping @MainActor () -> Void) {
        self.init(keep: { await model()?.keep($0, stop: $1, say: $2) ?? .stopped }, count: { model()?.listing.tasks.count ?? 0 }, open: {
            if let model = model(), !model.coordinator.phase.busy {
                model.suiteChoice = .own
                model.selection = .new
                model.revealing = true
            }
            show()
        })
    }
}

/// A turn of a chat that is to become a task: what was asked, the files from before it, and the files as it left them.
@MainActor struct KeepTurn {
    let conversation: ChatSessionController
    /// The chat's turns up to this one.
    private let turns: [ChatTurn]
    private let asked: Int

    init?(_ conversation: ChatSessionController, turn: String) {
        let all = conversation.turns
        guard let index = all.firstIndex(where: { $0.id == turn }) else { return nil }
        self.conversation = conversation
        turns = Array(all[...index])
        asked = turns.lastIndex { Self.words($0) != nil } ?? index
    }

    /// What the person asked at the turn's start. Nil for one that the app's own message began, with a failure of the check,
    /// or no message at all: it goes on with what was asked before it.
    static func words(_ turn: ChatTurn) -> String? {
        for item in turn.items where item.parent == nil {
            guard case .user(let message) = item.content else { continue }
            if CheckMessage.isOne(message.text) || AwayWords.isOne(message.text) { return nil }
            let words = ChatUndo.parted(message.text).whole.trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : words
        }
        return nil
    }
    private func range(_ start: KeepTaskEditor.Start) -> ArraySlice<ChatTurn> { start == .chat ? turns[...] : turns[asked...] }
    func words(_ start: KeepTaskEditor.Start) -> String { range(start).compactMap(Self.words).joined(separator: "\n\n") }
    /// Every file that the turns from there on changed.
    func changed(_ start: KeepTaskEditor.Start) async -> [String] {
        var files = Set<String>()
        for turn in range(start) { if case .success(let own) = await conversation.undo.files(of: turn.id) { files.formUnion(own.map(\.shown)) } }
        return files.sorted()
    }
    /// The chat has an earlier message, and it is known how the files were before its first.
    var earlier: Bool { turns[..<asked].contains { Self.words($0) != nil } && opening(.chat) != nil }
    private func opening(_ start: KeepTaskEditor.Start) -> UndoTurn? { conversation.undo.opening(range(start).map(\.id)) }

    func draft(_ choice: KeepTaskEditor.Choice, _ check: ProjectCheck) -> OwnDraft? {
        guard let first = opening(choice.start), let last = conversation.undo.turns[turns[turns.count - 1].id] else { return nil }
        let took = range(choice.start).compactMap { conversation.took[$0.id] }
        return OwnDraft(title: choice.title, words: choice.words, project: conversation.folder, harness: conversation.harness, check: check,
                        seconds: took.isEmpty ? nil : took.reduce(0, +), take: choice.take, pictures: conversation.undo.pictures(from: first, to: last))
    }

    func editor(title: String, check: ProjectCheck, desk: OwnDesk) -> KeepTaskEditor {
        let folder = conversation.folder
        return KeepTaskEditor(project: folder, title: title, check: check, earlier: earlier, port: .init(
            words: { words($0) }, changed: { await changed($0) }, needs: { await ProjectNeeds.find(in: folder) }, size: { await ProjectNeeds.size(of: $0, in: folder) },
            keep: { choice, stop, say in
                guard let draft = draft(choice, check) else { return .refused(OwnRefusal(OwnFault.pictures("There is no copy of the files from before this turn any more."))) }
                return await desk.keep(draft, stop, say)
            }, count: desk.count))
    }
}

extension ChatUndo {
    /// How many files a turn changed, by its id in the chat. Nil where there is no knowing.
    func changed(_ id: String) -> Int? {
        if let turn = turns[id] { return turn.count }
        return unchanged(id) ? 0 : nil
    }
    /// Which of these turns, one after another, has the picture from before all of them: the first one that changed something.
    /// Nil where one before it may have changed something too.
    func opening(_ ids: [String]) -> UndoTurn? {
        for id in ids {
            if let turn = turns[id] { return turn }
            guard unchanged(id) else { return nil }
        }
        return nil
    }
    /// The project before the first of these turns and after the last.
    func pictures(from first: UndoTurn, to last: UndoTurn) -> OwnPictures {
        let store = store
        @Sendable func take(_ id: UUID, _ side: UndoSide, _ target: URL) async throws -> [String] {
            switch await store.takeOut(id, side, to: target) {
            case .success(let aside): return aside.map(\.shown)
            case .failure(let reason): throw OwnFault.pictures(reason.words)
            }
        }
        return OwnPictures(before: { try await take(first.id, .before, $0) }, after: { try await take(last.id, .after, $0) })
    }
}

extension PickerState {
    /// Whether a turn of a chat can be kept as a task. Asked by the menu under each reply: nothing of it may change with
    /// every word that comes.
    func keeps(_ conversation: ChatSessionController, _ turn: String) -> OwnTurn {
        let check = checks.isEmpty ? nil : check(for: conversation.folder)
        return OwnTurn.of(changed: conversation.undo.changed(turn), check: check?.on == true ? check : nil)
    }
    /// The same for the chat shown and its newest turn, for the Chat menu. Nil where there is no turn that is over.
    var keepsNewest: OwnTurn? {
        guard let chat = terminals.shown else { return nil }
        guard let conversation = chat.conversation else { return .gone }
        return conversation.turns.last { $0.stop != nil }.map { keeps(conversation, $0.id) }
    }
    func keepNewest() {
        guard let chat = terminals.shown, let turn = chat.conversation?.turns.last(where: { $0.stop != nil }) else { return }
        keepTask(chat, turn.id)
    }
    /// The sheet for a turn.
    func keepTask(_ chat: OpenChat, _ turn: String) {
        guard let conversation = chat.conversation, keeps(conversation, turn) == .ready, let check = check(for: chat.folder), let kept = KeepTurn(conversation, turn: turn) else { return }
        keeping?.close()
        keeping = kept.editor(title: SidebarWords.title(chat), check: check, desk: ownDesk)
    }
    /// The sheet has closed, whichever way: a try ends with it.
    func closeKeeping() {
        keeping?.close()
        keeping = nil
    }
}

extension BenchWindowModel {
    /// Try and Keep in a chat's sheet. The check has to do without what a benchmark's check does without: the project itself,
    /// and the other tasks.
    func keep(_ draft: OwnDraft, stop: CheckStop, say: @escaping @Sendable (OwnTrial.Step) async -> Void) async -> BenchOwn.Outcome {
        guard let own else { return .refused(OwnRefusal("Not kept", "The benchmark is not there.")) }
        // Before anything is looked for on the disk.
        do { try BenchOwn.sound(draft) } catch { return .refused(OwnRefusal(error)) }
        guard !ownLocked else { return .refused(OwnRefusal("Not kept: the benchmark is busy", "Try again once it is done.")) }
        trial = stop
        defer { if trial === stop { trial = nil } }
        guard let trial = await tried([], in: draft.project) else { return .refused(OwnRefusal("Not kept", "The places that hold its answer are not known.")) }
        let outcome = await own.keep(draft, trial: trial, stop: stop, say: say)
        readOwn()
        return outcome
    }
    /// How a task is tried: as the benchmark runs checks, with its shell, its place and all that it shuts.
    func tried(_ tasks: [OwnTask], in project: String? = nil) async -> OwnTrial? {
        guard let places = await coordinator.places(tasks) else { return nil }
        let runner = coordinator.runner
        let environment = runner.environment.filter { key, _ in !ChatEnvironment.foreign.contains(key) && !ChatEnvironment.foreignPrefixes.contains(where: key.hasPrefix) }
        return OwnTrial(shell: runner.shell, environment: environment, root: runner.root, hidden: runner.hidden + places.all + (project.map(OwnPlaces.folders) ?? []))
    }
}
