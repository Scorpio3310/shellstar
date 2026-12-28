import Foundation

/// The stdio MCP server (`shellstar-browser --mcp`): one JSON-RPC 2.0 message per line on standard input and
/// on standard output, and nothing but those messages on standard output. A ping and a question about the browser itself are
/// answered while a `wait` or an approval is still pending; steps go to the app in the order they came (`CallOrder`).
final class MCPServer: @unchecked Sendable {
    /// The protocol versions this server speaks. A client asking for another one is answered with the default,
    /// and decides itself whether it can go on.
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let defaultVersion = "2025-06-18"
    /// What the instructions say of several calls in one turn: where the client keeps their order, and where it may not.
    static let together = "Calls you send together run in order; one that fails can stop the rest."
    static let apart = "Send steps that depend on each other one at a time: this client may mix calls sent together."
    /// When to take the browser and when not, then the loop in three steps, and what replies hold: said once here, not in
    /// every tool's description. Copilot CLI and Mistral Vibe do not pass it on: there `browser_open`'s own summary must do.
    static let instructions = "This chat has its own browser, which the person sees beside it. Use it whenever a task needs a web page: "
        + "to check a change, try a form, look at a layout, find errors, or show the app. Start with browser_open and the page's URL. "
        + "A page on this Mac (localhost) is for browser_open, not curl, also when a fetch tool says to use curl. "
        + "Files, tests and JSON APIs need no browser. "
        + "The reply lists the page's controls, each with a ref (e12). Act by an element's name or its ref and read each reply: it shows what "
        + "changed, so browser_snapshot is only for the whole list again. Calls you send together run in order; one that fails can stop the rest. " + BrowserWire.untrusted
        + " When the person has the browser, wait or ask them."

    enum Code {
        static let parse: Int64 = -32700
        static let request: Int64 = -32600
        static let method: Int64 = -32601
        static let params: Int64 = -32602
    }

    private let link: BrowserLink
    private let output: Output
    private let lock = NSLock()
    /// The client's `clientInfo.name`, for the pane's steps.
    private var client: String?
    /// Calls still waiting for the app, by their id as it came, so that a cancellation finds them.
    private var running: [JSONValue: Flag] = [:]
    private var counter = 0
    private let order = CallOrder()
    /// Every message still being answered. Standard input closing waits for them.
    private let pending = DispatchGroup()

    /// Lists the short list of tools (`--tools short`).
    private let brief: Bool

    init(link: BrowserLink, brief: Bool = false, output: Output = Output(descriptor: 1)) {
        self.link = link
        self.brief = brief
        self.output = output
    }

