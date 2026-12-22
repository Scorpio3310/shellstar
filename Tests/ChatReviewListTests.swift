import Foundation
import Synchronization

/// What a turn changed, on its card, in Review and in Undo: one list with one set of numbers, also of what a command wrote,
/// deleted or moved, and what is taken back of it. Real files and a real git. Part of SHELLSTAR_TEST_ONLY=undo ("review").
extension Tests {
    /// A chat in a project of its own, whose harness edits files and runs commands.
    @MainActor private final class ReviewBench {
        let bench: UndoBench
        let keeper: UndoKeeper
        let engine = FakeChatEngine()
        let chat: ChatSessionController
        private var number = 0

        init(_ root: URL, _ name: String) throws {
            bench = try UndoBench(root, name)
            var limits = UndoLimits()
            limits.message = .seconds(120)
            keeper = UndoKeeper(bench.base.appendingPathComponent("Undo"), limits: limits, tools: bench.tools)
            let engine = engine
            chat = ChatSessionController(harness: "claude", folder: bench.project, model: "m", session: nil, copies: keeper) { _ in engine }
        }
        func until(_ done: () -> Bool) async throws {
            let end = ContinuousClock.now + .seconds(120)
            while !done() {
                if ContinuousClock.now >= end { throw UndoFault("it did not come") }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        /// A turn: what the harness edits, each written and said, and what its command does.
        @discardableResult func turn(_ edits: [DiffModel] = [], _ command: () throws -> Void = {}) async throws -> String {
            number += 1
            let before = chat.turns.count
            try await chat.send("Change \(number)")
            try await until { chat.turns.count > before && chat.busy }
            for (index, edit) in edits.enumerated() {
                let id = "edit-\(number)-\(index)"
                await engine.say(.toolStarted(id: id, name: "Edit", kind: .edit, title: edit.path), .toolUpdated(id: id, ChatToolUpdate(diffs: [edit])), .toolFinished(id: id, output: "", failed: false))
            }
            await engine.say(.toolStarted(id: "run-\(number)", name: "Bash", kind: .execute, title: "make"), .toolFinished(id: "run-\(number)", output: "", failed: false))
            try command()
            await engine.say(.turnEnded(.endTurn, usage: nil))
            try await until { !chat.busy }
            let id = chat.turns.last?.id ?? ""
            _ = await chat.undo.result(of: id)
            await chat.undo.read()
            return id
        }
        func card(_ turn: String) -> ChatTurnChanges {
            let said = chat.turns.first { $0.id == turn }.map { ChatRevert.remaining(ChatChanges.of($0, in: bench.project), reverted: chat.reverted) } ?? []
            return chat.undo.card(turn, files: said, said: chat.said(turn), busy: false, taken: chat.taken)
        }
        /// Whether a turn has its card in the column still.
        func shows(_ turn: String) -> Bool {
            ChatBlock.placed(chat.turns, folder: bench.project, reverted: chat.reverted, undoable: chat.undo.carded, emptied: chat.emptied).contains {
                if case .changes(turn, _) = $0.block { true } else { false }
            }
        }
        var names: [String] { chat.standing.map { ChatRevert.relative($0.path, folder: bench.project) } }
        func file(_ name: String) -> DiffModel? { chat.standing.first { ChatRevert.relative($0.path, folder: bench.project) == name } }
        func sum() -> (Int, Int, Int) { let all = chat.standing; return (all.count, all.reduce(0) { $0 + $1.added }, all.reduce(0) { $0 + $1.removed }) }
        func same(_ turn: String) -> Bool { let card = card(turn), all = sum(); return card.count == all.0 && card.added == all.1 && card.removed == all.2 }
        /// What git says is not as it was committed.
        func dirt() throws -> [String] { try bench.git(["status", "--porcelain", "--untracked-files=all"]).split(separator: "\n").map(String.init) }
    }

    @MainActor static func undoReview(_ root: URL) async throws {
        let it = try ReviewBench(root, "review"), bench = it.bench, chat = it.chat
        try bench.repository()
        let server = (1 ... 40).map { "// line \($0)\n" }.joined()
        try bench.write("server.ts", server)
        try bench.write("old notes.txt", "one\ntwo\n")
        // As a command leaves them: no line break at the end, and one that runs.
        try bench.write("gone.sh", "#!/bin/sh\necho gone", 0o755)
        try bench.write("moved.txt", "moved\n")
        try Data([0, 1, 2, 255, 0, 7]).write(to: URL(fileURLWithPath: bench.path("logo.bin")))
        try bench.write("windows.txt", "a\r\nb\r\nc\r\n")
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "First"])
        await it.keeper.store(bench.project).warm()

