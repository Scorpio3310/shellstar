import Foundation

/// A length that stays with a thing, and doesn't make it another than the same one without it.
struct ContextLength: Equatable, Sendable {
    var characters: Int?
    static func == (_: Self, _: Self) -> Bool { true }
}

/// How long a text is for a model, roughly, without its tokenizer.
///
/// Four characters to a token holds for prose and most code, but a column of numbers, a log or a list of hashes takes three to four
/// times as much: ten kilobytes of measurements are ten thousand tokens. So each kind of character has a weight of its own, fitted
/// against Qwen3's tokenizer over code, prose, command output, tables, logs and hashes (28 December 2026): most came within a
/// tenth, `ls -l` a fifth too short and a file of bare hashes a fifth too long. Most local models' tokenizers take each digit for itself, as Qwen's does.
enum ContextMeasure {
    /// The length in characters of ordinary text that would take as many tokens (`ContextReport.charactersPerToken`).
    static func length(_ text: String) -> Int {
        var text = text
        return text.withUTF8(length)
    }

    private enum Kind: UInt8 { case none, letter, digit, space, mark, wide }
    /// The kinds of the bytes, by their value.
    private static let kinds: [Kind] = (0 ..< 256).map { byte in
        switch UInt8(byte) {
        case UInt8(ascii: "a") ... UInt8(ascii: "z"), UInt8(ascii: "A") ... UInt8(ascii: "Z"): .letter
        case UInt8(ascii: "0") ... UInt8(ascii: "9"): .digit
        case 9, 10, 13, 32: .space
        case 0x80...: .wide
        default: .mark
        }
    }

    /// In hundredths of a token: a letter 18, and 25 where so many follow each other that they are no word; a digit 100; blanks 33,
    /// however many; a mark 67; and 37 more for each character of a longer run where digits and letters mix, as in a hash. A single
    /// letter with an accent splits its word, 300; letters of another alphabet are 45 each, and signs that are words 100.
    private static func length(_ bytes: UnsafeBufferPointer<UInt8>) -> Int {
        kinds.withUnsafeBufferPointer { kinds in
            var sum = 0, index = 0, mixed = 0, letters = false, digits = false
            let count = bytes.count
            while index < count {
                let kind = kinds[Int(bytes[index])], start = index
                index += 1
                while index < count, kinds[Int(bytes[index])] == kind { index += 1 }
                let run = index - start
                switch kind {
                case .letter:
                    sum += run * (run > 24 ? 25 : 18)
                    (mixed, letters) = (mixed + run, true)
                case .digit:
                    sum += run * 100
                    (mixed, digits) = (mixed + run, true)
                case .space: sum += 33
                case .mark: sum += run * 67
                case .wide:
                    if run == 2 { sum += 300 } else {
                        for place in start ..< index {
                            switch bytes[place] {
                            case 0xC0 ..< 0xE0: sum += 45
                            case 0xE0 ..< 0xF0: sum += 100
                            case 0xF0...: sum += 200
                            default: break
                            }
                        }
                    }
                case .none: break
                }
                if kind != .letter && kind != .digit || index == count {
                    if letters, digits, mixed > 6 { sum += mixed * 37 }
                    (mixed, letters, digits) = (0, false, false)
                }
            }
            return (sum + 24) / 25
        }
    }
}
