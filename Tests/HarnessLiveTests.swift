import Foundation
import Synchronization

// The live check: a real harness, the canned model servers of Tests/live, and the app's own engine through the seven
// things every chat does. Tests/live/run.sh sets it up and starts it, in a virtual machine only. What the harness wrote
// is reduced to its shape, the kinds of its messages and the names and types of their members, and compared with what was
// recorded when its engine was made: a step that fails is red, something new or missing in the shape yellow, else green.

/// The kinds of messages a harness writes, with the names and types of what is in each, and no value.
struct LiveShape: Equatable {
    /// "session/update tool_call  rawInput: object", one for each kind and member.
    private(set) var lines: Set<String> = []
    /// The app's requests by their ids, which an answer is named by.
    private var asked: [String: String] = [:]

    /// Members whose own members are the model's, the project's or the Mac's, and not the protocol's.
    private static let open: Set<String> = [
        "input", "rawInput", "rawOutput", "arguments", "args", "partialResult", "structuredContent", "tool_use_result", "modelUsage",
        "model_usage_since_last_result", "_meta", "inputSchema", "schema", "commandActions", "result", "details", "tools", "skills", "agents",
        "slash_commands", "commands", "models", "configOptions", "availableModels", "availableModes", "mcp_servers", "plugins", "memory_files",
    ]

    init() {}
    /// Of a recording's lines: "> " the app's, "< " the harness's, and in Pi's and the ACP agents' alike.
    init(recording text: String) { for line in text.split(separator: "\n") { take(line) } }

    mutating func take(_ line: some StringProtocol) {
        let mine = line.hasPrefix("> ")
        guard mine || line.hasPrefix("< "),
              let message = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(2).utf8))) as? [String: Any] else { return }
        let id = message["id"].map { "\($0)" } ?? message["request_id"] as? String
        if mine {
            if let id, let name = message["method"] as? String ?? (message["request"] as? [String: Any])?["subtype"] as? String ?? message["type"] as? String { asked[id] = name }
            return
        }
        let kind = kind(of: message)
        lines.insert(kind)
        members(of: message, at: "", in: kind, depth: 0)
    }

    /// What a message is, in its protocol's own words.
    private func kind(of message: [String: Any]) -> String {
        func word(_ value: Any?, _ key: String) -> String? { (value as? [String: Any])?[key] as? String }
        if let method = message["method"] as? String {
            let params = message["params"]
            let more = word((params as? [String: Any])?["update"], "sessionUpdate") ?? word((params as? [String: Any])?["item"], "type")
            return [message["id"] == nil ? method : "request " + method, more].compactMap { $0 }.joined(separator: " ")
        }
        guard let type = message["type"] as? String else {
            let answered = message["id"].flatMap { asked["\($0)"] } ?? "?"
            return (message["error"] == nil ? "answer to " : "refusal of ") + answered
        }
        let response = message["response"] as? [String: Any]
        let words = [type, message["subtype"] as? String, word(message["event"], "type"),
                     word((message["event"] as? [String: Any])?["delta"], "type"), word((message["event"] as? [String: Any])?["content_block"], "type"),
                     word(message["request"], "subtype"), response.flatMap { ($0["request_id"] as? String).flatMap { asked[$0] } }, response?["subtype"] as? String,
                     word(message["assistantMessageEvent"], "type"), message["command"] as? String]
        return words.compactMap { $0 }.joined(separator: " ")
    }

    private mutating func members(of value: Any, at path: String, in kind: String, depth: Int) {
        switch value {
        case let object as [String: Any]:
            for (key, member) in object where depth < 6 {
                // A name that no protocol would have, such as a file's or a model's, stands for any.
                let name = ChatUnread.plain(key) ? key : "*"
                let here = path.isEmpty ? name : path + "." + name
                lines.insert("\(kind)  \(here): \(Self.type(member))")
                // The answer of a JSON-RPC program is under a name that a tool's result has too.
                if !Self.open.contains(key) || path.isEmpty && key == "result" && kind.hasPrefix("answer") { members(of: member, at: here, in: kind, depth: depth + 1) }
            }
        case let list as [Any]:
            for member in list where depth < 6 { members(of: member, at: path + "[]", in: kind, depth: depth + 1) }
        default: break
        }
    }
    private static func type(_ value: Any) -> String {
        switch value {
        case is NSNull: "null"
        case let number as NSNumber: CFGetTypeID(number) == CFBooleanGetTypeID() ? "bool" : "number"
        case is String: "string"
        case is [Any]: "list"
        default: "object"
        }
    }

    /// What this shape has and `other` has not. A kind that is new is said once, without its members. A member that may be
    /// null is no news.
    func beyond(_ other: LiveShape) -> [String] {
        func kind(_ line: String) -> String { line.range(of: "  ").map { String(line[..<$0.lowerBound]) } ?? line }
        let kinds = Set(other.lines.filter { !$0.contains("  ") })
        return lines.subtracting(other.lines).filter { line in
            let own = kind(line)
            if !line.contains("  ") { return true }
            return kinds.contains(own) && !line.hasSuffix(": null")
        }.sorted()
    }
    mutating func add(_ other: LiveShape) { lines.formUnion(other.lines) }

    /// The recordings that the harness's engine was made with.
    static func recorded(_ harness: String) throws -> LiveShape {
        let root = "Tests/Fixtures/"
        let files: [String] = switch harness {
        case "claude", "codex", "pi":
            try fm.contentsOfDirectory(atPath: root + folder(harness)).map { folder(harness) + "/" + $0 }
        default: try fm.contentsOfDirectory(atPath: root + "acp").filter { $0 == harness + ".jsonl" || $0.hasPrefix(harness + "-") }.map { "acp/" + $0 }
        }
        var shape = LiveShape()
        for file in files.sorted() where file.hasSuffix(".jsonl") && !file.hasSuffix("transcript.jsonl") {
            shape.add(LiveShape(recording: try String(contentsOfFile: root + file, encoding: .utf8)))
        }
        return shape
    }
    private static func folder(_ harness: String) -> String {
        ["claude": "claude-stream/recorded", "codex": "codex-app-server/recorded"][harness] ?? harness
    }
}

