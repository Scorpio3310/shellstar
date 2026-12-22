import Foundation
import Synchronization

/// The benchmark's model-only proxy. It listens on a random port of this Mac's loopback address, one for each
/// benchmark, and a run's sandbox lets it reach that port and no other: not the engine's. It forwards the requests a
/// harness makes of a model, and refuses everything else, above all an engine's admin routes and model downloads:
/// oMLX's admin routes take the main key as a bearer token, and Ollama pulls a model on any client's word.
///
/// The harness is given a random token of the benchmark's as its key. The proxy checks it in constant time and puts
/// the engine's own key in its place, so a run never holds the engine's key, and no other program on the Mac can use
/// the proxy without the token. Replies stream through as they come, chunked or not, and are read on the way for
/// each request's timing and the usage the reply's last events say: the same figures on every engine.
///
/// It also keeps each run's budget: the task's limit of turns, counted as the requests for a model's reply it forwards,
/// the same for every harness, whether the harness takes a limit of its own or not. Past it, each request is refused
/// with a reason the harness shows. Of each request's body it reads only the model and the sampling settings
/// (`BenchSampling`), never a message, a prompt or a key.
final class BenchProxy: Sendable {
    /// A method and a path the proxy forwards.
    struct Route: Hashable, Sendable {
        var method: String
        var path: String
        init(_ method: String, _ path: String) {
            self.method = method
            self.path = path
        }
    }

    /// What every engine answers a harness with: its ways of asking for a reply, its model list and its health.
    static let routes: Set<Route> = [
        Route("POST", "/v1/messages"), Route("POST", "/v1/messages/count_tokens"), Route("POST", "/v1/chat/completions"),
        Route("POST", "/v1/responses"), Route("POST", "/v1/completions"),
        Route("GET", "/v1/models"), Route("GET", "/v1/models/status"), Route("GET", "/health"),
    ]
    /// The one route that needs no token: oMLX's launcher asks for the server's health without a key.
    static let open: Set<Route> = [Route("GET", "/health")]
    /// The routes whose replies are a model's work, and say its usage.
    static let generating: Set<String> = ["/v1/messages", "/v1/chat/completions", "/v1/responses", "/v1/completions"]
    /// Ollama's read-only routes that the app's helper asks before it starts a harness: whether the server answers,
    /// its models and the loaded ones.
    static let ollama: Set<Route> = [Route("GET", "/api/version"), Route("GET", "/api/tags"), Route("GET", "/api/ps")]
    /// What the app's helper reads of a custom endpoint: llama-server's properties and LM Studio's model list.
    static let endpoint: Set<Route> = [Route("GET", "/props"), Route("GET", "/api/v1/models")]

    /// Paths never forwarded, whatever else is allowed: models pulled, pushed, made, deleted or copied, their files,
    /// and every admin route.
    static func forbidden(_ path: String) -> Bool {
        let lower = path.lowercased()
        if ["/api/pull", "/api/push", "/api/create", "/api/delete", "/api/copy"].contains(lower) { return true }
        return lower.hasPrefix("/api/blobs") || lower.hasPrefix("/admin") || lower.contains("/admin/")
    }

    /// One request, as the proxy saw it. No header, key or body is kept: of the body, only its sampling settings.
    struct Record: Codable, Equatable, Sendable {
        var started: Date
        var method: String
        var path: String
        var model: String?
        /// The engine's status, or the proxy's own when it answered itself.
        var status: Int
        var stream = false
        /// Seconds from forwarding the request to the reply's head, and to its first generated token.
        var firstByte: Double?
        var firstToken: Double?
        var seconds = 0.0
        /// The whole prompt, the part of it the engine had cached, and the reply, as the reply's usage says them.
        var prompt: Int?
        var cached: Int?
        var completion: Int?
        /// A streamed reply's events that carried generated text or a tool call. A reply cut off before its end never says
        /// its usage: what it wrote is reckoned from these (see `usage`). Nil for a reply that was not streamed.
        var chunks: Int? = nil
        /// True when the engine ended the reply in the middle with an error of its own, as oMLX does when it can't read a
        /// tool call the model wrote. Its words are not kept here: the harness says them.
        var broken: Bool? = nil
        /// Whether the harness went away before the reply ended: the engine's work was stopped.
        var aborted = false
        /// Why the proxy answered itself, when it did.
        var refused: String?
        /// What a request for a model's reply asked of its sampling, which the proxy forwarded: see `BenchSampling`.
        /// Nil for any other request, and for one the proxy refused.
        var sampling: BenchSampling? = nil
        /// True for a request the proxy refused because the run had made its limit of requests for a model's reply.
        var overTurns: Bool? = nil
    }

    /// How much the proxy takes, and how long it waits.
    struct Limits: Sendable {
        /// A request's body: past this it is refused with 413.
        var body = 32 << 20
        var head = 64 << 10
        /// For a harness's request to arrive whole.
        var request = 30.0
        var connect = 10.0
        /// For the engine to say anything at all: a long prompt on a large model can take minutes to read.
        var idle = 1800.0
        var connections = 64
    }

    let port: Int
    /// The key a run gets. It reaches only this proxy.
    let token: String
    /// The engine's own address on this Mac.
    let upstream: String
    let upstreamPort: Int
    private let core: Core

