import Foundation

/// A command for a shell as its row says it, for the person who reads beside the model: without what goes without saying, and
/// a call of the app's browser helper as the step it is.
///
/// Only the row's words. A card that asks, an opened row and Copy have the command as it was written, and Use Browser Tools
/// Without Asking goes by `ChatMCPTool.certain`, which takes a great deal less. Whatever is not known for certain here stays
/// the command: a line is read no further than its words, its joints and a few filters that change nothing.
enum ChatShellWords {
    /// The command without the tool's own name before it, as Mistral Vibe titles a call ("bash: ls"), and without a step into
    /// the chat's folder before what is done there. A folder in that one is said in short, "in build: rm -rf *": where a command
    /// runs may be all that matters.
    static func row(_ title: String, tool: String, folder: String) -> String {
        let (place, line) = inside(bare(title, tool: tool), folder: folder)
        return place.isEmpty ? line : "in \(place): \(line)"
    }

    /// "bash: ls" is `ls`: the row says already that it ran.
    static func bare(_ title: String, tool: String) -> String {
        for name in [tool, "bash"] where !name.isEmpty && title.hasPrefix(name + ": ") {
            let rest = title.dropFirst(name.count + 2).drop { $0 == " " }
            if !rest.isEmpty { return String(rest) }
        }
        return title
    }

    /// `cd /p && ls` is `ls`, in a chat in `/p`, and `cd /p/src && ls` is that in `src`. The place has to be written whole: one that
    /// the shell fills in, or that is said from another folder, may be anywhere. So may one behind a link, and the row says where
    /// it leads: a link out of the chat's folder leaves the line as it is.
    static func inside(_ line: String, folder: String) -> (place: String, line: String) {
        var inside = (place: "", line: line)
        guard folder.count > 1 else { return inside }
        while let next = entered(inside.line, folder) { inside = next }
        return inside
    }
    private static func entered(_ line: String, _ folder: String) -> (place: String, line: String)? {
        guard line.hasPrefix("cd ") else { return nil }
        var rest = line.dropFirst(3).drop { $0 == " " }, place: Substring
        if let quote = rest.first, quote == "\"" || quote == "'" {
            rest = rest.dropFirst()
            guard let end = rest.firstIndex(of: quote) else { return nil }
            place = rest[..<end]
            rest = rest[rest.index(after: end)...]
            // The shell reads `~` only outside of quotes.
            guard place.hasPrefix("/") else { return nil }
        } else {
            place = rest.prefix { $0 != " " }
            rest = rest[place.endIndex...]
        }
        guard !place.contains(where: { "$`\\*?[]{}();&|<>#!\"'".contains($0) || $0.isNewline }) else { return nil }
        let path = place == "~" || place.hasPrefix("~/") ? home + String(place.dropFirst()) : String(place)
        rest = rest.drop { $0 == " " }
        guard path.hasPrefix("/"), !path.components(separatedBy: "/").contains(".."), rest.hasPrefix("&&") else { return nil }
        rest = rest.dropFirst(2).drop { $0 == " " || $0.isNewline }
        guard !rest.isEmpty, rest.first != "&", let there = real(path), let own = real(folder) else { return nil }
        if there == own { return ("", String(rest)) }
        return there.hasPrefix(own + "/") ? (String(there.dropFirst(own.count + 1)), String(rest)) : nil
    }
    /// Where a path leads, with every link in it followed: also `/tmp`, which is in `/private`. What is not there has none, and
    /// stays as it is written. Nil for a link to nowhere, which may lead anywhere tomorrow.
    private static func real(_ path: String) -> String? {
        var head = path, below = ""
        while true {
            if let found = realpath(head, nil) {
                defer { free(found) }
                let there = String(cString: found)
                return below.isEmpty ? there : (there == "/" ? "" : there) + below
            }
            var info = stat()
            guard errno == ENOENT, lstat(head, &info) != 0, head.count > 1 else { return nil }
            let whole = head as NSString
            below = "/" + whole.lastPathComponent + below
            head = whole.deletingLastPathComponent
        }
    }

