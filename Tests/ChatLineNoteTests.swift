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
        at(10 ... 10, whole(["a", "  return round(total);", "b"]), .lines(2, 2), "A line that says something and is there once is found without them")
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

        // A note from a message has nothing beside it.
        func back(_ rows: ClosedRange<Int>) -> ChatLineNote { ChatLineNote.parted(note(rows, "x", .lines(1, 1)).told(noteFolder)).notes.first ?? note(rows) }
        check(back(9 ... 9).placed(in: moved) == .lines(41, 41) && back(11 ... 11).placed(in: moved) == .unsure && back(9 ... 9).placed(in: whole(above)) == .gone, "One that is written again is looked up by its words alone: \(back(9 ... 9).placed(in: moved)) \(back(11 ... 11).placed(in: moved))")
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
