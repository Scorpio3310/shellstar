import Foundation

// Folds Claude Code's `stream_event` lines into the reply they make, block by block, and says when a block and the
// reply are done. The order, from the Agent SDK's streaming docs: `message_start`, then for each block its
// `content_block_start` and deltas, the complete `assistant` message of that block, then its `content_block_stop`;
// `message_delta` and `message_stop` at the end. A cut stream (an interrupt, a dropped connection, a fallback to a
// request that does not stream) still ends with `message_stop`, but the open block's `content_block_stop` and the
// `message_delta` can be missing, and a tool call whose block was still open has an input that is not whole.

/// One block of a reply, as far as it has come.
struct ClaudeStreamPart: Sendable, Equatable {
    enum State: Sendable, Equatable {
        case streaming
        case complete
        /// The stream ended before the block did: a tool call whose input never became whole JSON.
        case incomplete
    }
    var index: Int
    /// The block as it stands: the text so far, or the tool call with its input once that is whole.
    var block: ClaudeStreamBlock
    /// A tool call's input as it streamed, whole or not.
    var json = ""
    var state = State.streaming
    /// The complete `assistant` message of this block came, and its content replaced what the deltas had made.
    var confirmed = false

    /// A tool call's input as far as it has streamed, with what is cut off at its end left out: enough to show the
    /// command or the file while the call is still being written. Scans the whole text, so call it to draw, not for
    /// each delta.
    var partialInput: ClaudeStreamJSON? {
        guard case .toolUse(let call) = block else { return nil }
        if confirmed || state == .complete { return call.input }
        return ClaudeStreamPartialJSON.value(json)
    }
}

/// A reply of the model's, as it streams.
struct ClaudeStreamReply: Sendable, Equatable {
    var id: String
    var model: String?
    /// In the order of their indexes.
    var parts: [ClaudeStreamPart] = []
    var stopReason: String?
    /// The request's tokens: the prompt from `message_start`, the output as `message_delta` adds it up.
    var usage: ClaudeStreamUsage?
    /// `message_stop` came, or the turn ended.
    var finished = false
    /// The reply ended before it was whole: a block was still open, or the turn ended without `message_stop`.
    var cut = false
}

/// What one line changed.
enum ClaudeStreamChange: Sendable, Equatable {
    case started(messageID: String)
    /// A block began or grew.
    case updated(messageID: String, index: Int)
    /// A block is done, complete or incomplete.
    case finishedPart(messageID: String, index: Int)
    case finished(messageID: String)
    /// An `assistant` message that no stream events came for: a subagent's, or any without `--include-partial-messages`.
    /// Its content is complete as it is.
    case whole(ClaudeStreamAssistant)
}

/// Builds the replies of the main conversation from the stream. A value type: the reader of a chat's lines keeps one.
struct ClaudeStreamAssembler: Sendable {
    /// The reply that streams, or the last one.
    private(set) var reply: ClaudeStreamReply?

    mutating func take(_ message: ClaudeStreamMessage) -> [ClaudeStreamChange] {
        switch message {
        case .streamEvent(let partial) where partial.parentToolUseID == nil:
            return take(partial.event)
        case .assistant(let assistant):
            return confirm(assistant)
        case .result:
            // A turn that ends with its reply still open was cut, as by an interrupt in Claude Code before 2.1.290.
            return finish(cut: true)
        default:
            return []
        }
    }

