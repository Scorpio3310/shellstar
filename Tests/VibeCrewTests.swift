import Foundation
import Synchronization

// Mistral Vibe's subagents: what their own records say of them, the turn that waits for them, and a Stop that ends them.
// The records' lines are cut from sessions of Mistral Vibe 3.2.4 (27 December 2026).

/// A folder of Vibe's sessions, with journals that grow.
final class VibeRecords: Sendable {
    let root = fm.temporaryDirectory.appendingPathComponent("vibe-crew-" + UUID().uuidString, isDirectory: true)
    private let count = Mutex(9)

    static func state(_ status: String, _ turn: String) -> String {
        #"{"op":"set_envelope","state":{"activeCallbacks":[],"format":"harness.public-session-state/v1","history":{"entries":[],"range":"latest"},"latestTurn":\#(turn),"session":{"id":"c","preview":"Do it","status":\#(status)}}}"#
    }
    static let running = state(#"{"activeTurnId":"c:turn:1","type":"running"}"#, #"{"id":"c:turn:1","startedAt":1798357949507,"status":"in_progress"}"#)
    static let done = state(#"{"type":"idle"}"#, #"{"completedAt":1798357969507,"id":"c:turn:1","startedAt":1798357949507,"status":"completed"}"#)
    static func call(_ id: String, _ command: String) -> String {
        #"{"entry":{"detail":{"display":{"verb":"Running"},"input":{"command":"\#(command)"},"kind":"tool","toolName":"file_system.bash"},"id":"effect-\#(id)","state":{"outputText":"","status":"running"},"title":"file_system.bash","type":"effect"},"op":"append_entry"}"#
    }
    static func says(_ text: String) -> String {
        #"{"entry":{"content":[{"text":"\#(text)","type":"text"}],"id":"assistant-1","role":"assistant","type":"message"},"op":"append_entry"}"#
    }
    static func record(_ steps: [String], _ number: Int = 9) -> String {
        #"{"payload":{"delta":["# + steps.joined(separator: ",") + #"]},"recovery_journal_record_version":1,"sequence":\#(number),"type":"projection_delta"}"#
    }
    func write(_ child: String, _ steps: String...) {
        let folder = root.appendingPathComponent(child + "/journal", isDirectory: true), file = folder.appendingPathComponent("0000000000000009.jsonl")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let number = count.withLock { $0 += 1; return $0 }
        let line = #"{"payload":{"action_id":"x"},"sequence":\#(number),"type":"action_intent"}"# + "\n" + Self.record(steps, number) + "\n"
        var data = (try? Data(contentsOf: file)) ?? Data()
        data.append(Data(line.utf8))
        try? data.write(to: file)
    }
    /// Vibe takes a picture of the session as it is now, and begins a new journal, which stays empty.
    func picture(_ session: String, _ status: String, says text: String? = nil) {
        let folder = root.appendingPathComponent(session, isDirectory: true), generation = "0000000000000014", chunk = String(repeating: "a", count: 64)
        try? fm.removeItem(at: folder.appendingPathComponent("journal"))
        for place in ["journal", "chunks", "generations/" + generation] { try? fm.createDirectory(at: folder.appendingPathComponent(place), withIntermediateDirectories: true) }
        let said = text.map { #"[{"content":[{"text":"\#($0)","type":"text"}],"id":"assistant-1","role":"assistant","type":"message"}]"# } ?? "[]"
        for (path, text) in [("CURRENT", #"{"generation":"\#(generation)","session_id":"\#(session)","snapshot_sequence":13}"#), ("journal/0000000000000014.jsonl", ""), ("chunks/\(chunk).json", said),
                             ("generations/\(generation)/manifest.json", #"{"projection_state":{"chunks":["\#(chunk)"]}}"#),
                             ("generations/\(generation)/projection-state.json", #"{"projection_state_version":1,"snapshot":{"format":"harness.public-session-state/v1","latestTurn":{"completedAt":1798382146920,"id":"c:turn:1","reason":"Interrupted after the app server restarted","status":"\#(status)"},"session":{"id":"c","status":{"type":"idle"}}}}"#)] {
            try? Data(text.utf8).write(to: folder.appendingPathComponent(path))
        }
    }
    /// The listing Vibe keeps beside a journal, of the journal as it is now. One is begun where there is none.
    func list(_ session: String, of family: String? = nil, _ status: String = "idle", _ preview: String = "Do it") {
        let folder = root.appendingPathComponent(session + "/journal", isDirectory: true)
        if ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty { write(session, Self.says("Hello")) }
        guard let last = ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).max() else { return }
        let size = ((try? fm.attributesOfItem(atPath: folder.path + "/" + last))?[.size] as? Int) ?? 0, turn = status == "idle" ? "" : #","activeTurnId":"\#(session):turn:1""#
        let text = #"{"summary_version":1,"entry":{"session_id":"\#(session)","key":{"current_sha256":"0544","journal_path":"journal/\#(last)","journal_size":\#(size),"journal_mtime_ns":"1798382143948935562"},"session":{"id":"\#(session)","rootSessionId":"\#(family ?? session)","title":null,"preview":"\#(preview)","status":{"type":"\#(status)"\#(turn)},"createdAt":1798382142955,"updatedAt":1798382143940}}}"#
        try? Data(text.utf8).write(to: root.appendingPathComponent(session + "/listing-summary.json"))
    }
    /// A subagent as Vibe 3.2.9 leaves it while the model has its first request: a picture that says that it works, the request, and a
    /// journal with nothing in it yet.
    func asks(_ child: String) {
        let folder = root.appendingPathComponent(child, isDirectory: true)
        for place in ["journal", "generations/0000000000000005"] { try? fm.createDirectory(at: folder.appendingPathComponent(place), withIntermediateDirectories: true) }
        for (path, text) in [("CURRENT", #"{"generation":"0000000000000005","manifest_sha256":"0358","session_id":"\#(child)","snapshot_sequence":5,"store_format":"mistral.vibe.unified-session-store/v1","store_format_minor":10}"#),
                             ("generations/0000000000000005/projection-state.json", #"{"projection_state_version":1,"session_id":"\#(child)","snapshot":{"activeCallbacks":[],"format":"harness.public-session-state/v1","history":{"cursor":{"after":null,"before":null},"entries":[],"range":"latest"},"latestTurn":{"id":"\#(child):turn:1","queueItemId":null,"sessionId":"\#(child)","startedAt":1798413364669,"status":"in_progress"},"session":{"id":"\#(child)","preview":"Do it","status":{"activeTurnId":"\#(child):turn:1","type":"running"}}},"snapshot_sequence":5}"#),
                             ("journal/0000000000000005.jsonl", Self.request("bd0228d2", 5)), ("journal/0000000000000006.jsonl", "")] {
            try? Data(text.utf8).write(to: folder.appendingPathComponent(path))
        }
    }
    static func request(_ id: String, _ number: Int) -> String {
        #"{"payload":{"action_id":"\#(id)","kind":"completion","lease_id":"\#(id)","recovery_mode":"reconnect_or_fail","request":{"action_id":"\#(id)","iteration":0,"purpose":"agent"}},"recovery_journal_record_version":1,"sequence":\#(number),"type":"action_intent"}"# + "\n"
    }
    static func answer(_ id: String, _ number: Int) -> String {
        #"{"payload":{"action_id":"\#(id)","result":{"action_id":"\#(id)","result":{"finish_reason":"tool_call","parts":[{"text":"I run the tests first.","type":"text"}]}}},"recovery_journal_record_version":1,"sequence":\#(number),"type":"action_result"}"# + "\n"
    }
    func add(_ child: String, _ text: String) {
        let file = root.appendingPathComponent(child + "/journal/0000000000000006.jsonl")
        try? ((try? Data(contentsOf: file)) ?? Data()).appending(text).write(to: file)
    }
    func gone() { try? fm.removeItem(at: root) }
}
private extension Data { func appending(_ text: String) -> Data { self + Data(text.utf8) } }

/// What several programs write down.
private final class VibeLog<Value: Sendable>: Sendable {
    private let state: Mutex<[Value]>
    init() { state = Mutex([]) }
    var all: [Value] { state.withLock { $0 } }
    func add(_ value: Value) -> Int { state.withLock { $0.append(value); return $0.count } }
}

extension Tests {
    /// SHELLSTAR_TEST_ONLY=acp runs these with the other agents'.
    static func vibeCrew() async throws {
        vibeCrewRecords()
        vibeCrewWaits()
        try await vibeCrewWaitsInChat()
        try await vibeCrewWorks()
        try await vibeCrewStops()
        try await vibeCrewAdds()
        try vibeCrewBefore()
        try await vibeCrewAsksFirst()
        try await vibeCrewAsksAlike()
        try await vibeCrewAsksAsMain()
        try await vibeCrewAsksLate()
        try await vibeCrewStopsTogether()
        try await vibeCrewStopsAsking()
        try await vibeCrewTraps()
        try await vibeCrewLeft()
        try await vibeCrewLeftByStop()
        try await vibeCrewEnds()
    }

    /// The journals are another program's files: what stands in a journal's place and isn't a plain file keeps nobody waiting.
    static func vibeCrewTraps() async throws {
        let records = VibeRecords(), prompts = VibeLog<AcpJSON>(), made = VibeLog<Bool>(), pipe = records.root.appendingPathComponent("pipe").path
        defer { records.gone() }
        func folder(_ child: String) -> URL { records.root.appendingPathComponent(child + "/journal", isDirectory: true) }
        try fm.createDirectory(at: folder("child-1"), withIntermediateDirectories: true)
        guard mkfifo(pipe, 0o600) == 0 else { return check(false, "A pipe is made") }
        try fm.createSymbolicLink(atPath: folder("child-1").path + "/0000000000000009.jsonl", withDestinationPath: pipe)
        let first = vibe(prompts) { program, method, _ in
            guard method == "session/cancel" else { return false }
            if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
            return true
        }
        let second = MadeProgram.acp(AcpScript.asking("vibe")) { _, _, _ in false }
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { _, _ in made.add(true) == 1 ? first.agent : second.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        Task { try await engine.send(ChatUserMessage(text: "Go")) }
        await watch.wait { vibeRow($0, "2") != nil }
        try await Task.sleep(for: .milliseconds(300))
        Task { await engine.interrupt() }
        let chat = await watch.wait(.seconds(8)) { !$0.turns.isEmpty && $0.openTurn == nil }, free = chat.openTurn == nil && chat.turns.last?.stop == .cancelled
        check(free && made.all.count == 2, "acp: a link to a pipe in a journal's place doesn't keep Stop waiting: \(chat.turns.map { $0.stop.map { "\($0)" } ?? "open" }) \(made.all.count)")
        // Whoever waits at the pipe all the same is let go.
        let end = open(pipe, O_RDWR | O_NONBLOCK)
        try await Task.sleep(for: .milliseconds(200))
        close(end)
        guard free else { return }
        await engine.stop()

        // Each in the place of a journal, or of its folder: the subagent is only known to have begun.
        let plain = records.root.appendingPathComponent("plain").path
        try Data((VibeRecords.record([VibeRecords.running]) + "\n").utf8).write(to: URL(fileURLWithPath: plain))
        func look(_ child: String, _ put: (String) throws -> Void) rethrows -> VibeCrew.State? {
            try? fm.createDirectory(at: folder(child), withIntermediateDirectories: true)
            try put(folder(child).path + "/0000000000000009.jsonl")
            var crew = VibeCrew(root: records.root)
            crew.began(child, call: "x", task: "x")
            _ = crew.look()
            _ = crew.owner(of: "effect-7c9c")
            return crew.agents.first?.state
        }
        let start = ContinuousClock.now
        let states: [(String, VibeCrew.State?)] = [
            ("a link to a plain file", try look("a") { try fm.createSymbolicLink(atPath: $0, withDestinationPath: plain) }), ("a pipe", look("b") { mkfifo($0, 0o600) }),
            ("a link to a device without an end", try look("c") { try fm.createSymbolicLink(atPath: $0, withDestinationPath: "/dev/zero") }), ("a folder", try look("d") { try fm.createDirectory(atPath: $0, withIntermediateDirectories: true) }),
            ("a link in the folder's place", try look("e") { file in
                let journal = (file as NSString).deletingLastPathComponent, away = records.root.appendingPathComponent("elsewhere").path
                try fm.createDirectory(atPath: away, withIntermediateDirectories: true)
                try fm.copyItem(atPath: plain, toPath: away + "/0000000000000009.jsonl")
                try fm.removeItem(atPath: journal)
                try fm.createSymbolicLink(atPath: journal, withDestinationPath: away)
            }),
        ]
        check(states.allSatisfy { $0.1 == .begun } && ContinuousClock.now - start < .seconds(2), "Vibe's subagents: only plain files in their own folder are read: \(states)")
        // Of a long one the end alone.
        let long = try look("f") { try Data((String(repeating: "x", count: 3 << 20) + "\n" + VibeRecords.record([VibeRecords.running]) + "\n").utf8).write(to: URL(fileURLWithPath: $0)) }
        check(long == .working, "Vibe's subagents: of a long journal the end is read: \(long.map { "\($0)" } ?? "-")")
        // What was read before the newest word on one is no news.
        var crew = VibeCrew(root: records.root)
        crew.began("f", call: "x", task: "x")
        let early = crew.readings()
        records.write("f", VibeRecords.says("Report: fine"), VibeRecords.done)
        _ = crew.look()
        check(crew.agents[0].state == .done && crew.take(early).isEmpty && crew.agents[0].state == .done, "Vibe's subagents: a reading that comes late changes nothing: \(crew.agents[0].state)")
    }

    /// Vibe says who a subagent is only once the subagent's first question has its answer: the question is under the call that
    /// starts it all the same, and Stop ends it.
    static func vibeCrewAsksFirst() async throws {
        let records = VibeRecords(), made = VibeLog<ChatStart>()
        defer { records.gone() }
        let about = #""tool_name":"agents.spawn","effect_kind":"subagent","agent":"generic","task":"Check the codes""#
        func program() -> MadeProgram {
            MadeProgram.acp(AcpScript.asking("vibe")) { program, method, _ in
                guard method == "session/prompt" else { return false }
                program.words("I split this.")
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"spawn-1","title":"Starting codes","kind":"think","status":"in_progress","rawInput":{"agent":"generic","task":"Check the codes"},"_meta":{\#(about)}}"#)
                program.ask(92, "effect-unheard-of")
                return true
            }
        }
        var first = program(), engine = AcpEngine(harness: "vibe", vibe: records.root) { [first] start, _ in _ = made.add(start); return first.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        var chat = await watch.wait { $0.pendingApproval != nil }
        check(chat.pendingApproval.flatMap { chat.item($0.id)?.parent } == "spawn-1" && chat.agents.all.map(\.task) == ["Check the codes"] && chat.agents.all.map(\.asks) == [true],
              "acp: a subagent of Vibe's that asks before Vibe says who it is: \(chat.agents.all) \(chat.pendingApproval.flatMap { chat.item($0.id)?.parent } ?? "-")")
        let since = chat.agents.all.first?.began
        records.write("child-1", VibeRecords.call("7c9c", "npm test"), VibeRecords.running)
        if let id = chat.pendingApproval?.id { try await engine.respond(to: id, with: .once) }
        first.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"spawn-1","status":"completed","title":"Starting codes","_meta":{\#(about),"child_session_id":"child-1"}}"#)
        chat = await watch.wait { $0.agents.all.first?.step != nil }
        check(chat.agents.all.count == 1 && chat.agents.all[0].step == "Running npm test" && !chat.agents.all[0].asks && chat.agents.all[0].began == since, "acp: it stays one agent once it is known, at work since then: \(chat.agents.all)")
        await engine.stop()

        // Stop while it asks: only the end of the program ends it.
        first = program()
        let second = MadeProgram.acp(AcpScript.asking("vibe")) { _, _, _ in false }
        engine = AcpEngine(harness: "vibe", vibe: records.root) { [first] start, _ in made.add(start) == 2 ? first.agent : second.agent }
        watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.pendingApproval != nil }
        await engine.interrupt()
        chat = await watch.wait(.seconds(8)) { $0.openTurn == nil }
        check(chat.turns.map(\.stop) == [.cancelled] && made.all.count == 3 && chat.agents.all.map(\.state) == [.stopped] && chat.pendingApproval == nil, "acp: Stop ends that one with Vibe's program too: \(chat.turns.map(\.stop)) \(made.all.count) \(chat.agents.all.map(\.state))")
        await engine.stop()
    }

    /// A server that counts the ids of its calls gives two subagents the same one, and Vibe then names their steps alike. Each question is
    /// its own subagent's all the same, in a row of its own, also where the record of one comes late.
    static func vibeCrewAsksAlike() async throws {
        let records = VibeRecords()
        defer { records.gone() }
        func asks(_ program: MadeProgram, _ number: Int, _ command: String) {
            program.say(#"{"jsonrpc":"2.0","id":\#(number),"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"effect-7c9c","title":"bash: \#(command)","kind":"execute","rawInput":{"command":"\#(command)"},"_meta":{"tool_name":"bash","effect_kind":"shell"}},"options":[{"optionId":"allow_once","kind":"allow_once","name":"Allow once"},{"optionId":"reject_once","kind":"reject_once","name":"Deny"}]}}"#)
        }
        let program = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            for (call, child) in [("spawn-1", "child-1"), ("spawn-2", "child-2")] {
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(call)","title":"Starting one","kind":"think","status":"in_progress","rawInput":{"agent":"generic","task":"Task of \#(call)"},"_meta":{"tool_name":"agents.spawn","effect_kind":"subagent","task":"Task of \#(call)"}}"#)
                program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(call)","status":"completed","title":"Starting one","_meta":{"tool_name":"agents.spawn","effect_kind":"subagent","task":"Task of \#(call)","child_session_id":"\#(child)"}}"#)
            }
            return true
        }
        records.write("child-1", VibeRecords.call("7c9c", "touch one"), VibeRecords.running)
        records.write("child-2", VibeRecords.running)
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.agents.all.count == 2 }
        // The second asks first, and its record comes a moment later.
        asks(program, 92, "touch two")
        asks(program, 93, "touch one")
        Task { try? await Task.sleep(for: .milliseconds(300)); records.write("child-2", VibeRecords.call("7c9c", "touch two")) }
        var whose: [String: String] = [:], rows: Set<String> = []
        for _ in 0 ..< 2 {
            let chat = await watch.wait { $0.pendingApproval != nil }
            guard let pending = chat.pendingApproval else { break }
            whose[pending.approval.detail ?? pending.approval.summary] = chat.item(pending.id)?.parent ?? "nobody"
            rows.insert(pending.approval.tool ?? pending.id)
            try await engine.respond(to: pending.id, with: .once)
            await watch.wait { $0.pendingApproval?.id != pending.id }
        }
        check(whose == ["touch one": "spawn-1", "touch two": "spawn-2"], "acp: two of Vibe's subagents that ask about steps of the same name are told apart: \(whose)")
        let calls = watch.chat.turns.flatMap(\.items).filter { if case .tool = $0.content { $0.parent != nil } else { false } }.map { "\($0.parent ?? "-")" }.sorted()
        check(calls == ["spawn-1", "spawn-2"], "acp: and each has a row of its own: \(calls)")
        await engine.stop()
    }

    /// A question of a subagent's about its step, which says what the step is to do, as Vibe asks about one the chat doesn't know.
    nonisolated private static func asks(_ program: MadeProgram, _ number: Int, _ step: String, _ command: String) {
        program.say(#"{"jsonrpc":"2.0","id":\#(number),"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"effect-\#(step)","title":"bash: \#(command)","kind":"execute","rawInput":{"command":"\#(command)"},"_meta":{"tool_name":"bash","effect_kind":"shell"}},"options":[{"optionId":"allow_once","kind":"allow_once","name":"Allow once"},{"optionId":"reject_once","kind":"reject_once","name":"Deny"}]}}"#)
    }
    /// The call `call` begins the subagent `child`, and is over with that.
    nonisolated private static func begins(_ program: MadeProgram, _ call: String, _ child: String? = nil) {
        let about = #""tool_name":"agents.spawn","effect_kind":"subagent","agent":"generic","task":"Task of \#(call)""#
        guard let child else { return program.update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(call)","title":"Starting one","kind":"think","status":"in_progress","rawInput":{"agent":"generic","task":"Task of \#(call)"},"_meta":{\#(about)}}"#) }
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(call)","status":"completed","title":"Starting one","_meta":{\#(about),"child_session_id":"\#(child)"}}"#)
    }
    /// What waits for the person: what it is to do, the call it stands under, and the row and the asker it has.
    nonisolated private static func waiting(_ chat: ChatTranscript) -> [(what: String, parent: String?, row: String?, asker: ChatAsker?)] {
        chat.turns.flatMap(\.items).compactMap { item in
            guard case .approval(let approval) = item.content, approval.pending else { return nil }
            return (approval.detail ?? approval.summary, item.parent, approval.tool, approval.asker)
        }
    }

    /// The main conversation's own step may have the name too: the question is the subagent's all the same, and the main conversation's
    /// step stays as it was. What the main conversation asks itself is its own.
    static func vibeCrewAsksAsMain() async throws {
        let records = VibeRecords()
        defer { records.gone() }
        records.write("child-1", VibeRecords.call("7c9c", "npm test"), VibeRecords.running)
        let program = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            begins(program, "effect-7c9c")
            begins(program, "effect-7c9c", "child-1")
            return true
        }
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.agents.all.count == 1 }
        asks(program, 92, "7c9c", "npm test")
        var chat = await watch.wait { $0.pendingApproval != nil }
        let one = waiting(chat).first
        func row(_ chat: ChatTranscript, _ id: String) -> ChatToolCall? { if case .tool(let call)? = chat.item(id)?.content { call } else { nil } }
        check(one?.parent == "effect-7c9c" && one?.row != "effect-7c9c" && one?.asker == nil && row(chat, "effect-7c9c")?.title == "Task of effect-7c9c",
              "acp: a subagent of Vibe's asks about a step that has the name of the main conversation's: \(one.map { "\($0)" } ?? "none") \(row(chat, "effect-7c9c")?.title ?? "-")")
        if let id = chat.pendingApproval?.id { try await engine.respond(to: id, with: .once) }
        program.update(#"{"sessionUpdate":"tool_call","toolCallId":"effect-own","title":"bash: ls","kind":"execute","status":"in_progress","rawInput":{"command":"ls"},"_meta":{"tool_name":"bash","effect_kind":"shell"}}"#)
        program.say(#"{"jsonrpc":"2.0","id":93,"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"effect-own"},"options":[{"optionId":"allow_once","kind":"allow_once","name":"Allow once"}]}}"#)
        chat = await watch.wait { waiting($0).first?.row == "effect-own" }
        let own = waiting(chat).first
        check(own?.row == "effect-own" && own?.parent == nil && own?.asker == nil, "acp: and what the main conversation asks beside it is its own: \(own.map { "\($0)" } ?? "none")")
        await engine.stop()
    }

    /// Stop beside a subagent that waits for the person: what it asked is not allowed, as else it would never end, and what it still asks
    /// afterwards nobody sees. The question of another stays.
    static func vibeCrewStopsAsking() async throws {
        let records = VibeRecords(), stops = fm.temporaryDirectory.appendingPathComponent("stops-\(UUID().uuidString)")
        defer { records.gone(); try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stops.path + "/.vibe"); try? fm.removeItem(at: stops) }
        records.write("child-1", VibeRecords.call("a1", "npm test"), VibeRecords.running)
        records.write("child-2", VibeRecords.call("b1", "npm run lint"), VibeRecords.running)
        let program = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            for (call, child) in [("spawn-1", "child-1"), ("spawn-2", "child-2")] { begins(program, call); begins(program, call, child) }
            return true
        }
        let engine = AcpEngine(harness: "vibe", vibe: records.root, stops: stops) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.agents.all.count(where: \.stops) == 2 }
        asks(program, 92, "a1", "npm test")
        asks(program, 93, "b1", "npm run lint")
        await watch.wait { waiting($0).count == 2 }
        let told = await engine.end(command: "spawn-1")
        let left = await watch.wait { waiting($0).count == 1 }
        func answer(_ id: Int) -> String? { program.log.lazy.compactMap(AcpJSON.parse).first { $0["id"]?.int == id && $0["result"] != nil }?["result"]?["outcome"]?["optionId"]?.string }
        check(told && waiting(left).map(\.what) == ["npm run lint"] && answer(92) == "reject_once" && answer(93) == nil && fm.fileExists(atPath: stops.path + "/stopped/child-1"),
              "acp: Stop beside a subagent of Vibe's that asks doesn't allow what it asked, and leaves the other's question: \(waiting(left).map(\.what)) \(answer(92) ?? "-")")
        records.write("child-1", VibeRecords.call("a2", "npm run build"))
        asks(program, 94, "a2", "npm run build")
        let until = ContinuousClock.now + .seconds(5)
        while answer(94) == nil, ContinuousClock.now < until { try? await Task.sleep(for: .milliseconds(20)) }
        check(answer(94) == "reject_once" && waiting(watch.chat).map(\.what) == ["npm run lint"], "acp: and what it asks after that nobody is asked: \(answer(94) ?? "-") \(waiting(watch.chat).map(\.what))")
        await engine.stop()
    }

    /// The record of who asks comes late, while another subagent begins or has a step of the same name: the card waits for it, and where it
    /// doesn't come the card has no name.
    static func vibeCrewAsksLate() async throws {
        let records = VibeRecords()
        defer { records.gone() }
        records.write("child-1", VibeRecords.call("same", "touch one"), VibeRecords.running)
        let program = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            begins(program, "spawn-1")
            begins(program, "spawn-1", "child-1")
            begins(program, "spawn-2")
            return true
        }
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.agents.all.first?.step != nil }
        func asked(_ number: Int, _ step: String, _ command: String, then late: @escaping @Sendable () -> Void = {}) async throws -> (parent: String?, asker: ChatAsker?)? {
            asks(program, number, step, command)
            Task { try? await Task.sleep(for: .milliseconds(300)); late() }
            let chat = await watch.wait(.seconds(8)) { waiting($0).first?.what.contains(command) == true }, one = waiting(chat).first
            if let id = chat.pendingApproval?.id { try await engine.respond(to: id, with: .once) }
            await watch.wait { waiting($0).isEmpty }
            return one.map { ($0.parent, $0.asker) }
        }
        let first = try await asked(92, "late", "touch two") { records.write("child-1", VibeRecords.call("late", "touch two")) }
        check(first?.parent == "spawn-1" && first?.asker == nil, "acp: one of Vibe's subagents asks while another begins, and its record comes late: \(first.map { "\($0)" } ?? "none")")
        records.write("child-1", VibeRecords.call("same", "touch one"))
        let never = try await asked(93, "same", "touch other")
        check(never != nil && never?.parent == nil && never?.asker == .unknown, "acp: where no record says who asks, the card has no name, not even of the one whose step is called the same: \(never.map { "\($0)" } ?? "none")")
        // The one that begins has a session by now, though Vibe hasn't said which.
        records.write("child-2", VibeRecords.call("new", "touch three"), VibeRecords.running)
        let new = try await asked(94, "new", "touch three")
        check(new?.parent == "spawn-2" && new?.asker == nil, "acp: the one that begins is known by its own record: \(new.map { "\($0)" } ?? "none")")
        await engine.stop()
    }

    /// Two begin at once and both ask before Vibe has said who they are: neither question has a name, and Stop ends both with Vibe's
    /// program. So it does with those that begin only as the turn is stopped.
    static func vibeCrewStopsTogether() async throws {
        for late in [false, true] {
            let records = VibeRecords(), prompts = VibeLog<AcpJSON>(), made = VibeLog<ChatStart>(), calls = ["spawn-1", "spawn-2"]
            defer { records.gone() }
            let first = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, said in
                switch method {
                case "session/prompt":
                    _ = prompts.add(said)
                    program.words("I split this.")
                    guard !late else { return true }
                    for call in calls { begins(program, call) }
                    for (number, call) in calls.enumerated() { asks(program, 92 + number, call, "make " + call) }
                case "session/cancel":
                    // For Vibe each has begun with that, and works on.
                    for (number, call) in calls.enumerated() {
                        if late { begins(program, call) }
                        begins(program, call, "child-\(number + 1)")
                    }
                    if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
                default: return false
                }
                return true
            }
            let second = MadeProgram.acp(AcpScript.asking("vibe")) { _, _, _ in false }
            let engine = AcpEngine(harness: "vibe", vibe: records.root) { start, _ in made.add(start) == 1 ? first.agent : second.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            var chat = await watch.wait { late ? $0.acpTexts == ["I split this."] : waiting($0).count == 2 }
            if !late {
                let two = waiting(chat)
                check(two.map(\.asker) == [.unknown, .unknown] && two.allSatisfy { $0.parent == nil } && Set(two.map(\.row)).count == 2, "acp: two of Vibe's subagents that ask as they begin: no card says a name that isn't sure: \(two)")
            }
            await engine.interrupt()
            chat = await watch.wait(.seconds(9)) { $0.openTurn == nil }
            check(first.stops == 1 && made.all.count > 1 && chat.turns.map(\.stop) == [.cancelled] && !chat.agents.all.contains(where: \.live) && waiting(chat).isEmpty,
                  "acp: Stop ends \(late ? "those that begin as it comes" : "both") with Vibe's program: ended \(first.stops), programs \(made.all.count), \(chat.turns.map { $0.stop.map { "\($0)" } ?? "open" }) \(chat.agents.all.map(\.state))")
            await engine.stop()
        }
    }

    /// A conversation read from Vibe's records: each subagent's end is in its own journal, and none is at work.
    static func vibeCrewBefore() throws {
        let records = VibeRecords(), store = fm.temporaryDirectory.appendingPathComponent("vibe-before-" + UUID().uuidString, isDirectory: true)
        defer { records.gone(); try? fm.removeItem(at: store) }
        try fm.createDirectory(at: store, withIntermediateDirectories: true)
        let session = "d725857a-42ad-57b2-2b95-18189a61f3aa"
        func starts(_ child: String) -> String {
            #"{"id":"effect-\#(child)","type":"effect","toolCallId":"typescript:\#(child)","title":"agents.spawn","createdAt":1798360262859,"detail":{"agentName":"one","childSessionId":"child-\#(child)","input":{"agent":"generic","task":"Task \#(child)"},"kind":"subagent","toolName":"agents.spawn"},"state":{"status":"completed","output":{"content":[],"type":"success"}}}"#
        }
        let said = #"{"id":"u","type":"message","role":"user","content":[{"text":"Check the shop","type":"text"}],"createdAt":1798360262000,"updatedAt":1798360262000}"#
        let words = #"{"id":"a","type":"message","role":"assistant","content":[{"text":"They are at work.","type":"text"}],"createdAt":1798360263000,"updatedAt":1798360263000}"#
        let thought = #"{"id":"reasoning-1","type":"reasoning","text":"Four can look at once.","createdAt":1798360262100,"updatedAt":1798360262100}"#
        let steps = ([said, thought] + ["1", "2", "3", "4"].map(starts) + [words]).map { #"{"op":"append_entry","entry":\#($0)}"# }
        for (path, text) in [("CURRENT", #"{"session_id":"\#(session)","generation":"0000000000000000","snapshot_sequence":0}"#), ("generations/0000000000000000/manifest.json", #"{"projection_state":{"chunks":[]}}"#),
                             ("journal/0000000000000001.jsonl", VibeRecords.record(steps, 3) + "\n")] {
            let file = records.root.appendingPathComponent(session + "/" + path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        records.write("child-1", VibeRecords.says("Report: fine"), VibeRecords.done)
        records.write("child-2", VibeRecords.state(#"{"message":"No model","type":"failed"}"#, #"{"status":"failed"}"#))
        records.write("child-3", VibeRecords.running)
        try fm.moveItem(at: records.root, to: store.appendingPathComponent("unified"))
        var places = AcpHistory.Places()
        places.vibe = store
        let turns = AcpHistory.read(harness: "vibe", session: session, places: places)?.turns ?? []
        let agents = ChatAgents.of(turns.first, told: ChatAgents(), folder: "/p")
        check(turns.count == 1 && agents.map(\.state) == [.done, .failed, .left, .left] && agents.map(\.says) == ["Report: fine", "No model", nil, nil] && agents.map(\.task) == ["Task 1", "Task 2", "Task 3", "Task 4"],
              "vibe: its subagents from the records, each as its journal left it: \(agents.map { "\($0.task) \($0.state) \($0.says ?? "-")" })")
        let thoughts: [String] = turns.first?.items.compactMap { if case .thinking(let thinking) = $0.content { thinking.text } else { nil } } ?? []
        check(thoughts == ["Four can look at once."], "vibe: a conversation from the records has the model's thoughts: \(thoughts)")
    }

    static func vibeCrewRecords() {
        let records = VibeRecords(), began = Date(timeIntervalSince1970: 1_000)
        defer { records.gone() }
        var crew = VibeCrew(root: records.root)
        crew.began("child-1", call: "spawn-1", task: "Find where totals are rounded", at: began)
        crew.began("../../etc", call: "x", task: "Out of the store", at: began)
        check(crew.agents.map(\.id) == ["child-1"] && crew.look().isEmpty && crew.agents[0].state == .begun && crew.fresh(at: began + 1), "Vibe's subagents: without a record it is only known that one began")
        check(!crew.fresh(at: began + 6) && crew.forgo(at: began + 6).map(\.id) == ["child-1"] && crew.forgo(at: began + 7).isEmpty && crew.left.count == 1,
              "Vibe's subagents: after some seconds nobody waits for its records, and a Stop still has to end it")
        records.write("child-1", VibeRecords.call("7c9c", "npm test"), VibeRecords.running)
        // A picture of the session: the journal after it begins with what says nothing of how it is.
        try? Data((#"{"payload":{"action_id":"x"},"sequence":12,"type":"action_intent"}"# + "\n").utf8).write(to: records.root.appendingPathComponent("child-1/journal/0000000000000012.jsonl"))
        var news = crew.look()
        check(news.count == 1 && news[0].state == .working && news[0].step?.name == "file_system.bash" && news[0].step?.input["command"]?.string == "npm test" && crew.look().isEmpty,
              "Vibe's subagents: what one does is read from its journal, once: \(news)")
        check(crew.owner(of: "effect-7c9c")?.call == "spawn-1" && crew.owner(of: "effect-other") == nil && crew.owner(of: "call-7c9c") == nil, "Vibe's subagents: a question is the one's whose step it names")
        records.write("child-1", VibeRecords.state(#"{"activeTurnId":"c:turn:1","callbackId":"b","callbackKind":"approval","type":"blocked"}"#, #"{"status":"in_progress"}"#))
        news = crew.look()
        check(news.first?.asks == true && news.first?.state == .working, "Vibe's subagents: one that waits for an answer works and asks")
        // As 3.2.4 and 3.2.9 write it: the state stays "running", and the question has records of its own.
        records.write("child-1", VibeRecords.running)
        check(crew.look().first?.asks == false, "Vibe's subagents: and has its answer")
        let journal = records.root.appendingPathComponent("child-1/journal/0000000000000009.jsonl")
        func note(_ type: String) {
            let line = #"{"payload":{"callback_id":"approval-7c9c","kind":"approval"},"recovery_journal_record_version":1,"sequence":90,"type":"\#(type)"}"# + "\n"
            try? ((try? Data(contentsOf: journal)) ?? Data()).appending(line).write(to: journal)
        }
        note("callback_registered")
        check(crew.look().first?.asks == true && crew.agents[0].state == .working, "Vibe's subagents: a question by its own record: \(crew.agents[0])")
        note("callback_resolved")
        check(crew.look().first?.asks == false && crew.agents[0].state == .working, "Vibe's subagents: and its answer: \(crew.agents[0])")
        records.write("child-1", VibeRecords.says("Report: in cart.ts"), VibeRecords.done)
        // Vibe takes a picture of the session at its end, and begins a journal that stays empty.
        try? Data().write(to: records.root.appendingPathComponent("child-1/journal/0000000000000025.jsonl"))
        news = crew.look()
        check(news.first?.state == .done && news.first?.says == "Report: in cart.ts" && news.first?.asks == false && news.first?.ended == Date(timeIntervalSince1970: 1_798_357_969.507) && crew.left.isEmpty,
              "Vibe's subagents: its end and its report: \(news)")
        let failed = VibeCrew.read(Data(VibeRecords.record([VibeRecords.state(#"{"message":"No model","type":"failed"}"#, #"{"status":"failed"}"#)]).utf8))
        check(failed.state == .failed("No model"), "Vibe's subagents: one that failed says why")
        // The end of a long file: its first line is cut off, and a last one still being written is no record.
        let cut = #"rest of a line","type":"projection_delta"}"# + "\n" + VibeRecords.record([VibeRecords.running]) + "\n" + #"{"payload":{"delta":[{"op":"set_env"#
        check(VibeCrew.read(Data(cut.utf8)).state == .working && VibeCrew.read(Data("{}\n".utf8)) == VibeCrew.Said(), "Vibe's subagents: a journal is read by its whole lines, and one of another form says nothing")
    }

    /// A subagent that waits for the model is at work, and says so: for the first answer, of which only Vibe's picture and the open
    /// request tell, and for each later one.
    static func vibeCrewWaits() {
        let records = VibeRecords(), began = Date(timeIntervalSince1970: 1_798_413_364)
        defer { records.gone() }
        records.asks("child-1")
        var crew = VibeCrew(root: records.root)
        crew.began("child-1", call: "spawn-1", task: "Look at the cart", name: VibeCrew.name("Starting cart-review"), at: began)
        var news = crew.look(at: began + 1)
        check(news.first?.state == .working && news.first?.asked == .init(id: "bd0228d2", since: Date(timeIntervalSince1970: 1_798_413_364.669)) && news.first?.name == "cart-review" && crew.forgo(at: began + 60).isEmpty && crew.look().isEmpty,
              "Vibe's subagents: one whose first request the model has works, and waits since it asked: \(news)")
        records.add("child-1", VibeRecords.answer("bd0228d2", 6) + VibeRecords.record([VibeRecords.call("7c9c", "npm test"), VibeRecords.running], 8) + "\n")
        news = crew.look()
        check(news.first?.asked == nil && news.first?.step?.input["command"]?.string == "npm test" && news.first?.state == .working, "Vibe's subagents: once it has the answer it does what the answer says: \(news)")
        let over = #"{"entry":{"createdAt":1798413403191,"detail":{"kind":"tool","toolName":"file_system.bash"},"id":"effect-7c9c","state":{"status":"completed"},"type":"effect","updatedAt":1798413407380},"op":"replace_entry"}"#
        records.add("child-1", VibeRecords.record([over, VibeRecords.running], 18) + "\n" + VibeRecords.request("85421030", 19))
        news = crew.look()
        check(news.first?.asked == .init(id: "85421030", since: Date(timeIntervalSince1970: 1_798_413_407.380)), "Vibe's subagents: and asks again, since its step was over: \(news)")
        records.add("child-1", #"{"payload":{"action_id":"c88500ea","kind":"hook"},"sequence":20,"type":"action_intent"}"# + "\n")
        check(crew.look().isEmpty, "Vibe's subagents: what else Vibe has to do is no request, and the wait keeps its time")
        records.add("child-1", VibeRecords.answer("85421030", 21) + VibeRecords.record([VibeRecords.says("Report: fine"), VibeRecords.done], 34) + "\n")
        news = crew.look()
        check(news.first?.state == .done && news.first?.asked == nil && news.first?.says == "Report: fine", "Vibe's subagents: with its report it waits for nothing: \(news)")
        check(["Starting agent", "Starting ", "cart-review", "Starting generic"].allSatisfy { VibeCrew.name($0) == nil } && VibeCrew.name("Started cart-review") == "cart-review", "Vibe's subagents: a name that says nothing is none")
    }

    /// The same in a chat: the reply is over, both agents only wait for the model, and longer than a journal may take to appear. The chat
    /// is at work until they are through.
    static func vibeCrewWaitsInChat() async throws {
        let records = VibeRecords(), prompts = VibeLog<AcpJSON>()
        defer { records.gone() }
        for child in ["child-1", "child-2"] { records.asks(child) }
        let program = vibe(prompts), engine = AcpEngine(harness: "vibe", vibe: records.root, records: 0.2) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { vibeRow($0, "2") != nil && $0.acpTexts == ["They are at work."] }
        try await Task.sleep(for: .milliseconds(1_400))
        if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"end_turn"}"#) }
        try await Task.sleep(for: .milliseconds(2_600))
        var chat = watch.chat
        let rows = chat.agents.all
        check(chat.openTurn != nil && chat.crew?.words == "2 agents at work" && rows.map(\.state) == [.working, .working] && rows.map { ChatAgentWords.under($0) } == ["Waiting for the model", "Waiting for the model"],
              "acp: subagents of Vibe's that wait for the model keep the chat at work: \(chat.openTurn != nil) \(chat.crew?.words ?? "-") \(rows.map { ChatAgentWords.under($0) })")
        check(rows.first.map { ChatAgentWords.under($0, at: $0.waits.map { $0 + 725 }) } == "Waiting for the model · 12 min" && rows.map(\.name) == ["one", "one"] && rows.map(ChatAgentWords.title) == ["one: Task 1 and report", "one: Task 2 and report"]
              && vibeRow(chat, "1")?.arguments?["name"] as? String == "one", "acp: for how long, and by the name the model gave each: \(rows.map(ChatAgentWords.title)) \(vibeRow(chat, "1")?.input ?? "-")")
        for child in ["child-1", "child-2"] { records.add(child, VibeRecords.answer("bd0228d2", 6) + VibeRecords.record([VibeRecords.says("Report: fine"), VibeRecords.done], 8) + "\n") }
        chat = await watch.wait(.seconds(8)) { $0.openTurn == nil }
        check(chat.turns.count == 1 && chat.turns[0].stop == .endTurn && chat.agents.all.map(\.state) == [.done, .done] && chat.agents.all.map(\.says) == ["Report: fine", "Report: fine"], "acp: and it ends with them: \(chat.agents.all.map(\.state))")
        await engine.stop()
    }

    /// A Vibe that starts two subagents and has said all it has to say. `prompt`: what it does with a later message.
    private static func vibe(_ prompts: VibeLog<AcpJSON>, _ more: @escaping @Sendable (MadeProgram, String, AcpJSON) -> Bool = { _, _, _ in false }) -> MadeProgram {
        MadeProgram.acp(AcpScript.asking("vibe")) { program, method, said in
            if more(program, method, said) { return true }
            guard method == "session/prompt" else { return false }
            _ = prompts.add(said)
            for child in ["1", "2"] {
                let about = #""tool_name":"agents.spawn","effect_kind":"subagent","agent":"generic","task":"Task \#(child) and report""#
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"spawn-\#(child)","title":"Starting one","kind":"think","status":"in_progress","rawInput":{"agent":"generic","task":"Task \#(child) and report"},"_meta":{\#(about)}}"#)
                program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"spawn-\#(child)","status":"completed","title":"Starting one","content":[{"type":"content","content":{"type":"text","text":"Started one"}}],"_meta":{\#(about),"child_session_id":"child-\#(child)"}}"#)
            }
            program.words("They are at work.")
            return true
        }
    }
    nonisolated private static func vibeRow(_ chat: ChatTranscript, _ child: String) -> ChatToolCall? { if case .tool(let call)? = chat.item("spawn-" + child)?.content { call } else { nil } }

    /// The reply is over and they work on.
    static func vibeCrewWorks() async throws {
        let records = VibeRecords(), prompts = VibeLog<AcpJSON>()
        defer { records.gone() }
        for child in ["child-1", "child-2"] { records.write(child, VibeRecords.call("a-" + child, "npm test"), VibeRecords.running) }
        let program = vibe(prompts), engine = AcpEngine(harness: "vibe", vibe: records.root) { _, _ in program.agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { vibeRow($0, "2") != nil && $0.acpTexts == ["They are at work."] }
        if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"end_turn"}"#) }
        var chat = await watch.wait { $0.crew?.working == 2 || $0.openTurn == nil }
        check(chat.openTurn != nil && chat.crew?.words == "2 agents at work" && vibeRow(chat, "1")?.status == .running && vibeRow(chat, "1")?.title == "Task 1 and report",
              "acp: Vibe's reply is over and its subagents work: so does the chat: \(chat.session.status) \(chat.crew?.words ?? "-") \(vibeRow(chat, "1").map { "\($0.status) \($0.title)" } ?? "-")")
        check(chat.agents.all.map(\.step) == ["Running npm test", "Running npm test"] && chat.agents.all.map(\.task) == ["Task 1 and report", "Task 2 and report"], "acp: and what each does: \(chat.agents.all.map { $0.step ?? "-" })")
        // One asks: the question is under the call that started it.
        asks(program, 90, "a-child-2", "npm test")
        chat = await watch.wait { $0.pendingApproval != nil }
        check(chat.pendingApproval.map { chat.item($0.id)?.parent } == "spawn-2" && chat.turns.count == 1, "acp: what one of them asks is asked for it: \(chat.pendingApproval.map { chat.item($0.id)?.parent ?? "-" } ?? "none")")
        if let id = chat.pendingApproval?.id { try await engine.respond(to: id, with: .once) }
        records.write("child-1", VibeRecords.says("Report: fine"), VibeRecords.done)
        chat = await watch.wait { vibeRow($0, "1")?.status == .done }
        check(vibeRow(chat, "1")?.output == "Report: fine" && chat.openTurn != nil && chat.crew?.words == "1 agent at work, 1 done", "acp: one that is done has its report: \(chat.crew?.words ?? "-")")
        records.write("child-2", VibeRecords.state(#"{"message":"No model","type":"failed"}"#, #"{"status":"failed"}"#))
        chat = await watch.wait(.seconds(8)) { $0.openTurn == nil }
        check(chat.agents.all.map(\.id) == ["spawn-1", "spawn-2"] && chat.agents.all.map(\.state) == [.done, .failed] && chat.agents.all.map(\.says) == ["Report: fine", "No model"] && !chat.agents.all.contains(where: \.stops),
              "acp: Vibe's subagents in the chat's list: \(chat.agents.all.map { "\($0.state) \($0.says ?? "-")" })")
        check(vibeRow(chat, "2")?.status == .failed && vibeRow(chat, "2")?.output == "No model" && chat.turns.count == 1 && chat.turns[0].stop == .endTurn, "acp: with the last of them the turn ends: \(chat.turns.map(\.open))")
        await engine.stop()
    }

    /// Send Now once the reply is over and they work on: Vibe takes the message as its next, and none of them is stopped for it.
    static func vibeCrewAdds() async throws {
        let records = VibeRecords(), prompts = VibeLog<AcpJSON>(), made = VibeLog<Bool>()
        defer { records.gone() }
        for child in ["child-1", "child-2"] { records.write(child, VibeRecords.running) }
        let program = vibe(prompts) { program, method, said in
            guard method == "session/prompt", !prompts.all.isEmpty else { return false }
            _ = prompts.add(said)
            program.words("Hello")
            program.reply(said, #"{"stopReason":"end_turn"}"#)
            return true
        }
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { _, _ in _ = made.add(true); return program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        let idle = try await engine.steer(ChatUserMessage(text: "Nothing runs"))
        check(!idle && prompts.all.isEmpty, "acp: with no turn running a message is left to be sent as one of its own")
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { vibeRow($0, "2") != nil && $0.acpTexts == ["They are at work."] }
        if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"end_turn"}"#) }
        await watch.wait { $0.crew?.working == 2 }
        let went = try await engine.steer(ChatUserMessage(text: "And say hello"))
        var chat = await watch.wait { $0.acpTexts.last == "Hello" && $0.crew?.working == 2 }
        check(went && prompts.all.count == 2 && chat.openTurn != nil && chat.turns.count == 1 && chat.crew?.words == "2 agents at work" && made.all.count == 1 && !program.methods.contains("session/cancel"),
              "acp: a message sent now while only Vibe's subagents work is answered beside them: \(went) \(chat.acpTexts) \(chat.crew?.words ?? "-") \(made.all.count) \(program.methods)")
        for child in ["child-1", "child-2"] { records.write(child, VibeRecords.says("Report"), VibeRecords.done) }
        chat = await watch.wait(.seconds(8)) { $0.openTurn == nil }
        let said = (chat.turns.last?.items ?? []).compactMap { item -> String? in if case .user(let message) = item.content { message.text } else { nil } }
        check(chat.turns.map(\.stop) == [.endTurn] && chat.agents.all.map(\.state) == [.done, .done] && said == ["Go", "And say hello"], "acp: and the turn, with both messages in it, still ends with the last of them: \(chat.turns.map(\.stop)) \(chat.agents.all.map(\.state)) \(said)")
        await engine.stop()
    }

    /// Stop: Vibe's own cancel leaves them at work, so its program is ended and started again on the conversation.
    static func vibeCrewStops() async throws {
        let records = VibeRecords(), prompts = VibeLog<AcpJSON>(), later = VibeLog<AcpJSON>(), made = VibeLog<ChatStart>(), stopped = VibeLog<Bool>()
        defer { records.gone() }
        records.write("child-1", VibeRecords.running)
        let first = vibe(prompts) { program, method, _ in
            guard method == "session/cancel" else { return false }
            // A question of a subagent's that was on its way.
            program.ask(91, "effect-late")
            if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
            return true
        }
        let second = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, said in
            switch method {
            case "session/load":
                program.update(#"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"Go"}}"#)
                program.words("They are at work.")
                return false
            case "session/prompt":
                _ = later.add(said)
                program.words("Hello")
                program.reply(said, #"{"stopReason":"end_turn"}"#)
                return true
            default: return false
            }
        }
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { start, _ in
            let number = made.add(start)
            var agent = number == 1 ? first.agent : second.agent
            let stop = agent.stop
            if number == 1 { agent.stop = { _ = stopped.add(true); try? await Task.sleep(for: .milliseconds(120)); await stop() } }
            return agent
        }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { vibeRow($0, "2") != nil && $0.acpTexts == ["They are at work."] }
        await engine.interrupt()
        await watch.wait { _ in !stopped.all.isEmpty }
        let middle = watch.chat
        check(middle.openTurn != nil && middle.crew?.words == "Stopping", "acp: until Vibe's subagents are gone the chat has not stopped: \(middle.session.status) \(middle.crew?.words ?? "-")")
        var chat = await watch.wait { $0.openTurn == nil }
        let starts = made.all
        check(chat.turns.count == 1 && chat.turns[0].stop == .cancelled && starts.count == 2 && starts.last?.resume == "ses_1" && ["1", "2"].allSatisfy { vibeRow(chat, $0)?.status == .cancelled } && chat.acpTexts == ["They are at work."] && chat.acpNotices.isEmpty,
              "acp: Stop ends Vibe's program with them and starts it again on the conversation, which says nothing twice: \(starts.map { $0.resume ?? "new" }) \(chat.turns.count) \(chat.acpTexts) \(chat.acpNotices.map(\.text))")
        check(first.answer(to: 91)?["result"]?["outcome"]?["outcome"]?.string == "cancelled" && chat.acpApprovals.isEmpty, "acp: a question of theirs that comes after Stop is refused and not shown")
        try await engine.send(ChatUserMessage(text: "Say hello"))
        chat = await watch.wait { $0.turns.count == 2 && $0.openTurn == nil }
        check(chat.acpTexts.last == "Hello" && later.all.count == 1 && chat.turns.last?.stop == .endTurn, "acp: the chat goes on after it: \(chat.acpTexts)")
        await engine.stop()
    }

    /// What a program that is gone left at work is ended before Vibe's agent opens the conversation again: it would go on with it
    /// by itself, and ask the model. The other program's answers are cut from vibe-app-server 3.2.4 (27 December 2026).
    static func vibeCrewLeft() async throws {
        // As long as Vibe's own are.
        let records = VibeRecords(), main = "823e920b-215b-3a2c-d7be-5afe4469956e", other1 = "d094ee34-bba1-7247-7d65-6635dc363e54"
        defer { records.gone() }
        func left(_ session: String? = nil) -> VibeLeft? { VibeLeft.look(session ?? main, in: records.root) }
        check(left() == nil, "Vibe's left work: a conversation it has no records of has none")
        records.list(main)
        records.list("child-1", of: main)
        records.list("child-9", of: other1, "running")
        check(left() == nil && left("../" + main) == nil, "Vibe's left work: none where the conversation and its own subagents are at rest: \(left().map { "\($0)" } ?? "none")")
        records.list("child-1", of: main, "running", #"Count the totals\nand report"#)
        check(left()?.agents.map(\.task) == ["Count the totals"] && left()?.agents.map(\.id) == ["child-1"], "Vibe's left work: a subagent that was at work: \(left().map { "\($0)" } ?? "none")")
        records.list("child-1", of: main, "blocked")
        check(left()?.agents.count == 1, "Vibe's left work: and one that waited for an answer")
        records.list("child-1", of: main)
        records.write("child-1", VibeRecords.running)
        check(left() == VibeLeft(), "Vibe's left work: a listing that is older than its journal proves nothing: \(left().map { "\($0)" } ?? "none")")
        records.list("child-1", of: main)
        records.list(main, "running")
        check(left() == VibeLeft(), "Vibe's left work: the main turn")
        records.list(main)
        let listing = records.root.appendingPathComponent("child-1/listing-summary.json").path, away = records.root.appendingPathComponent("away.json").path
        try fm.moveItem(atPath: listing, toPath: away)
        check(left() == VibeLeft(), "Vibe's left work: without a listing nobody knows")
        try fm.createSymbolicLink(atPath: listing, withDestinationPath: away)
        check(left() == VibeLeft(), "Vibe's left work: a link in its place is not followed")
        try fm.removeItem(atPath: listing)
        let start = ContinuousClock.now
        check(mkfifo(listing, 0o600) == 0 && left() == VibeLeft() && ContinuousClock.now - start < .seconds(1), "Vibe's left work: and a pipe there keeps nobody waiting")
        try fm.removeItem(atPath: listing)

        // Opening a conversation again. `other` is Vibe's other program, nil where it isn't there.
        func opened(_ other: MadeProgram?, as harness: String = "vibe", patience: Duration = .seconds(20)) async throws -> (said: [String], agent: MadeProgram, watch: AcpWatch, engine: AcpEngine) {
            let said = VibeLog<String>(), agent = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, asked in
                if method == "session/prompt" { program.words("Hello"); program.reply(asked, #"{"stopReason":"end_turn"}"#); return true }
                return false
            }
            let engine = AcpEngine(harness: harness, patience: patience, vibe: records.root) { _, words in
                _ = said.add(words.joined(separator: " ") + (words == VibeLeft.words || other == nil ? "" : " after \(other?.stops ?? 0)"))
                guard words == VibeLeft.words else { return agent.agent }
                guard let other else { throw ChatEngineError.notRunning }
                return other.agent
            }
            let watch = AcpWatch(engine)
            // Another harness may not take the script's model. What it started is known by then.
            do { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: main)) } catch where harness != "vibe" {}
            await watch.quiet()
            return (said.all, agent, watch, engine)
        }
        records.list("child-1", of: main)
        var other = ending()
        var run = try await opened(other)
        check(run.said == ["acp after 0"] && other.log.isEmpty && !run.agent.methods.contains("session/cancel"), "acp: with nothing left Vibe opens it at once: \(run.said)")
        await run.engine.stop()
        records.list("child-1", of: main, "running", "Count the totals")
        run = try await opened(other, as: "qwen")
        check(run.said.count == 1 && run.said[0].hasSuffix("after 0"), "acp: and only Vibe is asked about: \(run.said)")
        await run.engine.stop()
        run = try await opened(other)
        let asked = other.log.lazy.compactMap(AcpJSON.parse).first { $0["method"]?.string == "session/resume" }?["params"]
        check(run.said == ["app-server", "acp after 1"] && other.methods == ["initialize", "initialized", "session/resume"] && asked?["sessionId"]?.string == main && asked?["interruptLeftTurn"] == .bool(true) && asked?["agentConfig"]?["cwd"]?.string == "/p",
              "acp: what was left is ended, and that program with it, before Vibe's agent starts: \(run.said) \(other.log)")
        check(!run.agent.methods.contains("session/cancel") && run.watch.chat.acpNotices.isEmpty && run.watch.chat.openTurn == nil && run.watch.chat.agents.all.isEmpty, "acp: then the chat says nothing of it, and nothing is at work: \(run.agent.methods) \(run.watch.chat.acpNotices.map(\.text))")
        await run.engine.stop()

        // Where it can't be ended, the chat opens all the same, says so, and has them at work as any others.
        for (name, other) in [("isn't there", nil), ("ends at once", ending("end")), ("can't do it", ending("refuse")), ("says nothing", ending("silent"))] {
            records.list("child-1", of: main, "running", "Count the totals")
            records.write("child-1", VibeRecords.call("7c9c", "npm test"), VibeRecords.running)
            run = try await opened(other, patience: .milliseconds(400))
            var chat = await run.watch.wait { $0.agents.all.first?.step != nil }
            let methods = run.agent.methods, cancel = methods.firstIndex(of: "session/cancel"), load = methods.firstIndex(of: "session/load")
            check(cancel != nil && load != nil && cancel! > load! && chat.acpNotices.map(\.text) == [VibeLeft.goesOn] && chat.crew?.words == "1 agent at work" && chat.openTurn != nil && chat.agents.all.map(\.task) == ["Count the totals"] && chat.agents.all.map(\.step) == ["Running npm test"],
                  "acp: Vibe's other program \(name): the main turn is stopped, the chat says so and shows who goes on: \(methods) \(chat.acpNotices.map(\.text)) \(chat.crew?.words ?? "-") \(chat.agents.all)")
            records.write("child-1", VibeRecords.says("Report: fine"), VibeRecords.done)
            chat = await run.watch.wait(.seconds(8)) { $0.openTurn == nil }
            check(chat.openTurn == nil && chat.agents.all.map(\.state) == [.done], "acp: and is through once they are: \(chat.agents.all.map(\.state))")
            await run.engine.stop()
        }

        // Closed while it is being ended: nothing starts any more.
        records.list("child-1", of: main, "running")
        let silent = ending("silent"), starts = VibeLog<String>()
        let engine = AcpEngine(harness: "vibe", vibe: records.root) { _, words in _ = starts.add(words.joined()); return silent.agent }
        let start2 = Task { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: main)) }
        for _ in 0 ..< 200 where silent.log.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        await engine.stop()
        let failed = await start2.result
        check(starts.all == ["app-server"] && silent.stops >= 1 && { if case .failure = failed { true } else { false } }(), "acp: a chat closed meanwhile starts nothing any more: \(starts.all) \(silent.stops)")
    }

    /// Vibe's other program: `how` it takes the request, "" for well.
    private static func ending(_ how: String = "") -> MadeProgram {
        MadeProgram { program, line in
            guard let said = AcpJSON.parse(line) else { return }
            switch said["method"]?.string {
            case _ where how == "end": program.end(127, "vibe-app-server: command not found")
            case _ where how == "silent": break
            case "initialize"?: program.reply(said, #"{"serverInfo":{"name":"vibe-app-server","version":"3.2.4"},"protocolVersion":1}"#)
            case "session/resume"? where how == "refuse": program.refuse(said, "interruptLeftTurn: Extra inputs are not permitted")
            case "session/resume"?: program.say(#"{"jsonrpc":"2.0","method":"session/updated","params":{}}"#); program.reply(said, #"{"lastEventId":1004,"state":{"format":"vibe.public-session-state/v1"}}"#)
            default: break
            }
        }
    }

    /// Stop ends Vibe's program, and Vibe would go on with its subagents in the next one: they are ended in between, and where
    /// that can't be, no next one starts.
    static func vibeCrewLeftByStop() async throws {
        for well in [true, false] {
            let records = VibeRecords(), prompts = VibeLog<AcpJSON>(), starts = VibeLog<String>()
            defer { records.gone() }
            records.list("ses_1")
            for child in ["child-1", "child-2"] { records.write(child, VibeRecords.running); records.list(child, of: "ses_1", "running") }
            let first = vibe(prompts) { program, method, _ in
                guard method == "session/cancel" else { return false }
                if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
                return true
            }
            let second = MadeProgram.acp(AcpScript.asking("vibe")), other = ending(well ? "" : "refuse")
            let engine = AcpEngine(harness: "vibe", vibe: records.root) { start, words in
                let number = starts.add(words.joined() + (start.resume == nil ? " new" : ""))
                return words == VibeLeft.words ? other.agent : number == 1 ? first.agent : second.agent
            }
            let watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            await watch.wait { vibeRow($0, "2") != nil && $0.acpTexts == ["They are at work."] }
            await engine.interrupt()
            let chat = await watch.wait(.seconds(8)) { $0.openTurn == nil }
            await watch.quiet()
            let ends = watch.events.compactMap { event -> String?? in if case .ended(let error) = event { error } else { nil } }
            if well {
                check(starts.all == ["acp new", "app-server", "acp"] && other.stops == 1 && ends.isEmpty && chat.turns.map(\.stop) == [.cancelled] && chat.acpNotices.isEmpty, "acp: after Stop, Vibe's subagents are ended before its agent starts again: \(starts.all) \(ends) \(chat.turns.map(\.stop))")
            } else {
                check(starts.all == ["acp new", "app-server"] && second.log.isEmpty && ends == [VibeLeft.stays] && chat.openTurn == nil && !chat.agents.all.contains { $0.state == .working }, "acp: where they can't be ended, its agent is not started again, and the chat says so: \(starts.all) \(ends) \(chat.agents.all.map(\.state))")
            }
            await engine.stop()
        }
    }

    /// A subagent that was ended is never done: not as the conversation is opened again, where Vibe says of each call that it is over,
    /// and not in the records, where the end stands in the picture alone. One that was done before stays done.
    static func vibeCrewEnds() async throws {
        let records = VibeRecords(), session = "823e920b-215b-3a2c-d7be-5afe4469956e"
        defer { records.gone() }
        records.list(session)
        records.picture("child-1", "interrupted")
        records.picture("child-2", "completed", says: "Report: fine")
        records.write("child-3", VibeRecords.says("Report: early"), VibeRecords.done)
        records.write("child-4", VibeRecords.running)
        for child in ["child-1", "child-2", "child-3", "child-4"] { records.list(child, of: session) }
        let past = ["child-1", "child-2", "child-3", "child-4", "child-5"].map { VibeCrew.past($0, in: records.root) }
        check(past.map(\.state) == [.stopped, .done, .done, .working, nil] && past.map(\.says) == [nil, "Report: fine", "Report: early", nil, nil] && past.map(\.left) == [.cancelled, nil, nil, .ranOn, .ranOn],
              "Vibe's subagents: how each was left, by its picture and its journal: \(past.map { "\($0.state.map { "\($0)" } ?? "-") \($0.says ?? "-")" })")
        // What was said after the picture counts more.
        records.write("child-1", VibeRecords.says("Report: late"), VibeRecords.done)
        check(VibeCrew.past("child-1", in: records.root).state == .stopped, "Vibe's subagents: a record from before the picture doesn't count")
        let journal = records.root.appendingPathComponent("child-1/journal/0000000000000014.jsonl")
        try Data((VibeRecords.record([VibeRecords.says("Report: late"), VibeRecords.done], 20) + "\n").utf8).write(to: journal)
        check(VibeCrew.past("child-1", in: records.root).state == .done, "Vibe's subagents: and one from after it does")
        records.picture("child-1", "interrupted")

        let program = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, asked in
            switch method {
            case "session/load":
                program.update(#"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"Go"}}"#)
                for child in ["1", "2", "3", "4"] {
                    program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"spawn-\#(child)","status":"completed","title":"Starting one","kind":"think","content":[{"type":"content","content":{"type":"text","text":"Started one"}}],"rawInput":{"agent":"generic","task":"Task \#(child)"},"_meta":{"tool_name":"agents.spawn","effect_kind":"subagent","agent":"generic","task":"Task \#(child)","child_session_id":"child-\#(child)"}}"#)
                }
                return false
            case "session/prompt": program.words("Hello"); program.reply(asked, #"{"stopReason":"end_turn"}"#); return true
            default: return false
            }
        }
        let other = ending(), engine = AcpEngine(harness: "vibe", vibe: records.root) { _, words in words == VibeLeft.words ? other.agent : program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: session))
        await watch.quiet()
        func agents(_ chat: ChatTranscript) -> [ChatAgent] { ChatAgents.of(chat.turns.first, told: chat.agents, folder: "/p") }
        let opened = agents(watch.chat)
        check(opened.map(\.state) == [.stopped, .done, .done, .left] && opened.map(\.says) == [nil, "Report: fine", "Report: early", nil], "acp: a conversation opened again says how each of Vibe's subagents was left: \(opened.map { "\($0.state) \($0.says ?? "-")" })")
        try await engine.send(ChatUserMessage(text: "Say hello"))
        let chat = await watch.wait { $0.turns.last?.stop == .endTurn && $0.acpTexts.last == "Hello" }
        check(agents(chat).map(\.state) == [.stopped, .done, .done, .left], "acp: and still does after the next message: \(agents(chat).map { "\($0.state)" })")
        await engine.stop()
    }
}
