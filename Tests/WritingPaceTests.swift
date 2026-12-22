import Foundation
import Synchronization

// How fast a model writes, counted by the app from what streams (`WritingPace`, `ChatTurnMeter`). The texts of
// Tests/Fixtures/writing are cut into the tokens that two families of models make of them, so the true speed is known;
// each harness's engine is given them in its own protocol, and the time in which they come is made up.

/// A text and the pieces a server sends it in, a token each.
private struct Written {
    struct Piece { var text: String; var tokens: Int }
    let pieces: [Piece]
    var tokens: Int { pieces.reduce(0) { $0 + $1.tokens } }

    init(_ pieces: [Piece]) { self.pieces = pieces }
    /// `name` is prose, code, slovenian or reply; `model` is qwen or muse. In written.json "4 2/3" is a piece of four
    /// characters, one token, and one of two characters that took three.
    init(_ name: String, _ model: String = "qwen") throws {
        struct Cuts: Decodable { var tokens: Int; var cuts: String }
        struct Entry: Decodable { var text: String; var qwen: Cuts; var muse: Cuts }
        let all = try JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/writing/written.json")))
        guard let entry = all[name] else { throw ChatEngineError.unsupported("no text " + name) }
        let scalars = Array(entry.text.unicodeScalars)
        var at = 0
        pieces = (model == "muse" ? entry.muse : entry.qwen).cuts.split(separator: " ").map { cut in
            let parts = cut.split(separator: "/"), length = Int(parts[0]) ?? 0
            defer { at += length }
            var text = String.UnicodeScalarView()
            text.append(contentsOf: scalars[at ..< min(scalars.count, at + length)])
            return Piece(text: String(text), tokens: parts.count > 1 ? Int(parts[1]) ?? 1 : 1)
        }
    }
    /// The same text in larger pieces, for a harness that holds words back until `whole` says that they go.
    func held(until whole: (_ held: String, _ pieces: Int) -> Bool) -> Written {
        var result: [Piece] = [], held = Piece(text: "", tokens: 0), count = 0
        for piece in pieces {
            held = Piece(text: held.text + piece.text, tokens: held.tokens + piece.tokens)
            count += 1
            if whole(held.text, count) { result.append(held); held = Piece(text: "", tokens: 0); count = 0 }
        }
        return Written(result + (held.text.isEmpty ? [] : [held]))
    }
    func prefix(_ count: Int) -> Written { Written(Array(pieces.prefix(count))) }
}

/// One request of a turn: what the model writes, and the tokens its server counts for it.
private struct Request {
    var thinking = Written([])
    var text = Written([])
    /// A tool call's input, as JSON.
    var call: Written?
    /// What nobody sees of a reply: its end, and what stands around a call.
    var unseen = 1
    var tokens: Int { thinking.tokens + text.tokens + (call?.tokens ?? 0) + unseen }
}

