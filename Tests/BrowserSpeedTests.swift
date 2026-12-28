import AppKit
import Foundation
import Network
import Synchronization
import WebKit

// Where the time goes when an agent uses the browser: from the line its harness writes to the helper to the line it
// reads back, with a clock at each place on the way. The helper, the socket, the hub, the engine and the page library
// are the real ones, the pages come from a loopback server, and their web views wait in windows that are never shown.
// Nothing here passes or fails. `Tests/browser-speed.sh` builds and runs it; SHELLSTAR_SPEED_PARTS names the parts to
// run, SHELLSTAR_SPEED_ROUNDS how often each step is taken.

/// Milliseconds.
private func milliseconds(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant = .now) -> Double { (to - from) / .milliseconds(1) }

/// What one call took, by its parts.
@MainActor private final class SpeedClock {
    private(set) var parts: [String: Double] = [:]
    func add(_ name: String, _ value: Double) { parts[name, default: 0] += value }
    func time<Value>(_ name: String, _ work: () async throws -> Value) async rethrows -> Value {
        let begun = ContinuousClock.now
        defer { add(name, milliseconds(begun)) }
        return try await work()
    }
    func take() -> [String: Double] {
        defer { parts = [:] }
        return parts
    }
}

/// The agent's real pointer with a clock on its glide and its press.
@MainActor private final class SpeedPointer: BrowserPointer {
    let view = AgentCursorView(frame: NSRect(origin: .zero, size: BrowserTab.standardSize)), clock: SpeedClock
    init(_ clock: SpeedClock) { self.clock = clock; view.reduceMotion = { false } }
    func glide(to point: CGPoint) async { await clock.time("glide") { await view.glide(to: point) } }
    func press() async { await clock.time("press") { await view.press() } }
    func typing() { view.typing() }
    func rest() { view.rest() }
    func say(_ words: String?) { view.say(words) }
    func mark(_ box: CGRect?, corner: CGFloat?) { view.mark(box, corner: corner) }
    var marked: CGRect? { view.marked }
    func follow(_ box: CGRect?) { view.follow(box) }
    func hide() { view.hide() }
}

/// A tab's page with a clock on each thing the hub asks of it.
@MainActor private final class SpeedPage: BrowserHub.Page {
    let inner: BrowserHub.TabPage, clock: SpeedClock, pointer: SpeedPointer?
    /// When WebKit last said that nothing loads any more, and when the last page came.
    private var loaded: ContinuousClock.Instant?, observation: NSKeyValueObservation?
    init(_ tab: BrowserTab, _ clock: SpeedClock, pointer: Bool) {
        inner = BrowserHub.TabPage(tab)
        self.clock = clock
        self.pointer = pointer ? SpeedPointer(clock) : nil
        tab.pointer = self.pointer
        observation = tab.webView.observe(\.isLoading) { [weak self] view, _ in
            MainActor.assumeIsolated { if !view.isLoading { self?.loaded = .now } }
        }
    }
    var tab: BrowserTab { inner.tab }
    var url: URL? { inner.url }
    var title: String { inner.title }
    var loading: Bool { inner.loading }
    var generation: Int { inner.generation }
    var viewport: CGSize { inner.viewport }
    /// A load is the page's own time, and what comes after it is the wait for quiet.
    private func navigate(_ work: () async throws -> Void) async throws {
        let begun = ContinuousClock.now
        loaded = nil
        defer {
            let there = max(loaded ?? .now, begun)
            clock.add("load", milliseconds(begun, there))
            clock.add("quiet", milliseconds(there))
        }
        try await work()
    }
    func open(_ url: URL, timeout: Duration) async throws { try await navigate { try await inner.open(url, timeout: timeout) } }
    func back(timeout: Duration) async throws { try await navigate { try await inner.back(timeout: timeout) } }
    func forward(timeout: Duration) async throws { try await navigate { try await inner.forward(timeout: timeout) } }
    func reload(timeout: Duration) async throws { try await navigate { try await inner.reload(timeout: timeout) } }
    var restless: Bool { inner.restless }
    var idle: Bool { inner.idle }
    func settle(timeout: Duration) async { await clock.time("quiet") { await inner.settle(timeout: timeout) } }
    func evaluate(_ body: String, arguments: [String: Any], in world: WKContentWorld) async throws -> Any? {
        try await clock.time("script") { try await inner.evaluate(body, arguments: arguments, in: world) }
    }
    func click(at point: CGPoint) async { await clock.time("click") { await inner.click(at: point) } }
    func click(at point: CGPoint, _ how: BrowserClick) async { await clock.time("click") { await inner.click(at: point, how) } }
    func click(at point: CGPoint, _ how: BrowserClick, on ref: String) async -> PagePress? { await clock.time("click") { await inner.click(at: point, how, on: ref) } }
    func type(_ text: String) async { await clock.time("type") { await inner.type(text) } }
    func press(_ key: String) async throws { try await clock.time("key") { try await inner.press(key) } }
    func scroll(by delta: CGVector, at point: CGPoint?) async { await clock.time("wheel") { await inner.scroll(by: delta, at: point) } }
    func screenshot(full: Bool) async throws -> Data { try await clock.time("picture") { try await inner.screenshot(full: full) } }
    func takeConsole() -> [BrowserConsoleLine] { inner.takeConsole() }
    func takeRequests() -> BrowserTraffic.Taken { inner.takeRequests() }
    func requests(since time: ContinuousClock.Instant) -> [BrowserRequestLine] { inner.requests(since: time) }
    func watch() async { await clock.time("watch") { await inner.watch() } }
    func pictures() async -> PagePictures { await clock.time("pictures") { await inner.pictures() } }
    func point(at point: CGPoint) async { await inner.point(at: point) }
    func rest() { inner.rest() }
    func say(_ words: String?) { inner.say(words) }
    func mark(_ target: PageTarget?) { inner.mark(target) }
    func follow(_ ref: String) async { await clock.time("follow") { await inner.follow(ref) } }
    func hide() { inner.hide() }
    func snapshot(scope: String?, all: Bool, limit: Int) async throws -> PageSnapshot {
        try await clock.time("snapshot") { try await inner.snapshot(scope: scope, all: all, limit: limit) }
    }
    func find(role: String?, name: String?, text: String?, limit: Int) async throws -> [PageElement] {
        try await clock.time("find") { try await inner.find(role: role, name: name, text: text, limit: limit) }
    }
    func target(_ ref: String) async throws -> PageTarget { try await clock.time("target") { try await inner.target(ref) } }
    func setValue(_ ref: String, text: String) async throws { try await clock.time("setValue") { try await inner.setValue(ref, text: text) } }
    func holds(_ ref: String, text: String) async throws -> Bool { try await clock.time("holds") { try await inner.holds(ref, text: text) } }
    func select(_ ref: String, value: String) async throws -> String { try await clock.time("select") { try await inner.select(ref, value: value) } }
    func text(scope: String?, limit: Int, find: String?) async throws -> String {
        try await clock.time("text") { try await inner.text(scope: scope, limit: limit, find: find) }
    }
    func locate(_ name: String, field: Bool) async throws -> PageMatch { try await clock.time("locate") { try await inner.locate(name, field: field) } }
    func contains(_ text: String) async throws -> Bool { try await clock.time("contains") { try await inner.contains(text) } }
    func comes(text: String?, ref: String?, within limit: Duration) async throws -> Bool {
        try await clock.time("comes") { try await inner.comes(text: text, ref: ref, within: limit) }
    }
    func focused() async throws -> PageElement? { try await clock.time("focused") { try await inner.focused() } }
    func notices() async throws -> PageNotices { try await clock.time("notices") { try await inner.notices() } }
    func wide() async throws -> PageWidth { try await clock.time("wide") { try await inner.wide() } }
    func viewed(_ look: PageLook) async throws -> PageViewed { try await clock.time("viewed") { try await inner.viewed(look) } }
    var unusedKey: Bool { inner.unusedKey }
    func around(_ refs: [String], texts: [String]) async throws -> [PageSurroundings] { try await clock.time("target") { try await inner.around(refs, texts: texts) } }
    func toEnd(_ ref: String) async throws -> Bool { try await clock.time("target") { try await inner.toEnd(ref) } }
    func option(_ ref: String, value: String) async throws -> PageElement { try await clock.time("select") { try await inner.option(ref, value: value) } }
    func scroller(_ ref: String?, way: CGVector) async throws -> PageScroller? { try await clock.time("scroller") { try await inner.scroller(ref, way: way) } }
    func scrolled() async throws -> PageScroller? { try await clock.time("scroller") { try await inner.scrolled() } }
    func shift(by delta: CGVector) async throws -> PageScroller? { try await clock.time("wheel") { try await inner.shift(by: delta) } }
}

