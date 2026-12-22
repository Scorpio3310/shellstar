import Foundation

// How fast a model writes at this moment, counted by the app itself from what streams into a chat, for every engine that
// doesn't say it while a reply comes in: Ollama, LM Studio, mlx-lm, vLLM and any other server. It is an estimate and says
// so wherever it shows ("≈ 24 tok/s"). An engine's own figure stands over it, and once a reply is over the harness's
// count of its tokens over the time it took. `ChatTurnMeter` feeds it with the events of its chat.

/// About how many tokens a text holds, counted as its pieces come and wherever they are cut. By its words, digits, signs
/// and line breaks, not by its length: code has fewer letters to a token than prose, and Chinese hardly more than one.
/// The weights fit the tokenizers of three families of local models, on prose, on code in eight languages and on JSON,
/// each within a tenth. A language that those models know less well takes more tokens than this says (Slovenian a third
/// more), which is what `TokenScale` is for.
struct TokenCount: Equatable, Sendable {
    private(set) var tokens = 0.0
    private enum Kind { case none, letter, digit, sign, space, line }
    private var last = Kind.none
    /// Letters of the word that is being written.
    private var length = 0

    init(_ text: String = "") { add(text) }

    /// Adds a piece, and says about how many tokens came with it.
    @discardableResult mutating func add(_ text: String) -> Double {
        let before = tokens
        for scalar in text.unicodeScalars {
            let kind: Kind
            switch scalar.value {
            case 0x41 ... 0x5A, 0x61 ... 0x7A: kind = .letter
            case 0x30 ... 0x39: kind = .digit
            case 0x0A, 0x0D: kind = .line
            case 0x20, 0x09, 0xA0: kind = .space
            case ..<0x80: kind = .sign
            // Scripts that write without spaces between their words: kana, Chinese characters, Hangul and Thai.
            case 0x3040 ... 0x30FF, 0x3400 ... 0x9FFF, 0xAC00 ... 0xD7A3, 0xF900 ... 0xFAFF, 0x0E00 ... 0x0EFF, 0x20000 ... 0x3FFFF:
                tokens += 0.6
                last = .none
                continue
            default: kind = scalar.properties.isAlphabetic ? .letter : .sign
            }
            switch kind {
            case .letter:
                length = last == .letter ? length + 1 : 1
                if length == 1 { tokens += 0.95 } else if length > 6 { tokens += 0.45 }
                // A letter with an accent mostly breaks its word apart.
                if 0x80 ..< 0x370 ~= scalar.value { tokens += 1 }
            case .digit: tokens += 1.1
            case .sign: tokens += 0.45
            case .line: if last != .line { tokens += 1.8 }
            case .space, .none: break
            }
            last = kind
        }
        return tokens - before
    }
}

/// What came of a reply, counted two ways: by its text, and by its pieces.
struct WrittenCount: Equatable, Sendable {
    /// About how many tokens, by the text (see `TokenCount`).
    var text = 0.0
    /// The pieces it came in. Most servers send each token as they write it, and where the harness hands each on this is
    /// the true count.
    var pieces = 0.0
    /// The part of `text` that came in pieces too large for a token, which are left out of `pieces`: a call's whole input,
    /// a paragraph at once.
    var large = 0.0

    static func piece(_ text: Double) -> WrittenCount { text > 8 ? WrittenCount(text: text, large: text) : WrittenCount(text: text, pieces: 1) }
    static func + (a: WrittenCount, b: WrittenCount) -> WrittenCount {
        WrittenCount(text: a.text + b.text, pieces: a.pieces + b.pieces, large: a.large + b.large)
    }
    static func += (a: inout WrittenCount, b: WrittenCount) { a = a + b }

    /// Whether the pieces are most likely a token each, by how much text is in one. Of a server that sends two or three at
    /// once, and of a harness that gathers them, each holds more: 1.6 and up, once there are fifty, where single tokens stay
    /// under 1.3 in ninety-nine texts of a hundred. A few pieces say it less well.
    var single: Bool { pieces >= 6 && large < text / 4 && 0.5 ... 1.3 + 2 / pieces ~= (text - large) / pieces }
}

/// How the app's count of a model's tokens stands to the model's own, by the last replies whose tokens the harness told.
struct TokenScale: Equatable, Sendable {
    /// Tokens for each one that `TokenCount` found, of the last five replies.
    private(set) var texts: [Double] = []
    /// Tokens for each piece, of the last five that came in small ones.
    private(set) var pieces: [Double] = []

