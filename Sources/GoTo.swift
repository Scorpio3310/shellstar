import AppKit
import Observation

// ⌘K, Go To…: what is found for a few letters, in which order, and what going there does. The panel that shows it is
// GoToPanel.swift.
//
// The order can be said in a sentence: how well the name fits, then projects, open chats, commands and earlier chats, then the
// newest first. It learns nothing and guesses nothing. Going somewhere starts nothing: no harness, no engine, no model.

// MARK: - Words

/// What is looked for in: a name, and what stands beside it. Folded once, as it comes in, so that a letter costs no more than
/// looking: upper and lower case and accents make no difference.
struct GoToWords: Equatable, Sendable {
    private(set) var name: [UInt8] = []
    private(set) var beside: [UInt8] = []

    init() {}
    init(name: String, beside: [String]) {
        self.name = Self.folded(name)
        self.beside = Self.folded(beside.filter { !$0.isEmpty }.joined(separator: " \u{1} "))
    }
    /// One line in small letters without accents. "…" at the end of a command's name isn't typed by anybody.
    static func folded(_ text: String) -> [UInt8] {
        var text = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        if text.contains(where: \.isWhitespace) { text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        while text.hasSuffix("…") { text.removeLast() }
        return Array(text.utf8)
    }

    /// Where a word is: at the beginning of one, inside one, or nowhere.
    private enum Place { case begins, inside }
    private static func place(_ word: [UInt8], in text: [UInt8]) -> Place? {
        guard !word.isEmpty, word.count <= text.count else { return nil }
        return text.withUnsafeBytes { text in
            word.withUnsafeBytes { word -> Place? in
                guard let base = text.baseAddress, let sought = word.baseAddress else { return nil }
                var at = 0, found: Place?
                while at + word.count <= text.count, let hit = memmem(base + at, text.count - at, sought, word.count) {
                    let place = UnsafeRawPointer(hit) - base
                    if place == 0 || !letter(text[place - 1]) || !letter(text[place]) { return .begins }
                    found = .inside
                    at = place + 1
                }
                return found
            }
        }
    }
    /// A letter or a digit, or a part of one that isn't of the first 128.
    private static func letter(_ byte: UInt8) -> Bool {
        (48 ... 57).contains(byte) || (97 ... 122).contains(byte) || byte >= 128
    }

    /// How well it fits, 1 the best. Nil when one of the words is nowhere.
    func fit(_ asked: GoToQuestion) -> Int? {
        if name == asked.whole { return 1 }
        if name.starts(with: asked.whole) { return 2 }
        var fit = 3
        for word in asked.words {
            switch Self.place(word, in: name) {
            case .begins: break
            case .inside: fit = max(fit, 4)
            case nil:
                guard Self.place(word, in: beside) != nil else { return nil }
                fit = 5
            }
        }
        return fit
    }
}

/// What was typed, taken apart at the spaces.
struct GoToQuestion: Equatable, Sendable {
    let whole: [UInt8]
    let words: [[UInt8]]
    /// Nil when nothing was typed.
    init?(_ typed: String) {
        whole = GoToWords.folded(typed)
        // Nobody looks for more, and a page that was pasted would be looked for in everything.
        words = whole.split(separator: 0x20).prefix(16).map(Array.init)
        if words.isEmpty { return nil }
    }
}