/// A loopback server that keeps its connections, answers after a delay and has one stream that never ends, as a dev
/// server's hot reload does.
private final class SpeedServer: Sendable {
    struct Page: Sendable {
        var type = "text/html; charset=utf-8", body = "", delay = 0.0
    }
    private let pages = Mutex<[String: Page]>([:]), listener: NWListener, streams = Mutex<[NWConnection]>([])
    var port: Int { Int(listener.port?.rawValue ?? 0) }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            connection.start(queue: .global(qos: .userInitiated))
            self.read(connection, Data())
        }
        listener.start(queue: .global(qos: .userInitiated))
        ready.wait()
    }
    func url(_ path: String) -> String { "http://127.0.0.1:\(port)" + path }
    func put(_ path: String, _ page: Page) { pages.withLock { $0[path] = page } }
    func put(_ path: String, title: String, _ body: String) {
        put(path, Page(body: "<!doctype html><html><head><meta charset=\"utf-8\"><title>\(title)</title><link rel=\"icon\" href=\"data:,\">"
                       + "<style>body{margin:0;font:14px -apple-system}</style></head><body>\(body)</body></html>"))
    }
    /// Sends an event down every stream that is open.
    func push(_ words: String) {
        for stream in streams.withLock({ $0 }) { stream.send(content: Data("data: \(words)\n\n".utf8), completion: .idempotent) }
    }
    func stop() {
        listener.cancel()
        for stream in streams.withLock({ $0 }) { stream.cancel() }
    }

    private func read(_ connection: NWConnection, _ earlier: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { connection.cancel(); return }
            var buffer = earlier
            if let data { buffer.append(data) }
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if done || error != nil { connection.cancel() } else { self.read(connection, buffer) }
                return
            }
            self.answer(String(decoding: buffer[..<end.lowerBound], as: UTF8.self), on: connection)
        }
    }
    private func answer(_ request: String, on connection: NWConnection) {
        let target = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let path = target.components(separatedBy: "?").first ?? target
        if path == "/hot" {
            streams.withLock { $0.append(connection) }
            connection.send(content: Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\n: open\n\n".utf8), completion: .idempotent)
            return
        }
        if path == "/push" { DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.push("now") } }
        let page = pages.withLock { $0[path] }, body = Data((page?.body ?? "Not found").utf8)
        let head = "HTTP/1.1 \(page == nil ? 404 : 200) Speed\r\nContent-Type: \(page?.type ?? "text/plain")\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\n\r\n"
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + (page?.delay ?? 0)) {
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { [weak self] _ in self?.read(connection, Data()) })
        }
    }
}

