import Foundation

extension Tests {
    /// The Chat view's help for slow and flaky local models: the turn's phases, its figures, and the checks.
    @MainActor static func chatLocal() {
        // MARK: What oMLX says it does
        let activity = Data(#"""
            {"active_models": {"models": [
              {"id": "other", "is_loading": true, "loading_elapsed_seconds": 3},
              {"id": "Qwen3-8B", "is_loading": false, "waiting": [],
               "prefilling": [{"request_id": "a", "processed": 2048, "total": 31000, "speed": 1450.5, "eta": 20, "cached_tokens": 18600},
                              {"request_id": "b", "processed": 100, "total": 50000, "speed": 900}],
               "generating": [{"request_id": "c", "generated_tokens": 40, "tokens_per_second": 38.2}]}
            ]}}
            """#.utf8)
        let read = EngineTurnActivity.omlx(activity, model: ["qwen3-8b-alias", "Qwen3-8B"])
        check(read?.reading == EngineTurnActivity.Reading(done: 2048, total: 31000, cached: 18600, speed: 1450.5, left: 20, id: "a") && read?.requests == 3
              && read?.writing == EngineTurnActivity.Writing(tokens: 40, speed: 38.2) && read?.loading == nil && read?.queued == nil
              && EngineTurnActivity.omlx(activity, model: ["other"])?.loading == EngineTurnActivity.Loading(seconds: 3, left: nil)
              && EngineTurnActivity.omlx(activity, model: ["missing"]) == nil && EngineTurnActivity.omlx(Data("[]".utf8), model: ["x"]) == nil,
              "oMLX's live list: the chat's model by any name, the prompt furthest read, the reply being written, a load")

        // MARK: Phases
        let reading = EngineTurnActivity.Reading(done: 12400, total: 31000, cached: 18600, speed: 1450, left: 12)
        check(ChatTurnPhase.of(doing: "Working", engine: EngineTurnActivity(reading: reading), waiting: 5) == .reading(reading)
              && ChatTurnPhase.of(doing: "Working", engine: EngineTurnActivity(loading: .init(seconds: 2, left: 30)), waiting: 5) == .loading(left: 30)
              && ChatTurnPhase.of(doing: "Starting", engine: EngineTurnActivity(queued: 2), waiting: nil) == .queued(2)
              && ChatTurnPhase.of(doing: "Working", engine: nil, waiting: 3) == .reading(nil)
              && ChatTurnPhase.of(doing: "Working", engine: nil, waiting: 1) == .other("Working")
              && ChatTurnPhase.of(doing: "Writing", engine: EngineTurnActivity(reading: reading), waiting: nil) == .writing
              && ChatTurnPhase.of(doing: "Waiting for you", engine: EngineTurnActivity(reading: reading), waiting: 9) == .other("Waiting for you"),
              "The phase: what streams first, then what the engine says, then a model asked 2 seconds ago without an answer reads its prompt")
        check(ChatTurnPhase.reading(reading).words == "Reading your message…" && ChatTurnPhase.reading(reading).share == 0.4
              && ChatTurnPhase.reading(reading).detail == "12,400 of 31,000 tokens read · 18,600 from the cache"
              && ChatTurnPhase.reading(nil).words == "Reading your message…" && ChatTurnPhase.loading(left: 65).words == "Loading model · about 1:05 left"
              && ChatTurnPhase.loading(left: nil).words == "Loading model" && ChatTurnPhase.queued(3).words == "Waiting for the engine · 2 ahead",
              "Each phase in words, with how far the prompt is read and what the cache held")
        check(ChatPhaseLine.help(.reading(nil), waited: 25).contains("normal") && !ChatPhaseLine.help(.reading(nil), waited: 5).contains("normal"),
              "After 20 seconds of reading, the line says that a long agent prompt takes that long on a local model")

        // MARK: Figures
        let meter = ChatTurnMeter(), start = Date(timeIntervalSince1970: 1_000_000)
        meter.take(.turnStarted(id: "t1"), turn: "t1", at: start)
        meter.take(.user(id: "u1", ChatUserMessage(text: "Fix it")), turn: "t1", at: start)
        check(meter.waiting(at: start.addingTimeInterval(4)) == 4, "Until the first token, the meter counts the wait")
        meter.take(.thinkingDelta(id: "k1", "Let me look."), turn: "t1", at: start.addingTimeInterval(20))
        check(meter.waiting(at: start.addingTimeInterval(21)) == nil, "Once the model answers, there is no wait")
        meter.take(.toolStarted(id: "c1", name: "Read", kind: .read, title: "a.swift"), turn: "t1", at: start.addingTimeInterval(22))
        meter.take(.toolFinished(id: "c1", output: "x", failed: false), turn: "t1", at: start.addingTimeInterval(23))
        check(meter.waiting(at: start.addingTimeInterval(25)) == 2, "After a tool call the model is asked again, and the wait starts over")
        meter.take(.textDelta(id: "m1", String(repeating: "word ", count: 80)), turn: "t1", at: start.addingTimeInterval(26))
        meter.take(.textDelta(id: "m1", "done"), turn: "t1", at: start.addingTimeInterval(30))
        meter.take(.turnEnded(.endTurn, usage: ChatUsage(input: 2000, cachedInput: 18000, output: 120)), turn: nil, at: start.addingTimeInterval(30))
        let figures = meter.figures["t1"]
        check(figures?.firstToken == 20 && figures?.output == 120 && figures?.generation == 20 && figures?.cached == 0.9
              && figures?.prefill == 2000.0 / 23 && meter.waiting(at: start.addingTimeInterval(40)) == nil,
              "A turn's figures: the first token's wait, the tokens over the time spent writing, the cache's share, the new prompts over the waits")
        check(figures?.speed == "20 tok/s"
              && figures?.detail == "First word after 20 s · read the prompt at 87 tok/s · wrote 120 tokens at 20 tok/s · 90% of the prompt from the cache"
              && ChatTurnFigures(firstToken: 1.26).detail == "First word after 1.3 s" && ChatTurnFigures(firstToken: 1.26).speed == nil,
              "The reply's row says how fast the model wrote, and its tooltip the rest in words")
        meter.take(.turnStarted(id: "t2"), turn: "t2", at: start.addingTimeInterval(50))
        meter.heard(EngineTurnActivity(reading: reading))
        meter.heard(EngineTurnActivity(writing: .init(tokens: 64, speed: 41)))
        meter.take(.textDelta(id: "m2", "Hi"), turn: "t2", at: start.addingTimeInterval(52))
        meter.take(.turnEnded(.endTurn, usage: nil), turn: nil, at: start.addingTimeInterval(53))
        check(meter.figures["t2"]?.prefill == 1450 && meter.figures["t2"]?.generation == 41 && meter.figures["t2"]?.output == 64
              && meter.engine == nil,
              "What the engine said during the turn wins over the guesses, and is forgotten when the turn ends")
        check(meter.figures["t2"].map { abs(($0.cached ?? 0) - 0.375) < 0.001 } == true,
              "The cache's share on oMLX: 18,600 it held and 31,000 left to read are 38% of the prompt, not 60%: \(meter.figures["t2"]?.cached ?? -1)")
        // What oMLX 0.8.6 answered in the VM while it read a prompt of 10,680 tokens of which it held 6,400. The request stands under
        // `waiting` and `prefilling` at once, and `total` is what is left to read.
        let real = Data(#"""
            {"active_models": {"models": [{"id": "Qwen3-4B-Instruct-2507-4bit", "is_loading": false, "loading_elapsed_seconds": null,
              "loading_remaining_seconds_estimate": null, "active_requests": 1, "waiting_requests": 1,
              "waiting": [{"request_id": "6d8c80cf", "queue_position": 1, "elapsed_seconds": 10.699691459005408, "prompt_tokens": 10680}],
              "activities": [], "prefilling": [{"request_id": "6d8c80cf", "processed": 2048, "total": 4280, "speed": 0.0, "eta": null, "elapsed": 1.2,
              "phase": "prefill", "detail": null, "prompt_tokens": 10680, "cached_tokens": 6400}], "generating": []}]}}
            """#.utf8)
        /// A turn in a harness that gives no cached count, whose engine said this while it waited.
        func share(_ data: Data, _ name: String) -> Double? {
            let meter = ChatTurnMeter()
            meter.take(.turnStarted(id: "r"), turn: "r", at: start)
            meter.heard(EngineTurnActivity.omlx(data, model: [name]), at: start.addingTimeInterval(11))
            meter.take(.textDelta(id: "m", "Yes."), turn: "r", at: start.addingTimeInterval(12))
            meter.take(.turnEnded(.endTurn, usage: nil), turn: nil, at: start.addingTimeInterval(12))
            return meter.figures["r"]?.cached
        }
        let held = share(real, "Qwen3-4B-Instruct-2507-4bit")
        check(held.map { abs($0 - 6400.0 / 10680) < 0.001 } == true, "oMLX's own answer: 6,400 of a prompt of 10,680 from the cache are 60%: \(held ?? -1)")
        // Splash's row counts the whole prompt and says nothing of its cache.
        let splash = Data(#"{"active_models": {"models": [{"id": "s", "prefilling": [{"request_id": "a", "processed": 9000, "total": 12000, "speed": 800, "eta": 4, "elapsed": 3, "detail": null}]}]}}"#.utf8)
        check(share(splash, "s") == nil, "A row without the cache's count gives no share")

        // MARK: The reading speed after a load
        /// 40 seconds of loading and 4 of reading 4,000 tokens, then one more request of 2,000 tokens that are read in 2 seconds.
        func loaded(_ load: Bool, more: Bool) -> ChatTurnFigures? {
            let meter = ChatTurnMeter()
            meter.take(.turnStarted(id: "l"), turn: "l", at: start)
            if load { meter.heard(EngineTurnActivity(loading: .init(seconds: 30, left: 10)), at: start.addingTimeInterval(30)) }
            meter.heard(EngineTurnActivity(), at: start.addingTimeInterval(42))
            meter.take(.textDelta(id: "a", "One"), turn: "l", at: start.addingTimeInterval(44))
            meter.take(.usage(ChatUsage(input: 4000, cachedInput: 0, output: 9)), turn: "l", at: start.addingTimeInterval(45))
            guard more else { meter.take(.turnEnded(.endTurn, usage: nil), turn: nil, at: start.addingTimeInterval(45)); return meter.figures["l"] }
            meter.take(.toolStarted(id: "c", name: "Read", kind: .read, title: "a"), turn: "l", at: start.addingTimeInterval(45))
            meter.take(.toolFinished(id: "c", output: "x", failed: false), turn: "l", at: start.addingTimeInterval(46))
            meter.take(.textDelta(id: "b", "Two"), turn: "l", at: start.addingTimeInterval(48))
            meter.take(.usage(ChatUsage(input: 2000, cachedInput: 4000, output: 9)), turn: "l", at: start.addingTimeInterval(49))
            meter.take(.turnEnded(.endTurn, usage: ChatUsage(input: 6000, cachedInput: 4000, output: 18)), turn: nil, at: start.addingTimeInterval(49))
            return meter.figures["l"]
        }
        let once = loaded(true, more: false), twice = loaded(true, more: true), never = loaded(false, more: true)
        check(once?.prefill == nil && once?.firstToken == 44 && once?.output == 9,
              "A model that had to load did not read for all that time: no reading speed is said, \(once?.prefill ?? -1) tok/s")
        check(twice?.prefill == 1000 && never?.prefill == 6000.0 / 46,
              "The reading speed is of the requests whose wait had no load in it: \(twice?.prefill ?? -1) and \(never?.prefill ?? -1) tok/s")
        func compacts(_ automatic: Bool) -> ChatTurnFigures? {
            let meter = ChatTurnMeter()
            meter.take(.turnStarted(id: "k"), turn: "k", at: start)
            meter.take(.compaction(id: "z", ChatCompaction(automatic: automatic, before: nil, done: false)), turn: "k", at: start.addingTimeInterval(1))
            meter.take(.compaction(id: "z", ChatCompaction(automatic: automatic, before: 90_000, done: true)), turn: "k", at: start.addingTimeInterval(101))
            meter.take(.textDelta(id: "a", "One"), turn: "k", at: start.addingTimeInterval(106))
            meter.take(.usage(ChatUsage(input: 5000, cachedInput: 0, output: 9)), turn: "k", at: start.addingTimeInterval(107))
            meter.take(.turnEnded(.endTurn, usage: nil), turn: nil, at: start.addingTimeInterval(107))
            return meter.figures["k"]
        }
        check(compacts(true).map { $0.prefill == nil || $0.prefill == 1000 } == true && compacts(false).map { $0.prefill == nil || $0.prefill == 1000 } == true,
              "Nor does the time that compacting took count as reading: \(compacts(true)?.prefill ?? -1) tok/s")
        // Three requests, each reading 2,000 new tokens in 1 second and writing 50 in the next one: what each harness says of them.
        func turn(_ id: String, end: ChatUsage?) -> ChatTurnFigures? {
            let meter = ChatTurnMeter()
            var now = start
            meter.take(.turnStarted(id: id), turn: id, at: now)
            for request in 1 ... 3 {
                now += 1
                meter.take(.textDelta(id: "\(id)-\(request)", "a"), turn: id, at: now)
                now += 1
                meter.take(.textDelta(id: "\(id)-\(request)", "b"), turn: id, at: now)
                meter.take(.usage(ChatUsage(input: 2000, cachedInput: 1000 * request, output: 20, context: 1)), turn: id, at: now)
                meter.take(.usage(ChatUsage(input: 2000, cachedInput: 1000 * request, output: 50, context: 1)), turn: id, at: now)
                guard request < 3 else { break }
                meter.take(.toolStarted(id: "c\(request)", name: "Read", kind: .read, title: "a"), turn: id, at: now)
                meter.take(.toolFinished(id: "c\(request)", output: "x", failed: false), turn: id, at: now)
                // Told once more after its tool, as after a compaction.
                meter.take(.usage(ChatUsage(input: 2000, cachedInput: 1000 * request, output: 50, context: 2)), turn: id, at: now)
            }
            meter.take(.turnEnded(.endTurn, usage: end), turn: nil, at: now)
            return meter.figures[id]
        }
        let sum = turn("claude", end: ChatUsage(input: 6000, cachedInput: 6000, output: 150))
        let last = turn("pi", end: ChatUsage(input: 2000, cachedInput: 3000, output: 50)), none = turn("codex", end: nil)
        check(sum?.prefill == 2000 && sum?.generation == 50 && sum?.output == 150 && sum?.cached == 0.5 && last == sum && none == sum,
              "A turn of several requests has the same figures whether its harness ends it with their sum, the last one's count or none")

        // MARK: Checks
        check(ChatCheck.toolAsText(#"<tool_call>{"name": "read_file", "arguments": {"path": "a.ts"}}</tool_call>"#)
              && ChatCheck.toolAsText("<function=run_shell>\n<parameter=command>ls</parameter>\n</function>")
              && ChatCheck.toolAsText(#"{"name": "bash", "arguments": {"command": "ls"}}"#)
              && ChatCheck.toolAsText("```json\n{\"name\": \"bash\", \"parameters\": {\"command\": \"ls\"}}\n```")
              && !ChatCheck.toolAsText("Tool calls look like this:\n```\n<tool_call>{\"name\": \"x\"}</tool_call>\n```\nas the docs say.")
              && !ChatCheck.toolAsText("I'll read the file next.") && !ChatCheck.toolAsText(#"The config is {"name": "app", "version": 1}."#),
              "A tool call written as text, in the formats models use, but not one shown as code or a JSON object in a sentence")
        check(ChatCheck.leaked("<|channel|>analysis<|message|>The user wants") == "<|channel|>" && ChatCheck.leaked("Done.</think>") == "</think>"
              && ChatCheck.leaked("Use `<think>` tags?\n```\n<think>\n```") == nil && ChatCheck.leaked("All good.") == nil,
              "The model's own tokens in its words, but not in code")
        let lines = (1 ... 7).map { _ in "I will now check the file again." }.joined(separator: "\n")
        let phrase = String(repeating: "and then the model said that ", count: 40)
        check(ChatCheck.repeats("Start\n" + lines) && ChatCheck.repeats(phrase) && !ChatCheck.repeats(String(repeating: "-", count: 900))
              && !ChatCheck.repeats((1 ... 40).map { "Line \($0) of the report, with its own words." }.joined(separator: "\n"))
              && !ChatCheck.repeats(String(repeating: "}\n", count: 20)),
              "Output that goes round in a loop, but not a rule, numbered lines or closing braces")

        var transcript = ChatTranscript(session: ChatSession(harness: "pi", folder: "/p", model: "m", permission: .ask))
        var checks = ChatChecks(), notes: [(id: String, note: ChatNote)] = []
        func apply(_ event: ChatEvent) {
            transcript.apply(event)
            for found in checks.notes(after: event, in: transcript) {
                notes.append(found)
                transcript.apply(.notice(id: found.id, found.note))
            }
        }
        apply(.turnStarted(id: "t1"))
        apply(.user(id: "u1", ChatUserMessage(text: "Look")))
        for index in 1 ... 4 {
            apply(.toolStarted(id: "c\(index)", name: "read", kind: .read, title: "src/a.ts"))
            apply(.toolInput(id: "c\(index)", #"{"path":"src/a.ts"}"#))
            apply(.toolFinished(id: "c\(index)", output: "same", failed: false))
        }
        apply(.text(id: "m1", "<tool_call>{\"name\": \"read\", \"arguments\": {}}</tool_call>"))
        apply(.turnEnded(.endTurn, usage: nil))
        check(notes.map(\.id) == ["shellstar-check-tool-as-text-t1"] && notes[0].note.level == .warning
              && transcript.turns.last?.items.filter { $0.id.hasPrefix("shellstar-check-") }.count == 1,
              "Each finding is said once a turn, as a note in the conversation, and the same call again and again only over the composer")
        // What an agent of the chat's writes is no part of the reply, and doesn't use up what is said of the reply.
        notes = []
        let loop = Array(repeating: "I look at the cart once more.", count: 12).joined(separator: "\n")
        apply(.turnStarted(id: "t2"))
        apply(.toolStarted(id: "agent", name: "Task", kind: .other, title: "Look at the cart"))
        apply(.child(of: "agent", .text(id: "w1", loop)))
        apply(.child(of: "agent", .text(id: "w2", "<tool_call>{\"name\": \"read\", \"arguments\": {}}</tool_call> <|im_end|>")))
        apply(.child(of: "agent", .textDelta(id: "w3", loop + loop + loop + loop + loop)))
        check(notes.isEmpty, "What an agent writes brings no note about the reply: \(notes.map(\.id))")
        apply(.text(id: "m2", loop))
        check(notes.map(\.id) == ["shellstar-check-repeating-t2"], "And of the reply itself it is said all the same: \(notes.map(\.id))")
        apply(.turnEnded(.endTurn, usage: nil))

        // MARK: A model with less context than its harness needs to start
        check(HarnessStart.needs("codex") == 16 * 1024 && HarnessStart.needs("claude") == 18 * 1024 && HarnessStart.needs("qwen") == 13 * 1024
              && HarnessStart.needs("opencode") == 13 * 1024 && HarnessStart.needs("pi") == 6 * 1024 && HarnessStart.needs("copilot") == nil,
              "What each harness needs to start: its measured prompt and room for a first exchange, in whole K")
        let omlx = OMLXEngine(cli: "/nowhere/omlx-cli")
        let ollama = OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/nowhere", folder: URL(fileURLWithPath: "/nowhere"))
        func endpoint(_ preset: EndpointPreset) -> EndpointEngine {
            EndpointEngine(settings: EndpointSettings(url: "http://127.0.0.1:8080", preset: preset), key: "", helper: "/nowhere", live: EndpointLive())
        }
        check(ContextShortfall.of(model: "Qwen3-8B", context: 8192, harness: "codex", engine: omlx)?.text
              == "Qwen3-8B holds 8K; Codex needs about 16K. Choose another model, or raise its context in oMLX.",
              "An 8K model for Codex on oMLX: what it has, what Codex needs, and where oMLX sets it")
        check(ContextShortfall.of(model: "llama3:8b", context: 8192, estimated: true, harness: "qwen", engine: ollama)?.text
              == "llama3:8b most likely holds 8K; Qwen Code needs about 13K. Choose another model, or raise its context in Ollama’s Context length setting."
              && ContextShortfall.of(model: "m", context: 4096, harness: "opencode", engine: endpoint(.lmstudio))?.place == "in LM Studio’s Context Length"
              && ContextShortfall.of(model: "m", context: 4096, harness: "goose", engine: endpoint(.llama))?.place == "with llama-server’s --ctx-size"
              && ContextShortfall.of(model: "m", context: 4096, harness: "pi", engine: endpoint(.generic))?.place == "on the server",
              "Each engine's own setting is named, and a window not yet known is said as likely")
        check(ContextShortfall.of(model: "m", context: 32 * 1024, harness: "codex", engine: omlx) == nil
              && ContextShortfall.of(model: "m", context: nil, harness: "codex", engine: omlx) == nil
              && ContextShortfall.of(model: "m", context: 8192, harness: "copilot", engine: omlx) == nil
              && ContextShortfall.of(model: "m", context: 16 * 1024, harness: "claude", engine: omlx) == nil,
              "Nothing is said of a model with room, one whose window is not known, a harness not measured, or one under Claude Code's own floor, which says why already")
    }

    /// The ACP harnesses' Chat view: the events their engine makes of a recording, taken as the Chat view takes them,
    /// time each turn and pass the checks without a word.
    @MainActor static func chatLocalAcp() async throws {
        for harness in ["qwen", "opencode"] {
            let run = try await acpReplayed(harness, harness)
            let events = run.watch.events
            await run.engine.stop()
            var transcript = ChatTranscript(session: ChatSession(harness: harness, folder: acpProject, model: "demo-model", permission: .ask))
            let meter = ChatTurnMeter()
            var checks = ChatChecks(), noted: [String] = []
            var counted: [String: Int] = [:], said: Int?
            let start = Date()
            for (index, event) in events.enumerated() {
                transcript.apply(event)
                // A fifth of a second from one event to the next.
                meter.take(event, turn: transcript.openTurn?.id, at: start.addingTimeInterval(Double(index) / 5))
                for (id, note) in checks.notes(after: event, in: transcript) {
                    noted.append(id)
                    transcript.apply(.notice(id: id, note))
                }
                if case .usage(let usage) = event { said = usage.output }
                if case .turnEnded = event, let last = transcript.turns.last?.id {
                    counted[last] = said
                    said = nil
                }
            }
            let written = transcript.turns.filter { turn in
                turn.stop != nil && turn.items.contains { if case .assistant = $0.content { true } else { false } }
            }
            let figures = written.compactMap { meter.figures[$0.id] }
            check(written.count >= 5 && figures.count == written.count
                  && figures.allSatisfy { ($0.firstToken ?? 0) >= 0.1 && ($0.output ?? 0) > 0 && !$0.detail.isEmpty }
                  && noted.isEmpty, "\(harness): every turn it wrote in has its figures under it, and the checks say nothing of a sound run")
            if harness == "qwen" {
                // What the recording says of each request, added up over a turn: 46 for the one that asks for a command,
                // 51 for the one after it.
                let tokens = written.filter { counted[$0.id] != nil }.compactMap { meter.figures[$0.id]?.output }
                check(tokens == [14, 30, 46 + 51, 52 + 25, 40 + 54 + 20, 26 + 12, 76 + 28, 95, 95],
                      "qwen: a turn's tokens are Qwen Code's own count of all its requests: \(tokens)")
            }
        }
    }
}
