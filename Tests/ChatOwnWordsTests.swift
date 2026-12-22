import AppKit
import SwiftUI

extension Tests {
    /// A question with choices answered with a message from the composer: Return and a queued message's Send Now alike, with
    /// what was ticked and with files, for each harness that asks. Before, the message waited behind the question, and
    /// nothing happened until Skip. SHELLSTAR_TEST_ONLY=ownwords, and part of chatcommands.
    static func chatOwnWords() async throws {
        ownWordsForm()
        try await ownWordsController()
        try await ownWordsRefused()
        try await ownWordsClaude()
        try await ownWordsCodex()
        try await ownWordsQwen()
        try await ownWordsPi()
        ownWordsRead()
    }

    private static let asked = ChatQuestion(parts: [
        .init(header: "Colour", text: "Which colour should the button be?", choices: [.init(label: "Violet"), .init(label: "Coral")]),
        .init(header: "Size", text: "How big should it be?", choices: [.init(label: "Small (Recommended)"), .init(label: "Large")]),
        .init(header: "Checks", text: "Which checks should run?", choices: [.init(label: "Lint"), .init(label: "Tests")], multiple: true),
    ])

    private static func ownWordsForm() {
        var form = ChatAnswers(asked)
        check(form.answers == [[], ["Small (Recommended)"], []] && form.ticked == [[], [], []], "A choice that came chosen is no answer of the person's: \(form.ticked)")
        form.choose(0, "Coral")
        form.choose(2, "Tests")
        form.choose(2, "Lint")
        check(form.ticked == [["Coral"], [], ["Lint", "Tests"]], "What they ticked themselves is: \(form.ticked)")
        let chosen = ChatAnswers.chosen(asked.parts.map(\.text), form.ticked), said = ChatAnswers.said("As before.\n\nNo rush.", with: chosen)
        check(said == "\"Which colour should the button be?\"=\"Coral\", \"Which checks should run?\"=\"Lint, Tests\"\n\nAs before.\n\nNo rush."
              && ChatAnswers.own(said, with: chosen) == "As before.\n\nNo rush." && ChatAnswers.said("Alone", with: []) == "Alone" && ChatAnswers.own("Alone", with: chosen) == "Alone",
              "It stands before their words, and comes off again: \(said.debugDescription)")
        check(ChatAnswers.resolved(ChatQuestion(parts: [], resolution: .said(with: [[], []]))) == "Answered in your own words"
              && ChatAnswers.resolved(ChatQuestion(parts: [], resolution: .said(with: [["Coral"], [], ["Lint", "Tests"]]))) == "Answered in your own words · chose Coral, Lint, Tests",
              "The card's line says so, with what was ticked")
    }

    // MARK: The composer