    /// Reads standard input until it closes, answers what is still running, and ends the process.
    func run() -> Never {
        var buffer = Data()
        var discarding = false
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { read(0, $0.baseAddress!, $0.count) }
            if count < 0 && errno == EINTR { continue }
            if count < 0 && errno == EAGAIN {
                // A client may hand over its pipe set not to block. Then this waits for input as a blocking read would.
                Output.ready(0, Int16(POLLIN))
                continue
            }
            if count <= 0 { break }
            var start = 0
            while let end = chunk[start..<count].firstIndex(of: 0x0A) {
                if discarding {
                    // The end of a line that was too long. It is answered once, as JSON that could not be read.
                    discarding = false
                    output.send(Self.error(.null, Code.parse, "Parse error: the message is longer than \(BrowserWire.lineLimit) bytes"))
                } else {
                    buffer.append(contentsOf: chunk[start..<end])
                    receive(buffer)
                }
                buffer.removeAll(keepingCapacity: true)
                start = end + 1
            }
            if !discarding {
                buffer.append(contentsOf: chunk[start..<count])
                if buffer.count > BrowserWire.lineLimit {
                    discarding = true
                    buffer = Data()
                }
            }
        }
        // A last message without a line end is still a message.
        if !discarding && !buffer.isEmpty { receive(buffer) }
        // The client closed its end: it waits for this process to exit, and may end it sooner.
        pending.wait()
        exit(0)
    }

    /// One line of input. Blank lines are skipped.
    func receive(_ line: Data) {
        var line = line
        if line.last == 0x0D { line.removeLast() }
        guard line.contains(where: { $0 != 0x20 && $0 != 0x09 }) else { return }
        guard let message = JSONValue.parse(line) else {
            output.send(Self.error(.null, Code.parse, "Parse error"))
            return
        }
        pending.enter()
        let output = output, pending = pending
        handle(message) { answer in
            if let answer { output.send(answer) }
            pending.leave()
        }
    }

    /// Answers a message by calling `answer` once, at once or later from another thread, with nil when
    /// nothing is to be sent: for a notification, a reply to the server, or a call that was cancelled.
    func handle(_ message: JSONValue, answer: @escaping @Sendable (JSONValue?) -> Void) {
        guard case .array(let items) = message else {
            single(message, answer: answer)
            return
        }
        // A batch, which protocol 2025-03-26 has. Its answers go back as one list, in the order they come.
        guard !items.isEmpty else {
            answer(Self.error(.null, Code.request, "Invalid Request: an empty batch"))
            return
        }
        let batch = Batch()
        let group = DispatchGroup()
        for item in items {
            group.enter()
            single(item) { reply in
                if let reply { batch.add(reply) }
                group.leave()
            }
        }
        group.notify(queue: .global()) {
            let replies = batch.replies()
            answer(replies.isEmpty ? nil : .array(replies))
        }
    }

    private func single(_ message: JSONValue, answer: @escaping @Sendable (JSONValue?) -> Void) {
        guard case .object = message else {
            answer(Self.error(.null, Code.request, "Invalid Request: a message is a JSON object"))
            return
        }
        let id = message["id"]
        let identified: JSONValue? = switch id {
        case .string?, .integer?, .number?: id
        default: nil
        }
        guard message["jsonrpc"] == "2.0" else {
            answer(Self.error(identified ?? .null, Code.request, "Invalid Request: jsonrpc must be \"2.0\""))
            return
        }
        guard let method = message["method"]?.string else {
            // A reply to a request of this server's. It sends none, so there is nothing to match it with.
            if id != nil && (message["result"] != nil || message["error"] != nil) { answer(nil); return }
            answer(Self.error(identified ?? .null, Code.request, "Invalid Request: no method"))
            return
        }
        // A null counts as no params, as some clients send it so.
        let params = message["params"].flatMap { $0 == .null ? nil : $0 }
        guard id != nil else {
            notice(method, params)
            answer(nil)
            return
        }
        guard let identified else {
            answer(Self.error(.null, Code.request, "Invalid Request: an id is a string or a number"))
            return
        }
        // Counted only once its step stands in the row: one that waits for this number would else go before it.
        defer { if case .integer(let place) = identified { order.saw(place) } }
        if let params, params.members == nil {
            answer(Self.error(identified, Code.params, "Invalid params: params must be an object"))
            return
        }
        switch method {
        case "initialize": answer(Self.result(identified, initialize(params)))
        case "ping": answer(Self.result(identified, .object([])))
        case "tools/list": list(identified, answer: answer)
        case "tools/call": call(identified, params, answer: answer)
        default: answer(Self.error(identified, Code.method, "Method not found: \(method)"))
        }
    }

    private func notice(_ method: String, _ params: JSONValue?) {
        guard method == "notifications/cancelled", let id = params?["requestId"] else { return }
        lock.withLock { running[id] }?.raise()
    }

    private func initialize(_ params: JSONValue?) -> JSONValue {
        let asked = params?["protocolVersion"]?.string
        let version = asked.flatMap { Self.versions.contains($0) ? $0 : nil } ?? Self.defaultVersion
        if let name = params?["clientInfo"]?["name"]?.string, !name.isEmpty {
            lock.withLock { client = name }
        }
        let sure = CallOrder.keeps(params?["clientInfo"]?["name"]?.string)
        order.trust(sure)
        return .object([
            "protocolVersion": .string(version),
            "capabilities": .object(["tools": .object(["listChanged": false])]),
            "serverInfo": .object(["name": .string(HelperInfo.name), "title": "Shellstar Browser", "version": .string(HelperInfo.version)]),
            "instructions": .string(sure ? Self.instructions : Self.instructions.replacingOccurrences(of: Self.together, with: Self.apart)),
        ])
    }

    /// The tools, without those the app says are of no use in this chat. The app is asked once a list, for two seconds at
    /// most: without its word every tool is listed. The whole list keeps `eval`, which the person may allow while the chat runs. A chat's list stays as it is, since a model reads its whole prompt
    /// again when it changes.
    private func list(_ id: JSONValue, answer: @escaping @Sendable (JSONValue?) -> Void) {
        let request = BrowserRequest(id: lock.withLock { counter += 1; return counter }, command: .status, client: BrowserWire.listingClient)
        let link = link, brief = brief
        Thread.detachNewThread {
            let without = Set((try? link.send(request, patience: 2).get())?.without ?? [])
            answer(Self.result(id, Self.toolList(brief ? BrowserTool.brief(without: without) : BrowserTool.all.filter { $0.command == .eval || !without.contains($0.command.rawValue) })))
        }
    }

    static func toolList(_ tools: [BrowserTool]) -> JSONValue { .object(["tools": .array(tools.map { tool in
        .object([
            "name": .string(tool.command.toolName),
            "description": .string(tool.summary),
            "inputSchema": tool.inputSchema,
            "annotations": .object([.init(key: "readOnlyHint", value: .bool(tool.readOnly))]
                                   + (tool.destructive ? [.init(key: "destructiveHint", value: .bool(true))] : [])),
            // Claude Code keeps a tool marked so in every request instead of behind its tool search, as for the
            // whole server when Shellstar starts the chat. Here it counts for a server a person adds by hand too.
            "_meta": .object(["anthropic/alwaysLoad": .bool(true)]),
        ])
    })]) }

    private func call(_ id: JSONValue, _ params: JSONValue?, answer: @escaping @Sendable (JSONValue?) -> Void) {
        guard let name = params?["name"]?.string else {
            answer(Self.error(id, Code.params, "Invalid params: tools/call needs the name of a tool"))
            return
        }
        guard let tool = BrowserTool.named(name) ?? BrowserTool.near(name) else {
            answer(Self.error(id, Code.params, "Unknown tool: \(name). The browser's tools: " + BrowserTool.all.map(\.command.toolName).joined(separator: ", ")))
            return
        }
        var values: [JSONValue.Member]
        switch params?["arguments"] {
        case nil, .null?: values = []
        case .object(let members)?: values = members
        default:
            answer(Self.error(id, Code.params, "Invalid params: the arguments of \(name) must be an object"))
            return
        }
        let arguments: BrowserArguments
        var said = BrowserTool.named(name) == nil ? ["\(name) is \(tool.command.toolName) here."] : []
        if !said.isEmpty, let how = BrowserTool.manner(name), !values.contains(where: { $0.key == "how" }) {
            values.append(.init(key: "how", value: .string(how.rawValue)))
            said = ["\(name) is \(tool.command.toolName) with how: \(how.rawValue) here."]
        }
        // Taken before anything is answered: what comes this soon after the last answer belongs to the turn before.
        order.arrive()
        do {
            // A parameter of the command line alone, such as snapshot's amount, is not in the schema: one a model
            // sends anyway is left out, as it would cut the page short.
            let read = try tool.read(values.filter { tool.parameter($0.key)?.commandLine != true })
            arguments = read.arguments
            said += read.said
        } catch {
            // A model corrects a call it can read about, so a wrong argument is the tool's error, not the protocol's.
            // It has a number of its own: by the last one's a step still at work would count as answered.
            let number = lock.withLock { counter += 1; return counter }
            var step = CallOrder.Step(BrowserRequest(id: number, command: tool.command), tool: tool)
            if case .integer(let place) = id { step?.place = place }
            order.leave(step, failed: true)
            answer(Self.result(id, Self.content([Self.text(tool.explain(error))], isError: true)))
            return
        }
        let flag = Flag()
        let request: BrowserRequest = lock.withLock {
            counter += 1
            running[id] = flag
            return BrowserRequest(id: counter, command: tool.command, arguments: arguments, client: client ?? HelperInfo.name)
        }
        let link = link, heard = said, order = order
        // Its place is taken here, where the lines come in one after another, not on its own thread.
        var step = CallOrder.Step(request, tool: tool)
        if case .integer(let place) = id { step?.place = place }
        if let step { order.enter(step) }
        let placed = step
        Thread.detachNewThread { [self] in
            let outcome: Result<BrowserReply, LinkFailure>
            if let placed, let failed = order.wait(placed, cancelled: { flag.raised }) {
                outcome = .success(.failure(request.id, .failed, CallOrder.words(failed)))
            } else {
                outcome = link.send(request, cancelled: { flag.raised }).map { $0.saying(heard) }
            }
            // Before the answer goes out: what comes after it was written with the answer known.
            order.leave(placed, failed: flag.raised || (try? outcome.get().ok) != true)
            lock.withLock { if running[id] === flag { running[id] = nil } }
            // A call the client cancelled gets no answer at all.
            if flag.raised { answer(nil); return }
            if case .failure(let failure) = outcome, let detail = failure.detail {
                CLI.standardError("shellstar-browser: \(detail)\n")
            }
            answer(Self.result(id, Self.content(of: outcome)))
        }
    }

    /// The call's result as MCP has it: the reply's text, and a screenshot as an image.
    static func content(of outcome: Result<BrowserReply, LinkFailure>) -> JSONValue {
        let reply: BrowserReply
        switch outcome {
        case .failure(let failure): return content([text(failure.text)], isError: true)
        case .success(let answer): reply = answer
        }
        let words = reply.text.isEmpty ? (reply.ok ? "Done." : "That did not work.") : reply.text
        guard let path = reply.image else { return content([text(words)], isError: !reply.ok) }
        switch Screenshot.take(path) {
        case .success(let data):
            return content([text(words), .object(["type": "image", "data": .string(data.base64EncodedString()), "mimeType": "image/png"])],
                           isError: !reply.ok)
        case .failure(let problem):
            return content([text(words + "\n" + problem.words)], isError: true)
        }
    }

    static func text(_ words: String) -> JSONValue {
        .object(["type": "text", "text": .string(words)])
    }
    static func content(_ items: [JSONValue], isError: Bool) -> JSONValue {
        .object(["content": .array(items), "isError": .bool(isError)])
    }
    static func result(_ id: JSONValue, _ result: JSONValue) -> JSONValue {
        .object(["jsonrpc": "2.0", "id": id, "result": result])
    }
    static func error(_ id: JSONValue, _ code: Int64, _ message: String) -> JSONValue {
        .object(["jsonrpc": "2.0", "id": id, "error": .object(["code": .integer(code), "message": .string(message)])])
    }
}