/// The helper as a harness runs it, with one session that stays open.
private final class SpeedHelper: @unchecked Sendable {
    struct Answer: Sendable {
        var text: String, bytes: Int, failed: Bool, sent, got: ContinuousClock.Instant
    }
    let process = Process()
    private let input = Pipe(), output = Pipe(), queue = DispatchQueue(label: "speed.helper", qos: .userInitiated)
    private var counter = 0, buffer = Data()

    init(_ path: String, socket: String, home: String) throws {
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--mcp", "--socket", socket]
        process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        try process.run()
    }
    var pid: pid_t { process.processIdentifier }
    @discardableResult
    func call(_ tool: String, _ arguments: [String: any Sendable] = [:]) async -> Answer {
        await send("tools/call", ["name": "browser_" + tool, "arguments": arguments])
    }
    func send(_ method: String, _ params: [String: any Sendable]) async -> Answer {
        await withCheckedContinuation { done in
            queue.async { [self] in
                counter += 1
                let line = (try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": counter, "method": method, "params": params])) ?? Data()
                let sent = ContinuousClock.now
                try? input.fileHandleForWriting.write(contentsOf: line + Data([10]))
                while true {
                    if let end = buffer.firstIndex(of: 10) {
                        let got = ContinuousClock.now, reply = Data(buffer[buffer.startIndex ..< end])
                        buffer = Data(buffer[buffer.index(after: end)...])
                        let result = ((try? JSONSerialization.jsonObject(with: reply)) as? [String: Any])?["result"] as? [String: Any]
                        let content = result?["content"] as? [[String: Any]]
                        done.resume(returning: Answer(text: content?.first?["text"] as? String ?? "", bytes: reply.count,
                                                      failed: result?["isError"] as? Bool ?? (result == nil), sent: sent, got: got))
                        return
                    }
                    let more = output.fileHandleForReading.availableData
                    guard !more.isEmpty else {
                        done.resume(returning: Answer(text: "", bytes: 0, failed: true, sent: sent, got: .now))
                        return
                    }
                    buffer.append(more)
                }
            }
        }
    }
    func stop() {
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
    }
}

/// A program run from start to end off the main actor, in milliseconds.
private func speedRun(_ path: String, _ words: [String], home: String) async -> (ms: Double, out: String) {
    await withCheckedContinuation { done in
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = words
            process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
            (process.standardOutput, process.standardError, process.standardInput) = (out, FileHandle.nullDevice, FileHandle.nullDevice)
            let begun = ContinuousClock.now
            do { try process.run() } catch { done.resume(returning: (0, "")); return }
            let text = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            done.resume(returning: (milliseconds(begun), String(decoding: text, as: UTF8.self)))
        }
    }
}

/// Figures for one step: the middle one and the slowest.
private struct SpeedFigures {
    var values: [Double] = []
    var middle: Double { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
    var slowest: Double { values.max() ?? 0 }
}

/// The parts of a step's calls, over many rounds.
private struct SpeedTable {
    /// In the order things happen.
    static let order = ["in", "target", "contains", "comes", "focused", "script", "click: glide", "click: press", "click: input", "key", "type", "holds", "wheel",
                        "load", "quiet", "follow", "snapshot", "notices", "find", "text", "picture", "hub", "out"]
    var rows: [(step: String, total: SpeedFigures, parts: [String: SpeedFigures], characters: Int)] = []

    mutating func add(_ step: String, total: Double, parts: [String: Double], characters: Int) {
        let index = rows.firstIndex { $0.step == step } ?? { rows.append((step, SpeedFigures(), [:], 0)); return rows.count - 1 }()
        rows[index].total.values.append(total)
        for (name, value) in parts { rows[index].parts[name, default: SpeedFigures()].values.append(value) }
        rows[index].characters = characters
    }
    func printed(_ title: String) {
        print("\n\(title)")
        for row in rows {
            // A part that a round did not have counts as none.
            let parts = Self.order.compactMap { name -> String? in
                guard let figures = row.parts[name] else { return nil }
                return figures.middle < 0.5 ? nil : "\(name) \(Int(figures.middle.rounded()))"
            }
            print("  " + row.step.padding(toLength: 20, withPad: " ", startingAt: 0) + String(format: "%6.0f ms, slowest %5.0f", row.total.middle, row.total.slowest)
                  + "   " + parts.joined(separator: ", ") + "   [\(row.characters) characters]")
        }
    }
    var saved: [String: Any] {
        Dictionary(uniqueKeysWithValues: rows.map { row in
            (row.step, ["middle": row.total.middle, "slowest": row.total.slowest, "rounds": row.total.values.count, "characters": row.characters,
                        "parts": row.parts.mapValues(\.middle)] as [String: Any])
        })
    }
}

/// A hub with its socket and a chat for each helper, as in the app.
@MainActor private final class SpeedBench {
    let hub = BrowserHub(persistent: false), server: SpeedServer, other: SpeedServer, clock = SpeedClock()
    let helper: String, home: String, folder: URL, socket: URL
    private var control: BrowserControl?
    private(set) var chats: [(chat: OpenChat, session: SpeedHelper)] = []
    private var pages: [ObjectIdentifier: SpeedPage] = [:]
    /// When the hub got the last request and gave its answer, by chat.
    private var hours: [UUID: (from: ContinuousClock.Instant, to: ContinuousClock.Instant)] = [:]
    /// When a tab was made for a chat.
    var made: ContinuousClock.Instant?