    /// The command inside the shell that runs it, `/bin/zsh -lc '…'`, as Codex says each: it quotes one with a single quote in
    /// it the other way, `"grep 'x' a"`. A line that is anything more, or that the outer shell would fill in, is left as it is.
    static func unwrapped(_ line: String) -> String {
        guard let words = plain(line), words.count == 3, ["-lc", "-c"].contains(words[1]), !words[0].contains(" "),
              ["sh", "bash", "zsh"].contains(words[0].split(separator: "/").last.map(String.init) ?? "") else { return line }
        return words[2]
    }
    /// The words of a line in which a shell has nothing to do but to take the quotes off. Nil for any other.
    private static func plain(_ line: String) -> [String]? {
        var words: [String] = [], word = String.UnicodeScalarView(), open = false, quote: Unicode.Scalar?
        var scalars = line.unicodeScalars[...]
        while let next = scalars.popFirst() {
            if quote == "'" {
                if next == "'" { quote = nil } else { word.append(next) }
                continue
            }
            switch next {
            case "\"": (quote, open) = (quote == nil ? "\"" : nil, true)
            case "'" where quote == nil: (quote, open) = ("'", true)
            case "\\":
                guard let escaped = scalars.popFirst() else { return nil }
                // In double quotes the backslash stays before anything but these, and takes a line's break with it.
                if quote != nil, !["\"", "\\", "$", "`", "\n"].contains(escaped) { word.append(next) }
                if escaped != "\n" { word.append(escaped) }
                open = true
            case "$", "`": return nil
            case _ where quote == nil && ";&|<>()#*?[]{}~!\n".unicodeScalars.contains(next): return nil
            case " " where quote == nil, "\t" where quote == nil:
                if open || !word.isEmpty { words.append(String(word)); word = String.UnicodeScalarView(); open = false }
            default: word.append(next)
            }
        }
        guard quote == nil else { return nil }
        if open || !word.isEmpty { words.append(String(word)) }
        return words
    }

    // MARK: Steps in the browser

    /// The steps in the app's browser that a command is made of, in their order. Nil for one that does anything besides, or
    /// that may: only a wait, a word printed between two steps, and a filter that shortens a reply are passed over.
    static func steps(_ line: String, folder: String?) -> [(command: BrowserCommand, input: [String: Any])]? {
        guard line.count <= 20_000, line.contains(BrowserWire.helperVariable) || line.contains("shellstar") else { return nil }
        let (place, rest) = folder.map { inside(line.trimmingCharacters(in: .whitespacesAndNewlines), folder: $0) } ?? (place: "", line: line)
        guard place.isEmpty, let pieces = pieces(rest) else { return nil }
        var steps: [(command: BrowserCommand, input: [String: Any])] = []
        for piece in pieces {
            guard let first = piece.parts.first, !first.isEmpty else { return nil }
            if !piece.otherwise, let step = BrowserStepCommand.parse(first) {
                guard piece.parts.dropFirst().allSatisfy(filters) else { return nil }
                steps.append(step)
            } else {
                guard piece.parts.count == 1, idles(first) else { return nil }
            }
        }
        return steps.isEmpty ? nil : steps
    }

    /// The commands of a line, each cut at its pipes. `otherwise`: it runs only where the one before it failed.
    private struct Piece { var parts: [String]; var otherwise = false }

