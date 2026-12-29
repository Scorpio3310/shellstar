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

        init(_ root: URL, _ name: String, limits: UndoLimits = UndoLimits()) throws {
            bench = try UndoBench(root, name)
            var limits = limits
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
        /// The same for what a check itself is about: false when it doesn't come.
        func comes(_ done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(60)
            while !done() {
                if ContinuousClock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        /// A turn: what the harness edits, each written and said, what a subagent of it does, and what its command does.
        @discardableResult func turn(_ edits: [DiffModel] = [], agent: [DiffModel] = [], _ command: () throws -> Void = {}) async throws -> String {
            number += 1
            let before = chat.turns.count
            try await chat.send("Change \(number)")
            try await until { chat.turns.count > before && chat.busy }
            for (index, edit) in edits.enumerated() {
                let id = "edit-\(number)-\(index)"
                await engine.say(.toolStarted(id: id, name: "Edit", kind: .edit, title: edit.path), .toolUpdated(id: id, ChatToolUpdate(diffs: [edit])), .toolFinished(id: id, output: "", failed: false))
            }
            for (index, edit) in agent.enumerated() {
                let id = "agent-\(number)-\(index)"
                for event in [ChatEvent.toolStarted(id: id, name: "Edit", kind: .edit, title: edit.path), .toolUpdated(id: id, ChatToolUpdate(diffs: [edit])), .toolFinished(id: id, output: "", failed: false)] {
                    await engine.say(.child(of: "agent-\(number)", event))
                }
            }
            await engine.say(.toolStarted(id: "run-\(number)", name: "Bash", kind: .execute, title: "make"), .toolFinished(id: "run-\(number)", output: "", failed: false))
            try await until { chat.items.contains { $0.id == "run-\(number)" } }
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
        /// What the strip over the composer has, by name.
        var strip: [String] { ChatChangesStrip.files(of: chat).map { ChatRevert.relative($0.path, folder: bench.project) } }
        /// The chat as the next start has it, once its turns are looked up. `records`: of its turns only what the harness's records
        /// have, in which no subagent's steps are.
        func again(records: Bool = false) async throws -> ChatSessionController {
            let again = ChatSessionController(harness: "claude", folder: bench.project, model: "m", session: chat.session, copies: UndoKeeper(keeper.base, limits: keeper.limits, tools: bench.tools)) { _ in FakeChatEngine() }
            again.reverted = chat.reverted
            again.load(ChatHistory(turns: records ? chat.turns.map { turn in
                ChatTurn(id: "kept-" + turn.id, items: turn.items.filter { $0.parent == nil }, stop: turn.stop, usage: turn.usage, diffs: turn.diffs, began: turn.began, ended: turn.ended)
            } : chat.turns))
            try await until { again.undo.known }
            return again
        }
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
        try await undoReviewOwners(root)
        try await undoReviewCut(root)
        try await undoReviewUnasked(root)
        try await undoReviewCompany(root)
        try await undoReviewAtWork(root)
        try await undoReviewMany(root)
        try await undoReviewStrip(root)
        try await undoReviewStripBlind(root)
        try await undoReviewSaidAgain(root)
        try await undoReviewTerminal(root)
        try await undoReviewAgents(root)
        try await undoReviewAfter(root)
        try await undoReviewUncopied(root)
        try await undoReviewInner(root)
        try await undoReviewPassed(root)
        try await undoReviewPlaces(root)
        try await undoReviewOutside(root)
        try await undoReviewGlance(root)
        try await undoReviewOverdue(root)
        try await undoReviewLong(root)
        try await undoReviewGlanceGives(root)
        if env["SHELLSTAR_TEST_LARGE"] != nil { try await undoReviewGlanceCost(root) }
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

    /// What the person writes while a turn runs is theirs: Review takes back what the harness said that it did, and says of all else that
    /// it may be theirs, as the turn's Undo does.
    @MainActor private static func undoReviewOwners(_ root: URL) async throws {
        let it = try ReviewBench(root, "review owners"), bench = it.bench, chat = it.chat
        let lines = (1 ... 20).map { "\($0)\n" }.joined()
        for name in ["own.txt", "both.txt", "whole.txt", "mine.txt", "inner/both.txt", "inner/own.txt"] { try bench.write(name, lines) }
        try bench.git(["init", "-q", "-b", "main", "inner"])
        try bench.git(["-C", "inner", "add", "-A"])
        try bench.git(["-C", "inner", "commit", "-qm", "First"])
        await it.keeper.store(bench.project).warm()
        func edit(_ name: String) -> DiffModel { .replacing("3\n", with: "three\n", path: bench.path(name), line: 3) }
        func write(_ name: String, _ change: (String) -> String) throws { try bench.write(name, change(bench.read(name) ?? "")) }
        func agent(_ text: String) -> String { text.replacingOccurrences(of: "\n3\n", with: "\nthree\n") }
        func person(_ text: String) -> String { text.replacingOccurrences(of: "\n18\n", with: "\nmine\n") }
        let edits = ["own.txt", "both.txt", "whole.txt", "inner/both.txt", "inner/own.txt"].map(edit) + [.writing("made\n", path: bench.path("made.txt"))]
        let turn = try await it.turn(edits) {
            for name in ["own.txt", "both.txt", "whole.txt", "inner/both.txt", "inner/own.txt"] { try write(name, agent) }
            for name in ["both.txt", "inner/both.txt", "mine.txt"] { try write(name, person) }
            try bench.write("made.txt", "made\nmine\n")
            // Its own line is another one by the turn's end.
            try write("whole.txt") { $0.replacingOccurrences(of: "\nthree\n", with: "\nTHREE\n") }
            try bench.write("new.txt", "mine\n")
        }
        check(chat.allChanges.owners.isEmpty && it.same(turn), "owners: before that was looked at nothing is said of it")
        await chat.undo.judge(chat.turns)
        func owner(_ name: String) -> ChatOwner.Kind? { it.file(name).flatMap { chat.allChanges.owners[$0.path]?.kind } }
        check(owner("own.txt") == .chat && owner("inner/own.txt") == .chat, "owners: what the harness's edits explain is the chat's: \(chat.allChanges.owners)")
        check(["both.txt", "whole.txt", "made.txt", "inner/both.txt"].allSatisfy { owner($0) == .both } && owner("mine.txt") == .unsaid && owner("new.txt") == .unsaid, "owners: a file in which somebody else wrote isn't, nor one that the harness said nothing of")
        // Undo judges them alike.
        await chat.undo.undo(turn, edits: chat.turns.last.map(ChatUndo.edits) ?? [])
        let groups = Dictionary((chat.undo.asking?.plan.files ?? []).map { ($0.shown, $0.group) }) { $1 }
        chat.undo.asking = nil
        check(groups.count == 6 && groups.allSatisfy { ($0.value == .said) == (owner($0.key) == .chat) }, "owners: Review and the turn's Undo judge alike: \(groups)")
        func asked(_ name: String) -> String { it.file(name).map { ChatReviewSheet.words(.file($0), chat) } ?? "" }
        check(asked("new.txt") == "A command of the chat, or you while a turn ran, made this file. It goes to the Trash." && asked("mine.txt").hasSuffix("changed this file. What changed in the chat’s turns goes back, and the rest stays.")
              && asked("both.txt") == "A command of the chat, or you while a turn ran, changed this file too. Only the chat’s own edits go back, and the rest stays." && asked("own.txt") == "Its change goes back as it was before the chat made it.",
              "owners: the question says whose it may be: \(asked("new.txt")) \(asked("both.txt")) \(asked("own.txt"))")
        let all = ChatReviewSheet.words(.all, chat)
        check(all.contains("mine.txt and new.txt go back too and may be your work") && all.contains("lose only the chat’s own edits") && !all.contains(" stay, as they may be"), "owners: and so does that of Revert All: \(all)")

        check(await chat.takeBack([it.file("both.txt")!]).isEmpty && bench.read("both.txt") == person(lines), "owners: what the person wrote elsewhere in the file stays: \(bench.read("both.txt") ?? "nothing")")
        check(it.file("both.txt") == nil && it.same(turn), "owners: and the file is on no list any more: \(it.names) \(it.sum()) \(it.card(turn).count) +\(it.card(turn).added) -\(it.card(turn).removed)")
        check(await chat.takeBack([it.file("inner/both.txt")!]).isEmpty && bench.read("inner/both.txt") == person(lines) && it.file("inner/both.txt") == nil, "owners: in a repository inside as well")
        check(await chat.takeBack([it.file("own.txt")!, it.file("inner/own.txt")!]).isEmpty && bench.read("own.txt") == lines && bench.read("inner/own.txt") == lines, "owners: the chat's own goes back whole")
        let left = await chat.takeBack([it.file("whole.txt")!, it.file("made.txt")!])
        check(left == ["whole.txt and made.txt stay as they are. A command changed them too, or you did, and the chat’s own edits can’t be told from that."] && bench.read("made.txt") == "made\nmine\n" && bench.read("whole.txt")?.contains("THREE") == true,
              "owners: where these can't be told apart the file stays, and that is said: \(left)")
        let again = try await it.again()
        await again.undo.judge(again.turns)
        check(again.standing.map(\.path).sorted() == chat.standing.map(\.path).sorted() && again.allChanges.owners == chat.allChanges.owners, "owners: a new start has the same: \(again.standing.map(\.path))")
        check(await chat.takeBack([it.file("new.txt")!, it.file("mine.txt")!]).isEmpty && !bench.there("new.txt") && bench.read("mine.txt") == lines, "owners: and after that question the others go too")

        // A command of the chat changed a file, and the person wrote elsewhere in it after the turn: that stays, and the question says no more.
        try await it.turn { try write("mine.txt", agent) }
        try write("mine.txt", person)
        await chat.undo.judge(chat.turns)
        let since = asked("mine.txt")
        check(owner("mine.txt") == .unsaid && since == "A command of the chat, or you while a turn ran, changed this file. What changed in the chat’s turns goes back, and the rest stays.", "owners: the question promises no more than goes back: \(since)")
        check(await chat.takeBack([it.file("mine.txt")!]).isEmpty && bench.read("mine.txt") == person(lines), "owners: and the person's lines are still there: \(bench.read("mine.txt") ?? "nothing")")
        try bench.write("mine.txt", lines)

        // Another chat in the folder meanwhile: Revert All leaves what the harness said nothing of.
        let company = UUID()
        it.keeper.company.began(company, folder: TurnUndo.real(bench.project), chat: "other", name: "Fix the header")
        try await it.turn([edit("own.txt")]) { try write("own.txt", agent); try bench.write("theirs.txt", "x\n") }
        await chat.undo.judge(chat.turns)
        let shared = ChatReviewSheet.going(chat.standing, chat.allChanges.owners).map { ($0.path as NSString).lastPathComponent }
        check(shared.contains("own.txt") && !shared.contains("theirs.txt") && ChatReviewSheet.words(.all, chat).contains("theirs.txt stays, as it may be your work or another chat’s. Revert File takes it back."),
              "owners: with another chat at work too, Revert All leaves such a file and says so: \(shared) \(ChatReviewSheet.words(.all, chat))")
    }
    /// While a turn runs nothing goes back: it would be the turn's own change at its end, for its Undo to bring back.
    @MainActor private static func undoReviewAtWork(_ root: URL) async throws {
        let it = try ReviewBench(root, "review at work"), bench = it.bench, chat = it.chat
        try bench.write("a.txt", "1\n")
        await it.keeper.store(bench.project).warm()
        try await it.turn { try bench.write("a.txt", "2\n") }
        let shown = it.file("a.txt")!
        try await chat.send("Go on")
        try await it.until { chat.openTurn != nil && chat.busy }
        let problems = await chat.takeBack([shown])
        var said = ""
        do { try chat.revert([0], of: shown) } catch { said = (error as? LocalizedError)?.errorDescription ?? "" }
        check(problems == ["a.txt stays as it is. It can be put back once the turn is over."] && said == "a.txt can be put back once the turn is over." && bench.read("a.txt") == "2\n", "at work: neither a file nor a part goes back under it: \(problems) \(said)")
        await it.engine.say(.turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
        let next = chat.turns.last?.id ?? ""
        _ = await chat.undo.result(of: next)
        check(chat.undo.turns[next] == nil && it.names == ["a.txt"], "at work: and the turn changed nothing: \(it.names)")
        check(await chat.takeBack([it.file("a.txt")!]).isEmpty && bench.read("a.txt") == "1\n" && it.names.isEmpty, "at work: after it the file goes back")
    }
    /// Another chat is at work in the folder as Review puts something back: that is none of its turn's work.
    @MainActor private static func undoReviewCompany(_ root: URL) async throws {
        let it = try ReviewBench(root, "review company"), bench = it.bench, chat = it.chat
        for name in ["a.txt", "b.txt"] { try bench.write(name, "1\n2\n") }
        await it.keeper.store(bench.project).warm()
        chat.undo.name = { "Add codes" }
        try await it.turn { for name in ["a.txt", "b.txt"] { try bench.write(name, "1\n3\n") } }
        for (index, name) in ["a.txt", "b.txt"].enumerated() {
            let other = UUID()
            it.keeper.company.began(other, folder: TurnUndo.real(bench.project), chat: "other", name: "Fix the header")
            if index == 0 { check(await chat.takeBack([it.file(name)!]).isEmpty, "company: a file goes back") } else { try chat.revert([0], of: it.file(name)!) }
            check(bench.read(name) == "1\n2\n" && it.keeper.company.ended(other) == ["Add codes"], "company: the other chat's turn knows who put \(name) back")
        }
    }
    /// A turn that no message began goes on from an older picture: what the person wrote since is none of its work.
    @MainActor private static func undoReviewUnasked(_ root: URL) async throws {
        let it = try ReviewBench(root, "review unasked"), bench = it.bench, chat = it.chat
        for name in ["a.txt", "mine.txt"] { try bench.write(name, "1\n") }
        await it.keeper.store(bench.project).warm()
        func alone(_ id: String, _ work: () throws -> Void) async throws {
            // Some disks write down a moment that is a little old already.
            try await Task.sleep(for: .milliseconds(400))
            await it.engine.say(.turnStarted(id: id), .toolStarted(id: "run-" + id, name: "Bash", kind: .execute, title: "make"), .toolFinished(id: "run-" + id, output: "", failed: false))
            try await it.until { chat.busy && chat.turns.last?.id == id }
            try work()
            await it.engine.say(.turnEnded(.endTurn, usage: nil))
            try await it.until { !chat.busy }
            _ = await chat.undo.result(of: id)
        }
        try await it.turn { try bench.write("a.txt", "2\n") }
        try bench.write("mine.txt", "mine\n")
        try bench.write("letter.txt", "mine\n")
        try await alone("alone") { try bench.write("made.txt", "x\n") }
        check(chat.undo.turns["alone"]?.files.map(\.shown) == ["made.txt"] && it.names == ["a.txt", "made.txt"], "unasked: what was written before it began isn't its own: \(it.names)")
        let again = try await it.again()
        check(again.standing.count == 2, "unasked: nor after a new start: \(again.standing.map(\.path))")
        // With something left at work by the turn before, whose it is isn't known: it is said, and doesn't count.
        chat.undo.leaves = { _ in ["watch.py"] }
        let before = try await it.turn { try bench.write("a.txt", "3\n") }
        guard await it.comes({ chat.undo.writing != nil }) else { return check(false, "unasked: a program is left at work") }
        try bench.write("watched.txt", "x\n")
        try await alone("second") { try bench.write("more.txt", "x\n") }
        check(await it.comes { chat.undo.later[before] != nil } && chat.allChanges.maybe.map(\.path) == [bench.path("watched.txt")] && it.names == ["a.txt", "made.txt", "more.txt"],
              "unasked: what a program left at work may have written stands apart: \(chat.allChanges.maybe.map(\.path)) \(it.names)")
    }
    /// The app went in the middle of a turn, and the person wrote on until it was opened again: the turn's last picture has that too.
    @MainActor private static func undoReviewCut(_ root: URL) async throws {
        let it = try ReviewBench(root, "review cut"), bench = it.bench, chat = it.chat
        let lines = (1 ... 20).map { "\($0)\n" }.joined()
        for name in ["agent.txt", "mine.txt"] { try bench.write(name, lines) }
        await it.keeper.store(bench.project).warm()
        try await chat.send("Go")
        try await it.until { chat.openTurn != nil && chat.session != nil }
        _ = await it.keeper.store(bench.project).count
        let edit = DiffModel.replacing("3\n", with: "three\n", path: bench.path("agent.txt"), line: 3)
        await it.engine.say(.toolStarted(id: "e", name: "Edit", kind: .edit, title: "agent.txt"), .toolUpdated(id: "e", ChatToolUpdate(diffs: [edit])), .toolFinished(id: "e", output: "", failed: false))
        try await it.until { it.strip.count == 1 }
        try bench.write("agent.txt", lines.replacingOccurrences(of: "\n3\n", with: "\nthree\n"))
        // This program is another one now, which has gone.
        let notes = it.keeper.store(bench.project).place.appendingPathComponent("running.json"), text = try String(contentsOf: notes, encoding: .utf8)
        try text.replacingOccurrences(of: "\"pid\":\(getpid())", with: "\"pid\":1").write(to: notes, atomically: false, encoding: .utf8)
        try bench.write("agent.txt", bench.read("agent.txt")!.replacingOccurrences(of: "\n18\n", with: "\nmine\n"))
        try bench.write("mine.txt", "mine\n")
        try bench.write("letter.txt", "mine\n")
        let turns = chat.turns.map { ChatTurn(id: "kept-" + $0.id, items: $0.items, stop: .endTurn, usage: nil, diffs: $0.diffs, began: $0.began, ended: Date()) }
        let next = ChatSessionController(harness: "claude", folder: bench.project, model: "m", session: chat.session, copies: UndoKeeper(it.keeper.base, limits: it.keeper.limits, tools: bench.tools)) { _ in FakeChatEngine() }
        next.load(ChatHistory(turns: turns))
        guard await it.comes({ next.undo.known && next.undo.turns.values.contains { $0.cut == true } }) else { return check(false, "cut: the next start has the turn: \(next.undo.turns.count)") }
        await next.undo.read()
        await next.undo.judge(next.turns)
        func file(_ name: String) -> DiffModel? { next.standing.first { $0.path == bench.path(name) } }
        check(next.standing.count == 3 && next.allChanges.owners[bench.path("letter.txt")]?.stays == true && next.allChanges.owners[bench.path("mine.txt")]?.stays == true && next.allChanges.owners[bench.path("agent.txt")]?.kind == .both,
              "cut: what the harness said nothing of may be the person's: \(next.allChanges.owners)")
        check(ChatReviewSheet.going(next.standing, next.allChanges.owners).map(\.path) == [bench.path("agent.txt")] && file("letter.txt").map { ChatReviewSheet.words(.file($0), next) } == "A command of the chat, or you until Shellstar was opened again, made this file. It goes to the Trash.",
              "cut: Revert All leaves it, and Revert File says whose it may be")
        let left = await next.takeBack(ChatReviewSheet.going(next.standing, next.allChanges.owners))
        check(left.isEmpty && bench.read("agent.txt") == lines.replacingOccurrences(of: "\n18\n", with: "\nmine\n") && bench.read("mine.txt") == "mine\n" && bench.read("letter.txt") == "mine\n",
              "cut: and nothing that the person wrote while the app was closed goes: \(left)")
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

    /// The strip over the composer has what the whole chat changed, Review's list to the number: every turn since it began, what
    /// commands made too, at rest and at work, and after a new start.
    @MainActor private static func undoReviewStrip(_ root: URL) async throws {
        let it = try ReviewBench(root, "review strip"), bench = it.bench, chat = it.chat
        try bench.repository()
        for name in ["a.txt", "b.txt", "c.txt", "mine.txt"] { try bench.write(name, "1\n") }
        try bench.write(".gitignore", "*.log\n.env\n")
        try bench.write(".env", "KEY=made up\n")
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "First"])
        await it.keeper.store(bench.project).warm()
        func edit(_ name: String, _ old: String, _ new: String) -> DiffModel { .replacing(old, with: new, path: bench.path(name), line: 1) }
        func made(_ name: String, _ text: String) -> DiffModel { .writing(text, path: bench.path(name)) }
        func same(_ chat: ChatSessionController) -> Bool {
            let strip = ChatChangesStrip.files(of: chat)
            return strip == chat.standing && !strip.isEmpty
        }
        func cards(_ turns: [String]) -> (Int, Int) { let all = turns.map(it.card); return (all.reduce(0) { $0 + $1.added }, all.reduce(0) { $0 + $1.removed }) }

        // One turn that changed something, and its card says it.
        var running: [String] = []
        let one = try await it.turn([edit("a.txt", "1\n", "2\n")]) {
            running = it.strip
            try bench.write("a.txt", "2\n")
            try bench.write("made.txt", "by a command\n")
        }
        check(running == ["a.txt"], "strip: while the first turn runs it has the turn's edit: \(running)")
        check(it.names == ["a.txt", "made.txt"] && it.strip.isEmpty && it.shows(one), "strip: once it is over its card says all of that, and the strip is not there twice")

        // What the person changes in between is not the chat's. The next turn's command changes, makes and deletes.
        try bench.write("mine.txt", "the person's\n")
        let two = try await it.turn {
            running = it.strip
            try bench.write("b.txt", "2\n")
            try fm.removeItem(atPath: bench.path("c.txt"))
            try bench.write("later.txt", "x\ny\n")
        }
        check(running == ["a.txt", "made.txt"], "strip: at the next turn it has what the chat changed before, from its first moment: \(running)")
        check(it.strip == ["a.txt", "made.txt", "b.txt", "c.txt", "later.txt"] && same(chat), "strip: then what both turns changed, new and deleted files of a command too, and not what the person did: \(it.strip)")
        check(it.sum() == (5, 5, 3) && cards([one, two]) == (5, 3), "strip: with the numbers of Review and of both cards together: \(it.sum()), \(cards([one, two]))")
        check(ChatChangesStrip.words(5) == "5 files changed in this chat" && ChatChangesStrip.words(1) == "1 file changed in this chat", "strip: it says that it is the chat's")

        // A turn that changes nothing, one that commits, and one whose files come and go.
        try await it.turn()
        check(it.strip.count == 5 && same(chat), "strip: a turn that changes nothing leaves it")
        try await it.turn { try bench.git(["add", "a.txt"]); try bench.git(["commit", "-qm", "Second"]) }
        check(it.strip.count == 5 && it.sum() == (5, 5, 3), "strip: and so does a commit: it is about the chat, not about git: \(it.sum())")
        let four = try await it.turn([made("scratch.py", "print(1)\n")]) { try bench.write("scratch.py", "print(1)\n"); try fm.removeItem(atPath: bench.path("scratch.py")) }
        check(it.strip.count == 5 && !it.names.contains("scratch.py") && !it.shows(four), "strip: a file made and deleted in a turn is on no list, and has no card: \(it.names) \(it.shows(four))")
        let five = try await it.turn([made("scratch.py", "print(1)\n"), edit("b.txt", "2\n", "3\n")]) {
            try bench.write("scratch.py", "print(1)\n")
            try fm.removeItem(atPath: bench.path("scratch.py"))
            try bench.write("b.txt", "3\n")
            try fm.removeItem(atPath: bench.path("later.txt"))
        }
        check(it.names == ["a.txt", "made.txt", "b.txt", "c.txt"] && same(chat), "strip: nor is one that a turn made and a later one deleted: \(it.names)")
        check(it.card(five).rows.map(\.path) == ["b.txt", "later.txt"], "strip: the card has what its own turn did, without the one that came and went: \(it.card(five).rows.map(\.path))")
        // What git ignores and the harness wrote is there by its word. What a command did to a secret is named, without a copy.
        try await it.turn([made("debug.log", "x\n")]) { try bench.write("debug.log", "x\n"); try bench.write(".env", "KEY=another one\n") }
        check(it.names.contains("debug.log") && it.names.contains(".env") && it.file(".env")?.words?.contains("secret") == true && chat.asides.map(\.shown) == [".env"] && same(chat), "strip: an ignored file the harness wrote counts, and so does what is never copied: \(it.names) \(chat.asides.map(\.shown))")

        // One that the harness says it moved is the old name gone and the new one there, on the card and in both lists.
        try bench.write("mine.txt", "the person's\n")
        let before = it.names.count, six = try await it.turn([DiffModel(path: bench.path("moved.txt"), oldPath: bench.path("mine.txt"))]) { try fm.moveItem(atPath: bench.path("mine.txt"), toPath: bench.path("moved.txt")) }
        check(it.names.count == before + 2 && it.card(six).count == 2 && it.card(six).added == 1 && it.card(six).removed == 1 && same(chat), "strip: a file that the harness moved counts alike on the card and in the lists: \(it.names.count - before) and \(it.card(six).count) +\(it.card(six).added) −\(it.card(six).removed)")

        // A name of which a command changed only the letters' size, on a disk that takes both for one, and files that git ignores.
        try bench.write("readme.txt", "1\n")
        check(!chat.allChanges.ignored, "strip: no word of ignored files where the commands made none")
        let seven = try await it.turn { try fm.moveItem(atPath: bench.path("readme.txt"), toPath: bench.path("README.txt")); try bench.write("build.log", "x\n") }
        let named = it.file("README.txt")
        check(named?.words == UndoLines.name && named?.oldPath == bench.path("readme.txt") && it.card(seven).rows.map(\.path) == ["README.txt"] && it.card(seven).rows.first?.badge == "Renamed" && same(chat),
              "strip: a file of which only the letters changed has its new name: \(it.names) \(it.card(seven).rows)")
        check(chat.allChanges.ignored && !it.names.contains("build.log"), "strip: Review says that ignored files aren't listed where a command made one")

        // What else says how much the chat changed says the same.
        check(ProjectChats.changed(chat) == "\(it.sum().0) files", "strip: the project's page has the same number: \(ProjectChats.changed(chat) ?? "none") and \(it.sum().0)")

        // The next start, before anything of it is read, and after.
        let sum = it.sum(), again = try await it.again()
        func total(_ chat: ChatSessionController) -> (Int, Int, Int) { (chat.standing.count, chat.allChanges.added, chat.allChanges.removed) }
        check(total(again) == sum && same(again) && again.standing.map(\.path) == chat.standing.map(\.path), "strip: after a new start it is the same: \(total(again)) and \(sum)")
        await again.undo.read()
        check(total(again) == sum && same(again) && again.standing.contains { !$0.hunks.isEmpty }, "strip: and no other once Review has read the lines: \(total(again))")

        // Taken back in Review it leaves the strip, and what is undone too.
        check(await chat.takeBack([it.file("made.txt")!]).isEmpty && !it.strip.contains("made.txt") && same(chat), "strip: a file taken back in Review leaves it")
        await chat.undo.undo(two, edits: [])
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        check(!it.strip.contains("c.txt") && bench.there("c.txt") && same(chat), "strip: and what Undo put back: \(it.strip)")

        // At every word of a turn the list is asked for, and only made again when what changed is another.
        let long = try ReviewBench(root, "review strip long")
        await long.keeper.store(long.bench.project).warm()
        for number in 0 ..< 40 { try await long.turn { try long.bench.write("f\(number).txt", "\(number)\n") } }
        try await long.turn { for number in 0 ..< 300 { try long.bench.write("many/\(number).txt", "\(number)\n") } }
        check(long.strip.count == 340 && long.sum() == (340, 340, 0), "strip: a turn with more files than its card names counts whole: \(long.strip.count)")
        let next = try await long.again()
        check(ChatChangesStrip.files(of: next).count == 340 && next.allChanges.added == 340, "strip: after a new start too, at once: \(ChatChangesStrip.files(of: next).count)")
        try await long.chat.send("On")
        try await long.until { long.chat.openTurn != nil }
        await long.engine.say(.toolStarted(id: "on-1", name: "Edit", kind: .edit, title: "x"), .toolUpdated(id: "on-1", ChatToolUpdate(diffs: [.replacing("0\n", with: "9\n", path: long.bench.path("f0.txt"), line: 1)])), .toolFinished(id: "on-1", output: "", failed: false))
        try await long.until { long.chat.standing.first?.added == 2 }
        // The look that the edit asked for may come in between, on a busy Mac seconds later, and makes the list again, rightly: then
        // it is tried once more, with a text of its own, which would be one thing more in a list made again.
        var made: Int?, calm = false
        for round in 1 ... 20 where !calm {
            let stamp = long.chat.undo.stamp
            made = long.strip.isEmpty ? nil : long.chat.changeList?.turns.last?.items.count
            for number in 0 ..< 50 { await long.engine.say(.textDelta(id: "words \(round)", "word \(round).\(number) ")) }
            try await long.until { long.chat.items.contains(where: { if case .assistant(let said) = $0.content { said.text.contains("word \(round).49 ") } else { false } }) }
            _ = long.strip
            calm = long.chat.undo.stamp == stamp
        }
        let began = ContinuousClock.now
        for _ in 0 ..< 100 { _ = ChatChangesStrip.files(of: long.chat) }
        print("MEASURED the strip of 41 turns with 340 files at a word: \((ContinuousClock.now - began) / 100)")
        check(calm && long.strip.count == 340 && long.chat.changeList?.turns.last?.items.count == made, "strip: a word of the turn that runs doesn't make the list again")
        await long.engine.say(.turnEnded(.endTurn, usage: nil))
        try await long.until { !long.chat.busy }
    }

    /// Without pictures only what the harness said is known, and the strip says so.
    @MainActor private static func undoReviewStripBlind(_ root: URL) async throws {
        let it = try ReviewBench(root, "review strip blind"), bench = it.bench, chat = it.chat
        for name in ["a.txt", "b.txt"] { try bench.write(name, "1\n") }
        it.keeper.keeps = false
        func edit(_ name: String) throws -> DiffModel { try bench.write(name, "2\n"); return .replacing("1\n", with: "2\n", path: bench.path(name), line: 1) }
        try await it.turn([try edit("a.txt")]) { try bench.write("unknown.txt", "x\n") }
        try await it.turn([try edit("b.txt")])
        check(it.strip == ["a.txt", "b.txt"] && chat.blind == .off, "strip: with Keep Copies for Undo off it has the harness's edits, and says why no more: \(it.strip) \(String(describing: chat.blind))")
        check(ChatChangesStrip.blind(.off) == "What some commands changed isn’t counted: Keep Copies for Undo is off in Settings › Chats.", "strip: in the words of the cards")
        check(chat.least == [ChatChangesStrip.blind(.off)] && ChatChangesStrip.words(2, least: true) == "At least 2 files changed in this chat" && ChatChangesStrip.words(1, least: true) == "At least 1 file changed in this chat",
              "strip: so it says at least: \(chat.least)")
        check(ChatChangesStrip.help(commands: false, chat.least, ran: chat.ranCommands) == "Every turn since the chat began, but not what you changed in between. What some commands changed isn’t counted: Keep Copies for Undo is off in Settings › Chats. A script can change files elsewhere that Shellstar doesn’t see."
              && ChatChangesStrip.help() == "Every turn since the chat began, also what commands made, but not what you changed in between.", "strip: its help says that commands count only where they do, and what a script can do")
        try bench.write("new.txt", "x\n")
        try await it.turn([.writing("x\n", path: bench.path("new.txt"))])
        check(it.strip == ["a.txt", "b.txt", "new.txt"], "strip: a file it made counts: \(it.strip)")
        try await it.turn { try fm.removeItem(atPath: bench.path("new.txt")) }
        try await it.until { !it.names.contains("new.txt") }
        check(it.strip == ["a.txt", "b.txt"], "strip: until it is gone again, whoever says so: \(it.strip)")
        let again = try await it.again()
        check(ChatChangesStrip.files(of: again).map(\.path) == chat.standing.map(\.path), "strip: and after a new start it is the same: \(again.standing.map(\.path))")

        let known = try ReviewBench(root, "review strip known")
        try known.bench.write("a.txt", "1\n")
        await known.keeper.store(known.bench.project).warm()
        try await known.turn { try known.bench.write("a.txt", "2\n") }
        try await known.turn()
        check(known.strip == ["a.txt"] && known.chat.blind == nil && known.chat.least.isEmpty, "strip: with pictures nothing is said, also of a command that changed nothing")
        let later = try await known.again()
        check(later.blind == nil, "strip: nor after a new start")

        // Another chat in the folder meanwhile: whose a change is can't be told, and Review says that.
        let shared = try ReviewBench(root, "review strip shared")
        try shared.bench.write("a.txt", "1\n")
        await shared.keeper.store(shared.bench.project).warm()
        try await shared.turn { try shared.bench.write("a.txt", "2\n") }
        check(shared.chat.others(shared.chat.standing).isEmpty, "strip: alone in the folder nobody else is named")
        let company = UUID()
        shared.keeper.company.began(company, folder: TurnUndo.real(shared.bench.project), chat: "other", name: "Fix the header")
        try await shared.turn { try shared.bench.write("b.txt", "1\n") }
        check(shared.chat.others(shared.chat.standing) == ["Fix the header"] && shared.chat.others(shared.chat.standing.filter { $0.path.hasSuffix("a.txt") }).isEmpty,
              "strip: another chat that worked there is, for the files of that time: \(shared.chat.others(shared.chat.standing))")
        check(ChatReviewSheet.others(["Fix the header"]) == "Fix the header worked here at the same time. Some of these changes may be its own."
              && ChatReviewSheet.others(["A", "B"])?.hasSuffix("may be theirs.") == true && ChatReviewSheet.others([]) == nil, "strip: in Undo's words")
    }

    /// A step that runs for minutes, as an install does: what it has changed so far comes into the lists while it runs.
    @MainActor private static func undoReviewLong(_ root: URL) async throws {
        let it = try ReviewBench(root, "review long step"), bench = it.bench, chat = it.chat, engine = it.engine
        try bench.write("a.txt", "1\n")
        await it.keeper.store(bench.project).warm()
        chat.undo.rest = { _ in .milliseconds(20) }
        chat.undo.paces = (.milliseconds(50), .milliseconds(50))
        try await chat.send("Install it")
        try await it.until { chat.openTurn != nil }
        await engine.say(.toolStarted(id: "long", name: "Bash", kind: .execute, title: "make all"))
        try bench.write("one.txt", "x\n")
        let first = await it.comes { it.strip == ["one.txt"] }
        try bench.write("two.txt", "x\n")
        let second = await it.comes { it.strip == ["one.txt", "two.txt"] }
        check(first && second, "long: a step that goes on is looked at meanwhile, more than once: \(it.strip)")
        await engine.say(.toolFinished(id: "long", output: "", failed: false))
        // Once it is over, and for one that reads, there is no reason to.
        try await it.until { !chat.undo.overdue }
        try? await Task.sleep(for: .milliseconds(300))
        let looks = chat.undo.looks
        await engine.say(.toolStarted(id: "reads", name: "Read", kind: .read, title: "a.txt"))
        try? await Task.sleep(for: .milliseconds(300))
        check(chat.undo.looks == looks, "long: nor after its end, nor while one runs that only reads: \(chat.undo.looks - looks)")
        await engine.say(.toolFinished(id: "reads", output: "", failed: false), .turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
    }

    /// On a Mac that is kept busy the look at what a step changed comes late. Until it is there the line says "At least", in the middle
    /// of a turn and at its end.
    @MainActor private static func undoReviewOverdue(_ root: URL) async throws {
        let it = try ReviewBench(root, "review overdue"), bench = it.bench, chat = it.chat, engine = it.engine, store = it.keeper.store(bench.project)
        for name in ["a.txt", "b.txt", "c.txt"] { try bench.write(name, "1\n") }
        await store.warm()
        chat.undo.rest = { _ in .milliseconds(20) }
        chat.undo.lag = .milliseconds(150)
        // Something else has the store, for as long as it takes.
        let done = DispatchSemaphore(value: 0)
        func hold() { store.schedule { _ in done.wait() } }
        var number = 0
        func step(_ work: () throws -> Void) async throws {
            number += 1
            await engine.say(.toolStarted(id: "s-\(number)", name: "Step", kind: .execute, title: "make"))
            try work()
            await engine.say(.toolFinished(id: "s-\(number)", output: "", failed: false))
        }
        try await chat.send("Go")
        try await it.until { chat.openTurn != nil }
        try await step { try bench.write("a.txt", "2\n") }
        try await it.until { it.strip == ["a.txt"] && !chat.undo.overdue }
        check(chat.least.isEmpty, "overdue: once the look is there nothing is said: \(chat.least)")

        hold()
        try await step { try bench.write("b.txt", "2\n") }
        let said = await it.comes { chat.undo.overdue }
        check(said && it.strip == ["a.txt"] && chat.least == [ChatChangesStrip.overdue], "overdue: while the look at a step is due, the line says that something may be missing: \(it.strip) \(chat.least)")
        done.signal()
        let there = await it.comes { it.strip == ["a.txt", "b.txt"] && !chat.undo.overdue }
        check(there && chat.least.isEmpty, "overdue: and no longer once it has come: \(it.strip) \(chat.least)")

        // Files made one after another, with a long pause between two looks as they get one on a busy Mac: the later ones are late.
        chat.undo.rest = { _ in .milliseconds(1_500) }
        try await step { try bench.write("d.txt", "1\n") }
        try await it.until { it.strip.count == 3 && !chat.undo.overdue }
        try await step { try bench.write("e.txt", "1\n") }
        let lags = await it.comes { chat.undo.overdue || it.strip.count == 4 }
        check(lags && it.strip.count < 4 && chat.least == [ChatChangesStrip.overdue], "overdue: of files made one after another the last one is said to be missing: \(it.strip) \(chat.least)")
        let caught = await it.comes { it.strip.count == 4 && !chat.undo.overdue }
        check(caught && chat.least.isEmpty, "overdue: until they are there: \(it.strip)")

        chat.undo.rest = { _ in .milliseconds(20) }
        try await step { try bench.write("c.txt", "2\n") }
        hold()
        await engine.say(.turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
        let last = chat.turns.last?.id ?? "", late = await it.comes { chat.undo.overdue }
        check(late && chat.least.contains(ChatChangesStrip.overdue), "overdue: nor is a turn's end silent while its last look is due: \(chat.least)")
        done.signal()
        _ = await chat.undo.result(of: last)
        check(it.names == ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"] && !chat.undo.overdue && chat.least.isEmpty, "overdue: and with that one all of it is there: \(it.names) \(chat.least)")
        // The first file of a chat: nothing is known yet, and the line says that it looks.
        let new = try ReviewBench(root, "review overdue first"), other = new.keeper.store(new.bench.project)
        try new.bench.write("a.txt", "1\n")
        await other.warm()
        new.chat.undo.rest = { _ in .milliseconds(20) }
        new.chat.undo.lag = .milliseconds(150)
        try await new.chat.send("Go")
        try await new.until { new.chat.openTurn != nil }
        check(ChatChangesStrip.word(of: new.chat) == nil, "overdue: before anything ran there is no line")
        other.schedule { _ in done.wait() }
        await new.engine.say(.toolStarted(id: "s", name: "Step", kind: .execute, title: "make"))
        try new.bench.write("a.txt", "2\n")
        await new.engine.say(.toolFinished(id: "s", output: "", failed: false))
        let looks = await new.comes { new.chat.undo.overdue }
        check(looks && new.strip.isEmpty && ChatChangesStrip.word(of: new.chat) == "Looking for changed files…", "overdue: with no file known yet the line says that it looks: \(ChatChangesStrip.word(of: new.chat) ?? "nothing")")
        done.signal()
        let found = await new.comes { new.strip == ["a.txt"] && !new.chat.undo.overdue }
        check(found && ChatChangesStrip.word(of: new.chat) == nil, "overdue: and then what it found: \(new.strip)")
        await new.engine.say(.turnEnded(.endTurn, usage: nil))
        try await new.until { !new.chat.busy }

        // Without copies there is no look, and none is waited for.
        it.keeper.keeps = false
        try await it.turn { try bench.write("a.txt", "3\n") }
        try? await Task.sleep(for: .milliseconds(300))
        check(!chat.undo.overdue && chat.least == [ChatChangesStrip.blind(.off)], "overdue: nor without copies, which has a reason of its own: \(chat.least)")
    }

    /// While a turn runs, the strip and Review have what its commands did too, with the numbers that its end will have.
    @MainActor private static func undoReviewGlance(_ root: URL) async throws {
        let it = try ReviewBench(root, "review glance"), bench = it.bench, chat = it.chat, engine = it.engine
        try bench.repository()
        for name in ["a.txt", "b.txt", "c.txt"] { try bench.write(name, "1\n") }
        try bench.write(".gitignore", ".env\n")
        try bench.write(".env", "KEY=made up\n")
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "First"])
        await it.keeper.store(bench.project).warm()
        chat.undo.rest = { _ in .milliseconds(20) }
        var number = 0
        func step(_ kind: ChatToolCall.Kind = .execute, in agent: String? = nil, _ work: () throws -> Void = {}) async throws {
            number += 1
            let id = "step-\(number)"
            func say(_ event: ChatEvent) async { await engine.say(agent.map { .child(of: $0, event) } ?? event) }
            await say(.toolStarted(id: id, name: "Step", kind: kind, title: "make"))
            try work()
            await say(.toolFinished(id: id, output: "", failed: false))
        }
        try await chat.send("Go")
        try await it.until { chat.openTurn != nil }
        try await step {
            try bench.write("a.txt", "2\n")
            try bench.write("made/by command.txt", "x\ny\n")
            try fm.removeItem(atPath: bench.path("b.txt"))
            try bench.write(".env", "KEY=another\n")
        }
        guard await it.comes({ it.strip.count == 4 }) else { return check(false, "glance: a command's four files are in the strip while the turn runs: \(it.strip)") }
        check(it.strip == ["a.txt", "b.txt", "made/by command.txt", ".env"] && it.sum() == (4, 3, 2), "glance: a command's files are in the strip while the turn runs, changed, deleted and new, and what is never copied: \(it.strip) \(it.sum())")
        check(chat.standing == ChatChangesStrip.files(of: chat) && it.file("b.txt")?.deleted == true && it.file("made/by command.txt")?.created == true && chat.asides.map(\.shown) == [".env"],
              "glance: and in Review, with what is never copied by its name")
        check(chat.standing.dropLast().allSatisfy { $0.words == DiffModel.later && $0.stays == DiffModel.waits && !$0.parts } && it.file(".env")?.stays == UndoAside.stays, "glance: which says that their lines, and putting them back, come with the turn's end")
        let problems = await chat.takeBack([it.file("a.txt")!])
        check(problems == ["a.txt stays as it is. It can be put back once the turn is over."] && bench.read("a.txt") == "2\n", "glance: none is put back under a turn at work: \(problems)")

        // A step that reads is no reason to look. A subagent's command is, and so is an edit.
        let looks = chat.undo.looks
        try await step(.read)
        try await step(.search)
        try? await Task.sleep(for: .milliseconds(300))
        check(chat.undo.looks == looks, "glance: a step that reads sets off no look: \(chat.undo.looks - looks)")
        try await step(in: "agent-1") { try bench.write("agent.txt", "x\n") }
        try await it.until { it.strip.contains("agent.txt") }
        check(it.strip.count == 5, "glance: what a subagent's command wrote counts at once")
        // The harness's own edit stands as it said it, and what comes and goes within the turn is gone again.
        try bench.write("scratch.py", "print(1)\n")
        let made = DiffModel.writing("print(1)\n", path: bench.path("scratch.py")), edit = DiffModel.replacing("1\n", with: "2\n", path: bench.path("c.txt"), line: 1)
        try bench.write("c.txt", "2\n")
        for (id, diff) in [("w-1", made), ("w-2", edit)] { await engine.say(.toolStarted(id: id, name: "Edit", kind: .edit, title: diff.path), .toolUpdated(id: id, ChatToolUpdate(diffs: [diff])), .toolFinished(id: id, output: "", failed: false)) }
        try await it.until { it.strip.contains("scratch.py") }
        check(it.file("c.txt")?.hunks == edit.hunks && it.file("c.txt")?.stays == nil && it.strip.count == 7, "glance: an edit of the harness's has its lines meanwhile: \(it.strip)")
        try await step { try fm.removeItem(atPath: bench.path("scratch.py")) }
        try await it.until { !it.strip.contains("scratch.py") }
        check(it.strip.count == 6, "glance: a file made and deleted again leaves the strip")
        let sum = it.sum(), names = it.names.sorted()

        await engine.say(.turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
        var lowest = Int.max
        while !chat.undo.ending.isEmpty { lowest = min(lowest, it.strip.count); try? await Task.sleep(for: .milliseconds(2)) }
        check(lowest == .max || lowest == 6, "glance: until the turn's own picture is there the number stands: \(lowest)")
        let turn = chat.turns.last?.id ?? ""
        _ = await chat.undo.result(of: turn)
        check(it.names.sorted() == names && it.sum() == sum && it.same(turn) && chat.undo.glanced == nil, "glance: and the turn's end has the same: \(it.sum()) and \(sum), \(it.names)")
        await chat.undo.read()
        check(chat.standing.allSatisfy { $0.path.hasSuffix("/.env") || $0.words == nil && $0.stays == nil }, "glance: with the lines, and all of it can be put back that is copied")
        check(ChatUndo.rest(after: .milliseconds(50), saving: false) == .seconds(2) && ChatUndo.rest(after: .milliseconds(600), saving: false) == .seconds(6)
              && ChatUndo.rest(after: .milliseconds(50), saving: true) == .seconds(15) && ChatUndo.rest(after: .seconds(2), saving: true) == .seconds(20), "glance: a look is followed by ten times its own rest, two seconds or 15 at the least")
    }

    /// A look gives way to a message and to a turn's end, and wherever it is stopped the pictures after it are whole.
    @MainActor private static func undoReviewGlanceGives(_ root: URL) async throws {
        let bench = try UndoBench(root, "review glance gives"), store = bench.store
        try bench.repository()
        for number in 0 ..< 2_000 { try bench.write("d\(number % 40)/f\(number).txt", "\(number)\n") }
        _ = await store.warm()
        func turn() -> UndoTurn { UndoTurn(harness: "claude", session: "s", turn: UUID().uuidString, began: Date(), ended: Date()) }
        var wrong: [String] = [], stopped = 0, seen = 0, longest = Duration.zero
        for round in 0 ..< 60 {
            let ticket = store.ask("one", turn())
            await store.wait(for: ticket)
            try bench.write("d1/f1.txt", "round \(round)\n")
            try bench.write("new \(round).txt", "x\n")
            if round % 3 == 0 { try? fm.removeItem(atPath: bench.path("new \(round - 1).txt")) }
            async let looked = store.glance(ticket)
            try? await Task.sleep(for: .milliseconds(round * 4 % 130))
            let asked = ContinuousClock.now, record = turn(), hurries = store.hurries
            // A message of another chat, at every second one, and then the end.
            let other = round % 2 == 0 ? store.ask("two", turn()) : nil
            let ended = await withCheckedContinuation { answer in store.schedule { answer.resume(returning: $0.end(ticket, record, chat: "one", hurries: hurries, ran: true)) } }
            longest = max(longest, .now - asked)
            switch await looked {
            case .seen(let found): seen += 1; if found?.count != (round % 3 == 0 && round > 0 ? 3 : 2) { wrong.append("\(round): the look has \(found?.count ?? 0)") }
            case .busy: stopped += 1
            case .blind: wrong.append("\(round): blind")
            }
            let files = (try? ended.get())??.files.map(\.shown).sorted() ?? []
            let true_ = (["d1/f1.txt", "new \(round).txt"] + (round % 3 == 0 && round > 0 ? ["new \(round - 1).txt"] : [])).sorted()
            if files != true_ { wrong.append("\(round): \(files)") }
            if let other { store.schedule { $0.drop(other) } }
        }
        check(wrong.isEmpty, "glance: wherever a look is stopped, the turn's own picture has everything: \(wrong.prefix(4)) (\(seen) seen, \(stopped) stopped)")
        check(stopped > 0 && seen > 0, "glance: both came: \(seen) seen, \(stopped) stopped")
        print("MEASURED the longest wait for a turn's end behind a look, with its own picture: \(longest)")
        let ticket = store.ask("one", turn())
        await store.wait(for: ticket)
        try bench.write("d1/f1.txt", "last\n")
        // The picture is there a moment before the store is at rest.
        try? await Task.sleep(for: .milliseconds(200))
        async let first = store.glance(ticket)
        async let second = store.glance(ticket)
        let both = await [first, second], busy = both.count { if case .busy = $0 { true } else { false } }
        check(busy == 1, "glance: never two at once: \(busy)")
        await store.drop(ticket)
        if case .blind = await store.glance(ticket) {} else { check(false, "glance: without a picture from before there is nothing to compare with") }
    }

    /// What a look costs, in a usual project and in one of nearly the most files that have pictures.
    @MainActor private static func undoReviewGlanceCost(_ root: URL) async throws {
        for (name, count) in [("usual", 1_500), ("large", 49_000)] {
            let bench = try UndoBench(root, "review glance " + name), store = bench.store
            try bench.repository()
            for number in 0 ..< count { try bench.write("d\(number / 1_000)/e\(number / 100 % 10)/f\(number).ts", "export const value = \(number)\n") }
            let warm = ContinuousClock.now
            _ = await store.warm()
            print("MEASURED \(count) files: the first picture \(ContinuousClock.now - warm)")
            let ticket = store.ask("one", UndoTurn(harness: "claude", session: "s", turn: "t", began: Date(), ended: Date()))
            await store.wait(for: ticket)
            try? await Task.sleep(for: .milliseconds(200))
            var times: [Duration] = [], still: [Duration] = []
            for round in 0 ..< 6 {
                try bench.write("d0/e0/f0.ts", "round \(round)\n")
                try bench.write("new\(round).ts", "x\n")
                var began = ContinuousClock.now
                guard case .seen(let found) = await store.glance(ticket), found?.count == round + 2 else { check(false, "glance: a look at \(count) files finds the change"); continue }
                times.append(.now - began)
                began = .now
                _ = await store.glance(ticket)
                still.append(.now - began)
            }
            print("MEASURED \(count) files: a look \(times.sorted()), and with nothing new \(still.sorted())")
        }
    }

    /// A harness that goes on with a conversation says its turns again. However slowly they are taken in, every turn is found
    /// among the kept ones after it, with its files and Undo, and the strip never counts half of them.
    @MainActor private static func undoReviewSaidAgain(_ root: URL) async throws {
        let it = try ReviewBench(root, "review said again"), bench = it.bench
        await it.keeper.store(bench.project).warm()
        for number in 0 ..< 3 { try await it.turn { try bench.write("f\(number).txt", "\(number)\n") } }
        let whole = it.sum(), session = it.chat.session
        /// The turns as the harness says them again, under ids of its own.
        func said(_ turns: [ChatTurn], steps: Int = 1) -> [ChatEvent] {
            turns.enumerated().flatMap { index, turn -> [ChatEvent] in
                guard case .user(let message)? = turn.items.first?.content else { return [] }
                return [.turnStarted(id: "again-\(index)"), .user(id: "again-user-\(index)", message)]
                    + (0 ..< steps).flatMap { step -> [ChatEvent] in
                        [.toolStarted(id: "again-\(index)-\(step)", name: "run_shell_command", kind: .execute, title: "make"), .toolFinished(id: "again-\(index)-\(step)", output: "", failed: false)]
                    } + [.turnEnded(.endTurn, usage: nil)]
            }
        }
        func back(_ engine: SayingAgainEngine, _ turns: [ChatTurn], _ keeper: UndoKeeper, _ folder: String) async throws -> ChatSessionController {
            let chat = ChatSessionController(harness: "claude", folder: folder, model: "m", session: session, copies: UndoKeeper(keeper.base, limits: keeper.limits, tools: bench.tools)) { _ in engine }
            chat.load(ChatHistory(turns: turns))
            try await it.until { !chat.undo.turns.isEmpty }
            return chat
        }
        /// Until the last of the turns is said, and a moment for what comes after it. What the strip had meanwhile.
        func through(_ chat: ChatSessionController, _ last: String) async throws -> Set<Int> {
            var counts = Set<Int>()
            try await it.until {
                counts.insert(ChatChangesStrip.files(of: chat).count)
                return chat.turns.last?.id == last && chat.turns.last?.stop != nil
            }
            let end = ContinuousClock.now + .milliseconds(400)
            while ContinuousClock.now < end { counts.insert(ChatChangesStrip.files(of: chat).count); try? await Task.sleep(for: .milliseconds(5)) }
            return counts
        }

        // A moment longer between two of them than the app took for silence.
        let slow = try await back(SayingAgainEngine(harness: "qwen", turns: said(it.chat.turns), pace: .milliseconds(70)), it.chat.turns, it.keeper, bench.project)
        check(ChatChangesStrip.files(of: slow).count == 3, "again: before the harness says them the strip has all three")
        slow.begin()
        let counts = try await through(slow, "again-2")
        check(slow.undo.turns.count == 3 && slow.turns.allSatisfy { slow.undo.turns[$0.id]?.count == 1 }, "again: said again slowly, each turn has its files and Undo: \(slow.undo.turns.keys.sorted())")
        check(slow.standing.count == whole.0 && counts == [3], "again: and the strip had all of them all the while: \(counts)")
        check(slow.turns.map { slow.undo.card($0.id, files: [], busy: false).undo } == [.can, .can, .can], "again: their cards offer it")
        // The next message matches them once more, which changes nothing.
        let turns = slow.turns, places = slow.undo.turns
        _ = try await slow.ready()
        check(slow.turns == turns && slow.undo.turns == places, "again: matched once more they are the same")

        // A turn that the harness says only after its start: matched when it comes.
        let late = SayingAgainEngine(harness: "qwen", turns: said(Array(it.chat.turns.prefix(2)))), chat = try await back(late, it.chat.turns, it.keeper, bench.project)
        chat.begin()
        try await it.until { chat.turns.last?.id == "again-1" && chat.turns.last?.stop != nil && !chat.repeating }
        check(chat.undo.turns.count == 2, "again: two of three are there: \(chat.undo.turns.count)")
        for event in said(it.chat.turns).suffix(5) { await late.say(event) }
        _ = try await through(chat, "again-2")
        check(chat.undo.turns.count == 3 && chat.undo.turns["again-2"]?.count == 1, "again: a turn that comes after the others were matched is found too: \(chat.undo.turns.keys.sorted())")

        // The program says them and hangs before it is there: no turn is said to have lost its Undo, and the number stands.
        let stuck = try await back(SayingAgainEngine(harness: "qwen", turns: said(it.chat.turns), hangs: true), it.chat.turns, it.keeper, bench.project)
        let had = stuck.turns.map(\.id)
        stuck.begin()
        var stands = Set<Int>()
        let waits = ContinuousClock.now + .milliseconds(600)
        while ContinuousClock.now < waits { stands.insert(ChatChangesStrip.files(of: stuck).count); try? await Task.sleep(for: .milliseconds(5)) }
        check(stuck.turns.map(\.id) == had, "again: the column keeps the turns it had while the program hangs: \(stuck.turns.map(\.id))")
        check(stands == [3] && stuck.turns.allSatisfy { stuck.undo.card($0.id, files: [], busy: false).foot?.hasPrefix("Can’t be undone") != true }, "again: while a program hangs the strip keeps its number: \(stands)")
        await stuck.end()

        // Two hundred turns, each with ten steps, of which the last ones change files.
        let long = try ReviewBench(root, "review said again long")
        await long.keeper.store(long.bench.project).warm()
        for number in 0 ..< 40 { try await long.turn { try long.bench.write("f\(number).txt", "\(number)\n") } }
        let before = (0 ..< 160).map { number in
            ChatTurn(id: "old-\(number)", items: [ChatItem(id: "old-user-\(number)", content: .user(ChatUserMessage(text: "Before \(number)")))], stop: .endTurn)
        }
        let all = before + long.chat.turns
        let engine = SayingAgainEngine(harness: "qwen", turns: said(all, steps: 10), pace: .microseconds(300))
        let many = ChatSessionController(harness: "claude", folder: long.bench.project, model: "m", session: long.chat.session, copies: UndoKeeper(long.keeper.base, limits: long.keeper.limits, tools: long.bench.tools)) { _ in engine }
        many.load(ChatHistory(turns: all))
        try await it.until { many.undo.turns.count == 40 }
        let began = ContinuousClock.now
        many.begin()
        let numbers = try await through(many, "again-199")
        print("MEASURED 200 turns of ten steps said again, taken in: \(ContinuousClock.now - began)")
        check(many.undo.turns.count == 40 && many.undo.turns["again-199"]?.count == 1 && numbers == [40], "again: of two hundred turns every one has what it had: \(many.undo.turns.count), \(numbers)")
    }

    /// What a subagent edited is said once: neither the harness's records nor its program say it again. What the pictures don't have
    /// of it either, a file outside the project or one that git ignores, stands in the lists all the same once the chat comes back.
    @MainActor private static func undoReviewAgents(_ root: URL) async throws {
        func made(_ path: String, _ text: String) throws -> DiffModel {
            try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: false, encoding: .utf8)
            return .writing(text, path: path)
        }
        func total(_ chat: ChatSessionController) -> (Int, Int, Int) { (chat.standing.count, chat.allChanges.added, chat.allChanges.removed) }
        let it = try ReviewBench(root, "review agents"), bench = it.bench, chat = it.chat
        try bench.repository()
        for name in ["a.txt", "b.txt"] { try bench.write(name, "1\n") }
        try bench.write(".gitignore", "*.log\n")
        await it.keeper.store(bench.project).warm()
        let out = bench.base.appendingPathComponent("outside/agent.txt").path, own = bench.base.appendingPathComponent("outside/own.txt").path, passing = bench.base.appendingPathComponent("outside/passing.txt").path
        let edit = DiffModel.replacing("1\n", with: "2\n", path: bench.path("a.txt"), line: 1)
        // The first turn's subagent writes nothing that the pictures have.
        let first = try await it.turn(agent: [try made(out, "x\ny\n"), try made(bench.path("agent.log"), "one\n"), try made(passing, "gone\n")]) { try fm.removeItem(atPath: passing) }
        let second = try await it.turn([edit, try made(own, "o\n")], agent: [.replacing("1\n", with: "2\n3\n", path: bench.path("b.txt"), line: 1), .replacing("o\n", with: "o\np\n", path: own, line: 1)]) {
            try bench.write("a.txt", "2\n")
            try bench.write("b.txt", "2\n3\n")
        }
        let names = [out, bench.path("agent.log"), bench.path("a.txt"), own, bench.path("b.txt")]
        check(chat.standing.map(\.path).sorted() == names.sorted(), "agents: while the chat is open the lists have what its subagents edited: \(it.names)")
        let sum = total(chat), again = try await it.again(records: true)
        check(again.standing.map(\.path).sorted() == names.sorted() && total(again) == sum, "agents: and after a new start as well, though the records have nothing of it: \(total(again)) and \(sum), \(again.standing.map { ChatRevert.relative($0.path, folder: bench.project) })")
        await again.undo.read()
        check(total(again) == sum && again.allChanges.outside == [out, own], "agents: with the same numbers once the lines are read, and the ones outside apart: \(total(again))")
        let there = again.standing.first { $0.path == out }
        check(there?.created == true && there?.words == DiffModel.unkept && there?.hunks.isEmpty == true && there?.stays != nil, "agents: a file made by one is new still, and Review says that its lines weren't kept: \(there?.words ?? "nothing")")
        // The cards, also that of a turn of which the records say no edit at all.
        func card(_ turn: String) -> ChatTurnChanges {
            let id = "kept-" + turn, said = again.turns.first { $0.id == id }.map { ChatChanges.of($0, in: bench.project) } ?? []
            return again.undo.card(id, files: said, said: again.said(id), busy: false, taken: again.taken)
        }
        func shows(_ turn: String) -> Bool {
            ChatBlock.placed(again.turns, folder: bench.project, reverted: again.reverted, undoable: again.undo.carded, emptied: again.emptied).contains { if case .changes("kept-" + turn, _) = $0.block { true } else { false } }
        }
        check(shows(first) && card(first).count == 2 && card(first).added == 3 && card(first).rows.map(\.badge) == [ChatFileBadge.outsideWords, nil], "agents: the turn's card is there with them: \(card(first).rows)")
        check(card(second).count == 3 && (card(first).added + card(second).added, card(first).removed + card(second).removed) == (sum.1, sum.2), "agents: and the cards have the numbers of the list: \(card(second).rows)")
        // Taken back while the chat was open, it stays taken back.
        check(await chat.takeBack([it.file("agent.log")!]).isEmpty && !bench.there("agent.log"), "agents: an ignored file goes back by its lines")
        let back = try await it.again(records: true)
        check(!back.standing.contains { $0.path.hasSuffix("agent.log") } && total(back) == total(chat), "agents: and isn't there again after a new start: \(total(back)) and \(total(chat))")

        // A folder with too many files for pictures: what the harness said is all there is.
        var limits = UndoLimits()
        limits.files = 3
        let large = try ReviewBench(root, "review agents large", limits: limits)
        for name in ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"] { try large.bench.write(name, "1\n") }
        for name in ["a.txt", "b.txt"] {
            try large.bench.write(name, "2\n")
            try await large.turn(agent: [.replacing("1\n", with: "2\n", path: large.bench.path(name), line: 1)])
        }
        let later = try await large.again(records: true)
        try await large.until { later.blind != nil }
        check(large.names == ["a.txt", "b.txt"] && later.standing.map(\.path) == large.chat.standing.map(\.path) && total(later) == total(large.chat) && later.blind == .files(3),
              "agents: in a folder too large for copies too: \(large.names) \(total(later)) \(String(describing: later.blind))")
        large.chat.undo.arrange(large.chat.turns)
        check(large.chat.undo.unmoved.isEmpty && large.chat.blind == .files(3), "agents: where a turn without copies is never taken for one that changed nothing: \(large.chat.undo.unmoved)")
    }

    /// Review has a group for each place, the line says how many files are outside, and both say "At least" where something is known to
    /// be missing, with the reason.
    @MainActor private static func undoReviewPlaces(_ root: URL) async throws {
        var limits = UndoLimits()
        limits.repositories = 2
        let it = try ReviewBench(root, "review places", limits: limits), bench = it.bench, chat = it.chat
        for name in ["api", "web"] {
            try bench.write(name + "/a.txt", "1\n")
            try bench.git(["init", "-q", name])
        }
        try bench.write("notes.txt", "1\n")
        await it.keeper.store(bench.project).warm()
        let runs = Mutex<[String]>([]), script = bench.base.appendingPathComponent("tools/build.py").path
        chat.undo.leaves = { _ in runs.withLock { $0 } }
        chat.undo.patrol = { _ in .milliseconds(10) }
        func places() -> [String] { chat.places.map { "\($0.kind) \(ChatReviewSheet.title($0)): \($0.files.map { ($0.path as NSString).lastPathComponent }.joined(separator: " "))" } }

        let one = try await it.turn { try bench.write("notes.txt", "2\n") }
        check(chat.places.map(\.kind) == [.project] && it.card(one).foot == "By a command it ran, or by you meanwhile.", "places: the project's own files alone are one place: \(places())")
        let two = try await it.turn([.writing("print(1)\n", path: script)]) {
            try fm.createDirectory(atPath: (script as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try "print(1)\n".write(toFile: script, atomically: false, encoding: .utf8)
            for name in ["api", "web"] { try bench.write(name + "/a.txt", "2\n") }
            try bench.write("web/b.txt", "x\n")
            try bench.write("notes.txt", "3\n")
        }
        check(places() == ["project project: notes.txt", "repository api: a.txt", "repository web: a.txt b.txt", "outside Outside the Project: build.py"], "places: then the repositories, and what is outside: \(places())")
        check(chat.places.flatMap(\.files).count == it.sum().0 && chat.least.isEmpty && ChatReviewSheet.counted(5, outside: 1, least: false) == "5 files, 1 outside the project" && ChatReviewSheet.counted(2, outside: 2, least: true) == "At least 2 files outside the project",
              "places: every file has one, and nothing is missing: \(chat.least)")
        check(it.card(two).foot == "Undo leaves the 3 files in api and web and the one outside the project as they are. Review can take back those in the two repositories.", "places: the card says what Undo leaves, and what Review can do: \(it.card(two).foot ?? "nothing")")
        let three = try await it.turn { try bench.write("web/b.txt", "y\n") }
        check(it.card(three).foot == "By a command it ran, or by you meanwhile. Undo is for the project’s own files. Review can take back the one in web." && it.card(three).undo == .none, "places: also where there is nothing to undo: \(it.card(three).foot ?? "nothing")")
        await chat.undo.undo(two, edits: [])
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        check(it.card(two).undo == .partly && it.card(two).foot == "Review can take them back.", "places: and after an undo: \(it.card(two).foot ?? "nothing")")

        // Something is missing: a repository that came with the turn, one that can't be looked at, a program that goes on, and what it did.
        // It comes at once: of a folder that a look saw before it became a repository the files are known.
        let made = bench.base.appendingPathComponent("made").path
        try fm.createDirectory(atPath: made, withIntermediateDirectories: true)
        try "1\n".write(toFile: made + "/a.txt", atomically: false, encoding: .utf8)
        try bench.git(["init", "-q", made])
        let four = try await it.turn { try fm.moveItem(atPath: made, toPath: bench.path("new")); runs.withLock { $0 = ["python3"] } }
        guard await it.comes({ chat.undo.writing != nil }) else { return check(false, "places: what a turn left at work is followed") }
        check(chat.least == ["python3 is still running, and may be changing files.", "Something changed in new, a repository of its own, and which files isn’t known."] && !it.strip.isEmpty, "places: what is missing is said, each with its reason: \(chat.least)")
        check(it.card(four).rows.map(\.path) == ["new"] && it.card(four).foot?.hasSuffix("Changes in new, a repository of its own, are not undone.") == true, "places: and on the card: \(it.card(four).foot ?? "nothing")")
        try bench.write("late.txt", "x\n")
        runs.withLock { $0 = [] }
        try await it.until { chat.undo.writing == nil && !chat.allChanges.maybe.isEmpty }
        check(places().last == "maybe May Be by This Chat: late.txt" && chat.least.contains("1 file may have been changed by this chat or by somebody else.") && !it.names.contains("late.txt"), "places: what may be the chat's stands apart and doesn't count: \(places())")
        check(ChatChangesStrip.unlisted([], unread: ["a", "b"]) == ["a and b are too large to look through, so changes there may be missing."] && ChatChangesStrip.writing(["make", "node"]).hasPrefix("make and node are still running"), "places: in plain words")

        // A turn whose message went before its picture: while it runs, nobody knows what its commands do.
        chat.undo.rest = { _ in .milliseconds(20) }
        try await chat.send("Late")
        try await it.until { chat.openTurn != nil }
        check(chat.undo.dark == nil && !chat.least.contains(ChatChangesStrip.blind(.late)), "places: with a picture nothing is said of that")
        await it.engine.say(.turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
    }

    /// What is found outside the project by other means than the harness's word: sure files count, the others are named apart; both are
    /// written down with their turn, also when they come after its end.
    @MainActor private static func undoReviewOutside(_ root: URL) async throws {
        let it = try ReviewBench(root, "review outside"), bench = it.bench, chat = it.chat
        try bench.write("a.txt", "1\n")
        await it.keeper.store(bench.project).warm()
        let base = bench.base.path + "/elsewhere"
        func out(_ name: String, _ kind: UndoFile.Kind = .changed, sure: Bool = true) -> UndoOutside { UndoOutside(path: base + "/" + name, kind: kind, sure: sure) }
        try fm.createDirectory(atPath: base, withIntermediateDirectories: true)
        for name in ["own.txt", "made.txt", "other.txt", "off.txt"] { try "x\n".write(toFile: base + "/" + name, atomically: false, encoding: .utf8) }
        // While the turn runs, beside the harness's own word of one of them.
        try await chat.send("Go")
        try await it.until { chat.openTurn != nil }
        let open = chat.turns.last?.id ?? "", own = DiffModel.writing("x\n", path: base + "/own.txt")
        await it.engine.say(.toolStarted(id: "w", name: "Write", kind: .edit, title: own.path), .toolUpdated(id: "w", ChatToolUpdate(diffs: [own])), .toolFinished(id: "w", output: "", failed: false))
        try await it.until { it.strip.count == 1 }
        chat.undo.outside([out("own.txt"), out("made.txt", .new), out("other.txt", sure: false)], in: open)
        check(it.strip == [own.path, base + "/made.txt"] && it.file(own.path)?.hunks.count == 1 && chat.allChanges.outside.count == 2, "outside: a sure one counts, and one that the harness said has its lines, once: \(it.strip)")
        check(chat.allChanges.maybe.map(\.path) == [base + "/other.txt"] && chat.least.count == 1, "outside: one that isn't sure is apart: \(chat.allChanges.maybe.map(\.path))")
        await it.engine.say(.turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
        _ = await chat.undo.result(of: open)
        // More of it after the end, of a turn that changed nothing in the project.
        chat.undo.outside([out("own.txt"), out("made.txt", .new), out("late.txt", .deleted), out("other.txt", sure: false)], in: open)
        check(it.names == [own.path, base + "/made.txt", base + "/late.txt"] && it.shows(open) && it.card(open).count == 3 && it.card(open).undo == .none, "outside: what comes after the turn's end is the turn's too, on its card and in the lists: \(it.names) \(it.card(open).count)")
        await it.keeper.store(bench.project).outside(UUID(), [])
        let again = try await it.again()
        check(again.standing.map(\.path) == chat.standing.map(\.path) && again.allChanges.maybe.map(\.path) == chat.allChanges.maybe.map(\.path), "outside: and is there after a new start: \(again.standing.map(\.path))")
        chat.undo.outside([], in: open)
        check(it.names == [own.path] && chat.allChanges.maybe.isEmpty, "outside: an empty list takes them away: \(it.names)")
        // A turn that changed nothing else: its card has Review and nothing to commit, and says what is gone and what has another name.
        let alone = try await it.turn()
        chat.undo.outside([out("app.txt", .new), out("old.txt", .deleted), UndoOutside(path: base + "/to.txt", old: base + "/from.txt", kind: .changed, sure: true)], in: alone)
        let card = it.card(alone)
        check(card.rows.map(\.badge) == ["Outside the project", "Deleted, outside the project", "Renamed, outside the project"] && !card.commits && chat.undo.reviews(alone, []) && it.shows(alone),
              "outside: a card of such files alone has Review and no Commit, and says what became of them: \(card.rows.map { $0.badge ?? "nothing" })")
        let beside = try await it.turn { try bench.write("a.txt", "2\n") }
        chat.undo.outside([out("old2.txt", .deleted)], in: beside)
        check(it.card(beside).commits && chat.undo.reviews(beside, []) && it.card(beside).rows.count == 2, "outside: beside one of the project's it has both")
        let nothing = try await it.turn()
        check(!chat.undo.reviews(nothing, []) && !it.shows(nothing), "outside: and a turn that changed nothing has no card")
        // Something is missing there, in a turn of which nothing is known: also after a new start, until macOS has told it all.
        check(chat.least.isEmpty && it.card(beside).heading == "2 files changed", "outside: nothing is missing so far: \(chat.least)")
        chat.undo.outside([out("old2.txt", .deleted)], missing: true, in: beside)
        check(it.card(beside).heading == "At least 2 files changed" && it.card(beside).least == chat.least && it.card(alone).heading == "3 files changed", "outside: the turn's card says at least too, and no other one: \(it.card(beside).heading)")
        chat.undo.outside([out("old2.txt", .deleted)], in: beside)
        chat.undo.outside([], missing: true, in: nothing)
        await it.keeper.store(bench.project).outside(UUID(), [])
        let later = try await it.again()
        check(chat.least == [ChatChangesStrip.unheard] && later.least == [ChatChangesStrip.unheard] && !it.strip.isEmpty, "outside: where macOS didn't tell of everything the line says at least, and why, after a new start too: \(chat.least) \(later.least)")
        chat.undo.outside([], in: nothing)
        check(chat.least.isEmpty, "outside: and no longer once it has: \(chat.least)")
        let bare = try ReviewBench(root, "review outside alone")
        await bare.keeper.store(bare.bench.project).warm()
        let only = try await bare.turn()
        check(ChatChangesStrip.word(of: bare.chat) == nil, "outside: a chat that changed nothing has no line")
        bare.chat.undo.outside([], missing: true, in: only)
        check(bare.strip.isEmpty && ChatChangesStrip.word(of: bare.chat) == "Files outside the project may have changed", "outside: one of which only that is known says so: \(ChatChangesStrip.word(of: bare.chat) ?? "nothing")")
        // With Keep Copies for Undo off nothing is written down.
        it.keeper.keeps = false
        let off = try await it.turn()
        chat.undo.outside([out("off.txt")], in: off)
        check(it.names.contains(base + "/off.txt"), "outside: without copies it shows while the chat is open")
        check(it.card(off).heading == "At least 1 file changed" && it.card(off).least == [ChatChangesStrip.blind(.off)] && chat.least == it.card(off).least, "outside: and its card says at least, as the line does: \(it.card(off).heading) \(it.card(off).least)")
        await it.keeper.store(bench.project).warm()
        let paper = try String(contentsOf: it.keeper.store(bench.project).place.appendingPathComponent("turns.json"), encoding: .utf8)
        check(!paper.contains("off.txt") && !paper.contains("made.txt"), "outside: and is written down nowhere")
    }

    /// What git ignores doesn't count, and Review says how much of it changed while the chat's turns ran, and where: each file once.
    @MainActor private static func undoReviewPassed(_ root: URL) async throws {
        let it = try ReviewBench(root, "review passed"), bench = it.bench, chat = it.chat
        try bench.repository()
        try bench.write(".gitignore", "build/\n*.log\n.next/\n")
        try bench.write("a.txt", "1\n")
        for number in 0 ..< 5 { try bench.write("build/\(number).js", "1\n") }
        try bench.write("web/a.txt", "1\n")
        try bench.write("web/.gitignore", "cache/\n")
        try bench.write("web/cache/there.txt", "1\n")
        try bench.git(["init", "-q", "web"])
        await it.keeper.store(bench.project).warm()
        try await Task.sleep(for: .milliseconds(50))
        // In folders that were there before the turn, and in new ones; one of them written by the harness.
        try await it.turn([.writing("own\n", path: bench.path("build/own.js"))]) {
            try bench.write("build/own.js", "own\n")
            try bench.write("a.txt", "2\n")
            for number in 0 ..< 3 { try bench.write("build/\(number).js", "2\n") }
            for number in 0 ..< 4 { try bench.write(".next/server/\(number).js", "1\n") }
            try bench.write("debug.log", "x\n")
            try bench.write("web/cache/new.txt", "1\n")
        }
        try await Task.sleep(for: .milliseconds(50))
        try bench.write("build/4.js", "the person's\n")
        try await Task.sleep(for: .milliseconds(50))
        try await it.turn { try bench.write("build/0.js", "3\n") }
        await chat.undo.pass(chat.allChanges.files.map(\.file))
        let places = Dictionary(uniqueKeysWithValues: chat.undo.passes.filter { $0.count > 0 }.map { ($0.place, $0.count) })
        check(places == ["build": 3, ".next": 4, "": 1, "web/cache": 1], "passed: each ignored file counts once, however many turns wrote it, without the harness's own and the person's: \(places)")
        check(it.names == ["build/own.js", "a.txt"], "passed: and none of them is in the lists: \(it.names)")
        check(UndoPassed.words(chat.undo.passes) == "Not counted: 9 files that git ignores, in .next, build, the project’s own folder and 1 other place.", "passed: Review says so: \(UndoPassed.words(chat.undo.passes) ?? "nothing")")
        let again = try await it.again()
        await again.undo.pass(again.allChanges.files.map(\.file))
        check(again.undo.passes == chat.undo.passes, "passed: and says the same after a new start: \(again.undo.passes)")
        check(UndoPassed.words([]) == nil && UndoPassed.words([UndoPassed(place: "", count: 1)]) == "Not counted: 1 file that git ignores, in the project’s own folder."
              && UndoPassed.words([UndoPassed(place: "node_modules", count: 1_204, more: true, tools: true)]) == "Not counted: at least 1,204 files in folders that tools fill, node_modules.", "passed: in few words")
        // A folder with more than is looked through.
        var limits = UndoLimits()
        limits.repository = 4
        let large = try UndoBench(root, "passed large", limits: limits)
        try large.write("a.txt", "1\n")
        for folder in 0 ..< 4 { for number in 0 ..< 10 { try large.write("node_modules/p\(folder)/\(number).js", "1\n") } }
        await large.store.warm()
        let all = await large.store.passed(in: [0 ... .max], but: [])
        check(all.count == 1 && all[0].more && all[0].tools && all[0].count > 0 && all[0].count < 40, "passed: of a folder too large to go through it says at least: \(all)")
    }

    /// A folder with repositories in it: what commands change there counts file by file, the same in the strip, on the card and in
    /// Review, while the turn runs, after it and after a new start. Review takes back what it shows; Undo leaves it.
    @MainActor private static func undoReviewInner(_ root: URL) async throws {
        let it = try ReviewBench(root, "review inner"), bench = it.bench, chat = it.chat
        try bench.write("notes.txt", "1\n")
        for name in ["web", "api"] {
            try bench.write(name + "/index.txt", (1 ... 30).map { "\($0)\n" }.joined())
            try bench.write(name + "/old.txt", "one\ntwo")
            try bench.git(["init", "-q", "-b", "main", name])
            try bench.git(["-C", name, "add", "-A"])
            try bench.git(["-C", name, "commit", "-qm", "First"])
        }
        await it.keeper.store(bench.project).warm()
        let script = bench.base.appendingPathComponent("build.py").path
        try "print(1)\n".write(toFile: script, atomically: false, encoding: .utf8)
        func change() throws {
            try bench.write("web/index.txt", bench.read("web/index.txt")!.replacingOccurrences(of: "\n3\n", with: "\nthree\n").replacingOccurrences(of: "\n27\n", with: "\n27\nmore\n"))
            try bench.write("web/data/menu.json", "{}\n")
            try fm.removeItem(atPath: bench.path("api/old.txt"))
            try Data([0, 1, 255]).write(to: URL(fileURLWithPath: bench.path("api/logo.bin")))
        }

        // Two scripts written outside and run: nothing in the project's own files changes.
        chat.undo.rest = { _ in .milliseconds(20) }
        try await chat.send("Build")
        try await it.until { chat.openTurn != nil }
        await it.engine.say(.toolStarted(id: "w", name: "Write", kind: .edit, title: script), .toolUpdated(id: "w", ChatToolUpdate(diffs: [.writing("print(1)\n", path: script)])), .toolFinished(id: "w", output: "", failed: false),
                            .toolStarted(id: "r", name: "Bash", kind: .execute, title: "python3"))
        try change()
        await it.engine.say(.toolFinished(id: "r", output: "", failed: false))
        try await it.until { it.strip.count == 5 }
        check(it.names == [script, "api/logo.bin", "api/old.txt", "web/data/menu.json", "web/index.txt"] && it.strip == it.names && it.sum() == (5, 4, 3), "inner: while the turn runs, what a script changes in the repositories counts beside the script: \(it.names) \(it.sum())")
        let sum = it.sum()
        await it.engine.say(.turnEnded(.endTurn, usage: nil))
        try await it.until { !chat.busy }
        let turn = chat.turns.last?.id ?? ""
        _ = await chat.undo.result(of: turn)
        await chat.undo.read()
        check(it.sum() == sum && it.same(turn) && it.card(turn).undo == .none, "inner: at the turn's end the card and Review have the same, and there is nothing to undo: \(it.sum()) \(it.card(turn).count)")
        check(it.file("web/index.txt")?.hunks.count == 2 && it.file("web/index.txt")?.stays == nil && it.file("web/data/menu.json")?.created == true && it.file("api/old.txt")?.deleted == true && it.file("api/logo.bin")?.stays == DiffModel.innerStays,
              "inner: with their lines, and what has none can't be taken back")
        check(chat.allChanges.outside == [script], "inner: none of them is outside the project")
        let again = try await it.again()
        check(again.standing.map(\.path) == chat.standing.map(\.path) && again.allChanges.added == sum.1, "inner: after a new start it is the same: \(again.standing.count)")

        // A part, a file and all of them.
        try chat.revert([0], of: it.file("web/index.txt")!)
        check(bench.read("web/index.txt")?.contains("\n3\n") == true && bench.read("web/index.txt")?.contains("more") == true && it.file("web/index.txt")?.added == 1 && it.same(turn), "inner: a part goes back by itself: \(it.sum())")
        check(await chat.takeBack([it.file("api/old.txt")!]).isEmpty && bench.read("api/old.txt") == "one\ntwo" && it.file("api/old.txt") == nil && it.same(turn), "inner: a file is back to its last byte, and on no list any more")
        let left = await chat.takeBack(ChatReviewSheet.parted(chat.standing, folder: bench.project).inside)
        check(left == ["api/logo.bin stays as it is. " + DiffModel.innerStays] && !bench.there("web/data") && bench.read("web/index.txt") == (1 ... 30).map { "\($0)\n" }.joined(), "inner: and the rest, but for the one without lines: \(left)")
        check(it.names == [script, "api/logo.bin"] && it.same(turn), "inner: which stays in the lists: \(it.names)")
        let later = try await it.again()
        check(later.standing.map(\.path) == chat.standing.map(\.path), "inner: also after a new start: \(later.standing.map(\.path))")

        // With files of the project's own: Undo puts those back and leaves the others.
        let both = try await it.turn { try bench.write("notes.txt", "2\n"); try bench.write("web/index.txt", "short\n"); try bench.write("api/index.txt", "short\n") }
        await chat.undo.undo(both, edits: [])
        check(chat.undo.asking?.plan.files.map(\.shown) == ["notes.txt"] && chat.undo.asking?.plan.repositories == ["api", "web"], "inner: the undo's sheet has the project's own, and names the repositories")
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        check(bench.read("notes.txt") == "1\n" && bench.read("web/index.txt") == "short\n" && it.names.contains("web/index.txt") && !it.names.contains("notes.txt"), "inner: an undo leaves what is in the repositories, and the lists keep it: \(it.names)")
        check(it.card(both).undo == .partly && it.card(both).rows.map(\.path) == ["api/index.txt", "web/index.txt"], "inner: as the card says: \(it.card(both).rows.map(\.path))")
        // Another turn on the same file, taken back through both.
        try await it.turn { try bench.write("web/index.txt", "shorter\n") }
        check(await chat.takeBack([it.file("web/index.txt")!]).isEmpty && bench.read("web/index.txt") == (1 ... 30).map { "\($0)\n" }.joined(), "inner: a file goes back through every turn that changed it")
        // What Review has taken back is none of the files that Undo leaves.
        let more = try await it.turn { for name in ["notes.txt", "web/index.txt", "api/index.txt"] { try bench.write(name, "more\n") } }
        check(it.card(more).foot?.hasSuffix("Undo leaves the 2 files in api and web as they are. Review can take them back.") == true, "inner: the card says what Undo leaves: \(it.card(more).foot ?? "nothing")")
        check(await chat.takeBack([it.file("web/index.txt")!]).isEmpty && it.card(more).foot?.hasSuffix("Undo leaves the file in api as it is. Review can take it back.") == true, "inner: and not what Review has taken back: \(it.card(more).foot ?? "nothing")")
    }

    /// What is never copied counts as any file: one whose name says it holds a secret, and one that is too large. Nothing of what they
    /// hold is said, and no undo touches them.
    @MainActor private static func undoReviewUncopied(_ root: URL) async throws {
        var limits = UndoLimits()
        limits.file = 1_000
        let it = try ReviewBench(root, "review uncopied", limits: limits), bench = it.bench, chat = it.chat
        for name in ["a.txt", ".env", "old.pem"] { try bench.write(name, "1\n") }
        try bench.write("grows.csv", "1,2\n")
        await it.keeper.store(bench.project).warm()
        let one = try await it.turn { try bench.write(".env", "KEY=made up\n") }
        check(it.names == [".env"] && it.shows(one) && it.card(one).count == 1 && it.card(one).undo == .none && it.sum() == (1, 0, 0), "uncopied: a turn that changed a secret alone changed a file, and there is nothing to undo: \(it.names) \(it.card(one).rows)")
        let two = try await it.turn {
            try bench.write("a.txt", "2\n")
            try bench.write("film.bin", String(repeating: "x", count: 2_000))
            try bench.write("grows.csv", String(repeating: "1,2\n", count: 500))
            try fm.removeItem(atPath: bench.path("old.pem"))
            try bench.write(".env", "KEY=another\n")
        }
        check(it.names == [".env", "a.txt", "film.bin", "grows.csv", "old.pem"] && it.strip == it.names && it.card(two).count == 5, "uncopied: with others it counts among them, once for both turns: \(it.names) and \(it.card(two).count)")
        check(it.file("film.bin")?.created == true && it.file("grows.csv")?.created == false && it.file("old.pem")?.deleted == true && it.file(".env")?.created == false, "uncopied: as what it is: new, changed or gone, also one that has grown too large")
        check(it.file(".env")?.words == UndoAside(shown: "", why: .secret).words && it.file("film.bin")?.words == UndoAside(shown: "", why: .large).words && chat.standing.allSatisfy { $0.path.hasSuffix("a.txt") || $0.hunks.isEmpty && $0.added == 0 },
              "uncopied: Review says why it has no lines: \(it.file(".env")?.words ?? "nothing")")
        guard let env = it.file(".env") else { return check(false, "uncopied: what is never copied is in Review: \(it.names)") }
        check(await chat.takeBack([env]) == [".env stays as it is. " + UndoAside.stays] && bench.read(".env") == "KEY=another\n", "uncopied: and doesn't take it back")
        let again = try await it.again()
        check(again.standing.map(\.path) == chat.standing.map(\.path), "uncopied: after a new start it is the same")
        await chat.undo.undo(two, edits: [])
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        check(bench.read("a.txt") == "1\n" && bench.read(".env") == "KEY=another\n" && it.names == [".env", "film.bin", "grows.csv", "old.pem"], "uncopied: an undo puts back the rest, and these stay in the lists: \(it.names)")
        check(it.card(two).undo == .partly && it.card(two).rows.map(\.path) == [".env", "film.bin", "grows.csv", "old.pem"], "uncopied: as the turn's card says: \(it.card(two).rows)")
    }

    /// What a turn left at work may change files once it is over. Those are in no turn: they are named apart, for they may be the
    /// person's as well, and an undo leaves them.
    @MainActor private static func undoReviewAfter(_ root: URL) async throws {
        let it = try ReviewBench(root, "review after"), bench = it.bench, chat = it.chat
        for name in ["a.txt", "b.txt", "mine.txt"] { try bench.write(name, "1\n") }
        await it.keeper.store(bench.project).warm()
        let runs = Mutex<[String]>([])
        chat.undo.leaves = { _ in runs.withLock { $0 } }
        chat.undo.patrol = { _ in .milliseconds(10) }
        func maybe(_ chat: ChatSessionController) -> [String] { chat.allChanges.maybe.map { ChatRevert.relative($0.path, folder: chat.folder) } }

        // Nothing was left: what changes then is the person's.
        try await it.turn { try bench.write("a.txt", "2\n") }
        try bench.write("mine.txt", "2\n")
        try await it.turn { try bench.write("b.txt", "2\n") }
        check(it.names == ["a.txt", "b.txt"] && maybe(chat).isEmpty && chat.undo.writing == nil, "after: what the person changes between two turns is on no list")

        // A program runs on, writes, and ends.
        runs.withLock { $0 = ["python3 build.py"] }
        let left = try await it.turn { try bench.write("a.txt", "3\n") }
        guard await it.comes({ chat.undo.writing != nil }) else { return check(false, "after: what a turn left at work is followed") }
        check(chat.undo.writing?.names == ["python3 build.py"] && maybe(chat).isEmpty, "after: what the turn left at work is known by its name")
        try bench.write("out/late.txt", "x\ny\n")
        try fm.removeItem(atPath: bench.path("mine.txt"))
        runs.withLock { $0 = [] }
        guard await it.comes({ chat.undo.writing == nil && !maybe(chat).isEmpty }) else { return check(false, "after: when it has ended, the folder is looked at once more") }
        check(maybe(chat) == ["mine.txt", "out/late.txt"] && it.names == ["a.txt", "b.txt"] && it.sum() == (2, 3, 3), "after: what changed until it ended is named apart, and doesn't count: \(maybe(chat)), \(it.names) \(it.sum())")
        let late = chat.allChanges.maybe.last
        check(late?.created == true && late?.added == 2 && late?.words == DiffModel.after && late?.stays == DiffModel.after && chat.allChanges.maybe.first?.deleted == true, "after: with what it was, and why it isn't sure")
        let again = try await it.again()
        check(maybe(again) == maybe(chat) && again.standing.map(\.path) == chat.standing.map(\.path), "after: and is there after a new start: \(maybe(again))")
        await chat.undo.undo(left, edits: [])
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        check(bench.read("a.txt") == "2\n" && bench.there("out/late.txt") && !bench.there("mine.txt"), "after: an undo of the turn leaves it")

        // A turn that changes nothing itself and only leaves something at work: there is a line for that alone, and then for its file.
        let only = try ReviewBench(root, "review after only")
        try only.bench.write("a.txt", "1\n")
        await only.keeper.store(only.bench.project).warm()
        let one = Mutex<[String]>(["watch.py"])
        only.chat.undo.leaves = { _ in one.withLock { $0 } }
        only.chat.undo.patrol = { _ in .milliseconds(10) }
        try await only.turn()
        guard await only.comes({ only.chat.undo.writing != nil }) else { return check(false, "after: what a turn left at work is followed, also when it changed nothing") }
        check(only.strip.isEmpty && ChatChangesStrip.word(of: only.chat) == "watch.py is still running", "after: with no file yet the line has its name: \(ChatChangesStrip.word(of: only.chat) ?? "nothing")")
        try only.bench.write("late.txt", "x\n")
        one.withLock { $0 = [] }
        let listed = await only.comes { maybe(only.chat).count == 1 }
        check(listed && only.strip.isEmpty && ChatChangesStrip.word(of: only.chat) == "1 file may have been changed by this chat" && only.chat.places.map(\.kind) == [.maybe], "after: and then that a file may be the chat's, which Review shows: \(ChatChangesStrip.word(of: only.chat) ?? "nothing")")

        // The next message comes while it runs: what it wrote before is none of the new turn's.
        runs.withLock { $0 = ["make"] }
        try await it.turn()
        try await it.until { chat.undo.writing != nil }
        try bench.write("between.txt", "x\n")
        let next = try await it.turn { runs.withLock { $0 = [] }; try bench.write("during.txt", "x\n") }
        try await it.until { maybe(chat).contains("between.txt") }
        check(it.names.contains("during.txt") && !it.names.contains("between.txt") && it.card(next).rows.map(\.path) == ["during.txt"], "after: what it wrote before the next message isn't the next turn's: \(it.card(next).rows.map(\.path))")

        // Files are put back while something runs: that is no change of anybody's.
        runs.withLock { $0 = ["make"] }
        let put = try await it.turn { try bench.write("b.txt", "9\n") }
        try await it.until { chat.undo.writing != nil }
        let before = maybe(chat)
        await chat.undo.undo(put, edits: [])
        if chat.undo.asking != nil { await chat.undo.confirm(Set(chat.undo.asking!.plan.ticked)) }
        runs.withLock { $0 = [] }
        try? await Task.sleep(for: .milliseconds(200))
        check(bench.read("b.txt") == "2\n" && maybe(chat) == before && chat.undo.writing == nil, "after: nor is what an undo put back meanwhile: \(maybe(chat))")
    }

    /// A turn made in the terminal has no pictures, and the strip says so; one that changed nothing had them, and is known for it
    /// after a new start too, also where another turn began with the same words.
    @MainActor private static func undoReviewTerminal(_ root: URL) async throws {
        let it = try ReviewBench(root, "review terminal"), bench = it.bench
        try bench.write("a.txt", "1\n")
        await it.keeper.store(bench.project).warm()
        let began = Date()
        func turn(_ words: String, _ command: () throws -> Void = {}) async throws {
            let before = it.chat.turns.count
            try await it.chat.send(words)
            try await it.until { it.chat.turns.count > before && it.chat.busy }
            await it.engine.say(.toolStarted(id: "go-\(before)", name: "Bash", kind: .execute, title: "make"), .toolFinished(id: "go-\(before)", output: "", failed: false))
            try command()
            await it.engine.say(.turnEnded(.endTurn, usage: nil))
            try await it.until { !it.chat.busy }
            _ = await it.chat.undo.result(of: it.chat.turns.last?.id ?? "")
        }
        try await turn("Go on") { try bench.write("a.txt", "2\n") }
        try await turn("Go on")
        check(it.chat.undo.turns.count == 1 && it.chat.undo.unmoved.count == 1 && it.chat.blind == nil, "terminal: one turn changed a file, and one nothing")
        // As the records have them, with their times and under other ids, and one more from the terminal.
        func history(_ terminal: Bool, at time: Date = Date()) -> ChatHistory {
            var turns = it.chat.turns.enumerated().map { index, turn in
                ChatTurn(id: "kept-\(index)", items: turn.items, stop: turn.stop, began: began, ended: Date())
            }
            if terminal {
                let call = ChatToolCall(name: "Bash", kind: .execute, title: "make", inputState: .whole, status: .done)
                turns.append(ChatTurn(id: "terminal", items: [ChatItem(id: "t-1", content: .user(ChatUserMessage(text: "In the terminal"))), ChatItem(id: "t-2", content: .tool(call))],
                                      stop: .endTurn, began: time, ended: time))
            }
            return ChatHistory(turns: turns)
        }
        func again(_ history: ChatHistory) async throws -> ChatSessionController {
            let chat = ChatSessionController(harness: "claude", folder: bench.project, model: "m", session: it.chat.session, copies: UndoKeeper(it.keeper.base, limits: it.keeper.limits, tools: bench.tools)) { _ in FakeChatEngine() }
            chat.load(history)
            try await it.until { chat.undo.known }
            return chat
        }
        let same = try await again(history(false))
        check(same.undo.turns["kept-0"]?.count == 1 && same.undo.turns["kept-1"] == nil && same.undo.unchanged("kept-1"), "terminal: after a new start each has what is its own, though both began with the same words: \(same.undo.turns.keys.sorted())")
        check(same.blind == nil, "terminal: and nothing is said of a turn that changed nothing")
        let terminal = try await again(history(true))
        check(terminal.blind == .unseen && ChatChangesStrip.blind(.unseen) == "What some commands changed isn’t counted: no copies are made while a chat runs in its terminal.",
              "terminal: of one that ran in the terminal the strip says that only edits count: \(String(describing: terminal.blind))")
        check(terminal.standing.map { ChatRevert.relative($0.path, folder: bench.project) } == ["a.txt"], "terminal: and the list is what it was")
        // A store from before such turns were written down says nothing of the time before.
        let paper = it.keeper.store(bench.project).place.appendingPathComponent("turns.json")
        var book = try JSONSerialization.jsonObject(with: Data(contentsOf: paper)) as? [String: Any] ?? [:]
        check(book["since"] != nil && (book["still"] as? [Any])?.count == 1, "terminal: both are in the book")
        (book["since"], book["still"]) = (nil, nil)
        try JSONSerialization.data(withJSONObject: book).write(to: paper)
        let old = try await again(history(true, at: began))
        check(old.blind == nil && old.undo.turns.count == 1, "terminal: of the time before that nothing is claimed: \(String(describing: old.blind))")
    }
}