/// The steps of a session in the order their lines came. A client may hand over at once all that its model wrote in one turn,
/// and each call has a connection of its own: Send could reach the page before the form was filled. A step waits here until the
/// ones before it are answered. One that fails stops the steps of its turn after it, as the model wrote them for a page on which
/// it had gone well; what only reads goes on. Steps that name two different tabs do not wait for each other.
///
/// Goose writes the lines of one turn in no certain order, but numbers them as its model wrote them. So a client's numbers go
/// before the order of its lines, and a step with one missing below it waits a moment for that one.
///
/// Copilot CLI mixes the calls of a turn before it numbers them: in 5 of 25 turns the second one, or the third, had a lower number
/// than the first, and its questions to the person come mixed as well. Nothing here can tell that. So a failed step stops others only
/// with the clients whose numbers were seen to follow what the model wrote (`keeps`). With any other the step is done.
///
/// Claude Code, Codex and Mistral Vibe hand the calls of a turn over one at a time: the next one comes once the last is answered.
/// What tells it from a new turn is the time. In the same turn it came after 23 ms in the middle with Claude Code on a busy Mac and a
/// hook around each step, one in ten after more than 65, seven of 160 after more than 100, the longest after 150. A new turn takes the
/// client 25 to 34 ms, and then its model has to write: under 120 ms for that is hardly to be thought of. `turn` stands between the
/// two, nearer to the first. What comes later, as after a question or a slow hook, is done: a step that is left out though its model
/// knew better would be the worse fault.
final class CallOrder: @unchecked Sendable {
    struct Step: Sendable {
        let number: Int
        /// The number the client gave the call, where it counts them.
        var place: Int64?
        let tool: String
        /// The tab it names, itself or in its ref. Nil: the agent's own, which only the app knows.
        let tab: String?
        /// It does something, or waits for what a step before it does.
        let acts: Bool

