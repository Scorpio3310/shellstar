import Foundation

/// Undo a Turn when there was no time: a message that went before its picture was there, a turn's end that ran into the next
/// message, an app that was gone before the turn's end, and many files at once. Part of SHELLSTAR_TEST_ONLY=undo.
/// SHELLSTAR_UNDO_ROUNDS=20 plays the many files that often, to see how long they take on a busy Mac.
extension Tests {
    private static func undoRecord(_ session: String? = "s") -> UndoTurn { UndoTurn(harness: "h", session: session, turn: "1", began: Date(), ended: Date()) }

    /// A git that waits at a gate, and a store that goes through it.
    private static func undoGate(_ bench: UndoBench) throws -> (store: TurnUndo, shut: () -> Void, open: () -> Void) {
        let gate = bench.base.appendingPathComponent("go").path, fake = bench.base.appendingPathComponent("git").path
        try "#!/bin/sh\nwhile [ ! -e '\(gate)' ]; do /bin/sleep 0.02; done\nexec '\(Git.tool()!)' \"$@\"\n".write(toFile: fake, atomically: false, encoding: .utf8)
        chmod(fake, 0o755)
        var tools = bench.tools, limits = UndoLimits()
        tools.git = { fake }
        limits.message = .milliseconds(300)
        fm.createFile(atPath: gate, contents: nil)
        return (TurnUndo(folder: bench.store.folder, place: bench.place, limits: limits, tools: tools), { unlink(gate) }, { fm.createFile(atPath: gate, contents: nil) })
    }

