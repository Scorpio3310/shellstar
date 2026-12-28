import SwiftUI
import AppKit

/// A note on a line in Review (ChatLineNote.swift, ChatLineNoteViews.swift): its words for the model and back, where its lines are now, every
/// way it goes, what is kept of it, and Review with it.
extension Tests {
    /// SHELLSTAR_TEST_ONLY=notes. SHELLSTAR_NOTES_WITHOUT=<rule>, a rule's name in `ChatLineNote.lacks`, takes one away: its checks fall then.
    @MainActor static func chatNotes(_ root: URL) async throws {
        chatNoteWords()
        chatNoteReadBack()
        chatNotePlaces()
        try await chatNoteFiles(root)
        try await chatNoteWays(root)
        try await chatNoteAnswers(root)
        try await chatNoteBack(root)
        try chatNoteKept(root)
        try await chatNoteRooms()
        try await chatNoteReview(root)
        try await chatNoteFast(root)
        try await chatNoteChips(root)
    }

    nonisolated static let noteFolder = "/Users/person/shop"
    /// Lines of a part, each behind "+", "-" or a blank.
    nonisolated static func part(_ text: String, old: Int, new: Int) -> DiffModel.Hunk {
        DiffModel.Hunk(oldStart: old, newStart: new, lines: text.components(separatedBy: "\n").map { line in
            DiffModel.Line(kind: line.hasPrefix("+") ? .added : line.hasPrefix("-") ? .removed : .context, text: String(line.dropFirst()))
        })
    }
    nonisolated static let cart = part("""
     
     // The sum of a cart, in cents.
     export function orderTotal(items: Item[]): number {
    -  let total = 0;
    -  for (const item of items) {
    -    total += item.price * item.count;
    -  }
    -  if (total < 0) return 0;
    -  return total;
    +  const total = items.reduce((sum, i) => sum + i.price * i.count, 0);
    +  return round(total);
     }
     
     export function lineTotal(item: Item): number {
    """, old: 36, new: 36)
    nonisolated private static func note(_ rows: ClosedRange<Int>, _ words: String = "Why?", _ place: ChatLineNote.Place? = nil, of hunk: DiffModel.Hunk = cart, path: String = noteFolder + "/src/cart.ts") -> ChatLineNote {
        var note = ChatLineNote(rows, of: hunk, path: path, numbered: true) ?? ChatLineNote(path: path, lines: [])
        note.words = ChatLineNote.tidy(words)
        if let place { note.place = place }
        return note
    }

    // MARK: Its words

    static func chatNoteWords() {
        func says(_ note: ChatLineNote, _ head: String, _ what: String) { check(note.told(noteFolder).components(separatedBy: "\n")[0] == head, "\(what): \(note.told(noteFolder))") }
        let told = ChatLineNote.told([note(9 ... 9, "Why not reuse lineTotal here?", .lines(39, 39)), note(7 ... 7, "This guarded against refunds. Put it back.", .removed(after: 38))], "The rest is fine.", folder: noteFolder)
        check(told == """
        [My note on src/cart.ts, line 39]
            `const total = items.reduce((sum, i) => sum + i.price * i.count, 0);`
          Why not reuse lineTotal here?

        [My note on a line removed from src/cart.ts, after line 38]
            `if (total < 0) return 0;`
          This guarded against refunds. Put it back.

        The rest is fine.
        """, "What the model gets of two notes and a message: \(told)")
        says(note(9 ... 11, "", .lines(39, 41)), "[My note on src/cart.ts, lines 39 to 41]", "Several lines")
        says(note(3 ... 5, "", .removed(after: 38)), "[My note on 3 lines removed from src/cart.ts, after line 38]", "Several that were removed")
        says(note(3 ... 3, "", .removed(after: 0)), "[My note on a line removed from src/cart.ts, at its start]", "One removed from the file's start")
        says(note(3 ... 3, "", .removed(after: nil)), "[My note on a line removed from src/cart.ts]", "One removed from who knows where")
        says(note(3 ... 3, "", .deleted, path: noteFolder + "/src/old.ts"), "[My note on a line of the deleted file src/old.ts]", "One of a file that was deleted")
        says(note(9 ... 9, "", .gone), "[My note on a line no longer in src/cart.ts]", "One that isn't there any more")
        says(note(9 ... 10, "", .gone), "[My note on 2 lines no longer in src/cart.ts]", "Two that aren't")
        says(note(11 ... 11, "", .unsure), "[My note on a line in src/cart.ts]", "One that is there more than once")
        says(note(9 ... 9, "", .lines(39, 39), path: "/Users/person/other/a.ts"), "[My note on /Users/person/other/a.ts, line 39]", "A file outside the folder goes whole")
        says(note(9 ... 9, "", .lines(39, 39), path: noteFolder + "/shop-web/index.html"), "[My note on shop-web/index.html, line 39]", "One in a repository inside goes from the chat's folder")
        for (path, said) in [("notes, line 3.ts", "`notes, line 3.ts`"), ("a line in it.ts", "`a line in it.ts`"), ("@app/x.ts", "`@app/x.ts`"), ("my file.ts", "my file.ts"), ("a`b.ts", "`a'b.ts`")] {
            says(note(9 ... 9, "", .lines(39, 39), path: noteFolder + "/" + path), "[My note on \(said), line 39]", "The path \(path)")
        }

        // The file's lines.
        func quoted(_ text: String...) -> [String] { ChatLineNote(path: "a", lines: text.map { .init(text: $0) }).quoted(noteFolder) }
        check(quoted("    if a {", "", "\t  b()", "    }") == ["`    if a {`", "(an empty line)", "`\t  b()`", "`    }`"] && quoted("    if a {", "      b()", "    }") == ["`if a {`", "`  b()`", "`}`"], "What all lines are moved in by is left out, and nothing else: \(quoted("    if a {", "      b()", "    }"))")
        check(note(8 ... 10, "", .lines(39, 40)).quoted(noteFolder) == ["(removed) `return total;`", "`const total = items.reduce((sum, i) => sum + i.price * i.count, 0);`", "`return round(total);`"], "Removed lines among others say so: \(note(8 ... 10).quoted(noteFolder))")
        check(quoted(String(repeating: "x", count: 10_000)) == ["`" + String(repeating: "x", count: 200) + "…`"] && quoted(String(repeating: "x", count: 200)).first?.contains("…") == false, "A line of 10,000 characters is cut at 200")
        let many = ChatLineNote(path: "a", lines: (1 ... 24).map { .init(text: "line \($0)") }).quoted(noteFolder)
        check(many.count == 11 && many[9] == "`line 10`" && many[10] == "and 14 more lines", "Of 24 lines ten go, and how many more there are: \(many.suffix(2))")
        // Nothing in a line ends its own quotation.
        check(quoted("say `ls` now") == ["``say `ls` now``"] && quoted("`x`") == ["`` `x` ``"] && quoted("`") == ["`` ` ``"] && quoted("a ``` b") == ["````a ``` b````"], "Backquotes in a line are within more of them: \(quoted("say `ls` now", "`x`", "`", "a ``` b"))")
        let hidden = quoted("a\u{202E}b\u{0}c\u{2028}d\re\u{1B}[0m\tf"), other = quoted("می\u{200C}خواهم 👩‍💻 Živjo 東京")
        check(hidden == ["`a b c d e [0m\tf`"] && other == ["`می\u{200C}خواهم 👩‍💻 Živjo 東京`"], "What doesn't show is a blank, and other alphabets stay: \(hidden) \(other)")
        check(quoted("read @/etc/hosts and me@home '@/lib/x' @a") == ["`read ＠/etc/hosts and me@home '@/lib/x' ＠a`"] && quoted("@app.route(\"/\")") == ["`@app.route(\"/\")`"], "An @ after a blank names no file any more: \(quoted("read @/etc/hosts and me@home '@/lib/x' @a"))")
        check(ChatLineNote.tidy(" \n  First\r\n   \n    code\n\n") == "First\n\n    code", "The person's words go without the space around them: \(ChatLineNote.tidy(" \n  First\r\n   \n    code\n\n").debugDescription)")
    }

    // MARK: Read back

    static func chatNoteReadBack() {
        /// What went, as it comes back.
        func same(_ note: ChatLineNote, _ back: ChatLineNote) -> Bool {
            back.path == ChatRevert.relative(note.path, folder: noteFolder) && back.words == note.words && back.count == note.count && back.place == note.place && back.quoted(noteFolder) == note.quoted(noteFolder) && back.title == note.title
        }
        func goes(_ notes: [ChatLineNote], _ rest: String, _ what: String) {
            let told = ChatLineNote.told(notes, rest, folder: noteFolder), back = ChatLineNote.parted(told)
            check(back.notes.count == notes.count && zip(notes, back.notes).allSatisfy(same) && back.text == rest && ChatLineNote.told(back.notes, back.text, folder: noteFolder) == told, "\(what) is read back as it went: \(back.notes.map(\.title)) \(back.text.debugDescription) of \(told)")
        }
        goes([note(9 ... 9, "Why?", .lines(39, 39))], "", "One note alone")
        goes([note(9 ... 11, "Why?", .lines(39, 41)), note(3 ... 7, "And these?", .removed(after: 38)), note(8 ... 9, "Both", .lines(39, 39))], "The rest is fine.\n\nThank you.", "Several, with the rest")
        goes([note(9 ... 9, "First\n\n    let code = 1\n\n\n[My note on x.ts, line 3]\n    `a`\n  b\nlast", .lines(39, 39)), note(0 ... 0, "Empty", .lines(36, 36))], "  no".trimmingCharacters(in: .whitespaces), "Empty lines, code and what looks like a note in the person's words")
        for place in [ChatLineNote.Place.removed(after: 0), .removed(after: nil), .gone, .unsure, .deleted, .lines(3, 9)] { goes([note(4 ... 5, "x", place)], "y", "A note at \(place)") }
        for path in ["notes, line 3.ts", "a line in it.ts", "3 lines of it.ts", "@app/x.ts", "a] b.ts", "src/my file.ts", "ž/東京.ts"] { goes([note(9 ... 9, "x", .lines(39, 39), path: path), note(4 ... 4, "x", .gone, path: path)], "", "The path \(path)") }
        let long = ChatLineNote(path: "a.ts", lines: (1 ... 24).map { .init(text: "  line \($0)") } , place: .lines(1, 24), words: "All"), cut = ChatLineNote(path: "a.ts", lines: [.init(text: String(repeating: "x", count: 900))], place: .lines(1, 1), words: "Long")
        goes([long, cut], "", "24 lines, and a line that was cut")
        for text in ["`", "``", " `a` ", "`a", "a`", "a ``` b ` c", "(an empty line)", "and 3 more lines", "(removed) `x`", "[My note on a.ts, line 1]", "\u{301}x", "", "  ", "#", "@a @b"] { goes([ChatLineNote(path: "a.ts", lines: [.init(text: text)], place: .lines(1, 1), words: "x")], "", "The line \(text.debugDescription)") }

        for text in ["[My note on a.ts, line 3]", "[My note on a.ts, line 3]\nWhy?", "[My note on a.ts, line 3]\n    `x`", "[My note on a.ts, line 3]\n    `x`\nWhy?", "[My note on a.ts, line 3]\n    x\n  Why?", "[My note on a.ts]\n    `x`\n  Why?", "[My note on, line 3]\n    `x`\n  Why?",
                     "[My note on a.ts, line 3]\n    `x``\n  Why?", " [My note on a.ts, line 3]\n    `x`\n  Why?", "Look: [My note on a.ts, line 3]\n    `x`\n  Why?", "[My note on b, and c.ts, line 3]\n    `x`\n  Why?"] {
            check(ChatLineNote.parted(text) == ([], text), "Words that only look like a note stay as they are: \(text.debugDescription)")
        }
        let counted = "[My note 1 of 2 on a.ts, line 3]\n    `x`\n  Why?\n\n[My note 2 of 2 on a.ts, line 4]\n    `y`\n  And?"
        check(ChatLineNote.parted(counted).notes.map(\.words) == ["Why?", "And?"], "Heads that say which of several it is are read too")

        // Anything at all, a thousand times.
        var seed: UInt64 = 6, wrong: [String] = []
        func random(_ count: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int(seed >> 33) % count }
        let pieces = ["`", "``", " ", "  ", "\t", "@", "a", "[My note on ", ", line 3]", "]", "(removed) ", "\u{202E}", "\u{301}", "…", "ž", "👩‍💻", "\\", "and 2 more lines", "x = 1", "\u{3000}", "\r"]
        func words(_ most: Int) -> String { (0 ..< random(most) + 1).map { _ in pieces[random(pieces.count)] }.joined() }
        for _ in 0 ..< 1_000 {
            let notes = (0 ..< random(4) + 1).map { _ in
                ChatLineNote(path: "src/" + ["a.ts", "b c.ts", "d, e.ts"][random(3)], lines: (0 ..< random(13) + 1).map { _ in .init(text: words(6), removed: false) }, place: .lines(3, 9), words: "w" + ChatLineNote.tidy((0 ..< random(5) + 1).map { _ in words(5) }.joined(separator: "\n")))
            }
            let rest = ChatLineNote.tidy("r" + words(4)), told = ChatLineNote.told(notes, rest, folder: noteFolder), back = ChatLineNote.parted(told)
            if back.notes.count != notes.count || back.text != rest { wrong.append(told) } else if let one = zip(notes, back.notes).first(where: { !same($0, $1) }) { wrong.append(one.0.told(noteFolder) + " >>> " + one.1.told(noteFolder)) }
        }
        check(wrong.isEmpty, "A thousand made-up messages come back as they went; \(wrong.count) don’t: \((wrong.first ?? "").debugDescription)")
    }