    private mutating func take(_ event: ClaudeStreamEvent) -> [ClaudeStreamChange] {
        switch event {
        case .messageStart(let id, let model, let usage):
            var changes = finish(cut: true)
            reply = ClaudeStreamReply(id: id, model: model, usage: usage)
            changes.append(.started(messageID: id))
            return changes
        case .blockStart(let index, let block):
            var changes = open()
            put(ClaudeStreamPart(index: index, block: block))
            changes.append(.updated(messageID: reply!.id, index: index))
            return changes
        case .blockDelta(let index, let delta):
            guard let empty = Self.empty(for: delta) else { return [] }
            var changes = open()
            if part(index) == nil { put(ClaudeStreamPart(index: index, block: empty)) }
            guard var part = part(index), part.state == .streaming, !part.confirmed else { return changes }
            switch (part.block, delta) {
            case (.text(let text), .text(let more)): part.block = .text(text + more)
            case (.thinking(let text, let signature), .thinking(let more)): part.block = .thinking(text + more, signature: signature)
            case (.thinking(let text, _), .signature(let signature)): part.block = .thinking(text, signature: signature)
            case (.toolUse, .inputJSON(let more)): part.json += more
            default: return changes
            }
            put(part)
            changes.append(.updated(messageID: reply!.id, index: index))
            return changes
        case .blockStop(let index):
            guard var part = part(index), part.state == .streaming else { return [] }
            Self.close(&part, cut: false)
            put(part)
            return [.finishedPart(messageID: reply!.id, index: index)]
        case .messageDelta(let stopReason, let usage):
            guard reply != nil, reply?.finished == false else { return [] }
            reply!.stopReason = stopReason ?? reply!.stopReason
            reply!.usage = (reply!.usage ?? ClaudeStreamUsage()).updated(with: usage)
            return []
        case .messageStop:
            return finish(cut: false)
        case .ping, .error, .unknown:
            return []
        }
    }

    /// The complete message of a block replaces what its deltas made. It comes before the block's `content_block_stop`
    /// and has the reply's id; one of another id has no stream to fold into.
    private mutating func confirm(_ assistant: ClaudeStreamAssistant) -> [ClaudeStreamChange] {
        guard var reply, assistant.parentToolUseID == nil, !assistant.messageID.isEmpty, assistant.messageID == reply.id else {
            return [.whole(assistant)]
        }
        var changes: [ClaudeStreamChange] = []
        for block in assistant.content {
            let index: Int
            if case .toolUse(let call) = block,
               let found = reply.parts.firstIndex(where: { if case .toolUse(let open) = $0.block { open.id == call.id } else { false } }) {
                index = found
            } else if let found = reply.parts.lastIndex(where: { $0.block.kind == block.kind && !$0.confirmed })
                        ?? reply.parts.lastIndex(where: { $0.block.kind == block.kind }) {
                index = found
            } else {
                reply.parts.append(ClaudeStreamPart(index: (reply.parts.map(\.index).max() ?? -1) + 1, block: block,
                                                    state: reply.finished ? .complete : .streaming))
                index = reply.parts.count - 1
            }
            reply.parts[index].block = block
            reply.parts[index].confirmed = true
            // A block the stream had already given up on is whole after all.
            if reply.parts[index].state == .incomplete { reply.parts[index].state = .complete }
            changes.append(.updated(messageID: reply.id, index: reply.parts[index].index))
        }
        self.reply = reply
        return changes
    }

    /// Ends the open reply: each open block is done, and a tool call's input that is not whole JSON is incomplete.
    private mutating func finish(cut: Bool) -> [ClaudeStreamChange] {
        guard var reply, !reply.finished else { return [] }
        var changes: [ClaudeStreamChange] = []
        for position in reply.parts.indices where reply.parts[position].state == .streaming {
            Self.close(&reply.parts[position], cut: true)
            changes.append(.finishedPart(messageID: reply.id, index: reply.parts[position].index))
        }
        reply.finished = true
        reply.cut = cut || reply.parts.contains { $0.state == .incomplete }
        self.reply = reply
        changes.append(.finished(messageID: reply.id))
        return changes
    }

    /// A reply to put a block into, when a block comes without `message_start`.
    private mutating func open() -> [ClaudeStreamChange] {
        guard reply == nil || reply!.finished else { return [] }
        reply = ClaudeStreamReply(id: "")
        return [.started(messageID: "")]
    }