/// How a live check ended.
enum LiveResult: Equatable {
    case green
    /// Every step went, and the shape is not the one that was recorded.
    case yellow
    case red

    init(failed: Int, new: [String], missing: [String]) { self = failed > 0 ? .red : new.isEmpty && missing.isEmpty ? .green : .yellow }
    var word: String { switch self { case .green: "green"; case .yellow: "yellow"; case .red: "red" } }
    /// Tests/live/run.sh's exit status. 2 is its own, for a harness it could not install or start.
    var status: Int32 { switch self { case .green: 0; case .red: 1; case .yellow: 4 } }
}

/// The wire between the engine and the harness, written down as the fixtures have it.
private final class LiveWire: Sendable {
    private let lines = Mutex<[String]>([])
    var text: String { lines.withLock { $0.joined(separator: "\n") + "\n" } }
    func add(_ line: String) { lines.withLock { $0.append(line) } }

    func output(of pipe: ChatPipe) -> AsyncStream<ChatPipe.Output> {
        let (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self), upstream = pipe.output
        Task.detached { [self] in
            for await piece in upstream {
                switch piece {
                case .line(let data): add("< " + String(decoding: data, as: UTF8.self))
                case .errorLine(let text): add("! " + text)
                case .overlong(let size): add("# a line of \(size) bytes")
                case .ended(let status): add("= \(status)")
                }
                continuation.yield(piece)
            }
            continuation.finish()
        }
        return output
    }
    func sending(to pipe: ChatPipe) -> @Sendable (Data) -> Bool {
        { [self] data in
            add("> " + String(decoding: data, as: UTF8.self))
            return pipe.send(data)
        }
    }
}