    /// What a count comes to, where `whole` is the reply as far as it has come: by its pieces where each is a token, and
    /// otherwise by its text. Both are set right by what earlier replies came to.
    func tokens(_ count: WrittenCount, of whole: WrittenCount) -> Double {
        let text = Self.middle(texts) ?? 1
        return single(whole) ? count.pieces * (Self.middle(pieces) ?? 1) + count.large * text : count.text * text
    }
    /// Whether each piece of the reply counts as a token.
    func single(_ whole: WrittenCount) -> Bool {
        Self.middle(pieces).map { Self.one ~= $0 && whole.large < whole.text / 4 } ?? whole.single
    }

    /// Takes a reply that came whole, with the tokens its harness told.
    mutating func learn(_ tokens: Int, from count: WrittenCount) {
        let told = Double(tokens)
        // A short one says little. One far off is a reply of which not everything came, as where a harness keeps the
        // thinking to itself; so is one whose pieces look like a token each and are too few.
        guard tokens >= 40, count.text > 0, 0.6 ... 1.7 ~= told / count.text,
              !count.single || (told - count.large) / count.pieces <= Self.one.upperBound else { return }
        texts = (texts + [told / count.text]).suffix(5)
        if count.pieces > 0, count.large < count.text / 4 { pieces = (pieces + [(told - count.large) / count.pieces]).suffix(5) }
    }

    /// So many tokens to a piece are one, but for the few that never show, as the one that ends a reply.
    private static let one = 0.9 ... 1.25
    private static func middle(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
}

/// The scales of the models that wrote since the app started, by harness and model: a harness hands on what it gets in
/// its own way. Kept in memory alone.
@MainActor final class TokenScales {
    static let shared = TokenScales()
    private var scales: [String: TokenScale] = [:]
    subscript(harness: String, model: String) -> TokenScale {
        get { scales[harness + "\u{0}" + model] ?? TokenScale() }
        set { scales[harness + "\u{0}" + model] = newValue }
    }
}

/// How fast a reply comes in, over its last seconds. What came at one moment was written since the moment before, so the
/// speed is what came after the first of them until the last, over the time between the two: right for a token at a time
/// and for a harness that holds words back and sends a line or a paragraph at once.
struct WritingPace: Equatable, Sendable {
    /// What came within a quarter of a second: words held back come in several pieces close together.
    private struct Arrival: Equatable, Sendable {
        var began: Date
        var last: Date
        var count: WrittenCount
    }
    private var arrivals: [Arrival] = []
    static let together = 0.25
    /// The seconds looked at, and how many a slow model or a harness that sends few pieces may take to have enough.
    static let window = 5.0, most = 15.0
    /// A wait this long, and three times as long as any before it, is no writing: the model reads, or a tool runs.
    static let pause = 2.0

    mutating func add(_ count: WrittenCount, at now: Date) {
        guard let last = arrivals.last else { return arrivals = [Arrival(began: now, last: now, count: count)] }
        // The clock was set back.
        guard now >= last.last else { return arrivals = [Arrival(began: now, last: now, count: count)] }
        if now.timeIntervalSince(last.began) < Self.together {
            arrivals[arrivals.count - 1].last = now
            arrivals[arrivals.count - 1].count += count
            return
        }
        // Of the first few it isn't known yet whether the harness holds words back.
        if now.timeIntervalSince(last.last) > (arrivals.count < 3 ? max(6, longest) : longest) { arrivals = [] }
        arrivals.append(Arrival(began: now, last: now, count: count))
        while arrivals.count > 4, case let rest = now.timeIntervalSince(arrivals[1].last), rest >= Self.window,
              rest >= Self.most || arrivals.dropFirst(2).reduce(0, { $0 + $1.count.text }) >= 20 { arrivals.removeFirst() }
    }

    /// The request is over, or a tool runs: what comes next is another's.
    mutating func rest() { if !arrivals.isEmpty { arrivals = [] } }

    /// The speed at `now` of a reply that has come as far as `whole`. Nil while too little has come to say one, and once
    /// nothing comes any more.
    func speed(at now: Date, of whole: WrittenCount, by scale: TokenScale) -> Double? {
        guard arrivals.count >= 4, let first = arrivals.first, let last = arrivals.last,
              case let span = last.last.timeIntervalSince(first.last), span >= 1, now.timeIntervalSince(last.last) <= longest else { return nil }
        let count = scale.tokens(arrivals.dropFirst().reduce(WrittenCount()) { $0 + $1.count }, of: whole)
        // A fast model has said enough after a second. Of a few words the text says less well how many tokens they are.
        return count >= (span < 2 ? 40 : scale.single(whole) ? 6 : 12) ? count / span : nil
    }

    /// How long nothing may come while the model still writes.
    private var longest: TimeInterval {
        let waits = zip(arrivals, arrivals.dropFirst()).map { $1.last.timeIntervalSince($0.last) }
        return max(Self.pause, min(Self.most, 3 * (waits.max() ?? 0)))
    }
}
