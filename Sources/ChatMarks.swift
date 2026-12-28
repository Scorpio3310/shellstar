import Foundation
import Synchronization

/// Characters that do not show, or that change how the ones around them show, drawn as marks: in what a card asks about,
/// in the rows of the tools, and in an address that is asked about. A command can hold characters that turn the
/// direction of the text, so that it reads as another command than the one that runs; escape characters, which a
/// terminal acts on; and spaces of no width, or of another kind than the one a shell knows.
enum ChatMarks {
    /// The text with a mark for each: `‹U+202E›`. Line breaks and tabs stay as they are, and so does an emoji made of more
    /// than one.
    static func shown(_ text: String) -> String { replaced(text) { "‹U+" + hex($0) + "›" } }

    /// The same for JSON, where the way to write such a character is its escape. It stays JSON, and says the same.
    static func escaped(_ json: String) -> String {
        replaced(json) { scalar in String(scalar).utf16.map { "\\u" + padded(String($0, radix: 16)) }.joined() }
    }

    /// Without what hides words in a text or turns their order: letters of a flag that stand in none, which show nothing and
    /// which a model reads, and the marks that make a line read backwards. What people write with stays: joined emoji, and the
    /// marks of Arabic and Hebrew.
    static func bared(_ text: String) -> String {
        let hiding: [ClosedRange<UInt32>] = [0xE0000 ... 0xE007F, 0x202A ... 0x202E, 0x2066 ... 0x2069]
        return replaced(text) { scalar in hiding.contains { $0.contains(scalar.value) } ? "" : String(scalar) }
    }

    /// Whether the text has any.
    static func hidden(_ text: String) -> Bool {
        var eye = Eye()
        return text.unicodeScalars.contains { eye.misses($0) }
    }

    private static func replaced(_ text: String, _ mark: (Unicode.Scalar) -> String) -> String {
        guard hidden(text) else { return text }
        var out = "", eye = Eye()
        for scalar in text.unicodeScalars {
            if eye.misses(scalar) { out += mark(scalar) } else { out.unicodeScalars.append(scalar) }
        }
        return out
    }

    /// Goes over a text, and says of each character whether it does not show as itself where it stands.
    private struct Eye {
        private var before: Unicode.Scalar?
        /// How many letters of a flag came one after another: a flag has six and their end, and more would be a text that
        /// does not show.
        private var letters = 0

        mutating func misses(_ scalar: Unicode.Scalar) -> Bool {
            defer { before = scalar }
            if (0xE0020 ... 0xE007F).contains(scalar.value) {
                if letters == 0, before?.value != 0x1F3F4 { letters = 7 }
                letters += 1
                return letters > 7
            }
            letters = 0
            switch scalar.value {
            case 0x09, 0x0A, 0x20 ... 0x7E: return false
            // What joins the parts of an emoji, and the look of the one before it.
            case 0x200D, 0xFE0F: if let before, ChatMarks.emoji(before) { return false }
            // Blanks that have a letter's kind, and the empty pattern of Braille.
            case 0x115F, 0x1160, 0x3164, 0xFFA0, 0x2800: return true
            default: break
            }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator: return true
            default: return scalar.properties.isDefaultIgnorableCodePoint
            }
        }
    }
    private static func emoji(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value > 0x7F && scalar.properties.isEmoji || scalar.value == 0xFE0F
    }
    private static func hex(_ scalar: Unicode.Scalar) -> String { padded(String(scalar.value, radix: 16, uppercase: true)) }
    private static func padded(_ digits: String) -> String { String(repeating: "0", count: max(0, 4 - digits.count)) + digits }

    /// What the card says about the marks in a text that has some, by the first of them.
    static func note(_ shown: String) -> String? {
        shown.firstMatch(of: /‹U\+[0-9A-F]{4,6}›/).map { "Marks such as \($0.output) stand for characters that don’t show." }
    }
}

/// Whether a command looks as if it holds a key, a token or a password as it is written. An answer that is remembered
/// writes the command down: Claude Code in the project's `.claude/settings.local.json`, which may be in the repository,
/// Codex in its rules for every project. A variable's name in place of the value (`$TOKEN`) keeps nothing.
enum ChatSecrets {
    /// The last texts looked through: a card asks about the same few each time it is drawn.
    private static let last = Mutex<[(text: String, held: Bool)]>([])

    static func held(in text: String) -> Bool {
        if let known = last.withLock({ $0.first { $0.text == text }?.held }) { return known }
        let all = NSRange(text.startIndex..., in: text)
        let held = patterns.contains { $0.firstMatch(in: text, range: all) != nil }
        last.withLock { $0 = [(text, held)] + $0.prefix(7) }
        return held
    }

    /// A value written out: not a variable, a command's output, or a word that says to put one there.
    private static let value = #"["']?(?!["']?(?:\$|`|<|\*{2,}|x{3,}|your[-_]))[^\s"'&;|)]{4,}"#
    private static let name = #"(?:token(?!s)|secret|passw(?:or)?d|passphrase|_pwd|api[-_]?key|access[-_]?key|private[-_]?key|client[-_]?secret|credentials?|auth[-_]?key)"#
    /// A command can be long, and the model writes it: nothing here goes over the same text again and again. What comes
    /// before a name begins at a character that no name has, and is as long as names are.
    private static let patterns: [NSRegularExpression] = [
        // GITHUB_TOKEN=…, --password …, "api_key": "…", ?access_token=…, --set auth.password=…, /:_authToken=…
        #"(?i)(?:^|[\s"'`?&;:/(\[{,|])[a-z0-9_.-]{0,60}"# + name + #"(?:_[a-z0-9_]{0,40})?["']?\s{0,8}[=:]\s{0,8}"# + value,
        #"(?i)(?:^|\s)--?[a-z0-9-]{0,40}"# + name + #"\s{1,8}(?!-)"# + value,
        // Authorization: Bearer …, X-Api-Key: …, Cookie: …
        #"(?i)\b(?:proxy-)?authorization["']?\s{0,8}[:=]\s{0,8}["']?(?:(?:bearer|basic|token)\s{1,8}|(?!(?:bearer|basic|token)\s))"# + value,
        #"(?i)\b(?:x-[a-z0-9-]{0,40}(?:key|token|auth)|cookie|set-cookie)["']?\s{0,8}:\s{0,8}"# + value,
        // curl -u name:password, https://name:password@host
        #"(?:^|\s)(?:-u|--user|--proxy-user)[\s=]{0,8}["']?(?!\d+:)[^\s"':]{1,200}:"# + value,
        #"://[^\s/"'@:]{0,200}:(?!\$)[^\s/"'@]{1,400}@"#,
        // Keys by the look their makers gave them.
        #"\b(?:sk|pk|rk)[-_][A-Za-z0-9_-]{12}|\bgh[pousr]_[A-Za-z0-9]{20}|\bgithub_pat_[A-Za-z0-9_]{20}|\bglpat-[A-Za-z0-9_-]{16}"#,
        #"\bxox[abeoprs]-[A-Za-z0-9-]{10}|\b(?:AKIA|ASIA)[0-9A-Z]{16}\b|\bAIza[0-9A-Za-z_-]{30}|\b(?:npm|hf|dop_v1|shpat)_[A-Za-z0-9]{20}"#,
        #"\beyJ[A-Za-z0-9_-]{8,200}\.eyJ|-----BEGIN [A-Z ]{0,40}PRIVATE KEY"#,
    ].map { try! NSRegularExpression(pattern: $0) }
}