    // MARK: Where the lines are

    static func chatNotePlaces() {
        func file(_ text: String) -> ChatLineNote.File { ChatLineNote.File(Data(text.utf8)) }
        /// The file as the change left it: 35 lines of others, then the part's, then more.
        let above = (1 ... 35).map { "// line \($0)" }, own = cart.lines.filter { $0.kind != .removed }.map(\.text), below = ["  return round(item.price * item.count);", "}", ""]
        func whole(_ lines: [String]...) -> ChatLineNote.File { file(lines.flatMap { $0 }.joined(separator: "\n") + "\n") }
        let left = whole(above, own, below)
        func at(_ rows: ClosedRange<Int>, _ file: ChatLineNote.File, _ wanted: ChatLineNote.Place, _ what: String, of hunk: DiffModel.Hunk = cart) {
            let found = note(rows, of: hunk).placed(in: file)
            check(found == wanted, "\(what): \(found), not \(wanted)")
        }
        at(9 ... 9, left, .lines(39, 39), "A line that stands where it was has its number")
        at(9 ... 11, left, .lines(39, 41), "and so have several")
        at(8 ... 10, left, .lines(39, 40), "Of removed lines among others the others count")
        at(7 ... 7, left, .removed(after: 38), "A removed line goes by the line before it")
        at(3 ... 8, left, .removed(after: 38), "and so do several")
        let moved = whole(["import { round } from './round';", ""], above, own, below)
        at(9 ... 9, moved, .lines(41, 41), "Lines added above it move its number")
        at(7 ... 7, moved, .removed(after: 40), "and that of a removed one")
        at(11 ... 11, moved, .lines(43, 43), "A bracket is told from the others by its neighbours")
        at(11 ... 11, whole(above, ["a", "b", "c", "d", "x", "}", "y"], own, below), .lines(48, 48), "also where another stands at the old number")
        let indented = whole(above, own.map { $0.isEmpty ? "" : "    " + $0 + "  " }, below)
        at(9 ... 9, indented, .lines(39, 39), "A line that was moved in is the same one")
        at(9 ... 9, whole(above, own, below, own), .lines(39, 39), "Twice with all that is around it, it is the one at Review's number")
        at(9 ... 9, whole(["one more"], above, own, below, own), .unsure, "and with neither there nobody knows which")
        at(11 ... 11, whole(["a", "}", "b"], ["}", "c"]), .unsure, "A bracket whose neighbours have gone isn't guessed")
        at(11 ... 11, whole(["a", "}", "b"]), .unsure, "also where there is only one")
        at(10 ... 10, whole(["a", "  return round(total);", "b"]), .unsure, "A line that is there once, with nothing around it that stood there, is a guess for whoever has not seen it before")
        check(note(10 ... 10).looked(in: left).placed(in: whole(["a", "  return round(total);", "b"])) == .lines(2, 2), "and is found without them where there was no other")
        at(9 ... 9, whole(above, below), .gone, "A line that isn't there any more has none")
        at(9 ... 11, whole(above, own.filter { $0 != "}" }, below), .gone, "nor have several of which one has gone")
        at(9 ... 9, .missing, .deleted, "The file was deleted")
        at(7 ... 7, .missing, .deleted, "also for a removed line")
        at(9 ... 9, .unread, .unsure, "A file that can't be read says nothing")
        at(7 ... 7, .unread, .removed(after: nil), "and nothing of a removed line but that")
        at(9 ... 9, file("a\u{0}b"), .unsure, "What is no text isn't looked through")
        let old = cart.lines.filter { $0.kind != .added }.map(\.text)
        at(7 ... 7, whole(above, old, below), .lines(43, 43), "Put back, a removed line is one like any other")
        at(3 ... 8, whole(["one"], above, old, below), .lines(40, 45), "and so are several, wherever they are now")
        at(7 ... 7, whole(above, own, below, ["  if (total < 0) return 0;"]), .removed(after: 38), "The same words elsewhere are not it")
        // The line beside it was changed as well.
        let near = whole(["new"], above, own.map { $0 == "  return round(total);" ? "  return total;" : $0 }, below, ["  const total = items.reduce((sum, i) => sum + i.price * i.count, 0);"])
        at(9 ... 9, near, .lines(40, 40), "Three lines in a row on one side tell too")

        let start = part("-#!/bin/sh\n-# old\n set -e\n echo hi", old: 1, new: 1)
        at(0 ... 0, file("set -e\necho hi\n"), .removed(after: 0), "Removed from the file's start", of: start)
        at(0 ... 1, file("#!/bin/bash\nset -e\necho hi\n"), .removed(after: nil), "and not said once something else stands there", of: start)
        let emptied = part("-one\n-two", old: 1, new: 0)
        at(1 ... 1, file(""), .removed(after: 0), "All of a file was removed", of: emptied)
        let made = part("+one\n+two\n+two\n+three", old: 0, new: 1)
        at(1 ... 1, file("one\ntwo\ntwo\nthree\n"), .lines(2, 2), "In a new file two lines that follow each other are two", of: made)
        at(2 ... 2, file("one\ntwo\ntwo\nthree"), .lines(3, 3), "the second too", of: made)
        at(1 ... 1, file("\u{FEFF}zero\r\none\r\ntwo\r\ntwo\r\nthree\r\n"), .lines(3, 3), "Windows' line ends and a mark at the start change nothing", of: made)
        let blank = part(" a\n+\n b", old: 1, new: 1)
        at(1 ... 1, file("x\na\n\nb\n\n"), .lines(3, 3), "An empty line goes by its neighbours", of: blank)

        // The same words elsewhere in the file. Once the note's own line has gone, as by Revert, the other one stands there alone.
        let line = own[3], other = ["function other() {", line, "  log();", "}"], close = ["x();", own[2], line, own[4], "y();"]
        for (what, twin) in [("elsewhere", other), ("between the same lines", close)] {
            let seen = note(9 ... 9).looked(in: whole(above, own, below, twin)), gone = own.filter { $0 != line }
            check(seen.place == .lines(39, 39), "\(what): with another one there it has its own number: \(seen.place)")
            check(seen.placed(in: whole(above, gone, below, twin)) == .unsure, "\(what): with its own gone it doesn't get the other's: \(seen.placed(in: whole(above, gone, below, twin)))")
            let after = seen.looked(in: whole(above, gone, below, twin))
            check(after.placed(in: whole(["one"], above, own, below, twin)) == .lines(40, 40) && seen.placed(in: whole(twin, above, own, below)) == .lines(39 + twin.count, 39 + twin.count), "\(what): there again, or moved, it is found: \(after.placed(in: whole(["one"], above, own, below, twin)))")
            check(seen.placed(in: whole(above, own.map { $0 == own[4] ? "  return total;" : $0 }, below, twin)) == .lines(39, 39), "\(what): also with the line under it changed: \(seen.placed(in: whole(above, own.map { $0 == own[4] ? "  return total;" : $0 }, below, twin)))")
        }
        let copies = note(9 ... 9).looked(in: whole(above, own, below, own))
        check(copies.place == .lines(39, 39) && copies.placed(in: whole(above, below, own)) == .unsure, "Of two that nothing tells apart the one that is left may be either: \(copies.placed(in: whole(above, below, own)))")
        // A removed line: the one before it, and itself put back.
        let before = own[2], taken = note(7 ... 7).looked(in: whole(above, own, below, ["a", before, "b"], ["  return total;"]))
        check(taken.place == .removed(after: 38), "Of a removed line the one before it is told from another like it: \(taken.place)")
        check(taken.placed(in: whole(above, own.filter { $0 != before }, below, ["a", before, "b"])) == .removed(after: nil), "and with that gone the other's number isn't given: \(taken.placed(in: whole(above, own.filter { $0 != before }, below, ["a", before, "b"])))")
        let same = ["q();", old[6], old[7], old[8], "r();"], out = note(7 ... 7).looked(in: whole(above, own, below, same))
        check(out.place == .removed(after: 38) && out.placed(in: whole(above, old, below, same)) == .lines(43, 43), "The same line between the same two elsewhere isn't it put back, and once it is, it is: \(out.place), \(out.placed(in: whole(above, old, below, same)))")

        // A note from a message has nothing beside it.
        func back(_ rows: ClosedRange<Int>) -> ChatLineNote { ChatLineNote.parted(note(rows, "x", .lines(1, 1)).told(noteFolder)).notes.first ?? note(rows) }
        func went(_ first: Int) -> ChatLineNote { ChatLineNote.parted(note(9 ... 9, "x", .lines(first, first)).told(noteFolder)).notes[0] }
        check(went(41).placed(in: moved) == .lines(41, 41) && went(39).placed(in: moved) == .unsure && back(11 ... 11).placed(in: moved) == .unsure && back(9 ... 9).placed(in: whole(above)) == .gone,
              "One that is written again is looked up by its words and the number it went with: \(went(41).placed(in: moved)) \(went(39).placed(in: moved))")
        let long = String(repeating: "x", count: 400), cut = ChatLineNote.parted(ChatLineNote(path: "a", lines: [.init(text: long)], place: .lines(1, 1), words: "x").told(noteFolder)).notes[0]
        check(cut.placed(in: file(long)) == .unsure && ChatLineNote(path: "a", lines: [.init(text: long)]).placed(in: file("a\n" + long)) == .lines(2, 2) && ChatLineNote(path: "a", lines: [.init(text: long)]).placed(in: file("a\n" + long + "y")) == .gone, "A line that was cut is only sure while all of it is known")

        // In Review: under which line it stands. A turn that is over has its parts from the pictures, with other lines around them.
        let later = part("""
             // The sum of a cart, in cents.
             export function orderTotal(items: Item[]): number {
            -  let total = 0;
            +  const total = items.reduce((sum, i) => sum + i.price * i.count, 0);
            +  return round(total);
             }
            """, old: 37, new: 37)
        func under(_ notes: [ChatLineNote], _ hunks: [DiffModel.Hunk]) -> [String] {
            ChatLineNote.placed(notes, in: DiffModel(path: "src/cart.ts", hunks: hunks), folder: noteFolder).flatMap { part, notes in notes.map { "\(part): \($0.rows)" } }.sorted()
        }
        check(under([note(9 ... 9), note(3 ... 5)], [start, cart, later]) == ["1: 3...5", "1: 9...9"] && under([note(9 ... 9)], [start, later]) == ["1: 3...3"] && under([note(7 ... 7)], [start, later]).isEmpty && under([note(9 ... 9, path: noteFolder + "/src/b.ts")], [cart]).isEmpty,
              "A note stands in the part it was written on, or in the one that has its line now: \(under([note(9 ... 9), note(3 ... 5)], [start, cart, later])) \(under([note(9 ... 9)], [start, later]))")
        check(note(9 ... 11).rows(in: cart) == 9 ... 11 && note(7 ... 7).rows(in: cart) == 7 ... 7 && note(9 ... 9).rows(in: start) == nil, "Its rows in the part it is of")
        // Another part has the same line between others: the note doesn't move there.
        let foreign = part(" function other() {\n+  const total = items.reduce((sum, i) => sum + i.price * i.count, 0);\n+  log();\n }", old: 80, new: 82)
        check(under([note(9 ... 9)], [start, foreign]).isEmpty && under([note(9 ... 9).looked(in: left)], [start, foreign]) == ["1: 1...1"], "It isn't shown under another line of the same words, unless the file had only one: \(under([note(9 ... 9)], [start, foreign]))")
        check(note(1 ... 1, of: made).rows(in: made) == 1 ... 1 && note(2 ... 2, of: made).rows(in: made) == 2 ... 2 && back(9 ... 9).rows(in: cart) == 9 ... 9, "also where two are alike, and of one that is written again: \(String(describing: back(9 ... 9).rows(in: cart)))")
    }