    /// Starts listening at once. `key` is the engine's, put on every request it forwards; `extra` are the engine's own
    /// read-only routes the app's helper needs.
    init(host: String, port: Int, key: String, extra: Set<Route> = [], limits: Limits = Limits()) throws {
        let address = host == "localhost" ? "127.0.0.1" : host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard ServerLink.loopback(address), (1 ... 65535).contains(port) else { throw Fault("The proxy reaches only this Mac.") }
        let listener = try Self.listen()
        self.port = listener.port
        token = Self.newToken()
        upstream = address
        upstreamPort = port
        core = Core(listener: listener.fd, token: Array(token.utf8), key: key, host: address, port: port,
                    routes: Self.routes.union(extra), limits: limits)
        let core = core
        Thread.detachNewThread { core.accepting() }
        BenchProxy.register(self)
    }
    deinit {
        core.stop()
        BenchProxy.registry.withLock { $0 = $0.filter { $0.value.proxy != nil } }
    }
    /// Stops listening. Requests under way go on to their end.
    func stop() { core.stop() }

    /// Sets the run's limit of requests for a model's reply, and starts the count anew: the proxy forwards that many
    /// and refuses each one after with 400 and `outOfTurns`. Nil lifts the limit, as for a warm-up.
    func limit(turns: Int?) {
        core.state.withLock { state in
            state.limit = turns
            state.spent = 0
            state.exhausted = nil
        }
    }
    /// The requests for a model's reply forwarded since the limit was set, and when the first past it was refused.
    var budget: (spent: Int, exhausted: Date?) { core.state.withLock { ($0.spent, $0.exhausted) } }
    /// What a harness is told when its run has made its limit: in the words of an error both Anthropic's clients and
    /// OpenAI's show.
    static func outOfTurns(_ limit: Int) -> String {
        "Shellstar's benchmark: this run has made its \(limit) requests to the model, the task's limit of turns. No more are answered."
    }
    /// Why the setup failed a run that never had a reply of the model, in a sentence: the proxy found no engine, the
    /// engine had no such model or could not serve it then (404, 502, 503, 504), or the proxy refused the run's key or
    /// a route the harness needs. These are the infrastructure's failures, not the harness's. Nil when the engine
    /// answered a request for a reply, or none failed so.
    static func engineFault(_ records: [Record]) -> String? {
        let asked = records.filter { $0.overTurns != true }
        let replies = asked.filter { generating.contains($0.path) }
        guard !replies.contains(where: { (200 ..< 300).contains($0.status) }) else { return nil }
        if let lost = asked.last(where: { $0.refused?.hasPrefix("The engine") == true }), let why = lost.refused { return why }
        if let failed = replies.last(where: { $0.refused == nil && [404, 502, 503, 504].contains($0.status) }) {
            return "The engine answered \(failed.method) \(failed.path) with \(failed.status)"
                + (failed.status == 404 ? ": it has no such model, or not loaded." : ": it could not serve the model then.")
        }
        if let refused = asked.last(where: { [401, 403].contains($0.status) && $0.refused != nil }), let why = refused.refused { return why }
        return nil
    }

