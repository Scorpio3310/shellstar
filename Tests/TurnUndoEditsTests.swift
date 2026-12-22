import Foundation

/// Whether a file is at a turn's end what the harness said it made of it (TurnUndoEdits.swift). Part of
/// SHELLSTAR_TEST_ONLY=undo.
extension Tests {
    static func undoEdits() {
        let path = "/p/a.swift", name = UndoPath("a.swift")
        func side(_ text: String?) -> UndoTexts.Side { text.map { .text(Data($0.utf8)) } ?? .absent }
        func sure(_ edits: [DiffModel], _ before: String?, _ after: String?) -> Bool {
            UndoEdits.explained(edits, UndoTexts(names: [path: name], before: [name: side(before)], after: [name: side(after)])) == [name]
        }
        let text = "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\n"
        func with(_ old: String, _ new: String, in text: String = text) -> String { text.replacingOccurrences(of: old, with: new) }

        // As each harness says an edit: with its place, as the words it replaced, as a whole file.
        let two = with("two", "2"), both = with("nine", "9", in: two)
        check(sure([.writing(both, path: path, previous: text)], text, both), "A patch with the file's line numbers")
        check(sure(DiffModel.parse("@@ -1,3 +1,3 @@\n one\n-two\n+2\n three\n", path: path), text, two), "A unified diff")
        check(sure([.replacing("two", with: "2", path: path)], text, two) && sure([.replacing("wo\nth", with: "WO\nTH", path: path)], text, with("wo\nth", "WO\nTH")), "Words that were replaced, whole lines or not")
        check(sure([.replacing("two\n", with: "", path: path)], text, with("two\n", "")) && sure([.replacing("two", with: "two\n2b", path: path)], text, with("two", "two\n2b")), "A line taken out, and one put in")
        check(sure([.replacing("e", with: "E", path: path)], text, with("e", "E")), "Every place of a word")
        check(sure([.replacing("two", with: "2", path: path), .replacing("2\n", with: "zwei\n", path: path)], text, with("two", "zwei")), "An edit of what the one before it made")
        check(sure([.writing("new\n", path: path)], nil, "new\n") && sure([.writing("new\n", path: path, existed: nil)], text, "new\n") && sure([.writing("new", path: path)], nil, "new\n"), "A file written whole, there before or not")
        check(sure([DiffModel(path: path, deleted: true)], text, nil), "One that was deleted")
        check(sure([.writing(with("two", "2"), path: path, previous: text)], text.replacingOccurrences(of: "\n", with: "\r\n"), two.replacingOccurrences(of: "\n", with: "\r\n")), "Line ends are not said, and not asked after")
        let tabs = "func a() {\n\t\tone()\n\ttwo()\n}\n", spaces = "func a() {\n    one()\n  two()\n}\n"
        check(sure([.writing(with("two", "2", in: spaces), path: path, previous: spaces)], tabs, with("two", "2", in: tabs)), "Tabs said as spaces")

        // Somebody else changed it too.
        check(!sure([.replacing("two", with: "2", path: path)], text, both) && !sure([.writing(two, path: path, previous: text)], text, both), "Another line changed as well")
        check(!sure([.replacing("two", with: "2", path: path)], with("nine", "9"), two) && !sure([.writing("new\n", path: path)], nil, "new\nand mine\n"), "Before the edit, or after it")
        check(!sure([.replacing("two", with: "2", path: path)], text, nil) && !sure([DiffModel(path: path, deleted: true)], text, text + "again\n"), "Taken away after an edit, or there again after it was deleted")
        check(!sure([DiffModel(path: path, numbered: false)], text, two) && !sure([DiffModel(path: path, binary: true)], text, two) && !sure([], text, two), "An edit that does not say what it did is not sure")
        check(!sure([.writing(with("two", "2"), path: path, previous: text)], text, with("two", "2").replacingOccurrences(of: "ten", with: " ten")), "Nor is one beside which a space came in")
        let other = UndoTexts(names: [path: name], before: [name: side(text)], after: [name: .other])
        check(UndoEdits.explained([.replacing("two", with: "2", path: path)], other).isEmpty, "Nor a file that can't be compared")

        // A file that moved, and a name in other letters.
        let new = UndoPath("b.swift"), away = UndoTexts(names: [path: name, "/p/b.swift": new], before: [name: side(text), new: .absent], after: [name: .absent, new: side(two)])
        var moved = DiffModel.writing(two, path: "/p/b.swift", previous: text)
        moved.oldPath = path
        check(UndoEdits.explained([moved], away) == [name, new], "A file that moved and changed")

        // Random edits, as they are said in each way; then somebody else's change on top.
        var dice = Dice(seed: 20_261_222), wrong: [String] = []
        for round in 0 ..< 400 {
            let first = (0 ..< Int.random(in: 1 ... 30, using: &dice)).map { _ in ["", "a", "b b", "  if x {", "}", "return 1", "č"].randomElement(using: &dice)! }.joined(separator: "\n") + (Bool.random(using: &dice) ? "\n" : "")
            var now = first, edits: [DiffModel] = []
            for step in 0 ..< Int.random(in: 1 ... 4, using: &dice) {
                let letters = Array(now), from = Int.random(in: 0 ..< max(letters.count, 1), using: &dice), to = min(letters.count, from + Int.random(in: 1 ... 40, using: &dice))
                let put = ["x\(step)", "x\ny\(step)\nz", "", "  if x {\n  }\n", "tail\(step)\n"].randomElement(using: &dice)!
                let old = letters.isEmpty ? "" : String(letters[from ..< to]), next = String(letters.prefix(from)) + put + String(letters.dropFirst(to))
                // An edit of words names a place that is there once, and more than a line's end.
                if Bool.random(using: &dice), old.contains(where: { !$0.isNewline }), now.components(separatedBy: old).count == 2, old != put { edits.append(.replacing(old, with: put, path: path)) } else {
                    edits.append(Bool.random(using: &dice) ? .writing(next, path: path, previous: now) : .writing(next, path: path, existed: true))
                }
                now = next
            }
            // One that changed no line says nothing.
            if edits.contains(where: { $0.hunks.isEmpty && !$0.overwritten }) { continue }
            if !sure(edits, first, now) { wrong.append("round \(round): asks for nothing: \(first.debugDescription) → \(now.debugDescription)") }
            var lines = now.components(separatedBy: "\n")
            lines.insert("mine \(round)", at: Int.random(in: 0 ... lines.count - 1, using: &dice))
            if sure(edits, first, lines.joined(separator: "\n")) { wrong.append("round \(round): did not see the person's line") }
        }
        check(wrong.isEmpty, "Random edits explain what they made, and nothing more: \(wrong.prefix(2).joined(separator: "; "))")
    }
}
private struct Dice: RandomNumberGenerator {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