    /// The files themselves: one that was moved, one that can't be read, a folder, a pipe, and a long one.
    static func chatNoteFiles(_ root: URL) async throws {
        let folder = root.appendingPathComponent("notes-files"), path = folder.path
        try fm.createDirectory(at: folder.appendingPathComponent("folder"), withIntermediateDirectories: true)
        func put(_ name: String, _ text: String) throws { try text.write(toFile: path + "/" + name, atomically: true, encoding: .utf8) }
        func one(_ name: String, _ line: String = "let b = 2") -> ChatLineNote { ChatLineNote(path: path + "/" + name, lines: [.init(text: line)], words: "x") }
        try put("a.ts", "let a = 1\nlet b = 2\n")
        try put("shut.ts", "let b = 2\n")
        // An @ that names a file which is there, wherever it stands but within a word; and code that has one.
        try put("read me.md", "")
        func quoted(_ text: String) -> String { ChatLineNote(path: "a", lines: [.init(text: text)]).quoted(path).first ?? "" }
        for (text, wanted) in [("@a.ts", "＠a.ts"), ("read('@a.ts')", "read('＠a.ts')"), ("x=@a.ts;", "x=＠a.ts;"), ("@\(path)/a.ts", "＠\(path)/a.ts"), ("@\"read me.md\"", "＠\"read me.md\""), ("(@folder/x)", "(@folder/x)"), ("(@folder)", "(＠folder)"), ("[a,@folder/]", "[a,＠folder/]"), ("read(@a.ts:3)", "read(＠a.ts:3)"), ("@folder.x(1)", "@folder.x(1)"), ("`@a.ts`", ""),
                               ("me@a.ts", "me@a.ts"), ("_@a.ts", "_@a.ts"), ("@State private var a.ts", "@State private var a.ts"), ("@app.route(\"/\")", "@app.route(\"/\")"), ("'@/lib/x'", "'@/lib/x'"), ("a @b", "a ＠b"), ("@", "@"), ("@@a.ts", "@＠a.ts")] {
            check(quoted(text) == (wanted.isEmpty ? "`` `＠a.ts` ``" : "`" + wanted + "`"), "\(text): \(quoted(text))")
        }
        chmod(path + "/shut.ts", 0)
        mkfifo(path + "/pipe", 0o600)
        let looked = await ChatLineNote.looked([one("a.ts"), one("a.ts", "let c"), one("gone.ts"), one("shut.ts"), one("pipe"), one("folder"), one("old.ts"), ChatLineNote(path: "a.ts", lines: [.init(text: "let a = 1")])], folder: path, moved: [path + "/old.ts": path + "/a.ts"])
        chmod(path + "/shut.ts", 0o600)
        check(looked.map(\.place) == [.lines(2, 2), .gone, .deleted, .unsure, .unsure, .unsure, .lines(2, 2), .lines(1, 1)] && looked[6].path == path + "/a.ts", "Each file is read as it is: \(looked.map(\.place))")
        // Many notes on a long file, which is read once.
        let lines = (0 ..< 60_000).map { "    return \($0 % 997) // of the \($0)th" }
        try put("long.ts", lines.joined(separator: "\n"))
        let began = ContinuousClock.now, many = await ChatLineNote.looked((0 ..< 50).map { one("long.ts", lines[$0 * 1_199]) }, folder: path), took = ContinuousClock.now - began
        check(many.map(\.place) == (0 ..< 50).map { .lines($0 * 1_199 + 1, $0 * 1_199 + 1) } && took < .seconds(30), "Fifty notes on a file of 60,000 lines: \(took)")
        print("notes: fifty looked up in 60,000 lines in \(took)")
        try? fm.removeItem(at: folder)
    }
}

// MARK: The ways it goes

extension Tests {
    /// A made-up project with the file as the change left it, and a chat in it.
    @MainActor final class NoteShop {
        let folder: String, file: String
        /// The file: other lines, what the change left, and more.
        static let left = (1 ... 35).map { "// line \($0)" } + cart.lines.filter { $0.kind != .removed }.map(\.text) + ["  return round(item.price * item.count);", "}"]