    /// Every request so far, the oldest first.
    var records: [Record] { core.state.withLock { $0.records } }
    func records(since: Date) -> [Record] { records.filter { $0.started >= since } }
    /// The totals of the requests since a moment.
    func usage(since: Date) -> BenchUsage? { Self.usage(records(since: since)) }
    /// Waits until no request is under way, at most `patience`: a reply's last events carry its usage.
    @concurrent func settled(patience: Duration = .seconds(5)) async {
        let clock = ContinuousClock(), began = clock.now
        while core.state.withLock({ $0.working }) > 0, clock.now - began < patience { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// Totals of the model's work among some requests. The prompt, cache and reply come from the usage the replies
    /// said. A streamed reply that was cut off, by the run's time limit or by the harness, never said what it wrote: that
    /// is reckoned from the events it had sent, at as many tokens an event as the other replies had, and kept apart as
    /// `streamed`, so that a reply's time is never counted without its tokens. How long its prompt was nobody said: the
    /// time it took to read is kept apart as `unread`. When no reply said or sent anything the totals are unknown. Prefill
    /// is the time to a streamed reply's first token, or a whole reply that was not streamed; generation is the rest.
    static func usage(_ records: [Record]) -> BenchUsage? {
        let asked = records.filter { generating.contains($0.path) && (200 ..< 300).contains($0.status) }
        guard !asked.isEmpty else { return BenchUsage() }
        guard asked.contains(where: { $0.prompt != nil || $0.completion != nil || ($0.chunks ?? 0) > 0 }) else { return nil }
        var usage = BenchUsage(requests: asked.count)
        // One token an event on most engines; more where the engine writes several at once.
        let whole = asked.filter { ($0.completion ?? 0) > 0 && ($0.chunks ?? 0) > 0 }
        let each = whole.isEmpty ? 1 : Double(whole.compactMap(\.completion).reduce(0, +)) / Double(whole.compactMap(\.chunks).reduce(0, +))
        for record in asked {
            usage.prompt += record.prompt ?? 0
            usage.cached += record.cached ?? 0
            if let completion = record.completion { usage.completion += completion } else if let chunks = record.chunks, chunks > 0 {
                let reckoned = Int((Double(chunks) * each).rounded())
                usage.completion += reckoned
                usage.streamed = (usage.streamed ?? 0) + reckoned
            }
        }
        for record in asked {
            // A stream the harness left before its first token was the model reading, all of it.
            let reading = record.aborted && record.firstToken == nil
            let first = record.stream && !reading ? min(record.firstToken ?? record.firstByte ?? record.seconds, record.seconds) : record.seconds
            usage.prefill += first
            if record.prompt == nil { usage.unread = (usage.unread ?? 0) + first }
            usage.generation += max(0, record.seconds - first)
        }
        return usage
    }

    struct Fault: LocalizedError {
        let text: String
        init(_ text: String) { self.text = text }
        var errorDescription: String? { text }
    }

    // MARK: Which proxy

    private struct Weak: @unchecked Sendable { weak var proxy: BenchProxy? }
    private static let registry = Mutex<[Int: Weak]>([:])
    private static func register(_ proxy: BenchProxy) {
        registry.withLock { $0 = $0.filter { $0.value.proxy != nil }; $0[proxy.port] = Weak(proxy: proxy) }
    }
    /// The proxy of this app that listens on a port, for the sandbox's self-test.
    static func serving(_ port: Int?) -> BenchProxy? {
        guard let port else { return nil }
        return registry.withLock { $0[port]?.proxy }
    }

    // MARK: The token

    /// 32 random bytes, in hexadecimal, from the system's secure generator.
    static func newToken() -> String {
        var generator = SystemRandomNumberGenerator()
        return "shellstar-bench-" + (0 ..< 32).map { _ in String(format: "%02x", UInt8.random(in: 0 ... 255, using: &generator)) }.joined()
    }
    /// Whether two words are the same, in a time that does not depend on where they differ.
    static func same(_ given: [UInt8], _ expected: [UInt8]) -> Bool {
        var difference = UInt8(given.count == expected.count ? 0 : 1)
        for index in 0 ..< expected.count { difference |= expected[index] ^ (index < given.count ? given[index] : 0) }
        return difference == 0 && !expected.isEmpty
    }
    /// The token a request carries: as a bearer token, or as Anthropic's `x-api-key`.
    static func carried(_ head: Head) -> [UInt8]? {
        if let value = head.value("authorization") {
            let parts = value.split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == "bearer" { return Array(parts[1].trimmingCharacters(in: .whitespaces).utf8) }
        }
        return head.value("x-api-key").map { Array($0.utf8) }
    }

    // MARK: Requests

    /// A request's or a reply's head: its first line's words and its fields in their order.
    struct Head: Equatable, Sendable {
        var words: [String]
        var fields: [(name: String, value: String)]
        static func == (a: Head, b: Head) -> Bool {
            a.words == b.words && a.fields.map(\.name) == b.fields.map(\.name) && a.fields.map(\.value) == b.fields.map(\.value)
        }
        func value(_ name: String) -> String? { fields.first { $0.name.lowercased() == name }?.value }
        func values(_ name: String) -> [String] { fields.filter { $0.name.lowercased() == name }.map(\.value) }

        /// The bytes before the blank line. Nil for anything that is not a plain HTTP/1 head.
        static func parse(_ bytes: ArraySlice<UInt8>) -> Head? {
            guard let text = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) else { return nil }
            var lines = text.components(separatedBy: "\r\n")
            guard !lines.isEmpty else { return nil }
            let first = lines.removeFirst()
            let words = first.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard words.count == 3 || (words.count == 2 && words[0].hasPrefix("HTTP/")) else { return nil }
            var fields: [(String, String)] = []
            for line in lines {
                // A folded line, a field without a name or with a space before its colon is not taken.
                guard let colon = line.firstIndex(of: ":"), colon != line.startIndex, !line.hasPrefix(" "), !line.hasPrefix("\t") else { return nil }
                let name = String(line[..<colon])
                guard !name.contains(" "), !name.contains("\t") else { return nil }
                fields.append((name, line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
            }
            return Head(words: words, fields: fields)
        }
    }

    /// What the proxy does with a request: forward it, or answer it itself.
    enum Decision: Equatable {
        case forward
        case refuse(Int, String)
    }
    /// The token first, then the route. `/health` needs no token; everything else does.
    func decide(_ head: Head) -> Decision { Self.decide(head, token: Array(token.utf8), routes: core.routes) }
    static func decide(_ head: Head, token: [UInt8], routes: Set<Route>) -> Decision {
        guard head.words.count == 3, head.words[2].hasPrefix("HTTP/1."), head.words[1].hasPrefix("/") else {
            return .refuse(400, "The request is not one the proxy reads.")
        }
        let method = head.words[0], path = String(head.words[1].prefix { $0 != "?" })
        let route = Route(method, path)
        if !open.contains(route) {
            guard let given = carried(head), same(given, token) else {
                return .refuse(401, "Shellstar's benchmark proxy takes only the key this run was given.")
            }
        }
        if forbidden(path) || !routes.contains(route) {
            return .refuse(403, "Shellstar's benchmark proxy forwards only requests for a model's reply: \(method) \(BenchParser.line(path, 80)) is not one.")
        }
        return .forward
    }

    /// The head that goes to the engine: the token and the fields of this hop out, the engine's key, host and
    /// framing in, no compression, and one request on the connection. The key goes the way the harness sent its own,
    /// and not at all with a request that carried none: the health alone.
    static func forwarded(_ head: Head, host: String, port: Int, key: String, length: Int?) -> String {
        let hop: Set<String> = ["connection", "keep-alive", "proxy-connection", "proxy-authorization", "proxy-authenticate", "te",
                                "trailer", "transfer-encoding", "upgrade", "expect", "content-length", "host", "authorization",
                                "x-api-key", "api-key", "accept-encoding"]
        let named = Set(head.values("connection").flatMap { $0.split(separator: ",") }.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        var lines = ["\(head.words[0]) \(head.words[1]) HTTP/1.1", "Host: " + (host.contains(":") ? "[\(host)]" : host) + ":\(port)"]
        for field in head.fields where !hop.contains(field.name.lowercased()) && !named.contains(field.name.lowercased()) {
            lines.append(field.name + ": " + field.value)
        }
        if !key.isEmpty {
            if head.value("authorization") != nil { lines.append("Authorization: Bearer " + key) }
            if head.value("x-api-key") != nil { lines.append("x-api-key: " + key) }
        }
        lines.append("Accept-Encoding: identity")
        if let length { lines.append("Content-Length: \(length)") }
        lines.append("Connection: close")
        return lines.joined(separator: "\r\n") + "\r\n\r\n"
    }

    /// The proxy's own answer, in a form Anthropic's clients and OpenAI's both read.
    static func answer(_ status: Int, _ message: String) -> [UInt8] {
        let kind: String
        switch status {
        case 401: kind = "authentication_error"
        case 403: kind = "permission_error"
        case 413: kind = "request_too_large"
        case 400, 431: kind = "invalid_request_error"
        default: kind = "api_error"
        }
        let error: [String: Any] = ["type": "error", "error": ["type": kind, "message": message, "code": status]]
        let body = (try? JSONSerialization.data(withJSONObject: error, options: [.sortedKeys])) ?? Data()
        let reason = HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Array(head.utf8) + Array(body)
    }

    // MARK: Listening

    static func listen() throws -> (fd: Int32, port: Int) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Fault("Can't open the proxy's socket.") }
        Wire.prepare(fd)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, Darwin.listen(fd, 64) == 0 else { close(fd); throw Fault("Can't listen on this Mac's loopback address.") }
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) } }
        guard named == 0 else { close(fd); throw Fault("Can't read the proxy's port.") }
        return (fd, Int(UInt16(bigEndian: address.sin_port)))
    }

    /// A port of this Mac's loopback address that nothing listens on now, for a server that a run starts itself.
    static func freePort() throws -> Int {
        let (fd, port) = try listen()
        close(fd)
        return port
    }

    /// The proxy's work, apart from its handle, so that the listening thread does not keep the handle alive: the
    /// proxy stops when the last benchmark engine that holds it goes.
    private final class Core: Sendable {
        struct State {
            var records: [Record] = []
            var connections = 0
            /// Requests forwarded and not yet answered whole.
            var working = 0
            var stopped = false
            /// The run's limit of requests for a model's reply, those forwarded under it, and when the first past it came.
            var limit: Int?
            var spent = 0
            var exhausted: Date?
        }
        let listener: Int32
        let token: [UInt8]
        let key: String
        let host: String
        let port: Int
        let routes: Set<Route>
        let limits: Limits
        let state = Mutex(State())

        init(listener: Int32, token: [UInt8], key: String, host: String, port: Int, routes: Set<Route>, limits: Limits) {
            self.listener = listener
            self.token = token
            self.key = key
            self.host = host
            self.port = port
            self.routes = routes
            self.limits = limits
        }

        func stop() { state.withLock { $0.stopped = true } }

        func accepting() {
            while !state.withLock({ $0.stopped }) {
                guard Wire.wait(listener, Int16(POLLIN), 0.2) else { continue }
                let client = accept(listener, nil, nil)
                guard client >= 0 else { continue }
                Wire.prepare(client)
                let admitted = state.withLock { state -> Bool in
                    guard state.connections < limits.connections else { return false }
                    state.connections += 1
                    return true
                }
                guard admitted else {
                    _ = Wire.send(client, BenchProxy.answer(503, "The proxy has too many requests at once."), within: 2)
                    close(client)
                    continue
                }
                Thread.detachNewThread { [self] in
                    serve(client)
                    close(client)
                    state.withLock { $0.connections -= 1 }
                }
            }
            close(listener)
        }

        private func keep(_ record: Record) {
            state.withLock { state in
                state.records.append(record)
                if state.records.count > 20_000 { state.records.removeFirst(state.records.count - 20_000) }
            }
        }

        /// One connection, one request: the harness's request read and judged, forwarded, and the reply streamed back.
        func serve(_ client: Int32) {
            var record = Record(started: Date(), method: "", path: "", status: 0)
            func refuse(_ status: Int, _ why: String) {
                _ = Wire.send(client, BenchProxy.answer(status, why), within: 5)
                // What the harness still sends is read and let go, so that it gets the answer rather than a reset.
                shutdown(client, SHUT_WR)
                Wire.drain(client, most: limits.body + limits.head, patience: 1)
                record.status = status
                record.refused = why
                keep(record)
            }
            // The head, and whatever came after it.
            var buffer: [UInt8] = []
            let end: Int
            switch Wire.head(client, &buffer, limit: limits.head, patience: limits.request) {
            case .found(let at): end = at
            case .tooLarge: return refuse(431, "The request's head is too large.")
            case .closed: return
            }
            guard let head = Head.parse(buffer[..<end]), head.words.count == 3 else { return refuse(400, "The request is not one the proxy reads.") }
            record.method = String(head.words[0].prefix(16))
            record.path = BenchParser.line(String(head.words[1].prefix { $0 != "?" }), 200)
            if case .refuse(let status, let why) = BenchProxy.decide(head, token: token, routes: routes) { return refuse(status, why) }

            // The body, whole, up to its limit.
            let lengths = Set(head.values("content-length"))
            let chunked = head.value("transfer-encoding").map { $0.lowercased() == "chunked" }
            if chunked == false || (chunked == true && !lengths.isEmpty) || lengths.count > 1 {
                return refuse(400, "The request's length is not one the proxy reads.")
            }
            var body: [UInt8] = []
            var rest = Array(buffer[(end + 4)...])
            if head.value("expect")?.lowercased() == "100-continue" {
                if let text = lengths.first, let length = Int(text), length > limits.body {
                    return refuse(413, "The request is larger than the proxy takes (\(limits.body >> 20) MB).")
                }
                _ = Wire.send(client, Array("HTTP/1.1 100 Continue\r\n\r\n".utf8), within: 5)
            }
            if chunked == true {
                var decoder = Chunks()
                decoder.feed(rest[...], into: &body)
                while !decoder.done {
                    if decoder.failed { return refuse(400, "The request's chunks do not read.") }
                    if body.count > limits.body { return refuse(413, "The request is larger than the proxy takes (\(limits.body >> 20) MB).") }
                    guard let more = Wire.receive(client, patience: limits.request) else { return refuse(408, "The request did not arrive whole.") }
                    decoder.feed(more[...], into: &body)
                }
            } else if let text = lengths.first {
                guard let length = Int(text), length >= 0 else { return refuse(400, "The request's length is not one the proxy reads.") }
                guard length <= limits.body else { return refuse(413, "The request is larger than the proxy takes (\(limits.body >> 20) MB).") }
                while rest.count < length {
                    guard let more = Wire.receive(client, patience: limits.request) else { return refuse(408, "The request did not arrive whole.") }
                    rest += more
                }
                body = Array(rest.prefix(length))
            }
            let object = try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any]
            if let object {
                record.model = (object["model"] as? String).map { BenchParser.line($0, 120) }
                record.stream = object["stream"] as? Bool ?? false
            }
            // The run's budget: a request for a model's reply past the task's limit of turns goes no further.
            if head.words[0] == "POST", BenchProxy.generating.contains(record.path) {
                let over = state.withLock { state -> Int? in
                    guard let limit = state.limit else { return nil }
                    guard state.spent >= limit else {
                        state.spent += 1
                        return nil
                    }
                    if state.exhausted == nil { state.exhausted = Date() }
                    return limit
                }
                if let over {
                    record.overTurns = true
                    // Counted as under way until its record is kept, so that the run's log, read once it settles, has it.
                    state.withLock { $0.working += 1 }
                    defer { state.withLock { $0.working -= 1 } }
                    return refuse(400, BenchProxy.outOfTurns(over))
                }
                record.sampling = object.map(BenchSampling.init(request:))
            }

            // The engine.
            guard let upstream = Wire.connect(host, port, patience: limits.connect) else {
                return refuse(502, "The engine did not answer: connection refused at \(host):\(port).")
            }
            defer { close(upstream) }
            let methodTakesBody = !["GET", "HEAD", "DELETE", "OPTIONS"].contains(head.words[0]) || !body.isEmpty
            let outgoing = Array(BenchProxy.forwarded(head, host: host, port: port, key: key, length: methodTakesBody ? body.count : nil).utf8)
            state.withLock { $0.working += 1 }
            defer { state.withLock { $0.working -= 1 } }
            // Time awake: a Mac that sleeps in the middle of a reply has neither a silent engine nor a slow one.
            let clock = SuspendingClock(), began = clock.now
            func since() -> Double { BenchRunner.seconds(clock.now - began) }
            guard Wire.send(upstream, outgoing + body, within: limits.request) else {
                return refuse(502, "The engine did not take the request.")
            }

            // The reply, as it comes.
            var reply: [UInt8] = [], meter: Meter?
            var lastHeard = clock.now
            relaying: while true {
                var polls = [pollfd(fd: upstream, events: Int16(POLLIN), revents: 0), pollfd(fd: client, events: Int16(POLLIN), revents: 0)]
                let ready = poll(&polls, 2, 1000)
                if ready < 0 && errno != EINTR { break }
                if polls[1].revents != 0 {
                    // The harness has gone, or sent more than one request: either way this one ends here.
                    var scratch = [UInt8](repeating: 0, count: 4096)
                    let count = read(client, &scratch, scratch.count)
                    if count <= 0 {
                        record.aborted = true
                        break
                    }
                }
                if polls[0].revents == 0 {
                    if BenchRunner.seconds(clock.now - lastHeard) > limits.idle {
                        if meter == nil { _ = Wire.send(client, BenchProxy.answer(504, "The engine did not answer in time."), within: 5); record.status = 504 }
                        record.aborted = true
                        break
                    }
                    continue
                }
                guard let chunk = Wire.receive(upstream, patience: 0) else { break }
                lastHeard = clock.now
                if meter == nil {
                    reply += chunk
                    // Interim answers go through as they are, and the real one follows, maybe in the same bytes.
                    while meter == nil, let cut = Wire.blank(in: reply) {
                        guard let answer = Head.parse(reply[..<cut]), answer.words.count >= 2, let status = Int(answer.words[1]) else {
                            _ = Wire.send(client, BenchProxy.answer(502, "The engine's reply is not HTTP."), within: 5)
                            record.status = 502
                            break relaying
                        }
                        let after = Array(reply[(cut + 4)...])
                        guard Wire.send(client, Array(BenchProxy.relayed(answer).utf8), within: limits.request) else { record.aborted = true; break relaying }
                        reply = after
                        if (100 ..< 200).contains(status) { continue }
                        record.status = status
                        record.firstByte = since()
                        var fresh = Meter(path: record.path, head: answer, method: record.method)
                        reply = []
                        meter = fresh
                        if !after.isEmpty {
                            guard Wire.send(client, after, within: limits.idle) else { record.aborted = true; break relaying }
                            if fresh.feed(after[...]) && record.firstToken == nil { record.firstToken = since() }
                            meter = fresh
                        }
                    }
                    if meter == nil, reply.count > limits.head {
                        _ = Wire.send(client, BenchProxy.answer(502, "The engine's reply head is too large."), within: 5)
                        record.status = 502
                        break
                    }
                    if meter?.complete == true { break }
                    continue
                }
                guard Wire.send(client, chunk, within: limits.idle) else { record.aborted = true; break relaying }
                if meter!.feed(chunk[...]) && record.firstToken == nil { record.firstToken = since() }
                if meter!.complete { break }
            }
            record.seconds = since()
            if var meter {
                meter.finish()
                record.stream = record.stream || meter.events
                record.model = record.model ?? meter.model
                record.prompt = meter.prompt
                record.cached = meter.cached
                record.completion = meter.said ? meter.completion : nil
                record.chunks = meter.events ? meter.tokens : nil
                record.broken = meter.broken ? true : nil
                if !meter.events { record.firstToken = nil }
            } else if record.status == 0 && record.aborted {
                // The harness went away before the engine began its reply, as when its run ended while the engine still
                // read an earlier request: nothing to say of the engine. 499, as servers write it down.
                record.status = 499
                record.refused = "The harness went away before the engine answered."
            } else if record.status == 0 {
                record.status = 502
                record.refused = "The engine closed the connection without a reply."
                _ = Wire.send(client, BenchProxy.answer(502, "The engine closed the connection without a reply."), within: 5)
            }
            keep(record)
        }
    }

    /// The reply's head as the harness gets it: one request on the connection, as it was asked of the engine.
    static func relayed(_ head: Head) -> String {
        let hop: Set<String> = ["connection", "keep-alive", "proxy-connection"]
        var lines = [head.words.joined(separator: " ")]
        for field in head.fields where !hop.contains(field.name.lowercased()) { lines.append(field.name + ": " + field.value) }
        let status = Int(head.words.count > 1 ? head.words[1] : "") ?? 0
        if !(100 ..< 200).contains(status) { lines.append("Connection: close") }
        return lines.joined(separator: "\r\n") + "\r\n\r\n"
    }

    // MARK: Reading the reply

    /// Undoes chunked transfer coding, as the bytes come.
    struct Chunks {
        private enum Stage { case size, data(Int), end, trailer }
        private var stage = Stage.size
        private var line: [UInt8] = []
        private(set) var done = false
        private(set) var failed = false

        mutating func feed(_ bytes: ArraySlice<UInt8>, into out: inout [UInt8]) {
            var index = bytes.startIndex
            while index < bytes.endIndex, !done, !failed {
                switch stage {
                case .data(let left):
                    let take = min(left, bytes.endIndex - index)
                    out += bytes[index ..< index + take]
                    index += take
                    stage = left - take == 0 ? .end : .data(left - take)
                default:
                    let byte = bytes[index]
                    index += 1
                    guard byte == 10 else {
                        line.append(byte)
                        if line.count > 4096 { failed = true }
                        continue
                    }
                    if line.last == 13 { line.removeLast() }
                    let text = String(decoding: line, as: UTF8.self)
                    line.removeAll(keepingCapacity: true)
                    switch stage {
                    case .size:
                        let digits = text.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
                        guard let size = Int(digits, radix: 16), size >= 0 else { failed = true; break }
                        stage = size == 0 ? .trailer : .data(size)
                    case .end:
                        if !text.isEmpty { failed = true }
                        stage = .size
                    case .trailer:
                        if text.isEmpty { done = true }
                    case .data: break
                    }
                }
            }
        }
    }

    /// Reads a reply on its way to the harness: where it ends, when its first token came, its model and its usage.
    /// Server-sent events are read event by event; a JSON reply whole, up to a size.
    struct Meter {
        let path: String
        /// Whether the reply is a stream of server-sent events.
        let events: Bool
        private var framing: Framing
        private var chunks = Chunks()
        private var payload: [UInt8] = []
        private var whole: [UInt8] = []
        private var line: [UInt8] = []
        private var data: [UInt8] = []
        private var overflow = false
        private(set) var complete = false
        private(set) var model: String?
        private(set) var prompt: Int?
        private(set) var cached: Int?
        private(set) var completion: Int?
        /// Events that carried generated text or a tool call.
        private(set) var tokens = 0
        /// Whether the engine sent an error in place of the rest of the reply.
        private(set) var broken = false
        /// Whether `completion` is the whole reply's. Anthropic's first event names a count too, of what is not written yet.
        private(set) var said = false
        // Anthropic says the prompt in three parts: read anew, read from the cache, written to it.
        private var fresh: Int?, cacheRead: Int?, cacheWrite: Int?

        private enum Framing { case none, length(Int), chunked, close }
        static let largest = 16 << 20

        init(path: String, head: Head, method: String = "POST") {
            self.path = path
            let status = Int(head.words.count > 1 ? head.words[1] : "") ?? 0
            events = head.value("content-type")?.lowercased().contains("text/event-stream") == true
            if method == "HEAD" || status == 204 || status == 304 || (100 ..< 200).contains(status) { framing = .none }
            else if head.value("transfer-encoding")?.lowercased().contains("chunked") == true { framing = .chunked }
            else if let text = head.value("content-length"), let length = Int(text), length >= 0 { framing = .length(length) }
            else { framing = .close }
            if case .none = framing { complete = true }
            if case .length(0) = framing { complete = true }
        }

        /// Takes the next bytes of the body as they came on the wire. True when they held the first generated token.
        mutating func feed(_ bytes: ArraySlice<UInt8>) -> Bool {
            payload.removeAll(keepingCapacity: true)
            switch framing {
            case .none: return false
            case .chunked:
                chunks.feed(bytes, into: &payload)
                if chunks.done || chunks.failed { complete = true }
            case .length(let left):
                let take = min(left, bytes.count)
                payload += bytes.prefix(take)
                framing = .length(left - take)
                if left - take == 0 { complete = true }
            case .close:
                payload += bytes
            }
            return take(payload[...])
        }

        /// The end of the reply: a JSON one is read now, and a last event without its blank line too.
        mutating func finish() {
            if events {
                if !line.isEmpty { handle(line[...]) }
                var ignored = false
                dispatch(&ignored)
                line.removeAll()
            } else if !overflow, !whole.isEmpty, let object = try? JSONSerialization.jsonObject(with: Data(whole)) as? [String: Any] {
                model = model ?? (object["model"] as? String).map { BenchParser.line($0, 120) }
                usage(object["usage"])
            }
        }

        private mutating func take(_ bytes: ArraySlice<UInt8>) -> Bool {
            guard events else {
                if !overflow {
                    whole += bytes
                    if whole.count > Meter.largest { overflow = true; whole = [] }
                }
                return false
            }
            var token = false
            var rest = bytes
            while let newline = rest.firstIndex(of: 10) {
                line += rest[rest.startIndex ..< newline]
                rest = rest[(newline + 1)...]
                if line.isEmpty || line == [13] { dispatch(&token) } else { handle(line[...]) }
                line.removeAll(keepingCapacity: true)
            }
            line += rest
            if line.count > Meter.largest { line.removeAll(); overflow = true }
            return token
        }

        /// One line of an event: its data is kept until the blank line that ends the event.
        private mutating func handle(_ raw: ArraySlice<UInt8>) {
            var text = raw
            if text.last == 13 { text = text.dropLast() }
            guard text.starts(with: Array("data:".utf8)) else { return }
            var value = text.dropFirst(5)
            if value.first == 32 { value = value.dropFirst() }
            if !data.isEmpty { data.append(10) }
            data += value
            if data.count > Meter.largest { data.removeAll(); overflow = true }
        }

        private mutating func dispatch(_ token: inout Bool) {
            defer { data.removeAll(keepingCapacity: true) }
            guard !data.isEmpty, data != Array("[DONE]".utf8),
                  let object = try? JSONSerialization.jsonObject(with: Data(data)) as? [String: Any] else { return }
            if read(object) { token = true; tokens += 1 }
        }

        /// One event's JSON. True when it carries generated text or a tool call.
        private mutating func read(_ object: [String: Any]) -> Bool {
            let type = object["type"] as? String ?? ""
            switch type {
            // Anthropic's Messages.
            case "message_start":
                let message = object["message"] as? [String: Any]
                model = model ?? (message?["model"] as? String).map { BenchParser.line($0, 120) }
                usage(message?["usage"])
                said = false
                return false
            case "message_delta":
                usage(object["usage"])
                return false
            case "content_block_delta":
                return true
            case "error":
                broken = true
                return false
            case "content_block_start", "content_block_stop", "message_stop", "ping":
                return false
            // OpenAI's Responses.
            case "response.completed", "response.incomplete", "response.failed", "response.done":
                let response = object["response"] as? [String: Any]
                model = model ?? (response?["model"] as? String).map { BenchParser.line($0, 120) }
                usage(response?["usage"])
                if type == "response.failed" { broken = true }
                return false
            default:
                if type.hasPrefix("response.") { return type.hasSuffix(".delta") }
            }
            // OpenAI's chat completions and completions.
            if object["error"] is [String: Any] || object["error"] is String { broken = true }
            model = model ?? (object["model"] as? String).map { BenchParser.line($0, 120) }
            if object["usage"] is [String: Any] { usage(object["usage"]) }
            var token = false
            for choice in object["choices"] as? [[String: Any]] ?? [] {
                if let text = choice["text"] as? String, !text.isEmpty { token = true }
                guard let delta = choice["delta"] as? [String: Any] else { continue }
                for key in ["content", "reasoning_content", "reasoning"] {
                    if let text = delta[key] as? String, !text.isEmpty { token = true }
                }
                if let calls = delta["tool_calls"] as? [Any], !calls.isEmpty { token = true }
            }
            return token
        }

        /// A usage object of any of the three: Anthropic's input, cache and output; Responses' input and output with
        /// cached details; chat completions' prompt and completion with cached details.
        private mutating func usage(_ value: Any?) {
            guard let usage = value as? [String: Any] else { return }
            if path == "/v1/messages" {
                fresh = Meter.number(usage["input_tokens"]) ?? fresh
                cacheRead = Meter.number(usage["cache_read_input_tokens"]) ?? cacheRead
                cacheWrite = Meter.number(usage["cache_creation_input_tokens"]) ?? cacheWrite
                completion = Meter.number(usage["output_tokens"]) ?? completion
                said = completion != nil
                if fresh != nil || cacheRead != nil || cacheWrite != nil {
                    prompt = (fresh ?? 0) + (cacheRead ?? 0) + (cacheWrite ?? 0)
                    cached = cacheRead ?? cached
                }
                return
            }
            if let input = Meter.number(usage["input_tokens"]) {
                prompt = input
                completion = Meter.number(usage["output_tokens"]) ?? completion
                cached = Meter.number((usage["input_tokens_details"] as? [String: Any])?["cached_tokens"]) ?? cached
                said = completion != nil
            }
            if let input = Meter.number(usage["prompt_tokens"]) {
                prompt = input
                completion = Meter.number(usage["completion_tokens"]) ?? completion
                cached = Meter.number((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"]) ?? cached
                said = completion != nil
            }
        }

        static func number(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let double = number.doubleValue
            guard double.isFinite, double >= 0, double < 1e12 else { return nil }
            return Int(double)
        }
    }
}

/// Sockets, plainly: every one closed on exec, without SIGPIPE, and never waited on without a limit.
enum Wire {
    static func prepare(_ fd: Int32) {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Whether the socket is ready for `events` within `seconds`.
    static func wait(_ fd: Int32, _ events: Int16, _ seconds: Double) -> Bool {
        var poller = pollfd(fd: fd, events: events, revents: 0)
        let clock = ContinuousClock(), deadline = clock.now + .milliseconds(Int(max(0, seconds) * 1000))
        while true {
            let left = max(0, Int32(min(Double(Int32.max), BenchRunner.seconds(deadline - clock.now) * 1000)))
            let ready = poll(&poller, 1, left)
            if ready > 0 { return true }
            if ready == 0 || (ready < 0 && errno != EINTR) { return false }
        }
    }

    /// The next bytes, waiting `patience` seconds for them. Nil at the end, on an error, or after the wait.
    static func receive(_ fd: Int32, patience: Double) -> [UInt8]? {
        if patience > 0 { guard wait(fd, Int16(POLLIN), patience) else { return nil } }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 { return Array(buffer[0 ..< count]) }
            if count < 0 && errno == EINTR { continue }
            return nil
        }
    }

    /// Writes every byte, or fails after `within` seconds of the other side not taking any.
    static func send(_ fd: Int32, _ bytes: [UInt8], within seconds: Double) -> Bool {
        var offset = 0
        while offset < bytes.count {
            guard wait(fd, Int16(POLLOUT), seconds) else { return false }
            let written = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + offset, bytes.count - offset) }
            if written > 0 { offset += written } else if written < 0 && (errno == EINTR || errno == EAGAIN) { continue } else { return false }
        }
        return true
    }

    /// Reads and lets go of what the other side still sends, until it ends, `most` bytes have come, or it is quiet for
    /// `patience` seconds.
    static func drain(_ fd: Int32, most: Int, patience: Double) {
        var total = 0
        while total < most, let more = receive(fd, patience: patience) { total += more.count }
    }

    enum Head { case found(Int), tooLarge, closed }
    /// Reads until a blank line ends a head. `found` is where the blank line starts.
    static func head(_ fd: Int32, _ buffer: inout [UInt8], limit: Int, patience: Double) -> Head {
        while true {
            if let cut = blank(in: buffer) { return .found(cut) }
            if buffer.count > limit { return .tooLarge }
            guard let more = receive(fd, patience: patience) else { return .closed }
            buffer += more
        }
    }
    /// Where the first CR LF CR LF is.
    static func blank(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        for index in 0 ... bytes.count - 4 where bytes[index] == 13 && bytes[index + 1] == 10 && bytes[index + 2] == 13 && bytes[index + 3] == 10 {
            return index
        }
        return nil
    }

    /// A connection to a numeric loopback address, within `patience` seconds.
    static func connect(_ host: String, _ port: Int, patience: Double) -> Int32? {
        var hints = addrinfo(ai_flags: AI_NUMERICHOST | AI_NUMERICSERV, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &found) == 0, let info = found else { return nil }
        defer { freeaddrinfo(found) }
        let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard fd >= 0 else { return nil }
        prepare(fd)
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var result = Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
        if result != 0 && errno == EINPROGRESS {
            if wait(fd, Int16(POLLOUT), patience) {
                var error: Int32 = 0, size = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &size)
                result = error == 0 ? 0 : -1
            }
        }
        guard result == 0 else { close(fd); return nil }
        _ = fcntl(fd, F_SETFL, flags)
        return fd
    }
}