    @MainActor private static func ownWordsController() async throws {
        let fake = FakeChatEngine(steers: true, takesWords: true)
        let chat = ChatSessionController(harness: "claude", folder: "/Users/person/words-project", model: "m") { _ in fake }
        func resolution(_ id: String) -> ChatQuestion.Resolution? { if case .question(let question)? = chat.transcript.item(id)?.content { question.resolution } else { nil } }
        try await chat.send("Start")
        _ = await commandSoon { chat.status == .working }
        chat.draft = "Sent before it asked"
        chat.queue()
        await fake.say(.question(id: "q1", asked))
        _ = await commandSoon { chat.pendingQuestion != nil }
        check(chat.hint("Claude Code") == "Answer in your own words…" && chat.sending == nil && chat.queued.count == 1, "While a question waits, the field says that it answers: \(chat.hint("Claude Code"))")
        chat.draft = "Neither.\n\nMake it green."
        check(chat.sending == .answer && ChatComposerSend.answer.word == "Reply with This" && ChatComposerSend.answer.help("Codex") == "Answer Codex with this, in place of the choices (Return)",
              "and so does the button: \(String(describing: chat.sending))")
        var form = ChatAnswers(asked)
        form.choose(0, "Coral")
        chat.forms["q1"] = form
        try await chat.enter()
        _ = await commandSoon { chat.pendingQuestion == nil }
        check(await fake.asked.last == "say q1 [Coral||] Neither.\n\nMake it green." && chat.draft.isEmpty && chat.queued.map(\.text) == ["Sent before it asked"]
              && resolution("q1") == .said(with: [["Coral"], [], []]) && chat.status == .working,
              "Return answers it with the words and what was ticked, in the turn that waits; what was queued before stays: \(await fake.asked)")
        let shown = chat.transcript.openTurn?.items.suffix(2).map(\.content)
        check(shown?.last == .user(ChatUserMessage(text: "Neither.\n\nMake it green.", answer: true)) && chat.messages.map(\.item.id).count == 1,
              "The words stand after the question as the person's, and are no message to go back to: \(String(describing: shown?.last))")

        // The queued one, once another question waits.
        await fake.say(.question(id: "q2", asked))
        _ = await commandSoon { chat.pendingQuestion?.id == "q2" }
        chat.draft = "Half a th"
        try await chat.sendNow(chat.queued[0].id)
        _ = await commandSoon { chat.pendingQuestion == nil }
        check(await fake.asked.last == "say q2 [||] Sent before it asked" && chat.queued.isEmpty && chat.draft == "Half a th" && resolution("q2") == .said(with: [[], [], []]),
              "Send Now on a queued message answers it too, and leaves the field alone: \(await fake.asked.last ?? "")")

        // On purpose for later, with a picture, and one that could not go.
        await fake.say(.question(id: "q3", asked))
        _ = await commandSoon { chat.pendingQuestion?.id == "q3" }
        chat.draft = "For later"
        chat.queue()
        check(chat.queued.map(\.text) == ["For later"] && chat.pendingQuestion?.id == "q3" && ChatComposerSend.answer.answers && ChatComposerSend.deny.answers && !ChatComposerSend.queue.answers,
              "A message can still be queued on purpose")
        await fake.refuse()
        chat.draft = "Lost?"
        do { try await chat.enter(); check(false, "An answer that could not go says so") } catch {
            check(chat.draft == "Lost?" && chat.pendingQuestion?.id == "q3", "An answer that could not go is in the field again: \(chat.draft)")
        }
        do { try await chat.sendNow(chat.queued[0].id); check(false, "nor one of the queue") } catch { check(chat.queued.map(\.text) == ["For later"], "and one of the queue there") }
        await fake.refuse(false)
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { await fake.asked.last == "send For later" }
        check(await fake.asked.last == "send For later", "What was queued goes once the turn has ended")
        await chat.end()

        // A harness that takes no words there: the question is taken back, and the message goes by itself.
        let deaf = FakeChatEngine(harness: "pi"), other = ChatSessionController(harness: "pi", folder: "/Users/person/words-project", model: "m") { _ in deaf }
        try await other.send("Start")
        await deaf.say(.question(id: "q", asked))
        _ = await commandSoon { other.pendingQuestion != nil }
        form = ChatAnswers(asked)
        form.choose(2, "Lint")
        other.forms["q"] = form
        other.draft = "Something else first"
        try await other.enter()
        _ = await commandSoon { await deaf.asked.count == 4 }
        let went = await deaf.asked.suffix(2)
        check(went == ["interrupt", "send \"Which checks should run?\"=\"Lint\"\n\nSomething else first"] && other.queued.isEmpty && other.draft.isEmpty,
              "Where a harness takes no words, the question is taken back and the message goes at once: \(went)")
        if case .question(let question)? = other.transcript.item("q")?.content { check(question.resolution == .said(with: [[], [], ["Lint"]]), "and the question reads as answered so") }
        await other.end()
    }

