import Foundation
import Synchronization

/// Undo a Turn in a whole conversation, with an engine that runs no program: the picture goes before the message, the
/// turn that ends has its card, and the next message says what was undone. Part of SHELLSTAR_TEST_ONLY=undo.
extension Tests {
    @MainActor static func undoWired(_ root: URL) async throws {
        let base = root.appendingPathComponent("wired"), project = base.appendingPathComponent("project").path
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws { try text.write(toFile: project + "/" + name, atomically: false, encoding: .utf8) }
        func read(_ name: String) -> String? { try? String(contentsOfFile: project + "/" + name, encoding: .utf8) }
        try write("a.txt", "1\n")
        var limits = UndoLimits()
        limits.message = .seconds(120); limits.later = .seconds(120)
        let keeper = UndoKeeper(base.appendingPathComponent("Undo"), limits: limits, tools: UndoFuzz.tools(base))
        let fake = FakeChatEngine()
        let chat = ChatSessionController(harness: "claude", folder: project, model: "m", session: nil, copies: keeper) { _ in fake }
        let undo = chat.undo
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(120)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        /// A turn from its message to its end, with what a command of the harness's does meanwhile. Its id.
        func turn(_ text: String, _ stop: ChatTurn.Stop = .endTurn, _ body: () throws -> Void) async throws -> String {
            let before = chat.turns.count
            try await chat.send(text)
            guard await until({ chat.turns.count > before && chat.busy }) else { throw UndoFault("the turn did not begin") }
            try body()
            await fake.say(.turnEnded(stop, usage: nil))
            guard await until({ !chat.busy }), let id = chat.turns.last?.id else { throw UndoFault("the turn did not end") }
            _ = await undo.result(of: id)
            return id
        }
        func cards(_ kept: ChatBlock.Kept? = nil) -> [String] {
            ChatBlock.placed(chat.turns, folder: project, undoable: Set(undo.turns.keys), kept: kept).compactMap { if case .changes(let turn, _) = $0.block { turn } else { nil } }
        }

        let first = try await turn("Add codes") { try write("a.txt", "2\n"); try write("new.txt", "new\n") }
        check(undo.turns[first]?.files.map(\.shown) == ["a.txt", "new.txt"] && undo.turns[first]?.session == chat.session && cards() == [first],
              "A turn whose commands alone changed files has a card, and is the conversation's")
        let quiet = try await turn("What is it?") {}
        check(undo.turns[quiet] == nil && cards() == [first], "One that changed nothing has none")
        // What the header's count goes by.
        var moved = 0
        undo.moved = { moved += 1 }
        await undo.undo(first, edits: ChatUndo.edits(chat.turns[0]))
        check(undo.asking?.id == first && moved == 0, "Undo asks, as a command changed the files")
        await undo.confirm(Set(undo.asking?.plan.files.map(\.path) ?? []))
        check(read("a.txt") == "1\n" && read("new.txt") == nil && undo.card(first, files: [], busy: chat.busy).undo == .undone && moved == 1, "And puts them back, and says that files moved")
        await undo.redo(first)
        check(read("a.txt") == "2\n" && moved == 2, "So does Redo")
        await undo.undo(first, edits: [])
        await undo.confirm(Set(undo.asking?.plan.files.map(\.path) ?? []))
        check(read("a.txt") == "1\n" && read("new.txt") == nil && moved == 3, "and Undo once more")

        // The next message says so to the harness, once, and the person's bubble does not.
        let next = try await turn("Try it without.") { try write("a.txt", "3\n") }
        let told = "send Try it without.\n\n(I undid your changes to a.txt and new.txt. They are as they were before that message.)"
        let went = await fake.asked.last
        check(went == told, "The next message tells the harness: \(went ?? "nothing")")
        let bubble = chat.turns.last?.items.lazy.compactMap { if case .user(let message) = $0.content { message.text } else { nil } }.first ?? ""
        check(ChatUndo.parted(bubble, harness: "Claude Code") == .init(text: "Try it without.", notes: ["Claude Code was told that 2 files were undone"]), "Under the bubble, not in it")
        let stopped = try await turn("Go on.", .cancelled) { try write("a.txt", "4\n") }
        let after = await fake.asked.last
        check(after == "send Go on." && Set(cards()) == [first, next, stopped], "Once, and a turn that was stopped can be undone too")

        // While another chat has the engine the message waits, and so does its picture: what changes meanwhile is no part of
        // the turn that it begins.
        let line = ChatTurns(), own = UUID(), other = UUID(), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) }), work = UndoLine()
        work.facts = [ChatTurns.Fact(id: own, name: "project", folder: project, engine: engine), ChatTurns.Fact(id: other, name: "shop", folder: "/p/shop", engine: engine, state: .working)]
        line.facts = { work.facts }
        line.step = .seconds(3600)
        chat.line = ChatLinePlace(turns: line, chat: own)
        try await chat.send("And now?")
        check(chat.held != nil && !chat.busy && chat.queued.count == 1, "The message waits for the other chat")
        try write("a.txt", "4, and mine\n")
        let count = chat.turns.count
        work.facts[1].state = .resting
        line.look()
        check(await until { chat.turns.count > count && chat.busy }, "And goes once that is done")
        try write("b.txt", "b\n")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !chat.busy }
        let waited = chat.turns.last?.id ?? ""
        _ = await undo.result(of: waited)
        check(undo.turns[waited]?.files.map(\.shown) == ["b.txt"], "The picture is of the moment the message went, not of when it was written")
        chat.line = nil
        try write("a.txt", "4\n")

        // Nothing is undone while a turn runs, and the program that goes in the middle of one ends it.
        try await chat.send("And on.")
        _ = await until { chat.busy }
        await undo.undo(stopped, edits: [])
        check(read("a.txt") == "4\n" && undo.card(stopped, files: [], busy: chat.busy).blocked == ChatTurnChanges.wait, "While a turn runs nothing moves")
        try write("a.txt", "5\n")
        let cut = chat.turns.last?.id ?? ""
        await chat.end()
        check(await until { !chat.busy }, "The program ends")
        _ = await undo.result(of: cut)
        check(undo.turns[cut]?.files.map(\.shown) == ["a.txt"], "What a turn changed until its program went can be undone")
        await undo.undo(cut, edits: [.writing("5\n", path: project + "/a.txt", previous: "4\n")])
        check(read("a.txt") == "4\n", "Also with no program running")

        // Another start of the app: the same conversation, read from the records.
        let again = ChatSessionController(harness: "claude", folder: project, model: "m", session: chat.session, copies: UndoKeeper(keeper.base, limits: limits, tools: keeper.tools)) { _ in FakeChatEngine() }
        again.load(ChatHistory(turns: chat.turns))
        check(await until { again.undo.turns.count == 5 } && Set(again.undo.turns.keys) == [first, next, stopped, waited, cut], "After the app's next start the turns can still be undone: \(again.undo.turns.keys.sorted())")
        check(again.undo.untold.undone == ["a.txt"], "And what was undone last is still to be told")
        try await undoQuit(root)
        try await undoReasons(root)
    }

    /// Never silence: what a turn that ran a command says when its picture takes long, and when there is none.
    @MainActor private static func undoReasons(_ root: URL) async throws {
        let base = root.appendingPathComponent("reasons"), project = base.appendingPathComponent("project").path
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        try "1\n".write(toFile: project + "/a.txt", atomically: false, encoding: .utf8)
        let slow = Mutex(false), full = Mutex(false)
        var limits = UndoLimits(), tools = UndoFuzz.tools(base)
        limits.message = .seconds(120)
        tools.free = { _ in
            if slow.withLock({ $0 }) { usleep(2_500_000) }
            return full.withLock { $0 } ? 0 : .max
        }
        let keeper = UndoKeeper(base.appendingPathComponent("Undo"), limits: limits, tools: tools), fake = FakeChatEngine()
        let chat = ChatSessionController(harness: "claude", folder: project, model: "m", session: nil, copies: keeper) { _ in fake }, undo = chat.undo
        func until(_ done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(120)
            while !done() {
                if ContinuousClock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        func turn(_ text: String, kind: ChatToolCall.Kind = .execute, _ body: () throws -> Void) async throws -> String {
            let before = chat.turns.count
            try await chat.send(text)
            _ = await until { chat.turns.count > before && chat.busy }
            await fake.say(.toolStarted(id: text, name: "Bash", kind: kind, title: "make"), .toolFinished(id: text, output: "", failed: false))
            try body()
            await fake.say(.turnEnded(.endTurn, usage: nil))
            _ = await until { !chat.busy }
            return chat.turns.last?.id ?? ""
        }
        func write(_ text: String) throws { try text.write(toFile: project + "/a.txt", atomically: false, encoding: .utf8) }

        let first = try await turn("One") { slow.withLock { $0 = true }; try write("2\n") }
        check(await until { undo.preparing == [first] }, "A picture that takes longer than a second is said")
        check(undo.card(first, files: [.writing("2\n", path: project + "/a.txt")], busy: false).undo == .preparing, "On the card of the turn")
        slow.withLock { $0 = false }
        _ = await undo.result(of: first)
        check(undo.preparing.isEmpty && undo.card(first, files: [], busy: false).undo == .can && undo.carded == [first], "And then Undo is there")

        let second = try await turn("Two") { full.withLock { $0 = true }; try write("3\n") }
        let answer = await undo.result(of: second), card = undo.card(second, files: [], busy: false)
        check(answer == .failure(.space) && card.heading == "Files may have changed" && card.foot == "Can’t be undone: there is too little space left on this Mac to keep copies.", "With no room for copies the turn says so: \(card.foot ?? "nothing")")
        check(undo.carded == [first, second] && undo.turns[second] == nil && undo.kept.count == 1, "It has a card, and nothing counts with it as a turn that can be undone")
        check(ChatBlock.placed(chat.turns, folder: project, undoable: undo.carded).contains { if case .changes(second, _) = $0.block { true } else { false } }, "In the column too")
        let third = try await turn("Three", kind: .read) {}
        _ = await undo.result(of: third)
        check(!undo.carded.contains(third), "A turn that only read has nothing to say")
        full.withLock { $0 = false }

        // The message goes before the picture is there, and the harness is quicker still.
        var short = UndoLimits()
        short.message = .milliseconds(200)
        let quick = UndoKeeper(base.appendingPathComponent("Quick"), limits: short, tools: tools), hasty = FakeChatEngine()
        let other = ChatSessionController(harness: "claude", folder: project, model: "m", session: nil, copies: quick) { _ in hasty }
        await quick.store(project).warm()
        slow.withLock { $0 = true }
        try await other.send("Four")
        _ = await until { other.busy }
        await hasty.say(.toolStarted(id: "4", name: "Bash", kind: .execute, title: "make"), .toolFinished(id: "4", output: "", failed: false))
        try write("4\n")
        slow.withLock { $0 = false }
        await hasty.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !other.busy }
        let fourth = other.turns.last?.id ?? "", late = await other.undo.result(of: fourth), shown = other.undo.card(fourth, files: [], busy: false)
        check(late == .failure(.late) && shown.heading == "1 file changed" && shown.undo == .none && shown.foot == "Can’t be undone: its files changed before they could be copied. By a command it ran, or by you meanwhile.",
              "A turn that was quicker than its picture says so: \(shown.heading), \(shown.foot ?? "nothing")")
        let opened = await other.undo.difference(UndoPath("a.txt"), in: fourth)
        check(opened?.added == 1 && opened?.removed == 1, "And its card opens to what changed")

        let again = ChatSessionController(harness: "claude", folder: project, model: "m", session: chat.session, copies: UndoKeeper(keeper.base, limits: limits, tools: UndoFuzz.tools(base))) { _ in FakeChatEngine() }
        again.load(ChatHistory(turns: chat.turns))
        check(await until { again.undo.carded == [first, second] } && again.undo.without[second]?.missing == .space, "The next start says the same")
    }

    /// The app quits while a turn is at work, and the picture after it takes a moment.
    @MainActor private static func undoQuit(_ root: URL) async throws {
        let base = root.appendingPathComponent("quit"), project = base.appendingPathComponent("project").path
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        func write(_ name: String, _ text: String) throws { try text.write(toFile: project + "/" + name, atomically: false, encoding: .utf8) }
        try write("a.txt", "1\n")
        let slow = Mutex(false)
        var limits = UndoLimits(), tools = UndoFuzz.tools(base)
        limits.message = .seconds(120); limits.later = .seconds(120)
        tools.free = { _ in
            if slow.withLock({ $0 }) { usleep(400_000) }
            return .max
        }
        let keeper = UndoKeeper(base.appendingPathComponent("Undo"), limits: limits, tools: tools), fake = FakeChatEngine()
        let chat = ChatSessionController(harness: "claude", folder: project, model: "m", session: nil, copies: keeper) { _ in fake }
        try await chat.send("Add a line")
        let end = ContinuousClock.now + .seconds(120)
        while !chat.busy, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        try write("a.txt", "1\n2\n")
        try write("new.txt", "new\n")
        check(!keeper.isEnding, "While the turn runs there is nothing to wait for")
        slow.withLock { $0 = true }
        await chat.end()
        check(keeper.isEnding, "The chat has ended, and the picture after its turn is still being taken")
        await keeper.settled(within: .milliseconds(1))
        check(keeper.isEnding, "The wait has an end of its own")
        await keeper.settled()
        check(!keeper.isEnding, "And is over once the picture is taken")
        let next = UndoKeeper(keeper.base, limits: limits, tools: UndoFuzz.tools(base)).store(project)
        let turns = await next.turns(harness: "claude", session: chat.session)
        check(turns.map { $0.files.map(\.shown) } == [["a.txt", "new.txt"]], "The next start has the turn that the quit cut short: \(turns.map { $0.files.map(\.shown) })")
        guard let turn = turns.first else { return }
        check(try await next.undo(turn.id).get().done == ["a.txt", "new.txt"] && (try? String(contentsOfFile: project + "/a.txt", encoding: .utf8)) == "1\n", "And can undo it")
    }
}
/// The chats of a line, as a check sets them.
@MainActor private final class UndoLine { var facts: [ChatTurns.Fact] = [] }