        // The harness edits two files, one of them twice, and writes one outside; its command writes, deletes, moves and more.
        let outside = bench.base.appendingPathComponent("outside.txt").path
        let first = server.replacingOccurrences(of: "// line 3\n", with: "// third\n"), second = first.replacingOccurrences(of: "// line 30\n", with: "")
        let turn = try await it.turn([.replacing("// line 3\n", with: "// third\n", path: bench.path("server.ts"), line: 3), .replacing("// line 30\n", with: "", path: bench.path("server.ts"), line: 30),
                                      .replacing("two\n", with: "", path: bench.path("old notes.txt"), line: 2), .writing("out\n", path: outside)]) {
            try bench.write("server.ts", second)
            try bench.write("old notes.txt", "one\n")
            try "out\n".write(toFile: outside, atomically: false, encoding: .utf8)
            try bench.write("new/by-command.txt", "made by a command\n")
            try fm.removeItem(atPath: bench.path("gone.sh"))
            try fm.moveItem(atPath: bench.path("moved.txt"), toPath: bench.path("moved-away.txt"))
            try Data([9, 9, 0, 1]).write(to: URL(fileURLWithPath: bench.path("logo.bin")))
            try bench.write("windows.txt", "a\r\nB\r\nc\r\n")
            try bench.write("empty.txt", "")
        }
        let files = ["empty.txt", "gone.sh", "logo.bin", "moved-away.txt", "moved.txt", "new/by-command.txt", "old notes.txt", "server.ts", "windows.txt", outside]
        check(it.names.sorted() == files.sorted(), "Review lists every file, also what a command wrote, deleted, moved or changed: \(it.names)")
        check(it.same(turn), "Its numbers are the card's: \(it.sum()) and \(it.card(turn).count) +\(it.card(turn).added) −\(it.card(turn).removed)")
        let kept = chat.undo.turns[turn]!, plan = try await it.keeper.store(bench.project).plan(kept.id, said: []).get()
        let own = it.chat.standing.filter { $0.path != outside }
        check(plan.files.count == own.count && plan.files.reduce(0) { $0 + ($1.added ?? 0) } == own.reduce(0) { $0 + $1.added } && plan.files.reduce(0) { $0 + ($1.removed ?? 0) } == own.reduce(0) { $0 + $1.removed },
              "And Undo's, which has all but the one outside the project")
        check(it.file("server.ts")?.hunks.count == 2 && it.file("server.ts")?.words == nil && it.file("windows.txt")?.hunks.first?.lines.contains { $0.kind == .added && $0.text == "B" } == true
              && it.file("new/by-command.txt")?.created == true && it.file("gone.sh")?.deleted == true, "Each with its lines")
        check(it.file("logo.bin")?.words == UndoLines.binary && it.file("empty.txt")?.words == UndoLines.empty, "Or with why there are none: \(it.file("logo.bin")?.words ?? "nothing")")
        check(ChatReviewSheet.place(it.file("gone.sh")!.hunks[0]) == "The whole file", "A deleted file is said to be one")

        // One part, and one file.
        try chat.revert([1], of: it.file("server.ts")!)
        check(bench.read("server.ts") == first && it.file("server.ts")?.hunks.count == 1, "A part goes back by itself")
        check(it.same(turn) && it.file("server.ts")?.added == 1 && it.file("server.ts")?.removed == 1, "And the card counts what is left: \(it.card(turn).rows.first { $0.path == "server.ts" }?.removed ?? -1)")
        var problems = await chat.takeBack([it.file("gone.sh")!])
        check(problems.isEmpty && bench.read("gone.sh") == "#!/bin/sh\necho gone" && bench.perms("gone.sh") == 0o755, "A file that a command deleted is back as it was, to the last byte and with its permissions: \(problems)")
        check(it.file("gone.sh") == nil && it.same(turn) && it.card(turn).count == 9 && !it.card(turn).rows.contains { $0.path == "gone.sh" }, "And on neither list any more")
        check(chat.untold == ["server.ts", "gone.sh"], "The harness is told of both")