    /// Send Now, and files, on the other cards that wait: an approval and a plan.
    @MainActor private static func ownWordsRefused() async throws {
        let picture = fm.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]).write(to: picture)
        defer { try? fm.removeItem(at: picture) }
        for steers in [true, false] {
            let fake = FakeChatEngine(steers: steers), chat = ChatSessionController(harness: "claude", folder: fm.temporaryDirectory.path, model: "m") { _ in fake }
            try await chat.send("Start")
            _ = await commandSoon { chat.status == .working }
            chat.draft = "Use the other file"
            chat.queue()
            await fake.say(.approval(id: "a1", ChatApproval(tool: nil, kind: .execute, summary: "Run it", options: [.once, .deny])))
            _ = await commandSoon { chat.pendingApproval != nil }
            try await chat.sendNow(chat.queued[0].id)
            _ = await commandSoon { chat.pendingApproval == nil }
            let heard = await fake.asked
            check(heard.last == "respond a1 deny: Use the other file" && chat.feedback["a1"] == "Use the other file" && !heard.contains { $0.hasPrefix("steer") },
                  "Send Now while an approval waits denies it with the message: \(heard)")
            var plan = ChatApproval(tool: nil, kind: .other, summary: "Plan", options: [.session, .once, .deny])
            plan.plan = "1. Do it"
            await fake.say(.approval(id: "p1", plan))
            _ = await commandSoon { chat.pendingApproval?.id == "p1" }
            chat.draft = "As drawn"
            chat.attachments = [ChatAttachment(path: picture.path, kind: .image)]
            check(chat.sending == .revise && chat.note == "As drawn", "A picture goes with what to change")
            let queued = chat.queued.count
            try await chat.enter()
            _ = await commandSoon { chat.pendingApproval == nil }
            let said = await fake.asked.suffix(2)
            check(chat.attachments.isEmpty && chat.draft.isEmpty && (steers ? Array(said) == ["steer As drawn", "respond p1 deny: " + ChatSessionController.beside] && chat.queued.count == queued
                                                                     : said.last == "respond p1 deny" && chat.queued.last?.text == "As drawn" && chat.queued.last?.attachments.count == 1),
                  "A plan is planned on with it, the picture beside the answer or right after the turn: \(said), \(chat.queued.map(\.text))")
            await chat.end()
        }
    }

    // MARK: Claude Code

    /// The answers are 2.1.354's, tried in the VM: of `response` the model reads "The user responded: …", and nothing of
    /// `answers` beside it.
    @MainActor private static func ownWordsClaude() async throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("words-\(UUID().uuidString)"), notes = folder.appendingPathComponent("notes.txt")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try "notes\n".write(to: notes, atomically: true, encoding: .utf8)
        let link = CommandLink(), chat = ChatSessionController(harness: "claude", folder: folder.path, model: "m") { _ in ClaudeStreamEngine(patience: .seconds(2)) { _, _ in link.claude } }
        let questions = #"[{"question":"Which colour?","header":"Colour","multiSelect":false,"options":[{"label":"Violet","description":""},{"label":"Coral","description":""}]},{"question":"Which size?","header":"Size","multiSelect":false,"options":[{"label":"Small","description":""},{"label":"Large","description":""}]}]"#
        func ask(_ id: String) async -> ChatQuestion? {
            link.play(#"{"type":"assistant","message":{"id":"m\#(id)","role":"assistant","content":[{"type":"tool_use","id":"t\#(id)","name":"AskUserQuestion","input":{"questions":\#(questions)}}]}}"#)
            link.play(#"{"type":"control_request","request_id":"\#(id)","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":\#(questions)},"tool_use_id":"t\#(id)"}}"#)
            _ = await commandSoon { chat.pendingQuestion?.id == id }
            return chat.pendingQuestion?.question
        }
        func reply(_ id: String) -> ClaudeStreamJSON? { link.written.last { $0["type"]?.string == "control_response" && $0["response"]?["request_id"]?.string == id }?["response"]?["response"]?["updatedInput"] }
        async let sent: Void = chat.send("Go")
        if let initialize = await link.request("initialize") {
            link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(initialize)","response":{"commands":[]}}}"#)
        }
        try await sent
        guard let question = await ask("r1") else { return check(false, "Claude Code's question waits") }
        var form = ChatAnswers(question)
        form.choose(0, "Coral")
        chat.forms["r1"] = form
        chat.draft = "As large as the one beside it."
        let before = link.written.count { $0["type"]?.string != "control_request" }
        try await chat.enter()
        _ = await commandSoon { chat.pendingQuestion == nil }
        check(reply("r1") == ClaudeStreamJSON.parse(#"{"questions":\#(questions),"answers":{"Which colour?":"Coral"},"response":"\"Which colour?\"=\"Coral\"\n\nAs large as the one beside it."}"#)
              && link.written.count { $0["type"]?.string != "control_request" } == before + 1 && chat.pendingQuestion == nil,
              "Claude Code: the words are the question's response, what was ticked before them, and nothing else is written: \(String(describing: reply("r1")))")

        // With a file it is a message of the turn, written before the answer that names it.
        _ = await ask("r2")
        chat.draft = "Read these"
        chat.attachments = [ChatAttachment(path: notes.path, kind: .file)]
        let count = link.written.count { $0["type"]?.string != "control_request" }
        try await chat.enter()
        let lines = link.written.filter { $0["type"]?.string != "control_request" }.dropFirst(count), said = lines.first?["message"]?["content"]?.string ?? lines.first?["message"]?["content"]?.array?.first?["text"]?.string
        check(lines.map { $0["type"]?.string } == ["user", "control_response"] && said?.contains("Read these") == true && said?.contains("notes.txt") == true
              && reply("r2")?["response"]?.string == ClaudeStreamPermission.beside && reply("r2")?["answers"] == .object([:]),
              "Claude Code: a file goes with a message into the turn, before the answer: \(lines.map { $0["type"]?.string ?? "" }), \(said ?? "")")
        _ = await commandSoon { chat.transcript.openTurn?.items.count { if case .user = $0.content { true } else { false } } == 3 }
        let users = chat.transcript.openTurn?.items.compactMap { if case .user(let message) = $0.content { "\(message.answer) \(message.text)" } else { nil } }
        check(users == ["false Go", "true As large as the one beside it.", "false Read these"] && chat.turns.count == 1, "Claude Code: each stands once, in the one turn: \(users ?? [])")
        await chat.end()
    }

    /// Claude Code's record of such an answer, as 2.1.354 keeps it in `toolUseResult`.
    private static func ownWordsRead() {
        func read(_ response: String, _ answers: String = "{}") -> [ChatItem] {
            let call = #"{"parentUuid":"u1","type":"assistant","uuid":"a1","sessionId":"s","timestamp":"2026-12-22T20:00:01.000Z","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"t1","name":"AskUserQuestion","input":{"questions":[{"question":"Which colour?","header":"Colour","options":[{"label":"Violet","description":""}]}]}}]}}"#
            let lines = [
                #"{"parentUuid":null,"type":"user","uuid":"u1","sessionId":"s","timestamp":"2026-12-22T20:00:00.000Z","message":{"role":"user","content":"Go"}}"#, call,
                #"{"parentUuid":"a1","type":"user","uuid":"u2","sessionId":"s","timestamp":"2026-12-22T20:00:09.000Z","toolUseResult":{"questions":[],"answers":\#(answers),"response":"\#(response)"},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"The user responded: \#(response)"}]}}"#,
            ].map { Substring($0) }
            return ChatHistory.of(ClaudeHistory.events(lines, folder: "/p"), harness: "claude", folder: "/p").turns.flatMap(\.items)
        }
        func said(_ items: [ChatItem]) -> [String] {
            items.compactMap { item in
                switch item.content {
                case .question(let question): ChatAnswers.resolved(question)
                case .user(let message): "\(message.answer) \(message.text)"
                default: nil
                }
            }
        }
        let one = said(read(#"\"Which colour?\"=\"Violet\"\n\nBut paler."#, #"{"Which colour?":"Violet"}"#)), plain = said(read("Neither."))
        check(one == ["false Go", "Answered in your own words · chose Violet", "true But paler."] && plain == ["false Go", "Answered in your own words", "true Neither."],
              "Claude Code: read from its records, the question and the words stand as they did: \(one), \(plain)")
        check(said(read(ClaudeStreamPermission.beside)) == ["false Go", "Answered in your own words"], "Claude Code: and words that only name a message are not shown")

        // The message itself, and any other that went into a running turn: an attachment of the turn, as 2.1.354 writes it.
        func joined(_ prompt: String, _ mode: String = "prompt") -> [String] {
            let lines = [
                #"{"parentUuid":null,"type":"user","uuid":"u1","sessionId":"s","timestamp":"2026-12-22T20:00:00.000Z","message":{"role":"user","content":"Go"}}"#,
                #"{"parentUuid":"u1","type":"assistant","uuid":"a1","sessionId":"s","timestamp":"2026-12-22T20:00:01.000Z","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"On it."}]}}"#,
                #"{"type":"queue-operation","operation":"remove","timestamp":"2026-12-22T20:00:02.000Z","sessionId":"s","content":"As drawn","reason":"absorbed_mid_turn","commandUuid":"q1"}"#,
                #"{"parentUuid":"a1","isSidechain":false,"attachment":{"type":"queued_command","prompt":\#(prompt),"source_uuid":"q1","commandMode":"\#(mode)","rowSource":"local"},"type":"attachment","uuid":"t1","sessionId":"s","timestamp":"2026-12-22T20:00:02.000Z"}"#,
                #"{"parentUuid":"t1","type":"assistant","uuid":"a2","sessionId":"s","timestamp":"2026-12-22T20:00:03.000Z","message":{"id":"m2","role":"assistant","content":[{"type":"text","text":"Done."}]}}"#,
            ].map { Substring($0) }
            let turns = ChatHistory.of(ClaudeHistory.events(lines, folder: "/p"), harness: "claude", folder: "/p").turns
            return ["\(turns.count)"] + turns.flatMap(\.items).compactMap { item in
                switch item.content {
                case .user(let message): item.id + " " + message.text
                case .assistant(let text): text.text
                default: nil
                }
            }
        }
        let sent = joined(#"[{"text":"As drawn","type":"text"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"iVBORw0KGgo="}}]"#), words = joined(#""And the tests""#)
        check(sent == ["1", "u1 Go", "On it.", "q1 As drawn", "Done."] && words == ["1", "u1 Go", "On it.", "q1 And the tests", "Done."],
              "Claude Code: a message that went into a running turn is in that turn when the chat is read again: \(sent), \(words)")
        check(joined(#""<task-notification>done</task-notification>""#, "task-notification") == ["1", "u1 Go", "On it.", "Done."], "Claude Code: and what else is queued so is not the person's")
    }

    // MARK: Codex

    /// Codex 0.179.0 in the VM: a message steered while its question waits is in the model's next request right behind the
    /// answer.
    private static func ownWordsCodex() async throws {
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
        func turn(_ status: String) -> String { #"{"id":"t-1","items":[],"status":"\#(status)","error":null}"# }
        func question(_ id: Int, _ item: String, thread: String, turn: String = "t-1") -> CodexScript.Step {
            .server(#"{"method":"item/tool/requestUserInput","id":\#(id),"params":{"threadId":"\#(thread)","turnId":"\#(turn)","itemId":"\#(item)","questions":[{"id":"colour","header":"Colour","question":"Which colour?","isOther":true,"isSecret":false,"options":[{"label":"Violet","description":""},{"label":"Coral","description":""}]},{"id":"size","header":"Size","question":"Which size?","isOther":true,"isSecret":false,"options":[{"label":"Small","description":""},{"label":"Large","description":""}]}]}}"#)
        }
        let script = CodexScript(try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#), .server(#"{"id":3,"result":{"turn":\#(turn("inProgress"))}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(thread)","turn":\#(turn("inProgress"))}}"#), question(70, "call_1", thread: thread),
            .app(#"{"id":4,"method":"turn/steer","params":{}}"#), .server(#"{"id":4,"result":{"turnId":"t-1"}}"#),
            .app(#"{"id":70,"result":{"answers":{"size":{"answers":["Large"]}}}}"#), question(71, "call_2", thread: thread),
            .app(#"{"id":5,"method":"turn/steer","params":{}}"#), .server(#"{"id":5,"error":{"code":-32600,"message":"cannot steer a review turn"}}"#),
            .app(#"{"id":71,"result":{"answers":{"colour":{"answers":["Coral"]},"size":{"answers":["user_note: As wide as the field"]}}}}"#),
        ])
        // Without the controller, which asks for Codex's hooks as well.
        let engine = CodexAppServerEngine(messages: "message", patience: .seconds(2)) { _, _ in script.connection }, watch = CodexWatch(engine, model: "m")
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "m", permission: .auto))
        try await engine.send(ChatUserMessage(text: "Go"))
        guard let first = await watch.wait(until: { $0.pendingQuestion != nil }).pendingQuestion else { return check(false, "Codex's question waits: \(script.mismatches)") }
        let went = try await engine.answer(first.id, saying: ChatUserMessage(text: "Any colour but these"), with: [[], ["Large"]])
        let steered = script.log.first { $0.contains("turn/steer") } ?? ""
        check(went && steered.contains(#""text":"Any colour but these""#) && steered.contains(#""expectedTurnId":"t-1""#), "Codex: the words go into the turn that waits: \(steered)")
        // A turn that takes no message has them beside the answer, as Codex's terminal writes a note; files have no place there.
        guard let second = await watch.wait(until: { $0.pendingQuestion.map { $0.id != first.id } == true }).pendingQuestion else { return check(false, "Codex's second question waits: \(script.mismatches)") }
        let noted = try await engine.answer(second.id, saying: ChatUserMessage(text: "As wide as the field"), with: [["Coral"], []])
        let chat = await watch.wait { $0.pendingQuestion == nil && $0.openTurn?.items.count == 5 }
        let users = chat.openTurn?.items.compactMap { if case .user(let message) = $0.content { "\(message.answer) \(message.text)" } else { nil } }
        check(noted && script.done && script.mismatches.isEmpty && users?.suffix(2) == ["false Any colour but these", "true As wide as the field"],
              "Codex: then the answer with what was ticked, or with the words as a note where the turn takes none: \(script.done) \(script.mismatches.prefix(2)) \(users ?? [])")
        await engine.stop()
    }

    // MARK: Qwen Code and Pi

    private static func ownWordsQwen() async throws {
        let questions = #"[{"question":"Which colour?","header":"Colour","options":[{"label":"Violet","description":""}]},{"question":"Which size?","header":"Size","options":[{"label":"Large","description":""}]}]"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("qwen"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Go"}]}}"#),
            .agent(#"{"jsonrpc":"2.0","id":9,"method":"session/request_permission","params":{"sessionId":"ses_1","options":[{"optionId":"proceed_once","name":"Submit","kind":"allow_once"},{"optionId":"cancel","name":"Cancel","kind":"reject_once"}],"toolCall":{"toolCallId":"c1","status":"pending","title":"Ask user 2 questions","kind":"think","rawInput":{"questions":\#(questions)},"_meta":{"toolName":"ask_user_question","qwenInteractionKind":"user_question"}}}}"#),
        ])
        let engine = AcpEngine(harness: "qwen", grace: .milliseconds(100)) { _, _ in script.connection }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.quiet()
        guard let id = watch.chat.pendingQuestion?.id else { return check(false, "Qwen Code's question waits: \(script.mismatches)") }
        let files = try await engine.answer(id, saying: ChatUserMessage(text: "See", attachments: [ChatAttachment(path: "/p/a.png", kind: .image)]), with: [[], []])
        check(!files && watch.chat.pendingQuestion != nil, "qwen: a picture has no place in an answer, and nothing is answered then")
        let went = try await engine.answer(id, saying: ChatUserMessage(text: "Whatever fits"), with: [["Violet"], []])
        await watch.quiet()
        let answer = script.log.compactMap(AcpJSON.parse).first { $0["result"]?["answers"] != nil }?["result"]
        check(went && answer?["answers"] == .object(["0": .string("Violet"), "1": .string("Whatever fits")]) && answer?["outcome"]?["optionId"]?.string == "proceed_once"
              && watch.chat.item(id)?.content == .question(ChatQuestion(parts: watch.chat.acpQuestions.first?.parts ?? [], resolution: .said(with: [["Violet"], []]))),
              "qwen: the words answer the first question that has no answer, and what was ticked its own: \(String(describing: answer))")
        await engine.stop()
    }

    private static func ownWordsPi() async throws {
        let steps: [PiScript.Step] = [
            .app(#"{"id":"made-req-1","type":"get_state"}"#),
            .pi(#"{"id":"made-req-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"demo","provider":"shellstar","input":["text"],"contextWindow":1000},"thinkingLevel":"off","sessionId":"s1","messageCount":0}}"#),
            .app(#"{"id":"made-req-2","type":"get_available_thinking_levels"}"#), .pi(#"{"id":"made-req-2","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["off"]}}"#),
            .app(#"{"id":"made-req-3","type":"get_available_models"}"#), .pi(#"{"id":"made-req-3","type":"response","command":"get_available_models","success":true,"data":{"models":[{"provider":"shellstar","id":"demo","name":"Demo"}]}}"#),
            .app(#"{"id":"made-req-4","type":"get_commands"}"#), .pi(#"{"id":"made-req-4","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"shellstar-mode","source":"extension"}]}}"#),
            .app(#"{"id":"made-req-5","message":"Go","type":"prompt"}"#), .pi(#"{"id":"made-req-5","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#), .pi(#"{"type":"agent_start"}"#),
            .pi(#"{"type":"extension_ui_request","id":"d1","method":"input","title":"Name the branch"}"#), .app(#"{"id":"d1","type":"extension_ui_response","value":"fix the cart, quickly"}"#),
            .pi(#"{"type":"extension_ui_request","id":"d2","method":"confirm","title":"Deploy?","message":"Now?"}"#), .app(#"{"confirmed":true,"id":"d2","type":"extension_ui_response"}"#),
        ]
        let script = PiScript(steps), engine = PiRpcEngine(messages: "made", extensionFile: "/x/pi-chat.js", grace: .milliseconds(150)) { _, _ in script.connection }
        let watch = PiWatch(engine, folder: piProject)
        try await engine.start(ChatStart(folder: piProject, model: "demo", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        guard let first = await watch.wait(.seconds(5), until: { $0.pendingQuestion != nil }).pendingQuestion else { return check(false, "Pi's question waits: \(script.mismatches)") }
        let named = try await engine.answer(first.id, saying: ChatUserMessage(text: "fix the cart, quickly"), with: [[]])
        guard let second = await watch.wait(.seconds(5), until: { $0.pendingQuestion.map { $0.id != first.id } == true }).pendingQuestion else { return check(false, "Pi's second question waits: \(script.mismatches)") }
        let vague = try await engine.answer(second.id, saying: ChatUserMessage(text: "Not before the tests ran"), with: [[]]), stands = watch.chat.pendingQuestion != nil
        let yes = try await engine.answer(second.id, saying: ChatUserMessage(text: "yes "), with: [[]])
        let chat = await watch.wait(.seconds(5)) { $0.pendingQuestion == nil }
        check(named && !vague && stands && yes && script.mismatches.isEmpty && chat.item(first.id)?.content == .question(ChatQuestion(parts: first.question.parts, resolution: .said(with: [[]]))),
              "pi: a dialog for words takes them; one with choices takes only those, and nothing is answered with others: \(script.mismatches.prefix(2))")
        await engine.stop()
    }
}

// MARK: Pictures

extension Tests {
    /// The question's card while the composer answers it, and what is left of it after: SHELLSTAR_RENDER_ONLY=words
    /// Tests/render.sh puts them in build/words. The words are made up.
    @MainActor static func renderWords(_ state: PickerState) throws {
        let folder = URL(fileURLWithPath: "build/words")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        func rest(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func spin(_ done: () -> Bool) { let end = Date().addingTimeInterval(5); while !done(), Date() < end { rest(0.01) } }
        for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let engine = FakeChatEngine(steers: true, takesWords: true), place = state.projects.first?.path ?? "/Users/someone/Sites/coffee-store"
            let shown = OpenChat.still(folder: place, model: large, tool: "claude", mode: .resume, phase: .running, title: "The discount field", engine: state.engine)
            state.terminals.add(shown)
            let chat = ChatSessionController(harness: "claude", folder: place, model: large, permission: .ask, session: "s") { _ in engine }
            shown.enterChat(chat, resting: false)
            chat.load(nil)
            Task { try? await chat.send("Add a field for a discount code to the cart.") }
            spin { chat.status == .working }
            let question = ChatQuestion(parts: [
                .init(header: "Place", text: "Where should the field stand?", choices: [.init(label: "Over the total", detail: "In the summary, before the shipping"), .init(label: "At the checkout", detail: "On the last page")]),
                .init(header: "Codes", text: "How many codes can one order take?", choices: [.init(label: "One"), .init(label: "Several", detail: "Each takes its part off the rest")]),
            ])
            Task { await engine.say(.text(id: "t", "Two things decide how this is built.")); await engine.say(.question(id: "q", question)) }
            spin { chat.pendingQuestion != nil }
            var form = ChatAnswers(question)
            form.choose(0, "Over the total")
            chat.forms["q"] = form
            func picture(_ step: String) throws {
                let host = NSHostingView(rootView: ChatConversationView(state: state, chat: shown, conversation: chat).environment(\.appearsActive, true).frame(width: 760, height: 620))
                host.appearance = NSAppearance(named: name)
                host.frame = NSRect(x: 0, y: 0, width: 760, height: 620)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = host.appearance
                window.contentView = host
                rest(0.6)
                guard let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1520, pixelsHigh: 1240, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
                map.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: map)
                try map.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("words-\(step)-\(suffix).png"))
                window.contentView = nil
                window.close()
            }
            try picture("1-asked")
            chat.draft = "One, but the shop may give a second as a gift: leave room for it. And say what the code took off."
            try picture("2-written")
            Task { try? await chat.enter() }
            spin { chat.pendingQuestion == nil }
            Task { await engine.say(.text(id: "u", "One code for now, with room for a second. The line under the field says what it took off.")) }
            rest(0.3)
            try picture("3-answered")
            state.terminals.close(shown)
        }
    }
}
