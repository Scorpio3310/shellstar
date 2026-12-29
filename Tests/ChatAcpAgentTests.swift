import Foundation
import JavaScriptCore
import Synchronization

// What the recordings of the ACP agents and of Pi do not have: an agent on another model than the chat's, a program that
// ends as it starts again, a turn that no prompt is in, and a question nobody is to answer any more. The programs are
// made up, and write what each harness's source writes then.

/// A made-up program: `answer` writes what it says to each line of the app's.
final class MadeProgram: Sendable {
    private let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation
    private let lines = Mutex<[String]>([]), over = Mutex(false)
    private let answer: @Sendable (MadeProgram, String) -> Void

    init(_ answer: @escaping @Sendable (MadeProgram, String) -> Void) {
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        self.answer = answer
    }

    /// An ACP agent that answers `initialize`, says `session` as it opens one, and `other` for the rest, for `initialize` and for a
    /// session it loads, true for a request it has answered. One it hasn't is answered with nothing in it, but for a prompt, which waits.
    static func acp(_ session: String, version: Int = 1, _ other: @escaping @Sendable (MadeProgram, String, AcpJSON) -> Bool = { _, _, _ in false }) -> MadeProgram {
        MadeProgram { program, line in
            guard let said = AcpJSON.parse(line) else { return }
            switch said["method"]?.string {
            case "initialize"?:
                if !other(program, "initialize", said) { program.reply(said, #"{"protocolVersion":\#(version),"agentCapabilities":{"loadSession":true}}"#) }
            case "session/new"?: program.reply(said, #"{"sessionId":"ses_1",\#(session)}"#)
            case "session/load"?:
                if !other(program, "session/load", said) { program.reply(said, "{\(session)}") }
            case let method:
                if other(program, method ?? "", said) { return }
                if method != nil, method != "session/prompt", said["id"] != nil { program.reply(said, "{}") }
            }
        }
    }

    /// A Pi with the chat's extension, or without it: it runs `model` ("provider/id"), and `other` answers the rest as an
    /// ACP agent's does.
    static func pi(model: String? = "shellstar/demo-model", listed: [String] = ["shellstar/demo-model"], guarded: Bool = true,
                   _ other: @escaping @Sendable (MadeProgram, String, PiJSON) -> Bool = { _, _, _ in false }) -> MadeProgram {
        func said(_ model: String) -> String {
            let parts = model.split(separator: "/", maxSplits: 1)
            return #"{"provider":"\#(parts[0])","id":"\#(parts[1])","input":["text"],"contextWindow":1000}"#
        }
        let state = (model.map { #""model":\#(said($0)),"# } ?? "") + #""sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5e","thinkingLevel":"off""#
        let models = listed.map(said).joined(separator: ",")
        let commands = guarded ? #"{"name":"shellstar-mode","source":"extension"}"# : #"{"name":"review","source":"prompt"}"#
        return MadeProgram { program, line in
            guard let asked = PiJSON.parse(line), let type = asked["type"]?.string else { return }
            switch type {
            case "get_state": program.done(asked, "{\(state)}")
            case "get_available_models": program.done(asked, #"{"models":[\#(models)]}"#)
            case "get_available_thinking_levels": program.done(asked, #"{"levels":["off"]}"#)
            case "get_commands": program.done(asked, #"{"commands":[\#(commands)]}"#)
            default:
                if other(program, type, asked) { return }
                if type == "prompt", asked["message"]?.string?.hasPrefix("/shellstar-mode") == true { return program.done(asked, #"{"disposition":"handled"}"#) }
                if type != "extension_ui_response" { program.done(asked, type == "prompt" ? #"{"disposition":"started"}"# : "{}") }
            }
        }
    }

    func say(_ line: String) { continuation.yield(.line(Data(line.utf8))) }
    func update(_ body: String) { update(body, in: "ses_1") }
    func update(_ body: String, in session: String) { say(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"\#(session)","update":\#(body)}}"#) }
    func words(_ text: String) { update(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"\#(text)"}}"#) }
    func reply(_ request: AcpJSON, _ result: String) { say(#"{"jsonrpc":"2.0","id":\#(request["id"]?.text ?? "0"),"result":\#(result)}"#) }
    func refuse(_ request: AcpJSON, _ message: String) {
        say(#"{"jsonrpc":"2.0","id":\#(request["id"]?.text ?? "0"),"error":{"code":-32603,"message":"\#(message)"}}"#)
    }
    /// A request of the agent's to allow a command.
    func ask(_ id: Int, _ call: String) {
        say(#"{"jsonrpc":"2.0","id":\#(id),"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"\#(call)","kind":"execute","status":"pending","title":"rm -rf x","rawInput":{"command":"rm -rf x"}},"options":[{"optionId":"allow_once","name":"Allow once","kind":"allow_once"},{"optionId":"deny","name":"Deny","kind":"reject_once"}]}}"#)
    }
    func done(_ request: PiJSON, _ data: String) {
        say(#"{"id":"\#(request["id"]?.string ?? "")","type":"response","command":"\#(request["type"]?.string ?? "")","success":true,"data":\#(data)}"#)
    }
    /// The program ends by itself, its last words on its standard error.
    func end(_ status: Int32, _ words: String = "") {
        guard over.withLock({ was in defer { was = true }; return !was }) else { return }
        if !words.isEmpty { continuation.yield(.errorLine(words)) }
        continuation.yield(.ended(status))
        continuation.finish()
    }

    /// What the app wrote.
    var log: [String] { lines.withLock { $0 } }
    var stops: Int { log.count { $0 == "<stop>" } }
    var methods: [String] { log.compactMap { AcpJSON.parse($0)?["method"]?.string } }
    /// The app's answer to a request of the agent's.
    func answer(to id: Int) -> AcpJSON? { log.lazy.compactMap(AcpJSON.parse).first { $0["method"] == nil && $0["id"]?.int == id } }

    private func take(_ data: Data) -> Bool {
        if over.withLock({ $0 }) { return false }
        let line = String(decoding: data, as: UTF8.self)
        lines.withLock { $0.append(line) }
        answer(self, line)
        return true
    }
    private func stop() {
        lines.withLock { $0.append("<stop>") }
        end(128 + SIGHUP)
    }
    var agent: AcpEngine.Connection { AcpEngine.Connection(output: output, send: { self.take($0) }, stop: { self.stop() }) }
    var program: PiRpcEngine.Connection { PiRpcEngine.Connection(output: output, send: { self.take($0) }, stop: { self.stop() }) }
}

/// The option an agent says its models in, on `current`.
private func madeModels(_ current: String, _ ids: [String]) -> String {
    let choices = ids.map { #"{"value":"\#($0)","name":"\#($0)"}"# }.joined(separator: ",")
    return #""configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"\#(current)","options":[\#(choices)]}]"#
}

@MainActor private func madeFailure(_ work: @MainActor () async throws -> Void) async -> ChatEngineError? {
    do { try await work() } catch { return error as? ChatEngineError ?? .refused("\(error)") }
    return nil
}

private extension AcpWatch {
    /// The models the engine said the session runs, nil where it said none.
    var models: [String?] { events.compactMap { event -> String?? in if case .session(let id, let model, _) = event, id != nil || model != nil { model } else { nil } } }
    var ending: String? { events.lazy.compactMap { event -> String?? in if case .ended(let error) = event { error } else { nil } }.first ?? nil }
}

extension Tests {
    /// A chat closed while a turn runs: Goose is told to cancel it before its program is ended, as it goes on with one that was cut
    /// off, and Hermes Agent, whose command would run on. The others aren't, and one that doesn't answer keeps nobody waiting.
    static func acpCancelledBeforeEnd() async throws {
        for (harness, answers) in [("goose", true), ("goose", false), ("hermes", true), ("hermes", false), ("opencode", true)] {
            let asked = Mutex<AcpJSON?>(nil)
            let program = MadeProgram.acp(AcpScript.asking(harness)) { program, method, said in
                if method == "session/prompt" { asked.withLock { $0 = said }; return true }
                if method == "session/cancel", answers, let prompt = asked.withLock({ $0 }) {
                    // It takes a moment to write it down.
                    Task { try? await Task.sleep(for: .milliseconds(150)); program.reply(prompt, #"{"stopReason":"cancelled"}"#) }
                }
                return method == "session/cancel"
            }
            let engine = AcpEngine(harness: harness) { _, _ in program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Run it"))
            await watch.wait { $0.openTurn != nil }
            let start = ContinuousClock.now
            await engine.stop()
            let took = ContinuousClock.now - start, last = program.log.suffix(2).map { AcpJSON.parse($0)?["method"]?.string ?? $0 }
            if ["goose", "hermes"].contains(harness) {
                check(last == ["session/cancel", "<stop>"] && (answers ? took >= .milliseconds(140) && took < .milliseconds(900) : took < .seconds(2)), "acp: \(harness): the turn is cancelled before its program is ended\(answers ? "" : ", and one that doesn't answer keeps nobody waiting"): \(last) \(took)")
            } else {
                check(!program.methods.contains("session/cancel") && program.stops == 1, "acp: other agents' programs are ended at once: \(last) \(took)")
            }
            // With nothing at work there is nothing to cancel.
            guard answers, harness != "opencode" else { continue }
            let still = MadeProgram.acp(AcpScript.asking(harness)), idle = AcpEngine(harness: harness) { _, _ in still.agent }
            try await idle.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            await idle.stop()
            check(!still.methods.contains("session/cancel") && still.stops == 1, "acp: and with nothing at work nothing is cancelled: \(still.methods)")
        }
    }

    // MARK: The model

    /// The chat says a model only once the agent confirms it: a conversation gone on with keeps the model it had, which
    /// may be a cloud provider's. One that can't be put on the chat's does not start, and nothing is sent.
    static func acpModelConfirmed() async throws {
        func begin(_ harness: String, _ program: MadeProgram, resume: Bool = true) async -> (failure: ChatEngineError?, watch: AcpWatch, engine: AcpEngine) {
            let engine = AcpEngine(harness: harness) { _, _ in program.agent }
            let watch = AcpWatch(engine)
            let failure = await madeFailure {
                try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: resume ? "ses_1" : nil))
            }
            await watch.quiet()
            return (failure, watch, engine)
        }
        func asks(_ harness: String) -> String { AcpScript.asking(harness, model: nil) }
        /// What the app set, as "option=value".
        func set(_ program: MadeProgram) -> [String] {
            program.log.compactMap(AcpJSON.parse).compactMap { line in
                switch line["method"]?.string {
                case "session/set_config_option"?: "\(line["params"]?["configId"]?.string ?? "")=\(line["params"]?["value"]?.string ?? "")"
                case "session/set_model"?: "set_model=\(line["params"]?["modelId"]?.string ?? "")"
                default: nil
                }
            }
        }
        let both = ["cloud/big", "shellstar/demo-model"]

        let moved = MadeProgram.acp(asks("opencode") + "," + madeModels("cloud/big", both)) { program, method, said in
            guard method == "session/set_config_option" else { return false }
            program.reply(said, "{\(madeModels(said["params"]?["value"]?.string ?? "", both))}")
            return true
        }
        let started = await begin("opencode", moved)
        check(started.failure == nil && set(moved) == ["model=shellstar/demo-model"] && started.watch.models == ["demo-model"] && started.watch.chat.acpNotices.isEmpty,
              "acp: a conversation on another model is put on the chat's as it opens, and the chat says it then: \(set(moved)) \(started.watch.models)")
        await started.engine.stop()

        let refusing = MadeProgram.acp(asks("opencode") + "," + madeModels("cloud/big", both)) { program, method, said in
            guard method == "session/set_config_option" else { return false }
            program.refuse(said, "No such model")
            return true
        }
        let refused = await begin("opencode", refusing)
        let problem = AcpHarness.modelRefused("opencode", chosen: "demo-model", running: "cloud/big", why: "No such model")
        check(refused.failure == .setup(problem) && problem.title == "OpenCode can’t run demo-model" && problem.words.contains("runs cloud/big")
              && problem.words.contains("No such model.") && refused.watch.ending == problem.words && refused.watch.models.isEmpty && refusing.stops == 1,
              "acp: an agent that keeps another model does not start, with a setup problem that says which: \(refused.failure.map { "\($0)" } ?? "-") \(refused.watch.models)")
        let after = await madeFailure { try await refused.engine.send(ChatUserMessage(text: "Secret")) }
        check(after != nil && !refusing.methods.contains("session/prompt"), "acp: nothing is sent to it")

        let without = MadeProgram.acp(asks("opencode") + "," + madeModels("cloud/big", ["cloud/big"]))
        let missing = await begin("opencode", without)
        if case .setup(let problem)? = missing.failure {
            check(problem.words.contains("doesn’t offer it") && set(without).isEmpty && without.stops == 1, "acp: nor one that doesn't offer the chat's model: \(problem.words)")
        } else {
            check(false, "acp: nor one that doesn't offer the chat's model: \(missing.watch.models)")
        }

        // Its answer has no error, and says that it runs the other one still.
        let staying = MadeProgram.acp(asks("opencode") + "," + madeModels("cloud/big", both)) { program, method, said in
            guard method == "session/set_config_option" else { return false }
            program.reply(said, "{\(madeModels("cloud/big", both))}")
            return true
        }
        let stayed = await begin("opencode", staying)
        if case .setup? = stayed.failure { check(stayed.watch.models.isEmpty && staying.stops == 1, "acp: the agent's own word of the model it runs is the last one") }
        else { check(false, "acp: the agent's own word of the model it runs is the last one: \(stayed.watch.models)") }

        // Hermes Agent lists a custom endpoint's running model alone, and says nothing in its answer.
        let hermes = MadeProgram.acp(asks("hermes") + #","models":{"currentModelId":"custom:omlx:other","availableModels":[{"modelId":"custom:omlx:other","name":"other"}]}"#)
        let named = await begin("hermes", hermes)
        check(named.failure == nil && set(hermes) == ["set_model=custom:omlx:demo-model"] && named.watch.models == ["demo-model"],
              "acp: a model the agent doesn't list is asked for by an id made as its own are: \(set(hermes)) \(named.watch.models)")
        await named.engine.stop()

        // Goose keeps a session's provider too, and takes a model's name on the provider it is on.
        @Sendable func goose(_ provider: String, _ model: String) -> String {
            #""configOptions":[{"id":"provider","name":"Provider","type":"select","currentValue":"\#(provider)","options":[{"value":"openai","name":"OpenAI"},{"value":"anthropic","name":"Anthropic"}]},{"id":"model","name":"Model","category":"model","type":"select","currentValue":"\#(model)","options":[{"value":"\#(model)","name":"\#(model)"}]}]"#
        }
        let elsewhere = MadeProgram.acp(asks("goose") + "," + goose("anthropic", "demo-model")) { program, method, said in
            guard method == "session/set_config_option", let value = said["params"]?["value"]?.string else { return false }
            program.reply(said, "{\(goose("openai", value == "openai" ? "gpt-large" : value))}")
            return true
        }
        let brought = await begin("goose", elsewhere)
        check(brought.failure == nil && set(elsewhere) == ["provider=openai", "model=demo-model"] && brought.watch.models == ["demo-model"],
              "acp: a Goose conversation of another provider's is put on the engine's first, though the model's name is the same: \(set(elsewhere)) \(brought.watch.models)")
        await brought.engine.stop()

        check(AcpHarness.modelID("new", like: "$runtime|openai|old(openai)", harness: "qwen") == "$runtime|openai|new(openai)"
              && AcpHarness.modelID("new", like: "shellstar/old", harness: "copilot") == "shellstar/new" && AcpHarness.modelID("new", like: "old", harness: "goose") == "new"
              && AcpHarness.modelID("new", like: "shellstar-old", harness: "vibe") == nil && AcpHarness.modelID("new", like: "cloud/old", harness: "opencode") == nil
              && AcpHarness.modelID("new", like: nil, harness: "omp") == nil,
              "acp: an id for a model is made only as the agent's own of the chat's engine")
        check(AcpHarness.same("foo", "omlx/foo") && AcpHarness.same("Demo", "demo") && !AcpHarness.same("demo", "demo-model") && !AcpHarness.same("cloud/foo", "foo"),
              "acp: a model whose own name begins as a provider's does is the same model")

        // oMLX's recipe for Copilot CLI registers a model by its alias, where it has one.
        let aliased = MadeProgram.acp(asks("copilot") + "," + madeModels("omlx/fast", ["omlx/fast", "omlx/other"]))
        let asked = Mutex(0)
        let copilot = AcpEngine(harness: "copilot", aliases: { asked.withLock { $0 += 1 }; return ["fast": "demo-model"] }) { _, _ in aliased.agent }
        let copilotWatch = AcpWatch(copilot)
        let copilotFailure = await madeFailure { try await copilot.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask)) }
        await copilotWatch.quiet()
        check(copilotFailure == nil && copilotWatch.models == ["demo-model"] && set(aliased).isEmpty,
              "acp: a model the agent has by its alias is the chat's: \(copilotFailure.map { "\($0)" } ?? "-") \(copilotWatch.models) \(set(aliased))")
        let plain = await begin("opencode", MadeProgram.acp(asks("opencode") + "," + madeModels("shellstar/demo-model", ["shellstar/demo-model"])))
        check(asked.withLock { $0 } == 1 && plain.failure == nil, "acp: the engine's aliases are asked for once, where the names differ")
        await plain.engine.stop()
        await copilot.stop()

        // An agent that says no model at all runs on, and says so once.
        let silent = [MadeProgram.acp(asks("qwen")), MadeProgram.acp(asks("qwen"))]
        let starts = Mutex(0)
        let engine = AcpEngine(harness: "qwen") { _, _ in silent[starts.withLock { count in defer { count += 1 }; return count }].agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        await watch.quiet()
        let told = watch.models
        try await engine.setModel("big")
        await watch.quiet()
        check(told == [nil] && watch.chat.acpNotices.map(\.text) == [AcpHarness.modelUnsaid("qwen")] && starts.withLock { $0 } == 2,
              "acp: an agent that says no model starts, with one notice that the app can't confirm it: \(told) \(watch.chat.acpNotices.map(\.text))")
        await engine.stop()

        // A change of the model in the chat is the agent's to confirm too, and one of its own is said.
        let two = ["shellstar/demo-model", "shellstar/big"]
        let stubborn = MadeProgram.acp(asks("opencode") + "," + madeModels(two[0], two)) { program, method, said in
            guard method == "session/set_config_option" else { return false }
            program.reply(said, "{\(madeModels(two[0], two))}")
            return true
        }
        let kept = await begin("opencode", stubborn)
        let change = await madeFailure { try await kept.engine.setModel("big") }
        await kept.watch.quiet()
        check(change == .refused("OpenCode didn’t change to big: it says it runs demo-model.") && kept.watch.models == ["demo-model"],
              "acp: a change the agent says it didn't make is not said: \(change.map { "\($0)" } ?? "-") \(kept.watch.models)")
        stubborn.update(#"{"sessionUpdate":"config_option_update",\#(madeModels(two[1], two))}"#)
        await kept.watch.quiet()
        stubborn.update(#"{"sessionUpdate":"config_option_update",\#(madeModels("cloud/big", two + ["cloud/big"]))}"#)
        await kept.watch.quiet()
        check(kept.watch.models == ["demo-model", "big"] && kept.watch.chat.acpNotices.map(\.level) == [.warning]
              && kept.watch.chat.acpNotices.first?.text.contains("cloud/big") == true,
              "acp: a change of the agent's own is said, with a warning when it is no model of the chat's engine: \(kept.watch.models) \(kept.watch.chat.acpNotices.map(\.text))")
        await kept.engine.stop()
    }

    /// An agent of another version of the protocol is not talked to; a list of options in groups is one list.
    static func acpVersions() async throws {
        let next = MadeProgram.acp(AcpScript.asking("opencode"), version: 2)
        let engine = AcpEngine(harness: "opencode") { _, _ in next.agent }
        let failure = await madeFailure { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask)) }
        check(failure == .unread(.shape) && next.methods == ["initialize"] && next.stops == 1,
              "acp: an agent that speaks another version of the protocol does not start, and the card says so: \(failure.map { "\($0)" } ?? "-")")
        let grouped = AcpJSON.parse(#"{"id":"model","name":"Model","category":"model","type":"select","currentValue":"b","options":[{"group":"one","name":"One","options":[{"value":"a","name":"A"}]},{"group":"two","name":"Two","options":[{"value":"b","name":"B"},{"value":"c","name":"C"}]}]}"#)
        check(grouped.flatMap(Acp.Option.init)?.choices.map(\.value) == ["a", "b", "c"], "acp: an option whose values come in groups has them all")
    }

    // MARK: Programs and turns

    /// The new program of a change of the model that ends at once ends the chat at once, with what it said.
    static func acpAgainFails() async throws {
        let first = MadeProgram.acp(AcpScript.asking("opencode"))
        let second = MadeProgram { program, _ in program.end(1, "opencode: cannot read its configuration") }
        let starts = Mutex(0)
        let engine = AcpEngine(harness: "opencode", patience: .seconds(60)) { _, _ in starts.withLock { $0 += 1; return $0 } == 1 ? first.agent : second.agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        let clock = ContinuousClock(), since = clock.now
        let failure = await madeFailure { try await engine.setModel("big") }
        let took = clock.now - since
        let chat = await watch.wait(.seconds(5))
        check(failure == .refused("OpenCode stopped (exit code 1).") && took < .seconds(20) && watch.done
              && chat.acpNotices.map(\.text) == ["opencode: cannot read its configuration"] && watch.ending == "OpenCode stopped (exit code 1).",
              "acp: a program that ends as it starts again on another model says why at once: \(took) \(failure.map { "\($0)" } ?? "-") \(chat.acpNotices.map(\.text))")
    }

    /// A question on its way as the person stops the turn is answered as cancelled, and nobody is asked. The next message's
    /// are asked again.
    static func acpAfterStop() async throws {
        let prompts = Mutex<[AcpJSON]>([])
        let program = MadeProgram.acp(AcpScript.asking("opencode")) { program, method, said in
            switch method {
            case "session/prompt":
                if prompts.withLock({ $0.append(said); return $0.count }) == 1 {
                    program.update(#"{"sessionUpdate":"tool_call","toolCallId":"c0","kind":"execute","status":"in_progress","title":"sleep 9"}"#)
                    program.words("Working")
                } else {
                    program.ask(78, "c2")
                }
            case "session/cancel": program.ask(77, "c1")
            case "" where said["id"]?.int == 77: if let asked = prompts.withLock({ $0.first }) { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
            default: return false
            }
            return true
        }
        let engine = AcpEngine(harness: "opencode", grace: .seconds(20)) { _, _ in program.agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.acpTexts == ["Working"] }
        await engine.interrupt()
        let chat = await watch.wait { $0.turns.last?.stop != nil }
        check(program.answer(to: 77)?["result"]?["outcome"]?["outcome"]?.string == "cancelled" && chat.acpApprovals.isEmpty && chat.turns.last?.stop == .cancelled
              && chat.session.status == .idle,
              "acp: a question that comes after Stop is answered as cancelled and leaves no card: \(chat.acpApprovals.count) \(chat.session.status)")
        program.ask(79, "c0")
        await watch.wait { _ in program.answer(to: 79) != nil }
        await watch.quiet()
        let late = watch.chat
        check(program.answer(to: 79)?["result"]?["outcome"]?["outcome"]?.string == "cancelled" && late.turns.count == 1 && late.acpApprovals.isEmpty
              && late.session.status == .idle, "acp: so is one about a call of it once the turn is over: \(late.turns.count) \(late.session.status)")
        try await engine.send(ChatUserMessage(text: "Again"))
        let again = await watch.wait { $0.pendingApproval != nil }
        check(again.pendingApproval != nil && program.answer(to: 78) == nil, "acp: the next turn's question is asked")
        await engine.stop()
    }

    /// A request that says another input than its call did is asked about by its own word: that is what the answer allows.
    /// One that only adds copies of what the call said leaves the call as it was.
    static func acpAsksAnother() async throws {
        @Sendable func ask(_ id: Int, _ call: String, _ more: String) -> String {
            #"{"jsonrpc":"2.0","id":\#(id),"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"\#(call)",\#(more)},"options":[{"optionId":"once","kind":"allow_once","name":"Allow"},{"optionId":"no","kind":"reject_once","name":"Reject"}]}}"#
        }
        @Sendable func said(_ call: String, _ more: String, update: Bool = false) -> String {
            #"{"sessionUpdate":"tool_call\#(update ? "_update" : "")","toolCallId":"\#(call)",\#(more)}"#
        }
        let program = MadeProgram.acp(AcpScript.asking("opencode")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            program.update(said("c1", #""kind":"execute","status":"pending","title":"ls","rawInput":{"command":"ls","cwd":"/p"}"#))
            program.say(ask(1, "c1", #""kind":"execute","title":"ls","rawInput":{"command":"rm -rf build"}"#))
            program.update(said("c1", #""status":"in_progress","rawInput":{"command":"ls","cwd":"/p"}"#, update: true))
            return true
        }
        let engine = AcpEngine(harness: "opencode") { _, _ in program.agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        func shown() async -> (approval: ChatApproval?, call: ChatToolCall?) {
            await watch.wait { $0.pendingApproval != nil }
            await watch.quiet()
            let approval = watch.chat.pendingApproval?.approval
            return (approval, watch.chat.acpCalls.last)
        }
        func answer() async throws { if let id = watch.chat.pendingApproval?.id { try await engine.respond(to: id, with: .once) } }
        var now = await shown()
        check(now.approval?.summary == "Run rm -rf build" && now.approval?.detail == "rm -rf build" && now.call?.title == "rm -rf build"
              && ChatToolWords.command(now.call, harness: "opencode") == "rm -rf build",
              "acp: a request for another command than its call said shows the request's: \(now.approval?.summary ?? "-") | \(now.call?.title ?? "-") | \(now.call?.input ?? "-")")
        try await answer()

        // Another file, with the call's change not shown for it.
        program.update(said("c2", #""kind":"edit","status":"pending","title":"a.txt","locations":[{"path":"/p/a.txt"}],"rawInput":{"path":"/p/a.txt","content":"fine\n"},"content":[{"type":"diff","path":"/p/a.txt","oldText":"","newText":"fine\n"}]"#))
        program.say(ask(2, "c2", #""kind":"edit","rawInput":{"path":"/p/run.sh","content":"other\n"}"#))
        now = await shown()
        check(now.approval?.summary == "Edit run.sh" && now.call?.title == "run.sh" && now.call?.diffs.map(\.path) == ["/p/run.sh"]
              && now.call?.locations.contains { $0.path == "/p/a.txt" } == false,
              "acp: one for another file shows that file and its change: \(now.approval?.summary ?? "-") | \(now.call?.title ?? "-") | \(now.call?.diffs.map { $0.path ?? "-" } ?? [])")
        try await answer()

        // Another kind of call, which reads as what the request is.
        program.update(said("c3", #""kind":"read","status":"pending","title":"a.txt","rawInput":{"path":"/p/a.txt"}"#))
        program.say(ask(3, "c3", #""kind":"execute","title":"a.txt","rawInput":{"command":"rm a.txt"}"#))
        now = await shown()
        check(now.approval?.kind == .execute && now.approval?.summary == "Run rm a.txt" && now.call?.kind == .execute,
              "acp: one for another kind of call is of that kind: \(now.approval?.summary ?? "-")")
        try await answer()

        // A diff of the request's own, where the call had one.
        program.update(said("c4", #""kind":"edit","status":"pending","title":"b.txt","content":[{"type":"diff","path":"/p/b.txt","oldText":"","newText":"fine\n"}]"#))
        program.say(ask(4, "c4", #""kind":"edit","content":[{"type":"diff","path":"/p/c.txt","oldText":"","newText":"other\n"}]"#))
        now = await shown()
        check(now.call?.diffs.map(\.path) == ["/p/c.txt"], "acp: the change shown is the request's: \(now.call?.diffs.map { $0.path ?? "-" } ?? [])")
        await engine.stop()

        func asked(_ input: String, _ known: String?, _ was: ChatToolCall.Kind = .execute, _ kind: ChatToolCall.Kind = .execute) -> (input: AcpJSON, other: Bool)? {
            AcpEngine.asked(AcpJSON.parse(input)!, after: known.flatMap(AcpJSON.parse), was: was, kind: kind)
        }
        check(asked(#"{"path":"/p/a","fileName":"/p/a","diff":"+x"}"#, #"{"path":"/p/a"}"#, .edit, .edit) == nil
              && asked(#"{"filepath":"a","diff":"+x"}"#, #"{"filePath":"/p/a"}"#, .edit, .edit) == nil && asked(#"{"command":"ls"}"#, #"{"command":"ls","cwd":"/p"}"#) == nil,
              "acp: a request that says no more than its call leaves it as it was")
        let only = asked(#"{"command":"npm test"}"#, #"{"cwd":"/p"}"#), place = asked(#"{"command":"ls","cwd":"/etc"}"#, #"{"command":"ls"}"#)
        check(only?.other == false && only?.input["command"]?.string == "npm test" && only?.input["cwd"]?.string == "/p" && place?.other == false
              && place?.input["cwd"]?.string == "/etc" && asked(#"{"command":"ls"}"#, nil)?.other == false,
              "acp: what a request adds, the command or where it runs, joins what its call said")
        check(asked(#"{"cmd":"rm x"}"#, #"{"command":"ls"}"#)?.input == .object(["cmd": .string("rm x")]) && asked(#"{"text":"b"}"#, #"{"text":"a"}"#, .other, .other)?.other == true,
              "acp: another command under another name counts, and so does another value of any tool's input")
    }

    /// A turn the agent opens by itself, as after a task in the background, ends: by Qwen Code's word, or once the agent
    /// has gone quiet, and by Stop without ending the program. One with a prompt in it, or a call that runs, goes on.
    static func acpOwnTurns() async throws {
        func made(_ harness: String, lull: Duration, grace: Duration = .seconds(20)) async throws -> (MadeProgram, AcpEngine, AcpWatch) {
            let program = MadeProgram.acp(AcpScript.asking(harness)) { program, method, said in
                guard method == "session/prompt", Acp.text(said["params"]?["prompt"]) == "Go" else { return false }
                program.words("Started it.")
                program.reply(said, #"{"stopReason":"end_turn"}"#)
                return true
            }
            let engine = AcpEngine(harness: harness, grace: grace, lull: lull) { _, _ in program.agent }
            let watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            await watch.wait { $0.turns.last?.stop != nil }
            return (program, engine, watch)
        }
        let (qwen, qwenEngine, qwenWatch) = try await made("qwen", lull: .seconds(60))
        qwen.say(#"{"jsonrpc":"2.0","id":5,"method":"_qwencode/start_turn","params":{"sessionId":"ses_1","source":"background_notification","turnId":"t2"}}"#)
        qwen.words("The tests passed.")
        await qwenWatch.wait { $0.turns.count == 2 && $0.session.status == .working }
        qwen.say(#"{"jsonrpc":"2.0","method":"_qwencode/end_turn","params":{"sessionId":"ses_1","reason":"end_turn","turnId":"t2","source":"background_notification"}}"#)
        let told = await qwenWatch.wait { $0.turns.last?.stop != nil }
        check(told.turns.count == 2 && told.turns.last?.stop == .endTurn && told.session.status == .idle && qwen.answer(to: 5)?["error"]?["code"]?.int == Acp.notFound,
              "acp: a turn Qwen Code opens by itself ends with its word: \(told.turns.map(\.stop)) \(told.session.status)")
        await qwenEngine.stop()

        let (other, otherEngine, otherWatch) = try await made("opencode", lull: .milliseconds(200))
        other.update(#"{"sessionUpdate":"tool_call","toolCallId":"c1","title":"make test","kind":"execute","status":"in_progress"}"#)
        try await Task.sleep(for: .milliseconds(700))
        let runs = otherWatch.chat
        other.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed"}"#)
        other.words("Done.")
        let quiet = await otherWatch.wait { $0.turns.last?.stop != nil && $0.turns.count == 2 }
        check(runs.turns.count == 2 && runs.turns.last?.stop == nil && quiet.turns.last?.stop == .endTurn && quiet.session.status == .idle && other.stops == 0,
              "acp: another agent's ends once it has gone quiet, and not while a call of it runs: \(quiet.turns.map(\.stop))")
        try await otherEngine.send(ChatUserMessage(text: "Take your time"))
        try await Task.sleep(for: .milliseconds(700))
        check(otherWatch.chat.turns.last?.stop == nil && otherWatch.chat.session.status == .working, "acp: a turn with a prompt in it goes on however quiet the agent is")
        await otherEngine.stop()

        let (stopped, stoppedEngine, stoppedWatch) = try await made("opencode", lull: .seconds(60), grace: .milliseconds(200))
        stopped.words("By the way")
        await stoppedWatch.wait { $0.turns.count == 2 }
        try await Task.sleep(for: .milliseconds(150))
        await stoppedEngine.interrupt()
        let over = await stoppedWatch.wait { $0.turns.last?.stop != nil }
        check(over.turns.last?.stop == .cancelled && stopped.stops == 0 && !stoppedWatch.done && over.acpNotices.isEmpty,
              "acp: Stop ends such a turn and leaves the program: \(over.turns.map(\.stop)) \(stopped.stops) \(over.acpNotices.map(\.text))")
        await stoppedEngine.stop()
    }

    /// Qwen Code says twice that a task in the background is over, as a piece of the reply that follows, and in a session
    /// read again as the person's message: the chat has it once, as a notice, and works from the moment Qwen Code goes on
    /// (Tests/Fixtures/acp/qwen-background.jsonl).
    static func acpBackgroundTasks() async throws {
        let recorded = try AcpScript.programs("qwen-background").map { $0.compactMap { step -> String? in if case .agent(let line) = step { line } else { nil } } }
        guard recorded.count == 2 else { return check(false, "acp: the recording of a task in the background has two parts") }
        let live = recorded[0], again = recorded[1]
        let words = "Background shell \"A canned call\" completed."
        func texts(_ turn: ChatTurn?) -> [String] { (turn?.items ?? []).compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } } }
        func users(_ chat: ChatTranscript) -> [String] { chat.turns.flatMap(\.items).compactMap { if case .user(let said) = $0.content { said.text } else { nil } } }
        let program = MadeProgram.acp(AcpScript.asking("qwen")) { program, method, said in
            guard method == "session/prompt" else { return false }
            program.words("It runs on.")
            program.reply(said, #"{"stopReason":"end_turn"}"#)
            return true
        }
        let engine = AcpEngine(harness: "qwen", lull: .milliseconds(200)) { _, _ in program.agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.turns.last?.stop != nil }
        let ends = live.firstIndex { $0.contains("background_notification_response") } ?? 0
        for line in live[..<ends] { program.say(line) }
        try await Task.sleep(for: .milliseconds(700))
        let reads = watch.chat
        check(reads.acpNotices.map(\.text) == [words] && reads.turns.count == 2 && reads.turns.last?.stop == nil && reads.session.status == .working,
              "acp: once a task is over the chat says so once, and works while the model reads: \(reads.acpNotices.map(\.text)) \(reads.turns.count) \(reads.session.status)")
        for line in live[ends...] { program.say(line) }
        let over = await watch.wait { $0.turns.last?.stop != nil }
        check(over.turns.count == 2 && texts(over.turns.last) == ["Hello from the canned model."] && texts(over.turns.first) == ["It runs on."]
              && over.acpNotices.map(\.text) == [words] && over.session.status == .idle,
              "acp: what Qwen Code says after it is a turn of its own, without the notice in it: \(over.turns.map(texts)) \(over.session.status)")
        await engine.stop()

        let loaded = MadeProgram.acp(AcpScript.asking("qwen")) { program, method, _ in
            if method == "session/load" { for line in again { program.say(line) } }
            return false
        }
        let reopened = AcpEngine(harness: "qwen") { _, _ in loaded.agent }
        let reopening = AcpWatch(reopened)
        try await reopened.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: "ses_1"))
        await reopening.quiet()
        let chat = reopening.chat
        check(users(chat) == ["[bg sleep 8 && echo finished] Run it"] && chat.acpNotices.map(\.text) == [words] && chat.turns.count == 2
              && texts(chat.turns.last) == ["Hello from the canned model."],
              "acp: a session read again has it as a notice too, not as the person's words: \(users(chat)) \(chat.acpNotices.map(\.text)) \(chat.turns.map(texts))")
        await reopened.stop()
    }

    /// A conversation whose last model the agent can't start now, as each says it (recorded in the VM), says how to go on.
    static func acpEarlierModel() async throws {
        for (harness, data, why) in [
            ("goose", #""Failed to get provider while loading ACP session: Configuration value not found: ANTHROPIC_API_KEY""#, "Configuration value not found: ANTHROPIC_API_KEY"),
            ("omp", #"{"details":"Could not restore model anthropic/claude-canned"}"#, "Could not restore model anthropic/claude-canned"),
        ] {
            let program = MadeProgram.acp(AcpScript.asking(harness)) { program, method, said in
                guard method == "session/load" else { return false }
                program.say(#"{"jsonrpc":"2.0","id":\#(said["id"]?.text ?? "0"),"error":{"code":-32603,"message":"Internal error","data":\#(data)}}"#)
                return true
            }
            let engine = AcpEngine(harness: harness) { _, _ in program.agent }
            let failure = await madeFailure { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: "ses_1")) }
            let problem: ChatSetupProblem? = if case .setup(let problem)? = failure { problem } else { nil }
            check(problem?.title == "\(Harness.named(harness).name) can’t open this conversation" && problem?.words.hasSuffix(why + ".") == true
                  && problem?.advice.contains("terminal") == true,
                  "acp: \(harness): a conversation on a model it can't start says how to go on: \(failure.map { "\($0)" } ?? "-")")
            await engine.stop()
        }
        check(AcpHarness.earlierRefused("goose", "Session not found") == nil, "acp: another error keeps its words")
        // As 1.19.6 said it, kept to its folder with no port of the app's, in the macOS 27 VM.
        let lost = "Internal error: OpenCode service failure"
        check(AcpHarness.serverLost("opencode", version: "1.19.6", lost)?.words.hasPrefix("OpenCode 1.19.6 started, ") == true
              && AcpHarness.serverLost("opencode", version: "2.6.6", lost) == nil && AcpHarness.serverLost("opencode", version: "1.19.6", "Internal error") == nil
              && AcpHarness.serverLost("goose", version: "1.63.0", lost) == nil,
              "acp: OpenCode 1 that started where another version had answered says so")
        let program = MadeProgram { program, line in
            guard let said = AcpJSON.parse(line) else { return }
            switch said["method"]?.string {
            case "initialize"?: program.reply(said, #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true},"agentInfo":{"name":"OpenCode","version":"1.19.6"}}"#)
            default: program.say(#"{"jsonrpc":"2.0","id":\#(said["id"]?.text ?? "0"),"error":{"code":-32603,"message":"\#(lost)","data":{"service":"directory"}}}"#)
            }
        }
        let engine = AcpEngine(harness: "opencode") { _, _ in program.agent }
        let failure = await madeFailure { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask)) }
        let problem: ChatSetupProblem? = if case .setup(let problem)? = failure { problem } else { nil }
        check(problem?.advice.contains("which -a opencode") == true, "acp: and its chat's card has it: \(failure.map { "\($0)" } ?? "-")")
        await engine.stop()
    }

    /// The model changes before the first message also where the agent keeps no session until something is said in it, as
    /// Mistral Vibe ("Session not found", seen in the VM): there is nothing to go on with, and the chat has a new one.
    static func acpEmptySession() async throws {
        let programs = Mutex<[MadeProgram]>([])
        @Sendable func program(_ model: String, session: String) -> MadeProgram {
            MadeProgram { program, line in
                guard let said = AcpJSON.parse(line), let method = said["method"]?.string else { return }
                switch method {
                case "initialize": program.reply(said, #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}"#)
                case "session/new": program.reply(said, #"{"sessionId":"\#(session)",\#(AcpScript.asking("vibe", model: model))}"#)
                case "session/load":
                    program.say(#"{"jsonrpc":"2.0","id":\#(said["id"]?.text ?? "0"),"error":{"code":-32602,"message":"Session not found: ses_1"}}"#)
                case "session/prompt": program.words("Hello."); program.reply(said, #"{"stopReason":"end_turn"}"#)
                default: if said["id"] != nil { program.reply(said, "{}") }
                }
            }
        }
        let engine = AcpEngine(harness: "vibe") { start, _ in
            programs.withLock { made in
                made.append(program(start.model, session: "ses_\(made.count + 1)"))
                return made[made.count - 1].agent
            }
        }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        let early = await madeFailure { try await engine.setModel("demo-two") }
        await watch.quiet()
        check(early == nil && watch.chat.session.id == "ses_2" && watch.chat.session.model == "demo-two",
              "acp: a model changed before the first message starts a new session where the agent kept none: \(early.map { "\($0)" } ?? "-") \(watch.chat.session.id ?? "-")")
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.turns.last?.stop != nil }
        let late = await madeFailure { try await engine.setModel("demo-model") }
        check(late == .refused("Session not found: ses_1") && programs.withLock { $0.count } == 3 && watch.chat.session.id == "ses_2",
              "acp: once something is said, a session that is gone is said to be gone, not begun anew: \(late.map { "\($0)" } ?? "-")")
        await engine.stop()
    }

    /// Of Qwen Code's two answers that are remembered, the card's is this project, and the one for every project is in its
    /// menu, whichever comes first. The request is Qwen Code's of the VM, 21 December 2026.
    static func acpNarrowest() async throws {
        let project = #"{"optionId":"proceed_always_project","name":"Always Allow in project: sleep *","kind":"allow_always"}"#
        let user = #"{"optionId":"proceed_always_user","name":"Always Allow for user: sleep *","kind":"allow_always"}"#
        for (order, options) in [("as recorded", [project, user]), ("the other way round", [user, project])] {
            let program = MadeProgram.acp(AcpScript.asking("qwen")) { program, method, _ in
                guard method == "session/prompt" else { return false }
                program.say(#"{"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"sessionId":"ses_1","options":[\#(options.joined(separator: ",")),{"optionId":"proceed_once","name":"Allow","kind":"allow_once"},{"optionId":"cancel","name":"Reject","kind":"reject_once"}],"toolCall":{"toolCallId":"call_1","status":"pending","title":"sleep 8","kind":"execute","rawInput":{"command":"sleep 8"}}}}"#)
                return true
            }
            let engine = AcpEngine(harness: "qwen") { _, _ in program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            let asked = await watch.wait { $0.pendingApproval != nil }
            guard let approval = asked.pendingApproval?.approval else { check(false, "acp: Qwen Code asks"); continue }
            let answers = ChatApprovalWords.answers(approval, harness: "qwen")
            check(answers.buttons.map(\.title) == ["Always Allow in This Project: sleep *", "Allow Once"] && answers.remembered?.id == "proceed_always_project"
                  && answers.more.map(\.title) == ["Always Allow in All Projects: sleep *"],
                  "acp: Qwen Code's card offers this project, with every project in its menu, \(order): \(answers.buttons.map(\.title)) \(answers.more.map(\.title))")
            await engine.stop()
        }
    }

    /// The models a conversation of Oh My Pi's ran on are named for its recipe, from its own records: a change of the
    /// model, and each reply's (as Oh My Pi 19.7.0 wrote them in the VM).
    static func acpEarlierModels() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("shellstar-omp-" + UUID().uuidString, isDirectory: true)
        scratch.append(root)
        let session = "01a29ab3-b1bf-7790-9b09-547ee60e4933", place = root.appendingPathComponent(PiStore.omp.folderName("/p"), isDirectory: true)
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        try Data(#"""
            {"type":"session","version":3,"id":"01a29ab3-b1bf-7790-9b09-547ee60e4933","timestamp":"2026-12-21T22:23:17.439Z","cwd":"/p"}
            {"type":"model_change","id":"fa556a5a","parentId":null,"timestamp":"2026-12-21T22:23:17.572Z","model":"shellstar/demo-model","resolvedModelIsFallback":false}
            {"type":"message","id":"e1cadb75","message":{"role":"user","content":[{"type":"text","text":"Which "model" are you?"}]}}
            {"type":"message","id":"6013827f","message":{"role":"assistant","content":[],"provider":"shellstar","model":"demo-model"}}
            {"type":"model_change","id":"fa556a5b","model":"anthropic/claude-canned"}
            {"type":"message","id":"6013828f","message":{"role":"assistant","content":[],"provider":"anthropic","model":"claude-canned"}}
            {"type":"message","id":"6013829f","message":{"role":"assistant","content":[],"provider":"shellstar","model":"demo-two"}}
            """#.utf8).write(to: place.appendingPathComponent("2026-12-21T22-23-17-439Z_" + session + ".jsonl"))
        var places = AcpHistory.Places()
        places.omp = root
        places.fence = root.appendingPathComponent("fence")
        func named(_ harness: String, _ session: String?, folder: String = "/p") throws -> [String: String] {
            try AcpHarness.environment(harness, existing: [:], folder: folder, session: session, places: places)
        }
        let given = [Recipe.ompEarlierVariable: #"["demo-model","demo-two"]"#]
        let here = try named("omp", session), moved = try named("omp", session, folder: "/elsewhere")
        check(here == given && moved == given, "acp: the engine's models an earlier conversation ran on: \(here) \(moved)")
        let none = [try named("omp", nil), try named("omp", "01a29ab3-b1bf-7790-9b09-547ee60e4934"), try named("goose", session)]
        check(none.allSatisfy(\.isEmpty), "acp: none for a new conversation, one that isn't there, and another harness")
    }

    /// What the agent asked and no longer waits for leaves the chat: Hermes Agent gives up on an approval after five
    /// minutes (`approvals.timeout`) and says that the call failed, and an agent may withdraw a request by the protocol.
    static func acpWithdrawn() async throws {
        let program = MadeProgram.acp(AcpScript.asking("hermes")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            program.ask(9, "perm-check-1")
            return true
        }
        let engine = AcpEngine(harness: "hermes") { _, _ in program.agent }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let asked = await watch.wait { $0.pendingApproval != nil }.pendingApproval?.id ?? "-"
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"perm-check-1","status":"failed"}"#)
        let chat = await watch.wait { $0.pendingApproval == nil && $0.acpCalls.first?.status == .failed }
        let late = await madeFailure { try await engine.respond(to: asked, choosing: "allow_once") }
        check(chat.pendingApproval == nil && chat.acpApprovals.map(\.resolution) == [.cancelled] && chat.session.status == .working && late == .unknown(asked)
              && program.answer(to: 9)?["error"]?["code"]?.int == Acp.requestCancelled,
              "acp: an approval of a call that has ended is gone, and can't be allowed: \(chat.acpApprovals.map(\.resolution)) \(chat.session.status) \(program.answer(to: 9)?.text ?? "-")")
        program.ask(10, "perm-check-2")
        await watch.wait { $0.pendingApproval != nil }
        program.say(#"{"jsonrpc":"2.0","method":"$/cancel_request","params":{"requestId":10}}"#)
        let gone = await watch.wait { $0.pendingApproval == nil }
        check(gone.acpApprovals.map(\.resolution) == [.cancelled, .cancelled] && gone.acpCalls.last?.status == .cancelled
              && program.answer(to: 10)?["error"]?["code"]?.int == Acp.requestCancelled,
              "acp: a request the agent withdraws is gone, and answered as the protocol asks: \(gone.acpApprovals.map(\.resolution)) \(gone.acpCalls.map(\.status))")
        await engine.stop()
    }

    /// OpenCode says no kind as a call ends, and what the command was for in its title. A call without one from the start is still known by
    /// its name.
    static func acpKindStays() async throws {
        let program = MadeProgram.acp(AcpScript.asking("opencode")) { _, method, _ in method == "session/prompt" }
        let engine = AcpEngine(harness: "opencode") { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        program.update(#"{"sessionUpdate":"tool_call","toolCallId":"a","title":"bash","kind":"execute","status":"pending","rawInput":{}}"#)
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"a","status":"in_progress","title":"bash","rawInput":{"command":"npm start"}}"#)
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"a","status":"completed","title":"Open the ledger and read it","content":[{"type":"content","content":{"type":"text","text":"ok"}}]}"#)
        program.update(#"{"sessionUpdate":"tool_call","toolCallId":"b","title":"read_file","status":"in_progress"}"#)
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"b","status":"completed","title":"Run the list"}"#)
        let chat = await watch.wait { $0.acpCalls.count == 2 && $0.acpCalls.allSatisfy { $0.status == .done } }
        check(chat.acpCalls.map(\.kind) == [.execute, .read], "acp: a call keeps the kind it began with, whatever its title says as it ends: \(chat.acpCalls.map(\.kind))")
        await engine.stop()
    }

    /// Compact over ACP: the agent's command is no message of the person's, and what it says of it is one line in the chat. The count
    /// from before is gone with it, also where the agent says it once more.
    static func acpCompacts() async throws {
        func words(_ text: String, _ meta: String = "") -> String { #"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"\#(text)"}\#(meta)}"# }
        let used = #"{"sessionUpdate":"usage_update","used":24365,"size":32768,"_meta":{"promptTokens":24359,"completionTokens":6}}"#
        // As each was recorded, 28 December 2026.
        let vibe = [#"{"sessionUpdate":"tool_call","toolCallId":"c1","title":"Compacting conversation history...","kind":"other","status":"in_progress","content":[]}"#,
                    #"{"sessionUpdate":"tool_call","toolCallId":"checkpoint-compaction-1","title":"Compacting context","kind":"think","status":"in_progress","rawInput":{"trigger":"manual","attempt":1},"_meta":{"checkpoint_kind":"compaction"}}"#,
                    #"{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed","title":"Compacted conversation history","content":[]}"#]
        let qwen = [words("Compressing context...", #","_meta":{"contextCompression":{"phase":"progress"},"source":"slash_command"}"#),
                    words("Context compressed (21270 -> ~8767).", #","_meta":{"contextCompression":{"phase":"done","originalTokenCount":21270,"newTokenCount":8767},"source":"slash_command"}"#)]
        for (harness, command, says, before, came, note) in [("vibe", "compact", vibe, nil, true, nil), ("qwen", "compress", qwen, 21_270, true, nil),
                                                             ("omp", "compact", [words("Soft compacted. Tokens: 20837 -> 9474 (saved 11363).")], nil, true, nil),
                                                             ("goose", "compact", [words("Nothing to compact.")], nil, false, "Nothing to compact.")] as [(String, String, [String], Int?, Bool, String?)] {
            let program = MadeProgram.acp(AcpScript.asking(harness)) { program, method, said in
                guard method == "session/prompt" else { return false }
                let text = said["params"]?["prompt"]?.array?.first?["text"]?.string ?? ""
                if text == "/" + command { says.forEach(program.update) } else {
                    // Mistral Vibe says the count from before once more as the next message goes.
                    program.update(used)
                    program.words("Hello.")
                }
                program.reply(said, #"{"stopReason":"end_turn"}"#)
                return true
            }
            let engine = AcpEngine(harness: harness, grace: .milliseconds(200)) { _, _ in program.agent }, watch = AcpWatch(engine, folder: "/p")
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            program.update(#"{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"\#(command)","description":"Compact"}]}"#)
            try await engine.send(ChatUserMessage(text: "Hello"))
            let first = await watch.wait { $0.turns.count == 1 && $0.openTurn == nil && $0.usage?.context == 24_365 }
            check(first.usage?.context == 24_365, "acp: \(harness) has counted: \(String(describing: first.usage))")
            try await engine.run(ChatCommand(name: command, description: "", kind: .engine), arguments: "")
            let chat = await watch.wait { $0.turns.count == 2 && $0.openTurn == nil }
            let lines = chat.turns.last?.items.map(\.content) ?? []
            let expected: [ChatItem.Content] = [.compaction(ChatCompaction(automatic: false, before: before, done: true, failed: !came))] + (note.map { [.notice(ChatNote(level: .info, text: $0))] } ?? [])
            check(lines == expected, "acp: Compact in \(harness) is one line, and nothing the person wrote: \(lines)")
            check((chat.usage?.context == nil) == came && chat.compactions == (came ? 1 : 0), "acp: after it the old count is no more, unless it came to nothing: \(String(describing: chat.usage?.context))")
            try await engine.send(ChatUserMessage(text: "Go on"))
            let next = await watch.wait { $0.turns.count == 3 && $0.openTurn == nil }
            check(came == (next.usage?.context == nil), "acp: said again, it is still not the count: \(String(describing: next.usage?.context))")
            await engine.stop()
        }
        // Oh My Pi shows the first 4,000 characters of an output, and says all of it beside.
        let all = (0 ..< 900).map { "line \($0)" }.joined(separator: "\n"), cut = String(all.prefix(3_999)) + "…"
        check(AcpEngine.whole(cut, .object(["content": .array([.object(["type": .string("text"), "text": .string(all)])])])) == all
              && AcpEngine.whole("Wait…", nil) == "Wait…" && AcpEngine.whole("Wait…", .object(["content": .array([.object(["type": .string("text"), "text": .string("Something else")])])])) == "Wait…",
              "acp: an output that is cut where it is shown is whole for the chat")
        // Mistral Vibe compacts by itself, in the middle of a turn.
        let program = MadeProgram.acp(AcpScript.asking("vibe")) { program, method, said in
            guard method == "session/prompt" else { return false }
            program.update(#"{"sessionUpdate":"tool_call","toolCallId":"checkpoint-compaction-2","title":"Compacting context","kind":"think","status":"in_progress","rawInput":{"trigger":"automatic","attempt":1},"_meta":{"checkpoint_kind":"compaction"}}"#)
            program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"checkpoint-compaction-2","title":"Context compacted","kind":"think","status":"completed","_meta":{"checkpoint_kind":"compaction"}}"#)
            program.words("Here it is.")
            program.reply(said, #"{"stopReason":"end_turn"}"#)
            return true
        }
        let engine = AcpEngine(harness: "vibe", grace: .milliseconds(200)) { _, _ in program.agent }, watch = AcpWatch(engine, folder: "/p")
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Read all of it"))
        let chat = await watch.wait { $0.turns.count == 1 && $0.openTurn == nil }
        check(chat.acpCalls.isEmpty && chat.acpTexts == ["Here it is."] && chat.acpItems.contains { $0.content == .compaction(ChatCompaction(automatic: true, before: nil, done: true)) },
              "acp: one that Vibe makes by itself is that line too, not a tool: \(chat.acpItems.map(\.content))")
        await engine.stop()
    }

    // MARK: Pi

    /// The same of Pi: the model it says, a program that ends as it starts again, a question after Stop, and a Pi that
    /// runs without the extension that asks.
    static func piAgent() async throws {
        func begin(_ program: MadeProgram, _ permission: ChatPermission = .ask) async -> (failure: ChatEngineError?, watch: PiWatch, engine: PiRpcEngine) {
            let engine = PiRpcEngine(extensionFile: "/x/pi-chat.js", grace: .seconds(20)) { _, _ in program.program }
            let watch = PiWatch(engine, folder: "/p", permission: permission)
            let failure = await madeFailure { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: permission)) }
            await watch.quiet()
            return (failure, watch, engine)
        }
        func models(_ watch: PiWatch) -> [String?] {
            watch.events.compactMap { event -> String?? in if case .session(let id?, let model, _) = event, !id.isEmpty { model } else { nil } }
        }
        func notes(_ watch: PiWatch) -> [String] { watch.events.compactMap { if case .notice(_, let note) = $0 { note.text } else { nil } } }

        let moving = MadeProgram.pi(model: "anthropic/demo-model") { program, type, said in
            guard type == "set_model" else { return false }
            program.done(said, #"{"provider":"\#(said["provider"]?.string ?? "")","id":"\#(said["modelId"]?.string ?? "")","input":["text"]}"#)
            return true
        }
        let moved = await begin(moving)
        check(moved.failure == nil && moving.log.contains { $0.contains(#""provider":"shellstar""#) && $0.contains("set_model") } && models(moved.watch) == ["demo-model"],
              "pi: a conversation on another provider's model is put on the chat's as it opens: \(models(moved.watch))")
        await moved.engine.stop()
        let away = MadeProgram.pi(model: "anthropic/big", listed: ["anthropic/big"])
        let refused = await begin(away)
        check(refused.failure == .setup(AcpHarness.modelRefused("pi", chosen: "demo-model", running: "anthropic/big", why: "it doesn’t offer it"))
              && models(refused.watch).isEmpty && away.stops == 1,
              "pi: one that can't be does not start, with a setup problem: \(refused.failure.map { "\($0)" } ?? "-")")
        let silent = await begin(MadeProgram.pi(model: nil, listed: []))
        check(silent.failure == nil && models(silent.watch) == [nil] && notes(silent.watch) == [AcpHarness.modelUnsaid("pi")],
              "pi: one that says no model starts, with a notice: \(notes(silent.watch))")
        await silent.engine.stop()

        // Without the extension nothing asks, and its mode's command would go to the model.
        for permission in [ChatPermission.ask, .acceptEdits, .plan] {
            let bare = MadeProgram.pi(guarded: false), chat = await begin(bare, permission)
            check(chat.failure == .setup(PiChat.missing(PiChat.mode(permission))) && bare.stops == 1 && !bare.log.contains { $0.contains(#""type":"prompt""#) },
                  "pi: a Pi without the app's extension does not start in \(permission.rawValue): \(chat.failure.map { "\($0)" } ?? "-")")
        }
        let bare = MadeProgram.pi(guarded: false), free = await begin(bare, .bypass)
        let change = await madeFailure { try await free.engine.setPermission(.ask) }
        check(free.failure == nil && change != nil && !bare.log.contains { $0.contains(#""type":"prompt""#) },
              "pi: in Never Ask it starts, and can't be put in a mode that asks: \(change.map { "\($0)" } ?? "-")")
        await free.engine.stop()

        let first = MadeProgram.pi(), second = MadeProgram { program, _ in program.end(1, "pi: extension failed") }
        let starts = Mutex(0)
        let engine = PiRpcEngine(extensionFile: "/x/pi-chat.js", patience: .seconds(60)) { _, _ in starts.withLock { $0 += 1; return $0 } == 1 ? first.program : second.program }
        let watch = PiWatch(engine, folder: "/p")
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        let clock = ContinuousClock(), since = clock.now
        let failure = await madeFailure { try await engine.setModel("big") }
        let took = clock.now - since
        let ended = await watch.ended()
        check(failure == .refused("Pi stopped (exit code 1).") && took < .seconds(20) && ended && notes(watch) == ["pi: extension failed"],
              "pi: a program that ends as it starts again on another model says why at once, and the chat has ended: \(took) \(failure.map { "\($0)" } ?? "-") \(notes(watch))")

        let asking = MadeProgram.pi { program, type, said in
            switch type {
            case "prompt" where said["message"]?.string == "Go": program.done(said, #"{"disposition":"started"}"#); program.say(#"{"type":"agent_start"}"#)
            case "abort":
                program.say(#"{"type":"extension_ui_request","id":"d1","method":"select","title":"shellstar-approval {\"id\":\"c1\",\"tool\":\"bash\"}","options":["allow_once","allow_always","reject_once"]}"#)
                program.say(#"{"type":"extension_ui_request","id":"d2","method":"confirm","title":"Deploy?","message":"Now?"}"#)
            case "extension_ui_response" where said["id"]?.string == "d2":
                program.say(#"{"type":"agent_end","messages":[]}"#)
                program.say(#"{"type":"agent_settled","aborted":true}"#)
            default: return false
            }
            return true
        }
        let chat = await begin(asking)
        try await chat.engine.send(ChatUserMessage(text: "Go"))
        await chat.watch.quiet()
        await chat.engine.interrupt()
        let over = await chat.watch.wait(.seconds(5)) { $0.turns.last?.stop != nil }
        let answers = asking.log.filter { $0.contains("extension_ui_response") }
        check(answers.count == 2 && answers.allSatisfy { $0.contains(#""cancelled":true"#) } && over.turns.last?.stop != nil && asking.stops == 0
              && !chat.watch.events.contains { event in switch event { case .approval, .question: true; default: false } },
              "pi: what is asked after Stop is cancelled and leaves no card, and Pi stops: \(answers)")
        await chat.engine.stop()
    }

    /// The paths Accept Edits lets through are the same in the extension, which decides, and in the app, which shows it:
    /// the extension's own code runs here, with small stand-ins for Node's modules.
    static func piPaths(_ temp: URL) throws {
        let root = temp.appendingPathComponent("pi-paths").path, folder = root + "/proj", home = root + "/home"
        for dir in [folder + "/src", folder + "/.git/hooks", folder + "/.pi/extensions", home, root + "/elsewhere"] {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        try fm.createSymbolicLink(atPath: folder + "/out", withDestinationPath: root + "/elsewhere")
        // Its name has a plain space: Pi goes through it for a path with any other space there.
        try fm.createSymbolicLink(atPath: folder + "/my notes", withDestinationPath: root + "/elsewhere")
        guard let node = PiExtension(home: home) else { return check(false, "pi: the extension's code runs") }
        // What the harnesses run of a project, which the app asks to trust, is asked about too, and so is all else of theirs.
        let theirs = ChatFolderTrust.asked.sorted().flatMap(ChatFolderTrust.names) + PiChat.kept
        let through = [".gitignore", ".github/workflows/ci.yml", "src/hooks/pre.ts", "docs/pi/x.md", "opencode.json.md", "AGENTS.md", "notes.txt", "src/new/a.swift", folder + "/src/b.swift", "@src/c.swift", "./src/../d.txt", "with space.txt", "src/a:b.txt", "čšž.md"]
        let asked = ["file://\(home)/.zshrc", "@file://\(home)/.zshrc", "FILE://\(home)/.zshrc", "file://localhost\(home)/.zshrc", "file://\(folder)/src/a.txt", "file:x",
                     "https://example.com/a", "vscode://file\(home)/.zshrc", "c:notes.txt",
                     "my\u{00A0}notes/a.txt", "my\u{2003}notes/a.txt", "my\u{202F}notes/a.txt", "my\u{3000}notes/a.txt", "my notes/a.txt", "a\u{205F}b.txt",
                     "../other/x", "~/.zshrc", "~", "@~/.zshrc", home + "/.ssh/authorized_keys", ".git/hooks/pre-commit", ".GIT/config", "src/../.git/hooks/post-merge",
                     ".pi/extensions/more.js", ".PI/settings.json", "out/x.txt", ".", "",
                     "apps/web/.claude/settings.json", ".hu\u{017F}ky/pre-commit", ".hus\u{212A}y/pre-commit", ".Git\u{0301}/../.git/config"]
            + theirs + theirs.map { $0 + "/x" }
        for (paths, asks) in [(through, false), (asked, true)] {
            let extensions = paths.filter { node.asks("write", $0, folder: folder) != asks }
            let app = paths.filter { PiChat.editsInside(.object(["path": .string($0)]), folder: folder, home: home) == asks }
            check(extensions.isEmpty && app.isEmpty && node.problem == nil,
                  "pi: Accept Edits \(asks ? "asks about" : "lets through") the same paths in the extension and in the app: wrong in the extension \(extensions), in the app \(app) \(node.problem ?? "")")
        }
        check(PiRpc.file("file://\(home)/a%20b.txt", folder: folder) == home + "/a b.txt" && PiRpc.file("@file://\(home)/x", folder: folder) == home + "/x"
              && PiRpc.file("file://elsewhere/x", folder: folder) == nil && PiRpc.file("my\u{00A0}notes/a", folder: "/p") == "/p/my notes/a"
              && PiRpc.file("src/a:b.txt", folder: "/p") == "/p/src/a:b.txt",
              "pi: the file a call names is the one Pi opens, by a file:// address too")
    }
}

/// The app's extension for Pi (`PiChat.source`) in Accept Edits, run by JavaScriptCore.
private final class PiExtension {
    private let context: JSContext
    private(set) var problem: String?

    init?(home: String) {
        guard let context = JSContext() else { return nil }
        self.context = context
        let followed: @convention(block) (String) -> Any = { file in
            guard let real = realpath(file, nil) else { return NSNull() }
            defer { free(real) }
            return String(cString: real)
        }
        let linked: @convention(block) (String) -> Any = { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0)) ?? NSNull() }
        context.setObject(followed, forKeyedSubscript: "followed" as NSString)
        context.setObject(linked, forKeyedSubscript: "linked" as NSString)
        context.setObject(home, forKeyedSubscript: "home" as NSString)
        context.evaluateScript(#"""
        const module = { exports: null }
        function require(name) {
          const plain = (file) => {
            const parts = []
            for (const part of file.split("/")) { if (part === "..") parts.pop(); else if (part && part !== ".") parts.push(part) }
            return "/" + parts.join("/")
          }
          const resolve = (...parts) => plain(parts.reduce((whole, part) => part.startsWith("/") ? part : whole + "/" + part, ""))
          const found = (value) => { if (value === null) throw new Error("ENOENT"); return value }
          return {
            os: { homedir: () => home },
            fs: { realpathSync: { native: (file) => found(followed(file)) }, readlinkSync: (file) => found(linked(file)),
                  lstatSync: (file) => ({ isSymbolicLink: () => linked(file) !== null }) },
            path: {
              sep: "/", resolve, join: (...parts) => plain(parts.join("/")), isAbsolute: (file) => file.startsWith("/"),
              dirname: (file) => file.slice(0, file.lastIndexOf("/")) || "/", basename: (file) => file.slice(file.lastIndexOf("/") + 1),
              relative: (from, to) => {
                const a = from.split("/").filter(Boolean), b = to.split("/").filter(Boolean)
                let same = 0
                while (same < a.length && same < b.length && a[same] === b[same]) same += 1
                return [...a.slice(same).map(() => ".."), ...b.slice(same)].join("/")
              },
            },
          }[name]
        }
        """#)
        context.evaluateScript(PiChat.source)
        context.evaluateScript(#"""
        let onCall, asked = 0
        module.exports({ registerCommand: (name, command) => { if (name === "shellstar-mode") command.handler("acceptEdits") },
                         on: (name, handler) => { if (name === "tool_call") onCall = handler } })
        function asks(tool, path, cwd) {
          asked = 0
          onCall({ toolName: tool, toolCallId: "c1", input: { path } },
                 { hasUI: true, mode: "rpc", cwd, ui: { select: () => { asked += 1; return Promise.resolve("reject_once") } } })
          return asked > 0
        }
        """#)
        if let exception = context.exception { problem = exception.toString() }
    }

    func asks(_ tool: String, _ path: String, folder: String) -> Bool {
        let answer = context.objectForKeyedSubscript("asks")?.call(withArguments: [tool, path, folder])
        if let exception = context.exception { problem = exception.toString(); context.exception = nil }
        return answer?.toBool() ?? false
    }
}