        // The next start has the same.
        let again = ChatSessionController(harness: "claude", folder: bench.project, model: "m", session: chat.session, copies: UndoKeeper(it.keeper.base, limits: it.keeper.limits, tools: bench.tools)) { _ in FakeChatEngine() }
        again.reverted = chat.reverted
        again.load(ChatHistory(turns: chat.turns))
        try await it.until { !again.undo.turns.isEmpty }
        check(again.standing.map(\.path).sorted() == chat.standing.map(\.path).sorted() && again.standing.reduce(0) { $0 + $1.added } == it.sum().1, "After a new start the numbers are the same before a line is read")
        check(again.standing.first { $0.path.hasSuffix("server.ts") }?.words == DiffModel.reading, "And Review says that it reads")

        // All of it, with one that somebody changed meanwhile.
        try bench.write("new/by-command.txt", "mine\n")
        problems = await chat.takeBack(ChatReviewSheet.parted(chat.standing, folder: bench.project).inside)
        check(problems == ["new/by-command.txt has changed since and stays as it is."], "What stays is named, in Undo's words: \(problems)")
        check(try it.dirt() == ["?? new/by-command.txt"], "And all else is as git has it: \(try it.dirt())")
        check(it.names.sorted() == ["new/by-command.txt", outside].sorted() && it.same(turn), "Both lists have what is left: \(it.names)")
        try bench.write("new/by-command.txt", "made by a command\n")
        problems = await chat.takeBack([it.file("new/by-command.txt")!])
        check(problems.isEmpty && !bench.there("new"), "Once it is as the chat left it, it goes too, with the folder made for it")
        check(it.names == [outside] && it.shows(turn) && it.card(turn).count == 1 && it.card(turn).undo == .none, "The one outside the project stays on the card, and there is nothing to undo")

        try await undoReviewOrder(root)
        try await undoReviewTurns(root)
        try await undoReviewMany(root)
    }