    static func undoLate(_ root: URL) async throws {
        let bench = try UndoBench(root, "late")
        try bench.repository()
        for name in ["a.txt", "b.txt", "deep/er/only.txt", "moved/x.txt", "moved/y.txt"] { try bench.write(name, "1\n") }
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "First"])
        let (store, shut, open) = try undoGate(bench)
        check(await store.warm() == nil, "The first picture is there")
        /// A turn whose message went while git still stood at the gate. `early` is what the harness does before the picture is
        /// through, `then` what it does after.
        func turn(ran: Bool = true, _ early: () throws -> Void, _ then: () throws -> Void) async throws -> Result<UndoTurn?, UndoReason> {
            try await Task.sleep(for: .milliseconds(200))
            shut()
            let ticket = store.ask("chat", undoRecord())
            guard await !store.wait(for: ticket) else { throw UndoFault("the message waited") }
            try early()
            open()
            // Asked for after the picture: once this is answered, the picture is through.
            _ = await store.count
            try then()
            return await store.end(ticket, undoRecord(), chat: "chat", hurries: store.hurries, ran: ran)
        }

        let calm = try await turn({}, { try bench.write("a.txt", "2\n"); try bench.write("new.txt", "new\n") }).get()
        check(calm?.missing == nil && calm?.files.map(\.shown) == ["a.txt", "new.txt"], "A message that went first has its Undo, when nothing was touched until its picture was through")
        check(try await store.undo(calm!.id).get().done == ["a.txt", "new.txt"] && bench.read("a.txt") == "1\n" && !bench.there("new.txt"), "And it is the right one")
        await store.warm()

        let ways: [(String, () throws -> Void, [String])] = [
            ("changed", { try bench.write("a.txt", "early\n") }, ["a.txt"]),
            ("made", { try bench.write("deep/new.txt", "early\n") }, ["deep/new.txt"]),
            ("taken away", { try fm.removeItem(atPath: bench.path("b.txt")) }, ["b.txt"]),
            ("taken away with its folders", { try fm.removeItem(atPath: bench.path("deep")) }, ["deep/er/only.txt", "deep/new.txt"]),
            ("moved with its folder", { try fm.moveItem(atPath: bench.path("moved"), toPath: bench.path("there")) }, ["moved/x.txt", "moved/y.txt", "there/x.txt", "there/y.txt"]),
            ("given other permissions", { chmod(bench.path("a.txt"), 0o755) }, ["a.txt"]),
        ]
        for (way, touch, files) in ways {
            let late = try await turn(touch, {}).get()
            check(late?.missing == .late && late?.files.map(\.shown).sorted() == files, "One where a file was \(way) before the picture was through can't be undone, and says so: \(late?.files.map(\.shown) ?? [])")
            check(await store.undo(late!.id) == .failure(.late), "Nor does anything undo it")
        }
        let committed = try await turn({ try bench.git(["commit", "-qam", "Early"]) }, { try bench.write("a.txt", "3\n") }).get()
        check(committed?.missing == .late, "Nor one that committed before that")
        check(try await turn(ran: false, { try bench.write("a.txt", "mine\n") }, {}) == .failure(.late), "What the person writes while the harness only reads is nothing that a turn has to tell")

        // In a repository inside, which has pictures of its own.
        for name in ["a.txt", "mine.txt"] { try bench.write("lib/" + name, "1\n") }
        try bench.git(["init", "-q", "lib"])
        await store.warm()
        try bench.write("lib/mine.txt", "the person's\n")
        let inside = try await turn({ try bench.write("lib/a.txt", "early\n") }, { try bench.write("lib/b.txt", "then\n") }).get()
        check(inside?.missing == .late && inside?.inner?.flatMap(\.files).map(\.shown) == ["lib/a.txt", "lib/b.txt"], "Nor one that wrote in a repository inside before that, which has its files all the same, without the person's: \(inside?.inner?.flatMap(\.files).map(\.shown) ?? []) \(String(describing: inside?.missing))")
        await store.warm()
        let quiet = try await turn({}, { try bench.write("lib/a.txt", "then\n") }).get()
        check(quiet?.missing == nil && quiet?.inner?.flatMap(\.files).map(\.shown) == ["lib/a.txt"], "And one that didn't has its Undo")

        // What the person did between two turns, when the next message goes before its picture: only the older one is there.
        await store.warm()
        for name in ["between.txt", "theirs/x.txt"] { try bench.write(name, "1\n") }
        await store.warm()
        try bench.write("between.txt", "the person's\n")
        try bench.write("theirs/new.txt", "the person's\n")
        try fm.removeItem(atPath: bench.path("theirs/x.txt"))
        let mixed = try await turn({ try bench.write("a.txt", "the turn's\n") }, { try bench.write("made/new.txt", "the turn's\n") }).get()
        check(mixed?.missing == .late && mixed?.files.map(\.shown) == ["a.txt", "made/new.txt"] && mixed?.count == 2, "What the person had changed before a message that went first is none of its turn's: \(mixed?.files.map(\.shown) ?? [])")
        let named = try await store.files(of: mixed!.id).get().map(\.shown), read = try await store.lines(of: mixed!.id).get().keys.map(\.text).sorted()
        check(named == ["a.txt", "made/new.txt"] && read == named, "Nor when its files are asked for again, or their lines: \(named) \(read)")

        let again = TurnUndo(folder: bench.store.folder, place: bench.place, tools: bench.tools)
        let kept = await again.turns(harness: "h", session: "s")
        check(kept.filter { $0.missing == .late }.count == ways.count + 3, "The next start says it too")
        check(await again.changedSince("a.txt") == .success(["a.txt": .changed]), "And what is asked of the last turn is asked of one with pictures")

        // The next message goes while the picture after the turn before is still being taken.
        for touched in [false, true] {
            let one = store.ask("one", undoRecord())
            guard await store.wait(for: one) || true else { return }
            _ = await store.count
            try bench.write("a.txt", "one \(touched)\n")
            shut()
            let count = store.hurries
            let end = Task { await store.end(one, undoRecord(), chat: "one", hurries: count, ran: true) }
            // It is at the gate before the next message asks.
            try await Task.sleep(for: .milliseconds(200))
            let two = store.ask("two", undoRecord())
            check(await !store.wait(for: two) && store.hurries == count + 1, "The next message goes")
            if touched { try bench.write("b.txt", "two\n") }
            open()
            let turn = try await end.value.get()
            check(turn?.missing == (touched ? .late : nil) && (touched || turn?.files.map(\.shown) == ["a.txt"]),
                  touched ? "A picture that the next turn wrote into is not used" : "The picture after a turn is good though the next message went meanwhile, when nothing was touched since")
            _ = await store.end(two, undoRecord(), chat: "two", hurries: store.hurries)
        }
    }

    /// The app went before the turn's end: by force, or by a quit that could not wait.
    static func undoGone(_ root: URL) async throws {
        let bench = try UndoBench(root, "gone")
        try bench.write("a.txt", "1\n")
        let notes = bench.place.appendingPathComponent("running.json")
        /// Turns this program into another one that has gone.
        func die() throws {
            let text = try String(contentsOf: notes, encoding: .utf8)
            try text.replacingOccurrences(of: "\"pid\":\(getpid())", with: "\"pid\":1").write(to: notes, atomically: false, encoding: .utf8)
        }
        func start() -> TurnUndo { TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: bench.tools) }

        let turn = undoRecord(nil), ticket = bench.store.ask("chat", turn, name: "Fix the header")
        guard await bench.store.wait(for: ticket) else { throw UndoFault("no picture") }
        await bench.store.named([turn.id], session: "s")
        try bench.write("a.txt", "2\n")
        try bench.write("new.txt", "new\n")
        check(await start().turns(harness: "h", session: "s").isEmpty, "A turn under way in another copy of the app is that one's")
        try die()
        let next = start(), found = await next.turns(harness: "h", session: "s")
        check(found.map(\.id) == [turn.id] && found[0].cut == true && found[0].files.map(\.shown) == ["a.txt", "new.txt"], "The next start has the turn that the app was gone from, with what it had changed")
        let once = await start().turns(harness: "h", session: "s").count
        check(!fm.fileExists(atPath: notes.path) && once == 1, "Once")
        let plan = try await next.plan(turn.id, said: [bench.path("a.txt")]).get()
        check(plan.asks && plan.ticked == [UndoPath("a.txt")], "Undo asks, and what the harness did not say is not ticked: it may be the person's")
        check(ChatUndoAsk(id: "1", said: [], plan: plan).company == "Shellstar was closed while this turn ran: what you changed until it opened again is here too.", "And says why")
        check(try await next.undo(turn.id, only: Set(plan.files.map(\.path))).get().done == ["a.txt", "new.txt"] && bench.read("a.txt") == "1\n" && !bench.there("new.txt"), "All of it can be undone")

        // Its folder is away as the app starts again.
        let second = undoRecord(), then = start(), later = then.ask("chat", second)
        guard await then.wait(for: later) else { throw UndoFault("no picture") }
        _ = await then.count
        try bench.write("a.txt", "3\n")
        try die()
        let project = URL(fileURLWithPath: bench.project), aside = URL(fileURLWithPath: bench.project + "-moved")
        try fm.moveItem(at: project, to: aside)
        let without = start()
        let waits = await (without.turns(harness: "h", session: "s").count, without.owes)
        check(waits.0 == 1 && waits.1, "With its folder away the turn waits")
        try fm.moveItem(at: aside, to: project)
        let back = await (without.turns(harness: "h", session: "s").last?.id, without.owes)
        check(back.0 == second.id && !back.1, "And is there once the folder is back")

        // Nobody opens the chat: the look at the app's start is soon enough for it.
        let keeper = UndoKeeper(root.appendingPathComponent("gone copies"), tools: bench.tools), third = undoRecord()
        let store = keeper.store(bench.project), last = store.ask("chat", third)
        while case .waiting = last.state { try await Task.sleep(for: .milliseconds(5)) }
        _ = await store.count
        try bench.write("a.txt", "4\n")
        let theirs = store.place.appendingPathComponent("running.json"), text = try String(contentsOf: theirs, encoding: .utf8)
        try text.replacingOccurrences(of: "\"pid\":\(getpid())", with: "\"pid\":1").write(to: theirs, atomically: false, encoding: .utf8)
        let fresh = UndoKeeper(keeper.base, tools: bench.tools)
        await fresh.resume()
        try bench.write("a.txt", "mine\n")
        let seen = await fresh.store(bench.project).turns(harness: "h", session: "s")
        check(seen.map(\.id) == [third.id], "The app's start looks at it, whether its chat is opened or not")
        check(try await fresh.store(bench.project).plan(third.id, said: [bench.path("a.txt")]).get().files.map(\.group) == [.since], "What the person wrote after that has changed since, and stays")
    }

    /// Two copies of the app in one folder: what one took a picture of is no news to git, and has to be to the other.
    static func undoTwice(_ root: URL) async throws {
        let bench = try UndoBench(root, "twice"), other = TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: bench.tools)
        try bench.write("a.txt", "1\n")
        await bench.store.warm()
        await other.warm()
        try bench.write("a.txt", "mine\n")
        await other.warm()
        let turn = try await bench.turn { try bench.write("a.txt", "theirs\n") }
        check(try await bench.undo(turn!).done == ["a.txt"] && bench.read("a.txt") == "mine\n", "What was written before the turn is there after an undo, though another copy of the app saw it first: \(bench.read("a.txt") ?? "nothing")")
        let late = try await bench.turn { try bench.write("b.txt", "b\n") }
        check(await other.turns(harness: "h", session: "s").map(\.id) == [turn!.id, late!.id], "And each copy has the turns of both")
    }

    /// Many files at once, with the times the app has.
    static func undoMany(_ root: URL) async throws {
        let rounds = ProcessInfo.processInfo.environment["SHELLSTAR_UNDO_ROUNDS"].flatMap(Int.init) ?? 1
        var tools = UndoFuzz.tools(root.appendingPathComponent("many"))
        tools.free = { _ in .max }
        for count in [400, 2_001] {
            var waits: [Double] = [], ends: [Double] = [], late = 0, missed = 0
            for round in 0 ..< rounds {
                let base = root.appendingPathComponent("many/\(count)-\(round)"), project = base.appendingPathComponent("project")
                try fm.createDirectory(at: project.appendingPathComponent("many"), withIntermediateDirectories: true)
                for number in 0 ..< 300 { try "base\n".write(to: project.appendingPathComponent("base\(number).txt"), atomically: false, encoding: .utf8) }
                let store = TurnUndo(folder: TurnUndo.real(project.path), place: base.appendingPathComponent("copies/one"), tools: tools)
                await store.warm()
                func all(_ text: String) throws { for number in 0 ..< count { try text.write(to: project.appendingPathComponent("many/f\(number).txt"), atomically: false, encoding: .utf8) } }
                try all("one\n")
                let clock = ContinuousClock()
                func seconds(_ time: Duration) -> Double { Double(time.components.seconds) + Double(time.components.attoseconds) / 1e18 }
                var began = clock.now
                let ticket = store.ask("chat", undoRecord())
                if await !store.wait(for: ticket) { late += 1 }
                waits.append(seconds(clock.now - began))
                // The model reads and thinks before it runs anything.
                try await Task.sleep(for: .seconds(2))
                try all("one\ntwo\n")
                began = clock.now
                let turn = try await store.end(ticket, undoRecord(), chat: "chat", hurries: store.hurries, ran: true).get()
                ends.append(seconds(clock.now - began))
                if turn?.missing != nil { missed += 1 }
                if round == 0 {
                    check(turn?.missing == nil && turn?.count == count && turn?.added == count && turn?.removed == 0, "\(count) files that a command changed have an Undo, with all their lines counted: \(turn?.missing.map(\.because) ?? "\(turn?.added ?? -1)")")
                    let done = try await store.undo(turn!.id).get()
                    let last = try String(contentsOf: project.appendingPathComponent("many/f\(count - 1).txt"), encoding: .utf8)
                    check(done.done.count == count && done.failed.isEmpty && last == "one\n", "And are undone")
                }
                try? fm.removeItem(at: base)
            }
            if rounds > 1 {
                var load = [0.0, 0.0, 0.0]
                getloadavg(&load, 3)
                func say(_ times: [Double]) -> String { let all = times.sorted(); return String(format: "%.2f in the middle, %.2f at most", all[all.count / 2], all.last!) }
                print("MEASURED \(count) files, \(rounds) turns at a load of \(Int(load[0])): without Undo \(missed), message went first \(late); the message waited \(say(waits)) s, the end took \(say(ends)) s")
            }
        }
    }
}
extension TurnUndo {
    /// What `compare` says of one file, for the checks.
    func changedSince(_ path: String) -> Result<[String: UndoStill], UndoReason> { compare([path], harness: "h", session: "s") }
}