    /// Nil for a line with anything that is not a plain command, a joint between two, a pipe, or output that is thrown away.
    private static func pieces(_ line: String) -> [Piece]? {
        var pieces: [Piece] = [], parts: [String] = [], word = String.UnicodeScalarView(), quote: Unicode.Scalar?, otherwise = false
        var scalars = Array(line.unicodeScalars)[...]
        func cut() {
            parts.append(String(word).trimmingCharacters(in: .whitespaces))
            word = String.UnicodeScalarView()
        }
        /// A joint: the command before it is whole. One of no words is none, as an empty line.
        func end() {
            cut()
            if parts != [""] { pieces.append(Piece(parts: parts, otherwise: otherwise)) }
            (parts, otherwise) = ([], false)
        }
        func takes(_ text: String) -> Bool {
            guard scalars.starts(with: Array(text.unicodeScalars)) else { return false }
            scalars = scalars.dropFirst(text.unicodeScalars.count)
            return true
        }
        /// `>/dev/null`, `2> /dev/null` and `2>&1`: nothing is written anywhere.
        func nowhere() -> Bool {
            // The number of what is turned away stands right before it, as a word of its own.
            let number = word.reversed().prefix { $0 != " " }
            if !number.isEmpty, number.allSatisfy({ $0.properties.numericType != nil }) {
                guard number.count == 1, word.last == "1" || word.last == "2" else { return false }
                word.removeLast()
            }
            if takes("&1") || takes("&2") { return bounded() }
            while takes(" ") {}
            return takes("/dev/null") && bounded()
        }
        func bounded() -> Bool { scalars.first.map { " \t\n;|&".unicodeScalars.contains($0) } ?? true }
        while let next = scalars.popFirst() {
            if let open = quote {
                word.append(next)
                if next == "\\", open == "\"", let escaped = scalars.popFirst() { word.append(escaped) } else if next == open { quote = nil }
                continue
            }
            switch next {
            case "\"", "'":
                quote = next
                word.append(next)
            case "\\":
                guard let escaped = scalars.popFirst() else { return nil }
                // A line that goes on in the next.
                if escaped == "\n" { word.append(" ") } else { word.append(next); word.append(escaped) }
            case "&":
                if takes("&") { end() } else if takes(">") { guard nowhere() else { return nil } } else { return nil }
            case ";", "\n": end()
            case "|":
                if takes("|") { end(); otherwise = true } else if scalars.first == "&" { return nil } else { cut() }
            case ">": guard nowhere() else { return nil }
            case "<", "(", ")", "`": return nil
            default: word.append(next)
            }
        }
        guard quote == nil else { return nil }
        end()
        return pieces
    }

    /// Does nothing that a row has to say: a wait, or words printed between two steps.
    private static func idles(_ line: String) -> Bool {
        guard let words = BrowserStepCommand.words(line), let first = words.first else { return false }
        return switch first {
        case "true", ":": words.count == 1
        case "echo": true
        case "sleep": words.count == 2 && words[1].wholeMatch(of: /[0-9.]{1,6}s?/) != nil
        default: false
        }
    }
    /// Only shortens what comes through it. One that names a file may read that instead, or write it.
    private static func filters(_ line: String) -> Bool {
        guard let words = BrowserStepCommand.words(line), let first = words.first else { return false }
        var rest = words.dropFirst()
        switch first {
        case "cat": return rest.isEmpty
        case "wc": return rest.allSatisfy { $0.wholeMatch(of: /-[lwcm]+/) != nil }
        case "sed": return rest.count == 2 && rest.first == "-n" && rest.last!.wholeMatch(of: /[0-9]+(,([0-9]+|\$))?p/) != nil
        case "head", "tail":
            while let next = rest.popFirst() {
                if next == "-n" || next == "-c" { guard rest.popFirst()?.wholeMatch(of: /[+\-]?[0-9]+/) != nil else { return false } }
                else if next.wholeMatch(of: /-[nc]?\+?[0-9]+/) == nil { return false }
            }
            return true
        case "grep", "egrep":
            var pattern = false
            while let next = rest.popFirst() {
                if next.wholeMatch(of: /-[EFGHPchilnoqsvwx]+/) != nil { continue }
                if next.wholeMatch(of: /-[EFGHPchilnoqsvwx]*[ABCm][0-9]*/) != nil {
                    if next.last?.isNumber != true { guard rest.popFirst()?.allSatisfy(\.isNumber) == true else { return false } }
                    continue
                }
                guard !pattern, !next.hasPrefix("-") else { return false }
                pattern = true
            }
            return pattern
        default: return false
        }
    }
}