extension Tests {
    /// SHELLSTAR_TEST_ONLY=live, as Tests/live/run.sh starts it: SHELLSTAR_LIVE is the harness, SHELLSTAR_LIVE_COMMAND its
    /// command as a JSON array, where "{words}" stands for the engine's words, SHELLSTAR_LIVE_ENV a file with its
    /// environment as a JSON object, SHELLSTAR_LIVE_PROJECT the folder it works in and SHELLSTAR_LIVE_OUT the folder that
    /// gets wire.jsonl and shape.txt. SHELLSTAR_LIVE_SHAPE is the shape of an earlier green run, where there is one: what
    /// it has and this run has not is missing. One line to a step, "LIVE claude 3 allowed ok …", and the result last.
    @MainActor static func harnessLive() async throws {
        let given = ProcessInfo.processInfo.environment
        guard virtual else { print("LIVE: real harnesses run only in a virtual machine"); exit(2) }
        guard let harness = given["SHELLSTAR_LIVE"], ChatSurface.offered(harness), let project = given["SHELLSTAR_LIVE_PROJECT"], let out = given["SHELLSTAR_LIVE_OUT"],
              let command = given["SHELLSTAR_LIVE_COMMAND"].flatMap({ try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }), !command.isEmpty,
              var values = given["SHELLSTAR_LIVE_ENV"].flatMap(fm.contents).flatMap({ try? JSONDecoder().decode([String: String].self, from: $0) }) else {
            print("LIVE: SHELLSTAR_LIVE, _COMMAND, _ENV, _PROJECT and _OUT are needed")
            exit(2)
        }
        // What the app adds to the harness's environment in the Chat view.
        if harness == "claude" { values.merge(ClaudeStreamEngine.environment) { $1 } }
        if AcpHarness.harnesses.contains(harness) { values.merge(try AcpHarness.environment(harness, existing: values, folder: project)) { $1 } }
        let environment = values.map { "\($0.key)=\($0.value)" }, wire = LiveWire()
        let start: @Sendable ([String], String) throws -> ChatPipe = { words, folder in
            try ChatPipe.start(command.flatMap { $0 == "{words}" ? words : [$0] }, environment: environment, directory: folder)
        }
        func chat(_ session: String? = nil) -> ChatSessionController {
            ChatSessionController(harness: harness, folder: project, model: "demo-model", permission: .ask, session: session) { _ in
                switch harness {
                case "claude": return ClaudeStreamEngine { begun, words in
                    // The conversation to go on with is the launcher script's to pass, after the words for the pipes.
                    let pipe = try start(words + (begun.resume.map { ["--resume", $0] } ?? []), begun.folder)
                    return ClaudeStreamLink(output: wire.output(of: pipe), send: wire.sending(to: pipe), interrupt: { pipe.interrupt() }, stop: { _ = await pipe.stop() })
                }
                case "codex": return CodexAppServerEngine { begun, words in
                    let pipe = try start(words, begun.folder)
                    return .init(output: wire.output(of: pipe), send: wire.sending(to: pipe), stop: { _ = await pipe.stop() })
                }
                case "pi": return PiRpcEngine(files: out) { begun, words in
                    let pipe = try start(words, begun.folder)
                    return .init(output: wire.output(of: pipe), send: wire.sending(to: pipe), stop: { _ = await pipe.stop() })
                }
                default: return AcpEngine(harness: harness) { begun, words in
                    let pipe = try start(words, begun.folder)
                    return .init(output: wire.output(of: pipe), send: wire.sending(to: pipe), stop: { _ = await pipe.stop() })
                }
                }
            }
        }
        var failed = 0, step = 0, answered: Set<String> = []
        func say(_ name: String, _ fine: Bool, _ detail: String = "") {
            step += 1
            if !fine { failed += 1 }
            print("LIVE \(harness) \(step) \(name) \(fine ? "ok" : "FAIL")\(detail.isEmpty ? "" : " " + detail)")
            fflush(stdout)
        }
        func until(_ limit: Duration = .seconds(90), _ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + limit
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return true
        }
        /// Sends a prompt and answers what it asks with `option`, until its turn has ended. Returns how many it asked.
        func turn(_ chat: ChatSessionController, _ prompt: String, _ option: ChatApproval.Option = .once) async -> (asked: Int, ended: Bool) {
            let before = chat.turns.count { $0.stop != nil }
            do { try await chat.send(prompt) } catch { return (0, false) }
            var asked = 0
            let ended = await until {
                if let pending = chat.pendingApproval, !answered.contains(pending.id) {
                    answered.insert(pending.id)
                    asked += 1
                    Task { try? await chat.approve(pending.id, option) }
                }
                return chat.turns.count { $0.stop != nil } > before || !chat.active
            }
            return (asked, ended && chat.active)
        }
        func last(_ chat: ChatSessionController) -> String {
            let turn = chat.turns.last
            let words = turn?.items.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } }.joined(separator: " ") ?? ""
            return "stop \(turn?.stop.map { "\($0)" } ?? "-") said \(words.prefix(60).debugDescription)" + (chat.unfollowed.map { " NOT FOLLOWED: \($0.loss)" } ?? "")
        }
        func file(_ name: String) -> String? { try? String(contentsOfFile: project + "/" + name, encoding: .utf8) }
        // Claude Code takes whole paths alone.
        func path(_ name: String) -> String { harness == "claude" ? project + "/" + name : name }
        let run = harness == "claude" ? "bash" : "cmd"

        let first = chat()
        first.begin()
        _ = await until { first.running || !first.active }
        say("start", first.running && first.unfollowed == nil, "\(first.phase)")
        _ = await turn(first, "Say hello")
        say("words", first.turns.last?.stop == .endTurn && last(first).contains("Hello") && first.unfollowed == nil, last(first))
        // Hermes Agent asks before edits, and runs commands without.
        let asks = harness != "hermes"
        var went = await turn(first, "[\(run) echo made > made.txt && echo made] Run it")
        say("allowed", went.ended && file("made.txt") != nil && (went.asked > 0 || !asks), "asked \(went.asked) \(last(first))")
        went = await turn(first, "[\(run) echo no > denied.txt] Run this one", .deny)
        say("denied", went.ended && (file("denied.txt") == nil && went.asked > 0 || !asks), "asked \(went.asked) \(last(first))")
        went = await turn(first, harness == "codex" ? "[patch added.txt] Add the file" : "[edit \(path("edit-me.txt"))] Edit the file")
        let edited = harness == "codex" ? file("added.txt") != nil : file("edit-me.txt")?.contains("edited line") == true
        say("edit", went.ended && edited && !first.changes.isEmpty, "asked \(went.asked) changes \(first.changes.flatMap(\.files).count) \(last(first))")
        let turns = first.turns.count
        Task { try? await first.send("[slow] Write a long story") }
        _ = await until(.seconds(60)) { first.turns.count > turns && first.turns.last?.items.contains { if case .assistant(let text) = $0.content { text.text.count > 20 } else { false } } == true }
        await first.stop()
        _ = await until(.seconds(20)) { first.turns.last?.stop != nil && !first.busy }
        say("stop", first.turns.last?.stop == .cancelled && first.running, last(first))
        let session = first.session
        await first.end()

        let second = chat(session)
        _ = await turn(second, "After going on, say hello")
        say("resume", session != nil && second.session == session && second.turns.last?.stop == .endTurn && last(second).contains("Hello"), last(second))
        await second.end()

        for line in first.following.unread.lines + second.following.unread.lines { print("LIVE \(harness) unread \(line)") }
        let text = wire.text, shape = LiveShape(recording: text)
        try text.write(toFile: out + "/wire.jsonl", atomically: true, encoding: .utf8)
        try (shape.lines.sorted().joined(separator: "\n") + "\n").write(toFile: out + "/shape.txt", atomically: true, encoding: .utf8)
        let earlier = given["SHELLSTAR_LIVE_SHAPE"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }.map(LiveShape.init(kept:))
        let new = shape.beyond(try earlier ?? LiveShape.recorded(harness)), missing = earlier?.beyond(shape) ?? []
        for line in new { print("LIVE \(harness) new \(line)") }
        for line in missing { print("LIVE \(harness) missing \(line)") }
        let result = LiveResult(failed: failed, new: new, missing: missing)
        print("LIVE \(harness) RESULT \(result.word) \(failed) of \(step) steps failed, \(new.count) new, \(missing.count) missing")
        exit(result.status)
    }

    /// Whether this is a virtual machine: only there does a real harness run.
    private static var virtual: Bool {
        var present: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.hv_vmm_present", &present, &size, nil, 0) == 0 && present == 1
    }

    /// What of the live check needs no harness: shapes, and how they are compared.
    static func liveShapes() throws {
        let known = LiveShape(recording: """
            > {"id":1,"method":"turn/start","params":{}}
            < {"id":1,"result":{"turn":{"id":"t1"}}}
            < {"method":"item/completed","params":{"item":{"type":"agentMessage","text":"the words","n":1}}}
            """)
        check(known.lines.contains("answer to turn/start") && known.lines.contains("item/completed agentMessage  params.item.n: number")
              && !known.lines.contains { $0.contains("the words") }, "Live: a shape has the kinds, names and types, and no value: \(known.lines.sorted())")
        let next = LiveShape(recording: """
            > {"id":7,"method":"turn/start","params":{}}
            < {"id":7,"result":{"turn":{"id":"t9"}}}
            < {"method":"item/completed","params":{"item":{"type":"agentMessage","text":"others","n":"1","more":null}}}
            < {"method":"turn/finished2","params":{"/Users/person/a.txt":1}}
            """)
        check(next.beyond(known) == ["item/completed agentMessage  params.item.n: string", "turn/finished2"] && known.beyond(known).isEmpty,
              "Live: another type of a member and a new kind are new, each once: \(next.beyond(known))")
        check(known.beyond(next) == ["item/completed agentMessage  params.item.n: number"] && !next.lines.contains { $0.contains("person") },
              "Live: and what went is missing, with no file's name in it")
        check(LiveShape(kept: known.lines.sorted().joined(separator: "\n")).beyond(known).isEmpty
              && known.beyond(LiveShape(kept: known.lines.sorted().joined(separator: "\n") + "\n")).isEmpty, "Live: a shape that was kept reads back")
        check(LiveResult(failed: 0, new: [], missing: []) == .green && LiveResult(failed: 0, new: ["a"], missing: []) == .yellow
              && LiveResult(failed: 0, new: [], missing: ["a"]) == .yellow && LiveResult(failed: 1, new: ["a"], missing: []) == .red
              && Set([LiveResult.green, .yellow, .red].map(\.status)) == [0, 1, 4], "Live: a failed step is red, another shape yellow")
        for harness in ChatSurface.harnesses.sorted() {
            let shape = try LiveShape.recorded(harness)
            check(shape.lines.count > 30, "Live: \(harness) has a recorded shape to compare with (\(shape.lines.count) lines)")
        }
        // The script sets up every harness the Chat view drives, installed as the app says it is.
        let script = try String(contentsOfFile: "Tests/live/run.sh", encoding: .utf8)
        let missing = Harness.known.filter { harness in
            let way = harness.package.isEmpty || harness.id == "omp" ? harness.install.split(separator: " ").last { $0.hasPrefix("https://") || $0 == "mistral-vibe" } : harness.package[...]
            return ChatSurface.offered(harness.id) && !(script.contains("\n  \(harness.id))") && way.map { script.contains("from_npm \($0) ") || script.contains($0) } == true)
        }
        check(missing.isEmpty, "Live: Tests/live/run.sh installs and starts every harness of the Chat view as the app does: \(missing.map(\.id))")
    }
}

extension LiveShape {
    /// One that was written down as shape.txt.
    init(kept text: String) {
        self.init()
        for line in text.split(separator: "\n") { insert(String(line)) }
    }
    private mutating func insert(_ line: String) { lines.insert(line) }
}
