import Foundation
import Synchronization

// Harness updates that don't break the app: the versions it was checked with and their words, a harness the Chat view
// can't follow, and the memory of it. SHELLSTAR_TEST_ONLY=harnessupdates runs these alone.

/// A made-up program of one of the four protocols, whose first answer, words, turn's end or request are not what the app
/// knows.
private final class OddHarness: Sendable {
    enum Way: Equatable, CaseIterable, Sendable {
        /// As the app knows it.
        case usual
        /// The first request is refused, answered in another form, or not at all.
        case refuses, reshapes, silent
        /// The reply's words come under another name, or the turn's end does.
        case renamedWords, renamedEnd
        /// It asks the app something the app does not know, and then replies as usual.
        case asks
    }
    static let harnesses = ["claude", "codex", "opencode", "pi"]
    /// What no detail may hold: it is in every message the app does not know.
    static let secret = "sk-live-0123456789abcdef", place = "/Users/person/private/plan.txt"

    let harness: String, way: Way
    private let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation
    private struct State { var log: [String] = [], over = false }
    private let state = Mutex(State())

    init(_ harness: String, _ way: Way) {
        self.harness = harness
        self.way = way
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
    }

    var log: [String] { state.withLock { $0.log } }
    var over: Bool { state.withLock { $0.over } }
    func say(_ line: String) { continuation.yield(.line(Data(line.utf8))) }
    private func stop() {
        guard state.withLock({ state in defer { state.over = true }; return !state.over }) else { return }
        continuation.yield(.ended(128 + SIGHUP))
        continuation.finish()
    }
    private func take(_ data: Data) -> Bool {
        let line = String(decoding: data, as: UTF8.self)
        guard state.withLock({ state in if !state.over { state.log.append(line) }; return !state.over }) else { return false }
        guard let said = AcpJSON.parse(line) else { return true }
        switch harness {
        case "claude": claude(said)
        case "codex": codex(said)
        case "pi": pi(said)
        default: acp(said)
        }
        return true
    }

    func engine(patience: Duration = .seconds(20)) -> any ChatEngine {
        let output = output, send: @Sendable (Data) -> Bool = { self.take($0) }, stop: @Sendable () async -> Void = { self.stop() }
        switch harness {
        case "claude": return ClaudeStreamEngine(patience: patience, grace: .milliseconds(50)) { _, _ in
            ClaudeStreamLink(output: output, send: send, interrupt: { self.stop(); return true }, stop: stop)
        }
        case "codex": return CodexAppServerEngine(patience: patience, grace: .milliseconds(50)) { _, _ in .init(output: output, send: send, stop: stop) }
        case "pi": return PiRpcEngine(extensionFile: "/pi-chat.js", patience: patience, grace: .milliseconds(50)) { _, _ in .init(output: output, send: send, stop: stop) }
        default: return AcpEngine(harness: harness, patience: patience, grace: .milliseconds(50)) { _, _ in .init(output: output, send: send, stop: stop) }
        }
    }