/// A listener on this Mac's loopback address for one request: it takes the first request's body, answers it with an
/// error, and closes. What Codex sends as it starts is read so, outside any run (see `BenchEngine.CodexInstructions`).
final class BenchListener: Sendable {
    let port: Int
    private let fd: Int32

    init?() {
        guard let (fd, port) = try? BenchProxy.listen() else { return nil }
        self.fd = fd
        self.port = port
    }
    /// Closes it without waiting for a request.
    func close() { Darwin.close(fd) }

    /// The body of the first request that comes within `patience` seconds, or nil. The listener is closed after.
    func first(patience: Double) async -> Data? {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread { [self] in continuation.resume(returning: serve(patience)) }
        }
    }

    private func serve(_ patience: Double) -> Data? {
        defer { Darwin.close(fd) }
        guard Wire.wait(fd, Int16(POLLIN), patience) else { return nil }
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return nil }
        defer { Darwin.close(client) }
        Wire.prepare(client)
        var buffer: [UInt8] = []
        guard case .found(let cut) = Wire.head(client, &buffer, limit: 64 << 10, patience: 5),
              let head = BenchProxy.Head.parse(buffer[0 ..< cut]) else { return nil }
        var body = Array(buffer[(cut + 4)...])
        let length = head.value("content-length").flatMap { Int($0) } ?? 0
        while body.count < min(length, 8 << 20), let more = Wire.receive(client, patience: 5) { body += more }
        _ = Wire.send(client, BenchProxy.answer(400, "Shellstar reads Codex's instructions."), within: 5)
        return Data(body.prefix(length))
    }
}
