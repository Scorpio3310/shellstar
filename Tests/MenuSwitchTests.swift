import Foundation

/// Finds the switches and buttons whose label is more than one view: macOS 26 leaves the second line empty in a menu, so they
/// are to be a `MenuSwitch` or a `MenuButton`. Part of SHELLSTAR_TEST_ONLY=header.
extension Tests {
    static func headerMenus() {
        let sample = #"""
        Toggle("One", isOn: $on)
        Toggle(isOn: $on) { Text("One (1") }.disabled(off)
        Toggle(isOn: Binding(get: { on }, set: { set($0) })) {
            Text("Two")
                .bold()
            // A word about it.
            Text("Changes files only in \(folder(")"))")
        }
        Toggle(isOn: $on) { Label("Two", systemImage: "x"); Text("More") }
        Toggle(isOn: $on) { VStack { Text("A form's"); Text("More") } }
        Toggle(isOn: $on) {
            title
            if let note { Text(note) } else { Text("None") }
        }
        Button("Go") { first(); second() }
        Button { first(); second() } label: { Text("Go") }
        Button { go() } label: {
            Text("Go")
            Text("And what that does")
        }
        Button(role: .destructive, action: go) { Text("Go"); Text(note) }
        Button(action: go) {
            Label("Commit", systemImage: "x")
            if let reason { Text(reason) }
        }
        """#
        check(twoLined(sample) == [3, 9, 11, 17, 21], "A switch or a button with a second line is found, however it is written: \(twoLined(sample))")
        let files = ((try? fm.contentsOfDirectory(atPath: "Sources")) ?? []).filter { $0.hasSuffix(".swift") && $0 != "MenuSwitch.swift" }.sorted()
        let found = files.flatMap { file in twoLined((try? String(contentsOfFile: "Sources/" + file, encoding: .utf8)) ?? "").map { "Sources/\(file):\($0)" } }
        check(files.count > 100 && found.isEmpty, "Every switch with a second line is a MenuSwitch, and every button a MenuButton, whose line macOS 26 shows too: "
              + (found.isEmpty ? "\(files.count) files" : found.joined(separator: ", ")))
    }

    /// The lines with a `Toggle` or a button's label of more than one view. A button that begins with a `Label` is let through:
    /// macOS 26 was seen to draw what is under one.
    private static func twoLined(_ source: String) -> [Int] {
        let text = Array(source.utf8), words = ["Toggle(", "Button(", "label:"].map { Array($0.utf8) }
        func at(_ i: Int, _ sign: Unicode.Scalar) -> Bool { i < text.count && UInt32(text[i]) == sign.value }
        /// Behind the comment, the string or the bracket that begins at `i`; else the next byte.
        func past(_ from: Int) -> Int {
            var i = from
            if at(i, "/"), at(i + 1, "/") {
                while i < text.count, !at(i, "\n") { i += 1 }
                return i
            }
            if at(i, "\"") {
                i += 1
                while i < text.count, !at(i, "\"") { i = !at(i, "\\") ? i + 1 : at(i + 1, "(") ? past(i + 1) : i + 2 }
                return i + 1
            }
            guard at(i, "(") || at(i, "{") || at(i, "[") else { return i + 1 }
            i += 1
            while i < text.count, !at(i, ")"), !at(i, "}"), !at(i, "]") { i = past(i) }
            return i + 1
        }
        var lines: [Int] = [], line = 1
        for i in text.indices {
            if at(i, "\n") { line += 1 }
            guard at(i, "T") || at(i, "B") || at(i, "l"), let word = words.first(where: { text[i...].starts(with: $0) }),
                  i == 0 || !(65 ... 90 ~= text[i - 1] || 97 ... 122 ~= text[i - 1]) else { continue }
            var open = word.last == 58 ? i + word.count : past(i + word.count - 1)
            // What follows a button's title is what it does. Its label follows what it does.
            if at(i, "B"), !String(decoding: text[i ..< open], as: UTF8.self).contains("action:") { continue }
            while at(open, " ") || at(open, "\n") { open += 1 }
            guard at(open, "{") else { continue }
            // What stands in the label itself, a view or a condition to a line. What is in brackets and in strings is left out.
            var own: [UInt8] = [], j = open + 1
            while j < text.count, !at(j, "}") {
                let next = past(j)
                own.append(at(j, ";") ? 10 : next == j + 1 ? text[j] : at(j, "/") ? 32 : 35)
                j = next
            }
            let views = String(decoding: own, as: UTF8.self).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasPrefix("let ") }
            if views.count > 1, at(i, "T") || !views[0].hasPrefix("Label") { lines.append(line) }
        }
        return lines
    }
}