private func json(_ text: String) -> String {
    (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
}

/// Claude Code as the checks play it: it takes what the engine writes and says what it is given.
private func claudeSays(_ lines: [String]) async throws -> [ChatEvent] {
    let (output, more) = AsyncStream.makeStream(of: ChatPipe.Output.self)
    let engine = ClaudeStreamEngine(patience: .seconds(5), grace: .seconds(5)) { _, _ in
        ClaudeStreamLink(output: output, send: { _ in true }, interrupt: { true }, stop: { more.yield(.ended(0)); more.finish() })
    }
    let events = Mutex<[ChatEvent]>([])
    let reading = Task.detached { for await event in engine.events { events.withLock { $0.append(event) } } }
    try await engine.start(ChatStart(folder: "/p", model: "x", permission: .ask))
    try await engine.send(ChatUserMessage(text: "Go"))
    for line in lines { more.yield(.line(Data(line.utf8))) }
    for _ in 0 ..< 1000 where !events.withLock({ $0.contains { if case .turnEnded = $0 { true } else { false } } }) { try await Task.sleep(for: .milliseconds(5)) }
    await engine.stop()
    await reading.value
    return events.withLock { $0 }
}

/// The turn as each harness hands it on: the lines its program writes, read by the app's own engine.
private enum Speaker: String, CaseIterable {
    case claude, codex, opencode, pi
    /// Whether a call's input comes as it is written, and whether the harness tells a reply's tokens.
    var streamsCalls: Bool { self == .claude || self == .pi }
    var tells: Bool { self != .opencode }

    func events(_ requests: [Request]) async throws -> [ChatEvent] {
        switch self {
        case .claude: try await claude(requests)
        case .codex: try await codex(requests)
        case .opencode: try await opencode(requests)
        case .pi: try await pi(requests)
        }
    }

    private func claude(_ requests: [Request]) async throws -> [ChatEvent] {
        var lines = [#"{"type":"system","subtype":"init","cwd":"/p","session_id":"s","tools":[],"model":"x","permissionMode":"default","capabilities":[]}"#]
        func event(_ inner: String) { lines.append(#"{"type":"stream_event","event":\#(inner),"parent_tool_use_id":null,"session_id":"s","uuid":"e\#(lines.count)"}"#) }
        for (number, request) in requests.enumerated() {
            event(#"{"type":"message_start","message":{"id":"m\#(number)","type":"message","role":"assistant","model":"x","content":[],"stop_reason":null,"usage":{"input_tokens":4000,"output_tokens":1}}}"#)
            var index = 0
            func block(_ start: String, _ delta: String, _ written: Written) {
                event(#"{"type":"content_block_start","index":\#(index),"content_block":\#(start)}"#)
                for piece in written.pieces { event(#"{"type":"content_block_delta","index":\#(index),"delta":{"type":"\#(delta)_delta","\#(delta == "input_json" ? "partial_json" : delta)":\#(json(piece.text))}}"#) }
                event(#"{"type":"content_block_stop","index":\#(index)}"#)
                index += 1
            }
            if !request.thinking.pieces.isEmpty { block(#"{"type":"thinking","thinking":"","signature":""}"#, "thinking", request.thinking) }
            if !request.text.pieces.isEmpty { block(#"{"type":"text","text":""}"#, "text", request.text) }
            if let call = request.call { block(#"{"type":"tool_use","id":"t\#(number)","name":"Bash","input":{}}"#, "input_json", call) }
            event(#"{"type":"message_delta","delta":{"stop_reason":"\#(request.call == nil ? "end_turn" : "tool_use")"},"usage":{"output_tokens":\#(request.tokens)}}"#)
            event(#"{"type":"message_stop"}"#)
            if request.call != nil {
                lines.append(#"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t\#(number)","content":"done"}]},"parent_tool_use_id":null,"session_id":"s","uuid":"r\#(number)"}"#)
            }
        }
        let all = requests.reduce(0) { $0 + $1.tokens }
        lines.append(#"{"type":"result","subtype":"success","is_error":false,"num_turns":1,"result":"","stop_reason":"end_turn","session_id":"s","usage":{"input_tokens":4000,"output_tokens":\#(all)},"uuid":"end"}"#)
        return try await claudeSays(lines)
    }

    private func codex(_ requests: [Request]) async throws -> [ChatEvent] {
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10", turn = "turn-1"
        var steps: [CodexScript.Step] = try CodexScript.handshake()
        func say(_ method: String, _ more: String) { steps.append(.server(#"{"method":"\#(method)","params":{"threadId":"\#(thread)","turnId":"\#(turn)",\#(more)}}"#)) }
        steps.append(.app(#"{"id":3,"method":"turn/start","params":{}}"#))
        steps.append(.server(#"{"id":3,"result":{"turn":{"id":"\#(turn)","items":[],"status":"inProgress","error":null}}}"#))
        steps.append(.server(#"{"method":"turn/started","params":{"threadId":"\#(thread)","turn":{"id":"\#(turn)","items":[],"status":"inProgress","error":null}}}"#))
        for (number, request) in requests.enumerated() {
            for piece in request.thinking.pieces { say("item/reasoning/textDelta", #""itemId":"r\#(number)","delta":\#(json(piece.text)),"contentIndex":0"#) }
            for piece in request.text.pieces { say("item/agentMessage/delta", #""itemId":"m\#(number)","delta":\#(json(piece.text))"#) }
            func command(_ status: String, _ more: String) -> String {
                #""item":{"type":"commandExecution","id":"c\#(number)","command":"make","cwd":"/p","status":"\#(status)","commandActions":[],"aggregatedOutput":\#(more)}"#
            }
            if request.call != nil { say("item/started", command("inProgress", "null")) }
            say("thread/tokenUsage/updated", #""tokenUsage":{"total":{"totalTokens":9000,"inputTokens":8000,"cachedInputTokens":0,"outputTokens":1000,"reasoningOutputTokens":0},"last":{"totalTokens":\#(4000 + request.tokens),"inputTokens":4000,"cachedInputTokens":0,"outputTokens":\#(request.tokens),"reasoningOutputTokens":0},"modelContextWindow":32768}"#)
            if request.call != nil { say("item/completed", command("completed", "\"done\"")) }
        }
        steps.append(.server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":{"id":"\#(turn)","items":[],"status":"completed","error":null}}}"#))
        let script = CodexScript(steps)
        let engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
        let watch = CodexWatch(engine, model: "x")
        try await engine.start(ChatStart(folder: "/p", model: "x", permission: .auto, resume: nil))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.turns.last?.stop != nil }
        let events = watch.events
        await engine.stop()
        return events
    }

    private func opencode(_ requests: [Request]) async throws -> [ChatEvent] {
        var steps: [AcpScript.Step] = [
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("opencode"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Go"}]}}"#),
        ]
        func update(_ inner: String) { steps.append(.agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{\#(inner)}}}"#)) }
        for (number, request) in requests.enumerated() {
            for piece in request.thinking.pieces { update(#""sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":\#(json(piece.text))}"#) }
            for piece in request.text.pieces { update(#""sessionUpdate":"agent_message_chunk","content":{"type":"text","text":\#(json(piece.text))}"#) }
            if request.call != nil {
                update(#""sessionUpdate":"tool_call","toolCallId":"c\#(number)","title":"bash","kind":"execute","status":"pending","rawInput":{}"#)
                update(#""sessionUpdate":"tool_call_update","toolCallId":"c\#(number)","title":"make","kind":"execute","status":"in_progress","rawInput":{"command":"make"}"#)
                update(#""sessionUpdate":"tool_call_update","toolCallId":"c\#(number)","status":"completed","content":[{"type":"content","content":{"type":"text","text":"done"}}]"#)
            }
            update(#""sessionUpdate":"usage_update","used":\#(4000 + request.tokens),"size":32768"#)
        }
        steps.append(.agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#))
        let script = AcpScript(steps)
        let engine = AcpEngine(harness: "opencode") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.turns.last?.stop != nil }
        let events = watch.events
        await engine.stop()
        return events
    }

    private func pi(_ requests: [Request]) async throws -> [ChatEvent] {
        let state = #"{"id":"made-req-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"demo","provider":"shellstar","input":["text"],"contextWindow":32768},"thinkingLevel":"medium","sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5e","sessionFile":"/nowhere/s.jsonl"}}"#
        var steps: [PiScript.Step] = [
            .app(#"{"id":"made-req-1","type":"get_state"}"#), .pi(state),
            .app(#"{"id":"made-req-2","type":"get_available_thinking_levels"}"#),
            .pi(#"{"id":"made-req-2","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["medium"]}}"#),
            .app(#"{"id":"made-req-3","type":"get_available_models"}"#),
            .pi(#"{"id":"made-req-3","type":"response","command":"get_available_models","success":true,"data":{"models":[{"provider":"shellstar","id":"demo","name":"Demo"}]}}"#),
            .app(#"{"id":"made-req-4","type":"get_commands"}"#), .pi(#"{"id":"made-req-4","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"shellstar-mode","source":"extension"}]}}"#),
            .app(#"{"id":"made-req-5","message":"Go","type":"prompt"}"#),
            .pi(#"{"id":"made-req-5","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
            .pi(#"{"type":"agent_start"}"#), .pi(#"{"type":"message_end","message":{"role":"user","content":"Go"}}"#),
        ]
        func update(_ inner: String) { steps.append(.pi(#"{"type":"message_update","assistantMessageEvent":{\#(inner)}}"#)) }
        for (number, request) in requests.enumerated() {
            steps.append(.pi(#"{"type":"message_start","message":{"role":"assistant","content":[]}}"#))
            var index = 0, content: [String] = []
            for (kind, written) in [("thinking", request.thinking), ("text", request.text)] where !written.pieces.isEmpty {
                let whole = json(written.pieces.map(\.text).joined())
                update(#""type":"\#(kind)_start","contentIndex":\#(index)"#)
                for piece in written.pieces { update(#""type":"\#(kind)_delta","contentIndex":\#(index),"delta":\#(json(piece.text))"#) }
                update(#""type":"\#(kind)_end","contentIndex":\#(index),"content":\#(whole)"#)
                content.append(#"{"type":"\#(kind)","\#(kind)":\#(whole)}"#)
                index += 1
            }
            if let call = request.call {
                update(#""type":"toolcall_start","contentIndex":\#(index),"id":"c\#(number)","toolName":"bash""#)
                for piece in call.pieces { update(#""type":"toolcall_delta","contentIndex":\#(index),"delta":\#(json(piece.text))"#) }
                update(#""type":"toolcall_end","contentIndex":\#(index),"toolCall":{"type":"toolCall","id":"c\#(number)","name":"bash","arguments":{"command":"make"}}"#)
                content.append(#"{"type":"toolCall","id":"c\#(number)","name":"bash","arguments":{"command":"make"}}"#)
            }
            steps.append(.pi(#"{"type":"message_end","message":{"role":"assistant","content":[\#(content.joined(separator: ","))],"stopReason":"\#(request.call == nil ? "stop" : "toolUse")","usage":{"input":4000,"output":\#(request.tokens),"cacheRead":0,"cacheWrite":0,"totalTokens":\#(4000 + request.tokens)}}}"#))
            if request.call != nil {
                steps.append(.pi(#"{"type":"tool_execution_start","toolCallId":"c\#(number)","toolName":"bash","args":{"command":"make"}}"#))
                steps.append(.pi(#"{"type":"tool_execution_end","toolCallId":"c\#(number)","toolName":"bash","result":{"content":[{"type":"text","text":"done"}]},"isError":false}"#))
            }
        }
        steps.append(.pi(#"{"type":"agent_settled","aborted":false}"#))
        let script = PiScript(steps)
        let engine = PiRpcEngine(messages: "made", extensionFile: "/x/pi-chat.js", grace: .seconds(5)) { _, _ in script.connection }
        let watch = PiWatch(engine, folder: "/p")
        try await engine.start(ChatStart(folder: "/p", model: "demo", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait(.seconds(5)) { $0.turns.last?.stop != nil }
        let events = watch.events
        await engine.stop()
        return events
    }
}

/// What a look at the meter found, once a second.
private struct Look {
    var at: Double
    /// Whether the model writes, by the made-up time, and has for the last seconds.
    var writing: Bool
    var counted: ChatTurnMeter.Counted?
}

/// Plays a chat's events to its meter in made-up time: the model reads for `reads` seconds, writes `rate` tokens a second,
/// and a tool runs for `runs` seconds. Looks each second, as the window does.
@MainActor private final class Player {
    let meter: ChatTurnMeter
    var looks: [Look] = []
    private(set) var clock = 0.0
    private var next = 1.0
    private var transcript = ChatTranscript(session: ChatSession(harness: "x", folder: "/p", model: "x", permission: .ask))
    static let start = Date(timeIntervalSince1970: 1_000_000)
    /// How long the model has written without a rest.
    private var since: Double?

    init(_ meter: ChatTurnMeter) { self.meter = meter }

    func pass(_ seconds: Double, writing: Bool = false) {
        clock += seconds
        if !writing { since = nil }
        while next <= clock + 1e-9 {
            meter.look(at: Self.start.addingTimeInterval(next))
            looks.append(Look(at: next, writing: since.map { next - $0 >= 4 } ?? false, counted: meter.counted))
            next += 1
        }
        if writing, since == nil { since = clock }
    }
    func take(_ event: ChatEvent) {
        transcript.apply(event)
        meter.take(event, turn: transcript.openTurn?.id, at: Self.start.addingTimeInterval(clock))
    }

    /// The events of `requests` as an engine made them: each piece comes when its tokens are written.
    func play(_ events: [ChatEvent], _ requests: [Request], streamsCalls: Bool, rate: Double, reads: Double = 3, runs: Double = 6) {
        var pieces: [(tokens: Int, first: Bool)] = [], calls: [(tokens: Int, first: Bool)] = []
        for request in requests {
            let shown = request.thinking.pieces + request.text.pieces, call = request.call?.pieces ?? []
            pieces += (shown + (streamsCalls ? call : [])).enumerated().map { ($1.tokens, $0 == 0) }
            if request.call != nil, !streamsCalls { calls.append((call.reduce(0) { $0 + $1.tokens }, shown.isEmpty)) }
        }
        var begun: Set<String> = []
        for event in events {
            switch event {
            // A call begins with its name, right before its input.
            case .toolStarted where streamsCalls && pieces.first?.first == true:
                pieces[0].first = false
                pass(reads)
            case .textDelta, .thinkingDelta, .toolInputDelta:
                guard !pieces.isEmpty else { return }
                let piece = pieces.removeFirst()
                if piece.first { pass(reads) }
                pass(Double(piece.tokens) / rate, writing: true)
            case .toolStarted(let id, _, _, _) where !streamsCalls && begun.insert(id).inserted:
                guard !calls.isEmpty else { return }
                let call = calls.removeFirst()
                if call.first { pass(reads) }
                pass(Double(call.tokens) / rate, writing: true)
            case .toolFinished: pass(runs)
            default: break
            }
            take(event)
        }
    }

    /// The figures while the model wrote, as parts of the true speed.
    func shares(_ rate: Double) -> [Double] { looks.filter(\.writing).compactMap { look in look.counted.flatMap { $0.now ? $0.speed.generation / rate : nil } } }
    func missed() -> Int { looks.filter { $0.writing && $0.counted?.now != true }.count }
}

private extension [Double] {
    /// "97% to 103%"
    var words: String { isEmpty ? "nothing" : "\(Int((self.min()! * 100).rounded()))% to \(Int((self.max()! * 100).rounded()))%" }
    func within(_ part: Double) -> Bool { !isEmpty && allSatisfy { abs($0 - 1) <= part } }
}

extension Tests {
    /// SHELLSTAR_TEST_ONLY=writing runs these alone.
    @MainActor static func writingPace() async throws {
        try writingCount()
        try await writingHarnesses()
        try await writingTools()
        try writingLumps()
        try writingSpeeds()
        try writingEnds()
        try writingAlone()
        try writingScale()
        writingLine()
    }

    /// A player with a meter of its own.
    @MainActor private static func made(_ harness: String = "claude", scales: TokenScales? = nil) -> Player {
        let meter = ChatTurnMeter(scales: scales ?? TokenScales())
        meter.writer = (harness, "x")
        return Player(meter)
    }
    /// One reply, its pieces as they are, through the meter alone.
    @MainActor private static func reply(_ player: Player, _ written: Written, rate: Double, told: Int?, id: String = "t", reads: Double = 3) {
        player.take(.turnStarted(id: id))
        player.pass(reads)
        for piece in written.pieces {
            player.pass(Double(piece.tokens) / rate, writing: true)
            player.take(.textDelta(id: "m" + id, piece.text))
        }
        if let told { player.take(.usage(ChatUsage(input: 4000, output: told))) }
        player.take(.turnEnded(.endTurn, usage: nil))
    }

    // MARK: Tokens in a text

    @MainActor private static func writingCount() throws {
        // What the text alone says, against what each family of models makes of it. Slovenian takes a third more than it says.
        for (name, room) in [("prose", 0.06), ("code", 0.08), ("reply", 0.08), ("slovenian", 0.3)] {
            for model in ["qwen", "muse"] {
                let written = try Written(name, model), whole = TokenCount(written.pieces.map(\.text).joined()).tokens
                var cut = TokenCount()
                for piece in written.pieces { cut.add(piece.text) }
                let share = whole / Double(written.tokens)
                check(abs(share - 1) <= room && abs(cut.tokens - whole) < 0.001,
                      "The tokens of a text, by its words and signs, wherever it is cut: \(name) for \(model), \(Int(whole)) of \(written.tokens)")
            }
        }
        check(TokenCount("").tokens == 0 && abs(TokenCount("我建议先写入临时文件").tokens - 6) < 0.001 && TokenCount("hello").tokens < TokenCount("internationalization").tokens,
              "Nothing holds none, a script without spaces goes by its characters, and a long word is several")
    }

    // MARK: Each harness

    @MainActor private static func writingHarnesses() async throws {
        for speaker in Speaker.allCases {
            for (name, model) in [("prose", "qwen"), ("code", "muse"), ("slovenian", "qwen")] {
                let request = Request(thinking: try Written("prose", model).prefix(120), text: try Written(name, model))
                let events = try await speaker.events([request])
                let pieces = events.filter { if case .toolOutputDelta = $0 { false } else { $0.piece } }.count
                let player = made(speaker.rawValue)
                player.play(events, [request], streamsCalls: speaker.streamsCalls, rate: 24)
                let shares = player.shares(24), figures = player.meter.figures.values.first
                check(pieces == request.thinking.pieces.count + request.text.pieces.count && shares.within(0.04) && player.missed() == 0,
                      "\(speaker.rawValue), \(name): each piece is handed on, and the speed while the model writes is the true one within 4%: \(shares.words), \(player.missed()) looks without")
                check(player.meter.counted == nil && figures?.about == !speaker.tells && player.meter.newest?.about == !speaker.tells
                      && abs((figures?.generation ?? 0) / 24 - 1) <= 0.04 && figures?.speed == (speaker.tells ? "24 tok/s" : "≈ 24 tok/s"),
                      "\(speaker.rawValue), \(name): once it is over the reply's own speed stands there, \(speaker.tells ? "measured" : "marked as an estimate where the harness tells no tokens"): \(figures?.speed ?? "-")")
            }
        }
    }

    /// A turn that thinks and calls a tool, one that only calls, and then the answer.
    @MainActor private static func writingTools() async throws {
        let input = Written(try Written("code").prefix(160).pieces.map { .init(text: json($0.text).dropFirst().dropLast().description, tokens: $0.tokens) })
        let requests = [Request(thinking: try Written("prose").prefix(200), call: input, unseen: 14), Request(call: input, unseen: 14), Request(text: try Written("reply"))]
        for speaker in Speaker.allCases {
            let player = made(speaker.rawValue)
            let events = try await speaker.events(requests)
            player.play(events, requests, streamsCalls: speaker.streamsCalls, rate: 20, reads: 5)
            let shares = player.looks.compactMap { look in look.counted.flatMap { $0.now ? $0.speed.generation / 20 : nil } }
            check(events.filter { if case .toolFinished = $0 { true } else { false } }.count == 2 && shares.within(0.1),
                  "\(speaker.rawValue): over tools, prompts and a call that nobody sees being written, no figure is off by more than 10%: \(shares.words)")
            // The tool runs for 6 seconds and the prompt is read for 5: by the third second nothing says that it writes.
            let spoken = player.looks.map { $0.counted?.now == true }
            var rests = 0, longest = 0
            for (look, now) in zip(player.looks, spoken) where look.counted != nil { rests = now ? 0 : rests + 1; longest = max(longest, rests) }
            check(longest >= 8 && player.looks.contains { $0.counted?.now == false && $0.counted?.speed.about == true },
                  "\(speaker.rawValue): while a tool runs and a prompt is read the figure is not of this moment, and stays as what it was: \(longest) looks")
            let figures = player.meter.figures.values.first
            check(abs((figures?.generation ?? 0) / 20 - 1) <= 0.1 && figures?.about == !speaker.tells,
                  "\(speaker.rawValue): the turn's own speed leaves out the call that came whole, which took no time that was seen: \(figures?.speed ?? "-")")
        }
        // A tool that is quick and a prompt that the cache holds: their second and a half is no writing either.
        for speaker in [Speaker.claude, .codex] {
            let player = made(speaker.rawValue), quick = (0 ..< 4).map { _ in Request(text: Written(Array(requests[0].thinking.pieces.prefix(100))), call: speaker == .claude ? input.prefix(60) : input.prefix(4), unseen: 14) }
            player.play(try await speaker.events(quick), quick, streamsCalls: speaker.streamsCalls, rate: 20, reads: 1, runs: 0.5)
            let shares = player.looks.compactMap { look in look.counted.flatMap { $0.now ? $0.speed.generation / 20 : nil } }
            check(shares.count > 8 && shares.within(0.12), "\(speaker.rawValue): a quick tool and a short prompt don't make the figure lower: \(shares.words)")
        }
        // A turn that only calls tools: nothing where the call comes whole, and its input where that streams.
        for speaker in Speaker.allCases {
            let player = made(speaker.rawValue), calls = Array(requests[1 ... 1])
            player.play(try await speaker.events(calls), calls, streamsCalls: speaker.streamsCalls, rate: 20)
            let shares = player.shares(20)
            check(speaker.streamsCalls ? shares.within(0.05) : shares.isEmpty && player.looks.allSatisfy { $0.counted == nil },
                  "\(speaker.rawValue): a turn that only calls a tool has \(speaker.streamsCalls ? "the speed its input is written at" : "no figure while nothing of it shows"): \(shares.words)")
        }
    }

    // MARK: Words held back

    @MainActor private static func writingLumps() throws {
        let ways: [(String, (String, Int) -> Bool)] = [
            ("two tokens at once", { $1 == 2 }), ("a word at a time", { held, _ in held.dropFirst().contains(" ") || held.hasSuffix("\n") }),
            ("a line at a time", { held, _ in held.contains("\n") || held.contains(". ") }), ("forty tokens at once", { $1 == 40 }),
        ]
        for (way, whole) in ways {
            for (name, first) in [("prose", 0.17), ("code", 0.17), ("slovenian", 0.33)] {
                let scales = TokenScales(), text = try Written(name), held = text.held(until: whole)
                let before = made(scales: scales), after = made(scales: scales)
                reply(before, held, rate: 24, told: text.tokens + 1)
                reply(after, held, rate: 24, told: text.tokens + 1)
                let shares = (before.shares(24), after.shares(24))
                check(shares.0.within(first) && shares.1.within(0.14),
                      "\(way), \(name): right within \(Int(first * 100))%, and within 14% once a reply's tokens were told: \(shares.0.words), then \(shares.1.words)")
            }
        }
        // Held back for longer than anybody can tell from a rest: nothing, rather than a guess.
        let slow = made(), text = try Written("prose").held { $1 == 40 }
        reply(slow, text, rate: 4, told: nil)
        check(slow.looks.allSatisfy { $0.counted == nil }, "A harness that says something every ten seconds has no figure")
        // What came late comes at once: a burst is no speed.
        let burst = made(), pieces = try Written("prose").pieces
        burst.take(.turnStarted(id: "t"))
        burst.pass(2)
        for (index, piece) in pieces.enumerated() {
            // Held for three seconds in the middle, then sixty tokens in a tenth of a second.
            burst.pass(index == 120 ? 3 : 120 ..< 180 ~= index ? 0.002 : 0.05, writing: true)
            burst.take(.textDelta(id: "m", piece.text))
        }
        let highest = burst.looks.compactMap(\.counted?.speed.generation).max() ?? 0
        check(highest > 15 && highest < 26, "Words that were held back and come in a burst don't make the figure jump: at most \(Int(highest)) of 20")
    }

    // MARK: Fast, slow, stopped

    @MainActor private static func writingSpeeds() throws {
        let long = Written(try Written("prose").pieces + Written("code").pieces + Written("slovenian").pieces)
        for (rate, text) in [(200.0, "≈ 200 tok/s"), (80, "≈ 80 tok/s"), (7, "≈ 7 tok/s"), (2, "≈ 2.0 tok/s"), (0.6, "≈ 0.6 tok/s")] {
            let player = made(), written = rate < 1 ? long.prefix(60) : long
            reply(player, written, rate: rate, told: nil)
            let shares = player.looks.compactMap { look in look.counted.flatMap { $0.now ? $0.speed.generation / rate : nil } }
            let last = player.looks.last { $0.counted?.now == true }?.counted?.speed.text
            check(shares.within(0.05) && last == text, "\(rate) tokens a second: \(shares.words), \(last ?? "-")")
            let shown = player.looks.first { $0.counted != nil }?.at ?? 0
            check(shown <= 3 + max(3, 9 / rate), "And it shows \(shown - 3) seconds after the first word")
        }
        // The figure stands still while the speed does, and follows when it changes, as when another chat asks the same model.
        let player = made()
        player.take(.turnStarted(id: "t"))
        for (index, piece) in long.pieces.enumerated() {
            player.pass((index % 2 == 0 ? 0.9 : 1.1) / (index < 400 ? 40 : 20), writing: true)
            player.take(.textDelta(id: "m", piece.text))
        }
        let shown = player.looks.compactMap { look in look.counted.map { (look.at, $0.speed.text) } }
        check(Set(shown.filter { $0.0 < 10 }.map(\.1)).count == 1 && shown.first { $0.0 >= 16 }?.1 == "≈ 20 tok/s",
              "One steady speed is one figure, and half of it shows within six seconds: \(shown.prefix(18).map(\.1))")
    }

    @MainActor private static func writingEnds() throws {
        let text = try Written("prose")
        /// A reply under way for `count` tokens, at 20 a second.
        func begun(_ count: Int, told: Bool = false) -> Player {
            let player = made()
            player.take(.turnStarted(id: "t"))
            player.pass(2)
            for piece in text.pieces.prefix(count) {
                player.pass(0.05, writing: true)
                player.take(.textDelta(id: "m", piece.text))
            }
            return player
        }
        for (words, event) in [("stopped", ChatEvent.turnEnded(.cancelled, usage: nil)), ("failed", .turnEnded(.error("Connection error."), usage: nil)), ("gone with its program", .ended(error: "exit 1"))] {
            let player = begun(200)
            check(player.meter.counted?.now == true, "It writes")
            player.take(event)
            check(player.meter.counted == nil && player.meter.figures["t"]?.speed == "≈ 20 tok/s" && player.meter.newest?.text == "≈ 20 tok/s"
                  && player.meter.figures["t"]?.detail.contains("wrote about 200 tokens at ≈ 20 tok/s") == true,
                  "A turn that was \(words) has the speed it wrote at until then, as an estimate: \(player.meter.figures["t"]?.detail ?? "-")")
            player.pass(3)
            check(player.meter.counted == nil, "And nothing says that it still writes")
        }
        // Stopped, Claude Code tells the token its request began with, and nothing of the two hundred after it.
        let begunWith = begun(200)
        begunWith.take(.turnEnded(.cancelled, usage: ChatUsage(input: 4000, output: 1)))
        check(begunWith.meter.figures["t"]?.speed == "≈ 20 tok/s" && begunWith.meter.figures["t"]?.output == 200,
              "A stopped turn whose tokens were not all told has the app's count: \(begunWith.meter.figures["t"]?.detail ?? "-")")
        let short = begun(12)
        short.take(.turnEnded(.endTurn, usage: ChatUsage(input: 4000, output: 13)))
        check(short.looks.allSatisfy { $0.counted == nil } && short.meter.newest == nil, "A reply of a few words has no speed")
        // A pause without a word, as when the engine stops for something else.
        let paused = begun(200)
        paused.pass(1)
        check(paused.meter.counted?.now == true, "A second without a word is a second without a word")
        paused.pass(3)
        check(paused.meter.counted?.now == false && paused.meter.counted?.speed.text == "≈ 20 tok/s", "After more than two seconds of nothing it doesn't write now")
        // A server that holds a call's input back until it is whole: the piece counts as what is in it.
        let whole = begun(100), input = Written(Array(text.pieces.dropFirst(100).prefix(40)))
        for part in [input.pieces.prefix(20), input.pieces.dropFirst(20)] {
            whole.pass(1, writing: true)
            whole.take(.toolInputDelta(id: "c", part.map(\.text).joined()))
        }
        whole.pass(1, writing: true)
        check(whole.looks.suffix(2).allSatisfy { $0.counted.map { $0.now && abs($0.speed.generation / 20 - 1) <= 0.1 } == true },
              "A call's input that comes in two parts has its tokens counted, not its parts: \(whole.looks.suffix(2).map { $0.counted?.speed.text ?? "-" })")
        // The person is asked, and the answer comes a minute later.
        let asked = begun(200)
        asked.pass(60)
        asked.take(.approvalResolved(id: "a", .chosen(.once)))
        asked.take(.textDelta(id: "m2", "Now"))
        asked.pass(1)
        check(asked.meter.counted?.now == false, "The wait for the person is no writing")
    }

    /// Two chats on one model, a subagent, and nobody drawing anything for a word.
    @MainActor private static func writingAlone() throws {
        let scales = TokenScales(), fast = made(scales: scales), slow = made(scales: scales), text = try Written("prose")
        for (player, rate) in [(fast, 30.0), (slow, 12)] {
            player.take(.turnStarted(id: "t"))
            for piece in text.pieces.prefix(Int(rate * 10)) { player.pass(1 / rate, writing: true); player.take(.textDelta(id: "m", piece.text)) }
        }
        check(fast.meter.counted?.speed.text == "≈ 30 tok/s" && slow.meter.counted?.speed.text == "≈ 12 tok/s",
              "Two chats on one model each say their own: \(fast.meter.counted?.speed.text ?? "-"), \(slow.meter.counted?.speed.text ?? "-")")
        let told = Shared(0)
        withObservationTracking { _ = fast.meter.counted } onChange: { told.update { $0 += 1 } }
        for piece in text.pieces.prefix(300) { fast.take(.child(of: "task", .textDelta(id: "s", piece.text))) }
        for _ in 0 ..< 30 { fast.pass(1.0 / 30, writing: true); fast.take(.textDelta(id: "m", " so")) }
        check(told.get() == 0 && fast.meter.counted?.speed.text == "≈ 30 tok/s", "What a subagent writes is not counted with it, and what comes at one speed has nothing drawn again")
        for _ in 0 ..< 400 { fast.take(.textDelta(id: "m", " so")) }
        check(told.get() == 0, "Nor do four hundred words, until the window looks")
    }

    // MARK: Learning

    @MainActor private static func writingScale() throws {
        let text = try Written("slovenian").held { $1 == 3 }
        var count = WrittenCount(), tokens = TokenCount()
        for piece in text.pieces { count += .piece(tokens.add(piece.text)) }
        var scale = TokenScale()
        let before = scale.tokens(count, of: count) / Double(text.tokens)
        scale.learn(text.tokens, from: count)
        check(before < 0.8 && abs(scale.tokens(count, of: count) / Double(text.tokens) - 1) < 0.001, "One reply whose tokens are told sets the count right for its model: \(before)")
        // Most of it hidden, a few words, and a tokenizer nobody has: no lesson.
        var single = WrittenCount()
        tokens = TokenCount()
        for piece in try Written("prose").pieces { single += .piece(tokens.add(piece.text)) }
        var kept = TokenScale()
        for wrong in [900, 520, 20, 100] { kept.learn(wrong, from: single) }
        check(kept == TokenScale(), "A reply of which not everything showed teaches nothing: \(kept)")
        kept.learn(349, from: single)
        for _ in 0 ..< 2 { kept.learn(420, from: single) }
        kept.learn(349, from: single)
        kept.learn(349, from: single)
        check(kept.pieces.count == 5 && abs(kept.tokens(single, of: single) - 349) < 1, "And one that was off doesn't stand against the others")
        for _ in 0 ..< 20 { kept.learn(349, from: single) }
        check(kept.texts.count == 5 && kept.pieces.count == 5, "The last five are kept")

        // A request with a call has tokens around it that nobody sees, and teaches nothing either.
        for called in [false, true] {
            let scales = TokenScales(), player = made(scales: scales)
            player.take(.turnStarted(id: "t"))
            for piece in text.pieces { player.pass(0.1, writing: true); player.take(.textDelta(id: "m", piece.text)) }
            if called { player.take(.toolStarted(id: "c", name: "Bash", kind: .execute, title: "make")) }
            player.take(.usage(ChatUsage(input: 4000, output: text.tokens + 60)))
            player.take(.turnEnded(.endTurn, usage: nil))
            check((scales["claude", "x"] == TokenScale()) == called, "A reply \(called ? "with a call teaches nothing" : "without a call teaches"): \(scales["claude", "x"].texts)")
        }

        // By harness and model: what one model's replies taught says nothing of another's.
        let scales = TokenScales()
        scales["pi", "a"] = scale
        check(scales["pi", "a"] == scale && scales["pi", "b"] == TokenScale() && scales["claude", "a"] == TokenScale(), "Each harness and model has its own")
    }

    // MARK: The bar

    @MainActor private static func writingLine() {
        let models = #"{"models":[{"id":"\#(medium)","model_type":"llm","loaded":true,"actual_size":18253611008,"max_context_window":262144}]}"#
        guard var catalog = try? Catalog.parse(Data(models.utf8), tool: "claude", settings: LocalSettings(), defaultID: medium) else { return check(false, "The list reads") }
        catalog.engine = "Ollama"
        func speed(_ counted: ChatTurnMeter.Counted?, live: [String: Pace] = [:], newest: Speed? = nil) -> StatusItem? {
            StatusItem.line(launched: medium, facts: nil, catalog: catalog, live: live, newest: newest, counted: counted).first { $0.kind == .speed }
        }
        let now = ChatTurnMeter.Counted(speed: Speed(generation: 23.7, about: true), now: true), before = ChatTurnMeter.Counted(speed: now.speed, now: false)
        check(speed(now)?.said == "Writes ≈ 24 tok/s" && speed(now)?.live == true && speed(now)?.help
              == "About how many tokens the model writes a second right now. Shellstar counts them as the words come, as Ollama doesn't say",
              "While it writes the bar has the app's count, marked, and says whose it is: \(speed(now)?.said ?? "-"), \(speed(now)?.help ?? "-")")
        check(speed(now, live: [medium: Pace(generation: 31)])?.said == "Writes 31 tok/s" && speed(now, live: [medium: Pace(prompt: 900)])?.said == "Writes ≈ 24 tok/s",
              "What the engine itself says stands over it")
        check(speed(now, newest: Speed(generation: 40))?.said == "Writes ≈ 24 tok/s" && speed(before, newest: Speed(generation: 40))?.said == "Writes 40 tok/s"
              && speed(before)?.said == "Writes ≈ 24 tok/s" && speed(before)?.live == false,
              "Between two requests it is the newest reply's, and in the first turn what it wrote at a moment ago, in the quiet ink")
        check(speed(nil, newest: Speed(generation: 23.7, about: true))?.said == "Writes ≈ 24 tok/s"
              && speed(nil, newest: Speed(generation: 23.7))?.said == "Writes 24 tok/s" && speed(nil) == nil,
              "After it the reply's speed, marked only where its tokens are the app's count")
        check(Speed(generation: 2.46, about: true).text == "≈ 2.5 tok/s" && Speed(generation: 7.6, about: true).text == "≈ 8 tok/s" && Speed(generation: 7.6).text == "7.6 tok/s",
              "An estimate has no tenths that it can't know")
    }
}