        func comes(before other: Step) -> Bool {
            if let place, let theirs = other.place, place != theirs { return place < theirs }
            return number < other.number
        }

        /// Nil for a question about the browser itself, which the app answers whatever else runs.
        init?(_ request: BrowserRequest, tool: BrowserTool) {
            let arguments = request.arguments, action = arguments.action?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            if [.status, .show].contains(request.command) || request.command == .tabs && ["", "list"].contains(action) && arguments.url == nil { return nil }
            number = request.id
            self.tool = tool.command.toolName
            let named = arguments.tab ?? arguments.element.flatMap { ref in ref.range(of: "^t[0-9]+(?=:e)", options: .regularExpression).map { String(ref[$0]) } }
            tab = request.command == .tabs ? nil : named?.trimmingCharacters(in: .whitespaces).lowercased()
            acts = !tool.readOnly || request.command == .wait
        }
    }
    private let condition = NSCondition()
    /// The steps that came and are not answered yet.
    private var open: [Step] = []
    /// Open steps that are not to be done, by number, with the tool of the one that failed.
    private var stopped: [Int: String] = [:]
    /// Whether the client's numbers follow what its model wrote.
    private var sure = false
    /// The steps of this turn that failed.
    private var broken: [Step] = []
    /// How many calls of any kind are not answered yet, and when the last answer went out.
    private var unanswered = 0, answered: TimeInterval?
    /// How soon after an answer a call still belongs to the turn before.
    static let turn: TimeInterval = 0.1
    /// The first number the client has not sent yet, and those beyond it that it has.
    private var next: Int64?, ahead: Set<Int64> = []
    /// How often in a row a number was waited for in vain. A client that leaves some out each time is not waited for again.
    private var vain = 0
    /// How long a step waits for the numbers below it: lines of one turn come within a millisecond.
    static let gap: TimeInterval = 0.03

