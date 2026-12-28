import AppKit
import Foundation
import SwiftUI

/// Undo a Turn as one chat has it: which turn a picture belongs to, when it asks, what its card and its sheet say, and
/// what the harness is told. Part of SHELLSTAR_TEST_ONLY=undo (TurnUndoTests.swift).
extension Tests {
    static func undoChat(_ root: URL) async throws {
        undoWords()
        undoCards()
        undoPlaces()
        try await undoInAChat(root)
        try await undoWired(root)
    }

    /// One box for the whole list, as it is after a kill: nothing is ticked, and there are hundreds.
    static func undoBox(_ root: URL) async throws {
        _ = NSApplication.shared
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func sheet(_ count: Int, _ asked: @escaping (Set<UndoPath>) -> Void) -> NSWindow {
            var turn = undoTurn((1 ... count).map { undoFile("many/\($0).txt", 1, 0, .new, .unsaid) } + [undoFile("mine.txt", 1, 0, .changed, .since)])
            turn.cut = true
            let ask = ChatUndoAsk(id: "t", said: [], plan: UndoPlan(turn: turn, files: turn.files))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 620), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ChatUndoSheet(ask: ask, project: "shop", harness: "Claude Code", undo: asked, close: {}))
            window.contentView?.layoutSubtreeIfNeeded()
            return window
        }
        func all(_ window: NSWindow) -> Element? { elements(window).first { $0.role == "AXCheckBox" && $0.text.hasPrefix("All ") } }
        func until(_ window: NSWindow, _ values: String...) async -> Bool {
            let end = ContinuousClock.now + .seconds(20)
            while !values.contains(all(window)?.value ?? "") {
                if ContinuousClock.now >= end { return false }
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }
        var asked: Set<UndoPath> = []
        let long = sheet(302) { asked = $0 }
        try await settle(long)
        check(elements(long).contains { $0.role == "AXButton" && $0.text == "Undo" }, "The sheet is there as VoiceOver sees it")
        check(await until(long, "0") && all(long)?.text == "All 302 files", "Over a long list stands one box for all of it, which is not ticked after a kill: \(all(long)?.text ?? "none")")
        check(all(long)?.press() == true, "It can be pressed")
        check(await until(long, "1"), "And is ticked then")
        check(elements(long).first { $0.role == "AXButton" && $0.text == "Undo" }?.press() == true && asked == Set((1 ... 302).map { UndoPath("many/\($0).txt") }),
              "All of them are ticked, also the ones that are not drawn, and not what stays: \(asked.count)")
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: long.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        check(long.performKeyEquivalent(with: key), "Command-A is the box's")
        let none = await until(long, "0")
        check(none && elements(long).first { $0.role == "AXButton" && $0.text == "Undo" }?.enabled == false, "And takes all the ticks away again")
        long.close()

        let some = sheet(12) { asked = $0 }
        _ = await until(some, "0")
        check(elements(some).first { $0.role == "AXCheckBox" && $0.text.hasPrefix("many/3.txt") }?.press() == true, "One file is ticked by itself")
        // macOS 27 says 2 of a box in between, and macOS 26 -1.
        check(await until(some, "2", "-1"), "Then the box is neither on nor off: \(all(some)?.value ?? "none")")
        _ = all(some)?.press()
        check(await until(some, "1"), "And ticks the rest")
        some.close()
        let few = sheet(3) { _ in }
        try await settle(few)
        check(all(few) == nil, "A few files need no such box")
        few.close()
    }

    // MARK: What the harness is told

    static func undoWords() {
        let three = ChatUndo.told("Try it without.", undone: ["src/a.ts", "b.ts", "c.ts"])
        check(three == "Try it without.\n\n(I undid your changes to src/a.ts, b.ts and c.ts. They are as they were before that message.)", "The next message tells the harness which files were undone")
        check(ChatUndo.told("", undone: ["a"]) == "(I undid your changes to a. It is as it was before that message.)" && ChatUndo.told("Hi", undone: []) == "Hi", "One file, no words of the person's, and nothing to tell")
        check(ChatUndo.parted(three, harness: "Claude Code") == .init(text: "Try it without.", notes: ["Claude Code was told that 3 files were undone"]), "The bubble shows it apart, with how many")
        check(ChatUndo.parted(ChatUndo.told("", undone: ["a"]), harness: "Codex") == .init(text: "", notes: ["Codex was told that 1 file was undone"]), "One file")
        let many = (1 ... 12).map { "f\($0)" }, told = ChatUndo.told("x", undone: many)
        check(told.hasSuffix("f9, f10 and 2 more. They are as they were before that message.)") && ChatUndo.parted(told, harness: "It").notes == ["It was told that 12 files were undone"], "Ten names at the most, and then how many more")
        let odd = ["a, b and c", "x\ny", "`q`", "z) (I undid your changes to "], line = ChatUndo.told("x", undone: odd)
        check(line.split(separator: "\n").count == 2 && ChatUndo.parted(line, harness: "It") == .init(text: "x", notes: ["It was told that 4 files were undone"]), "A name can't be taken for several, nor for words of the person's: \(line)")
        let both = ChatUndo.told(ChatRevert.told("Go on.", files: ["r.ts"]), undone: ["a"], redone: ["b", "c"])
        check(ChatUndo.parted(both, harness: "It") == .init(text: "Go on.", notes: ["Reverted r.ts in the Review sheet", "It was told that 1 file was undone", "It was told that 2 files were redone"]), "Beside what the Review sheet took back, and what was redone")
        let words = "(I undid your changes to nothing"
        check(ChatUndo.parted(words).text == words && ChatUndo.parted("a\n\nb").notes.isEmpty, "Words that only look like it stay the person's")
    }

    // MARK: The card and the sheet

    static func undoTurn(_ files: [UndoFile], aside: [UndoAside] = [], others: [String] = [], began: Date = Date(), prompt: String? = "p") -> UndoTurn {
        var turn = UndoTurn(harness: "h", session: "s", turn: "t", prompt: prompt, began: began, ended: began)
        turn.files = files
        turn.count = files.count
        turn.aside = aside
        turn.others = others
        return turn
    }
    static func undoFile(_ path: String, _ added: Int? = 1, _ removed: Int? = 0, _ kind: UndoFile.Kind = .changed, _ group: UndoFile.Group = .said) -> UndoFile {
        UndoFile(path: UndoPath(path), shown: path, kind: kind, added: added, removed: removed, group: group)
    }

    static func undoCards() {
        let folder = "/p", edited = ["src/a.ts", "src/b.ts"].map { DiffModel.writing("one\ntwo\n", path: "/p/" + $0) }
        let plain = ChatTurnChanges(edited, nil, folder: folder)
        check(plain.undo == .none && plain.heading == "2 files changed" && plain.added == 4 && plain.foot == nil, "A turn without pictures has the card it had, and no Undo")
        let turn = undoTurn([undoFile("src/a.ts"), undoFile("src/b.ts"), undoFile("package-lock.json", 18, 4)])
        let mixed = ChatTurnChanges(edited, turn, folder: folder)
        check(mixed.undo == .can && mixed.count == 3 && mixed.rows.map(\.path) == ["src/a.ts", "src/b.ts", "package-lock.json"] && mixed.added == 20 && mixed.removed == 4 && mixed.foot == nil,
              "What commands changed counts with what the harness said it edited, in the numbers that Undo has")
        let commands = ChatTurnChanges([], undoTurn([undoFile("package-lock.json", 18, 4)], aside: [.init(shown: ".env", why: .secret)]), folder: folder)
        check(commands.undo == .can && commands.heading == "2 files changed" && commands.rows.map(\.path) == ["package-lock.json", ".env"] && commands.foot == "By a command it ran, or by you meanwhile. Never copied, so not undone: .env.", "A turn whose commands alone changed files has a card, which names what is never copied")
        let only = ChatTurnChanges([], undoTurn([], aside: [.init(shown: "vendor/lib", why: .repository)]), folder: folder)
        check(only.undo == .none && only.rows.map(\.path) == ["vendor/lib"] && only.foot == "By a command it ran, or by you meanwhile. Changes in vendor/lib, a repository of its own, are not undone.", "One that changed only such things has no Undo, and says why")
        check(ChatTurnChanges.aside([.init(shown: "a", why: .secret), .init(shown: "b", why: .large), .init(shown: "c", why: .closed), .init(shown: "d", why: .ignored), .init(shown: "v", why: .repository), .init(shown: "w", why: .repository)])
              == "Never copied, so not undone: a, b, c and 1 more. Changes in v and w, repositories of their own, are not undone.", "More of them")
        check(ChatTurnChanges(edited, turn, folder: folder, busy: true).blocked == "Wait for the turn to end" && ChatTurnChanges(edited, turn, folder: folder, busy: true, working: true, slow: true) .slow,
              "While a turn is at work it waits, and says so")
        var switched = turn
        switched.headBefore = UndoHead(branch: "refs/heads/main", commit: "1")
        switched.headAfter = UndoHead(branch: "refs/heads/other", commit: "2")
        check(ChatTurnChanges(edited, switched, folder: folder).blocked == "This turn switched to another branch, so its files can’t be put back here.", "A turn that switched branches says why it can't be undone")

        // One that can't be undone says so, whatever is known of it.
        var missing = undoTurn([undoFile("many/f1.txt"), undoFile("many/f2.txt")])
        (missing.missing, missing.count, missing.added, missing.removed) = (.late, 2_001, 2_001, 3)
        let cant = ChatTurnChanges([], missing, folder: folder)
        check(cant.undo == .none && cant.heading == "2,001 files changed" && cant.added == 2_001 && cant.removed == 3
              && cant.foot == "Can’t be undone: its files changed before they could be copied. By a command it ran, or by you meanwhile.", "A turn without Undo says why on its card: \(cant.foot ?? "nothing")")
        (missing.files, missing.count, missing.added, missing.removed) = ([], 0, nil, nil)
        let unknown = ChatTurnChanges([], missing, folder: folder), said = ChatTurnChanges(edited, missing, folder: folder)
        check(unknown.heading == "Files may have changed" && unknown.rows.isEmpty && unknown.foot == "Can’t be undone: its files changed before they could be copied.", "Also when nobody knows what a command changed")
        check(said.undo == .none && said.count == 2 && said.foot == unknown.foot, "And under the files the harness said it edited")
        check(ChatTurnChanges(edited, nil, folder: folder, off: .files(50_000)).foot == "Can’t be undone: the project has more than 50,000 files that git does not ignore." && ChatTurnChanges(edited, nil, folder: folder, preparing: true).undo == .preparing,
              "In a folder without Undo the card says it too, and one whose picture is still being taken says that")
        var many = undoTurn((0 ..< 200).map { undoFile("f\($0)") })
        (many.count, many.added, many.removed) = (400, 400, 0)
        check(ChatTurnChanges([], many, folder: folder).added == 400 && ChatTurnChanges([], many, folder: folder).more == 380, "The lines of all files are counted, not only of the ones with a name")
        many.undone = Undone(picture: "", files: (0 ..< 400).map { UndoPath("f\($0)") }, stayed: (1 ..< 400).map { UndoPath("f\($0)") }, mark: "", finished: true, at: Date())
        let half = ChatTurnChanges([], many, folder: folder)
        check(half.heading == "Undone, except 399 files" && half.rows.count == 20 && half.rows[0].path == "f1" && half.more == 379 && many.undoneFiles == ["f0"], "An undo that was cut short names what stayed")

        var undone = turn
        undone.undone = Undone(picture: "", files: turn.files.map(\.path), stayed: [], mark: "", finished: true, at: Date())
        let all = ChatTurnChanges(edited, undone, folder: folder)
        check(all.undo == .undone && all.heading == "3 files changed · Undone" && all.rows.count == 3, "Undone")
        check(ChatTurnChanges(edited, undone, folder: folder, busy: true).blocked == ChatTurnChanges.wait, "Redo waits for a turn at work too")
        undone.undone = Undone(picture: "", files: [UndoPath("src/a.ts")], stayed: [UndoPath("package-lock.json"), UndoPath("src/b.ts")], mark: "", finished: true, at: Date())
        // One that stayed among very many: the turn keeps the names of the first few hundred alone.
        many.undone = Undone(picture: "", files: (0 ..< 399).map { UndoPath("f\($0)") }, stayed: [UndoPath("many/late.txt"), UndoPath("many/early.txt")], mark: "", finished: true, at: Date())
        let named = ChatTurnChanges([], many, folder: folder)
        check(named.rows.map(\.path) == ["many/early.txt", "many/late.txt"] && named.rows.allSatisfy { $0.badge == "Stayed" && $0.kept != nil } && named.more == 0 && named.heading == "Undone, except 2 files",
              "The files that stayed are named, however many the turn changed: \(named.rows.map(\.path)), and \(named.more) more")
        let partly = ChatTurnChanges(edited, undone, folder: folder)
        check(partly.undo == .partly && partly.heading == "Undone, except 2 files" && partly.rows.map(\.badge) == ["Stayed", "Stayed"] && partly.rows.map(\.path) == ["package-lock.json", "src/b.ts"], "Undone in part, with what stayed, by name")
        let outside = DiffModel.writing("x\n", path: "/elsewhere/x.ts")
        undone.undone = Undone(picture: "", files: turn.files.map(\.path), stayed: [], mark: "", finished: true, at: Date())
        let beyond = ChatTurnChanges(edited + [outside], undone, folder: folder)
        check(beyond.undo == .partly && beyond.heading == "Undone, except 1 file" && beyond.rows.map(\.badge) == [ChatFileBadge.outsideWords], "A file outside the project was not undone, and the card does not say that it was")
        let lots = ChatTurnChanges([], { var turn = undoTurn((0 ..< 200).map { undoFile("f\($0)") }); turn.count = 3_000; return turn }(), folder: folder)
        check(lots.rows.count == 20 && lots.more == 2_980 && lots.count == 3_000 && lots.added == 200, "A command that changed thousands of files does not fill the chat")

        let now = Date(timeIntervalSince1970: 1_780_000_000), time = ChatTimes.short(now, now: now)
        var ask = ChatUndoAsk(id: "t", said: [], plan: UndoPlan(turn: undoTurn([], began: now), files: turn.files))
        check(ask.intro(5, harness: "Claude Code", now: now) == "Puts 5 files back as they were before your message at \(time). The conversation stays, and Claude Code is told with your next message.", "What the sheet says first")
        check(ask.intro(1, harness: "It", now: now).hasPrefix("Puts 1 file back as it was before your message at ") && ask.intro(0, harness: "It", now: now).hasPrefix("Puts the files you choose back"), "One file, and none chosen")
        var back = ask
        back.plan.turn.returned = true
        let failure = ChatTurn(id: "f", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: CheckMessage.text(CheckRun(ProjectCheck(command: "x"), state: .failed(1)))!)))])
        check(back.intro(1, harness: "It", now: now).contains("before the failure went back at \(time)") && ChatUndo.returned(failure) && !ChatUndo.returned(ChatTurn(id: "p", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Fix it")))])),
              "A turn that the app's message began was not begun by the person's")
        check(ask.company == "By a command it ran, or by you meanwhile." && ask.stays == "What commands did elsewhere, such as in a database or with git push, is not undone." && ask.trouble == nil, "What it can't know, and what it leaves")
        ask.plan.turn.others = ["Fix the header"]
        ask.plan.turn.headBefore = UndoHead(branch: "b", commit: "1")
        ask.plan.turn.headAfter = UndoHead(branch: "b", commit: "2")
        ask.plan.aside = [.init(shown: "vendor/lib", why: .repository)]
        check(ask.company == "Fix the header worked here at the same time.", "Another chat that worked there")
        check(ask.stays == "The commit it made stays. Changes in vendor/lib, a repository of its own, are not undone. What commands did elsewhere, such as in a database or with git push, is not undone.", "The commit, and a repository inside")
        ask.failed = [.init(shown: "package-lock.json", reason: "the disk is full")]
        ask.done = 4
        check(ask.trouble == "package-lock.json could not be put back: the disk is full. The others were.", "A file that could not be put back")
        ask.done = 0
        check(ask.trouble == "package-lock.json could not be put back: the disk is full.", "And nothing about others when there were none")
        check(UndoCopiesLine.detail("Keeps them.", 412_000_000) == "Keeps them. 412 MB now." && UndoCopiesLine.detail("Keeps them.", nil) == "Keeps them.", "Settings says how much there is, once it is known")
    }

    // MARK: Which turn is which

    static func undoSaid(_ id: String, _ text: String, stop: ChatTurn.Stop? = .endTurn) -> ChatTurn {
        ChatTurn(id: id, items: [ChatItem(id: id + "-u", content: .user(ChatUserMessage(text: text)))], stop: stop)
    }
    static func undoPlaces() {
        func kept(_ id: String, _ text: String?) -> UndoTurn { undoTurn([undoFile(id)], prompt: text.flatMap { ChatUndo.prompt(undoSaid(id, $0)) }).with(id) }
        let one = kept("1", "Add codes"), two = kept("2", "yes"), three = kept("3", "yes"), alone = kept("4", nil)
        let live = [undoSaid("1", "Add codes"), undoSaid("2", "yes"), undoSaid("3", "yes"), ChatTurn(id: "4")]
        check(ChatUndo.places([one, two, three, alone], among: live).mapValues(\.turn) == ["1": "1", "2": "2", "3": "3", "4": "4"], "The turns of the chat by their ids")
        let read = [undoSaid("a", "Add codes"), undoSaid("b", "yes"), undoSaid("c", "no"), undoSaid("d", "yes\n\n(I undid your changes to x. It is as it was before that message.)")]
        check(ChatUndo.places([one, two, three, alone], among: read).mapValues(\.turn) == ["a": "1", "b": "2", "d": "3"], "Read from the records under other ids, by the message that began them, in their order")
        check(ChatUndo.places([one, three], among: [undoSaid("a", "yes"), undoSaid("b", "Add codes")]).mapValues(\.turn) == ["a": "3"], "Never out of their order")
        check(ChatUndo.places([two], among: [undoSaid("2", "something else")]).isEmpty, "An id alone, with another message, is another turn")
    }

    // MARK: One chat, from a message to Redo

    static func undoInAChat(_ root: URL) async throws {
        let base = root.appendingPathComponent("chat"), project = base.appendingPathComponent("project").path
        try fm.createDirectory(atPath: project, withIntermediateDirectories: true)
        var limits = UndoLimits()
        limits.message = .seconds(120); limits.later = .seconds(120)
        let keeper = UndoKeeper(base.appendingPathComponent("Undo"), limits: limits, tools: UndoFuzz.tools(base))
        func write(_ name: String, _ text: String) throws { try text.write(toFile: project + "/" + name, atomically: false, encoding: .utf8) }
        func read(_ name: String) -> String? { try? String(contentsOfFile: project + "/" + name, encoding: .utf8) }
        /// What the harness says of an edit of a file.
        func edit(_ name: String, _ old: String, _ new: String) -> [DiffModel] { [.writing(new, path: project + "/" + name, previous: old)] }
        try write("a.txt", "1\n")
        let chat = ChatUndo(harness: "h", folder: project, keeper: keeper), other = ChatUndo(harness: "h", folder: project, keeper: keeper)
        chat.name = { "Add codes" }
        other.name = { "Fix the header" }
        chat.open([])
        check(chat.off == nil && chat.kept.isEmpty, "A chat begins")

        func turn(_ id: String, _ text: String, _ body: () throws -> Void) async throws -> ChatTurn {
            let ticket = chat.before()
            await chat.wait(ticket)
            try body()
            let turn = undoSaid(id, text)
            chat.ended(turn)
            return turn
        }
        var turns = [try await turn("1", "Add codes") { try write("a.txt", "2\n") }]
        let first = try await chat.result(of: "1").get()
        check(first?.files.map(\.shown) == ["a.txt"] && first?.session == nil && chat.turns["1"] != nil, "What a turn changed is there once its picture is taken, for who waits for it")
        chat.session = "s"
        check(chat.kept.map(\.session) == ["s"], "The turn is the conversation's once that has its id")
        turns.append(try await turn("2", "yes") {})
        check(try await chat.result(of: "2").get() == nil && chat.turns["2"] == nil, "A turn that changed nothing")
        check(await chat.result(of: "never") == .failure(.gone), "One that nobody knows")

        await chat.undo("1", edits: edit("a.txt", "1\n", "2\n"))
        check(read("a.txt") == "1\n" && chat.asking == nil && chat.card("1", files: [], busy: false).undo == .undone && chat.working == nil, "When all of it is what the harness said, it is undone at once")
        let told = chat.untold
        check(told.undone == ["a.txt"] && told.redone.isEmpty && told.ids.count == 1, "The next message has something to tell")
        chat.told(told.ids)
        check(chat.untold.ids.isEmpty, "Once")
        await chat.redo("1")
        check(read("a.txt") == "2\n" && chat.untold.redone == ["a.txt"] && chat.untold.undone.isEmpty, "Redone, and the harness that was told of the undo is told of that too")
        chat.told(chat.untold.ids)
        await chat.undo("1", edits: edit("a.txt", "1\n", "2\n"))
        await chat.redo("1")
        check(chat.untold.ids.isEmpty, "Undone and redone between two messages, there is nothing to tell")

        // The person changed the file that the harness edited, during the turn: it asks, and names the file as one that
        // changed without the harness's saying so.
        try write("both.txt", "one\ntwo\nthree\n")
        turns.append(try await turn("b", "edit both") { try write("both.txt", "one\n2\nthree, and mine\n") })
        _ = await chat.result(of: "b")
        let half = edit("both.txt", "one\ntwo\nthree\n", "one\n2\nthree\n")
        await chat.undo("b", edits: half)
        check(chat.asking?.id == "b" && chat.asking?.plan.files(.said).isEmpty == true && chat.asking?.plan.files(.unsaid).map(\.shown) == ["both.txt"] && chat.asking?.plan.ticked == [UndoPath("both.txt")]
              && read("both.txt") == "one\n2\nthree, and mine\n", "A file the harness edited and somebody else too is not taken back without a question")
        chat.asking = nil
        await chat.undo("b", edits: half + edit("both.txt", "one\n2\nthree\n", "one\n2\nthree, and mine\n"))
        check(chat.asking == nil && read("both.txt") == "one\ntwo\nthree\n", "When the harness said that edit as well, it goes back at once")
        chat.told(chat.untold.ids)
        // So too when a command made the file a program, whose words are the harness's.
        turns.append(try await turn("p", "edit both again") {
            try write("both.txt", "one\n2\nthree\n")
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: project + "/both.txt")
        })
        _ = await chat.result(of: "p")
        await chat.undo("p", edits: half)
        check(chat.asking?.plan.files(.unsaid).map(\.shown) == ["both.txt"], "One whose permissions somebody changed is asked about")
        chat.asking = nil
        try fm.removeItem(atPath: project + "/both.txt")

        // A command changed something too: it asks.
        turns.append(try await turn("3", "yes") { try write("a.txt", "3\n"); try write("lock.json", "x\n") })
        _ = await chat.result(of: "3")
        await chat.undo("3", edits: edit("a.txt", "2\n", "3\n"))
        check(chat.asking?.id == "3" && read("a.txt") == "3\n" && chat.asking?.plan.files(.unsaid).map(\.shown) == ["lock.json"], "It asks when a command changed files too, and touches nothing before")
        await chat.confirm([UndoPath("a.txt")])
        check(chat.asking == nil && read("a.txt") == "2\n" && read("lock.json") == "x\n" && chat.card("3", files: [], busy: false).heading == "Undone, except 1 file", "And puts back what was ticked")
        await chat.redo("3")
        try write("a.txt", "mine\n")
        try write("lock.json", "mine\n")
        await chat.undo("3", edits: edit("a.txt", "2\n", "3\n"))
        check(chat.asking?.plan.ticked.isEmpty == true && read("a.txt") == "mine\n", "It asks too when all of it has changed since")
        chat.asking = nil
        try fm.removeItem(atPath: project + "/lock.json")
        try write("a.txt", "2\n")
        await chat.undo("3", edits: [])
        check(chat.asking == nil && chat.refused["3"] == ChatUndo.nothing, "Files that are as they were already are said to be")

        // While a turn is at work, nothing moves.
        let ticket = chat.before()
        check(ticket != nil && chat.before() == nil, "A message into a turn at work has no picture of its own")
        await chat.wait(ticket)
        await chat.undo("1", edits: [])
        check(read("a.txt") == "2\n" && chat.working == nil, "Nor can anything be undone meanwhile")
        // Another chat's undo and turn count as company.
        let theirs = other.before()
        await other.wait(theirs)
        try write("a.txt", "4\n")
        chat.ended(undoSaid("4", "go"))
        check(try await chat.result(of: "4").get()?.others == ["Fix the header"], "Another chat at work in the folder is named")
        other.drop(theirs)
        let more = try await chat.extend("4").get()
        check(other.turns.isEmpty && more?.count == 1, "A message that did not go leaves nothing, and a turn may be asked for once more")
        check(try await chat.compare(["a.txt"]).get() == ["a.txt": .same], "Whether a file is as the last turn left it")
        let difference = await chat.difference(UndoPath("a.txt"), in: "4")
        check(difference?.added == 1 && difference?.removed == 1 && difference?.path == "a.txt", "What a turn changed in a file")

        // A message that no turn came of, the harness having answered it by itself, holds nothing up.
        func quick() -> ChatUndo { ChatUndo(harness: "h", folder: project, keeper: keeper, patience: 0) }
        let command = quick(), asked = command.before()
        check(asked != nil && command.before() == nil, "A message on its way is one")
        // The next message, sent while the picture for the first is taken, does not overtake it.
        let order = UndoOrder()
        let second = Task { @MainActor in await command.wait(nil); order.went.append("second") }
        await command.wait(asked)
        for _ in 0 ..< 20 { await Task.yield() }
        order.went.append("first")
        command.sent(asked)
        await second.value
        check(order.went == ["first", "second"], "A message waits for the one before it to go: \(order.went)")
        let next = command.before()
        check(next != nil && next !== asked, "One that has gone and began no turn is over, and the next has a picture of its own")
        command.sent(next)
        command.began()
        check(command.before() == nil, "One that began a turn is not over before the turn is")
        await command.wait(next)
        try write("c.txt", "1\n")
        command.over([undoSaid("c", "build")])
        check(try await command.result(of: "c").get()?.files.map(\.shown) == ["c.txt"], "The program went in the middle of the turn, and what the turn changed until then is known")
        let last = command.before()
        command.over([undoSaid("c", "build")])
        check(last != nil && command.before() != nil && command.kept.count == 1, "Did it go before the message began a turn, the turn before is none of it")
        command.cleared("new")
        check(command.kept.isEmpty && command.turns.isEmpty && command.session == "new", "A new conversation begins without the turns of the old one")
        let dropped = command.before()
        await command.wait(dropped)
        command.cleared(nil)
        check(dropped != nil, "And takes pictures as the old one did")
        // One that began by itself.
        command.began()
        check(command.before() == nil, "A message into that one has no picture of its own either")
        try write("c.txt", "2\n")
        command.ended(ChatTurn(id: "alone", stop: .endTurn))
        check(try await command.result(of: "alone").get()?.prompt == nil && command.turns["alone"]?.files.map(\.shown) == ["c.txt"], "A turn that no message began can be undone too")
        try fm.removeItem(atPath: project + "/c.txt")

        // The chat goes back to before a message, and its turn is not in it any more.
        let back = quick()
        back.session = "back"
        for name in ["one", "two"] {
            let ticket = back.before()
            await back.wait(ticket)
            try write("back.txt", name + "\n")
            back.ended(undoSaid(name, "yes"))
            _ = await back.result(of: name)
        }
        back.forget(but: [undoSaid("one", "yes")])
        check(back.turns.keys.sorted() == ["one"] && back.kept.count == 1, "The turns after the message are forgotten")
        let later = await keeper.store(project).turns(harness: "h", session: "back")
        check(later.map(\.turn) == ["one"], "At the next start too, where the one before could be taken for it")
        try fm.removeItem(atPath: project + "/back.txt")

        // The next start: the same conversation, its turns under other ids.
        let again = ChatUndo(harness: "h", folder: project, keeper: UndoKeeper(keeper.base, limits: limits, tools: keeper.tools))
        again.session = "s"
        again.open([undoSaid("x", "Add codes"), undoSaid("y", "yes"), undoSaid("z", "yes"), undoSaid("w", "go")])
        // The kept turns come from the disk, on a queue of their own.
        while again.kept.isEmpty { await Task.yield() }
        check(again.turns.mapValues(\.turn) == ["x": "1", "z": "3", "w": "4"], "At the next start each turn has its Undo again: \(again.turns.mapValues(\.turn))")
        await again.undo("w", edits: edit("a.txt", "2\n", "4\n"))
        check(read("a.txt") == "2\n" || again.asking != nil, "And can be undone")

        // Switched off in Settings.
        keeper.keeps = false
        check(chat.before() == nil, "With Keep Copies for Undo off no picture is taken")
        await keeper.deleteAll()
        keeper.keeps = true
        await chat.undo("4", edits: [])
        check(chat.refused["4"] == UndoReason.gone.words, "After Delete Copies an older turn can't be undone, and says so")
    }
}
private extension UndoTurn {
    func with(_ turn: String) -> UndoTurn { var copy = self; copy.turn = turn; return copy }
}

/// What went, in its order.
@MainActor private final class UndoOrder { var went: [String] = [] }
