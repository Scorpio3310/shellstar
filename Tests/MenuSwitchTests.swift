import AppKit

/// Finds the switches and buttons whose label is more than one view: macOS 26 leaves the second line empty in a menu, so they
/// are to be a `MenuSwitch` or a `MenuButton`. Part of SHELLSTAR_TEST_ONLY=header.
extension Tests {
    /// The second lines that the app writes itself are one line in a menu: macOS breaks a longer one, and gives what is left a line as high
    /// as a title.
    @MainActor private static func menuNotes() {
        var notes: [(String, String?)] = []
        for harness in Harness.known {
            let modes = AcpHarness.modes(harness.id).map(ChatPermissionMode.init) + (harness.id == "pi" ? PiChat.modes.map(ChatPermissionMode.init) : []) + (["claude", "codex"].contains(harness.id) ? ChatPermissionMode.modes(harness.id) : [])
            notes += modes.map { (harness.name + ", " + $0.title, $0.note) }
            notes.append((harness.name + ", after this step", "\(harness.name) reads it before its next step"))
            for why in [PickerState.keptByBlock, "This folder holds your home folder", "\(harness.name) can go on with this chat only here", "\(harness.name) can’t go on with this chat there. Set it for the project, then begin a new one"] {
                notes.append((harness.name + ", kept", FenceToggle.note(FenceWords.brief(why, harness.id), on: true, folder: "coffee-store")))
            }
        }
        notes += [ChatPermissionMode.inFolder(held: true).note, "Turns on Keep to This Folder as well", "Turn on Keep to This Folder below first", FenceToggle.note(nil, on: false, folder: ""),
                  "A copy with its own branch, so chats don’t collide", GitOffer.under(GitPending.reason), GitOffer.under(GitDesk.wait), "Go On in a Project works when the chat is idle",
                  "Only from the Chat view", "This chat has nothing to sum up yet", "Runs tonight, or when you start the list", "Goes once the turn has ended", "It is sent as the next message"].map { ("Others", $0) }
        let long = notes.filter { MenuLines.wide($0.1 ?? "") > MenuLines.widest || $0.1?.hasSuffix("…") == true }
        check(notes.count > 60 && long.isEmpty, "Every second line of the app's own in a menu fits: \(long.map { "\($0.0): \($0.1 ?? "") (\(MenuLines.wide($0.1 ?? "")))" }.joined(separator: "; "))")
        let words = "Reads every file in the project, edits what it finds wrong, and asks only before it deletes something", cut = MenuLines.fit(words)
        check(cut.hasSuffix("…") && words.hasPrefix(cut.dropLast()) && MenuLines.wide(cut) <= MenuLines.widest && MenuLines.fit("Short") == "Short", "A harness's own longer words are cut after a word: \(cut)")
    }

    @MainActor static func headerMenus() {
        menuNotes()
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
        check(twoLined(sample) == [3, 9, 11, 17, 21, 22], "A switch or a button with a second line is found, however it is written: \(twoLined(sample))")
        let files = ((try? fm.contentsOfDirectory(atPath: "Sources")) ?? []).filter { $0.hasSuffix(".swift") && $0 != "MenuSwitch.swift" }.sorted()
        let found = files.flatMap { file in twoLined((try? String(contentsOfFile: "Sources/" + file, encoding: .utf8)) ?? "").map { "Sources/\(file):\($0)" } }
        check(files.count > 100 && found.isEmpty, "Every switch with a second line is a MenuSwitch, and every button a MenuButton, whose line macOS 26 shows too: "
              + (found.isEmpty ? "\(files.count) files" : found.joined(separator: ", ")))
    }

    /// The second line has the title's ink, which is legible on a menu of macOS 26 in both appearances, on the grounds measured
    /// there: a dark menu over a white window and a light one over a dark picture are the hardest.
    static func menuContrast() {
        func luminance(_ c: [CGFloat]) -> CGFloat {
            let parts = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        /// `ground`: a grey, from 0 to 1.
        func contrast(_ ink: NSColor, _ look: NSAppearance.Name, on ground: CGFloat) -> CGFloat {
            var over = NSColor.clear
            NSAppearance(named: look)?.performAsCurrentDrawingAppearance { over = ink.usingColorSpace(.sRGB) ?? .clear }
            let drawn = [over.redComponent, over.greenComponent, over.blueComponent].map { $0 * over.alphaComponent + ground * (1 - over.alphaComponent) }
            let a = luminance(drawn), b = luminance([ground, ground, ground])
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        let line = MenuLines.line("Until this chat ends"), dark = contrast(.labelColor, .darkAqua, on: 0.41), light = contrast(.labelColor, .aqua, on: 0.93)
        check(line.runs.allSatisfy { $0.foregroundColor == nil && $0.appKit.foregroundColor == nil && $0.font != nil } && dark >= 4.5 && light >= 4.5,
              "A menu's second line has the title's ink, 4.5:1 or more on macOS 26's menus: \(dark) in dark, \(light) in light")
        check(contrast(.secondaryLabelColor, .darkAqua, on: 0.41) < 4.5, "The colour of a second line elsewhere would not have it there")
    }

    /// The lines with a `Toggle` or a button's label of more than one view.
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
            if views.count > 1 { lines.append(line) }
        }
        return lines
    }
}