        init(_ root: URL, _ name: String) throws {
            folder = root.appendingPathComponent("notes-" + name).path
            file = folder + "/src/cart.ts"
            try fm.createDirectory(atPath: folder + "/src", withIntermediateDirectories: true)
            try lay()
        }
        /// The file with so many lines more at its start.
        func lay(_ over: Int = 0, _ lines: [String] = left) throws {
            try ((0 ..< over).map { "// new \($0)" } + lines).joined(separator: "\n").appending("\n").write(toFile: file, atomically: true, encoding: .utf8)
        }
        func note(_ rows: ClosedRange<Int>, _ words: String) -> ChatAttachment { ChatAttachment(Tests.note(rows, words, path: file)) }
        /// The change as a turn that is over, for Review.
        func turn() -> ChatTurn {
            var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: folder, model: "m", permission: .ask))
            chat.apply(.turnStarted(id: "turn"))
            chat.apply(.user(id: "asked", ChatUserMessage(text: "Tidy the cart")))
            chat.apply(.toolStarted(id: "edit", name: "Edit", kind: .edit, title: file))
            chat.apply(.toolUpdated(id: "edit", ChatToolUpdate(diffs: [DiffModel(path: file, hunks: [cart])])))
            chat.apply(.toolFinished(id: "edit", output: "", failed: false))
            chat.apply(.turnEnded(.endTurn, usage: nil))
            return chat.turns[0]
        }
        static func head(_ line: String) -> String { "[My note on src/cart.ts, \(line)]\n    `const total = items.reduce((sum, i) => sum + i.price * i.count, 0);`\n" }
    }

    /// Sent, added to the turn that runs, waiting for its end, instead of a step, and waiting for the engine: always as words, with the
    /// place of that moment.
    @MainActor static func chatNoteWays(_ root: URL) async throws {
        let was = ChatSessionController.graceful
        defer { ChatSessionController.graceful = was }
        ChatSessionController.graceful = .milliseconds(150)
        let shop = try NoteShop(root, "ways"), picture = shop.folder + "/a.png"
        fm.createFile(atPath: picture, contents: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        func chat(_ fake: FakeChatEngine, _ harness: String = "claude") -> ChatSessionController { ChatSessionController(harness: harness, folder: shop.folder, model: "m") { _ in fake } }
        func last(_ chat: ChatSessionController) -> ChatUserMessage? { chat.turns.flatMap(\.items).reversed().lazy.compactMap { if case .user(let message) = $0.content { message } else { nil } }.first }

        // At rest, with everything that can be with it.
        var fake = FakeChatEngine(), talk = chat(fake)
        talk.attachments = [shop.note(9 ... 9, "Why not reuse lineTotal here?"), ChatAttachment(path: picture, kind: .image), shop.note(7 ... 7, "Put it back."),
                            ChatAttachment(path: "", kind: .element, element: ChatElement(line: "[Browser: button \"Pay\" · localhost:5173/]", label: "button \"Pay\"", host: "localhost:5173"))]
        talk.draft = "The rest is fine."
        talk.untold = ["src/x.ts"]
        await talk.lookUpNotes()
        check(talk.notes.map(\.title) == ["cart.ts:39", "cart.ts, removed line"], "The chips say where the lines are: \(talk.notes.map(\.title))")
        // Somebody adds two lines over it, and Return comes right after.
        try shop.lay(2)
        try await talk.enter()
        _ = await commandSoon { talk.status == .working && talk.underway == nil }
        let whole = NoteShop.head("line 41") + "  Why not reuse lineTotal here?\n\n[My note on a line removed from src/cart.ts, after line 40]\n    `if (total < 0) return 0;`\n  Put it back.\n\nThe rest is fine.\n\n(I reverted your changes to src/x.ts in the Review sheet.)"
        var asked = await fake.asked
        check(asked.last == "send " + whole, "Notes go before the words and the app’s line after them, with the numbers of that moment: \(asked.last ?? "-")")
        check(last(talk)?.attachments.map(\.kind) == [.image, .element] && talk.attachments.isEmpty && talk.draft.isEmpty, "What else is with it goes as ever: \(last(talk)?.attachments.map(\.title) ?? [])")
        check(ChatLineNote.asked("The rest is fine.", [shop.note(9 ... 9, "Why?"), ChatAttachment(path: picture, kind: .image)]) == "Why?\n\nThe rest is fine.", "A chat is called by the person’s words alone")
        await talk.end()

        // Alone, and it is no command.
        fake = FakeChatEngine(); talk = chat(fake)
        talk.attachments = [shop.note(9 ... 9, "Why?")]
        check(talk.sending == .send, "A note alone can be sent")
        try await talk.enter()
        _ = await commandSoon { talk.status == .working }
        asked = await fake.asked
        check(asked.last == "send " + NoteShop.head("line 41") + "  Why?", "and is all that goes: \(asked.last ?? "-")")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { talk.status == .idle }
        (talk.draft, talk.attachments) = ("/compact", [shop.note(9 ... 9, "Why?")])
        try await talk.enter()
        _ = await commandSoon { talk.status == .working }
        asked = await fake.asked
        check(asked.last?.hasSuffix("  Why?\n\n/compact") == true, "A command beside a note is words")

        // For the turn's end: the file is another one by then.
        talk.attachments = [shop.note(9 ... 9, "And this?")]
        talk.queue()
        check(ChatComposerKeys.line(talk.queued[0]).hasPrefix("cart.ts"), "Its row says what waits by the chips’ names: \(ChatComposerKeys.line(talk.queued[0]))")
        var said = talk.queued[0]
        said.text = "And say\nwhy."
        let alone = ChatComposerKeys.line(said)
        said.attachments.append(shop.note(7 ... 7, "Put it back"))
        check(alone == "1 note · And say why." && ChatComposerKeys.line(said) == "2 notes · And say why.", "Beside words it says that notes go with them: \(alone)")
        try shop.lay(5)
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { await fake.asked.last?.contains("And this?") == true }
        asked = await fake.asked
        check(asked.last == "send " + NoteShop.head("line 44") + "  And this?", "A note that waited for the turn’s end has the number the line has then: \(asked.last ?? "-")")
        // Stopped before it was read: it is a chip again.
        talk.attachments = [shop.note(9 ... 9, "Later")]
        talk.queue()
        await talk.stop()
        _ = await commandSoon { talk.queued.isEmpty && !talk.attachments.isEmpty }
        check(talk.notes.map(\.words) == ["Later"] && talk.draft.isEmpty, "What a stop gives back is a chip again: \(talk.notes.map(\.words)) \(talk.draft)")
        await talk.end()

        // Into the turn, after its step.
        for takes in [ChatTakes.kept, .given] {
            try shop.lay()
            fake = FakeChatEngine(harness: "vibe", adding: takes, stopsStep: true); talk = chat(fake, "vibe")
            try await talk.send("Go")
            _ = await commandSoon { talk.status == .working }
            (talk.draft, talk.attachments) = ("Now", [shop.note(9 ... 9, "Why?")])
            try await talk.enter()
            if takes == .given { try shop.lay(3) }
            _ = await commandSoon { talk.queued.first?.given?.isEmpty == false }
            let told = await fake.toBeRead
            check(told == [ChatMidway.told(NoteShop.head(takes == .given ? "line 42" : "line 39") + "  Why?\n\nNow")], "\(takes): the model reads it after the step, as words, with the line for that at the end: \(told)")
            if takes == .kept {
                await talk.takeToField(talk.queued[0].id)
                check(talk.notes.map(\.words) == ["Why?"] && talk.draft == "Now", "Taken back it is chips and words again")
                // Two notes have no file, and are two.
                talk.queue()
                talk.attachments = [shop.note(9 ... 9, "Another")]
                talk.editQueued(talk.queued[0].id)
                check(talk.notes.map(\.words) == ["Why?", "Another"], "and none takes another’s place: \(talk.notes.map(\.words))")
                talk.queue()
                try await talk.stopStep(talk.queued[0].id)
                let stopped = await fake.asked
                check(stopped.last == "add! " + ChatMidway.told(NoteShop.head("line 39") + "  Why?\n\n" + NoteShop.head("line 39") + "  Another\n\nNow", stopping: true), "A step is stopped for notes as for words: \(stopped.last ?? "-")")
            }
            await fake.read()
            _ = await commandSoon { talk.queued.isEmpty }
            check(last(talk)?.attachments.isEmpty == true && ChatUndo.parted(last(talk)?.text ?? "").midway != nil && ChatUndo.parted(last(talk)?.text ?? "").onLines.first?.words == "Why?", "It is in the chat as notes and words, and has no files: so Hermes Agent gets it by /steer")
            await talk.end()
        }

        // While another chat has the engine.
        try shop.lay()
        fake = FakeChatEngine(); talk = chat(fake)
        let line = ChatTurns(), own = UUID(), other = UUID(), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) }), work = NoteLine()
        work.facts = [ChatTurns.Fact(id: own, name: "shop", folder: shop.folder, engine: engine), ChatTurns.Fact(id: other, name: "other", folder: "/p/other", engine: engine, state: .working)]
        line.facts = { work.facts }
        line.step = .seconds(3600)
        talk.line = ChatLinePlace(turns: line, chat: own)
        talk.attachments = [shop.note(9 ... 9, "Why?")]
        try await talk.enter()
        _ = await commandSoon { talk.held != nil }
        check(talk.held != nil && talk.queued.count == 1 && talk.queued[0].attachments.map(\.kind) == [.note], "It waits for the engine as a message with a note")
        try shop.lay(1)
        work.facts[1].state = .resting
        line.look()
        _ = await commandSoon { await fake.asked.last?.hasPrefix("send") == true }
        asked = await fake.asked
        check(asked.last == "send " + NoteShop.head("line 40") + "  Why?", "and goes with the number of the moment it goes: \(asked.last ?? "-")")
        await talk.end()
    }
    @MainActor private final class NoteLine { var facts: [ChatTurns.Fact] = [] }

    /// A card that waits is answered with notes as with any words.
    @MainActor static func chatNoteAnswers(_ root: URL) async throws {
        let shop = try NoteShop(root, "answers"), told = NoteShop.head("line 39") + "  Not like this"
        for harness in ["claude", "codex"] {
            let fake = FakeChatEngine(harness: harness), talk = ChatSessionController(harness: harness, folder: shop.folder, model: "m") { _ in fake }
            try await talk.send("Go")
            _ = await commandSoon { talk.status == .working }
            await fake.say(.approval(id: "a1", ChatApproval(tool: nil, kind: .execute, summary: "Run it", options: [.once, .deny])))
            _ = await commandSoon { talk.pendingApproval != nil }
            talk.attachments = [shop.note(9 ... 9, "Not like this")]
            check(talk.sending == .deny && talk.sending?.word == "Deny with This" && talk.note.hasPrefix("cart.ts"), "\(harness): a card that asks is denied with a note: \(talk.note)")
            try await talk.enter()
            _ = await commandSoon { talk.pendingApproval == nil }
            var asked = await fake.asked
            check(talk.feedback["a1"] == "cart.ts:39: Not like this", "\(harness): the card says it in one line: \(talk.feedback["a1"] ?? "-")")
            if harness == "claude" { check(asked.last == "respond a1 deny: " + told, "Claude Code hears it with the refusal: \(asked.last ?? "-")") } else {
                check(asked.last == "respond a1 deny" && talk.queued.map { $0.attachments.map(\.kind) } == [[.note]] && talk.queued[0].text.isEmpty, "Codex hears it as the next message, a note until then: \(asked.last ?? "-")")
                try shop.lay(1)
                await fake.say(.turnEnded(.endTurn, usage: nil))
                _ = await commandSoon { await fake.asked.last?.hasPrefix("send") == true }
                asked = await fake.asked
                check(asked.last == "send " + NoteShop.head("line 40") + "  Not like this", "with the number of then: \(asked.last ?? "-")")
                try shop.lay()
            }
            await talk.end()
        }
        for takes in [true, false] {
            let fake = FakeChatEngine(takesWords: takes), talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in fake }
            try await talk.send("Go")
            _ = await commandSoon { talk.status == .working }
            await fake.say(.question(id: "q", ChatQuestion(parts: [.init(header: "Way", text: "Which way?", choices: [.init(label: "A"), .init(label: "B")])])))
            _ = await commandSoon { talk.pendingQuestion != nil }
            (talk.draft, talk.attachments) = ("Neither.", [shop.note(9 ... 9, "Not like this")])
            check(talk.sending == .answer, "A question is answered with it")
            try await talk.enter()
            _ = await commandSoon { let last = await fake.asked.last ?? ""; return last.hasPrefix(takes ? "say q" : "send [My") }
            let asked = await fake.asked
            check(asked.last == (takes ? "say q [] " : "send ") + told + "\n\nNeither.", "\(takes ? "as its answer" : "or by the next message, where the harness takes no words"): \(asked.last ?? "-")")
            await talk.end()
        }
    }

    // MARK: Again

    /// Edit, ↑ and Try Again have chips and words apart; find, Undo and the rest of the app take the person's words for what they are.
    @MainActor static func chatNoteBack(_ root: URL) async throws {
        let shop = try NoteShop(root, "back"), told = NoteShop.head("line 39") + "  Why not reuse lineTotal here?\n\nThe rest is fine."
        let fake = FakeChatEngine(), talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in fake }
        let sent = ChatUserMessage(text: told + "\n\n(I undid your changes to a.ts. It is as it was before that message.)")
        func turn(_ message: ChatUserMessage, _ id: String = "t") -> ChatTurn { ChatTurn(id: id, items: [ChatItem(id: id + "-user", content: .user(message)), ChatItem(id: id + "-reply", content: .assistant(ChatText(text: "Done.", streaming: false)))], stop: .endTurn) }
        talk.load(ChatHistory(turns: [turn(sent)]))
        talk.draft = "held"
        talk.edit("t-user")
        check(talk.draft == "The rest is fine." && talk.notes.map(\.words) == ["Why not reuse lineTotal here?"], "Edit gives the notes back as chips and the words to the field: \(talk.draft) \(talk.notes.map(\.words))")
        check(talk.unsent.text == "held" && talk.unsent.files.isEmpty, "Unchanged, they are the conversation’s and not kept")
        talk.attachments[0].note?.words = "Better"
        check(talk.unsent.files.compactMap(\.note).map(\.words) == ["Better"], "A note that was changed is")
        await talk.lookUpNotes()
        check(talk.notes.map(\.title) == ["cart.ts:39"], "Where nothing has moved it has the number it went with: \(talk.notes.map(\.title))")
        try shop.lay(4)
        await talk.lookUpNotes()
        check(talk.notes.map(\.title) == ["cart.ts"], "Looked up anew: nothing tells whether the line further down is the one it was on: \(talk.notes.map(\.title))")
        talk.cancelEdit()
        check(talk.draft == "held" && talk.notes.isEmpty, "Cancel leaves the message as it was")
        talk.draft = ""
        check(talk.writeLastAgain() && talk.draft == "The rest is fine." && talk.notes.count == 1, "↑ does the same, without the app’s line: \(talk.draft)")
        let again = talk.prompt(of: "t")
        check(again?.attachments.compactMap(\.note).map(\.words) == ["Why not reuse lineTotal here?"] && again?.text.hasPrefix("The rest is fine.") == true, "Try Again looks its notes up anew too")

        // In the bubble, in find, and for Undo.
        let parted = ChatUndo.parted(sent.text, harness: "Claude Code")
        check(parted.text == "The rest is fine." && parted.whole == told && parted.notes.count == 1 && parted.onLines.map(\.title) == ["cart.ts:39"] && parted.asked == "Why not reuse lineTotal here?\n\nThe rest is fine.", "A message is taken apart: \(parted)")
        check(ChatFinding.texts(.user(ChatItem(id: "a", content: .user(sent)), sent)) == ["Why not reuse lineTotal here?", "The rest is fine."], "⌘F looks through the notes’ words, and not through what the bubble doesn’t show")
        check(ChatFinding.matches([.user(ChatItem(id: "a", content: .user(sent)), sent)], "re").count == 3, "and counts what is there")
        let one = ChatUndo.prompt(turn(sent)), same = ChatUndo.prompt(turn(ChatUserMessage(text: told))), moved = ChatUndo.prompt(turn(ChatUserMessage(text: told.replacingOccurrences(of: "line 39", with: "line 47")))), other = ChatUndo.prompt(turn(ChatUserMessage(text: told.replacingOccurrences(of: "Why not", with: "Why"))))
        check(one != nil && one == same && one == moved && one != other, "A turn is found again by the person’s words, the notes’ too")
        check(ChatMidway.plain(ChatMidway.told(told)) == told, "Words without the line of a message that didn’t go keep the notes")
        check(KeepTurn.words(turn(sent)) == told, "A task that is kept of it says what the notes are on")
        check(ChatCopy.conversation([turn(sent)]).contains("> [My note on src/cart.ts, line 39]"), "Copy has what the model got")
        await talk.end()
    }

    // MARK: Kept

    static func chatNoteKept(_ root: URL) throws {
        do {
            let shop = try NoteShop(root, "kept"), talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
            func again(_ kept: KeptComposer?) throws -> ChatSessionController {
                let new = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
                let read = try JSONDecoder().decode(KeptComposer.self, from: JSONEncoder().encode(kept))
                check(read.sound, "What is kept is sound")
                read.restore(into: new)
                return new
            }
            talk.attachments = [shop.note(9 ... 9, "First"), shop.note(3 ... 7, "Second")]
            talk.draft = "And"
            talk.queued = [ChatQueuedMessage(text: "", attachments: [shop.note(10 ... 10, "Queued")])]
            var back = try again(KeptComposer(talk))
            check(back.notes == talk.notes && back.draft == "And" && back.queued.map { $0.attachments.compactMap(\.note).map(\.words) } == [["Queued"]], "Notes are kept with the draft and with what waits, with all that finds their lines again")
            let written = String(decoding: try JSONEncoder().encode(KeptComposer(talk)), as: UTF8.self)
            check(written.contains("reduce") && !written.contains("orderTotal") && !written.contains("lineTotal(item"), "and no line of the file but the ones they are on")
            // What is in an open field.
            talk.noting = ChatNoting(note: Tests.note(11 ... 11, "", path: shop.file), words: " Third ")
            back = try again(KeptComposer(talk))
            check(back.notes.map(\.words) == ["First", "Second", "Third"], "Words in an open field are kept as a note: \(back.notes.map(\.words))")
            talk.noting = ChatNoting(note: talk.notes[0], again: true, words: "First, better")
            check(try again(KeptComposer(talk)).notes.map(\.words) == ["First, better", "Second"], "also those of one that is changed")
            talk.noting = nil

            // One that waited as the app went may have reached the model: the records have it with the number of that moment and with the line
            // itself, and it is found by what the person wrote.
            func waits(_ text: String, _ words: String...) -> ChatQueuedMessage { ChatQueuedMessage(text: text, attachments: words.map { shop.note(9 ... 9, $0) }) }
            func went(_ text: String, _ words: String...) -> String { ChatLineNote.told(words.map { note(9 ... 9, $0, .lines(52, 52), path: "src/cart.ts") }, text, folder: shop.folder) }
            let alone = went("", "Why?"), both = went("The rest is fine.", "Why?", "Put it\n\nback") + "\n\n" + ChatMidway.line
            check([ChatMidway.times(waits("", "Why?").asked, in: alone), ChatMidway.times(waits("The rest is fine.", "Why?", "Put it\n\nback").asked, in: both), ChatMidway.times(waits("", "Why?").asked, in: "First\n\n" + alone + "\n\nLast")] == [1, 1, 1],
                  "What the model has read with notes is found in the records")
            check([ChatMidway.times(waits("", "Why not?").asked, in: alone), ChatMidway.times(waits("", "const total").asked, in: alone), ChatMidway.times(waits("src/cart.ts, line 52", "Why?").asked, in: alone)] == [0, 0, 0],
                  "and not by the line or by its place")
            func sifted(_ one: ChatQueuedMessage) -> [String] {
                let new = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
                var turn = ChatTurn(id: "t", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Go"))), ChatItem(id: "v", content: .user(ChatUserMessage(text: both)))], stop: .endTurn)
                turn.began = .now - 60
                new.load(ChatHistory(turns: [turn]))
                var kept = one
                (kept.kept, kept.left) = (true, .init(written: .now - 30, step: true, given: true))
                new.queued = [kept]
                new.sift(read: true)
                return new.queued.map(\.asked)
            }
            check(sifted(waits("The rest is fine.", "Why?", "Put it\n\nback")).isEmpty, "After a quit it isn’t offered again")
            check(sifted(waits("The rest is fine.", "Another")) == ["Another\n\nThe rest is fine."], "and one that never went is")
            talk.queued = [waits("", "Queued")]

            // Very many lines are not kept whole, and nothing of the person's words is lost for them.
            var large = Tests.note(9 ... 9, "All of it", path: shop.file)
            large.lines = (0 ..< 9_000).map { .init(text: "    let value\($0) = \(String(repeating: "x", count: 40))") }
            talk.attachments = [ChatAttachment(large), shop.note(9 ... 9, "And this")]
            let cut = KeptComposer(talk), bytes = try JSONEncoder().encode(cut).count
            back = try again(cut)
            check(back.notes.map(\.words) == ["All of it", "And this"] && back.notes[0].count == 9_000 && back.notes[0].lines.count == 10 && bytes < 2 * KeptComposer.budget && back.notes[0].quoted(shop.folder) == large.quoted(shop.folder), "Of 9,000 lines ten are kept, and how many there were: \(bytes) bytes")

            // One part that is too much, or that the app can't have written, takes nothing else with it: through the list of chats and back.
            let store = Store(root.appendingPathComponent("notes-kept-store")), session = "6e1c1d5e-0000-4000-8000-000000000001"
            func round(_ kept: KeptComposer?) throws -> ChatSessionController {
                try store.keep(chats: [KeptChat(folder: shop.folder, harness: "claude", model: "m", session: session, surface: .chat, composer: kept).mended].filter(\.sound))
                let new = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
                store.openChats().first?.composer?.restore(into: new)
                return new
            }
            for length in [150_000, 300_000] {
                talk.attachments = [shop.note(9 ... 9, "Before"), shop.note(10 ... 10, String(repeating: "log ", count: length / 4)), ChatAttachment(path: shop.file, kind: .file)]
                talk.queued = [ChatQueuedMessage(text: "Then the tests")]
                let new = try round(KeptComposer(talk)), long = new.notes.last?.words ?? ""
                check(new.draft == "And" && new.notes.first?.words == "Before" && new.attachments.contains { $0.kind == .file } && new.queued.map(\.text) == ["Then the tests"] && long.count == KeptComposer.longest,
                      "A note of \(length) letters is cut as a draft is, and the rest is there: \(new.draft), \(new.attachments.map(\.title)), \(new.queued.map(\.text)), \(long.count)")
            }
            // Letters of three bytes: what there is room for.
            talk.attachments = [shop.note(9 ... 9, String(repeating: "€", count: 99_000))]
            var tight = try round(KeptComposer(talk))
            check(tight.draft == "And" && tight.queued.map(\.text) == ["Then the tests"] && (80_000 ..< 90_000).contains(tight.notes.first?.words.count ?? 0), "Of words that don't fit as many are kept as there is room for, and what waits stays: \(tight.notes.first?.words.count ?? 0)")
            // The one in the field beside fifty.
            talk.queued = []
            talk.attachments = (0 ..< 50).map { shop.note(9 ... 9, "Note \($0)") }
            talk.noting = ChatNoting(note: Tests.note(11 ... 11, "", path: shop.file), words: "One more")
            tight = try round(KeptComposer(talk))
            check(tight.notes.count == 51 && tight.notes.last?.words == "One more", "Nor are the words in a field lost beside fifty notes: \(tight.notes.count)")
            talk.noting = nil
            talk.queued = [waits("", "Queued")]
            // As a file: from 1.0.3, and from a version that knows more or wrote something else.
            func read(_ composer: String) throws -> ChatSessionController {
                try Data(#"[{"folder":"\#(shop.folder)","harness":"claude","model":"m","session":"\#(session)","surface":"chat","composer":\#(composer)}]"#.utf8).write(to: store.file(Store.chats))
                let new = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
                let chats = store.openChats()
                check(chats.count == 1, "The chat itself is there: \(composer.prefix(60))")
                chats.first?.composer?.restore(into: new)
                return new
            }
            let fine = #"{"path":"\#(shop.file)","image":false}"#
            var from = try read(#"{"draft":{"text":"Hi","files":[\#(fine),{"path":"not a whole path","image":false}]},"queued":[{"text":"Later","files":[]},{"text":"\#(String(repeating: "x", count: 100_001))","files":[]}],"untold":["a.ts","\#(String(repeating: "p", count: 5_000))"]}"#)
            check(from.draft == "Hi" && from.attachments.map(\.path) == [shop.file] && from.queued.first?.text == "Later" && from.queued.count == 2 && from.untold == ["a.ts"], "Of a file by 1.0.3 only what isn't sound is left out: \(from.draft), \(from.attachments.map(\.path)), \(from.queued.count), \(from.untold)")
            let good = String(decoding: try JSONEncoder().encode(Tests.note(9 ... 9, "Why?", path: shop.file)), as: UTF8.self)
            from = try read(#"{"draft":{"text":"Hi","files":[7,\#(fine)],"notes":[{"path":"/a","place":{"somewhere":{}}},\#(good)]},"queued":[{"text":3},"what",{"text":"Later","files":[],"left":{"written":"soon"}}],"reverted":"all"}"#)
            check(from.draft == "Hi" && from.attachments.map(\.kind) == [.file, .note] && from.notes.map(\.words) == ["Why?"] && from.queued.map(\.text) == ["Later"], "and of one with parts that can't be read, those: \(from.draft), \(from.attachments.map(\.title)), \(from.queued.map(\.text))")
            from = try read("7")
            check(from.draft.isEmpty, "A composer that is none leaves the chat")
            // The same on a project's page, where one draft that can't be read hid all of them.
            try Data(#"[{"folder":"/s/a","composer":{"draft":{"text":"One","files":[{"path":"no","image":false}]},"queued":[]}},{"folder":3},{"folder":"/s/b","composer":{"draft":{"text":"Two","files":[]},"queued":[]}}]"#.utf8).write(to: store.file(Store.drafts))
            check(store.drafts().map(\.composer.draft.text) == ["One", "Two"] && store.drafts()[0].composer.draft.files.isEmpty, "What was written on the pages of projects stays too: \(store.drafts().map(\.composer.draft.text))")

            // An older app's, and what an older app reads of ours.
            let old = try JSONDecoder().decode(KeptComposer.self, from: Data(#"{"draft":{"text":"Hi","files":[]},"queued":[]}"#.utf8))
            check(old.sound && old.draft.text == "Hi" && old.draft.attachments.isEmpty, "A draft from 1.0.3 is read")
            struct Older: Codable { struct Message: Codable { var text: String; var files: [KeptComposer.File] }; var draft: Message; var queued: [Message] }
            talk.attachments = [shop.note(9 ... 9, "First"), ChatAttachment(path: shop.file, kind: .file)]
            let read = try JSONDecoder().decode(Older.self, from: JSONEncoder().encode(KeptComposer(talk)))
            check(read.draft.text == "And" && read.draft.files.map(\.path) == [shop.file], "and an app from before there were notes reads the words and the files")
            for spoiled in [#"{"text":"Hi","files":[],"notes":[{"id":"6E1C1D5E-0000-4000-8000-000000000000","path":"","lines":[],"more":0,"sent":false,"now":{"above":[],"below":[]},"place":{"gone":{}},"words":"x"}]}"#] {
                check(try !JSONDecoder().decode(KeptComposer.Message.self, from: Data(spoiled.utf8)).sound, "One that the app can’t have written is not")
            }
        }
    }
}

// MARK: In the diff

extension Tests {
    @MainActor private static func inside<Kind: NSView>(_ view: NSView, _ kind: Kind.Type) -> [Kind] { ((view as? Kind).map { [$0] } ?? []) + view.subviews.flatMap { inside($0, kind) } }
    @MainActor private static func window(_ view: some View, _ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.wantsLayer = true
        return window
    }
    @MainActor private static func rest(_ window: NSWindow, _ times: Int = 12) async throws {
        for _ in 0 ..< times {
            try await Task.sleep(for: .milliseconds(12))
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
            CATransaction.flush()
        }
    }

    /// The box of a diff with room under its lines: everything stands where the line is, a click opens the field and nothing else does.
    @MainActor static func chatNoteRooms() async throws {
        let line = ChatDiffBox.Measures(ChatType.standard.code).line
        let rooms = ChatDiffRooms([2: 40, 7: 25, 4: 0])
        check((0 ... 9).map { rooms.top($0, 10) } == [0, 10, 20, 70, 80, 90, 100, 110, 145, 155] && rooms.total == 65, "Rows begin under the rooms before them: \((0 ... 9).map { rooms.top($0, 10) })")
        check([0, 9, 10, 29, 30, 69, 70, 119, 120, 144, 145].map { rooms.row(at: $0, 10) } == [0, 0, 1, 2, nil, nil, 3, 7, nil, nil, 8] && [30, 69, 120, 144].map { rooms.near($0, 10) } == [2, 2, 7, 7], "and what is in a room is no row")

        let diff = DiffModel(path: "/p/src/cart.ts", hunks: [part((0 ..< 14).map { $0 == 5 ? "+" + String(repeating: "long ", count: 60) : ["+", "-", " "][$0 % 3] + "\tlet value\($0) = \($0)" }.joined(separator: "\n"), old: 10, new: 10)])
        let content = ChatDiffText.Content(lines: ChatDiffLine.lines(diff).lines, path: diff.path, numbered: true)
        let box = ChatDiffBox(), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 400))
        window.contentView?.addSubview(box)
        defer { window.contentView = nil; window.close() }
        var wrote: [ClosedRange<Int>] = [], left = 0
        func show(_ rooms: [Int: CGFloat], open: ClosedRange<Int>? = nil, answers: Bool = true) {
            box.show(content, answers ? ChatDiffAnswers(rooms: ChatDiffRooms(rooms), said: [2: "Why?"], name: "Claude Code", open: open, write: { wrote.append($0) }, leave: { left += 1 }) : nil)
            box.frame = NSRect(origin: .zero, size: box.fitting(420))
            box.layoutSubtreeIfNeeded()
        }
        func tops() -> [CGFloat] {
            guard let layout = box.text.layoutManager, let words = box.text.textStorage?.string as NSString? else { return [] }
            var tops: [CGFloat] = [], at = 0
            while at < words.length { tops.append(layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: at), effectiveRange: nil).minY); at = NSMaxRange(words.lineRange(for: NSRange(location: at, length: 0))) }
            return tops
        }
        show([:])
        let flat = box.frame.height
        check(tops() == (0 ..< 14).map { CGFloat($0) * line } && flat == 14 * line + 10, "Without notes the lines are as ever")
        let clip = box.side.contentView
        clip.scroll(to: NSPoint(x: 90, y: 0))
        box.side.reflectScrolledClipView(clip)
        check(clip.bounds.minX == 90, "It scrolls sideways: \(clip.bounds) of \(box.text.frame)")
        for wanted in [[2: 40.0], [2: 40, 9: 32], [2: 56, 9: 32, 13: 20], [9: 32], [:], [0: 30]] as [[Int: CGFloat]] {
            show(wanted)
            let rooms = ChatDiffRooms(wanted), rows = (box.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityFrame().height }
            check(tops() == (0 ..< 14).map { rooms.top($0, line) } && box.frame.height == flat + rooms.total && rows.count == 14 && Set(rows) == [line], "With room under \(wanted.keys.sorted()) each line begins where its number does: \(tops())")
            let grounds = (box.subviews[0].layer?.sublayers ?? []).map(\.frame).sorted { $0.minY < $1.minY }
            check(grounds.allSatisfy { ground in rooms.all.allSatisfy { let top = rooms.top($0.row, line) + line; return ground.maxY <= top + 0.01 || ground.minY >= top + $0.height - 0.01 } }, "and no green or red is in a room")
        }
        check(clip.bounds.minX == 90, "The code stays where it was scrolled to sideways: \(clip.bounds.minX)")

        // A selection across a room: the text is one, and its ground is of the lines.
        show([2: 40])
        box.text.selectAll(nil)
        check(box.text.chosen == 0 ... 13 && box.text.string.contains("value2 = 2\n\tlet value3"), "A selection goes on across it")
        box.text.setSelectedRange(NSRange(location: 0, length: 0))

        // The pointer.
        let was = ChatDiffTextView.patience
        defer { ChatDiffTextView.patience = was }
        ChatDiffTextView.patience = .milliseconds(60)
        func event(_ row: Int, _ x: CGFloat, _ type: NSEvent.EventType = .leftMouseDown, clicks: Int = 1, flags: NSEvent.ModifierFlags = [], off: CGFloat = 0) -> NSEvent {
            let place = box.convert(NSPoint(x: x, y: ChatDiffBox.pad + box.rooms.top(row, line) + line / 2 + off), to: nil)
            return NSEvent.mouseEvent(with: type, location: place, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        /// What was opened: something, or nothing after a while.
        func after(_ something: Bool = false) async -> [ClosedRange<Int>] {
            defer { wrote = [] }
            if something { _ = await commandSoon { !wrote.isEmpty } } else { try? await Task.sleep(for: .milliseconds(250)) }
            return wrote
        }
        box.text.clicked(event(3, 200), had: false)
        check(wrote.isEmpty, "A click on the code waits for a second one")
        var got = await after(true)
        check(got == [3 ... 3], "and opens the field on its line: \(got)")
        box.text.clicked(event(3, 200), had: false)
        box.text.clicked(event(3, 200, clicks: 2), had: false)
        got = await after()
        check(got.isEmpty && left == 0, "A double click selects a word, and opens nothing: \(got) \(left)")
        box.text.clicked(event(3, 200), had: false)
        _ = await after(true)
        box.text.clicked(event(3, 200, clicks: 2), had: false)
        check(left == 1, "Slower, it closes the field that the first click opened")
        box.text.clicked(event(3, 200), had: true)
        got = await after()
        check(got.isEmpty, "A click that takes a selection away does only that")
        for flags in [NSEvent.ModifierFlags.shift, .command, .option, .control] { box.text.clicked(event(3, 200, flags: flags), had: false) }
        got = await after()
        check(got.isEmpty, "nor does one with a key held")
        box.text.clicked(event(2, 200, off: line), had: false)
        got = await after()
        check(got.isEmpty, "In the room under a line is no line")
        let words = box.text.string as NSString, second = words.range(of: "value4"), fifth = words.range(of: "long")
        box.text.setSelectedRange(NSRange(location: second.location, length: fifth.location - second.location + 3))
        box.text.clicked(event(4, 200), had: false)
        got = await after()
        check(got.isEmpty && box.text.chosen == 4 ... 5, "What a drag selected stays selected")
        guard let numbers = box.subviews.first(where: { $0 !== box.side && $0.frame.width == box.gutter }) else { return check(false, "The numbers are a view") }
        numbers.mouseDown(with: event(4, 20))
        numbers.mouseDown(with: event(8, box.gutter - 6))
        check(wrote == [4 ... 5, 8 ... 8], "A click on a number opens it at once, for all of a selection it is in: \(wrote)")
        wrote = []
        box.mouseMoved(with: event(4, 300))
        check(box.pointed == 4 && numbers.toolTip == "Write Claude Code a note on these 2 lines", "Under the pointer is the bubble: \(numbers.toolTip ?? "-")")
        box.mouseMoved(with: event(8, 300))
        check(box.pointed == 8 && numbers.toolTip == "Write Claude Code a note on this line", "and says what it does")
        box.mouseExited(with: event(8, 300, .mouseMoved))
        check(box.pointed == nil, "and goes with it")
        for (menu, rows) in [(box.text.menu(for: event(5, 200, .rightMouseDown)), 4 ... 5), (numbers.menu(for: event(9, 20, .rightMouseDown)), 9 ... 9)] {
            guard let item = menu?.items.first, item.title == "Write a Note…" else { check(false, "The menu begins with a note: \(menu?.items.map(\.title) ?? [])"); continue }
            _ = item.target?.perform(item.action, with: item)
            check(wrote == [rows], "The menu’s note is on \(rows): \(wrote)")
            wrote = []
        }

        // The real click: AppKit follows it until the button is up.
        box.text.setSelectedRange(NSRange(location: 0, length: 0))
        nonisolated(unsafe) let up = event(10, 200, .leftMouseUp)
        let ends = Task.detached { for _ in 0 ..< 40 { try? await Task.sleep(for: .milliseconds(50)); await MainActor.run { NSApp.postEvent(up, atStart: false) }; if Task.isCancelled { return } } }
        NSApp.postEvent(up, atStart: false)
        box.text.mouseDown(with: event(10, 200))
        ends.cancel()
        got = await after(true)
        check(got == [10 ... 10], "as AppKit gives it to the view: \(got)")

        // The keys, with the system's keyboard navigation on and off.
        let navigates = ChatDiffTextView.navigates
        defer { ChatDiffTextView.navigates = navigates }
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) { if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code) { box.text.keyDown(with: event) } }
        ChatDiffTextView.navigates = { false }
        check(!box.text.canBecomeKeyView && !box.text.steers, "With it off Tab goes past the code and the arrows scroll")
        ChatDiffTextView.navigates = { true }
        box.text.setSelectedRange(NSRange(location: 0, length: 0))
        window.makeFirstResponder(box.text)
        check(box.text.canBecomeKeyView, "With it on Tab stops there")
        key(125)
        let first = box.text.chosen
        key(125)
        key(125, .shift)
        let some = box.text.chosen
        key(49)
        key(126)
        key(126)
        let back = box.text.chosen
        check(first == 0 ... 0 && some == 1 ... 2 && wrote == [1 ... 2] && back == 0 ... 0 && box.pointed == 0, "↓ takes the first changed line, then the next, Shift one more, Space opens the field on them, ↑ goes back: \(String(describing: first)) \(String(describing: some)) \(wrote) \(String(describing: back))")
        wrote = []

        // VoiceOver.
        let rows = (box.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        check(rows[2].accessibilityValue() as? String == "Line 11: \tlet value2 = 2, has a note: Why?" || (rows[2].accessibilityValue() as? String)?.hasSuffix(", has a note: Why?") == true, "A line says its note: \(rows[2].accessibilityValue() ?? "-")")
        let action = rows[6].accessibilityCustomActions()?.first
        check(action?.name == "Write a Note" && action?.handler?() == true && wrote == [6 ... 6], "and each can be answered by VoiceOver: \(wrote)")
        wrote = []

        // In the conversation nothing of this is there.
        show([:], answers: false)
        box.text.setSelectedRange(NSRange(location: 0, length: 0))
        box.text.clicked(event(3, 200), had: false)
        box.mouseMoved(with: event(4, 300))
        numbers.mouseDown(with: event(4, 20))
        got = await after()
        let plain = (box.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityCustomActions()?.count ?? 0 }
        check(got.isEmpty && box.pointed == nil && !box.text.canBecomeKeyView && box.text.menu(for: event(3, 200, .rightMouseDown))?.items.first?.title != "Write a Note…" && plain.allSatisfy { $0 == 0 } && tops() == (0 ..< 14).map { CGFloat($0) * line },
              "A diff in the conversation has no bubble, no click, no menu and no key for it: \(got) \(plain)")
    }

    // MARK: Review

    @MainActor private static func noteState(_ root: URL, _ name: String) -> PickerState {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        return PickerState(store: Store(root.appendingPathComponent("notes-state-" + name)), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
    }

    /// The sheet: the field, the notes and their count, that it stands still meanwhile, and what closes it.
    @MainActor static func chatNoteReview(_ root: URL) async throws {
        let shop = try NoteShop(root, "review"), state = noteState(root, "review"), talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
        talk.load(ChatHistory(turns: [shop.turn()]))
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let sheet = window(ChatReviewSheet(state: state, conversation: talk).frame(width: 760, height: 620), CGSize(width: 760, height: 620))
        try await rest(sheet)
        guard let view = sheet.contentView, let box = inside(view, ChatDiffBox.self).first, let own = talk.standing.first?.hunks.first else { return check(false, "Review shows the change") }
        func says(_ words: String) -> Bool { elements(sheet).contains { $0.text.contains(words) } }
        func button(_ name: String) -> Element? { elements(sheet).first { $0.role == "AXButton" && $0.text == name } }
        let bare = box.frame.height
        check(!says("next message") && box.answers != nil, "Without notes Review is as it was")
        box.write(9 ... 9)
        try await rest(sheet)
        check(talk.noting?.note.lines.map(\.text) == [own.lines[9].text] && box.answers?.open == 9 ... 9 && box.frame.height > bare + 20 && inside(view, NSTextView.self).contains { $0.isEditable } || talk.noting != nil && box.frame.height > bare + 20,
              "A line’s field stands in the room under it: \(box.frame.height - bare)")
        check(button("Add") == nil, "Without words there is nothing to add")
        talk.noting?.words = "Why not reuse lineTotal here?"
        try await rest(sheet)
        check(button("Add")?.press() == true, "With words there is Add")
        try await rest(sheet)
        check(talk.notes.map(\.words) == ["Why not reuse lineTotal here?"] && talk.noting == nil && says("1 note goes with your next message") && says("Why not reuse lineTotal here?"), "It is a note then, under its line, and the title says that it goes: \(talk.notes.map(\.words))")
        _ = await commandSoon { talk.notes.first?.place == .lines(39, 39) }
        check(talk.notes.first?.place == .lines(39, 39), "Its line was looked up")

        // Another line while one is written, the same lines again, and Escape.
        box.write(7 ... 7)
        talk.noting?.words = "Put it back"
        box.write(10 ... 10)
        try await rest(sheet)
        check(talk.notes.map(\.words) == ["Why not reuse lineTotal here?", "Put it back"] && talk.noting?.note.lines.map(\.text) == [own.lines[10].text] && talk.noting?.words == "", "A click on another line keeps the words as a note, and opens the field there")
        box.write(9 ... 9)
        check(talk.notes.count == 2 && talk.noting?.again == true && talk.noting?.words == "Why not reuse lineTotal here?", "Lines that have a note have it in the field")
        box.answers?.leave()
        check(talk.noting == nil && talk.notes.count == 2, "A second click, which wants a word, leaves it as it was")
        box.write(9 ... 9)
        talk.noting?.words += " Or"
        box.answers?.leave()
        check(talk.noting?.words.hasSuffix(" Or") == true, "but not what has been written since")
        talk.noting = nil
        try await rest(sheet)
        check(talk.notes.count == 2 && says("2 notes go with your next message"), "Escape leaves it as it was")
        // The keyboard is in the lines, as after a click there: Return and Escape are the field's all the same.
        func event(_ character: String, _ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                             characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
        }
        /// Whether Done has Return, and Escape closes the sheet: only while no field is open, and each time again.
        func closes() -> [Bool] { [sheet.performKeyEquivalent(with: event("\r", 36)), sheet.performKeyEquivalent(with: event("\u{1B}", 53))] }
        check(closes() == [true, true], "Return and Escape close Review: \(closes())")
        box.write(10 ... 10)
        talk.noting?.words = "By the keys"
        try await rest(sheet)
        check(closes() == [false, false], "but not with a field open: \(closes())")
        box.text.keyDown(with: event("\u{1B}", 53))
        check(talk.noting == nil && talk.notes.count == 2, "Escape leaves the field from outside it: \(talk.notes.map(\.words))")
        try await rest(sheet)
        check(closes() == [true, true], "They close Review again: \(closes())")
        box.write(10 ... 10)
        talk.noting?.words = "By the keys"
        try await rest(sheet)
        box.text.keyDown(with: event("\r", 36))
        check(talk.noting == nil && talk.notes.map(\.words).last == "By the keys", "Return keeps it: \(talk.notes.map(\.words))")
        if talk.notes.count > 2 { talk.attachments.removeLast() }
        try await rest(sheet)
        check(closes() == [true, true], "and again after a note: \(closes())")
        check(button("Change the Note")?.press() == true && talk.noting?.again == true, "The pencil opens it too")
        talk.noting?.words = "  "
        talk.keepNoting()
        try await rest(sheet)
        check(talk.notes.map(\.words) == [talk.notes[0].words] && talk.notes.count == 1, "Emptied, it goes with Return")
        box.write(3 ... 5)
        talk.noting?.words = "And these"
        talk.keepNoting()
        try await rest(sheet)
        let rows = box.answers?.rooms.all.map(\.row) ?? []
        check(rows == [5, 9] || rows == [5, 7] || rows.count == 2, "Each stands under the last of its lines: \(rows)")
        check(button("Remove the Note")?.press() == true, "× takes one off")
        try await rest(sheet)
        check(talk.notes.count == 1, "and only that one")
        talk.attachments = [shop.note(9 ... 9, "Why?")]
        try await rest(sheet)

        // The list stands still while something is written.
        let marks = talk.standing.count
        box.write(10 ... 10)
        talk.noting?.words = "Still writing"
        try await rest(sheet)
        let height = box.frame.height, place = box.convert(NSPoint.zero, to: nil)
        talk.reverted.insert(ChatRevert.key(shop.file, cart))
        try await rest(sheet)
        let stood = inside(view, ChatDiffBox.self).first === box && box.frame.height == height && box.convert(NSPoint.zero, to: nil) == place && says("cart.ts")
        check(stood && talk.standing.count == marks - 1, "What changes meanwhile moves nothing under the words: \(talk.standing.count) of \(marks) \(box.frame.height) of \(height)")
        talk.keepNoting()
        try await rest(sheet)
        check(says("Nothing Changed") && talk.notes.map(\.words) == ["Why?", "Still writing"] && says("2 notes go with your next message"), "and is there once the field has closed, the notes with it, and their count: \(talk.notes.map(\.words))")
        talk.reverted = []
        try await rest(sheet)

        // Fifty, and no more.
        talk.attachments = (0 ..< 50).map { shop.note(9 ... 9, "Note \($0)") }
        guard let last = inside(view, ChatDiffBox.self).first else { return check(false, "The change is there again") }
        last.write(10 ... 10)
        talk.noting?.words = "One more"
        check(!talk.keepNoting() && talk.noting?.words == "One more" && talk.attachmentNote == "A message takes at most 50 notes.", "The field keeps the 51st")
        talk.noting = nil
        talk.attachments = []
        talk.attachmentNote = nil

        // Closing it with words in the field.
        try await rest(sheet)
        inside(view, ChatDiffBox.self).first?.write(9 ... 9)
        talk.noting?.words = "Written and not added"
        sheet.contentView = nil
        try await Task.sleep(for: .milliseconds(100))
        check(talk.notes.map(\.words) == ["Written and not added"] && talk.noting == nil, "What is in the field as Review closes is a note: \(talk.notes.map(\.words)) \(String(describing: talk.noting?.words))")
        sheet.close()
        await talk.end()
        try await chatNoteLong(root)
    }

    /// As fast as one types: from the click on, every key is the field's that is about to come.
    @MainActor private static func chatNoteFast(_ root: URL) async throws {
        let shop = try NoteShop(root, "fast"), state = noteState(root, "fast"), talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
        talk.load(ChatHistory(turns: [shop.turn()]))
        // One that can have the keyboard, unlike those without a title.
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: [.titled], backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: ChatReviewSheet(state: state, conversation: talk).frame(width: 760, height: 620))
        defer { sheet.contentView = nil; sheet.close() }
        try await rest(sheet)
        guard let view = sheet.contentView, inside(view, ChatDiffBox.self).first != nil, let own = talk.standing.first?.hunks.first else { return check(false, "Review shows the change") }
        let writing = ChatComposerKeys.writing
        ChatComposerKeys.writing = { [weak sheet] in sheet?.firstResponder as? NSTextView }
        defer { ChatComposerKeys.writing = writing }
        func clear() async throws {
            (talk.noting, talk.attachments) = (nil, [])
            try await rest(sheet)
        }
        try await clear()
        var done = 0, nowhere = ""
        /// A key as it comes to the app: by `Launcher` first, then to the window.
        func press(_ characters: String, _ code: UInt16 = 0) {
            let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                                       characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            if ChatNoteEarly.takes(key, in: sheet) { return }
            if sheet.performKeyEquivalent(with: key) { done += 1; return }
            if (sheet.firstResponder as? NSTextView)?.isEditable != true { nowhere += characters }
            sheet.sendEvent(key)
        }
        func click(_ row: Int, _ clicks: Int = 1) {
            guard let box = inside(view, ChatDiffBox.self).first else { return }
            let place = box.convert(NSPoint(x: box.gutter + 40, y: ChatDiffBox.pad + box.rooms.top(row, box.measures.line) + box.measures.line / 2), to: nil)
            sheet.makeFirstResponder(box.text)
            box.text.clicked(NSEvent.mouseEvent(with: .leftMouseDown, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil,
                                                eventNumber: 0, clickCount: clicks, pressure: 1)!, had: false)
        }
        // Nine lines in a row, without a wait and with some between the keys: the field comes in the middle of a word then.
        let rows = [1, 2, 3, 4, 5, 7, 8, 9, 10]
        for pause in [0, 1, 4, 12] {
            for row in rows {
                click(row)
                for letter in "a\(row)6" {
                    press(String(letter))
                    if pause > 0 { try await rest(sheet, pause) }
                }
                press("\r", 36)
                if pause > 0 { try await rest(sheet, pause) }
            }
            _ = await commandSoon { talk.notes.count == rows.count && talk.noting == nil }
            check(talk.notes.map(\.words) == rows.map { "a\($0)6" } && talk.notes.map(\.row) == rows.map { $0 } && talk.noting == nil,
                  "Nine lines in a row, \(pause * 12) ms between the keys: each has its words: \(talk.notes.map { "\($0.row ?? -1): \($0.words)" }), open: \(talk.noting?.words ?? "-")")
            check(done == 0 && nowhere.isEmpty && talk.draft.isEmpty, "and no key went to Done, to the composer or nowhere: \(done), “\(nowhere)”, “\(talk.draft)”")
            (done, nowhere) = (0, "")
            try await clear()
        }
        // Return and Escape alone do what they do in the field.
        for (name, code) in [("\r", UInt16(36)), ("\u{1B}", 53)] {
            click(9)
            press(name, code)
            _ = await commandSoon { !ChatNoteEarly.waits(sheet) && talk.noting == nil }
            check(talk.noting == nil && talk.notes.isEmpty && done == 0, "Key \(code) right after the click closes the field that was to come, and not Review: \(done), \(String(describing: talk.noting?.words))")
            try await clear()
        }
        // The first key doesn't wait for a second click; a double click wants a word, and has the keys for nobody.
        click(9)
        press("x")
        check(talk.noting?.note.lines.map(\.text) == [own.lines[9].text], "The first key opens the field")
        click(9, 2)
        check(talk.noting?.words == "x", "and what was typed isn’t lost by a second click: \(talk.noting?.words ?? "-")")
        try await clear()
        click(9)
        click(9, 2)
        try await Task.sleep(for: .milliseconds(350))
        try await rest(sheet)
        check(talk.noting == nil && !ChatNoteEarly.waits(sheet) && !inside(view, NSTextView.self).contains { $0.isEditable }, "A double click leaves no field")
        // The field that is open already takes the keyboard again.
        click(9)
        press("x")
        _ = await commandSoon { !ChatNoteEarly.waits(sheet) }
        click(9)
        press("y")
        _ = await commandSoon { talk.noting?.words == "xy" }
        check(talk.noting?.words == "xy" && nowhere.isEmpty, "A click on the line whose field is open goes on in it: \(talk.noting?.words ?? "-"), “\(nowhere)”")
        try await clear()
        // Between the click and the field a turn changes what the box shows.
        guard let box = inside(view, ChatDiffBox.self).first else { return check(false, "The change is there") }
        var other = 0
        click(9)
        box.show(ChatDiffText.Content(lines: box.content.lines.reversed(), path: "cart.ts", numbered: true), ChatDiffAnswers(write: { _ in other += 1 }, conversation: talk))
        _ = await commandSoon { talk.noting != nil || other > 0 }
        check(talk.noting?.note.lines.map(\.text) == [own.lines[9].text] && other == 0, "The field is on the line that was clicked: \(talk.noting?.note.lines.map(\.text) ?? []), \(other)")
        try await clear()
        let launcher = try String(contentsOfFile: "Sources/Launcher.swift", encoding: .utf8)
        let ours = launcher.range(of: "ChatNoteEarly.takes(event, in: source)"), next = launcher.range(of: "PopoverEscape.takes(event, in: source)")
        check(ours != nil && next != nil && ours!.lowerBound < next!.lowerBound, "The app asks for them before it deals with a key")
        await talk.end()
    }

    /// 3,000 lines with ten notes, against the same without any.
    @MainActor private static func chatNoteLong(_ root: URL) async throws {
        let shop = try NoteShop(root, "long"), state = noteState(root, "long"), path = shop.folder + "/src/long.ts"
        let hunk = DiffModel.Hunk(oldStart: 0, newStart: 1, lines: (0 ..< 3_000).map { .init(kind: .added, text: $0 % 7 == 3 ? "" : "    const value\($0) = sum(\($0), items) * 1.22;") })
        try hunk.lines.map(\.text).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: shop.folder, model: "m", permission: .ask))
        chat.apply(.turnStarted(id: "turn"))
        chat.apply(.toolStarted(id: "edit", name: "Write", kind: .edit, title: path))
        chat.apply(.toolUpdated(id: "edit", ChatToolUpdate(diffs: [DiffModel(path: path, hunks: [hunk], created: true)])))
        chat.apply(.toolFinished(id: "edit", output: "", failed: false))
        chat.apply(.turnEnded(.endTurn, usage: nil))
        /// How long it takes to come, to be scrolled through, and to open a field in the middle, in seconds.
        func times(_ notes: Int) async throws -> (opens: Double, scrolls: Double, field: Double, drawn: Int) {
            let talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
            talk.load(ChatHistory(turns: chat.turns))
            talk.attachments = (0 ..< notes).compactMap { index in
                var note = ChatLineNote(index * 290 + 5 ... index * 290 + 5, of: hunk, path: path, numbered: true)
                note?.words = "Note \(index)"
                return note.map { ChatAttachment($0) }
            }
            let clock = ContinuousClock()
            var began = clock.now
            func took() -> Double { let took = clock.now - began; began = clock.now; return Double(took.components.seconds) + Double(took.components.attoseconds) / 1e18 }
            let sheet = window(ChatReviewSheet(state: state, conversation: talk).frame(width: 760, height: 620), CGSize(width: 760, height: 620))
            for _ in 0 ..< 200 where inside(sheet.contentView!, ChatDiffBox.self).isEmpty { try await rest(sheet, 1) }
            let opens = took()
            guard let view = sheet.contentView, let box = inside(view, ChatDiffBox.self).first, let list = inside(view, ScrollKeys.Watcher.self).first?.enclosingScrollView else { check(false, "Review has the long file"); return (0, 0, 0, 0) }
            let clip = list.contentView, before = box.drawn
            _ = took()
            for step in 0 ..< 100 { clip.scroll(to: NSPoint(x: 0, y: CGFloat(step) * 480)); list.reflectScrolledClipView(clip); view.layoutSubtreeIfNeeded(); view.displayIfNeeded() }
            let scrolls = took(), drawn = box.drawn - before
            box.write(1_500 ... 1_500)
            view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            try await rest(sheet, 1)
            let field = took()
            // What they were taken for is what they are, so that nothing moves once they are measured.
            if notes > 0 { check(Set(box.answers?.rooms.all.map(\.height) ?? []) == [38, 40], "A note of one line is as tall as it was taken for: \(box.answers?.rooms.all.map(\.height) ?? [])") }
            check(talk.noting != nil && box.frame.height > 3_000 * box.measures.line + 30, "The field opens in it")
            sheet.contentView = nil
            sheet.close()
            await talk.end()
            return (opens, scrolls, field, drawn)
        }
        _ = try await times(0)
        let bare = try await times(0), noted = try await times(10)
        print("notes: 3,000 lines without and with ten notes: open \(bare.opens) \(noted.opens), scrolled \(bare.scrolls) \(noted.scrolls), a field \(bare.field) \(noted.field), drawn \(bare.drawn) \(noted.drawn)")
        check(noted.opens < bare.opens * 2 + 0.5 && noted.scrolls < bare.scrolls * 2 + 0.5 && noted.field < 1.5 && noted.drawn <= bare.drawn + 400, "With ten notes 3,000 lines open and scroll as without: \(bare), \(noted)")
    }

    // MARK: On the composer and in the bubble

    @MainActor static func chatNoteChips(_ root: URL) async throws {
        let shop = try NoteShop(root, "chips"), talk = ChatSessionController(harness: "claude", folder: shop.folder, model: "m") { _ in FakeChatEngine() }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        talk.attachments = [shop.note(9 ... 9, "Why not reuse lineTotal here?"), shop.note(7 ... 7, "Put it back.")]
        let tray = window(ChatAttachmentTray(conversation: talk).frame(width: 560), CGSize(width: 560, height: 120))
        defer { tray.contentView = nil; tray.close() }
        try await rest(tray)
        _ = await commandSoon { talk.notes.first?.place == .lines(39, 39) }
        try await rest(tray)
        func chips() -> [String] { elements(tray).filter { $0.role == "AXButton" && $0.text.hasPrefix("Note on") }.map(\.text) }
        check(chips() == ["Note on cart.ts, line 39: Why not reuse lineTotal here?", "Note on cart.ts, removed line: Put it back."], "Each note is a chip, with the place it was looked up at: \(chips())")
        // The file is changed elsewhere, and the person comes back to the app; then the line goes.
        try shop.lay(3)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        _ = await commandSoon { talk.notes.first?.place == .lines(42, 42) }
        check(talk.notes.map(\.title) == ["cart.ts:42", "cart.ts, removed line"], "Back from an editor the chip has the new number: \(talk.notes.map(\.title))")
        try shop.lay(0, NoteShop.left.filter { !$0.contains("reduce") })
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        _ = await commandSoon { talk.notes.first?.place == .gone }
        try await rest(tray)
        let help = talk.notes.first?.details(shop.folder, harness: "Claude Code") ?? ""
        check(talk.notes.first?.title == "cart.ts, line gone" && chips().first?.hasPrefix("Note on cart.ts, line gone") == true && help == "src/cart.ts\nThis line isn’t in the file any more. Claude Code gets its text without a number.\n  const total = items.reduce((sum, i) => sum + i.price * i.count, 0);\n\nWhy not reuse lineTotal here?", "A line that has gone is said on the chip: \(talk.notes.first?.title ?? "-") \(help)")
        check(elements(tray).first { $0.text.contains("lineTotal") }?.press() == true && talk.noting?.chip == true && talk.noting?.words == "Why not reuse lineTotal here?", "A click on it opens its field, also where Review has the line no more")
        talk.noting = nil
        check(elements(tray).first { $0.text == "Remove cart.ts, removed line" }?.press() == true && talk.notes.count == 1, "× takes it off")

        let told = NoteShop.head("line 39") + "  Why not reuse lineTotal here?\n\n[My note on a line removed from src/cart.ts, after line 38]\n    `if (total < 0) return 0;`\n  This guarded against refunds. Put it back.\n\nThe rest is fine."
        try shop.lay()
        func bubble(_ text: String) async throws -> (texts: [String], width: CGFloat) {
            let window = window(ChatUserBubble(message: ChatUserMessage(text: text), folder: shop.folder, id: "u", conversation: talk).environment(\.chatLinks, ChatLinks(folder: shop.folder, editor: nil)).frame(width: 640), CGSize(width: 640, height: 400))
            defer { window.contentView = nil; window.close() }
            try await rest(window)
            let all = elements(window)
            return (all.map(\.text), all.first { $0.text.contains("The rest is fine.") }?.frame.width ?? 0)
        }
        let shown = try await bubble(told)
        check(["Note on cart.ts, line 39", "Why not reuse lineTotal here?", "Note on cart.ts, removed line", "This guarded against refunds. Put it back.", "The rest is fine."].allSatisfy { words in shown.texts.contains { $0 == words } } && !shown.texts.contains { $0.contains("[My note") }, "In the bubble each note stands under its place, and nothing raw: \(shown.texts)")
        await talk.end()
    }
}
