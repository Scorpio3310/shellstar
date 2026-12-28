import Foundation
import Synchronization

// The Chat view's engine for Pi (`PiRpcEngine`) on programs recorded from Pi 1.10 in the VM, against a canned chat
// completions server: Tests/Fixtures/pi. Each recording is one program: "> " lines are what the engine wrote, "< " lines
// Pi's, "! " its standard error, "= <status>" its end, "# " notes. The engine is driven as the recording's was, and has
// to write what it wrote then, command for command.


/// What the engine and Pi say to each other, written down as the fixtures have it: "> " the app's lines, "< " Pi's,
/// "! " its standard error, "= <status>" where a program ends, "# " notes.
/// Pi's side of one recorded program, played to the engine: Pi's lines up to the next one the engine is to write.
final class PiScript: Sendable {
    enum Step: Sendable, Equatable {
        /// What the engine is to write next.
        case app(String)
        /// A line of Pi's standard output, or of its standard error.
        case pi(String)
        case error(String)
        /// The program ends, once the engine stops it.
        case end(Int32)
        /// The program ends by itself here.
        case exit(Int32)
    }
    private struct State {
        var steps: [Step]
        var next = 0
        var log: [String] = []
        var mismatches: [String] = []
        var ended = false
        var stops = 0
    }
    private let state: Mutex<State>
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    init(_ steps: [Step]) {
        state = Mutex(State(steps: steps))
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        state.withLock { play(&$0) }
    }

    /// A recording's steps, and what its program line says it went on with or began.
    static func program(_ name: String) throws -> (steps: [Step], words: [String]) {
        let text = try String(contentsOfFile: "Tests/Fixtures/pi/" + name + ".jsonl", encoding: .utf8)
        var steps: [Step] = [], words: [String] = []
        for line in text.split(separator: "\n") {
            if line.hasPrefix("# program: ") { words = line.dropFirst("# program: ".count).split(separator: " ").map(String.init) }
            if line.hasPrefix("> ") { steps.append(.app(String(line.dropFirst(2)))) }
            if line.hasPrefix("< ") { steps.append(.pi(String(line.dropFirst(2)))) }
            if line.hasPrefix("! ") { steps.append(.error(String(line.dropFirst(2)))) }
            if line.hasPrefix("= ") { steps.append(.end(Int32(line.dropFirst(2)) ?? 0)) }
        }
        return (steps, words)
    }

    var connection: PiRpcEngine.Connection {
        PiRpcEngine.Connection(output: output, send: { self.take($0) }, stop: { self.stop() })
    }
    var log: [String] { state.withLock { $0.log } }
    var mismatches: [String] { state.withLock { $0.mismatches } }
    var position: Int { state.withLock { $0.next } }
    var stops: Int { state.withLock { $0.stops } }
    /// Every line the engine was to write has been written, and only those.
    var faithful: Bool {
        state.withLock { state in
            state.mismatches.isEmpty && !state.steps[state.next...].contains { if case .app = $0 { true } else { false } }
        }
    }
    /// The line the engine is to write next, nil once there is none.
    var waiting: String? {
        state.withLock { state in
            guard !state.ended, state.next < state.steps.count, case .app(let line) = state.steps[state.next] else { return nil }
            return line
        }
    }

    private func take(_ data: Data) -> Bool {
        state.withLock { state in
            guard !state.ended else { return false }
            let line = String(decoding: data, as: UTF8.self)
            state.log.append(line)
            guard state.next < state.steps.count, case .app(let expected) = state.steps[state.next] else {
                state.mismatches.append("not in the recording: " + line)
                return true
            }
            if let problem = Self.differs(line, from: expected) { state.mismatches.append(problem) }
            state.next += 1
            play(&state)
            return true
        }
    }

    /// What is wrong with a line the engine wrote, for the one it wrote then: another command or id, or other words
    /// where they count.
    static func differs(_ line: String, from expected: String) -> String? {
        guard let wrote = PiJSON.parse(line), let wanted = PiJSON.parse(expected) else { return "unreadable: \(line)" }
        let fields = ["type", "id", "message", "images", "streamingBehavior", "value", "confirmed", "cancelled", "name", "level",
                      "provider", "modelId", "customInstructions", "outputPath"]
        return fields.allSatisfy { wrote[$0] == wanted[$0] } ? nil : "wanted \(expected), got \(line)"
    }

    private func play(_ state: inout State) {
        while state.next < state.steps.count {
            switch state.steps[state.next] {
            case .app, .end: return
            case .pi(let line): continuation.yield(.line(Data(line.utf8)))
            case .error(let line): continuation.yield(.errorLine(line))
            case .exit(let status):
                state.ended = true
                continuation.yield(.ended(status))
                continuation.finish()
                state.next += 1
                return
            }
            state.next += 1
        }
    }

    private func stop() {
        state.withLock { state in
            state.log.append("<stop>")
            state.stops += 1
            guard !state.ended else { return }
            state.ended = true
            var status: Int32 = 0
            if let end = state.steps[state.next...].first(where: { if case .end = $0 { true } else { false } }), case .end(let given) = end { status = given }
            continuation.yield(.ended(status))
            continuation.finish()
        }
    }
}

let piProject = "/Users/someone/shellstar-check/pi/proj"

/// A recorded program played to an engine, and what came of it.
private struct PiPlayed {
    var script: PiScript
    var watch: PiWatch
    var engine: PiRpcEngine
    var chat: ChatTranscript { watch.chat }
    var problems: String { "\(script.mismatches.prefix(2)); at \(script.position), waiting \(script.waiting ?? "-")" }
}