    /// Several turns, an undo, and a chat that was reviewed before there were pictures in it.
    @MainActor private static func undoReviewTurns(_ root: URL) async throws {
        let it = try ReviewBench(root, "review turns"), bench = it.bench, chat = it.chat
        try bench.repository()
        try bench.write("a.txt", "1\n")
        try bench.write("b.txt", "1\n")
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "First"])
        await it.keeper.store(bench.project).warm()
        let one = try await it.turn { try bench.write("a.txt", "2\n"); try bench.write("c.txt", "new\n") }
        let two = try await it.turn { try bench.write("a.txt", "3\n"); try bench.write("b.txt", "2\n") }
        check(it.names == ["a.txt", "c.txt", "b.txt"] && it.sum() == (3, 4, 3), "A file that two turns changed is one, with what both did: \(it.sum())")
        check(await chat.takeBack([it.file("a.txt")!]).isEmpty && bench.read("a.txt") == "1\n", "It goes back to before the first of them")
        check(it.card(one).rows.map(\.path) == ["c.txt"] && it.card(two).rows.map(\.path) == ["b.txt"], "And off both cards")

        // The turn can still be undone, for the rest of its files.
        await chat.undo.undo(two, edits: [])
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        check(bench.read("b.txt") == "1\n" && bench.read("a.txt") == "1\n" && it.names == ["c.txt"], "Undo does the rest, and what it put back is in Review no more: \(it.names)")
        await chat.undo.redo(two)
        check(bench.read("b.txt") == "2\n" && it.names == ["c.txt", "b.txt"], "Redo brings it back there")

        // Somebody changed the file between two turns: it goes back by its lines, as far as these are there.
        try bench.write("d.txt", (1 ... 20).map { "\($0)\n" }.joined())
        try await it.turn { try bench.write("d.txt", bench.read("d.txt")!.replacingOccurrences(of: "\n3\n", with: "\nthree\n")) }
        try bench.write("d.txt", bench.read("d.txt")!.replacingOccurrences(of: "\n18\n", with: "\nmine\n"))
        check(await chat.takeBack([it.file("d.txt")!]).isEmpty && bench.read("d.txt") == (1 ... 20).map { $0 == 18 ? "mine\n" : "\($0)\n" }.joined(), "What somebody wrote elsewhere in a file stays")
        let all = await chat.takeBack(chat.standing)
        check(all.isEmpty && !it.shows(one) && it.names.isEmpty, "A turn of which nothing is left has no card: \(all) \(it.names)")
        check(chat.emptied.contains(two), "Nor has the other")

        // What was taken back by what the harness said, before this, stays taken back.
        let old = try ReviewBench(root, "review old"), edit = DiffModel.replacing("1\n", with: "2\n", path: old.bench.path("a.txt"), line: 1)
        try old.bench.write("a.txt", "1\n")
        await old.keeper.store(old.bench.project).warm()
        try await old.turn([edit]) { try old.bench.write("a.txt", "2\n"); try old.bench.write("b.txt", "b\n") }
        old.chat.reverted = Set(ChatRevert.keyed(edit).map(\.key))
        check(old.names == ["b.txt"], "What was taken back in an earlier version is not there again: \(old.names)")
        let own = old.chat.turns.last?.id ?? ""
        check(old.card(own).rows.map(\.path) == ["b.txt"] && old.card(own).count == 1 && old.same(own), "Nor does the turn's card count it: \(old.card(own).rows.map(\.path)), \(old.card(own).count)")
        let alone = DiffModel.replacing("b\n", with: "c\n", path: old.bench.path("b.txt"), line: 1)
        let third = try await old.turn([alone]) { try old.bench.write("b.txt", "c\n") }
        old.chat.reverted.formUnion(ChatRevert.keyed(alone).map(\.key))
        check(!old.shows(third) && old.shows(own), "A turn of which that leaves nothing has no card")
    }

    /// The card, Review and Undo have a turn's files in one order: as the harness wrote them, and then what its commands did.
    @MainActor private static func undoReviewOrder(_ root: URL) async throws {
        let it = try ReviewBench(root, "review order"), bench = it.bench, chat = it.chat
        for name in ["zebra.txt", "apple.txt", "melon.txt", "berry.txt", "kiwi.txt"] { try bench.write(name, "1\n") }
        await it.keeper.store(bench.project).warm()
        func edit(_ name: String) -> DiffModel { .replacing("1\n", with: "2\n", path: bench.path(name), line: 1) }
        let turn = try await it.turn([edit("zebra.txt"), edit("apple.txt"), edit("melon.txt")]) {
            for name in ["zebra.txt", "apple.txt", "melon.txt", "kiwi.txt", "berry.txt"] { try bench.write(name, "2\n") }
        }
        let order = ["zebra.txt", "apple.txt", "melon.txt", "berry.txt", "kiwi.txt"]
        await chat.undo.undo(turn, edits: chat.turns.last.map(ChatUndo.edits) ?? [])
        let asked = chat.undo.asking?.plan.files.map(\.shown) ?? []
        chat.undo.asking = nil
        check(it.card(turn).rows.map(\.path) == order && it.names == order && asked == order,
              "The card, Review and Undo have the files in the order they were written, and then a command's by name: \(it.card(turn).rows.map(\.path)), \(it.names), \(asked)")
    }

    /// Thousands of files, and what the bar at the top counts.
    @MainActor private static func undoReviewMany(_ root: URL) async throws {
        let it = try ReviewBench(root, "review many"), bench = it.bench, chat = it.chat
        try bench.repository()
        try bench.write("a.txt", "1\n")
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "First"])
        await it.keeper.store(bench.project).warm()
        let turn = try await it.turn { for number in 0 ..< 2_001 { try bench.write("many/\(number).txt", "\(number)\n") } }
        check(it.sum() == (2_001, 2_001, 0) && it.same(turn) && chat.standing.allSatisfy { $0.hunks.count == 1 }, "Every one of 2,001 files is there, with its lines: \(it.sum())")
        check(await Git.changes(bench.project) == 2_001, "The bar counts files too, not a folder of them as one: \(await Git.changes(bench.project) ?? -1)")
        let began = ContinuousClock.now
        for _ in 0 ..< 100 { _ = chat.standing }
        let kept = (ContinuousClock.now - began) / 100
        chat.changeList = nil
        let anew = ContinuousClock.now
        _ = chat.standing
        print("MEASURED Review's list of 2,001 files: made in \(ContinuousClock.now - anew), asked for again in \(kept)")
        check(await chat.takeBack(chat.standing).isEmpty && !bench.there("many") && chat.standing.isEmpty && !it.shows(turn), "And all go back at once")
        check(chat.reverted.count == 1, "Remembered as one turn, not as thousands of files: \(chat.reverted.count)")
    }
}