    private func part(_ index: Int) -> ClaudeStreamPart? { reply?.parts.first { $0.index == index } }

    private mutating func put(_ part: ClaudeStreamPart) {
        if let position = reply!.parts.firstIndex(where: { $0.index == part.index }) {
            reply!.parts[position] = part
        } else {
            reply!.parts.append(part)
            reply!.parts.sort { $0.index < $1.index }
        }
    }

    /// A block for a delta that came without its `content_block_start`, or nil for a delta this file does not know.
    private static func empty(for delta: ClaudeStreamDelta) -> ClaudeStreamBlock? {
        switch delta {
        case .text: .text("")
        case .thinking, .signature: .thinking("", signature: "")
        case .inputJSON: .toolUse(ClaudeStreamToolUse(id: "", name: "", input: .object([:])))
        case .unknown: nil
        }
    }

    /// Ends a block. A tool call's input becomes the JSON it streamed; JSON that is not whole leaves the call
    /// incomplete. `cut` is for a block that `content_block_stop` never ended: a tool call's input then counts as
    /// incomplete even when it parses, unless its complete message came.
    private static func close(_ part: inout ClaudeStreamPart, cut: Bool) {
        guard case .toolUse(var call) = part.block, !part.confirmed else {
            part.state = .complete
            return
        }
        if cut {
            part.state = .incomplete
        } else if part.json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // A call without arguments streams no JSON, or an empty piece: its input is the start's, `{}`.
            part.state = .complete
        } else if let input = ClaudeStreamJSON.parse(part.json), case .object = input {
            call.input = input
            part.block = .toolUse(call)
            part.state = .complete
        } else {
            part.state = .incomplete
        }
    }
}

/// The value a JSON text holds as far as it has streamed. Text cut inside a string ends the string there; a key
/// without its value, a half-written number or word, and a trailing comma are left out; open objects and arrays are
/// closed. Nil when nothing of a value has come yet.
enum ClaudeStreamPartialJSON {
    static func value(_ text: String) -> ClaudeStreamJSON? {
        if let whole = ClaudeStreamJSON.parse(text) { return whole }
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\")
        var bytes = Array(text.utf8)
        var closers: [UInt8] = [], inString = false, escaped = false
        /// Places to cut the text, with the closers each needs: before each comma, and after each `{` or `[`.
        var cuts: [(length: Int, closers: [UInt8])] = []
        for (position, byte) in bytes.enumerated() {
            if inString {
                if escaped { escaped = false } else if byte == backslash { escaped = true } else if byte == quote { inString = false }
                continue
            }
            switch byte {
            case quote: inString = true
            case UInt8(ascii: "{"): closers.append(UInt8(ascii: "}")); cuts.append((position + 1, closers))
            case UInt8(ascii: "["): closers.append(UInt8(ascii: "]")); cuts.append((position + 1, closers))
            case UInt8(ascii: "}"), UInt8(ascii: "]"): if !closers.isEmpty { closers.removeLast() }
            case UInt8(ascii: ","): cuts.append((position, closers))
            default: break
            }
        }
        if inString {
            // An escape cut in half goes: a lone backslash, or `\u` with fewer than four hex digits.
            if escaped {
                bytes.removeLast()
            } else if let slash = bytes.suffix(6).lastIndex(of: backslash), bytes.count - slash <= 5,
                      bytes.count > slash + 1, bytes[slash + 1] == UInt8(ascii: "u") {
                bytes.removeSubrange(slash...)
            }
            bytes.append(quote)
        }
        if let value = parse(bytes + closers.reversed()) { return value }
        for cut in cuts.reversed() {
            if let value = parse(Array(bytes[..<cut.length]) + cut.closers.reversed()) { return value }
        }
        return nil
    }

    private static func parse(_ bytes: [UInt8]) -> ClaudeStreamJSON? {
        try? JSONDecoder().decode(ClaudeStreamJSON.self, from: ChatJSON.mended(Data(bytes)))
    }
}