    init(helper: String, home: String, folder: URL) throws {
        (self.helper, self.home, self.folder) = (helper, home, folder)
        (server, other) = (try SpeedServer(), try SpeedServer())
        socket = folder.appendingPathComponent("browser.sock")
        hub.makePage = { [unowned self] tab in
            made = .now
            let page = SpeedPage(tab, clock, pointer: true)
            pages[ObjectIdentifier(tab)] = page
            return page
        }
        let control = BrowserControl(socket: socket, leaders: { [unowned self] in chats.map { (id: $0.chat.id, leader: $0.session.pid) } + extra },
                                     perform: { [unowned self] request, id in
            guard let chat = (chats.first { $0.chat.id == id }?.chat) else { return .failure(request.id, .notChat, "") }
            let from = ContinuousClock.now
            let reply = await hub.perform(request, for: chat)
            hours[id] = (from, .now)
            return reply
        })
        try control.start()
        self.control = control
        speedPages(server, other)
    }
    /// This process stands for the first chat's shell where a command is run instead of the session.
    var extra: [(id: UUID, leader: pid_t)] = []

    func chat(_ title: String) throws -> Int {
        let chat = OpenChat.still(folder: home, model: "demo-model", tool: "codex", phase: .running, title: title)
        chats.append((chat, try SpeedHelper(helper, socket: socket.path, home: home)))
        return chats.count - 1
    }
    func page(_ index: Int) -> SpeedPage? { hub.tabs[chats[index].chat.id].flatMap { pages[ObjectIdentifier($0)] } }

    /// One call, with its parts: `in` is from the harness's line to the hub, `out` from the hub to the harness, and `hub`
    /// what is left of the hub's time once the page's own is taken off.
    @discardableResult
    func call(_ index: Int, _ step: String, _ tool: String, _ arguments: [String: any Sendable] = [:], into table: inout SpeedTable) async -> SpeedHelper.Answer {
        _ = clock.take()
        let answer = await chats[index].session.call(tool, arguments)
        var parts = clock.take()
        let id = chats[index].chat.id
        if let hour = hours[id] {
            parts["hub"] = max(0, milliseconds(hour.from, hour.to) - parts.filter { !["glide", "press"].contains($0.key) }.values.reduce(0, +))
            parts["in"] = milliseconds(answer.sent, hour.from)
            parts["out"] = milliseconds(hour.to, answer.got)
        }
        if let click = parts.removeValue(forKey: "click") {
            let glide = parts.removeValue(forKey: "glide") ?? 0, press = parts.removeValue(forKey: "press") ?? 0
            (parts["click: glide"], parts["click: press"], parts["click: input"]) = (glide, press, click - glide - press)
        }
        if answer.failed { print("  \(step) failed: \(answer.text.prefix(300))") }
        table.add(step, total: milliseconds(answer.sent, answer.got), parts: parts, characters: answer.text.count)
        return answer
    }
    func close() {
        for (chat, session) in chats {
            hub.close(chat.id)
            session.stop()
        }
        control?.stop()
        server.stop()
        other.stop()
    }
}

/// The ref of the first control with this role and a name that starts so.
private func speedRef(_ text: String, _ role: String, _ name: String) -> String? {
    guard let match = try? NSRegularExpression(pattern: "- \(role) \"\(NSRegularExpression.escapedPattern(for: name))[^\\n]*?\\[(e\\d+)\\]")
            .firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) else { return nil }
    return String(text[range])
}