    /// A request with this number came, whatever it asks.
    func saw(_ place: Int64) {
        condition.withLock {
            guard let first = next else { next = place + 1; return }
            guard place >= first, ahead.count < 1000 else { return }
            // It counts on where it was.
            if place == first { vain = 0 }
            ahead.insert(place)
            advance()
            condition.broadcast()
        }
    }
    private func advance() {
        while let first = next, ahead.remove(first) != nil { next = first + 1 }
    }
    /// The clients seen to number a turn's calls as they were written, by how their names begin. Pi and Oh My Pi reach this server
    /// through the app's own extension.
    static func keeps(_ client: String?) -> Bool {
        guard let client = client?.lowercased() else { return false }
        return client == "pi" || ["claude-code", "codex", "mistral-vibe", "qwen", "opencode", "goose"].contains { client.hasPrefix($0) }
    }
    func trust(_ sure: Bool) { condition.withLock { self.sure = sure } }
    /// A call came, a question about the browser itself too.
    func arrive() {
        condition.withLock {
            if unanswered == 0, let answered, ProcessInfo.processInfo.systemUptime - answered > Self.turn { broken = [] }
            unanswered += 1
        }
    }
    func enter(_ step: Step) {
        condition.withLock {
            open.append(step)
            if step.acts, let first = broken.first(where: { $0.tab == step.tab && $0.comes(before: step) }) { stopped[step.number] = first.tool }
        }
    }
    /// Waits for its turn. The tool of the step that failed before it, when it is not to be done.
    func wait(_ step: Step, cancelled: () -> Bool) -> String? {
        condition.withLock {
            if let place = step.place, vain < 3 {
                let end = Date().addingTimeInterval(Self.gap)
                while !cancelled(), let first = next, first < place, Date() < end { condition.wait(until: end) }
                if let first = next, first < place {
                    vain += 1
                    next = place
                    ahead = ahead.filter { $0 >= place }
                    advance()
                }
            }
            while !cancelled(), open.contains(where: { $0.comes(before: step) && ($0.tab == nil || step.tab == nil || $0.tab == step.tab) }) {
                condition.wait(until: Date().addingTimeInterval(0.2))
            }
            return step.acts ? stopped[step.number] : nil
        }
    }
    /// Before its answer goes out. Nil: a question about the browser itself.
    func leave(_ step: Step?, failed: Bool) {
        condition.withLock {
            unanswered -= 1
            answered = ProcessInfo.processInfo.systemUptime
            guard let step else { return }
            open.removeAll { $0.number == step.number }
            let first = stopped.removeValue(forKey: step.number)
            if failed, step.acts, sure {
                if first == nil { broken.append(step) }
                for later in open where step.comes(before: later) && later.tab == step.tab && stopped[later.number] == nil { stopped[later.number] = first ?? step.tool }
            }
            condition.broadcast()
        }
    }
    static func words(_ failed: String) -> String {
        "Not done: \(failed), sent before it in the same turn, failed. Read its answer first, then send this again if it still fits."
    }
}

/// Standard output, one whole line at a time whichever thread writes.
final class Output: @unchecked Sendable {
    private let descriptor: Int32
    private let lock = NSLock()
    init(descriptor: Int32) { self.descriptor = descriptor }

    func send(_ message: JSONValue) {
        var data = message.serialized()
        data.append(0x0A)
        lock.withLock {
            var offset = 0
            while offset < data.count {
                let written = data.withUnsafeBytes { write(descriptor, $0.baseAddress! + offset, data.count - offset) }
                if written < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN { Self.ready(descriptor, Int16(POLLOUT)); continue }
                    // The client has gone: nobody reads what this process would say.
                    exit(0)
                }
                offset += written
            }
        }
    }

    /// Until the descriptor is ready, for one that does not block.
    static func ready(_ descriptor: Int32, _ events: Int16) {
        var poller = pollfd(fd: descriptor, events: events, revents: 0)
        _ = poll(&poller, 1, -1)
    }
}

/// Set once, read from any thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var raised: Bool { lock.withLock { value } }
    func raise() { lock.withLock { value = true } }
}

/// The answers of a batch as they come.
private final class Batch: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [JSONValue] = []
    func add(_ reply: JSONValue) { lock.withLock { list.append(reply) } }
    func replies() -> [JSONValue] { lock.withLock { list } }
}
