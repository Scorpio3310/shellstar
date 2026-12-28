import Foundation

// Quiet checks on what local models get wrong, run on the events as they come (see ChatSessionController's `take`):
// a tool call written as text instead of made, output that repeats itself, and the
// model's own tokens (`<think>`, harmony's `<|channel|>`) left in its words. Each finding is said once a turn, as a
// note in the conversation with what helps, and nothing is stopped: the person decides.

/// One kind of finding.
enum ChatCheck: String, CaseIterable, Sendable {
    case toolAsText = "tool-as-text"
    case repeating
    case leaked

    /// The note in the conversation.
    func note(_ detail: String = "") -> ChatNote {
        switch self {
        case .toolAsText:
            // The reply itself is folded into a row that says it wrote a tool call as text (`ChatCallAsText`).
            return ChatNote(level: .warning, text: "Nothing ran: the engine may not parse this model’s tool calls. "
                + "Try another model, or a lower temperature.")
        case .repeating:
            return ChatNote(level: .warning, text: "The reply is repeating itself. "
                + "Stop the turn; a lower temperature or a repetition penalty in the engine’s settings helps.")
        case .leaked:
            return ChatNote(level: .info, text: "The reply shows the model’s own tokens\(detail): the engine doesn’t parse this "
                + "model’s format. A newer engine, or the model’s own chat template, usually fixes it.")
        }
    }

    // MARK: The checks

    /// Tags and tokens that start a tool call in one model's format or another's, written as text.
    static let callMarks = ["<tool_call>", "</tool_call>", "<function=", "<function_calls>", "<invoke name=", "<|tool_call_begin|>",
                            "<|tool_calls_section_begin|>", "<｜tool▁calls▁begin｜>", "<｜tool▁call▁begin｜>", "[TOOL_CALLS]",
                            "<|python_tag|>", "<|call|>", "to=functions.", "<tool_use>", "<|tool_call|>"]
    /// The model's own tokens, which an engine that parses its format never shows.
    static let tokens = ["<think>", "</think>", "<thinking>", "</thinking>", "◁think▷", "◁/think▷", "<|channel|>", "<|message|>",
                         "<|start|>", "<|end|>", "<|im_start|>", "<|im_end|>", "<|eot_id|>", "<|endoftext|>", "<|start_header_id|>",
                         "<|end_of_text|>", "<end_of_turn>", "<start_of_turn>"]

    /// The text outside its code, fenced blocks and inline spans: what a model shows as code is meant as code.
    static func prose(_ text: String) -> String {
        var kept: [Substring] = [], fenced = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); continue }
            if !fenced { kept.append(line) }
        }
        return kept.joined(separator: "\n").replacingOccurrences(of: "`[^`\n]*`", with: "", options: .regularExpression)
    }

    /// A reply that is a tool call in words: one of the marks outside code, or nothing but a JSON object with a name and
    /// its arguments, fenced or not.
    static func toolAsText(_ text: String) -> Bool {
        let outside = prose(text)
        if callMarks.contains(where: { outside.contains($0) }) { return true }
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```") {
            body = body.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
                .joined(separator: "\n").replacingOccurrences(of: "```", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard body.hasPrefix("{") || body.hasPrefix("[{") else { return false }
        return body.range(of: #"^\[?\{\s*"(name|tool|function)"\s*:\s*"[^"]+"\s*,\s*"(arguments|parameters|input|args)"\s*:"#,
                          options: .regularExpression) != nil
    }

    /// The first of the model's own tokens in its words, outside code. Nil when there is none.
    static func leaked(_ text: String) -> String? {
        let outside = prose(text)
        return tokens.first { outside.contains($0) }
    }

    /// Whether the end of a reply goes round in a loop: one line of some length six times or more in a row, or a stretch
    /// of 800 characters that is one phrase over and over (a numbered list, whose lines differ in a digit, is not).
    static func repeats(_ text: String) -> Bool {
        let tail = String(text.suffix(4000))
        var run = 0, previous = ""
        for line in tail.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 8, Set(trimmed).count > 3 else { run = 0; previous = ""; continue }
            run = trimmed == previous ? run + 1 : 1
            previous = trimmed
            if run >= 6 { return true }
        }
        let bytes = Array(text.utf8.suffix(800))
        guard bytes.count == 800 else { return false }
        for period in 16 ... 200 {
            var same = 0
            for index in period ..< bytes.count where bytes[index] == bytes[index - period] { same += 1 }
            if Double(same) / Double(bytes.count - period) >= 0.99, Set(bytes.suffix(period)).count > 3 { return true }
        }
        return false
    }

}

/// What the checks have said in a run, so that each says its finding once a turn, and where they last looked. The same call
/// again and again is not among them: the strip over the composer says that, and once (`StuckWatch`).
struct ChatChecks {
    private var said = Set<String>()
    /// The length of each text item when it was last looked at, so that a long reply is looked at every 1,500 characters.
    private var looked: [String: Int] = [:]

    /// The notes to add after `event`, with the ids they go under, for the turn the transcript has open or had last.
    mutating func notes(after event: ChatEvent, in transcript: ChatTranscript) -> [(id: String, note: ChatNote)] {
        // What an agent writes isn't the reply: it stands on the agent's own page, and said here it would be of the wrong words.
        if case .child = event { return [] }
        guard let turn = transcript.openTurn ?? transcript.turns.last else { return [] }
        var found: [(ChatCheck, String)] = []
        switch event {
        case .textDelta(let id, _):
            guard case .assistant(let text)? = transcript.item(id)?.content, text.text.utf8.count >= (looked[id] ?? 0) + 1500 else { break }
            looked[id] = text.text.utf8.count
            found += Self.text(text.text)
        case .text(let id, _):
            guard case .assistant(let text)? = transcript.item(id)?.content else { break }
            found += Self.text(text.text)
        case .turnEnded:
            // The turn's last words, after which no call came: a call in them was never made.
            let last = turn.items.last { item in
                guard item.parent == nil else { return false }
                switch item.content { case .assistant, .tool: return true; default: return false }
            }
            if case .assistant(let text)? = last?.content {
                if ChatCheck.toolAsText(text.text) { found.append((.toolAsText, "")) }
                found += Self.text(text.text)
            }
        default:
            break
        }
        var notes: [(String, ChatNote)] = []
        for (check, detail) in found where said.insert(turn.id + "\u{0}" + check.rawValue).inserted {
            notes.append(("shellstar-check-\(check.rawValue)-\(turn.id)", check.note(detail)))
        }
        return notes
    }

    private static func text(_ text: String) -> [(ChatCheck, String)] {
        var found: [(ChatCheck, String)] = []
        if let token = ChatCheck.leaked(text) { found.append((.leaked, " (\(token))")) }
        if ChatCheck.repeats(text) { found.append((.repeating, "")) }
        return found
    }
}