@MainActor private func speedPages(_ server: SpeedServer, _ other: SpeedServer) {
    let form = """
        <form onsubmit="event.preventDefault()"><label>Email <input id="email" type="email"></label> <label>Password <input type="password"></label>
        <button type="button" id="save" onclick="document.getElementById('out').textContent = 'Saved ' + (++window.count)">Save</button></form>
        <p id="out" role="status"></p><script>window.count = 0</script>
        """
    server.put("/small", title: "Small", "<h1>Sign In</h1><nav><a href=\"/next\">Next</a> <a href=\"/small\">Home</a></nav>\(form)<div style=\"height:3000px\"></div>")
    server.put("/next", title: "Next", "<h1>Next</h1><a href=\"/small\">Back to the form</a>")
    // 550 rows of nine elements each.
    let rows = (1 ... 550).map {
        "<tr><td>\($0)</td><td><a href=\"/next?\($0)\">Order \($0)</a></td><td><button type=\"button\" onclick=\"this.textContent = 'Packed \($0)'\">Pack \($0)</button></td>"
            + "<td><input aria-label=\"Note \($0)\"></td><td>Waiting since Tuesday</td></tr>"
    }.joined()
    server.put("/heavy", title: "Heavy", "<h1>Orders</h1>\(form)<table>\(rows)</table>")
    // As a dev server sends an app: modules that import each other, a stream for hot reload, and data asked for by script.
    for number in 0 ..< 40 {
        let children = [number * 2 + 1, number * 2 + 2].filter { $0 < 40 }.map { "import '/src/m\($0).js'\n" }.joined()
        server.put("/src/m\(number).js", .init(type: "text/javascript", body: children + "export const part\(number) = \(number)\n", delay: 0.002))
    }
    server.put("/src/main.js", .init(type: "text/javascript", body: """
        import '/src/m0.js'
        const app = document.getElementById('app')
        const hot = new EventSource('/hot')
        hot.onmessage = async (event) => { const next = await import('/src/hot.js?' + event.data); next.show(event.data) }
        const channel = new MessageChannel(), queue = []
        channel.port1.onmessage = () => { const work = queue.shift(); if (work) work() }
        const later = (work) => { queue.push(work); channel.port2.postMessage(0) }
        const items = await (await fetch('/api/items')).json()
        later(() => {
            app.innerHTML = '<h1>Shop</h1><ul>' + items.map((item) => '<li><a href="#' + item + '">Item ' + item + '</a></li>').join('') + '</ul>'
                + '<label>Email <input id="email"></label> <button id="save">Save</button><p id="out" role="status"></p><p id="hot"></p>'
            let count = 0
            document.getElementById('save').onclick = async () => {
                await fetch('/api/save')
                later(() => { document.getElementById('out').textContent = 'Saved ' + (++count) })
            }
        })
        """, delay: 0.005))
    server.put("/src/hot.js", .init(type: "text/javascript", body: "export const show = (words) => { document.getElementById('hot').textContent = 'Version ' + words }", delay: 0.005))
    server.put("/api/items", .init(type: "application/json", body: "[1,2,3,4,5,6,7,8,9,10,11,12]", delay: 0.04))
    server.put("/api/save", .init(type: "application/json", body: "{}", delay: 0.06))
    server.put("/dev", title: "Dev", "<div id=\"app\"></div><script type=\"module\" src=\"/src/main.js\"></script>")
    other.put("/ad", title: "Elsewhere", "<button>Elsewhere</button>")
    server.put("/frame", title: "Frame", "<ul>" + (1 ... 30).map { "<li><a href=\"#\($0)\">Frame link \($0)</a></li>" }.joined() + "</ul>")
    server.put("/frames", title: "Frames", "<h1>Frames</h1>\(form)" + (1 ... 3).map { _ in "<iframe src=\"/frame\" width=\"300\" height=\"200\"></iframe>" }.joined()
               + "<iframe src=\"\(other.url("/ad"))\" width=\"300\" height=\"200\"></iframe>")
}

