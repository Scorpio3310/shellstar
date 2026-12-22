import Foundation

/// The extra words a project starts its harness with.
///
/// `omlx-cli launch` has a few options of its own and hands everything after `--` to the harness
/// unchanged. A line of options is split into words the way a shell splits one, by blanks, quotes
/// and backslashes, and that is all of a shell there is: no variable is filled in, no pattern is
/// matched and nothing is run. A word that is one of oMLX's own options for this harness goes before
/// `--`, every other word after it.
struct LaunchOptions: Equatable, Sendable {
    /// For oMLX itself, before `--`.
    var launcher: [String] = []
    /// For the harness, after `--`.
    var harness: [String] = []
    var isEmpty: Bool { launcher.isEmpty && harness.isEmpty }

    /// Why a line is not taken, in words for whoever typed it.
    struct Fault: Error, Equatable {
        let text: String
    }

    /// The longest line that is kept, and the most words it may come to.
    static let longest = 2000, most = 64
    /// The profiles OpenClaw's tools come in, as oMLX takes them.
    static let profiles = ["minimal", "coding", "messaging", "full"]
    /// What the launcher sets itself, and what does not belong in a settings file.
    static let reserved = [
        "--model": "The model is chosen on the project's page.",
        "--api-key": "oMLX's key comes from its own settings and is not kept here.",
    ]
    /// oMLX's own options that mean something for one harness: those that stand alone, and those
    /// that take a value. For any other harness the same word is just a word of that harness.
    static func own(_ tool: String) -> (switches: Set<String>, valued: Set<String>) {
        switch tool {
        case "claude": (["--cross-session"], ["--opus", "--sonnet", "--haiku"])
        case "openclaw": ([], ["--tools-profile"])
        default: ([], [])
        }
    }

    /// One line, as it is kept: no line breaks or tabs, no blanks around it.
    static func tidy(_ text: String) -> String {
        String(text.map { $0.isNewline || $0 == "\t" ? " " : $0 }).trimmingCharacters(in: .whitespaces)
    }
    /// Whether a line can be kept and shown at all. Whether it can be read is for `read` to say.
    static func plain(_ text: String) -> Bool { printable(text) && text.count <= longest }

    /// Splits a line into words. Blanks separate them, single quotes keep everything as it is, double
    /// quotes keep everything but `\"` and `\\`, and outside quotes a backslash takes the next
    /// character as it is. `~` alone or before a slash, at the start of a word and not quoted, is the
    /// home folder: a path is the one thing people type here that a shell would have changed.
    static func words(_ text: String, home: String = home) throws -> [String] {
        guard text.count <= longest else { throw Fault(text: "Too long. \(longest) characters at most.") }
        guard text.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Fault(text: "There is a character in it that cannot be shown.")
        }
        var result: [String] = [], word = "", begun = false, tilde = false
        var quote: Character?
        let characters = Array(text)
        var index = 0
        func finish() {
            guard begun else { return }
            if tilde, word == "~" || word.hasPrefix("~/") { word = home + word.dropFirst() }
            result.append(word)
            word = ""
            begun = false
            tilde = false
        }
        while index < characters.count {
            let character = characters[index]
            if let closing = quote {
                if character == closing { quote = nil }
                else if closing == "\"", character == "\\", index + 1 < characters.count,
                        ["\"", "\\"].contains(characters[index + 1]) {
                    word.append(characters[index + 1])
                    index += 1
                } else { word.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
                begun = true
            } else if character == "\\" {
                guard index + 1 < characters.count else { throw Fault(text: "It ends with a backslash that has nothing after it.") }
                word.append(characters[index + 1])
                index += 1
                begun = true
            } else if character == " " {
                finish()
            } else {
                if !begun && character == "~" { tilde = true }
                word.append(character)
                begun = true
            }
            index += 1
        }
        guard quote == nil else { throw Fault(text: "A quote is opened and not closed.") }
        finish()
        guard result.count <= most else { throw Fault(text: "Too many words. \(most) at most.") }
        return result
    }

    /// Reads a line for one harness: which of its words are oMLX's own, and which are the harness's.
    /// After a `--` of the person's own every word is the harness's, as oMLX reads it too.
    static func read(_ text: String, for tool: String = Harness.standard, home: String = home) throws -> LaunchOptions {
        let all = try words(text, home: home), own = own(tool)
        var options = LaunchOptions(), index = 0, forwarded = false
        while index < all.count {
            let word = all[index]
            index += 1
            if forwarded { options.harness.append(word); continue }
            if word == "--" { forwarded = true; continue }
            var name = word, attached: String?
            if word.hasPrefix("--"), let cut = word.firstIndex(of: "=") {
                name = String(word[..<cut])
                attached = String(word[word.index(after: cut)...])
            }
            if let why = reserved[name] { throw Fault(text: "\(name) cannot be set here. \(why)") }
            if own.switches.contains(name) {
                guard attached == nil else { throw Fault(text: "\(name) takes no value.") }
                options.launcher.append(name)
            } else if own.valued.contains(name) {
                var value = attached
                if value == nil, index < all.count {
                    value = all[index]
                    index += 1
                }
                guard let value, !value.isEmpty, !value.hasPrefix("-") else { throw Fault(text: "\(name) needs a value after it.") }
                if name == "--tools-profile", !profiles.contains(value) {
                    throw Fault(text: "--tools-profile is one of \(profiles.dropLast().joined(separator: ", ")) and \(profiles.last ?? "").")
                }
                options.launcher += [name, value]
            } else {
                options.harness.append(word)
            }
        }
        return options
    }

    /// What follows `omlx-cli` when a chat starts with these options. `words` are the launcher's own
    /// for the harness: the ones that go on with an earlier conversation.
    func command(tool: String, model: String, words: [String] = []) -> [String] {
        let rest = words + harness
        return ["launch", tool, "--model", model] + launcher + (rest.isEmpty ? [] : ["--"] + rest)
    }

    /// What oMLX's own options change that the words themselves do not say. Nil when there is nothing to add.
    var advice: String? {
        var notes: [String] = []
        if launcher.contains("--cross-session") {
            notes.append("--cross-session lets other Claude Code sessions reach this one. For that, oMLX lets Claude Code send "
                         + "telemetry and feature-flag requests to Anthropic, which it otherwise keeps off.")
        }
        if launcher.contains(where: { ["--opus", "--sonnet", "--haiku"].contains($0) }) {
            notes.append("A tier model set here is not counted in the context window the project shows.")
        }
        return notes.isEmpty ? nil : notes.joined(separator: " ")
    }

    /// A word as it would be typed in a shell, for showing a command line. Nothing is run from this.
    static func quoted(_ word: String) -> String {
        let safe = !word.isEmpty && word.unicodeScalars.allSatisfy {
            ("a" ... "z").contains($0) || ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || "_@%+=:,./-".unicodeScalars.contains($0)
        }
        return safe ? word : "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
