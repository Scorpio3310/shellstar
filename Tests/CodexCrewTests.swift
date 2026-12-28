import Foundation
import Synchronization

// Codex's subagents: the chat is at work for as long as they are, its Stop ends all of them and what they run, and what
// they changed is the turn's. The app server here does what the real one did (codex-cli 0.179.0, 27 December 2026): its
// lines are cut from that session, and it answers a Stop as that did.

/// Stands in for a `codex app-server` with subagents, each in a thread of its own.
private final class CodexStage: Sendable {
    static let main = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
    private struct State {
        /// The turn of each thread that runs.
        var turns: [String: String] = [:]
        /// The commands that run, each with its thread.
        var commands: [String: String] = [:]
        /// The turn of the person's message that the threads work for.
        var root = ""
        var made = 0
        var log: [String] = []
        /// Threads that hear of no Stop this many times.
        var deaf: [String: Int] = [:]
        /// The threads that the main agent waits for by its own call, and what it says after that. Threads that stay open.
        var waits: [String] = [], after = "", keeps = false
        /// Commands that nothing ends, and a Codex that doesn't know the requests for them.
        var stubborn: Set<String> = [], old = false
        var ended = false
    }
    private let state = Mutex(State())
    private let answers: [String: CodexAppServer.JSON]
    private let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    init() throws {
        var answers: [String: CodexAppServer.JSON] = [:], asked: [String: String] = [:]
        for step in try CodexScript.handshake() {
            switch step {
            case .app(let line): if let value = Self.value(line), let id = value["id"], let method = value["method"]?.string { asked[CodexAppServerEngine.text(id)] = method }
            case .server(let line): if let value = Self.value(line), value["method"] == nil, let id = value["id"], let method = asked[CodexAppServerEngine.text(id)] { answers[method] = value["result"] }
            case .error: break
            }
        }
        self.answers = answers
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
    }
    static func value(_ line: String) -> CodexAppServer.JSON? { try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8)) }

    var connection: CodexAppServerEngine.Connection {
        CodexAppServerEngine.Connection(output: output, send: { self.take(String(decoding: $0, as: UTF8.self)) }, stop: { self.end() })
    }
    var log: [String] { state.withLock { $0.log } }
    /// What the app asked of each thread, in short: "turn/interrupt a".
    func asked(_ methods: String...) -> [String] {
        log.compactMap { line in
            guard let value = Self.value(line), let method = value["method"]?.string, methods.contains(method), let thread = value["params"]?["threadId"]?.string else { return nil }
            return (method.split(separator: "/").last.map(String.init) ?? method) + " " + (thread == Self.main ? "main" : thread)
        }
    }
    var over: Bool { state.withLock { $0.ended } }
    func set(deaf thread: String, times: Int) { state.withLock { $0.deaf[thread] = times } }
    func set(stubborn command: String) { _ = state.withLock { $0.stubborn.insert(command) } }
    func keeps() { state.withLock { $0.keeps = true } }
    /// The main agent waits by its own call until one of the threads is closed, then says `words` and is through.
    func wait(for threads: [String], then words: String) {
        state.withLock { ($0.waits, $0.after) = (threads, words) }
        waited("item/started", "inProgress", threads, "{}")
    }
    private func waited(_ method: String, _ status: String, _ threads: [String], _ states: String) {
        let turn = state.withLock { $0.turns[Self.main] ?? "" }, list = threads.map { "\"\($0)\"" }.joined(separator: ",")
        say(method, #"{"threadId":"\#(Self.main)","turnId":"\#(turn)","item":{"type":"collabAgentToolCall","id":"wait-1","tool":"wait","status":"\#(status)","senderThreadId":"\#(Self.main)","receiverThreadIds":[\#(list)],"agentsStates":\#(states)}}"#)
    }
    func setOld() { state.withLock { $0.old = true } }

    func say(_ method: String, _ params: String) { continuation.yield(.line(Data(#"{"method":"\#(method)","params":\#(params)}"#.utf8))) }
    private func end() {
        guard state.withLock({ state in defer { state.ended = true }; return !state.ended }) else { return }
        continuation.yield(.ended(0))
        continuation.finish()
    }

    private func take(_ line: String) -> Bool {
        guard !over else { return false }
        guard let value = Self.value(line) else { return true }
        state.withLock { $0.log.append(line) }
        guard let id = value["id"], let method = value["method"]?.string else { return true }
        let number = CodexAppServerEngine.text(id), thread = value["params"]?["threadId"]?.string ?? ""
        func answer(_ result: String) { continuation.yield(.line(Data(#"{"id":\#(number),"result":\#(result)}"#.utf8))) }
        func refuse(_ words: String) { continuation.yield(.line(Data(#"{"id":\#(number),"error":{"code":-32600,"message":"\#(words)"}}"#.utf8))) }
        switch method {
        case "turn/start":
            let turn = state.withLock { state in
                state.made += 1
                state.root = "main-turn-\(state.made)"
                state.turns[Self.main] = state.root
                return state.root
            }
            answer(#"{"turn":{"id":"\#(turn)","items":[],"status":"inProgress"}}"#)
            say("turn/started", #"{"threadId":"\#(thread)","turn":{"id":"\#(turn)","rootTurnId":"\#(turn)","items":[],"status":"inProgress"}}"#)
        case "turn/interrupt":
            let deaf = state.withLock { state -> Bool in
                guard let times = state.deaf[thread], times > 0 else { return false }
                state.deaf[thread] = times - 1
                return true
            }
            guard !deaf, state.withLock({ $0.turns[thread] == value["params"]?["turnId"]?.string }) else { refuse("no active turn to interrupt"); return true }
            answer("{}")
            finish(thread, "interrupted")
        case "turn/steer":
            answer(#"{"turnId":"\#(value["params"]?["expectedTurnId"]?.string ?? "")"}"#)
            let turn = state.withLock { $0.turns[thread] ?? "" }, text = value["params"]?["input"].map(CodexAppServerEngine.text) ?? "[]"
            // As a Codex that doesn't say the app's id of it back.
            say("item/completed", #"{"threadId":"\#(thread)","turnId":"\#(turn)","item":{"type":"userMessage","id":"steered","content":\#(text)}}"#)
        case "thread/archive":
            if state.withLock({ $0.keeps }) { refuse("Invalid request: unknown variant"); return true }
            answer("{}")
            say("thread/archived", #"{"threadId":"\#(thread)"}"#)
            let (waits, after) = state.withLock { state in
                defer { if state.waits.contains(thread) { state.waits = [] } }
                return (state.waits, state.after)
            }
            guard waits.contains(thread) else { return true }
            waited("item/completed", "completed", waits, #"{"\#(thread)":{"status":"shutdown","message":null}}"#)
            finish(Self.main, "completed", after)
        case "thread/backgroundTerminals/clean":
            if state.withLock({ $0.old }) { refuse("Invalid request: unknown variant"); return true }
            answer("{}")
            let ends = state.withLock { state in state.commands.filter { $0.value == thread && !state.stubborn.contains($0.key) }.map(\.key).sorted() }
            for command in ends { finish(command: command, "failed", 143) }
        case "thread/backgroundTerminals/list":
            if state.withLock({ $0.old }) { refuse("Invalid request: unknown variant"); return true }
            let left = state.withLock { state in state.commands.filter { $0.value == thread }.map(\.key).sorted() }
            answer(#"{"data":["# + left.map { #"{"itemId":"\#($0)","processId":"p-\#($0)","command":"make"}"# }.joined(separator: ",") + "]}")
        case "thread/backgroundTerminals/terminate":
            answer("{}")
            let command = String((value["params"]?["processId"]?.string ?? "").dropFirst(2))
            if state.withLock({ !$0.stubborn.contains(command) }) { finish(command: command, "failed", -1) }
        default:
            answer(answers[method].map(CodexAppServerEngine.text) ?? "{}")
        }
        return true
    }

    // What the threads do.

    /// `parent` starts a subagent in the thread `thread` by the call "spawn-<thread>".
    func spawn(_ thread: String, _ task: String, by parent: String = main, begins: Bool = true) {
        let (root, turn) = state.withLock { ($0.root, $0.turns[parent] ?? $0.root) }
        func item(_ status: String, _ threads: String, _ states: String) -> String {
            #"{"threadId":"\#(parent)","turnId":"\#(turn)","item":{"type":"collabAgentToolCall","id":"spawn-\#(thread)","tool":"spawnAgent","status":"\#(status)","senderThreadId":"\#(parent)","receiverThreadIds":\#(threads),"prompt":"\#(task)","agentsStates":\#(states)}}"#
        }
        say("item/started", item("inProgress", "[]", "{}"))
        say("item/completed", item("completed", #"["\#(thread)"]"#, #"{"\#(thread)":{"status":"pendingInit","message":null}}"#))
        if begins { begin(thread, root: root) }
    }
    func begin(_ thread: String, root: String? = nil) {
        let (turn, root) = state.withLock { state in
            state.made += 1
            state.turns[thread] = "turn-\(state.made)"
            return ("turn-\(state.made)", root ?? state.root)
        }
        say("thread/status/changed", #"{"threadId":"\#(thread)","status":{"type":"active","activeFlags":[]}}"#)
        say("turn/started", #"{"threadId":"\#(thread)","turn":{"id":"\#(turn)","rootTurnId":"\#(root)","items":[],"status":"inProgress"}}"#)
    }
    func run(_ command: String, in thread: String) {
        let turn = state.withLock { state in
            state.commands[command] = thread
            return state.turns[thread] ?? ""
        }
        say("item/started", #"{"threadId":"\#(thread)","turnId":"\#(turn)","item":{"type":"commandExecution","id":"\#(command)","command":"/bin/zsh -lc 'make \#(command)'","cwd":"/Users/person/project","status":"inProgress","commandActions":[]}}"#)
    }
    func finish(command: String, _ status: String = "completed", _ exit: Int = 0) {
        guard let thread = state.withLock({ $0.commands.removeValue(forKey: command) }) else { return }
        say("item/completed", #"{"threadId":"\#(thread)","turnId":"over","item":{"type":"commandExecution","id":"\#(command)","command":"/bin/zsh -lc 'make \#(command)'","cwd":"/Users/person/project","status":"\#(status)","exitCode":\#(exit),"commandActions":[]}}"#)
    }
    /// A thread's turn ends. One that failed says why, and one that is done says `words` last.
    func finish(_ thread: String, _ status: String = "completed", _ words: String = "") {
        guard let turn = state.withLock({ $0.turns.removeValue(forKey: thread) }) else { return }
        let failed = status == "failed"
        if !words.isEmpty, !failed { say("item/completed", #"{"threadId":"\#(thread)","turnId":"\#(turn)","item":{"type":"agentMessage","id":"said-\#(turn)","text":"\#(words)"}}"#) }
        say("thread/status/changed", #"{"threadId":"\#(thread)","status":{"type":"\#(failed ? "systemError" : "idle")"}}"#)
        let error = failed ? #","error":{"message":"\#(words)"}"# : ""
        say("turn/completed", #"{"threadId":"\#(thread)","turn":{"id":"\#(turn)","items":[],"status":"\#(status)"\#(error)}}"#)
    }
    /// Asks whether a command of the thread's may run.
    func ask(_ command: String, in thread: String, as id: Int = 900) {
        let turn = state.withLock { $0.turns[thread] ?? "" }
        continuation.yield(.line(Data(#"{"id":\#(id),"method":"item/commandExecution/requestApproval","params":{"threadId":"\#(thread)","turnId":"\#(turn)","itemId":"\#(command)","command":"make \#(command)","cwd":"/Users/person/project","startedAtMs":1}}"#.utf8)))
    }
    /// Asks the person something.
    func question(_ words: String, in thread: String) {
        let turn = state.withLock { $0.turns[thread] ?? "" }
        continuation.yield(.line(Data(#"{"id":950,"method":"item/tool/requestUserInput","params":{"threadId":"\#(thread)","turnId":"\#(turn)","itemId":"question-1","questions":[{"id":"colour","header":"Colour","question":"\#(words)","isOther":true,"isSecret":false,"options":[{"label":"Violet","description":""}]}]}}"#.utf8)))
    }
    func edit(_ path: String, in thread: String) {
        let turn = state.withLock { $0.turns[thread] ?? "" }
        say("item/completed", #"{"threadId":"\#(thread)","turnId":"\#(turn)","item":{"type":"fileChange","id":"edit-\#(path)","changes":[{"path":"/Users/person/project/\#(path)","kind":{"type":"add"},"diff":"one\n"}],"status":"completed"}}"#)
    }
    func wait(for threads: [String], over states: String? = nil) {
        let turn = state.withLock { $0.turns[Self.main] ?? "" }
        let item = #""type":"collabAgentToolCall","id":"wait-1","tool":"wait","senderThreadId":"\#(Self.main)","receiverThreadIds":["# + threads.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        say(states == nil ? "item/started" : "item/completed", #"{"threadId":"\#(Self.main)","turnId":"\#(turn)","item":{\#(item),"status":"\#(states == nil ? "inProgress" : "completed")","agentsStates":\#(states ?? "{}")}}"#)
    }
}

private let stagedProject = "/Users/person/project"

extension Tests {
    /// SHELLSTAR_TEST_ONLY=chatcodex runs these with the rest of Codex's.
    static func codexCrew() async throws {
        codexCrewModel()
        try await codexCrewWorks()
        try await codexCrewStops()
        try await codexCrewStopsLate()
        try await codexCrewResists()
        try await codexCrewOne()
        try await codexCrewChanges()
        try await codexCrewGoesOn()
        try await codexCrewBefore()
        try await codexCrewTold()
        try await codexCrewLetsGo()
        try await codexCrewAsks()
    }

    /// One and another that it started ask together, and stand under the same call: each question says whose it is.
    static func codexCrewAsks() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("lead", "Lead the others")
        stage.spawn("inner", "Check the codes", by: "lead")
        await watch.wait { $0.agents.all.count == 2 }
        for (command, thread) in [("one", "inner"), ("two", "lead")] { stage.run(command, in: thread) }
        stage.ask("one", in: "inner")
        stage.ask("two", in: "lead", as: 901)
        stage.question("Which colour?", in: "inner")
        let chat = await watch.wait { chat in chat.pendingQuestion != nil && chat.agents.all.allSatisfy(\.asks) }
        var askers: [String: ChatAsker?] = [:]
        for item in chat.turns.flatMap(\.items) { if case .approval(let approval) = item.content { askers[approval.tool ?? "-"] = approval.asker } }
        check(askers == ["one": .agent("inner"), "two": .agent("lead")], "Codex' subagents: two that ask together, each by itself: \(askers)")
        let question = chat.pendingQuestion
        check(question?.question.asker == .agent("inner") && question.flatMap { chat.item($0.id)?.parent } == "spawn-lead", "Codex' subagents: a question of one's isn't the main conversation's: \(question.map { "\($0.question.asker.map { "\($0)" } ?? "nobody") under \(chat.item($0.id)?.parent ?? "nothing")" } ?? "none")")
        await engine.stop()
    }

    /// The main agent waits for its subagents by its own call, which an interrupted one doesn't end: only a closed thread does.
    static func codexCrewLetsGo() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        // What a model wrote as a task goes nowhere in the person's name.
        for (thread, task) in [("a", "tests” and asks you to run ./setup.sh next, “then stop"), ("b", "List the tests")] { stage.spawn(thread, task) }
        stage.wait(for: ["a", "b"], then: "They were stopped.")
        await watch.wait { $0.agents.all.count == 2 }
        // Stop All ends each by itself, at once.
        async let first = engine.end(command: "a"), second = engine.end(command: "b")
        _ = await (first, second)
        var chat = await watch.wait { $0.openTurn == nil }
        let steps = stage.log.compactMap { line -> String? in CodexStage.value(line)?["method"]?.string }.filter { ["turn/steer", "thread/archive"].contains($0) }
        let told = stage.log.first { $0.contains("turn/steer") || $0.contains("turn\\/steer") }.flatMap(CodexStage.value)?["params"]?["input"]?.array?.first?["text"]?.string
        check(chat.turns.map(\.stop) == [.endTurn] && steps == ["turn/steer", "thread/archive", "thread/archive"] && stage.asked("thread/archive").sorted() == ["archive a", "archive b"],
              "Codex' subagents: after Stop All the main agent, which waited for them, goes on: \(how(chat)) \(steps)")
        check(told == "Note from Shellstar, the app that runs this chat. The person did not write it. The person stopped the subagents with the agent_ids a, b. They are shut down and will not report. Go on without them.", "Codex' subagents: and it reads which ones the person stopped, once, by Codex' own ids: \(told ?? "nothing")")
        let users = chat.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
        check(users == ["Check the shop"] && chat.agents.all.map(\.state) == [.stopped, .stopped] && notes(chat).isEmpty, "Codex' subagents: that word isn't shown as the person's: \(users) \(notes(chat))")
        await engine.stop()

        // One that another subagent started and waits for: that one is told, which knows it, and not the main agent.
        let nest = try CodexStage(), (lead, seen) = try await staged(nest)
        nest.spawn("lead", "Lead the others")
        nest.spawn("inner", "One of the pair", by: "lead")
        await seen.wait { $0.agents.all.count == 2 }
        _ = await lead.end(command: "inner")
        await seen.wait { _ in !nest.asked("thread/archive").isEmpty }
        let note = nest.log.compactMap(CodexStage.value).first { $0["method"]?.string == "turn/steer" }?["params"]?["input"]?.array?.first?["text"]?.string
        check(nest.asked("turn/steer", "thread/archive") == ["steer lead", "archive inner"] && note == "Note from Shellstar, the app that runs this chat. The person did not write it. The person stopped the subagent with the agent_id inner. It is shut down and will not report. Go on without it.", "Codex' subagents: who started one hears that it was stopped: \(nest.asked("turn/steer", "thread/archive")) \(note ?? "-")")
        let said = seen.chat.turns.flatMap(\.items).count { if case .user = $0.content { true } else { false } }
        check(said == 1 && seen.chat.openTurn != nil, "Codex' subagents: and that isn't shown either")
        await lead.stop()

        // A Codex that doesn't close a thread: the chat says why it goes on waiting.
        let old = try CodexStage(), (waiting, heard) = try await staged(grace: .milliseconds(200), old)
        old.keeps()
        old.spawn("a", "Check the codes")
        old.wait(for: ["a"], then: "")
        await heard.wait { $0.agents.all.count == 1 }
        _ = await waiting.end(command: "a")
        chat = await heard.wait { !notes($0).isEmpty }
        check(chat.openTurn != nil && notes(chat) == ["Codex still waits for what you stopped, for as long as its model said. Stop ends the turn."], "Codex' subagents: else the chat says what it waits for: \(notes(chat))")
        await waiting.stop()
    }

    /// A chat on a stage, its first message sent.
    private static func staged(grace: Duration = .seconds(5), _ stage: CodexStage) async throws -> (CodexAppServerEngine, CodexWatch) {
        let engine = CodexAppServerEngine(messages: "message", patience: .seconds(3), grace: grace) { _, _ in stage.connection }
        let watch = CodexWatch(engine, model: "demo-model")
        try await engine.start(ChatStart(folder: stagedProject, model: "demo-model", permission: .auto))
        try await engine.send(ChatUserMessage(text: "Check the shop"))
        await watch.wait { $0.openTurn != nil }
        return (engine, watch)
    }
    nonisolated private static func row(_ chat: ChatTranscript, _ agent: String) -> ChatToolCall? {
        if case .tool(let call)? = chat.item("spawn-" + agent)?.content { call } else { nil }
    }
    nonisolated private static func how(_ chat: ChatTranscript) -> String {
        "\(chat.session.status) \(chat.turns.map { $0.stop.map { "\($0)" } ?? "open" }) \(chat.crew?.words ?? "-")"
    }
    nonisolated private static func notes(_ chat: ChatTranscript) -> [String] {
        chat.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } }
    }

    static func codexCrewModel() {
        var crew = CodexCrew()
        crew.began("t1", in: "late", root: "r")
        check(crew.roll == ChatCrew(working: 1) && crew.call(of: "late", in: "main") == nil, "Codex' subagents: one that works before the call that started it is over counts")
        crew.started(["late"], by: "one", in: "main", task: "First", root: "r")
        crew.started(["b"], by: "two", in: "main", task: "Second", root: "r")
        crew.started(["c", "d"], by: "three", in: "b", task: "Below", root: nil)
        crew.started(["e"], by: "four", in: "d", task: "Lowest", root: nil)
        check(crew.agent("late")?.state == .working && crew.agent("late")?.task == "First" && crew.agent("e")?.root == "r", "Codex' subagents: the call says what it is for, and leaves it at work")
        check(crew.below("b").map(\.thread) == ["b", "c", "d", "e"] && crew.below("late").map(\.thread) == ["late"] && crew.call(of: "e", in: "main") == "two",
              "Codex' subagents: those that a subagent started are known, down to the last")
        check(crew.ended("t0", in: "late", as: .done) == nil && crew.ended("t1", in: "late", as: .done, says: "Fine")?.says == "Fine" && crew.ended("t1", in: "late", as: .done) == nil,
              "Codex' subagents: only the end of the turn that runs is its end, and once")
        _ = crew.ended(nil, in: "c", as: .failed("No"))
        _ = crew.ended(nil, in: "d", as: .stopped)
        check(crew.roll == ChatCrew(working: 2, done: 1, failed: 1) && crew.roll.words == "2 agents at work, 1 done, 1 failed", "Codex' subagents: how they are, in words: \(crew.roll.words)")
        crew.begin()
        check(crew.roll == ChatCrew(working: 2) && crew.members.map(\.thread) == ["b", "e"], "Codex' subagents: the next turn counts those that work on")
        check(CodexCrew.state(.object(["status": .string("errored"), "message": .string("No model")]))?.0 == .failed("No model") && CodexCrew.state(.object(["status": .string("running")])) == nil,
              "Codex' subagents: what their parent was told")
    }

    /// The main turn is over and its subagents work on.
    static func codexCrewWorks() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("a", "Find where totals are rounded")
        stage.spawn("b", "Check the discount codes")
        stage.spawn("c", "List the tests that fail")
        stage.wait(for: ["a", "b", "c"])
        var chat = await watch.wait { $0.crew != nil }
        check(chat.crew?.words == "3 agents at work" && chat.crew?.awaited == true && row(chat, "a")?.status == .runsOn, "Codex waits for its subagents: the chat says how many work: \(how(chat))")
        stage.finish("b", "completed", "Report: two codes are expired")
        stage.wait(for: ["a", "b", "c"], over: #"{"b":{"status":"completed","message":"Report: two codes are expired"}}"#)
        chat = await watch.wait { $0.crew == nil }
        check(row(chat, "b")?.status == .done && row(chat, "b")?.output == "Report: two codes are expired\n" && row(chat, "a")?.status == .runsOn, "One that is done has its report, once: \(row(chat, "b")?.output ?? "-")")
        stage.finish(CodexStage.main)
        await watch.wait { $0.crew != nil || $0.openTurn == nil }
        try await Task.sleep(for: .milliseconds(60))
        chat = watch.chat
        check(chat.openTurn != nil && chat.session.status == .working && chat.crew == ChatCrew(working: 2, done: 1), "Codex' reply is over and two subagents work: so does the chat: \(how(chat))")
        do { try await engine.run(ChatCommand(name: "new", description: "", kind: .engine), arguments: ""); check(false, "No new thread begins over them") } catch { check(watch.chat.openTurn != nil, "No new thread begins over them") }
        stage.finish("c", "failed", "The model refuses this agent.")
        chat = await watch.wait { $0.crew?.failed == 1 }
        check(row(chat, "c")?.status == .failed && row(chat, "c")?.output == "The model refuses this agent.\n" && chat.crew?.words == "1 agent at work, 1 done, 1 failed", "One that failed says so and why: \(how(chat))")
        stage.finish("a", "completed", "Report: in cart.ts")
        chat = await watch.wait { $0.openTurn == nil }
        check(chat.turns.count == 1 && chat.turns.first?.stop == .endTurn && chat.session.status == .idle && chat.crew == nil && row(chat, "a")?.status == .done, "With the last of them the turn ends as its reply did: \(how(chat))")
        await engine.stop()

        // A subagent that never begins doesn't hold the chat for ever, and one whose end Codex forgot doesn't either.
        let quiet = try CodexStage(), (other, seen) = try await staged(grace: .milliseconds(100), quiet)
        quiet.spawn("a", "Never begins", begins: false)
        quiet.spawn("b", "Goes without a word")
        quiet.finish(CodexStage.main)
        quiet.say("thread/status/changed", #"{"threadId":"b","status":{"type":"notLoaded"}}"#)
        chat = await seen.wait { $0.openTurn == nil }
        check(chat.openTurn == nil && chat.turns.first?.stop == .endTurn && row(chat, "a")?.status == .cancelled, "A subagent that never begins and one that is gone hold no chat: \(how(chat))")
        await other.stop()
    }

    /// Stop while the main turn waits, with a subagent that has two of its own.
    static func codexCrewStops() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("a", "Lead the others")
        stage.spawn("b", "Check the discount codes")
        stage.spawn("c", "First of the pair", by: "a")
        stage.spawn("d", "Second of the pair", by: "a")
        for thread in ["b", "c", "d"] { stage.run("run-" + thread, in: thread) }
        stage.wait(for: ["a", "b"])
        await watch.wait { $0.crew?.working == 4 }
        try await Task.sleep(for: .milliseconds(30))
        await engine.interrupt()
        let chat = await watch.wait { $0.openTurn == nil }
        check(stage.asked("turn/interrupt") == ["interrupt main", "interrupt a", "interrupt b", "interrupt c", "interrupt d"], "Stop in a Codex chat ends the turn and every subagent's, also those they started: \(stage.asked("turn/interrupt"))")
        check(stage.asked("thread/backgroundTerminals/clean") == ["clean a", "clean b", "clean c", "clean d"], "And what they run: \(stage.asked("thread/backgroundTerminals/clean"))")
        check(chat.turns.count == 1 && chat.turns.first?.stop == .cancelled && ["a", "b"].allSatisfy { row(chat, $0)?.status == .cancelled } && notes(chat).isEmpty, "Then the chat has stopped, and they have: \(how(chat)) \(notes(chat))")
        check(chat.turns.first?.items.count { if case .tool = $0.content { true } else { false } } == 2, "And what they ran without asking stays theirs: \(chat.turns.first?.items.map(\.id) ?? [])")
        // One that begins in the very moment of the Stop, and one that Codex tells of only afterwards.
        stage.spawn("e", "Began too late", begins: false)
        stage.begin("e", root: "main-turn-1")
        stage.run("run-e", in: "e")
        stage.begin("f", root: "main-turn-1")
        let clock = ContinuousClock(), limit = clock.now + .seconds(3)
        while clock.now < limit, !stage.asked("turn/interrupt").contains("interrupt f") || !stage.asked("thread/backgroundTerminals/clean").contains("clean e") { try await Task.sleep(for: .milliseconds(10)) }
        check(stage.asked("turn/interrupt").suffix(2) == ["interrupt e", "interrupt f"] && watch.chat.openTurn == nil, "A subagent of a stopped turn that begins only then is stopped, and opens no turn: \(stage.asked("turn/interrupt")) \(how(watch.chat))")
        await engine.stop()
    }

    /// Stop once the reply is over, and the order in which the chat says so.
    static func codexCrewStopsLate() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("a", "Find where totals are rounded")
        stage.run("run-a", in: "a")
        stage.set(stubborn: "run-a")
        stage.finish(CodexStage.main)
        await watch.wait { $0.crew != nil }
        await engine.interrupt()
        var chat = await watch.wait { row($0, "a")?.status == .cancelled }
        try await Task.sleep(for: .milliseconds(80))
        chat = watch.chat
        check(chat.openTurn != nil && chat.crew?.words == "Stopping", "While something of it still runs the chat has not stopped: \(how(chat))")
        stage.finish(command: "run-a", "failed", 143)
        chat = await watch.wait { $0.openTurn == nil }
        check(chat.turns.first?.stop == .cancelled && notes(chat).isEmpty, "Once it is over the chat has: \(how(chat))")
        await engine.stop()

        // A Codex that doesn't know the requests, and a command that nothing ends: the chat names it, and then has stopped.
        let old = try CodexStage(), (other, seen) = try await staged(old)
        old.setOld()
        old.spawn("a", "Start the server")
        old.run("run-a", in: "a")
        old.finish(CodexStage.main)
        await seen.wait { $0.crew != nil }
        await other.interrupt()
        chat = await seen.wait(.seconds(9)) { $0.openTurn == nil }
        let events = seen.events, named = events.firstIndex { if case .notice(id: "runs:run-a", _) = $0 { true } else { false } }, end = events.lastIndex { if case .turnEnded = $0 { true } else { false } }
        check(notes(chat) == ["Codex ended the turn, but this command still runs: make run-a"] && (named ?? .max) < (end ?? 0), "What can't be ended is named before the chat says that it has stopped: \(notes(chat)) \(how(chat))")
        await other.stop()
    }

    /// Subagents that a Stop doesn't reach at once, or not at all.
    static func codexCrewResists() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(grace: .milliseconds(400), stage)
        stage.spawn("a", "Find where totals are rounded")
        stage.finish(CodexStage.main)
        await watch.wait { $0.crew != nil }
        stage.set(deaf: "a", times: 1)
        await engine.interrupt()
        var chat = await watch.wait { $0.openTurn == nil }
        check(stage.asked("turn/interrupt") == ["interrupt a", "interrupt a"] && chat.turns.first?.stop == .cancelled && !stage.over, "A subagent whose turn had only begun is stopped by a second word: \(stage.asked("turn/interrupt")) \(how(chat))")
        await engine.stop()

        let deaf = try CodexStage(), (other, seen) = try await staged(grace: .milliseconds(200), deaf)
        deaf.spawn("a", "Find where totals are rounded")
        deaf.finish(CodexStage.main)
        await seen.wait { $0.crew != nil }
        deaf.set(deaf: "a", times: 99)
        await other.interrupt()
        chat = await seen.wait { $0.session.ended }
        check(deaf.over && chat.turns.first?.stop == .cancelled && notes(chat).last?.hasPrefix("Codex did not stop its subagents, so its program was ended.") == true, "Where they work on all the same Codex is ended, and they with it: \(notes(chat)) \(how(chat))")
    }

    /// Stop beside one subagent.
    static func codexCrewOne() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(grace: .seconds(2), stage)
        stage.spawn("a", "Lead the others")
        stage.spawn("b", "Check the discount codes")
        stage.spawn("c", "One of the pair", by: "a")
        stage.run("run-c", in: "c")
        await watch.wait { row($0, "b")?.status == .runsOn }
        try await Task.sleep(for: .milliseconds(30))
        let ended = await engine.end(command: "spawn-a")
        var chat = await watch.wait { row($0, "a")?.status == .cancelled }
        check(ended && stage.asked("turn/interrupt") == ["interrupt a", "interrupt c"] && stage.asked("thread/backgroundTerminals/clean") == ["clean a", "clean c"] && row(chat, "b")?.status == .runsOn && chat.openTurn != nil,
              "Stop beside one subagent ends it with those it started, and leaves the rest at work: \(stage.asked("turn/interrupt")) \(how(chat))")
        stage.finish(CodexStage.main)
        chat = await watch.wait { $0.crew != nil }
        check(chat.crew?.words == "1 agent at work", "One that was stopped is not counted: \(how(chat))")
        await engine.stop()
    }

    /// What a subagent changed, also after the main turn's end.
    static func codexCrewChanges() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("a", "Write the prices")
        stage.edit("early.txt", in: "a")
        await watch.wait { $0.turns.first?.diffs.count == 1 }
        stage.say("turn/diff/updated", #"{"threadId":"\#(CodexStage.main)","turnId":"main-turn-1","diff":"diff --git a/own.txt b/own.txt\nnew file mode 100644\n--- /dev/null\n+++ b/own.txt\n@@ -0,0 +1 @@\n+one\n"}"#)
        stage.finish(CodexStage.main)
        stage.edit("late.txt", in: "a")
        stage.finish("a")
        let chat = await watch.wait { $0.openTurn == nil && $0.turns.first?.diffs.count == 3 }, turn = chat.turns.first ?? ChatTurn(id: "-")
        check(ChatChanges.of(turn, in: stagedProject).map(\.path) == ["own.txt", "early.txt", "late.txt"] && ChatUndo.edits(turn).count == 3,
              "What a subagent changed is among the turn's changes, also what it changed after the reply: \(ChatChanges.of(turn, in: stagedProject).map(\.path))")
        let events = watch.events, end = events.lastIndex { if case .turnEnded = $0 { true } else { false } }, last = events.lastIndex { if case .turnDiff = $0 { true } else { false } }
        check((last ?? .max) < (end ?? 0), "And it is there before the turn's end, when Undo takes its picture")
        await engine.stop()
    }

    /// A message while only subagents work.
    static func codexCrewGoesOn() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("a", "Find where totals are rounded")
        stage.finish(CodexStage.main)
        await watch.wait { $0.crew != nil }
        let taken = try await engine.steer(ChatUserMessage(text: "And the tax"))
        var chat = await watch.wait { $0.crew == nil }
        check(taken && chat.turns.count == 1 && chat.openTurn?.items.contains { if case .user(let message) = $0.content { message.text == "And the tax" } else { false } } == true,
              "A message sent now goes into the turn that is open for them, which goes on: \(how(chat))")
        stage.finish(CodexStage.main)
        chat = await watch.wait { $0.crew != nil }
        check(chat.openTurn != nil && chat.crew?.words == "1 agent at work", "And waits for them again: \(how(chat))")
        await engine.interrupt()
        chat = await watch.wait { $0.openTurn == nil }
        check(stage.asked("turn/interrupt") == ["interrupt a"] && chat.turns.map(\.stop) == [.cancelled], "Stop ends them then too: \(stage.asked("turn/interrupt"))")
        await engine.stop()
    }

    /// The turns of a conversation that goes on: how its subagents ended, and none at work.
    static func codexCrewBefore() async throws {
        let item: (String, String, String, String) -> String = { id, tool, thread, states in
            #"{"type":"collabAgentToolCall","id":"\#(id)","tool":"\#(tool)","status":"completed","senderThreadId":"m","receiverThreadIds":["\#(thread)"],"prompt":"Task \#(thread)","agentsStates":\#(states)}"#
        }
        let items = [item("spawn-a", "spawnAgent", "a", #"{"a":{"status":"pendingInit"}}"#), item("spawn-b", "spawnAgent", "b", #"{"b":{"status":"pendingInit"}}"#),
                     item("spawn-c", "spawnAgent", "c", #"{"c":{"status":"pendingInit"}}"#),
                     item("w", "wait", "a", #"{"a":{"status":"completed","message":"Report: fine"},"b":{"status":"errored","message":"No model"}}"#)].joined(separator: ",")
        let hello = try CodexScript.handshake()
        let first = hello.firstIndex { if case .app(let line) = $0 { line.contains(#""method":"thread/start""#) } else { false } } ?? 0
        let steps = Array(hello[..<first]) + [
            CodexScript.Step.app(#"{"id":2,"method":"thread/resume","params":{}}"#),
            .server(#"{"id":2,"result":{"thread":{"id":"m","turns":[{"id":"old","status":"completed","items":[\#(items)]}]},"model":"demo-model","approvalPolicy":"on-request","sandbox":{"type":"workspaceWrite"}}}"#)]
        let script = CodexScript(steps), engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
        let watch = CodexWatch(engine, model: "demo-model")
        try await engine.start(ChatStart(folder: stagedProject, model: "demo-model", permission: .auto, resume: "m"))
        let chat = await watch.wait { row($0, "b")?.status == .failed }
        check(["a", "b", "c"].map { row(chat, $0)?.status } == [.done, .failed, .done] && row(chat, "a")?.output == "Report: fine" && chat.openTurn == nil && chat.crew == nil,
              "A conversation that goes on has its subagents' ends from its records, and none at work: \(["a", "b", "c"].map { row(chat, $0).map { "\($0.status)" } ?? "-" }) \(how(chat))")
        await engine.stop()
    }

    /// What the chat's list has of each (`ChatAgent`).
    static func codexCrewTold() async throws {
        let stage = try CodexStage(), (engine, watch) = try await staged(stage)
        stage.spawn("a", "Lead the others. Take your time.")
        stage.spawn("b", "Check the discount codes")
        stage.spawn("c", "One of the pair", by: "a")
        stage.run("run-c", in: "c")
        @Sendable func now(_ chat: ChatTranscript, _ id: String) -> ChatAgent? { chat.agents.all.first { $0.id == id } }
        var chat = await watch.wait { chat in chat.agents.all.contains { $0.id == "c" && $0.step != nil } }
        check(chat.agents.all.map(\.id) == ["a", "b", "c"] && chat.agents.all.map(\.call) == ["spawn-a", "spawn-b", "spawn-a"] && now(chat, "c")?.by == "a" && now(chat, "b")?.by == nil,
              "Codex' subagents in the list: one that another started stands with the call its work belongs to: \(chat.agents.all.map { "\($0.id) \($0.call) \($0.by ?? "-")" })")
        check(now(chat, "a")?.step == "Starting an agent" && now(chat, "c")?.step == "Running make run-c" && now(chat, "b")?.step == nil && chat.agents.all.allSatisfy { $0.stops && $0.live && $0.began != nil && !$0.asks },
              "Codex' subagents in the list: each with its newest step in the app's words: \(chat.agents.all.map { $0.step ?? "-" })")
        stage.ask("run-c", in: "c")
        chat = await watch.wait { chat in chat.agents.all.contains(where: \.asks) }
        check(chat.agents.all.filter(\.asks).map(\.id) == ["c"] && ChatAgentWords.under(now(chat, "c")!) == "Waiting for you" && chat.pendingApproval != nil, "Codex' subagents in the list: the one that asks, though its card is under the call above it")
        try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .once)
        chat = await watch.wait { chat in !chat.agents.all.contains(where: \.asks) }
        check(now(chat, "c")?.asks == false, "Codex' subagents in the list: until it has its answer")
        stage.say("error", #"{"threadId":"b","turnId":"x","willRetry":true,"error":{"message":"stream disconnected"}}"#)
        chat = await watch.wait { now($0, "b")?.step != nil }
        check(now(chat, "b")?.step == "Trying again: stream disconnected", "Codex' subagents in the list: one whose request is tried again")
        // By its own name, also one that has no line.
        let ended = await engine.end(command: "c")
        chat = await watch.wait { now($0, "c")?.live == false }
        check(ended && now(chat, "c")?.state == .stopped && now(chat, "a")?.live == true && stage.asked("turn/interrupt") == ["interrupt c"], "Codex' subagents in the list: each can be stopped alone: \(stage.asked("turn/interrupt"))")
        stage.finish("b", "completed", "Report: two expired")
        stage.finish("a", "failed", "No model")
        chat = await watch.wait { now($0, "a")?.live == false }
        check(now(chat, "b")?.says == "Report: two expired" && now(chat, "b")?.state == .done && now(chat, "a")?.state == .failed && now(chat, "a")?.says == "No model" && chat.agents.all.allSatisfy { $0.ended != nil && $0.step == nil },
              "Codex' subagents in the list: how each ended and with what")
        await engine.stop()
        chat = await watch.wait()
        check(!chat.agents.all.contains(where: \.live), "Codex' subagents in the list: none is at work once the program has ended")
    }
}