    /// The members of an unknown message that must not get into the details.
    private var private_: String { #""text":"\#(Self.secret)","path":"\#(Self.place)""# }
    private var odd: Bool { way == .renamedWords }

    // MARK: The four protocols

    private func claude(_ said: AcpJSON) {
        if said["type"]?.string == "control_request", said["request"]?["subtype"]?.string == "initialize" {
            let id = said["request_id"]?.string ?? ""
            switch way {
            case .silent: return
            case .refuses: say(#"{"type":"control_response","response":{"subtype":"error","request_id":"\#(id)","error":"No \#(Self.secret)"}}"#)
            case .reshapes: say(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{\#(private_)}}}"#)
            default: say(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[],"models":[]}}}"#)
            }
        } else if said["type"]?.string == "user", way != .refuses, way != .reshapes {
            say(#"{"type":"system","subtype":"init","cwd":"/p","session_id":"6f3e4d5c-7b8a-4d9e-8f0a-2b3c4d5e6f7a","tools":[],"model":"demo-model","permissionMode":"default"}"#)
            if way == .asks { say(#"{"type":"control_request","request_id":"q1","request":{"subtype":"may_run2",\#(private_)}}"#) }
            say(#"{"type":"assistant","message":{"id":"msg_1","role":"assistant","content":[{"type":"\#(odd ? "words2" : "text")",\#(odd ? private_ : #""text":"Hello""#)}]},"session_id":"s"}"#)
            if way == .renamedEnd { return say(#"{"type":"turn_finished2",\#(private_)}"#) }
            say(#"{"type":"result","subtype":"success","is_error":false,"session_id":"s","stop_reason":"end_turn","uuid":"r1"}"#)
        }
    }

    private func codex(_ said: AcpJSON) {
        let id = said["id"]?.text ?? "0", thread = "019b3c2e-7d10-7a51-9c1e-0a2b3c4d5e6f"
        func note(_ method: String, _ params: String) { say(#"{"method":"\#(method)","params":{"threadId":"\#(thread)",\#(params)}}"#) }
        switch said["method"]?.string {
        case "initialize"?:
            switch way {
            case .silent: return
            case .refuses: say(#"{"id":\#(id),"error":{"code":-32602,"message":"No \#(Self.secret)"}}"#)
            case .reshapes: say(#"{"id":\#(id),"result":{\#(private_)}}"#)
            default: say(#"{"id":\#(id),"result":{"userAgent":"codex/1"}}"#)
            }
        case "thread/start"?: say(#"{"id":\#(id),"result":{"thread":{"id":"\#(thread)"}}}"#)
        case "turn/start"?:
            say(#"{"id":\#(id),"result":{"turn":{"id":"t1","items":[],"status":"inProgress"}}}"#)
            note("turn/started", #""turn":{"id":"t1","items":[],"status":"inProgress"}"#)
            if way == .asks { say(#"{"id":77,"method":"item/mayRun2/request","params":{"threadId":"\#(thread)",\#(private_)}}"#) }
            if odd { note("item/agentMessage/delta2", private_) }
            note("item/completed", #""turnId":"t1","item":{"type":"\#(odd ? "agentMessage2" : "agentMessage")","id":"i1",\#(odd ? private_ : #""text":"Hello""#)}"#)
            if way == .renamedEnd { return note("turn/finished2", private_) }
            note("turn/completed", #""turn":{"id":"t1","items":[],"status":"completed"}"#)
        default:
            if said["method"] != nil, said["id"] != nil { say(#"{"id":\#(id),"result":{}}"#) }
        }
    }

    private func acp(_ said: AcpJSON) {
        let id = said["id"]?.text ?? "0"
        func update(_ body: String) { say(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{\#(body)}}}"#) }
        switch said["method"]?.string {
        case "initialize"?:
            switch way {
            case .silent: return
            case .refuses: say(#"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32601,"message":"No \#(Self.secret)"}}"#)
            case .reshapes: say(#"{"jsonrpc":"2.0","id":\#(id),"result":{\#(private_)}}"#)
            default: say(#"{"jsonrpc":"2.0","id":\#(id),"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#)
            }
        case "session/new"?: say(#"{"jsonrpc":"2.0","id":\#(id),"result":{"sessionId":"ses_1",\#(AcpScript.asking(harness))}}"#)
        case "session/prompt"?:
            if way == .asks { say(#"{"jsonrpc":"2.0","id":77,"method":"session/may_run2","params":{"sessionId":"ses_1",\#(private_)}}"#) }
            if odd { update(#""sessionUpdate":"agent_message_chunk2",\#(private_)"#) } else { update(#""sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Hello"}"#) }
            // The end of an agent's turn is the answer to the prompt, which has no name: another word for it comes beside none.
            if way == .renamedEnd { return update(#""sessionUpdate":"turn_finished2",\#(private_)"#) }
            say(#"{"jsonrpc":"2.0","id":\#(id),"result":{"stopReason":"end_turn"}}"#)
        default:
            if said["method"] != nil, said["id"] != nil { say(#"{"jsonrpc":"2.0","id":\#(id),"result":{}}"#) }
        }
    }

    private func pi(_ said: AcpJSON) {
        let id = said["id"]?.string ?? "", type = said["type"]?.string ?? ""
        func done(_ data: String) { say(#"{"id":"\#(id)","type":"response","command":"\#(type)","success":true,"data":\#(data)}"#) }
        switch type {
        case "get_state":
            switch way {
            case .silent: return
            case .refuses: say(#"{"id":"\#(id)","type":"response","command":"get_state","success":false,"error":"Unknown command \#(Self.secret)"}"#)
            case .reshapes: done("{\(private_)}")
            default: done(#"{"model":{"provider":"shellstar","id":"demo-model","input":["text"]},"sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5e","thinkingLevel":"off"}"#)
            }
        case "get_available_models": done(#"{"models":[{"provider":"shellstar","id":"demo-model"}]}"#)
        case "get_available_thinking_levels": done(#"{"levels":["off"]}"#)
        case "get_commands": done(#"{"commands":[{"name":"shellstar-mode","source":"extension"}]}"#)
        case "prompt":
            if said["message"]?.string?.hasPrefix("/shellstar-mode") == true { return done(#"{"disposition":"handled"}"#) }
            done(#"{"disposition":"started"}"#)
            say(#"{"type":"agent_start"}"#)
            if way == .asks { say(#"{"type":"extension_ui_request","id":"q1","method":"mayRun2",\#(private_)}"#) }
            say(#"{"type":"message_end","message":{"role":"assistant","content":[{"type":"\#(odd ? "words2" : "text")",\#(odd ? private_ : #""text":"Hello""#)}],"stopReason":"stop"}}"#)
            if way == .renamedEnd { return say(#"{"type":"agent_finished2",\#(private_)}"#) }
            say(#"{"type":"agent_settled"}"#)
        case "extension_ui_response": break
        default: done("{}")
        }
    }
}

extension Tests {
    static func harnessUpdates(_ temp: URL) async throws {
        unreadNames()
        try unreadRecordings()
        checkedVersions()
        try checkedGuide()
        harnessNotes()
        try unreadMemory(temp)
        followingTurns()
        for harness in OddHarness.harnesses {
            try await unfollowedStarts(harness)
            try await unfollowedTurns(harness)
            try await unknownRequests(harness)
        }
        try await unknownChoices()
        try await agentsOwnNotes()
        try await endlessHeals()
        unreadSetup()
        try liveShapes()
    }

    // MARK: Names and details

    private static func unreadNames() {
        typealias Name = ChatUnread.Name
        let names = ["turn/finished2", "session/update", "agent_message_chunk", "$/cancel_request", "_qwencode/end_turn", "item/fileChange/requestApproval",
                     "control_request", "system/api_retry", "sha256"]
        check(names.allSatisfy(ChatUnread.plain), "A protocol's names are names: \(names.filter { !ChatUnread.plain($0) })")
        let others = ["", " ", "/Users/person/plan.txt", "~/plan.txt", OddHarness.secret, "ghp_0123456789abcdefghijABCDEFGHIJ012345", "the person's words",
                      "a\nb", "6f3e4d5c-7b8a-4d9e-8f0a-2b3c4d5e6f7a", "req_0123456789", "name@example.com", String(repeating: "a", count: 40), "a//b",
                      "https://example.com/a", "a/b/c/d/e/f/g/h/i/j", "été"]
        check(others.allSatisfy { !ChatUnread.plain($0) }, "A path, a key, an id, an address or words are none: \(others.filter(ChatUnread.plain))")

        var unread = ChatUnread()
        check(unread.isEmpty && unread.lines.isEmpty, "Nothing unknown has no lines")
        for _ in 0 ..< 14 { unread.note(Name(.message, "turn/finished2")) }
        unread.note(Name(.request, "item/mayRun2"))
        unread.note(Name(.message, OddHarness.secret))
        unread.note(Name(.content, OddHarness.place))
        check(unread.lines == ["message type `turn/finished2`, 14 times", "content type with a name left out, once", "message type with a name left out, once",
                               "request `item/mayRun2`, once"], "The names with how often each came, and what is no name left out: \(unread.lines)")
        let codex = Harness.named("codex")
        let details = ChatUnfollowed.details(unread, loss: .endless, harness: codex, installed: "0.181.0", app: "1.0.0",
                                             system: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
        check(details == """
            Shellstar 1.0.0, checked with Codex 0.179.0
            macOS 27.3
            Codex 0.181.0
            The Chat view could not follow it: nothing said that the turn had ended.
            Not understood:
            - message type `turn/finished2`, 14 times
            - content type with a name left out, once
            - message type with a name left out, once
            - request `item/mayRun2`, once
            """, "Copy Details has the versions, the case and the names:\n\(details)")
        check(ChatUnfollowed.details(ChatUnread(), loss: .refused, harness: codex, installed: nil, app: "1.0.0",
                                     system: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 1))
              == "Shellstar 1.0.0, checked with Codex 0.179.0\nmacOS 27.3.1\nCodex of an unknown version\nThe Chat view could not follow it: it refused the first request.\nNothing unknown came.",
              "Without a version or a name they say so")

        // A harness that puts something new into every name does not make the list grow without end.
        var many = ChatUnread()
        for index in 0 ..< 700 { many.note(Name(.message, "a" + String(repeating: "b", count: index % 26) + "/" + ["x", "y", "z"][index % 3])) }
        check(many.names.count == ChatUnread.most && many.others > 0 && many.lines.last?.hasPrefix("others, ") == true
              && many.counts.values.reduce(0, +) + many.others == 700, "No more names than \(ChatUnread.most) are kept apart, and the others are counted")
        check(ChatUnfollowed.title("Claude Code", version: "2.1.361") == "The Chat view can’t follow Claude Code 2.1.361"
              && ChatUnfollowed.title("Claude Code", version: nil) == "The Chat view can’t follow this Claude Code", "The card's title")
    }

    /// Every line recorded of Claude Code and of Codex is one the app knows, so none of today's makes a card.
    private static func unreadRecordings() throws {
        func files(_ folder: String) throws -> [String] {
            try (fm.subpathsOfDirectory(atPath: folder)).filter { $0.hasSuffix(".jsonl") && !$0.hasSuffix("transcript.jsonl") }.map { folder + "/" + $0 }
        }
        func lines(_ file: String) throws -> [String] {
            try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix(">") && !$0.hasPrefix("#") && !$0.hasPrefix("!") }
                .map { $0.hasPrefix("< ") ? String($0.dropFirst(2)) : String($0) }
        }
        var unknown: [String] = [], read = 0
        for file in try files("Tests/Fixtures/claude-stream") {
            for line in try lines(file) {
                guard let message = ClaudeStreamMessage.decode(line: line) else { continue }
                read += 1
                unknown += message.unread.map { file + ": " + $0.words }
            }
        }
        check(read > 1000 && unknown.isEmpty, "Every recorded line of Claude Code is known (\(read) lines): \(Set(unknown).sorted().prefix(8))")
        (unknown, read) = ([], 0)
        for file in try files("Tests/Fixtures/codex-app-server") {
            for line in try lines(file) {
                switch CodexAppServer.read(Data(line.utf8)) {
                case .notification(let notification): unknown += [notification.unread].compactMap { $0.map { file + ": " + $0.words } }
                case .request(_, .unknown(let method, _)): unknown.append(file + ": request " + method)
                default: break
                }
                read += 1
            }
        }
        check(read > 500 && unknown.isEmpty, "Every recorded line of Codex is known (\(read) lines): \(Set(unknown).sorted().prefix(8))")
    }

    // MARK: Versions and their words

    private static func checkedVersions() {
        let table = ["claude": "2.1.353", "openclaw": "2026.12.12"]
        let claude = Harness.named("claude"), claw = Harness.named("openclaw")
        check(HarnessChecked.covers("2.1.353", of: "claude", checked: table) && HarnessChecked.covers("2.1.9", of: "claude", checked: table)
              && !HarnessChecked.covers("2.1.361", of: "claude", checked: table) && HarnessChecked.covers("9.9", of: "stranger", checked: table)
              && HarnessChecked.covers("19.7.0", of: "omp", checked: ["omp": "19.7"]) && !HarnessChecked.covers("19.7.1", of: "omp", checked: ["omp": "19.7"]),
              "A version is checked up to the one in the table, and a harness in no table has nothing said of it")
        func question(_ harness: Harness, _ installed: String, _ newest: String) -> String {
            HarnessChecked.question(harness, upgrade: Upgrade(harness: harness, installed: installed, newest: newest), checked: table)
        }
        check(question(claude, "2.1.346", "2.1.361")
              == "You have 2.1.346, and 2.1.361 is the newest. This Shellstar was checked with 2.1.353. A newer version usually works; if the Chat view can't follow it, chats open in the terminal instead.\n\nThis runs “claude update” in this window. Chats that are running keep the version they started with.",
              "The question before an update to a version that was not checked says so: \(question(claude, "2.1.346", "2.1.361"))")
        check(question(claude, "2.1.346", "2.1.353")
              == "You have 2.1.346, and 2.1.353 is the newest.\n\nThis runs “claude update” in this window. Chats that are running keep the version they started with.",
              "And nothing more of a checked one")
        check(question(claw, "2026.12.1", "2027.1.1").contains("A newer version usually works.\n\n") && !question(claw, "2026.12.1", "2027.1.1").contains("Chat view")
              && HarnessChecked.question(claude, upgrade: nil).hasPrefix("This runs “claude update”"),
              "A harness that runs only in its terminal has no word of the Chat view, and without versions there are none")
        check(HarnessChecked.tooltip("claude", installed: "2.1.361", checked: table) == "You have 2.1.361. This Shellstar was checked with 2.1.353."
              && HarnessChecked.tooltip("claude", installed: "2.1.353", checked: table) == nil && HarnessChecked.tooltip("claude", installed: nil, checked: table) == nil,
              "A newer version than the checked one is in the tooltip alone")
        func standing(_ installed: String?, _ newest: String?) -> String { HarnessChecked.standing("claude", installed: installed, newest: newest, checked: table) }
        let said = [standing("2.1.353", "2.1.353"), standing("2.1.353", nil), standing("2.1.361", "2.1.361"), standing("2.1.361", nil), standing("2.1.300", nil),
                    standing("2.1.300", "2.1.300"), standing(nil, "2.1.353"), HarnessChecked.standing("stranger", installed: "1.0", newest: "1.0")]
        check(said == ["The newest version, checked with this Shellstar.", "Checked with this Shellstar.", "Newer than 2.1.353, which this Shellstar was checked with.",
                       "Newer than 2.1.353, which this Shellstar was checked with.", "", "The newest version.", "Its version could not be read.", "The newest version."],
              "Check Setup's words for each pair of versions: \(said)")
        check(HarnessChecked.versions.values.allSatisfy(HarnessVersion.plain) && HarnessChecked.oldest.allSatisfy { id, version in
            HarnessVersion.plain(version) && HarnessChecked.covers(version, of: id)
        }, "The tables hold versions, and none is older than its harness's oldest")
    }

    /// The guide says the versions of the table, each once.
    private static func checkedGuide() throws {
        let guide = try String(contentsOfFile: "docs/guide.md", encoding: .utf8)
        guard let begin = guide.range(of: "- The Chat view was checked with "), let end = guide.range(of: ". A newer version", range: begin.upperBound ..< guide.endIndex) else {
            return check(false, "The guide says which versions the Chat view was checked with")
        }
        let words = guide[begin.upperBound ..< end.lowerBound].replacingOccurrences(of: ", and the terminal with ", with: ", ").replacingOccurrences(of: " and ", with: ", ")
        let said = Dictionary(words.components(separatedBy: ", ").compactMap { entry -> (String, String)? in
            guard let space = entry.lastIndex(of: " "), let harness = Harness.known.first(where: { $0.name == entry[..<space] }) else { return nil }
            return (harness.id, String(entry[entry.index(after: space)...]))
        }) { first, _ in first + " twice" }
        check(said == HarnessChecked.versions && Set(said.keys) == Set(Harness.known.map(\.id)),
              "The guide and `HarnessChecked.versions` say the same version of every harness: \(said.filter { HarnessChecked.versions[$0.key] != $0.value })")
    }

    private static func harnessNotes() {
        let claude = Harness.named("claude"), table = ["claude": "2.1.353"]
        func note(_ installed: String?, _ newest: String?, held: Bool = false, oldest: [String: String] = [:]) -> HarnessNote? {
            let upgrade = installed.flatMap { installed in newest.map { Upgrade(harness: claude, installed: installed, newest: $0) } }
            return HarnessNote.of("claude", installed: installed, upgrade: upgrade, held: held, checked: table, oldest: oldest)
        }
        let notes = [note("2.1.353", nil), note("2.1.346", "2.1.353"), note("2.1.346", "2.1.361"), note("2.0.9", "2.1.353", oldest: ["claude": "2.1.0"]),
                     note("2.1.361", "2.1.362", held: true), note(nil, nil, held: true), note("2.1.361", nil)]
        check(notes.map { $0?.text } == [nil, "2.1.353 is available", "2.1.361 is available, not checked yet", "2.0.9 is too old for the Chat view",
                                         "Opens in the terminal: the Chat view can't follow 2.1.361", "Opens in the terminal: the Chat view can't follow it", nil],
              "The line under Harness in each case: \(notes.map { $0?.text ?? "-" })")
        check(notes.compactMap { $0?.warns } == [false, false, true, true, true]
              && notes.compactMap { $0?.button } == ["Update…", "Update…", "Update…", "Try Chat Again", "Try Chat Again"],
              "A newer version is no warning, and each line has the button that helps")
        check(HarnessNote.of("codex", installed: "0.1", upgrade: Upgrade(harness: claude, installed: "1.0", newest: "2.0"), held: false) == nil,
              "Another harness's newer version is not this one's")
    }

    // MARK: The memory

    @MainActor private static func unreadMemory(_ temp: URL) throws {
        let store = Store(temp.appendingPathComponent("unread-harnesses")), one = UUID(), two = UUID()
        let file = store.file(HarnessUnread.file)
        func memory(_ app: String = "1.0.0") -> HarnessUnread { HarnessUnread(store: store, app: app) }
        let first = memory()
        check(!first.holds("claude", installed: "2.1.361") && !fm.fileExists(atPath: file.path), "Nothing is held at first, and no file is written")
        first.lost("claude", installed: "2.1.361", loss: .refused, chat: one)
        check(first.holds("claude", installed: "2.1.361") && memory().holds("claude", installed: "2.1.361") && !first.holds("codex", installed: "2.1.361"),
              "A refused first request holds the harness at once, also after a quit")
        check(memory().holds("claude", installed: nil), "It holds until the harness has said its version")
        check(!memory().holds("claude", installed: "2.1.362") && !memory("1.0.1").holds("claude", installed: "2.1.361"),
              "Another version of the harness, or of the app, begins in the Chat view again")
        let second = memory()
        for loss in [ChatUnread.Loss.wordless, .endless, .silent] {
            second.tryAgain("codex")
            second.lost("codex", installed: "0.181.0", loss: loss, chat: one)
            second.lost("codex", installed: "0.181.0", loss: loss, chat: one)
            check(!second.holds("codex", installed: "0.181.0"), "One chat alone does not hold a harness for \(loss)")
            second.lost("codex", installed: "0.182.0", loss: loss, chat: two)
            check(!second.holds("codex", installed: "0.182.0"), "Nor do two chats of two versions")
            second.lost("codex", installed: "0.182.0", loss: loss, chat: one)
            check(second.holds("codex", installed: "0.182.0"), "Two chats of one version do")
        }
        second.tryAgain("claude")
        check(!memory().holds("claude", installed: "2.1.361") && memory().holds("codex", installed: "0.182.0"), "Try Chat Again forgets that harness alone")
        second.tryAgain("codex")
        check(!fm.fileExists(atPath: file.path), "With nothing held there is no file")
        for damaged in ["{", "[]", #"{"claude":{"version":"$(rm)","app":"1.0.0"},"../x":{"version":"1.0","app":"1.0.0"},"pi":{"version":"1.0","app":""}}"#] {
            try Data(damaged.utf8).write(to: file)
            check(memory().entries.isEmpty, "What the app could not have written holds nothing")
        }
        try fm.removeItem(at: file)
    }

    // MARK: Whether a turn is followed

    private static func followingTurns() {
        let odd = ChatUnread.Name(.message, "turn/finished2")
        /// The loss that a turn of these ends in; a nil stands for something unknown.
        func turn(_ events: [ChatEvent?], stop: ChatTurn.Stop = .endTurn, in following: inout ChatFollowing) -> ChatUnread.Loss? {
            _ = following.take(.turnStarted(id: "t\(following.turns.count)"))
            for event in events { if let event { _ = following.take(event) } else { following.heard(odd) } }
            return following.take(.turnEnded(stop, usage: nil))
        }
        func fresh(_ events: [ChatEvent?], stop: ChatTurn.Stop = .endTurn) -> ChatUnread.Loss? {
            var following = ChatFollowing()
            return turn(events, stop: stop, in: &following)
        }
        let words = ChatEvent.text(id: "a", "Hello"), thought = ChatEvent.thinking(id: "b", text: "Hm", summary: nil)
        let tool = ChatEvent.toolStarted(id: "c", name: "Bash", kind: .execute, title: "ls")
        let error = ChatEvent.notice(id: nil, ChatNote(level: .error, text: "No")), warning = ChatEvent.notice(id: nil, ChatNote(level: .warning, text: "Hm"))
        check(fresh([nil]) == .wordless && fresh([nil, thought, warning]) == .wordless, "A turn with something unknown and nothing to show for it is not followed")
        check(fresh([]) == nil && fresh([thought]) == nil, "An empty turn with nothing unknown is the model's")
        check([[nil, words], [tool, nil], [nil, error], [nil, .child(of: "c", tool)], [nil, .compaction(id: "d", ChatCompaction(automatic: false, done: true))]]
            .allSatisfy { fresh($0) == nil }, "Words, a tool call, an error, a subagent's step or a compaction is something to show")
        check([ChatTurn.Stop.cancelled, .error("No"), .refusal, .maxTokens].allSatisfy { fresh([nil], stop: $0) == nil }, "A turn that ended otherwise has its own card")
        var following = ChatFollowing()
        check(turn([nil, words], in: &following) == nil && turn([nil], in: &following) == nil && following.unread.counts[odd] == 2,
              "A name that came in a turn that went well makes a card of no later one")
        check(following.turns.count == 2 && following.turns["t0"]?.counts[odd] == 1, "Each turn keeps what was unknown in it, for its reply's Copy Details")

        following = ChatFollowing()
        _ = following.take(.turnStarted(id: "t"))
        func over(_ event: ChatEvent?) -> Bool {
            if let event { _ = following.take(event) } else { following.heard(odd) }
            return following.mayBeOver
        }
        check(!over(nil) && !over(words) && over(nil), "A turn may be over once something unknown came after the model's words")
        check(over(.usage(ChatUsage())) && !over(tool) && !over(nil), "A tool call after it says it goes on, and nothing after a tool call ends it")
        check(!over(words) && !over(nil), "And the name that came before is no end from then on")
    }

    // MARK: The engines, through the chat

    @MainActor private static func until(_ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(20)
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    @MainActor private static func odd(_ harness: String, _ way: OddHarness.Way, patience: Duration = .seconds(20))
        -> (chat: ChatSessionController, program: OddHarness, losses: Shared<[ChatUnread.Loss]>) {
        let program = OddHarness(harness, way), losses = Shared<[ChatUnread.Loss]>([])
        let chat = ChatSessionController(harness: harness, folder: "/p", model: "demo-model", permission: .ask) { _ in program.engine(patience: patience) }
        chat.lullLimit = .milliseconds(30)
        chat.lost = { loss in losses.update { $0.append(loss) } }
        return (chat, program, losses)
    }
    private static func clean(_ found: ChatUnfollowed?, _ harness: String) -> Bool {
        guard let found else { return false }
        let details = ChatUnfollowed.details(found.unread, loss: found.loss, harness: Harness.named(harness), installed: "9.9.9")
        return !details.contains("sk-") && !details.contains("0123") && !details.contains("person") && !details.contains("plan")
    }

    /// The first request refused, answered in another form or not at all: the card, the message that stays over it, and no
    /// program left.
    @MainActor private static func unfollowedStarts(_ harness: String) async throws {
        for (way, loss) in [(OddHarness.Way.refuses, ChatUnread.Loss.refused), (.reshapes, .shape)] {
            let (chat, program, losses) = odd(harness, way)
            var went = true
            do { try await chat.send("Fix the cart") } catch { went = false }
            check(await until { program.over && !chat.active }, "\(harness): a program that did not take the first request is ended (\(way))")
            check(chat.unfollowed?.loss == loss && losses.get() == [loss] && clean(chat.unfollowed, harness),
                  "\(harness): the chat says it can't follow it (\(way)): \(String(describing: chat.unfollowed)) \(losses.get())")
            // Only a message that went stands there: whoever sends one keeps one that did not (`ChatSessionController.submit`).
            check(chat.draft.isEmpty && chat.way?.one.text == (went ? "Fix the cart" : nil) && (chat.way?.failed != nil) == went && chat.turns.allSatisfy { !ChatSessionController.prompted($0) || !went },
                  "\(harness): the message nobody answered stays in the conversation, once (\(way)): \(chat.way?.failed ?? "-")")
        }
        let (chat, program, losses) = odd(harness, .silent, patience: .milliseconds(5))
        chat.begin()
        check(await until { chat.unfollowed?.loss == .silent }, "\(harness): one that says nothing can't be followed either")
        if harness == "claude" {
            check(!program.over && losses.get().isEmpty, "claude: it may only be slow, and goes on")
            program.say(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(AcpJSON.parse(program.log[0])?["request_id"]?.string ?? "")","response":{"commands":[]}}}"#)
            check(await until { chat.unfollowed == nil }, "claude: the card goes once it has answered")
        }
        await chat.end()
        check(losses.get() == (harness == "claude" ? [] : [.silent]), "\(harness): the app hears of a silence that lasted: \(losses.get())")
    }

    @MainActor private static func unfollowedTurns(_ harness: String) async throws {
        let (usual, _, none) = odd(harness, .usual)
        try await usual.send("Hello")
        check(await until { usual.turns.last?.stop == .endTurn }, "\(harness): a turn as the app knows it ends")
        check(usual.unfollowed == nil && usual.following.unread.isEmpty && none.get().isEmpty, "\(harness): and nothing of it is unknown: \(usual.following.unread.lines)")
        await usual.end()

        let (wordless, _, losses) = odd(harness, .renamedWords)
        try await wordless.send("Hello")
        check(await until { wordless.unfollowed != nil }, "\(harness): words under another name are a turn with none")
        check(wordless.running && wordless.endsInFailure, "\(harness): the conversation ends in its card, so no notice stands over the composer")
        check(wordless.unfollowed?.loss == .wordless && losses.get() == [.wordless] && clean(wordless.unfollowed, harness) && wordless.running,
              "\(harness): the chat says so, and its program runs on: \(String(describing: wordless.unfollowed))")
        await wordless.end()
        check(losses.get() == [.wordless], "\(harness): the app hears of it once")

        let (endless, program, ends) = odd(harness, .renamedEnd)
        try await endless.send("Hello")
        check(await until { endless.unfollowed != nil }, "\(harness): an end under another name is no end")
        check(endless.unfollowed?.loss == .endless && ends.get().isEmpty && !program.over && clean(endless.unfollowed, harness) && endless.busy,
              "\(harness): the card comes, and nothing is stopped: \(String(describing: endless.unfollowed))")
        await endless.stop()
        check(await until { !endless.busy }, "\(harness): Stop ends the turn")
        await endless.end()
        check(ends.get() == [.endless], "\(harness): the app hears of it once it is over: \(ends.get())")
    }

    /// A request the app does not know is refused at once: never left waiting, never allowed, and the turn goes on.
    @MainActor private static func unknownRequests(_ harness: String) async throws {
        let (chat, program, _) = odd(harness, .asks)
        try await chat.send("Hello")
        check(await until { chat.turns.last?.stop == .endTurn }, "\(harness): a turn with an unknown request goes on to its end")
        let answers = program.log.filter { line in
            guard let said = AcpJSON.parse(line) else { return false }
            return switch harness {
            case "claude": said["type"]?.string == "control_response" && said["response"]?["request_id"]?.string == "q1"
            case "pi": said["type"]?.string == "extension_ui_response" && said["id"]?.string == "q1"
            default: said["method"] == nil && said["id"]?.int == 77
            }
        }
        let answer = answers.first.flatMap(AcpJSON.parse)
        let refused = switch harness {
        case "claude": answer?["response"]?["subtype"]?.string == "error" && answer?["response"]?["response"] == nil
        case "pi": answer?["cancelled"]?.bool == true && answer?["confirmed"] == nil && answer?["value"] == nil
        default: answer?["error"]?["code"]?.int == -32601 && answer?["result"] == nil
        }
        check(answers.count == 1 && refused, "\(harness): an unknown request is refused, once: \(answers)")
        check(chat.following.unread.names.contains { $0.kind == .request && $0.name.lowercased().contains("run2") } && chat.unfollowed == nil && chat.pendingApproval == nil,
              "\(harness): its name is noted, and nothing shows of it: \(chat.following.unread.lines)")
        await chat.end()
    }

    /// An approval with choices of kinds the app does not know: they are not offered, and Deny allows nothing.
    @MainActor private static func unknownChoices() async throws {
        func asked(_ options: String) async throws -> (chat: ChatSessionController, program: OddHarness) {
            let (chat, program, _) = odd("opencode", .renamedEnd)
            try await chat.send("Hello")
            _ = await until { chat.turns.last?.items.count ?? 0 > 1 }
            program.say(#"{"jsonrpc":"2.0","id":9,"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"c1","kind":"execute","status":"pending","title":"rm x","rawInput":{"command":"rm x"}},"options":[\#(options)]}}"#)
            check(await until { chat.pendingApproval != nil }, "acp: an approval comes")
            return (chat, program)
        }
        let grants = #"{"optionId":"all","name":"Allow everything","kind":"allow_workspace"}"#
        let (chat, program) = try await asked(grants)
        let pending = chat.pendingApproval
        check(pending?.approval.offered.map(\.option) == [.deny], "acp: an approval with unknown choices alone offers Deny only: \(pending?.approval.offered.map(\.id) ?? [])")
        try await chat.deny(pending?.id ?? "")
        let answer = program.log.compactMap(AcpJSON.parse).first { $0["method"] == nil && $0["id"]?.int == 9 }
        check(answer?["result"]?["outcome"]?["outcome"]?.string == "cancelled" && answer?["result"]?["outcome"]?["optionId"] == nil,
              "acp: Deny allows nothing: \(answer?.text ?? "-")")
        check(chat.following.unread.names.contains(ChatUnread.Name(.choice, "allow_workspace")), "acp: the kind's name is noted")
        await chat.end()

        let (mixed, other) = try await asked(grants + #",{"optionId":"once","name":"Allow","kind":"allow_once"},{"optionId":"no","name":"Reject","kind":"reject_once"}"#)
        check(mixed.pendingApproval?.approval.offered.map(\.id) == ["once", "no"], "acp: beside choices the app knows, the unknown one is left out")
        try await mixed.deny(mixed.pendingApproval?.id ?? "")
        check(other.log.compactMap(AcpJSON.parse).first { $0["method"] == nil && $0["id"]?.int == 9 }?["result"]?["outcome"]?["optionId"]?.string == "no",
              "acp: and Deny is the agent's own refusal")
        await mixed.end()
    }

    /// What Qwen Code 0.30.3 and OpenCode 1.19.6 really sent beside their turns, as Tests/live/run.sh wrote it down: notes of
    /// Qwen Code's for its own editor, and requests that are refused by design. None of it is news.
    @MainActor private static func agentsOwnNotes() async throws {
        let (chat, program, _) = odd("opencode", .usual)
        chat.begin()
        check(await until { chat.running }, "acp: the agent runs")
        let sent = [#""method":"qwen/notify/session/last-user-prompt","params":{"v":1,"sessionId":"ses_1"}"#, #""method":"qwen/notify/session/recency","params":{"v":1,"sessionId":"ses_1"}"#,
                    #""method":"qwen/notify/session/mode-update","params":{"v":1,"sessionId":"ses_1","currentModeId":"default"}"#,
                    #""method":"qwen/notify/session/goal-changed","params":{"v":1,"sessionId":"ses_1"}"#, #""method":"qwen/notify/session/prompt-suggestion","params":{"v":1,"sessionId":"ses_1"}"#,
                    #""id":501,"method":"craft/drainMidTurnQueue","params":{"sessionId":"ses_1"}"#, #""id":502,"method":"fs/write_text_file","params":{"sessionId":"ses_1"}"#]
        for body in sent { program.say(#"{"jsonrpc":"2.0",\#(body)}"#) }
        try await chat.send("Hello")
        check(await until { chat.turns.last?.stop == .endTurn }, "acp: the turn after them ends")
        let refused = program.log.compactMap(AcpJSON.parse).filter { [501, 502].contains($0["id"]?.int ?? 0) && $0["error"]?["code"]?.int == -32601 }
        check(chat.following.unread.isEmpty && refused.count == 2, "acp: they are not counted as unknown, and the requests are refused all the same: \(chat.following.unread.lines)")
        await chat.end()
    }

    /// A model that took long over its next step: the card that came meanwhile goes, and the app hears of nothing.
    @MainActor private static func endlessHeals() async throws {
        let (chat, program, losses) = odd("codex", .renamedEnd)
        try await chat.send("Hello")
        check(await until { chat.unfollowed?.loss == .endless }, "The reply seems over")
        program.say(#"{"method":"item/started","params":{"threadId":"019b3c2e-7d10-7a51-9c1e-0a2b3c4d5e6f","turnId":"t1","item":{"type":"commandExecution","id":"c1","command":"ls","status":"inProgress"}}}"#)
        check(await until { chat.unfollowed == nil }, "The card goes as the turn goes on")
        program.say(#"{"method":"turn/completed","params":{"threadId":"019b3c2e-7d10-7a51-9c1e-0a2b3c4d5e6f","turn":{"id":"t1","items":[],"status":"completed"}}}"#)
        check(await until { chat.turns.last?.stop == .endTurn }, "The turn ends")
        await chat.end()
        check(losses.get().isEmpty && chat.unfollowed == nil, "A harness that went on was not lost")
    }

    // MARK: Check Setup

    @MainActor private static func unreadSetup() {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) }), codex = Harness.named("codex")
        func row(_ installed: String?, _ newest: String?, held: Bool = false) -> CheckRow {
            Checks.harness(codex, installed: installed, newest: newest, engine: engine, settings: "", project: true, held: held)
        }
        let newer = row("0.181.0", "0.181.0"), lost = row("0.181.0", "0.182.0", held: true)
        check(newer.verdict == .passed && newer.title == "Codex 0.181.0" && newer.detail == "Newer than 0.179.0, which this Shellstar was checked with." && newer.value == "Installed",
              "Check Setup: a newer version than the checked one passes, and says so: \(newer.detail)")
        check(row("0.179.0", "0.179.0").detail == "The newest version, checked with this Shellstar.", "Check Setup: the newest one was checked")
        check(lost.verdict == .attention && lost.title == "The Chat view can't follow Codex 0.181.0" && lost.detail == "New chats open in the terminal."
              && lost.actions == [.tryChat("codex")] && CheckAction.tryChat("codex").title == "Try Chat Again",
              "Check Setup: one that could not be followed is to look at, with Try Chat Again")
        check(row(nil, nil, held: true).title == "The Chat view can't follow Codex", "Check Setup: also where its version is not known")
    }
}