extension Tests {
    static func browserSpeed(_ temp: URL) async throws {
        let environment = ProcessInfo.processInfo.environment
        let named = environment["SHELLSTAR_SPEED_PARTS"].flatMap { $0.isEmpty ? nil : $0 } ?? "start,steps,command,places,wait"
        let parts = Set(named.split(separator: ",").map(String.init))
        let rounds = max(1, environment["SHELLSTAR_SPEED_ROUNDS"].flatMap(Int.init) ?? 3)
        let helper = fm.currentDirectoryPath + "/build/shellstar-browser"
        guard fm.isExecutableFile(atPath: helper) else { fatalError("FAILED: build/shellstar-browser is there. Tests/browser-speed.sh builds it") }
        var template = Array("/private/tmp/ost.XXXXXX".utf8CString)
        guard let made = mkdtemp(&template) else { fatalError("FAILED: a short folder for the socket") }
        let folder = URL(fileURLWithPath: String(cString: made))
        scratch.append(folder)
        defer { try? fm.removeItem(at: folder) }
        let bench = try SpeedBench(helper: helper, home: temp.path, folder: folder)
        defer { bench.close() }

        var load = [0.0, 0.0, 0.0]
        getloadavg(&load, 3)
        print(String(format: "Load %.0f on %d cores, %d processes, %d rounds. Milliseconds: the middle one, then the slowest.",
                     load[0], ProcessInfo.processInfo.activeProcessorCount, ProcessTree.table().count, rounds))
        var saved: [String: Any] = ["load": load[0], "rounds": rounds]
        if parts.contains("start") { saved["start"] = try await speedStart(bench, rounds).saved }
        if parts.contains("steps") {
            for (name, path) in [("small", "/small"), ("heavy", "/heavy"), ("dev", "/dev"), ("frames", "/frames")] {
                saved[name] = try await speedSteps(bench, name, path, name == "heavy" ? max(1, rounds * 3 / 5) : rounds).saved
            }
        }
        if parts.contains("command") { await speedCommand(bench, rounds) }
        if parts.contains("places") { await speedPlaces(bench) }
        if parts.contains("person") { await speedPerson(bench) }
        if parts.contains("typing") { await speedTyping(bench) }
        if parts.contains("wait") { try await speedWait(bench, rounds) }
        if parts.contains("two") { try await speedTwo(bench, rounds) }
        if parts.contains("scenes") { try await speedScenes(bench) }
        if let file = environment["SHELLSTAR_SPEED_FILE"], let data = try? JSONSerialization.data(withJSONObject: saved, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: file))
        }
    }

    /// The first call of a chat that has no page yet: from the harness's line to the page, and to the answer.
    private static func speedStart(_ bench: SpeedBench, _ rounds: Int) async throws -> SpeedTable {
        var table = SpeedTable()
        for round in 0 ... rounds {
            let index = try bench.chat("Start \(round)")
            let begun = ContinuousClock.now
            let step = round == 0 ? "the app's first" : "a chat's first"
            var came: ContinuousClock.Instant?
            let watch = Task { @MainActor in
                while !Task.isCancelled, came == nil {
                    if (bench.page(index)?.generation ?? 0) > 0 { came = .now }
                    try? await Task.sleep(for: .milliseconds(1))
                }
            }
            await bench.call(index, step, "open", ["url": bench.server.url("/small")], into: &table)
            watch.cancel()
            if let made = bench.made, let came {
                let row = table.rows.firstIndex { $0.step == step }!
                table.rows[row].parts["tab made at", default: SpeedFigures()].values.append(milliseconds(begun, made))
                table.rows[row].parts["page there at", default: SpeedFigures()].values.append(milliseconds(begun, came))
            }
            bench.hub.close(bench.chats[index].chat.id)
        }
        table.printed("The first page of a chat")
        for row in table.rows {
            print("  \(row.step): tab made after \(Int(row.parts["tab made at"]?.middle ?? 0)) ms, page there after \(Int(row.parts["page there at"]?.middle ?? 0)) ms")
        }
        return table
    }

    /// The steps an agent takes, on one page.
    private static func speedSteps(_ bench: SpeedBench, _ name: String, _ path: String, _ rounds: Int) async throws -> SpeedTable {
        var table = SpeedTable()
        let index = try bench.chat(name)
        for _ in 0 ..< rounds {
            await bench.call(index, "open", "open", ["url": bench.server.url(path)], into: &table)
            let list = await bench.call(index, "snapshot", "snapshot", into: &table).text
            guard let save = speedRef(list, "button", "Save"), let email = speedRef(list, "textbox", "Email") else {
                print("  \(name): no Save or no Email in\n\(list.prefix(600))")
                break
            }
            // What the click brings has to be in its answer.
            let clicked = await bench.call(index, "click", "click", ["ref": save], into: &table).text
            if !clicked.contains("Saved") { print("  \(name): the click's answer came before what it did") }
            await bench.call(index, "fill", "fill", ["ref": email, "text": "ada.lovelace@example.test"], into: &table)
            await bench.call(index, "press Tab", "press", ["key": "Tab"], into: &table)
            await bench.call(index, "scroll", "scroll", ["direction": "down"], into: &table)
            await bench.call(index, "wait, there already", "wait", ["text": "Save"], into: &table)
            // The hub keeps its pictures in the app's settings folder, which there is none of here: the engine is asked itself.
            if let page = bench.page(index) {
                let begun = ContinuousClock.now, data = try? await page.inner.screenshot(full: false)
                table.add("picture", total: milliseconds(begun), parts: [:], characters: data?.count ?? 0)
            }
        }
        await bench.call(index, "status", "status", into: &table)
        table.printed("\(name): \(path)")
        bench.hub.close(bench.chats[index].chat.id)
        return table
    }

    /// The helper as a command, which Pi and Hermes Agent start for each call, beside the session of the others.
    private static func speedCommand(_ bench: SpeedBench, _ rounds: Int) async {
        guard let index = try? bench.chat("Command") else { return }
        var table = SpeedTable()
        await bench.call(index, "open", "open", ["url": bench.server.url("/small")], into: &table)
        bench.extra = [(id: bench.chats[index].chat.id, leader: getpid())]
        var bare = SpeedFigures(), help = SpeedFigures(), command = SpeedFigures(), session = SpeedFigures(), walk = SpeedFigures()
        for _ in 0 ..< rounds * 3 {
            bare.values.append(await speedRun("/usr/bin/true", [], home: bench.home).ms)
            help.values.append(await speedRun(bench.helper, ["help"], home: bench.home).ms)
            command.values.append(await speedRun(bench.helper, ["status", "--socket", bench.socket.path], home: bench.home).ms)
            let answer = await bench.chats[index].session.call("status")
            session.values.append(milliseconds(answer.sent, answer.got))
            let begun = ContinuousClock.now
            _ = ProcessTree.table()
            walk.values.append(milliseconds(begun))
        }
        bench.extra = []
        print("\nThe way to the app and back, with nothing to do in the page (status)")
        for (name, figures) in [("over a session that stays open", session), ("as a command, a new process each time", command),
                                ("  of it the helper's own start (help)", help), ("  of it any program's start (true)", bare),
                                ("the list of every process, for which chat asks", walk)] {
            print("  " + name.padding(toLength: 48, withPad: " ", startingAt: 0) + String(format: "%6.1f ms, slowest %5.1f", figures.middle, figures.slowest))
        }
    }

    /// How often a page's timers and animation frames run in a window that is not in view.
    private static func speedPlaces(_ bench: SpeedBench) async {
        guard let index = try? bench.chat("Places") else { return }
        var table = SpeedTable()
        await bench.call(index, "open", "open", ["url": bench.server.url("/small")], into: &table)
        guard let tab = bench.page(index)?.tab else { return }
        print("\nA page out of view, in one second")
        if let words = await speedPace(tab) { print("  " + words) }
    }
    static func speedPace(_ tab: BrowserTab) async -> String? {
        try? await tab.evaluate("""
            const seen = { frames: 0, timers: 0, chain: 0 }, begun = performance.now()
            const frame = () => { seen.frames++; requestAnimationFrame(frame) }
            requestAnimationFrame(frame)
            const timer = setInterval(() => seen.timers++, 10)
            const link = () => { seen.chain++; setTimeout(link, 0) }
            link()
            await new Promise((done) => setTimeout(done, 1000))
            clearInterval(timer)
            return document.visibilityState + ': ' + seen.frames + ' animation frames, ' + seen.timers + ' ticks of a 10 ms timer, ' + seen.chain
                + ' timers of 0 ms in a row, and a wait of 1,000 ms took ' + Math.round(performance.now() - begun)
            """, in: .page) as? String
    }

    /// How long after a text has come `wait` says so, and the same for `wait_for` of a click.
    private static func speedWait(_ bench: SpeedBench, _ rounds: Int) async throws {
        bench.server.put("/slowly", title: "Slowly", """
            <button onclick="setTimeout(show, 700)">Go</button><p id="out"></p>
            <script>const show = () => { document.getElementById('out').textContent = 'Ready now'; window.came = Date.now() }; setTimeout(show, 700 + Math.random() * 200)</script>
            """)
        let index = try bench.chat("Wait")
        var late = SpeedFigures()
        for _ in 0 ..< rounds * 2 {
            await bench.chats[index].session.call("open", ["url": bench.server.url("/slowly")])
            let answer = await bench.chats[index].session.call("wait", ["text": "Ready now"])
            let got = Date.now.timeIntervalSince1970 * 1000 - milliseconds(answer.got)
            if let came = try? await bench.page(index)?.tab.evaluate("return window.came", in: .page) as? Double { late.values.append(got - came) }
        }
        print(String(format: "\nwait answers %.0f ms after the text has come, slowest %.0f", late.middle, late.slowest))
    }

    /// The person's own use: a key in a field, and a drag of the pane's width, in the pane's own page view.
    private static func speedPerson(_ bench: SpeedBench) async {
        print("\nThe person's own use")
        for path in ["/small", "/heavy"] {
            guard let index = try? bench.chat("Person \(path)") else { return }
            let opened = await bench.chats[index].session.call("open", ["url": bench.server.url(path)])
            guard let page = bench.page(index), let email = speedRef(opened.text, "textbox", "Email") else { return }
            await bench.chats[index].session.call("click", ["ref": email])
            var keys = SpeedFigures(), step = SpeedFigures(), settled = SpeedFigures()
            for _ in 0 ..< 20 {
                let begun = ContinuousClock.now
                await page.tab.type("a")
                keys.values.append(milliseconds(begun))
            }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let container = BrowserPageContainer(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
            window.contentView?.addSubview(container)
            container.show(page.tab, label: "Codex")
            for _ in 0 ..< 3 {
                for width in stride(from: 900.0, through: 420.0, by: -8) {
                    let begun = ContinuousClock.now
                    container.setFrameSize(NSSize(width: width, height: 700))
                    container.layoutSubtreeIfNeeded()
                    step.values.append(milliseconds(begun))
                    // As fast as a display draws while a hand drags.
                    try? await Task.sleep(for: .milliseconds(8))
                }
                let begun = ContinuousClock.now
                while (try? await page.tab.evaluate("return innerWidth", in: .page)) as? Double != page.tab.webView.frame.width, milliseconds(begun) < 3000 {}
                settled.values.append(milliseconds(begun))
            }
            container.release()
            window.close()
            print(String(format: "  %@: a key %.1f ms, slowest %.0f; one step of a drag %.2f ms of the app's main thread, slowest %.1f; the page has the last width %.0f ms after",
                         path, keys.middle, keys.slowest, step.middle, step.slowest, settled.middle))
        }
    }

    /// What typing costs by the length of the text, key by key as the agent types, and inserted whole.
    private static func speedTyping(_ bench: SpeedBench) async {
        bench.server.put("/typing", title: "Typing", """
            <input id="line" aria-label="Line" style="width:300px"><textarea id="area" aria-label="Area" rows="8" cols="60"></textarea>
            <script>window.keys = 0; addEventListener('keydown', () => window.keys++)</script>
            """)
        guard let index = try? bench.chat("Typing") else { return }
        await bench.chats[index].session.call("open", ["url": bench.server.url("/typing")])
        guard let tab = bench.page(index)?.tab else { return }
        print("\nTyping, by the length of the text")
        for field in ["line", "area"] {
            for (length, whole) in [(24, false), (100, false), (300, false), (1000, false), (1000, true)] {
                let text = String(String(repeating: "All work and no play makes a long text. ", count: 25).prefix(length))
                _ = try? await tab.evaluate("const f = document.getElementById(field); f.value = ''; f.focus(); window.keys = 0", arguments: ["field": field], in: .page)
                let begun = ContinuousClock.now
                if whole { tab.webView.insertText(text) } else { await tab.type(text) }
                var held = 0
                while held < length, milliseconds(begun) < 20_000 {
                    held = (try? await tab.evaluate("return document.getElementById(field).value.length", arguments: ["field": field], in: .page)) as? Int ?? 0
                }
                let took = milliseconds(begun), seen = (try? await tab.evaluate("return window.keys", in: .page)) as? Int ?? 0
                print(String(format: "  %@: %d characters%@ %.0f ms, %.1f each; the field holds %d, the page saw %d keys", field, length, whole ? " inserted whole" : "", took,
                             took / Double(length), held, seen))
            }
        }
    }

    /// Two chats at work at once, against one alone.
    private static func speedTwo(_ bench: SpeedBench, _ rounds: Int) async throws {
        let first = try bench.chat("One"), second = try bench.chat("Two")
        func work(_ index: Int) async -> SpeedFigures {
            var figures = SpeedFigures()
            let opened = await bench.chats[index].session.call("open", ["url": bench.server.url("/small")])
            guard let save = speedRef(opened.text, "button", "Save") else { return figures }
            for _ in 0 ..< rounds * 2 {
                let answer = await bench.chats[index].session.call("click", ["ref": save])
                figures.values.append(milliseconds(answer.sent, answer.got))
            }
            return figures
        }
        let alone = await work(first)
        async let one = work(first)
        async let two = work(second)
        let both = await [one, two]
        print("\nA click with one chat at work, and with two at once")
        print(String(format: "  alone %.0f ms, slowest %.0f; at once %.0f and %.0f ms, slowest %.0f", alone.middle, alone.slowest, both[0].middle, both[1].middle,
                     max(both[0].slowest, both[1].slowest)))
    }

    /// What a page does after a click, in the ways pages do it, and whether the click's answer already shows it.
    private static func speedScenes(_ bench: SpeedBench) async throws {
        bench.server.put("/slow", .init(type: "application/json", body: "{}", delay: 0.4))
        bench.server.put("/slower", .init(type: "application/json", body: "{}", delay: 1.2))
        bench.server.put("/late", .init(body: "<!doctype html><title>Late</title><h1>Done</h1>", delay: 0.5))
        bench.server.put("/part.js", .init(type: "text/javascript", body: "export const show = () => done()", delay: 0.08))
        bench.server.put("/styled.css", .init(type: "text/css", body: "p{color:red}", delay: 0.15))
        /// Its name, what the click does, and whether the answer ought to have it.
        let scenes: [(String, String, Bool)] = [
            ("at once", "done()", true),
            ("in a promise", "Promise.resolve().then(() => 0).then(done)", true),
            ("in a message (React)", "const c = new MessageChannel(); c.port1.onmessage = done; c.port2.postMessage(0)", true),
            ("in the next frame", "requestAnimationFrame(() => requestAnimationFrame(done))", true),
            ("when idle", "(window.requestIdleCallback || setTimeout)(done)", true),
            ("after 0 ms", "setTimeout(done, 0)", true),
            ("after 100 ms", "setTimeout(done, 100)", true),
            ("after 250 ms", "setTimeout(done, 250)", true),
            ("after 400 ms", "setTimeout(done, 400)", true),
            ("after 800 ms", "setTimeout(done, 800)", false),
            ("a chain of 3 timers of 90 ms", "setTimeout(() => setTimeout(() => setTimeout(done, 90), 90), 90)", true),
            ("a fetch of 60 ms", "fetch('/api/save').then(done)", true),
            ("a fetch of 400 ms", "fetch('/slow').then(done)", true),
            ("a fetch of 1,200 ms", "fetch('/slower').then(done)", true),
            ("three fetches in a row", "fetch('/api/save').then(() => fetch('/api/save')).then(() => fetch('/api/save')).then(done)", true),
            ("300 ms, then a fetch", "setTimeout(() => fetch('/api/save').then(done), 300)", true),
            ("a fetch, then 150 ms", "fetch('/api/save').then(() => setTimeout(done, 150))", true),
            ("an XHR of 60 ms", "const x = new XMLHttpRequest(); x.open('GET', '/api/save'); x.onload = done; x.send()", true),
            ("a module loaded late", "import('/part.js?' + Math.random()).then((m) => m.show())", true),
            ("a style sheet loaded late", "const l = document.createElement('link'); l.rel = 'stylesheet'; l.href = '/styled.css?' + Math.random(); l.onload = done; document.head.append(l)", true),
            ("a transition of 200 ms", "const b = document.getElementById('box'); b.style.opacity = 0; b.ontransitionend = done", true),
            ("another page", "location.href = '/late'", true),
            ("another page after 150 ms", "setTimeout(() => location.href = '/late', 150)", true),
            ("another page after a fetch", "fetch('/api/save').then(() => location.href = '/late')", true),
            ("a push 150 ms later", "fetch('/push')", true),
            ("a worker that takes 150 ms", "const w = new Worker(URL.createObjectURL(new Blob(['onmessage = () => setTimeout(() => postMessage(0), 150)']))); w.onmessage = done; w.postMessage(0)", true),
            ("nothing at all", "", false),
            ("a page that asks on and on", "done(); setInterval(() => fetch('/api/save'), 100)", true),
            ("a clock that ticks", "done(); setInterval(() => out.dataset.time = Date.now(), 50)", true),
            ("an animation without end", "done(); const turn = () => { document.getElementById('box').style.width = (Date.now() % 100) + 'px'; requestAnimationFrame(turn) }; turn()", true),
        ]
        print("\nWhat a click sets off, and whether its answer has it")
        let index = try bench.chat("Scenes")
        var missed = 0, sum = 0.0
        for (name, code, wanted) in scenes {
            bench.server.put("/scene", title: "Scene", """
                <button onclick="go()">Go</button><p id="out" role="status"></p><div id="box" style="width:10px;height:10px;opacity:1;transition:opacity .2s;background:red"></div>
                <script>const out = document.getElementById('out'); new EventSource('/hot').onmessage = () => done(); window.done = () => { out.textContent = 'Done' }; function go() { \(code) }</script>
                """)
            var took = SpeedFigures(), seen = 0
            for _ in 0 ..< 3 {
                let opened = await bench.chats[index].session.call("open", ["url": bench.server.url("/scene")])
                guard let ref = speedRef(opened.text, "button", "Go") else { print("  no button: \(opened.text.prefix(200))"); continue }
                let answer = await bench.chats[index].session.call("click", ["ref": ref])
                took.values.append(milliseconds(answer.sent, answer.got))
                if answer.text.contains("Done") { seen += 1 }
            }
            sum += took.middle
            if wanted, seen < 3 { missed += 1 }
            print("  " + name.padding(toLength: 32, withPad: " ", startingAt: 0) + String(format: "%6.0f ms, slowest %5.0f   ", took.middle, took.slowest)
                  + (seen == 3 ? "seen" : seen == 0 ? "NOT SEEN" : "seen \(seen) of 3") + (wanted ? "" : " (not expected)"))
        }
        print(String(format: "  Not seen though expected: %d of %d. The middle times add up to %.0f ms.", missed, scenes.count, sum))
    }
}