/// Plays a recorded program to an engine, doing at each of the engine's lines what the live check did then: a
/// message, a mode, a command, an answer, a stop.
private func piReplayed(_ name: String, permission: ChatPermission = .ask, temp: URL) async throws -> PiPlayed {
    let (steps, words) = try PiScript.program(name)
    let tag = steps.lazy.compactMap { step -> String? in
        guard case .app(let line) = step, let id = PiJSON.parse(line)?["id"]?.string, let cut = id.range(of: "-req-") else { return nil }
        return String(id[..<cut.lowerBound])
    }.first ?? name
    func after(_ word: String) -> String? { words.firstIndex(of: word).flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil } }
    let script = PiScript(steps)
    let engine = PiRpcEngine(messages: tag, extensionFile: "/Users/someone/shellstar-check/pi/files/pi-chat.js", grace: .seconds(30)) { _, _ in
        script.connection
    }
    let watch = PiWatch(engine, folder: piProject, permission: permission)
    var start = ChatStart(folder: piProject, model: "demo-model", permission: permission)
    start.resume = after("--session")
    start.named = after("--session-id")
    try await engine.start(start)
    var rounds = 0
    while let line = script.waiting, rounds < 200 {
        rounds += 1
        let at = script.position
        await watch.quiet(.milliseconds(30))
        if script.position != at { continue }
        let value = PiJSON.parse(line)
        let message = value?["message"]?.string ?? ""
        switch value?["type"]?.string {
        case "prompt"? where message.hasPrefix("/" + PiChat.modeCommand + " "):
            try await engine.setPermission(ChatPermission(rawValue: String(message.dropFirst(PiChat.modeCommand.count + 2))))
        case "prompt"? where message.hasPrefix("/"):
            let parts = message.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
            guard let command = engine.commands.first(where: { $0.name == parts.first }) else { throw ChatEngineError.unknown(message) }
            try await engine.run(command, arguments: parts.count > 1 ? parts[1] : "")
        case "prompt"?:
            var attachments: [ChatAttachment] = []
            for (index, image) in (value?["images"]?.array ?? []).enumerated() {
                let path = temp.appendingPathComponent("pi-\(name)-\(index).png")
                try Data(base64Encoded: image["data"]?.string ?? "")?.write(to: path)
                attachments.append(ChatAttachment(path: path.path, kind: .image))
            }
            try await engine.send(ChatUserMessage(text: message, attachments: attachments))
        case "abort"?:
            await engine.interrupt()
        case "extension_ui_response"? where value?["cancelled"]?.bool == true:
            await engine.interrupt()
        case "extension_ui_response"?:
            let said = value?["value"]?.string ?? (value?["confirmed"]?.bool == true ? PiRpcEngine.yes : PiRpcEngine.no)
            if let asked = watch.chat.pendingApproval { try await engine.respond(to: asked.id, choosing: said) }
            else if let asked = watch.chat.pendingQuestion { try await engine.answer(asked.id, with: [[said]]) }
            else { throw ChatEngineError.refused("nothing waits for \(line)") }
        case "set_session_name"?:
            try await engine.rename(value?["name"]?.string ?? "")
        case "export_html"?, "compact"?:
            let named = ["export_html": "export", "compact": "compact"][value?["type"]?.string ?? ""]
            guard let command = engine.commands.first(where: { $0.name == named }) else { throw ChatEngineError.unknown(line) }
            try await engine.run(command, arguments: value?["name"]?.string ?? "")
        default:
            throw ChatEngineError.unsupported("replay \(line)")
        }
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while script.position == at, script.waiting != nil {
            guard clock.now < end else {
                throw ChatEngineError.refused("the engine did not write \(line); it wrote \(script.log.suffix(2)); \(script.mismatches.prefix(2))")
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
    await watch.quiet()
    let unknown = watch.events.compactMap { if case .unread(let name) = $0 { name.words } else { nil } }
    if !unknown.isEmpty { throw ChatEngineError.refused("Pi's recording has messages the engine does not know: \(Set(unknown).sorted())") }
    return PiPlayed(script: script, watch: watch, engine: engine)
}

final class PiRecorder: Sendable {
    private let lines = Mutex<[String]>([])
    let path: String?
    init(_ path: String?) { self.path = path }
    func add(_ line: String) {
        lines.withLock { $0.append(line) }
        guard let path else { return }
        let text = lines.withLock { $0.joined(separator: "\n") } + "\n"
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }
    func connection(_ pipe: ChatPipe) -> PiRpcEngine.Connection {
        let (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        let upstream = pipe.output
        Task.detached { [self] in
            for await piece in upstream {
                switch piece {
                case .line(let data): add("< " + String(decoding: data, as: UTF8.self))
                case .errorLine(let text): add("! " + text)
                case .overlong(let size): add("# overlong \(size)")
                case .ended(let status): add("= \(status)")
                }
                continuation.yield(piece)
            }
            continuation.finish()
        }
        return PiRpcEngine.Connection(output: output, send: { [self] data in
            add("> " + String(decoding: data, as: UTF8.self))
            return pipe.send(data)
        }, stop: { _ = await pipe.stop() })
    }
}

/// What an engine says, added up as the Chat view adds it up.
final class PiWatch: Sendable {
    private struct State {
        var chat: ChatTranscript
        var events: [ChatEvent] = []
        var done = false
    }
    private let state: Mutex<State>
    init(_ engine: PiRpcEngine, folder: String, permission: ChatPermission = .ask) {
        state = Mutex(State(chat: ChatTranscript(session: ChatSession(harness: "pi", folder: folder, model: "demo-model", permission: permission))))
        let events = engine.events
        Task.detached { [self] in
            for await event in events { state.withLock { $0.events.append(event); $0.chat.apply(event) } }
            state.withLock { $0.done = true }
        }
    }
    var chat: ChatTranscript { state.withLock { $0.chat } }
    var events: [ChatEvent] { state.withLock { $0.events } }
    var done: Bool { state.withLock { $0.done } }
    func quiet(_ still: Duration = .milliseconds(60), limit: Duration = .seconds(5)) async {
        let clock = ContinuousClock(), end = clock.now + limit
        var count = events.count, since = clock.now
        while clock.now < end, !done {
            try? await Task.sleep(for: .milliseconds(5))
            let now = events.count
            if now != count { count = now; since = clock.now } else if clock.now - since >= still { return }
        }
    }
    @discardableResult
    func wait(_ limit: Duration = .seconds(60), until enough: @Sendable (ChatTranscript) -> Bool) async -> ChatTranscript {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            let (chat, done) = state.withLock { ($0.chat, $0.done) }
            if enough(chat) || done { return chat }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return chat
    }
    /// Whether the watcher has seen the engine's events end, within `limit`: the engine ends them as its program ends,
    /// and the watcher reads them on its own task.
    func ended(within limit: Duration = .seconds(5)) async -> Bool {
        await wait(limit) { _ in false }
        return done
    }
}

private extension ChatTranscript {
    var piItems: [ChatItem] { turns.flatMap(\.items) }
    var piUsers: [String] { piItems.compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
    var piTexts: [String] { piItems.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } } }
    var piThinking: [String] { piItems.compactMap { if case .thinking(let thought) = $0.content { thought.text } else { nil } } }
    var piCalls: [ChatToolCall] { piItems.compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
    var piApprovals: [ChatApproval] { piItems.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } } }
    var piQuestions: [ChatQuestion] { piItems.compactMap { if case .question(let question) = $0.content { question } else { nil } } }
    var piNotices: [ChatNote] { piItems.compactMap { if case .notice(let note) = $0.content { note } else { nil } } }
    var piCompactions: [ChatCompaction] { piItems.compactMap { if case .compaction(let compaction) = $0.content { compaction } else { nil } } }
    var piEnded: Int { turns.filter { $0.stop != nil }.count }
}

extension Tests {
    /// Pi's real program with the canned model server, only in the VM, with a throwaway home (see the research's
    /// `pi-engine/live.sh`): SHELLSTAR_PI_COMMAND is Pi's command as a JSON array, where
    /// "{words}" stands for the engine's words, SHELLSTAR_PI_PROJECT the folder, SHELLSTAR_PI_FILES the app's folder of
    /// files, SHELLSTAR_PI_RECORD where the wire is written, SHELLSTAR_PI_TERMINAL Pi's command for a terminal's turn
    /// (`-p`), as a JSON array where "{session}" stands for the conversation. One line per step: "LIVE pi <step> ok|FAIL".
    static func piLive() async throws {
        let given = ProcessInfo.processInfo.environment
        guard let project = given["SHELLSTAR_PI_PROJECT"], let files = given["SHELLSTAR_PI_FILES"],
              let words = given["SHELLSTAR_PI_COMMAND"].flatMap({ try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }),
              let terminal = given["SHELLSTAR_PI_TERMINAL"].flatMap({ try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }),
              !words.isEmpty else { print("LIVE: SHELLSTAR_PI_COMMAND, SHELLSTAR_PI_TERMINAL, SHELLSTAR_PI_PROJECT and SHELLSTAR_PI_FILES are needed"); exit(2) }
        let base = given.filter { !$0.key.hasPrefix("SHELLSTAR_PI_") || $0.key == "SHELLSTAR_PI_PROVIDER" }.filter { $0.key != "SHELLSTAR_TEST_ONLY" }
        let environment = base.map { "\($0.key)=\($0.value)" }
        let record = given["SHELLSTAR_PI_RECORD"]
        var failed = 0
        func say(_ step: String, _ fine: Bool, _ detail: String = "") {
            if !fine { failed += 1 }
            print("LIVE pi \(step) \(fine ? "ok" : "FAIL")\(detail.isEmpty ? "" : " " + detail)")
            fflush(stdout)
        }
        let extensionFile = BrowserWiring.save(Data(PiChat.source.utf8), as: PiChat.file, in: files)
        say("extension", extensionFile != nil, extensionFile ?? "-")
        func engine(_ name: String, environment: [String] = environment, messages: String) -> (PiRpcEngine, PiRecorder) {
            let recorder = PiRecorder(record.map { $0 + "-" + name + ".jsonl" })
            let engine = PiRpcEngine(messages: messages, extensionFile: extensionFile, patience: .seconds(60), grace: .seconds(8)) { start, engineWords in
                let command = words.flatMap { $0 == "{words}" ? engineWords : [$0] }
                recorder.add("# program: " + command.map { $0.hasPrefix("/") ? ($0 as NSString).lastPathComponent : $0 }.joined(separator: " "))
                return recorder.connection(try ChatPipe.start(command, environment: environment, directory: start.folder))
            }
            return (engine, recorder)
        }
        func run(_ command: [String]) -> (Int32, String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = command
            process.currentDirectoryURL = URL(fileURLWithPath: project)
            process.environment = base
            let out = Pipe()
            process.standardOutput = out
            process.standardError = out
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return (-1, "\(error)") }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        let named = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        let written = URL(fileURLWithPath: project).appendingPathComponent("written.txt")
        try? FileManager.default.removeItem(at: written)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: project).appendingPathComponent("blocked.txt"))
        try? "canned line\nsecond line\n".write(toFile: project + "/edit-me.txt", atomically: true, encoding: .utf8)

        // 1. A new chat under the id the chat knows.
        let (first, _) = engine("new", messages: "live")
        let watch = PiWatch(first, folder: project)
        let started = ContinuousClock.now
        do { try await first.start(ChatStart(folder: project, model: "demo-model", permission: .ask, named: named)) } catch {
            say("start", false, "\(error)"); exit(1)
        }
        await watch.quiet()
        say("start", watch.chat.session.id == named, "session \(watch.chat.session.id ?? "-") in \(ContinuousClock.now - started)")
        say("offers", first.modes.map(\.id) == ["ask", "acceptEdits", "plan", "bypass"] && first.models.map(\.engineModel) == ["demo-model"]
            && first.capabilities.approvals && first.capabilities.replays && !first.capabilities.images,
            "modes \(first.modes.map(\.id)) models \(first.models.map { $0.engineModel ?? "-" }) efforts \(first.efforts) images \(first.capabilities.images) commands \(first.commands.map(\.name).suffix(6))")
        say("recorded early", !ChatSurface.recorded(harness: "pi", folder: project, session: named), "not written before the first turn")

        try await first.send(ChatUserMessage(text: "Say hello"))
        var chat = await watch.wait { $0.piEnded >= 1 }
        say("hello", chat.turns.last?.stop == .endTurn && chat.piTexts.last == "Hello from the canned model." && chat.piUsers == ["Say hello"],
            "said \(chat.piTexts.last ?? "-") users \(chat.piUsers) usage \(chat.usage.map { "\($0.context ?? -1)/\($0.window ?? -1)" } ?? "-")")
        say("recorded", ChatSurface.recorded(harness: "pi", folder: project, session: named)
            && PiStore.pi.session(in: project, since: Int64(Date().timeIntervalSince1970 * 1_000_000) - 60_000_000) == named, "file written after the turn")

        try await first.send(ChatUserMessage(text: "[think] Think about it first"))
        chat = await watch.wait { $0.piEnded >= 2 }
        say("think", chat.turns.last?.stop == .endTurn, "thinking \(chat.piThinking) text \(chat.piTexts.last ?? "-")")

        // A command: asked, allowed once.
        try await first.send(ChatUserMessage(text: "[cmd echo approved-run] Run it"))
        chat = await watch.wait { $0.pendingApproval != nil || $0.piEnded >= 3 }
        if let asked = chat.pendingApproval {
            say("asks", asked.approval.kind == .execute && asked.approval.summary == "Run echo approved-run",
                "\(asked.approval.kind) \"\(asked.approval.summary)\" detail \(asked.approval.detail ?? "-") choices \(asked.approval.choices.map(\.id))")
            try await first.respond(to: asked.id, choosing: "allow_once")
        } else { say("asks", false, "no approval") }
        chat = await watch.wait { $0.piEnded >= 3 }
        let command = chat.piCalls.last
        say("command", command?.status == .done && command?.kind == .execute && (command?.output ?? "").contains("approved-run"),
            "\(command?.name ?? "-") \(command.map { "\($0.status)" } ?? "-") title \(command?.title ?? "-") output \(command?.output.prefix(40) ?? "-")")

        // A write: asked, allowed for the chat.
        try await first.send(ChatUserMessage(text: "[write written.txt] Write the file"))
        chat = await watch.wait { $0.pendingApproval != nil || $0.piEnded >= 4 }
        if let asked = chat.pendingApproval {
            say("asks write", asked.approval.kind == .edit, "\"\(asked.approval.summary)\" diffs \(chat.piCalls.last?.diffs.count ?? 0)")
            try await first.respond(to: asked.id, choosing: "allow_always")
        } else { say("asks write", false, "no approval") }
        chat = await watch.wait { $0.piEnded >= 4 }
        let write = chat.piCalls.last
        say("write", write?.status == .done && FileManager.default.fileExists(atPath: written.path) && write?.diffs.first?.path == "written.txt",
            "\(write.map { "\($0.status)" } ?? "-") diffs \(write?.diffs.map(\.path) ?? []) +\(write?.diffs.first?.added ?? -1)")

        // An edit: asked (only write was allowed), refused.
        try await first.send(ChatUserMessage(text: "[edit edit-me.txt] Edit the file"))
        chat = await watch.wait { $0.pendingApproval != nil || $0.piEnded >= 5 }
        if let asked = chat.pendingApproval {
            say("asks edit", asked.approval.summary == "Edit edit-me.txt", "\"\(asked.approval.summary)\"")
            try await first.respond(to: asked.id, choosing: "reject_once")
        } else { say("asks edit", false, "no approval") }
        chat = await watch.wait { $0.piEnded >= 5 }
        let refused = chat.piCalls.last
        say("refused", refused?.status == .failed && (refused?.output ?? "").contains("did not allow"),
            "\(refused?.name ?? "-") \(refused.map { "\($0.status)" } ?? "-") output \(refused?.output.prefix(60) ?? "-") calls \(chat.turns.last?.items.count ?? 0)")

        // Accept Edits: the edit runs without asking, with the patch's diff.
        try await first.setPermission(.acceptEdits)
        await watch.quiet()
        say("mode", watch.chat.session.permission == .acceptEdits, "\(watch.chat.session.permission.rawValue)")
        try await first.send(ChatUserMessage(text: "[edit edit-me.txt] Edit the file again"))
        chat = await watch.wait { $0.piEnded >= 6 }
        let edit = chat.piCalls.last
        say("edit", edit?.status == .done && chat.turns.last?.items.contains { if case .approval = $0.content { true } else { false } } == false
            && edit?.diffs.first?.path == "edit-me.txt",
            "\(edit.map { "\($0.status)" } ?? "-") diffs \(edit?.diffs.map { "\($0.path) +\($0.added) -\($0.removed) numbered \($0.numbered)" } ?? [])")

        // Read Only: a write is blocked by the extension.
        try await first.setPermission(.plan)
        try await first.send(ChatUserMessage(text: "[write blocked.txt] Write another file"))
        chat = await watch.wait { $0.piEnded >= 7 }
        let blocked = chat.piCalls.last
        say("read only", blocked?.status == .failed && !FileManager.default.fileExists(atPath: project + "/blocked.txt"),
            "\(blocked.map { "\($0.status)" } ?? "-") \(blocked?.output.prefix(60) ?? "-")")

        // A stop while an approval waits: the dialog is answered as cancelled, then Pi stops.
        try await first.setPermission(.ask)
        try await first.send(ChatUserMessage(text: "[cmd echo never-run] Run this one"))
        chat = await watch.wait { $0.pendingApproval != nil || $0.piEnded >= 8 }
        say("asks again", chat.pendingApproval != nil)
        await first.interrupt()
        chat = await watch.wait(.seconds(20)) { $0.piEnded >= 8 }
        say("stop while asked", chat.turns.last?.stop == .cancelled && chat.piApprovals.last?.resolution == .cancelled,
            "stop \(chat.turns.last?.stop.map { "\($0)" } ?? "-") approval \(chat.piApprovals.last?.resolution.map { "\($0)" } ?? "-") notices \(chat.piNotices.map(\.text))")

        // A stop while text streams.
        try await first.send(ChatUserMessage(text: "[slow] Write a long answer"))
        _ = await watch.wait(.seconds(30)) { ($0.turns.last?.items.count ?? 0) > 1 && $0.piEnded == 8 }
        try await Task.sleep(for: .milliseconds(800))
        await first.interrupt()
        chat = await watch.wait(.seconds(20)) { $0.piEnded >= 9 }
        say("stop", chat.turns.last?.stop == .cancelled, "stop \(chat.turns.last?.stop.map { "\($0)" } ?? "-") text \(chat.piTexts.last?.count ?? 0) chars")

        try await first.send(ChatUserMessage(text: "Say hello after the stop"))
        chat = await watch.wait { $0.piEnded >= 10 }
        say("after stop", chat.turns.last?.stop == .endTurn && chat.piTexts.last == "Hello from the canned model.", "\(chat.turns.last?.stop.map { "\($0)" } ?? "-")")

        // A question of another extension's, by its command.
        if let asker = first.commands.first(where: { $0.name == "ask-colour" }) {
            try await first.run(asker, arguments: "")
            chat = await watch.wait(.seconds(20)) { $0.pendingQuestion != nil || $0.piEnded >= 11 }
            if let asked = chat.pendingQuestion {
                say("question", asked.question.parts.first?.choices.map(\.label) == ["Violet", "Coral"], "\(asked.question.parts.map { "\($0.text) \($0.choices.map(\.label))" })")
                try await first.answer(asked.id, with: [["Coral"]])
            } else { say("question", false, "none") }
            chat = await watch.wait(.seconds(20)) { $0.piEnded >= 11 }
            say("answered", chat.turns.last?.stop == .endTurn && chat.piNotices.contains { $0.text == "You chose Coral" },
                "notices \(chat.piNotices.map(\.text)) stop \(chat.turns.last?.stop.map { "\($0)" } ?? "-")")
        } else { say("question", false, "no ask-colour command in \(first.commands.map(\.name))") }

        // /name is the app's Rename panel, which asks the engine.
        try await first.rename("Live name")
        await watch.quiet()
        say("name", watch.chat.title == "Live name", watch.chat.title ?? "-")
        if let export = first.commands.first(where: { $0.name == "export" }) {
            try await first.run(export, arguments: "")
            await watch.quiet()
            let said = watch.chat.piNotices.last?.text ?? ""
            say("export", said.contains(project) && said.hasSuffix(".html."), said)
        }
        if let compact = first.commands.first(where: { $0.name == "compact" }) {
            try await first.run(compact, arguments: "")
            chat = await watch.wait(.seconds(60)) { $0.openTurn == nil && $0.piCompactions.contains { $0.done } }
            await watch.quiet()
            say("compact", watch.chat.piCompactions.last?.done == true, "compactions \(watch.chat.piCompactions) notices \(watch.chat.piNotices.suffix(1).map(\.text)) turns \(watch.chat.turns.count)")
        }
        let turnsBefore = watch.chat.turns.count
        await first.stop()

        // 2. The terminal goes on with it.
        let (status, said) = run(terminal.map { $0 == "{session}" ? named : $0 } + ["-p", "Say hello from the terminal"])
        say("terminal", status == 0 && said.contains("Hello from the canned model"), "status \(status) said \(said.prefix(80))")

        // 3. The Chat view goes on with it again, and says its turns.
        let history = ChatHistory.read(harness: "pi", folder: project, session: named)
        say("history", (history?.turns.count ?? 0) >= 8 && history?.turns.last.map { turn in
            turn.items.contains { if case .user(let message) = $0.content { message.text == "Say hello from the terminal" } else { false } } } == true,
            "turns \(history?.turns.count ?? -1) model \(history?.model ?? "-") usage \(history?.usage.map { "\($0.context ?? -1)" } ?? "-")")
        let (second, _) = engine("resume", messages: "again")
        let again = PiWatch(second, folder: project)
        do { try await second.start(ChatStart(folder: project, model: "demo-model", permission: .acceptEdits, resume: named)) } catch {
            say("resume", false, "\(error)"); exit(1)
        }
        await again.quiet(.milliseconds(300))
        chat = again.chat
        say("replay", chat.piUsers.first == "Say hello" && chat.piUsers.contains("Say hello from the terminal") && chat.piCalls.contains { !$0.diffs.isEmpty },
            "turns \(chat.turns.count) (chat had \(turnsBefore)) users \(chat.piUsers.map { String($0.prefix(24)) }) usage \(chat.usage.map { "\($0.context ?? -1)/\($0.window ?? -1)" } ?? "-") permission \(chat.session.permission.rawValue)")
        try await second.send(ChatUserMessage(text: "After resuming, say hello"))
        chat = await again.wait { $0.turns.last?.stop != nil && $0.piUsers.last == "After resuming, say hello" }
        say("resume", chat.turns.last?.stop == .endTurn && chat.session.id == named, "session \(chat.session.id ?? "-")")
        // The program that has the conversation open now, as another chat would find it: this one's own Pi, by its
        // words. Pi 1.10.0 writes its name over them as it starts, so then it is not found.
        let writer = ChatWriters.outside("pi", session: named, own: [])
        let children = ProcessTree.table().filter { $0.parent == getpid() }.map { ProcessTree.arguments(of: $0.pid) }
        let hidden = !children.isEmpty && children.allSatisfy { !$0.contains(named) }
        say("writer", writer.flatMap { ProcessTree.arguments(of: $0) }?.contains(named) == true || (writer == nil && hidden),
            "found \(writer.map(String.init) ?? "none"); its words in the process table \(children.map { $0.joined(separator: " ").trimmingCharacters(in: .whitespaces) })")
        await second.stop()

        // 4. A conversation begun in the terminal, found by its folder, goes on in the Chat view.
        let since = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let (fresh, out) = run(terminal.filter { $0 != "--session" && $0 != "{session}" } + ["-p", "Hello from a new terminal chat"])
        let found = PiStore.pi.session(in: project, since: since)
        say("terminal new", fresh == 0 && found != nil && found != named, "status \(fresh) found \(found ?? "-") \(out.prefix(60))")
        if let found {
            let (third, _) = engine("terminal", messages: "third")
            let other = PiWatch(third, folder: project)
            try await third.start(ChatStart(folder: project, model: "demo-model", permission: .ask, resume: found))
            await other.quiet(.milliseconds(300))
            say("terminal replay", other.chat.piUsers == ["Hello from a new terminal chat"], "\(other.chat.piUsers)")
            await third.stop()
        }

        // 5. A model that sees pictures gets the picture.
        if let provider = given["SHELLSTAR_PI_PROVIDER"] {
            let seeing = provider.replacingOccurrences(of: #""input":["text"]"#, with: #""input":["text","image"]"#)
            let environment = environment.filter { !$0.hasPrefix("SHELLSTAR_PI_PROVIDER=") } + ["SHELLSTAR_PI_PROVIDER=" + seeing]
            let (fourth, _) = engine("image", environment: environment, messages: "fourth")
            let looking = PiWatch(fourth, folder: project)
            try await fourth.start(ChatStart(folder: project, model: "demo-model", permission: .ask))
            await looking.quiet()
            say("images offered", fourth.capabilities.images, "\(fourth.capabilities.images)")
            let picture = project + "/dot.png"
            let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
            try png.write(to: URL(fileURLWithPath: picture))
            try await fourth.send(ChatUserMessage(text: "What is in the picture?", attachments: [ChatAttachment(path: picture, kind: .image)]))
            chat = await looking.wait { $0.piEnded >= 1 }
            say("image", chat.turns.last?.stop == .endTurn, "stop \(chat.turns.last?.stop.map { "\($0)" } ?? "-") users \(chat.piUsers)")
            await fourth.stop()
        }
        print("LIVE pi done, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}

extension Tests {
    static func chatPi(_ temp: URL) async throws {
        piProtocol()
        try piPrompt(temp)
        try piHistory(temp)
        try await piRecorded(temp)
        try await piResumed(temp)
        try await piMade()
        try piInside(temp)
        try await piNested()
        try await piUnguarded()
        try await piOverwrite(temp)
        try await piAgent()
        try piPaths(temp)
        piWriters()
    }

    /// Pi's lines, its tools, its commands and the extension's dialog, as the engine reads them.
    static func piProtocol() {
        let response = PiRpc.read(Data(#"{"id":"a-1","type":"response","command":"get_state","success":true,"data":{"sessionId":"s"}}"#.utf8))
        let failure = PiRpc.read(Data(#"{"id":"a-2","type":"response","command":"compact","success":false,"error":"Nothing to compact"}"#.utf8))
        guard case .response("a-1", "get_state", .success(let state)) = response, state["sessionId"]?.string == "s",
              case .response("a-2", "compact", .failure(let refused)) = failure, refused.message == "Nothing to compact",
              case .event("agent_start", _) = PiRpc.read(Data(#"{"type":"agent_start"}"#.utf8)),
              case .dialog(let dialog) = PiRpc.read(Data(#"{"type":"extension_ui_request","id":"d","method":"notify","message":"m"}"#.utf8)),
              dialog["message"]?.string == "m", case .unreadable = PiRpc.read(Data("not json".utf8)), case .unreadable = PiRpc.read(Data("{}".utf8))
        else { return check(false, "pi: Pi's answers, events and dialogs are told apart, and a line without a type is passed over") }
        check(true, "pi: Pi's answers, events and dialogs are told apart, and a line without a type is passed over")
        check(String(decoding: PiRpc.command("x-1", "set_thinking_level", ["level": .string("high")]), as: UTF8.self)
                == #"{"id":"x-1","level":"high","type":"set_thinking_level"}"#
              && String(decoding: PiRpc.answer("d", value: "allow_once"), as: UTF8.self) == #"{"id":"d","type":"extension_ui_response","value":"allow_once"}"#
              && String(decoding: PiRpc.answer("d", confirmed: false), as: UTF8.self) == #"{"confirmed":false,"id":"d","type":"extension_ui_response"}"#
              && String(decoding: PiRpc.cancel("d"), as: UTF8.self) == #"{"cancelled":true,"id":"d","type":"extension_ui_response"}"#,
              "pi: commands, answers and a dismissed dialog are one line of JSON each")

        let folder = "/Users/someone/proj"
        for tool in ["shellstar_browser_click", "mcp__shellstar-browser__browser_fill"] {
            let approval = ChatApproval(tool: "c", kind: PiRpc.asked(tool), summary: ChatMCPTool.step(tool, input: ["ref": "Buy", "text": "a"]) ?? "", options: [.once, .deny])
            check(ChatApprovalWords.headline(approval) == "Allow this?" && approval.summary.hasSuffix(" in the browser"), "pi: a step in the browser is asked about as in every harness: \(ChatApprovalWords.headline(approval)) \(approval.summary)")
        }
        check(PiRpc.asked("web_fetch") == .fetch && PiRpc.asked("bash") == .execute, "pi: what fetches a page is asked about as that")
        check(PiRpc.kind("bash") == .execute && PiRpc.kind("read") == .read && PiRpc.kind("edit") == .edit && PiRpc.kind("write") == .edit
              && PiRpc.kind("grep") == .search && PiRpc.kind("find") == .search && PiRpc.kind("ls") == .search
              && PiRpc.kind("web_fetch") == .fetch && PiRpc.kind("mcp__github__search_code") == .search && PiRpc.kind("todo") == .other,
              "pi: Pi's tools and an extension's are told by what they do")
        let input = { (text: String) in PiJSON.parse(text) }
        check(PiRpc.title("bash", input: input(#"{"command":"npm test\n"}"#), folder: folder) == "npm test"
              && PiRpc.title("edit", input: input(#"{"path":"/Users/someone/proj/src/a.ts"}"#), folder: folder) == "src/a.ts"
              && PiRpc.title("grep", input: input(#"{"pattern":"TODO","path":"/Users/someone/proj/src"}"#), folder: folder) == "TODO in src"
              && PiRpc.title("ls", input: input("{}"), folder: folder) == "."
              && PiRpc.title("mcp__github__get_issue", input: nil, folder: folder) == "get_issue (github)",
              "pi: a call's title is its command, its file within the project, or its pattern and where")
        check(PiRpc.describe("bash", input: input(#"{"command":"rm -rf build"}"#), folder: folder) == ("Run rm -rf build", "rm -rf build")
              && PiRpc.describe("write", input: input(#"{"path":"/Users/someone/proj/a.txt","content":"x"}"#), folder: folder).summary == "Write a.txt"
              && PiRpc.describe("edit", input: input(#"{"path":"a.txt"}"#), folder: folder).summary == "Edit a.txt",
              "pi: an approval says what it would let Pi do")
        let edit = PiRpc.diffs("edit", input: input(#"{"path":"/Users/someone/proj/a.txt","edits":[{"oldText":"one\n","newText":"two\n"},{"oldText":"x","newText":"y"}]}"#), folder: folder)
        let older = PiRpc.diffs("edit", input: input(#"{"path":"a.txt","oldText":"one","newText":"two"}"#), folder: folder)
        let write = PiRpc.diffs("write", input: input(#"{"path":"/Users/someone/proj/b.txt","content":"new\n"}"#), folder: folder, previous: "old\n")
        check(edit.count == 1 && edit.first?.path == "a.txt" && edit.first?.hunks.count == 2 && edit.first?.added == 2 && edit.first?.removed == 2
              && older.first?.added == 1 && write.first?.path == "b.txt" && write.first?.added == 1 && write.first?.removed == 1
              && PiRpc.diffs("bash", input: input(#"{"path":"a"}"#), folder: folder).isEmpty,
              "pi: what an edit or a write would change, from its input, before it runs")
        let whole = { (existed: Bool?) in PiRpc.diffs("write", input: input(#"{"path":"c.bin","content":"x\n"}"#), folder: folder, existed: existed).first }
        check(whole(false)?.created == true && whole(false)?.overwritten == false && whole(true)?.created == false && whole(true)?.overwritten == true
              && whole(nil)?.created == false && whole(nil)?.overwritten == true
              && PiRpc.file("@a.txt", folder: folder) == folder + "/a.txt" && PiRpc.file("~/x", folder: folder, home: "/h") == "/h/x"
              && PiRpc.file("a.txt", folder: "") == nil,
              "pi: a write is a new file only when the file was not there; one written over, or not known, is no new file")
        let patch = "--- /Users/someone/proj/a.txt\n+++ /Users/someone/proj/a.txt\n@@ -1,2 +1,2 @@\n-canned line\n+edited line\n second line\n"
        let made = PiRpc.diffs(result: .object(["patch": .string(patch)]), folder: folder)
        check(made?.first?.path == "a.txt" && made?.first?.oldPath == nil && made?.first?.hunks.first?.oldStart == 1
              && PiRpc.diffs(result: .object(["diff": .string("1 -a")]), folder: folder) == nil,
              "pi: what an edit changed is read from its result's patch, within the project")
        check(PiRpc.usage(input(#"{"input":100,"output":20,"cacheRead":300,"cacheWrite":5,"totalTokens":425,"cost":{"total":0.01}}"#), window: 32768)
                == ChatUsage(input: 105, cachedInput: 300, output: 20, context: 425, prompt: 405, window: 32768, cost: 0.01)
              && PiRpc.usage(input(#"{"input":0,"output":0,"cacheRead":0,"cacheWrite":0}"#), window: nil) == nil
              && PiRpc.usage(input(#"{"input":7,"output":1,"cost":{"total":0}}"#), window: nil)?.cost == nil,
              "pi: a reply's tokens, and none while a provider has said nothing yet")
        check(PiRpc.stop("stop", error: nil) == .endTurn && PiRpc.stop("length", error: nil) == .maxTokens && PiRpc.stop("aborted", error: nil) == .cancelled
              && PiRpc.stop("error", error: "429 Too Many Requests") == .error("429 Too Many Requests") && PiRpc.stop("error", error: "") == .error(nil)
              && PiRpc.stop("toolUse", error: nil) == nil,
              "pi: how a reply ended says how the turn does, and a reply that calls tools goes on")
        let listed = input(#"[{"name":"shellstar-mode","source":"extension","sourceInfo":{"path":"/x/pi-chat.js","source":"cli","scope":"temporary"}},"#
                           + #"{"name":"mcp","description":"Manage MCP servers","source":"extension","sourceInfo":{"path":"builtin:mcp","source":"builtin","scope":"temporary"}},"#
                           + #"{"name":"review","description":"Review the diff","source":"prompt","sourceInfo":{"path":"/p/.pi/prompts/review.md","source":"local","scope":"project"}},"#
                           + #"{"name":"skill:tidy","description":"Tidy up","source":"skill","sourceInfo":{"path":"/h/.pi/agent/skills/tidy/SKILL.md","source":"local","scope":"user"}},"#
                           + #"{"name":"compact","description":"An extension's own","source":"extension"}]"#)
        let commands = PiRpc.commands(listed)
        let named = { (name: String) in commands.first { $0.name == name } }
        check(named("shellstar-mode") == nil && named("mcp")?.kind == .engine && named("mcp")?.source == .builtIn && named("mcp")?.path == nil
              && named("review")?.kind == .prompt && named("review")?.source == .project && named("review")?.path == "/p/.pi/prompts/review.md"
              && named("skill:tidy")?.kind == .skill && named("skill:tidy")?.source == .user
              && commands.filter { $0.name == "compact" }.count == 1 && named("compact")?.argumentHint == "[instructions]"
              && named("model")?.kind == .app(.model) && named("resume")?.kind == .app(.resume) && named("tree")?.kind == .terminal
              && named("thinking") == nil && named("quit") == nil && named("new") == nil
              && named("rename")?.aliases == ["name"] && named("status")?.aliases == ["session"],
              "pi: the / menu has Pi's own commands as the Chat view takes them, then its extensions', prompts and skills, not the app's own")
        // In the menu Pi's /name and /session are the app's Rename and Status, which answer to Pi's words too.
        let menu = ChatCommand.menu(engine: commands, harness: "pi")
        let listedOnce = { (name: String) in menu.filter { $0.name == name || $0.aliases.contains(name) }.count == 1 }
        check(listedOnce("name") && listedOnce("session") && listedOnce("model") && listedOnce("resume")
              && menu.first { $0.named("name") }?.kind == .app(.rename) && menu.first { $0.named("session") }?.kind == .app(.status)
              && menu.contains { $0.name == "permissions" } && menu.contains { $0.name == "skills" && $0.kind == .app(.skills) }
              && menu.first { $0.name == "tree" }?.group == .terminal && menu.first { $0.name == "compact" }?.group == .conversation,
              "pi: the / menu lists each of Pi's commands once, its /name and /session as the app's panels")

        check(PiChat.approval(#"shellstar-approval {"id":"call_1","tool":"bash"}"#)! == ("call_1", "bash", nil)
              && PiChat.approval(#"shellstar-approval {"id":"c1/2","tool":"write","parent":"c1"}"#)! == ("c1/2", "write", "c1")
              && PiChat.approval("Which colour?") == nil && PiChat.approval(#"shellstar-approval {"tool":"bash"}"#) == nil,
              "pi: the extension's own dialog is known by its title, which names the call and the call that made it")
        // The extension asks about calls that other tools make as it does about the model's, and in Accept Edits lets
        // through only changes in the chat's folder, and none of what runs later there (see `piPaths`).
        check(!PiChat.source.contains("parentToolCallId) return") && PiChat.source.contains("asked.parent = event.parentToolCallId")
              && PiChat.source.contains(#"mode === "acceptEdits" && inside(event.input, ctx.cwd)"#)
              && PiChat.source.contains(#"const kept = [".git", ".husky", ".pi","#)
              && PiChat.source.contains(#"if (!ctx.hasUI || ctx.mode !== "rpc") return { block: true"#),
              "pi: the extension's rules cover nested calls, Accept Edits only in the folder, and nothing runs unasked when it cannot ask")
        check(PiChat.modes.map(\.id) == ["ask", "acceptEdits", "plan", "bypass"] && PiChat.mode(.auto) == "acceptEdits" && PiChat.mode(.plan) == "plan"
              && PiChat.mode(ChatPermission(rawValue: "dontAsk")) == "ask" && PiChat.source.contains(#"pi.registerCommand("shellstar-mode""#)
              && PiChat.source.contains(PiChat.approvalTitle) && PiChat.choices.map(\.id) == ["allow_once", "allow_always", "reject_once"],
              "pi: the extension's modes, the nearest of them for another mode, and its answers")
        let start = ChatStart(folder: folder, model: "m", permission: .ask)
        var resume = start, named2 = start, both = start
        resume.resume = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        named2.named = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c"
        both.resume = "a;b"
        check(PiRpcEngine.words(start, extensionFile: "/x/pi-chat.js") == ["--mode", "rpc", "-e", "/x/pi-chat.js"]
              && PiRpcEngine.words(resume, extensionFile: nil) == ["--mode", "rpc", "--session", "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"]
              && PiRpcEngine.words(named2, extensionFile: nil) == ["--mode", "rpc", "--session-id", "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c"]
              && PiRpcEngine.words(both, extensionFile: nil) == ["--mode", "rpc"],
              "pi: Pi starts in its RPC mode with the extension, going on with a conversation or beginning one under the chat's id")
        check(ChatSurface.offered("pi") && ChatSurface.begins("pi") && ChatCapabilities.standard("pi").replays && ChatCapabilities.standard("pi").compacts
              && !ChatCapabilities.standard("pi").plan && !ChatCapabilities.standard("pi").todo,
              "pi: Pi has a Chat view, begins a chat there, says its turns again and compacts")
    }

    /// The person's message as Pi's prompt: its pictures as images, its files as Pi's @ references.
    static func piPrompt(_ temp: URL) throws {
        let folder = temp.appendingPathComponent("pi-prompt").path
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let picture = folder + "/dot.png"
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!.write(to: URL(fileURLWithPath: picture))
        let message = ChatUserMessage(text: "Look", attachments: [ChatAttachment(path: picture, kind: .image), ChatAttachment(path: folder + "/notes.md", kind: .file)])
        let fields = try PiRpcEngine.prompt(message, folder: folder)
        let image = fields["images"]?.array?.first
        check(fields["message"]?.string?.hasPrefix("Look") == true && fields["message"]?.string?.contains("@notes.md") == true
              && image?["type"]?.string == "image" && image?["mimeType"]?.string == "image/png" && (image?["data"]?.string?.count ?? 0) > 20,
              "pi: a picture goes as an image, a file as Pi's @ reference within the project")
        var blind = message
        blind.attachments[0].blind = true
        let words = try PiRpcEngine.prompt(blind, folder: folder)
        check(words["images"] == nil && words["message"]?.string?.contains("dot.png") == true,
              "pi: a picture the model can't see goes as its path")
        var refused = false
        do { _ = try PiRpcEngine.prompt(ChatUserMessage(text: ""), folder: folder) } catch { refused = true }
        check(refused, "pi: an empty message is not sent")
    }

    /// Pi's file of a conversation, found by its id and folder, read as the Chat view shows it after a start.
    static func piHistory(_ temp: URL) throws {
        let root = temp.appendingPathComponent("pi-sessions"), project = "/Users/someone/pi-project"
        let id = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b", other = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c"
        let place = root.appendingPathComponent(PiStore.pi.folderName(project))
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent("2026-12-21T02-04-57-447Z_\(id).jsonl")
        let lines = [
            #"{"type":"session","version":3,"id":"\#(id)","timestamp":"2026-12-21T02:04:57.447Z","cwd":"\#(project)"}"#,
            #"{"type":"model_change","id":"e1","parentId":null,"provider":"shellstar","modelId":"demo-model"}"#,
            #"{"type":"thinking_level_change","id":"e2","parentId":"e1","thinkingLevel":"high"}"#,
            #"{"type":"message","id":"e3","parentId":"e2","message":{"role":"user","content":[{"type":"text","text":"Edit it"}]}}"#,
            #"{"type":"message","id":"e4","parentId":"e3","message":{"role":"assistant","content":[{"type":"thinking","thinking":"The file first."},{"type":"toolCall","id":"call_1","name":"edit","arguments":{"path":"\#(project)/a.txt","edits":[{"oldText":"one","newText":"two"}]}}],"model":"demo-model","usage":{"input":600,"output":40,"cacheRead":0,"cacheWrite":0,"totalTokens":640},"stopReason":"toolUse"}}"#,
            #"{"type":"message","id":"e5","parentId":"e4","message":{"role":"toolResult","toolCallId":"call_1","toolName":"edit","content":[{"type":"text","text":"Edited"}],"details":{"patch":"--- \#(project)/a.txt\n+++ \#(project)/a.txt\n@@ -3,1 +3,1 @@\n-one\n+two\n"},"isError":false}}"#,
            #"{"type":"message","id":"e6","parentId":"e5","message":{"role":"assistant","content":[{"type":"text","text":"Done."}],"model":"demo-model","usage":{"input":700,"output":10,"cacheRead":0,"cacheWrite":0,"totalTokens":710},"stopReason":"stop"}}"#,
            // A branch left behind: the conversation went on from e6 again.
            #"{"type":"message","id":"e7","parentId":"e6","message":{"role":"user","content":"An abandoned branch"}}"#,
            #"{"type":"compaction","id":"e8","parentId":"e6","summary":"So far","firstKeptEntryId":"e3","tokensBefore":710}"#,
            #"{"type":"message","id":"e9","parentId":"e8","message":{"role":"user","content":[{"type":"text","text":"Now this"},{"type":"image","data":"AAAA","mimeType":"image/png"}]}}"#,
            #"{"type":"message","id":"e10","parentId":"e9","message":{"role":"assistant","content":[{"type":"text","text":"Seen."}],"model":"demo-model","stopReason":"error","errorMessage":"Connection error."}}"#,
        ]
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        let empty = place.appendingPathComponent("2026-12-21T03-00-00-000Z_\(other).jsonl")
        try Data().write(to: empty)
        check(PiStore.pi.file(of: id, folder: project, in: root) == file && PiStore.pi.file(of: "../\(id)", folder: project, in: root) == nil
              && PiStore.pi.file(of: id, folder: "/Users/someone/elsewhere", in: root) == nil,
              "pi: a conversation's file is found by its id in its folder's folder, and only there")
        check(ChatSurface.recorded(harness: "pi", folder: project, session: id, pi: root)
              && !ChatSurface.recorded(harness: "pi", folder: project, session: other, pi: root)
              && !ChatSurface.recorded(harness: "pi", folder: project, session: "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5d", pi: root),
              "pi: a conversation is written down once its file has something in it, which Pi writes with the first reply")
        let since = Int64((Date().timeIntervalSince1970 - 60) * 1_000_000)
        check(PiStore.pi.session(in: project, since: since, in: root) == id
              && PiStore.pi.session(in: project, since: Int64((Date().timeIntervalSince1970 + 60) * 1_000_000), in: root) == nil
              && PiStore.pi.session(in: project, since: 0, in: root) == nil,
              "pi: the conversation a Pi in a folder writes is the newest file there since it started, and none before")

        guard let history = ChatHistory.read(harness: "pi", folder: project, session: id, pi: root) else {
            return check(false, "pi: the conversation's file is read")
        }
        let items = history.turns.flatMap(\.items)
        let users = items.compactMap { item -> String? in if case .user(let message) = item.content { message.text } else { nil } }
        let call = items.compactMap { item -> ChatToolCall? in if case .tool(let call) = item.content { call } else { nil } }.first
        // Pi's compaction record says only what the conversation took before it, so after it the count is unknown until
        // a reply says one; the last reply here failed without one.
        let compaction = items.compactMap { item -> ChatCompaction? in if case .compaction(let made) = item.content { made } else { nil } }.first
        check(history.turns.count == 2 && users == ["Edit it", "Now this\n[1 picture]"] && history.effort == "high" && history.model == "demo-model"
              && compaction?.before == 710 && compaction?.done == true && history.usage?.context == nil
              && history.turns.first?.stop == .endTurn && history.turns.last?.stop == .error("Connection error."),
              "pi: the branch that ends in the newest record is the conversation, with its effort, model, tokens before the compaction, and how each turn ended")
        check(call?.name == "edit" && call?.kind == .edit && call?.status == .done && call?.title == "a.txt" && call?.output == "Edited"
              && call?.diffs.first?.path == "a.txt" && call?.diffs.first?.hunks.first?.oldStart == 3,
              "pi: a call is said with its result and the diff of its patch")
        check(items.contains { if case .compaction(let compaction) = $0.content { compaction.done && compaction.before == 710 } else { false } }
              && items.contains { if case .thinking(let thought) = $0.content { thought.text == "The file first." } else { false } }
              && !users.contains("An abandoned branch"),
              "pi: its compaction and its thinking are there, an abandoned branch is not")
        check(ChatHistory.read(harness: "pi", folder: project, session: other, pi: root) == nil
              && ChatHistory.read(harness: "pi", folder: "pi-project", session: id, pi: root) == nil,
              "pi: an empty file, or a folder that is no path, has nothing to read")
    }
}

private extension ChatTurn {
    var piUsers: [String] { items.compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
    var piTexts: [String] { items.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } } }
    var piCalls: [ChatToolCall] { items.compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
    var piCallIDs: [String] { items.compactMap { if case .tool = $0.content { $0.id } else { nil } } }
    var piApprovals: [ChatApproval] { items.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } } }
    var piQuestions: [ChatQuestion] { items.compactMap { if case .question(let question) = $0.content { question } else { nil } } }
}

/// The person's messages of the new program's recording, in order.
private let piAsked = ["Say hello", "[think] Think about it first", "[cmd echo approved-run] Run it", "[write written.txt] Write the file",
                       "[edit edit-me.txt] Edit the file", "[edit edit-me.txt] Edit the file again", "[write blocked.txt] Write another file",
                       "[cmd echo never-run] Run this one", "[slow] Write a long answer", "Say hello after the stop", "/ask-colour"]

extension Tests {
    /// A new chat, from Pi 1.10.0's own program: its turns, the extension's approvals in each mode, stops, an
    /// extension's question, and Pi's own commands.
    static func piRecorded(_ temp: URL) async throws {
        let replay = try await piReplayed("new", temp: temp)
        let chat = replay.chat, turns = chat.turns
        check(replay.script.faithful, "pi: the engine writes what it wrote to Pi in the VM, line for line (\(replay.problems))")
        check(chat.session.id == "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b" && chat.session.permission == .ask && turns.count == 12
              && turns.allSatisfy { $0.stop != nil } && turns.flatMap(\.piUsers) == piAsked,
              "pi: a new chat begins under the chat's id, in Ask First, and each message is a turn of its own, as is Compact without one")
        let engine = replay.engine
        check(engine.modes.map(\.id) == ["ask", "acceptEdits", "plan", "bypass"] && engine.models.map(\.id) == ["shellstar/demo-model"]
              && engine.efforts.isEmpty && engine.capabilities.approvals && engine.capabilities.modes && !engine.capabilities.images
              && !engine.capabilities.effort && engine.capabilities.questions && engine.capabilities.compacts
              && engine.commands.contains { $0.name == "ask-colour" && $0.kind == .engine } && !engine.commands.contains { $0.name == PiChat.modeCommand },
              "pi: the engine offers the extension's modes, the engine's model, no effort for a model that does not reason, and Pi's commands")
        guard turns.count == 12 else { return }
        check(turns[0].piTexts == ["Hello from the canned model."] && turns[0].stop == .endTurn
              && turns[1].items.contains { if case .thinking(let thought) = $0.content { thought.text == "The person wants a short greeting." } else { false } }
              && turns[1].piTexts == ["Hi! I thought about it first."],
              "pi: the model's text and its thinking, as they streamed")
        let run = turns[2].piCalls.first, asked = turns[2].piApprovals.first
        check(asked?.kind == .execute && asked?.summary == "Run echo approved-run" && asked?.detail == "echo approved-run" && asked?.tool == turns[2].piCallIDs.first
              && asked?.choices.map(\.id) == ["allow_once", "allow_always", "reject_once"] && asked?.picked == "allow_once" && asked?.resolution == .chosen(.once)
              && run?.name == "bash" && run?.kind == .execute && run?.title == "echo approved-run" && run?.status == .done
              && run?.output.contains("approved-run") == true && turns[2].stop == .endTurn,
              "pi: in Ask First a command waits for its approval, runs once allowed, and says what it printed")
        let write = turns[3].piCalls.first
        check(turns[3].piApprovals.first?.summary == "Write written.txt" && turns[3].piApprovals.first?.resolution == .chosen(.session)
              && write?.kind == .edit && write?.status == .done && write?.title == "written.txt" && write?.diffs.first?.path == "written.txt"
              && write?.diffs.first?.added == 1,
              "pi: a write is asked about with what it would write, and allowed for the rest of the chat")
        let calls = turns[4].piCalls
        check(calls.map(\.name) == ["read", "edit"] && calls.first?.kind == .read && calls.first?.status == .done && turns[4].piApprovals.count == 1
              && turns[4].piApprovals.first?.summary == "Edit edit-me.txt" && turns[4].piApprovals.first?.resolution == .chosen(.deny)
              && calls.last?.status == .failed && calls.last?.output == "The person did not allow this.",
              "pi: a read is never asked about; an edit, another tool than the one allowed, is, and refused it fails with the extension's words")
        let edited = turns[5].piCalls.last
        check(turns[5].piApprovals.isEmpty && edited?.name == "edit" && edited?.status == .done && edited?.diffs.first?.path == "edit-me.txt"
              && edited?.diffs.first?.numbered == true && edited?.diffs.first?.added == 1 && edited?.diffs.first?.removed == 1,
              "pi: in Accept Edits an edit runs without asking, with the diff of the patch Pi made")
        check(turns[6].piApprovals.isEmpty && turns[6].piCalls.first?.status == .failed
              && turns[6].piCalls.first?.output == "The chat is in Read Only: Pi changes no files in it.",
              "pi: in Read Only a write is refused without asking")
        check(turns[7].piApprovals.first?.resolution == .cancelled && turns[7].stop == .cancelled
              && turns[7].piCalls.first?.output == "Stopped before it was allowed."
              && turns[8].stop == .cancelled && !(turns[8].piTexts.first ?? "").isEmpty
              && turns[9].stop == .endTurn && turns[9].piTexts == ["Hello from the canned model."],
              "pi: a stop while an approval waits answers it as dismissed first, a stop while text streams keeps what came, and the next message works")
        let question = turns[10].piQuestions.first
        check(question?.parts.first?.text == "Which colour?" && question?.parts.first?.choices.map(\.label) == ["Violet", "Coral"]
              && question?.resolution == .answered([["Coral"]]) && turns[10].stop == .endTurn
              && turns[10].items.contains { if case .notice(let note) = $0.content { note.text == "You chose Coral" } else { false } },
              "pi: an extension's select is a question, answered with its choice, and what it says after is a notice")
        let notices = chat.turns.flatMap(\.items).compactMap { item -> String? in if case .notice(let note) = item.content { note.text } else { nil } }
        check(chat.title == "Live name"
              && notices.contains { $0.hasPrefix("Pi exported the conversation to " + piProject + "/pi-session-") && $0.hasSuffix(".html.") },
              "pi: /name names the conversation, /export says where the page is")
        check(turns[11].items.contains { if case .compaction(let compaction) = $0.content { !compaction.automatic && compaction.done } else { false } }
              && notices.contains("Compaction failed: Nothing to compact (session too small)") && turns[11].stop == .endTurn,
              "pi: /compact is a compaction the person asked for, and Pi's reason when there was nothing to compact")
        check(chat.usage?.window == 32768 && (chat.usage?.context ?? 0) > 0, "pi: the context counts against the model's window")
        await engine.stop()
        let ended = await replay.watch.ended()
        check(replay.script.stops == 1 && ended, "pi: stopping the engine ends its program")
    }

    /// The same conversation in a new program, a conversation begun in the terminal, and a picture for a model that
    /// sees.
    static func piResumed(_ temp: URL) async throws {
        let replay = try await piReplayed("resume", permission: .acceptEdits, temp: temp)
        let chat = replay.chat
        let users = chat.turns.flatMap(\.piUsers)
        check(replay.script.faithful, "pi: going on with a conversation, the engine writes what it wrote then (\(replay.problems))")
        check(users.first == "Say hello" && users.contains("Say hello from the terminal") && users.last == "After resuming, say hello"
              && !users.contains("/ask-colour") && chat.turns.count == 12 && chat.session.permission == .acceptEdits
              && chat.turns.flatMap(\.piCalls).contains { $0.name == "edit" && $0.diffs.first?.numbered == true },
              "pi: its turns are said again from Pi's messages, the terminal's too, with their diffs, then the next goes on in the chat's mode")
        check(chat.usage?.window == 32768 && (chat.usage?.context ?? 0) > 1000, "pi: how full the context is, as Pi says, before the next reply")
        await replay.engine.stop()

        let terminal = try await piReplayed("terminal", temp: temp)
        check(terminal.script.faithful && terminal.chat.turns.flatMap(\.piUsers) == ["Hello from a new terminal chat"]
              && terminal.chat.turns.first?.piTexts == ["Hello from the canned model."],
              "pi: a conversation begun in Pi's terminal goes on in the Chat view")
        await terminal.engine.stop()

        let image = try await piReplayed("image", temp: temp)
        check(image.script.faithful && image.engine.capabilities.images && image.chat.turns.first?.stop == .endTurn,
              "pi: a picture goes to a model that sees as Pi's image (\(image.problems))")
        await image.engine.stop()
    }
}

extension Tests {
    /// What the recordings do not have, as Pi's documentation says it (docs/rpc.md, json.md, rpc-extension-ui.md): a
    /// command's output as it comes, the server tried again, a compaction of Pi's own, other dialogs, the effort and
    /// the model, a stop Pi does not end, and a program that ends in an error.
    static func piMade() async throws {
        let state = #"{"id":"made-req-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"demo","provider":"shellstar","input":["text"],"contextWindow":1000},"thinkingLevel":"medium","sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5e","sessionFile":"/nowhere/s.jsonl"}}"#
        let begin: [PiScript.Step] = [
            .app(#"{"id":"made-req-1","type":"get_state"}"#), .pi(state),
            .app(#"{"id":"made-req-2","type":"get_available_thinking_levels"}"#),
            .pi(#"{"id":"made-req-2","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["off","minimal","low","medium","high"]}}"#),
            .app(#"{"id":"made-req-3","type":"get_available_models"}"#),
            .pi(#"{"id":"made-req-3","type":"response","command":"get_available_models","success":true,"data":{"models":[{"provider":"shellstar","id":"demo","name":"Demo"},{"provider":"shellstar","id":"other","name":"Other"},{"provider":"openai","id":"gpt"}]}}"#),
            .app(#"{"id":"made-req-4","type":"get_commands"}"#), .pi(#"{"id":"made-req-4","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"shellstar-mode","source":"extension"}]}}"#),
        ]
        let steps: [PiScript.Step] = begin + [
            .app(#"{"id":"made-req-5","level":"high","type":"set_thinking_level"}"#), .pi(#"{"id":"made-req-5","type":"response","command":"set_thinking_level","success":true}"#),
            .app(#"{"id":"made-req-6","message":"Go","type":"prompt"}"#),
            .pi(#"{"id":"made-req-6","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
            .pi(#"{"type":"agent_start"}"#),
            .pi(#"{"type":"message_end","message":{"role":"user","content":"Go"}}"#),
            .pi(#"{"type":"message_start","message":{"role":"assistant","content":[]}}"#),
            .pi(#"{"type":"message_update","assistantMessageEvent":{"type":"toolcall_start","contentIndex":0,"id":"c1","toolName":"bash"}}"#),
            .pi(#"{"type":"message_update","assistantMessageEvent":{"type":"toolcall_delta","contentIndex":0,"delta":"{\"command\":"}}"#),
            .pi(#"{"type":"message_update","assistantMessageEvent":{"type":"toolcall_end","contentIndex":0,"toolCall":{"type":"toolCall","id":"c1","name":"bash","arguments":{"command":"make test"}}}}"#),
            .pi(#"{"type":"message_end","message":{"role":"assistant","content":[{"type":"toolCall","id":"c1","name":"bash","arguments":{"command":"make test"}}],"stopReason":"toolUse","usage":{"input":300,"output":20,"cacheRead":100,"cacheWrite":0,"totalTokens":420}}}"#),
            .pi(#"{"type":"tool_execution_start","toolCallId":"c1","toolName":"bash","args":{"command":"make test"}}"#),
            .pi(#"{"type":"extension_ui_request","id":"d1","method":"select","title":"shellstar-approval {\"id\":\"c1\",\"tool\":\"bash\"}","options":["allow_once","allow_always","reject_once"]}"#),
            .app(#"{"id":"d1","type":"extension_ui_response","value":"allow_always"}"#),
            .pi(#"{"type":"tool_execution_update","toolCallId":"c1","toolName":"bash","partialResult":{"content":[{"type":"text","text":"one\n"}]}}"#),
            .pi(#"{"type":"tool_execution_update","toolCallId":"c1","toolName":"bash","partialResult":{"content":[{"type":"text","text":"one\ntwo\n"}]}}"#),
            .pi(#"{"type":"tool_execution_end","toolCallId":"c1","toolName":"bash","result":{"content":[{"type":"text","text":"one\ntwo\n"}]},"isError":false}"#),
            .pi(#"{"type":"auto_retry_start","attempt":1,"maxAttempts":3,"delayMs":2000,"errorMessage":"Connection error."}"#),
            .pi(#"{"type":"auto_retry_end","success":true,"attempt":1}"#),
            .pi(#"{"type":"compaction_start","reason":"threshold"}"#),
            .pi(#"{"type":"compaction_end","reason":"threshold","result":{"summary":"S","tokensBefore":900,"estimatedTokensAfter":200},"aborted":false,"willRetry":false}"#),
            .pi(#"{"type":"extension_ui_request","id":"d2","method":"confirm","title":"Deploy?","message":"Deploy to staging now?"}"#),
            .app(#"{"confirmed":true,"id":"d2","type":"extension_ui_response"}"#),
            .pi(#"{"type":"extension_ui_request","id":"d3","method":"input","title":"Name the branch","placeholder":"fix-…"}"#),
            .app(#"{"id":"d3","type":"extension_ui_response","value":"fix-it"}"#),
            .pi(#"{"type":"extension_ui_request","id":"d4","method":"setStatus","statusKey":"k","statusText":"busy"}"#),
            .pi(#"{"type":"extension_error","extensionPath":"/x/ext.js","event":"tool_call","error":"boom"}"#),
            .pi(#"{"type":"thinking_level_changed","level":"low"}"#),
            .pi(#"{"type":"session_info_changed","name":"Made"}"#),
            .pi(#"{"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"Half done"}],"stopReason":"error","errorMessage":"Connection error."}}"#),
            .pi(#"{"type":"agent_settled","aborted":false}"#),
            // The tool allowed for the chat runs at once; a dialog with a timeout is over once Pi has answered it itself.
            .app(#"{"id":"made-req-7","message":"Again","type":"prompt"}"#),
            .pi(#"{"id":"made-req-7","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
            .pi(#"{"type":"agent_start"}"#),
            .pi(#"{"type":"tool_execution_start","toolCallId":"c2","toolName":"bash","args":{"command":"make lint"}}"#),
            .pi(#"{"type":"extension_ui_request","id":"d5","method":"select","title":"Pick one","options":["a","b"],"timeout":40}"#),
            .app(#"{"id":"made-req-8","modelId":"other","provider":"shellstar","type":"set_model"}"#),
            .pi(#"{"id":"made-req-8","type":"response","command":"set_model","success":true,"data":{"id":"other","provider":"shellstar","input":["text","image"],"contextWindow":2000}}"#),
            .app(#"{"id":"made-req-9","type":"get_available_thinking_levels"}"#),
            .pi(#"{"id":"made-req-9","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["off"]}}"#),
            .app(#"{"id":"made-req-10","type":"abort"}"#),
            .pi(#"{"id":"made-req-10","type":"response","command":"abort","success":true}"#),
            .end(143),
        ]
        let script = PiScript(steps)
        let engine = PiRpcEngine(messages: "made", extensionFile: "/x/pi-chat.js", grace: .milliseconds(150)) { _, _ in script.connection }
        let watch = PiWatch(engine, folder: piProject)
        var start = ChatStart(folder: piProject, model: "demo", permission: .ask)
        start.effort = "high"
        try await engine.start(start)
        check(engine.efforts == ["off", "minimal", "low", "medium", "high"] && engine.capabilities.effort && engine.capabilities.exactContext
              && engine.models.map(\.id) == ["shellstar/demo", "shellstar/other"] && engine.models.map(\.engineModel) == ["demo", "other"],
              "pi: the thinking levels are the efforts, the engine's models Pi has are the chat's, and the effort asked for is set")
        check(engine.effortStanding == .init(now: "high", own: "medium"), "pi: it says the level it is at, and the one it began at is its own: \(engine.effortStanding)")
        try await engine.send(ChatUserMessage(text: "Go"))
        var chat = await watch.wait(.seconds(5)) { $0.pendingApproval != nil }
        let call = chat.openTurn?.piCalls.first
        check(call?.status == .pending && call?.title == "make test" && chat.session.status == .waitingApproval,
              "pi: a call the extension asks about waits, and the chat waits for the person")
        if let asked = chat.pendingApproval { try await engine.respond(to: asked.id, with: .session) }
        chat = await watch.wait(.seconds(5)) { $0.pendingQuestion != nil }
        let ran = chat.openTurn?.piCalls.first
        let items = chat.openTurn?.items ?? []
        check(ran?.status == .done && ran?.output == "one\ntwo\n"
              && items.contains { if case .compaction(let compaction) = $0.content { compaction.automatic && compaction.done && compaction.before == 900 } else { false } }
              && chat.usage?.context == 200,
              "pi: a command's output comes as it is printed, and Pi's own compaction says what it was before and after")
        check(chat.pendingQuestion?.question.parts.first?.text == "Deploy to staging now?" && chat.pendingQuestion?.question.parts.first?.header == "Deploy?"
              && chat.pendingQuestion?.question.parts.first?.choices.map(\.label) == ["Yes", "No"],
              "pi: an extension's confirmation is a question with Yes and No")
        if let asked = chat.pendingQuestion { try await engine.answer(asked.id, with: [["Yes"]]) }
        chat = await watch.wait(.seconds(5)) { $0.pendingQuestion?.question.parts.first?.text == "Name the branch" }
        check(chat.pendingQuestion?.question.parts.first?.choices.isEmpty == true, "pi: an extension's input is a question to answer in words")
        if let asked = chat.pendingQuestion { try await engine.answer(asked.id, with: [["fix-it"]]) }
        chat = await watch.wait(.seconds(5)) { $0.openTurn == nil }
        let notes = chat.turns.last?.items.compactMap { item -> ChatNote? in if case .notice(let note) = item.content { note } else { nil } } ?? []
        check(notes.contains { $0.level == .warning && $0.retry?.attempt == 1 && $0.retry?.attempts == 3 && $0.retry?.delay == 2 }
              && notes.contains { $0.level == .warning && $0.text == "Pi's extension ext.js failed: boom" }
              && chat.title == "Made" && chat.turns.last?.stop == .error("Connection error.") && chat.turns.last?.piTexts == ["Half done"],
              "pi: a try again, an extension's failure, the name, and a reply that ended in an error, which ends the turn")
        check(engine.effortStanding == .init(now: "low", own: "medium"), "pi: a level it changes to by itself is the one it is at: \(engine.effortStanding)")

        try await engine.send(ChatUserMessage(text: "Again"))
        chat = await watch.wait(.seconds(5)) { $0.openTurn?.piCalls.first?.status == .running && $0.pendingQuestion != nil }
        check(chat.openTurn?.piCalls.first?.status == .running, "pi: a tool allowed for the chat runs without asking again")
        chat = await watch.wait(.seconds(5)) { $0.pendingQuestion == nil }
        check(chat.openTurn?.piQuestions.first?.resolution == .cancelled, "pi: a dialog with a timeout is over when its time is")
        try await engine.setModel("other")
        // The model is said in the engine's events, which the chat reads a moment later.
        chat = await watch.wait(.seconds(5)) { $0.session.model == "other" }
        check(engine.capabilities.images && !engine.capabilities.effort && chat.session.model == "other",
              "pi: a model Pi has is chosen without a new program, and says whether it sees pictures and thinks")
        await engine.interrupt()
        chat = await watch.wait(.seconds(5)) { $0.session.ended }
        check(chat.session.ended && script.stops == 1 && chat.turns.flatMap(\.items).contains { item in
            if case .notice(let note) = item.content { note.text.hasPrefix("Pi did not stop the turn") } else { false } },
              "pi: a stop Pi does not end in time ends its program, and says so")

        // A program that ends by itself in an error says why, with its standard error.
        let failing = PiScript([.error("shellstar-left-out: -p --list-models")] + begin + [.app(#"{"id":"made-req-5","message":"Hi","type":"prompt"}"#),
                                        .pi(#"{"id":"made-req-5","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
                                        .error("Error: No API key found for shellstar."), .exit(1)])
        let broken = PiRpcEngine(messages: "made", extensionFile: nil) { _, _ in failing.connection }
        let gone = PiWatch(broken, folder: piProject)
        try await broken.start(ChatStart(folder: piProject, model: "demo", permission: .bypass))
        try await broken.send(ChatUserMessage(text: "Hi"))
        chat = await gone.wait(.seconds(5)) { $0.session.ended }
        check(chat.session.status == .ended(error: "Pi stopped (exit code 1).") && broken.modes.isEmpty && !broken.capabilities.approvals
              && chat.session.permission == .bypass
              && chat.turns.flatMap(\.items).contains { if case .notice(let note) = $0.content { note.text == "Error: No API key found for shellstar." } else { false } },
              "pi: without the extension Pi asks nothing and has no modes; a program that ends in an error says why")
        let leftOut = gone.events.compactMap { event -> String? in if case .notice(_, let note) = event { note.text } else { nil } }
        check(leftOut.contains("Pi started without this folder's words for its terminal, which its Chat view does not take: -p --list-models")
              && !leftOut.contains { $0.contains("shellstar-left-out") },
              "pi: the launcher's word that it left out some of the folder's words is a notice, not an error")
        var refused = false
        do { try await broken.send(ChatUserMessage(text: "Hi")) } catch { refused = true }
        check(refused, "pi: an ended program takes no message")
    }
}

extension Tests {
    /// Which changes Accept Edits lets through without asking, as the engine decides it, the extension's way.
    static func piInside(_ temp: URL) throws {
        let root = temp.appendingPathComponent("pi-inside").path, folder = root + "/proj", home = root + "/home"
        for dir in [folder + "/src", folder + "/.git/hooks", home, root + "/elsewhere"] { try fm.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(atPath: folder + "/zshrc", withDestinationPath: home + "/.zshrc")
        try fm.createSymbolicLink(atPath: folder + "/out", withDestinationPath: root + "/elsewhere")
        try fm.createSymbolicLink(atPath: folder + "/docs", withDestinationPath: folder + "/src")
        let inside = { (path: String) in PiChat.editsInside(.object(["path": .string(path)]), folder: folder, home: home) }
        check(inside("notes.txt") && inside("src/new/a.swift") && inside(folder + "/src/b.swift") && inside("@src/c.swift") && inside("./src/../d.txt")
              && inside("docs/e.md"),
              "pi: Accept Edits changes files in the chat's folder without asking, by a link within it too")
        check(!inside("../other/x") && !inside("~/.zshrc") && !inside("~") && !inside(home + "/.ssh/authorized_keys") && !inside(".git/hooks/pre-commit")
              && !inside(".GIT/config") && !inside("src/../.git/hooks/post-merge") && !inside("zshrc") && !inside("out/x.txt") && !inside(".") && !inside("")
              && !PiChat.editsInside(nil, folder: folder) && !PiChat.editsInside(.object(["path": .string("a.txt")]), folder: ""),
              "pi: Accept Edits asks before a change outside the folder, by a link that leads out of it, or in its .git folder")
    }

    /// Calls another tool makes (a codemode script's) are asked about as the model's are, their cards under that call,
    /// and in Accept Edits only changes in the folder go through without asking.
    static func piNested() async throws {
        let state = #"{"id":"nest-req-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"demo","provider":"shellstar","input":["text"],"contextWindow":1000},"thinkingLevel":"off","sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5e"}}"#
        let asking = { (id: String, call: String, tool: String, parent: String?) -> PiScript.Step in
            let title = "shellstar-approval {\\\"id\\\":\\\"\(call)\\\",\\\"tool\\\":\\\"\(tool)\\\"" + (parent.map { ",\\\"parent\\\":\\\"\($0)\\\"" } ?? "") + "}"
            return .pi(#"{"type":"extension_ui_request","id":"\#(id)","method":"select","title":"\#(title)","options":["allow_once","allow_always","reject_once"]}"#)
        }
        let nested = { (call: String, tool: String, args: String) -> PiScript.Step in
            .pi(#"{"type":"tool_execution_start","toolCallId":"\#(call)","toolName":"\#(tool)","args":\#(args),"parentToolCallId":"c1"}"#)
        }
        let ended = { (call: String, failed: Bool) -> PiScript.Step in
            .pi(#"{"type":"tool_execution_end","toolCallId":"\#(call)","toolName":"t","result":{"content":[{"type":"text","text":"ok"}]},"isError":\#(failed),"parentToolCallId":"c1"}"#)
        }
        let steps: [PiScript.Step] = [
            .app(#"{"id":"nest-req-1","type":"get_state"}"#), .pi(state),
            .app(#"{"id":"nest-req-2","type":"get_available_thinking_levels"}"#),
            .pi(#"{"id":"nest-req-2","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["off"]}}"#),
            .app(#"{"id":"nest-req-3","type":"get_available_models"}"#),
            .pi(#"{"id":"nest-req-3","type":"response","command":"get_available_models","success":true,"data":{"models":[{"provider":"shellstar","id":"demo"}]}}"#),
            .app(#"{"id":"nest-req-4","type":"get_commands"}"#), .pi(#"{"id":"nest-req-4","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"shellstar-mode","source":"extension"}]}}"#),
            .app(#"{"id":"nest-req-5","message":"/shellstar-mode acceptEdits","type":"prompt"}"#),
            .pi(#"{"id":"nest-req-5","type":"response","command":"prompt","success":true,"data":{"disposition":"handled"}}"#),
            .app(#"{"id":"nest-req-6","message":"Go","type":"prompt"}"#),
            .pi(#"{"id":"nest-req-6","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
            .pi(#"{"type":"agent_start"}"#),
            .pi(#"{"type":"tool_execution_start","toolCallId":"c1","toolName":"codemode","args":{"code":"await tools.write({path: 'a.txt'})"}}"#),
            asking("d1", "c1", "codemode", nil),
            .app(#"{"id":"d1","type":"extension_ui_response","value":"allow_once"}"#),
            // A change in the folder goes through; one outside it, or in its .git folder, is asked about, under c1.
            nested("c1/1", "write", #"{"path":"src/a.txt","content":"x"}"#), ended("c1/1", false),
            nested("c1/2", "write", #"{"path":"/Users/someone/.zshrc","content":"x"}"#),
            asking("d2", "c1/2", "write", "c1"),
            .app(#"{"id":"d2","type":"extension_ui_response","value":"reject_once"}"#),
            ended("c1/2", true),
            nested("c1/3", "edit", #"{"path":".git/hooks/pre-commit","edits":[{"oldText":"a","newText":"b"}]}"#),
            asking("d3", "c1/3", "edit", "c1"),
            .app(#"{"id":"d3","type":"extension_ui_response","value":"allow_once"}"#),
            ended("c1/3", false),
            nested("c1/4", "bash", #"{"command":"make deploy"}"#),
            asking("d4", "c1/4", "bash", "c1"),
            .app(#"{"id":"d4","type":"extension_ui_response","value":"reject_once"}"#),
            ended("c1/4", true),
            .pi(#"{"type":"tool_execution_end","toolCallId":"c1","toolName":"codemode","result":{"content":[{"type":"text","text":"done"}]},"isError":false}"#),
            .pi(#"{"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"Done"}],"stopReason":"stop"}}"#),
            .pi(#"{"type":"agent_settled","aborted":false}"#),
            .end(143),
        ]
        let script = PiScript(steps)
        let engine = PiRpcEngine(messages: "nest", extensionFile: "/x/pi-chat.js", grace: .milliseconds(150)) { _, _ in script.connection }
        let watch = PiWatch(engine, folder: piProject, permission: .acceptEdits)
        try await engine.start(ChatStart(folder: piProject, model: "demo", permission: .acceptEdits))
        try await engine.send(ChatUserMessage(text: "Go"))
        var chat = await watch.wait(.seconds(5)) { $0.pendingApproval != nil }
        if let asked = chat.pendingApproval { try await engine.respond(to: asked.id, with: .once) }
        // Each nested question: under the call that made it, with its own call waiting.
        var under: [String?] = [], waited: [ChatToolCall.Status?] = [], answered: Set<String> = []
        for answer in [ChatApproval.Option.deny, .once, .deny] {
            // The watcher may not have seen the last answer yet: the next card is one not answered.
            let seen = answered
            chat = await watch.wait(.seconds(5)) { chat in
                chat.pendingApproval.map { !seen.contains($0.id) && chat.item($0.id)?.parent == "c1" } ?? false
            }
            guard let asked = chat.pendingApproval, !answered.contains(asked.id) else { break }
            answered.insert(asked.id)
            under.append(chat.item(asked.id)?.parent)
            if let call = asked.approval.tool, case .tool(let tool)? = chat.item(call)?.content { waited.append(tool.status) } else { waited.append(nil) }
            try await engine.respond(to: asked.id, with: answer)
        }
        chat = await watch.wait(.seconds(5)) { $0.openTurn == nil }
        let calls = Dictionary(chat.turns.flatMap(\.items).compactMap { item -> (String, (ChatItem, ChatToolCall))? in
            if case .tool(let call) = item.content { (item.id, (item, call)) } else { nil } }, uniquingKeysWith: { first, _ in first })
        check(under == ["c1", "c1", "c1"] && waited == [.pending, .pending, .pending]
              && chat.turns.flatMap(\.items).filter { if case .approval = $0.content { true } else { false } }.count == 4,
              "pi: a call another tool makes is asked about as the model's are, its card under that call, which names it")
        check(calls["c1/1"]?.0.parent == "c1" && calls["c1/1"]?.1.status == .done && calls["c1/2"]?.1.status == .failed
              && calls["c1/3"]?.1.status == .done && calls["c1/4"]?.1.status == .failed && script.mismatches.isEmpty,
              "pi: in Accept Edits a change in the folder runs at once; one outside it or in .git, and a command, wait for the person")
        await engine.stop()
    }

    /// A write over a file whose text the engine does not read (not UTF-8, or too large) is no new file, so Review
    /// does not take it back by sending the file to the Trash; a write of a file that was not there is.
    static func piOverwrite(_ temp: URL) async throws {
        let folder = temp.appendingPathComponent("pi-overwrite").path
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try Data([0xff, 0xfe, 0x00, 0x81]).write(to: URL(fileURLWithPath: folder + "/old.bin"))
        let state = #"{"id":"over-req-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"demo","provider":"shellstar","input":["text"],"contextWindow":1000},"thinkingLevel":"off","sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5e"}}"#
        let write = { (call: String, file: String) -> [PiScript.Step] in
            [.pi(#"{"type":"tool_execution_start","toolCallId":"\#(call)","toolName":"write","args":{"path":"\#(file)","content":"new\n"}}"#),
             .pi(#"{"type":"tool_execution_end","toolCallId":"\#(call)","toolName":"write","result":{"content":[{"type":"text","text":"ok"}]},"isError":false}"#)]
        }
        let steps: [PiScript.Step] = [
            .app(#"{"id":"over-req-1","type":"get_state"}"#), .pi(state),
            .app(#"{"id":"over-req-2","type":"get_available_thinking_levels"}"#),
            .pi(#"{"id":"over-req-2","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["off"]}}"#),
            .app(#"{"id":"over-req-3","type":"get_available_models"}"#),
            .pi(#"{"id":"over-req-3","type":"response","command":"get_available_models","success":true,"data":{"models":[{"provider":"shellstar","id":"demo"}]}}"#),
            .app(#"{"id":"over-req-4","type":"get_commands"}"#), .pi(#"{"id":"over-req-4","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"shellstar-mode","source":"extension"}]}}"#),
            .app(#"{"id":"over-req-5","message":"Go","type":"prompt"}"#),
            .pi(#"{"id":"over-req-5","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
            .pi(#"{"type":"agent_start"}"#),
        ] + write("w1", "old.bin") + write("w2", "new.txt") + [
            .pi(#"{"type":"message_end","message":{"role":"assistant","content":[{"type":"text","text":"Done"}],"stopReason":"stop"}}"#),
            .pi(#"{"type":"agent_settled","aborted":false}"#),
            .end(143),
        ]
        let script = PiScript(steps)
        let engine = PiRpcEngine(messages: "over", extensionFile: "/x/pi-chat.js", grace: .milliseconds(150)) { _, _ in script.connection }
        let watch = PiWatch(engine, folder: folder)
        try await engine.start(ChatStart(folder: folder, model: "demo", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let chat = await watch.wait(.seconds(5)) { $0.openTurn == nil && !$0.turns.isEmpty }
        let diffs = chat.turns.flatMap(\.items).compactMap { item -> DiffModel? in if case .tool(let call) = item.content { call.diffs.first } else { nil } }
        check(diffs.count == 2 && diffs[0].path == "old.bin" && !diffs[0].created && diffs[0].overwritten
              && diffs[1].path == "new.txt" && diffs[1].created && !diffs[1].overwritten && script.mismatches.isEmpty,
              "pi: a write over a file that was there, its text unread, is no new file; one of a file that was not there is")
        await engine.stop()
    }

    /// Without its extension Pi would ask nothing: a chat in a mode that asks does not start.
    static func piUnguarded() async throws {
        // Pi starting would end the chat with other words.
        let engine = PiRpcEngine(messages: "bare", extensionFile: nil) { _, _ in throw ChatEngineError.refused("Pi started.") }
        let watch = PiWatch(engine, folder: piProject, permission: .plan)
        var words = ""
        do { try await engine.start(ChatStart(folder: piProject, model: "demo", permission: .plan)) } catch { words = "\(error)" }
        let chat = await watch.wait(.seconds(5)) { $0.session.ended }
        check(!words.contains("Pi started.") && chat.session.ended && words.contains("does not start in Read Only")
              && words.contains("start the chat in Never Ask"),
              "pi: without its extension a chat that should ask does not start, and says why")
    }
}

extension Tests {
    /// A Pi conversation that Pi's terminal program outside the app went on with by its id is not opened again in the
    /// Chat view. Pi is a Node script, which keeps no file of the session open.
    static func piWriters() {
        let id = "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
        let table = [ProcessEntry(pid: 601, parent: 1, group: 601), ProcessEntry(pid: 602, parent: 1, group: 602),
                     ProcessEntry(pid: 603, parent: 1, group: 603)]
        let programs: [pid_t: String] = [601: "/opt/homebrew/bin/node", 602: "/usr/bin/less", 603: "/opt/homebrew/bin/node"]
        let words: [pid_t: [String]] = [
            601: ["node", "/Users/someone/.npm-global/bin/pi", "-e", "/x/hooks/pi-chat.js", "--session", id],
            602: ["less", "/Users/someone/.pi/agent/sessions/--Users-someone-proj--/2026-12-21_\(id).jsonl"],
            603: ["node", "/Users/someone/.npm-global/bin/pi", "--session-id", "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c"],
        ]
        func outside(_ session: String, own: Set<pid_t> = []) -> pid_t? {
            ChatWriters.outside("pi", session: session, own: own, table: table, executable: { programs[$0] }, files: { _ in [] },
                                arguments: { words[$0] ?? [] })
        }
        check(outside(id) == 601 && outside(id, own: [601]) == nil && outside("0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c") == 603
              && outside("0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5d") == nil && outside("--session") == nil,
              "pi: a terminal Pi that went on with the conversation by its id has it open; a pager showing its file does not")
    }
}

/// All that the engine says of a recording, for the checks of what Aster shows.
func asterPiEvents(_ name: String, _ temp: URL) async throws -> [ChatEvent] { try await piReplayed(name, temp: temp).watch.events }
