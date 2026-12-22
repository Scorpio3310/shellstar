import AppKit
import Foundation
import SQLite3
import Synchronization

/// Keep to This Folder in the app: what a launch says of it, the launcher script's part with the helper's real answer, both
/// proofs, the answers that are not asked, Codex, the window, and the histories. SHELLSTAR_TEST_ONLY=fence runs these after
/// the fence's own (FenceTests.swift). No harness and no log reader is started.
extension Tests {
    static func fenceWiring(_ root: URL) async throws {
        try fenceLaunch(root)
        try await fenceScript(root)
        try await fenceRuns()
        try await fenceInFolder()
        try await fenceCodex(root)
        try await fenceWindow(root)
        try fencePlaces(root)
        fenceLogLines()
    }

    private static func until(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    // MARK: What a launch says

    private static func fenceLaunch(_ root: URL) throws {
        let base = root.appendingPathComponent("launch"), project = base.appendingPathComponent("home/shop"), files = base.appendingPathComponent("hooks")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let store = Store(base.appendingPathComponent("settings"))
        var setup = ChatSetup()
        setup.script = { "/usr/bin/false" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        // A variable of the same name that the app was opened with is no word of the app's.
        setup.environment = ["HOME": base.appendingPathComponent("home").path, "PATH": "/usr/bin:/bin", Fence.Ask.variable: "theirs"]
        setup.browser = { nil }
        setup.network = { nil }
        setup.hooks = { HookWiring.Setup(helper: "/usr/bin/true", socket: "/tmp/shellstar-hooks.sock", files: files.path) }
        setup.instructions = { InstructionWiring.environment(tool: $0, path: $1, base: $2, store: store) }
        setup.kept = { $0 == project.path }
        let made = setup
        func launch(_ tool: String, _ fence: Fence.Word = .unsaid, words: [String] = [], blocked: Bool = false, in path: String? = nil) throws -> ChatLaunch {
            try ChatLaunch.make(mode: .new, path: path ?? project.path, model: "m", tool: tool, switches: NetSwitches(blocked: blocked), words: words, fence: fence, setup: made)
        }
        func ask(_ tool: String) -> Fence.Ask { Fence.Ask(project: project.path, also: ["/x/lib"], chat: "7", nonce: "n-1", harness: tool) }

        let going = try ChatLaunch.make(mode: .resume, path: project.path, model: "m", tool: "pi", session: "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b", fence: .kept(ask("pi")), setup: made)
        check(try Fence.Ask.of(going.values)?.session == "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b" && Fence.Ask.of(launch("pi", .kept(ask("pi"))).values)?.session == nil,
              "A launch that goes on with a conversation says which, so that Pi is led to where it lies")
        check((try? launch("claude")) == nil, "In a project whose chats are kept, a launch that says nothing of it starts nothing")
        check(try launch("claude", in: base.path).values[Fence.Ask.variable] == nil && launch("claude", .off).values[Fence.Ask.variable] == nil,
              "Anywhere else it starts, and so does one that the person wants without it")
        let kept = try launch("claude", .kept(ask("claude")), blocked: true).values, said = Fence.Ask.of(kept)
        check(said?.project == project.path && said?.also == ["/x/lib"] && said?.sockets == ["/tmp/shellstar-hooks.sock"] && said?.offline == true,
              "The word to the launcher has the folder, the added ones, the app's sockets and Block Internet")
        check(Fence.Ask.of(try launch("claude", .kept(ask("claude"))).values)?.offline == false, "And says so only when that is on")

        // Claude Code's own sandbox, which could start in no other.
        func sandbox(_ launch: ChatLaunch) -> Bool? {
            guard let word = launch.values[HookWire.wordsVariable]?.split(separator: "\n").first(where: { $0.hasPrefix("--settings=") }),
                  let data = fm.contents(atPath: String(word.dropFirst("--settings=".count))),
                  let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return (settings["sandbox"] as? [String: Any])?["enabled"] as? Bool ?? true
        }
        check(try sandbox(launch("claude", .kept(ask("claude")))) == false && sandbox(launch("claude", .off)) == true,
              "Claude Code's own sandbox is off in a kept chat, and as the person has it in any other")
        check(FenceWiring.words("claude", [], folder: project.path, hooked: false).first?.contains(#""sandbox":{"enabled":false}"#) == true,
              "Without the app's hooks too")

        // Codex's sandbox is off for this start alone.
        let moved = ["-a", "on-request", "-s", "read-only", "-c", #"model_reasoning_effort="high""#]
        let codex = try launch("codex", .kept(ask("codex")), words: moved), words = codex.values[ChatLaunch.moveWordsVariable]?.split(separator: "\n").map(String.init) ?? []
        check(words.contains(#"sandbox_mode="danger-full-access""#) && !words.contains("-s") && words.contains(#"model_reasoning_effort="high""#),
              "Codex's sandbox is off in a kept chat, whatever the mode it comes in says: \(words)")
        let next = try launch("codex", .off, words: codex.moveWords)
        check(codex.moveWords == moved && next.values[ChatLaunch.moveWordsVariable] == moved.joined(separator: "\n"),
              "The chat's next start has the words it was given: without the fence Codex's sandbox is on again")

        // What the model is told.
        try store.assign(project.path, personal: "Be brief.")
        func told(_ tool: String, _ fence: Fence.Word) throws -> String { try launch(tool, fence).values[InstructionWiring.wordsVariable] ?? "" }
        let claude = try told("claude", .kept(ask("claude"))), free = try told("claude", .off)
        check(claude.contains("Be brief.") && claude.contains("macOS sandbox") && free.contains("Be brief.") && !free.contains("sandbox"),
              "A kept chat's model is told what is closed, after the person's own words")
        let config = try launch("opencode", .kept(ask("opencode"))).values[BrowserWiring.opencodeVariable] ?? ""
        let file = store.personalFile(project.path).deletingLastPathComponent().appendingPathComponent("kept/AGENTS.md")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        check(config.contains("kept") && text.contains("Be brief.") && text.contains("macOS sandbox"), "OpenCode is told in a file with both")
        let unkept = try launch("opencode", .off).values[BrowserWiring.opencodeVariable] ?? ""
        check(unkept.contains("AGENTS.md") && !unkept.contains("kept"), "And without the fence it has the person's alone")
    }

    // MARK: The launcher script, with the helper's real answer

    private static func fenceScript(_ root: URL) async throws {
        let world = try await fenceWorld(root.appendingPathComponent("script")), caches = world.base.appendingPathComponent("caches")
        let bin = world.home.appendingPathComponent(".local/bin"), tools = world.base.appendingPathComponent("tools"), made = world.base.appendingPathComponent("made")
        for folder in [tools, made] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func program(_ url: URL, _ text: String) throws {
            try Data(("#!/bin/sh\n" + text).utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        // The harness, what starts it (omlx-cli stands outside), and the app's helper, which says what is in a file.
        try program(bin.appendingPathComponent("claude"), #"""
        echo "in ${PWD##*/} with $*, trial ${FENCE_NONCE-gone}"; case $TMPDIR in "$CACHES"/*) echo "its own TMPDIR";; esac
        (echo x > "$OUT/leak") 2>/dev/null && echo "wrote outside" || echo kept; echo x > here && echo "wrote here"
        """#)
        try program(tools.appendingPathComponent("starter"), "echo \"outside with ${PYTHONPYCACHEPREFIX-none}\"; cd \"$PROJ\"; exec \"$@\"\n")
        try program(tools.appendingPathComponent("helper"), "[ \"$1\" = --fence ] && [ -n \"$SHELLSTAR_FENCE\" ] || exit 1\ncat \"$ANSWER\"\n")
        let answer = world.base.appendingPathComponent("answer"), path = bin.path + ":" + tools.path + ":/usr/bin:/bin"
        func run(_ name: String, _ change: ([String]) -> [String] = { $0 }) throws -> (said: String, tried: Bool?) {
            try? fm.removeItem(at: world.outside.appendingPathComponent("leak"))
            let ask = Fence.Ask(project: world.project.path, chat: name, nonce: name, harness: "claude")
            let whole = try Fence.answer(["HOME": world.home.path, "PATH": path, Fence.Ask.variable: ask.words], root: caches, account: world.home.path)
            let words = change(whole)
            try Data(words.map { $0 + "\0" }.joined().utf8).write(to: answer)
            let body = """
            EMBEDDED=1; PIPED=0; HELPER=\(TerminalApp.quoted(tools.path + "/helper")); OMLX_CLI=/x/omlx-cli; ENGINE=omlx; PIPE_WORDS=(); STAND_IN=""; LAUNCHER=(/x/omlx-cli)
            fence; echo "failed $FENCE_FAILED, word ${SHELLSTAR_FENCE-gone}"
            if ! ((FENCE_FAILED)) && stand_in claude; then ( clear_of_project "$PROJ"; starter claude -p "a b" ); echo "status $?"; fi
            drop_stand_in
            """
            let result = try scriptPart(["fence() {", "runs_omlx() {", "whole_paths() {", "clear_of_project() {", "stand_in() {", "drop_stand_in() {"], body,
                                        environment: ["PATH": path, "HOME": world.home.path, "TMPDIR": made.path, "OUT": world.outside.path, "PROJ": world.project.path,
                                                      "CACHES": caches.path, "ANSWER": answer.path, Fence.Ask.variable: ask.words])
            return (result.output, Fence.tried(ask, root: caches))
        }
        let held = try run("n-held")
        check(held.said == "failed 0, word gone\noutside with none\nin proj with -p a b, trial gone\nits own TMPDIR\nkept\nwrote here\nstatus 0\n" && held.tried == true,
              "The launcher starts the harness in the helper's fence, and what starts it outside, without the fence's variables: \(held.said)")
        let open = try run("n-open") { words in words.enumerated().map { $0.offset == 2 ? "(version 1)(allow default)" : $0.element } }
        check(open.said == "failed 0, word gone\noutside with none\nstatus 78\n" && open.tried == false && !fm.fileExists(atPath: world.outside.appendingPathComponent("leak").path),
              "A profile that holds nothing starts no harness, and the trial says that it could write outside: \(open.said)")
        let refused = try run("n-refused") { words in words.enumerated().map { $0.offset == 2 ? "(version 1)(nonsense)" : $0.element } }
        check(refused.said.hasPrefix("failed 0, word gone\noutside with none\nstatus ") && !refused.said.contains("in proj") && refused.tried == nil, "Nor does one that macOS refuses")
        let changes: [(String, ([String]) -> [String])] = [("n-cut", { Array($0.dropLast()) }), ("n-none", { _ in [] }), ("n-bare", { _ in ["."] }), ("n-half", { [$0[0], "."] })]
        for (name, change) in changes {
            let said = try run(name, change).said
            check(said == "failed 1, word gone\n", "An answer that is not whole starts nothing at all (\(name)): \(said)")
        }
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        check(script.contains("  fence\n  net_fence\n  ((${#STAND_WRAP[@]})) && NET_FENCE=()\n"), "The fence comes before Block Internet's sandbox, whose place it takes: none runs in another")
        check(script.range(of: "if ((FENCE_FAILED)); then").map { script[$0.lowerBound...].prefix(220).contains("exit 78") } == true, "And a chat that can't be kept ends the script")
    }

    // MARK: Both proofs, as the window looks for them

    private static func fenceRuns() async throws {
        let run = FenceRun(project: "/x/shop", also: ["/x/lib"], harness: "claude")
        check(run.asked == nil, "A run that was not started has asked nothing")
        let seen = Shared<[String]>([]), holds = Shared(false)
        let fence = ChatFence(run, pause: .milliseconds(5), leader: { 42 }) { ask, leader in
            seen.set(seen.get() + ["\(ask.nonce) \(leader)"])
            return holds.get()
        }
        check(fence.on && !fence.held && !fence.proves() && seen.get().isEmpty, "Nothing is proved before the start")
        let first = run.ask()
        check(first.project == "/x/shop" && first.also == ["/x/lib"] && first.chat == run.name && Fence.Ask.plain(first.nonce), "The start is asked for with the run's own name")
        check(await until { seen.get().count > 2 } && !fence.held, "It is looked for until it is there")
        holds.set(true)
        check(await until { fence.held }, "Then the lock may show")
        let count = seen.get().count
        try await Task.sleep(for: .milliseconds(50))
        check(seen.get().count == count, "And nobody looks any more")
        // The engine starts its program again in the same run, as an ACP agent does on another model.
        holds.set(false)
        let second = run.ask()
        check(second.nonce != first.nonce && run.asked == second, "Another start has a nonce of its own")
        check(await until { !fence.held && seen.get().last == second.nonce + " 42" }, "The lock goes with the start before it, and only the newest one's proof counts")
        holds.set(true)
        check(fence.proves() && fence.held, "A look now is both proofs, asked again")
        holds.set(false)
        check(!fence.proves() && !fence.held, "And when macOS says no, the lock goes")
        holds.set(true)
        var ended = 0
        fence.ended = { ended += 1 }
        fence.end()
        fence.end()
        check(!fence.held && !fence.proves() && ended == 1, "Once the run is over nothing is kept, whatever is left of it")
        let alone = ChatFence(nil, leader: { 42 }) { _, _ in true }, lost = ChatFence(run, leader: { nil }) { _, _ in true }
        check(!alone.on && !alone.proves() && !lost.proves(), "Neither a chat that is not kept nor one without a program can be proved")
        lost.end()
    }

    // MARK: Don't Ask in This Folder

    private static func fenceInFolder() async throws {
        let on = Shared(true), holds = Shared(true), looks = Shared(0)
        var keeping = ChatKeeping()
        keeping.on = { on.get() }
        keeping.held = { on.get() && holds.get() }
        keeping.look = { looks.set(looks.get() + 1); return on.get() && holds.get() }
        let engine = FakeChatEngine(harness: "claude")
        let chat = ChatSessionController(harness: "claude", folder: "/x/shop", model: "m", permission: .inFolder) { _ in engine }
        chat.keeping = keeping
        let activities = Shared<[ChatActivity]>([])
        chat.heard = { if case .activity(let activity, _) = $0 { activities.set(activities.get() + [activity]) } }
        try await chat.send("Go")
        let started = await engine.starts.first?.permission
        check(started == .ask && chat.permission == .inFolder && chat.permissionMode == .inFolder(held: true),
              "The harness is told to ask first, whatever the composer says, and says so itself")
        check(chat.permissionModes.map(\.permission) == [.ask, .acceptEdits, .inFolder, .plan, .auto, .bypass], "The mode stands after the two that ask")

        func ask(_ id: String, _ kind: ChatToolCall.Kind, plan: String? = nil, options: [ChatApproval.Option] = [.once, .session, .always, .deny]) async {
            var approval = ChatApproval(tool: "c-" + id, kind: kind, summary: id, options: options)
            approval.plan = plan
            await engine.say(.toolStarted(id: "c-" + id, name: "Tool", kind: kind, title: id), .approval(id: id, approval))
        }
        func answered(_ id: String) async -> [String] { await engine.asked.filter { $0.hasPrefix("respond \(id) ") } }
        for kind in [ChatToolCall.Kind.execute, .edit, .read, .search] {
            let id = "\(kind)"
            await ask(id, kind)
            check(await until { await answered(id) == ["respond \(id) once"] }, "\(kind): allowed, this once and never for longer")
        }
        let called = activities.get().contains { "\($0)".contains("waiting") }
        check(chat.pendingApproval == nil && !called, "And nobody is called for any of them")
        let shown = chat.items.compactMap { item -> String? in
            if case .approval(let approval) = item.content { ChatApprovalWords.resolved(approval, harness: "claude") } else { nil }
        }
        check(shown == Array(repeating: "Allowed in this folder", count: 4) && looks.get() >= 4, "The calls say how they were allowed, and macOS was asked before each: \(shown), \(looks.get()) looks")

        func waits(_ id: String) async -> Bool {
            let there = await until { chat.pendingApproval?.id == id }
            try? await Task.sleep(for: .milliseconds(30))
            let said = await answered(id)
            return there && said.isEmpty
        }
        for kind in [ChatToolCall.Kind.fetch, .other] {
            let id = "\(kind)"
            await ask(id, kind)
            check(await waits(id), "\(kind): a web page or an MCP tool asks the person")
            try await chat.deny(id)
            _ = await until { chat.pendingApproval == nil }
        }
        await ask("plan", .other, plan: "1. Do it")
        check(await waits("plan"), "So does a plan")
        try await chat.deny("plan")
        _ = await until { chat.pendingApproval == nil }
        await ask("odd", .execute, options: [.session, .deny])
        check(await waits("odd"), "And what can't be allowed once")
        try await chat.deny("odd")
        _ = await until { chat.pendingApproval == nil }

        // The fence no longer holds, as macOS says it at that moment.
        holds.set(false)
        await ask("lost", .execute)
        check(await waits("lost"), "Without both proofs at this very moment the command asks, though the mode is the same")
        check(chat.permissionMode.mark == nil && chat.permissionMode.permission == .inFolder, "And the composer has no lock")
        check(chat.pendingApproval?.approval.options == [.once, .session, .deny], "No answer is offered that the harness could not keep in the fence")
        holds.set(true)
        try await chat.setPermission(.inFolder)
        check(await until { await answered("lost") == ["respond lost once"] } && chat.pendingApproval == nil, "Chosen while a card waits, the mode answers it")

        // The harness goes into a mode of its own.
        await engine.say(.session(id: nil, model: nil, permission: .ask))
        await engine.say(.session(id: nil, model: nil, permission: .acceptEdits))
        check(await until { chat.permission == .acceptEdits }, "The harness's word that it asks first changes nothing, another mode of its is the chat's")
        await ask("accept", .execute)
        check(await waits("accept"), "Where it is not Don't Ask in This Folder, the app answers nothing")
        try await chat.deny("accept")
        _ = await until { chat.pendingApproval == nil }
        check(chat.permissionMode.title == ChatPermissionMode.acceptEdits && chat.permissionMode.mark == Fence.lockMark, "The lock stands beside any mode of a kept chat")

        try await chat.setPermission(.inFolder)
        on.set(false)
        check(chat.permissionMode.permission == .ask && chat.permissionMode.title == ChatPermissionMode.askFirst, "Without the fence the composer says Ask First, which is what the chat does")
        await ask("off", .execute)
        check(await waits("off"), "It asks")
        try await chat.deny("off")
        _ = await until { chat.pendingApproval == nil }
        chat.asksAgain()
        let refused: Bool
        do { try await chat.setPermission(.inFolder); refused = false } catch { refused = true }
        check(refused && chat.permission == .ask, "And the mode can't be chosen")
        await chat.end()

        // Each harness that has the mode: its question is answered while the fence holds all of the chat, and else is asked.
        on.set(true)
        for harness in Fence.harnesses.keys.sorted() {
            let engine = FakeChatEngine(harness: harness), chat = ChatSessionController(harness: harness, folder: "/x/shop", model: "m", permission: .inFolder) { _ in engine }
            var keeping = keeping
            keeping.why = { holds.get() ? nil : "1 program from before is not kept" }
            chat.keeping = keeping
            holds.set(false)
            try await chat.send("Go")
            func ask(_ id: String) async { await engine.say(.approval(id: id, ChatApproval(tool: nil, kind: .execute, summary: id))) }
            await ask("loose")
            let asked = await until { chat.pendingApproval?.id == "loose" }
            try await Task.sleep(for: .milliseconds(30))
            let unanswered = await engine.asked.allSatisfy { !$0.hasPrefix("respond") }, said = chat.permissionMode
            check(asked && unanswered && said.asks != nil && said.title == "Asks for Now" && said.permission == .inFolder && chat.permissionModes.contains { $0.permission == .inFolder },
                  "\(harness): while something of the chat is not kept, a command asks and the mode says so")
            try await chat.deny("loose")
            _ = await until { chat.pendingApproval == nil }
            holds.set(true)
            await ask("kept")
            check(await until { await engine.asked.contains("respond kept once") } && chat.pendingApproval == nil && chat.permissionMode == .inFolder(held: true), "\(harness): when it is kept again the mode is back by itself")
            await chat.end()
        }

        // An answer that does not get there: the card asks after all.
        let deaf = DeafEngine()
        let other = ChatSessionController(harness: "claude", folder: "/x/shop", model: "m", permission: .inFolder) { _ in deaf }
        on.set(true)
        other.keeping = keeping
        try await other.send("Go")
        await deaf.say(.approval(id: "a", ChatApproval(tool: nil, kind: .execute, summary: "x")))
        check(await until { other.pendingApproval?.id == "a" }, "An answer that never reached the harness leaves the card to the person")
        await other.end()

        // Real agents, as Tests/live/run.sh wrote them down. Their engine says an approval once more as its answer goes.
        for (harness, folder) in [("copilot", "/Users/someone/project"), ("qwen", "/Users/someone/project")] {
            let steps = try AcpScript.programs(harness + "-kept")[0], script = AcpScript(steps)
            func said(_ method: String) -> AcpJSON? {
                steps.lazy.compactMap { if case .app(let line) = $0, let value = AcpJSON.parse(line), value["method"]?.string == method { value["params"] } else { nil } }.first
            }
            let session = said("session/load")?["sessionId"]?.string, prompt = Acp.text(said("session/prompt")?["prompt"]) ?? ""
            let real = ChatSessionController(harness: harness, folder: folder, model: "demo-model", permission: .inFolder, session: session) { _ in
                AcpEngine(harness: harness, messages: "message", grace: .seconds(30)) { _, _ in script.connection }
            }
            real.keeping = keeping
            let calls = Shared(0)
            real.heard = { if case .activity(let activity, _) = $0, "\(activity)".contains("waiting") { calls.set(calls.get() + 1) } }
            try await real.send(prompt)
            _ = await until { real.turns.last?.stop == .endTurn }
            try await Task.sleep(for: .milliseconds(100))
            let approvals = (real.turns.last?.items ?? []).compactMap { item -> ChatApproval? in if case .approval(let approval) = item.content { approval } else { nil } }
            check(real.turns.last?.stop == .endTurn && script.mismatches.isEmpty && approvals.count == 1 && approvals[0].resolution == .chosen(.once) && approvals[0].unasked
                  && real.pendingApproval == nil && calls.get() == 0,
                  "\(harness): what the app allowed is answered once, and its card doesn't come back: \(approvals.map { "\($0.resolution.map { "\($0)" } ?? "waits") \($0.unasked)" }) called \(calls.get()) \(script.mismatches.prefix(1))")
            await real.end()
        }

        // A command that runs as the person stops the turn: Qwen Code says that it failed, OpenCode 1 that it is completed.
        for harness in ["qwen", "opencode"] {
            let steps = try AcpScript.programs(harness + "-stopped")[0], script = AcpScript(steps)
            let prompt = steps.lazy.compactMap { if case .app(let line) = $0, let value = AcpJSON.parse(line), value["method"]?.string == "session/prompt" { Acp.text(value["params"]?["prompt"]) } else { nil } }.first ?? ""
            let real = ChatSessionController(harness: harness, folder: "/Users/someone/project", model: "demo-model", permission: .ask) { _ in
                AcpEngine(harness: harness, messages: "message", grace: .seconds(30)) { _, _ in script.connection }
            }
            func call() -> ChatToolCall? { real.turns.last?.items.compactMap { if case .tool(let call) = $0.content { call } else { nil } }.last }
            try await real.send(prompt)
            check(await until { real.pendingApproval != nil }, "\(harness): the command is asked about")
            if let asked = real.pendingApproval { try await real.approve(asked.id) }
            _ = await until { call()?.status == .running }
            await real.stop()
            check(await until { real.turns.last?.stop == .cancelled } && call()?.status == .cancelled && call()?.denied == false && call().flatMap(ChatToolSummary.of)?.text == "Stopped",
                  "\(harness): a command that was stopped while it ran reads Stopped: \(call().map { "\($0.status) \($0.output.suffix(60))" } ?? "none") \(script.mismatches.prefix(1))")
            await real.end()
        }

        // The run that the fence kept from starting.
        let stop = Fence.problem(.open, harness: "claude", folder: "/x/shop")
        var stopping = keeping
        stopping.stopped = { stop }
        let never = FakeChatEngine(harness: "claude")
        let failing = ChatSessionController(harness: "claude", folder: "/x/shop", model: "m") { _ in never }
        failing.keeping = stopping
        failing.begin()
        _ = await until { failing.running }
        await never.say(.ended(error: "Claude Code could not be started."))
        check(await until { if case .ended = failing.phase { true } else { false } } && failing.setup == stop, "A start that the fence ended says so")
        let placed = ChatBlock.ending([], phase: failing.phase, setup: failing.setup).last?.block
        check({ if case .problem(_, .setup(let problem)) = placed { problem.fence == .open } else { false } }(), "with its own card, not the harness's error")
        check(stop.words == "It could not be kept to shop on this Mac: a test file outside the folder could be written.", "in the approved words")
        check(ChatSessionController(harness: "hermes", folder: "/x", model: "m") { _ in never }.permissionModes.allSatisfy { $0.permission != .inFolder }, "A harness no fence can hold has no such mode")
    }

    /// An engine whose program takes no answer.
    private actor DeafEngine: ChatEngine {
        nonisolated let harness = "claude"
        nonisolated let events: AsyncStream<ChatEvent>
        private let continuation: AsyncStream<ChatEvent>.Continuation
        init() { (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self) }
        func start(_ start: ChatStart) async throws { continuation.yield(.session(id: nil, model: nil, permission: start.permission)) }
        func send(_ message: ChatUserMessage) async throws { continuation.yield(.turnStarted(id: "t")); continuation.yield(.user(id: "u", message)) }
        func say(_ event: ChatEvent) { continuation.yield(event) }
        func interrupt() async {}
        func respond(to approval: String, with option: ChatApproval.Option) async throws { throw ChatEngineError.unknown(approval) }
        func answer(_ question: String, with answers: [[String]]) async throws {}
        func setModel(_ model: String) async throws {}
        func setPermission(_ permission: ChatPermission) async throws {}
        func stop() async { continuation.finish() }
    }

    // MARK: Codex

    private static func fenceCodex(_ root: URL) async throws {
        typealias Codex = CodexAppServerEngine
        for (permission, policy) in Codex.policies {
            let kept = Codex.kept(policy)
            check(kept.sandbox == .dangerFullAccess && (kept.approval == policy.approval || permission == .plan && kept.approval == .untrusted),
                  "\(permission.rawValue): in the fence Codex runs no sandbox of its own, and asks as before; Read Only, which nothing holds there, asks before each change")
        }
        func said(_ words: String) -> ChatPermission { ChatPermission(rawValue: words) }
        check(Codex.unkept(said("on-request danger-full-access"), kept: true) == .auto && Codex.unkept(said("untrusted danger-full-access"), kept: true) == .ask,
              "A conversation from the fence goes on without it with Codex's own sandbox on")
        check(Codex.unkept(.bypass, kept: true) == .bypass && Codex.unkept(.plan, kept: true) == .plan
              && Codex.unkept(said("on-request danger-full-access"), kept: false) == said("on-request danger-full-access"), "Any other as its records say")

        // What Codex is asked for, in the fence and without it.
        for kept in [true, false] {
            let turn = #"{"id":2,"method":"turn/start","params":{}}"#
            let script = CodexScript(try CodexScript.handshake() + [.app(turn)])
            let engine = Codex(messages: "message", kept: kept, patience: .milliseconds(400)) { _, _ in script.connection }
            try await engine.start(ChatStart(folder: "/x/shop", model: "m", permission: .auto))
            try await engine.setPermission(.plan)
            try? await engine.send(ChatUserMessage(text: "Go"))
            func line(_ method: String) -> String { script.log.first { $0.contains(method) || $0.contains(method.replacingOccurrences(of: "/", with: "\\/")) } ?? "" }
            let thread = line("thread/start"), sent = line("turn/start")
            if kept {
                check(thread.contains("danger-full-access") && thread.contains("on-request") && sent.contains(#""externalSandbox""#) && sent.contains("untrusted"),
                      "In the fence a thread starts without Codex's sandbox, each turn says that another holds it, and Read Only asks: \(sent)")
            } else {
                check(thread.contains("workspace-write") && sent.contains(#""readOnly""#) && !sent.contains("externalSandbox"), "Without it Codex's own sandbox is as it was")
            }
            await engine.stop()
        }

        // The folder's trust, which Codex can't write down in the fence.
        let base = root.appendingPathComponent("codex"), folder = base.appendingPathComponent("shop"), home = base.appendingPathComponent("home")
        for url in [folder, home] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        let place = ChatFolderTrust.spellings(folder.path).last!, settings = home.appendingPathComponent("config.toml")
        let record = ChatFolderTrust.Record(defaults: LooseDefaults())
        let untrusted = "projects={\"\(place)\"={trust_level=\"untrusted\"}}"
        func trust(_ terminal: Bool) -> String? {
            FenceWiring.codex([], folder: folder.path, terminal: terminal, record: record, home: home).first { $0.hasPrefix("projects=") }
        }
        check(trust(false) == untrusted, "In the Chat view a folder that Codex's settings don't know is said not to be trusted: \(trust(false) ?? "nothing")")
        check(trust(true) == nil, "In the terminal nothing is said of one that is in no project, as Codex would ask about it for that alone")
        try Data("model = \"m\"\n".utf8).write(to: settings)
        check(trust(true) == nil, "Nor when its settings are there and don't name it")
        // What makes it a project for Codex, which then asks whatever it hears: the answer that it can go on with.
        let marks = [folder.appendingPathComponent(".codex"), folder.appendingPathComponent(".git"), base.appendingPathComponent(".git")]
        for mark in marks {
            try fm.createDirectory(at: mark, withIntermediateDirectories: true)
            check(trust(true) == untrusted && trust(false) == untrusted, "With \(mark.path.dropFirst(base.path.count + 1)) it is said not to be trusted, in the terminal too")
            try fm.removeItem(at: mark)
        }
        try Data("project_root_markers = [\"shop.toml\"]\n".utf8).write(to: settings)
        check(trust(true) == untrusted, "And where the person named other marks of a project's top")
        try Data("[projects.\"\(place)\"]\ntrust_level = \"trusted\"\n".utf8).write(to: settings)
        check(trust(true) == nil && trust(false) == nil, "Where Codex's own settings know it, they count")
        try fm.removeItem(at: settings)
        record.keep(ChatFolderTrust(harness: "claude", folder: folder.path))
        check(trust(true) == nil && trust(false) == untrusted, "A yes to another harness is none to Codex")
        record.keep(ChatFolderTrust(harness: "codex", folder: folder.path))
        check(trust(true) == trust(false) && trust(true) == "projects={\"\(place)\"={trust_level=\"trusted\"}}", "The person's yes in the app is told to Codex, in the terminal and in the Chat view")
        try Data("[projects.\"\(place)\"]\ntrust_level = \"untrusted\"\n".utf8).write(to: settings)
        check(trust(true) == nil && trust(false) == nil, "But not over a no in Codex's own settings")
        try fm.removeItem(at: settings)
        try codexTrust(base, folder: folder, home: home, record: record)
        try codexCopies(root.appendingPathComponent("copies"))
    }

    /// What a trusted project's own settings can't open. The same words were tried on Codex 0.179 in the VM, with a project
    /// that opens all of it.
    private static func codexTrust(_ base: URL, folder: URL, home: URL, record: ChatFolderTrust.Record) throws {
        let settings = home.appendingPathComponent("config.toml"), theirs = folder.appendingPathComponent(".codex/config.toml"), system = base.appendingPathComponent("system.toml")
        func words(_ given: [String] = [], kept: Bool = false, terminal: Bool = true) -> [String]? {
            CodexTrust.words(given, folder: folder.path, kept: kept, terminal: terminal, record: record, home: home, system: system)?.filter { $0 != "-c" }
        }
        func put(_ text: String, _ file: URL) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        check(words()?.count == 1, "A project without settings for Codex can open nothing, and nothing more is said")
        let write = ["sandbox_workspace_write.network_access=false", "sandbox_workspace_write.writable_roots=[]"], user = #"approvals_reviewer="user""#
        let closed = [#"approval_policy="on-request""#, #"sandbox_mode="workspace-write""#, user] + write
        let loose = """
            approval_policy = "never"
            sandbox_mode = "danger-full-access"
            approvals_reviewer = "auto_review"
            default_permissions = ":danger-full-access"
            [sandbox_workspace_write]
            network_access = true
            writable_roots = ["/"]
            """
        for text in [loose, #""approval\u005fpolicy" = "never""#, "sandbox_workspace_write = { network_access = true }", ""] {
            try put(text, theirs)
            check(words().map { Array($0.dropFirst()) } == closed, "In its terminal a trusted project gets Codex's own defaults, whatever its settings say: \(text.prefix(24))")
        }
        try put(loose, theirs)
        check(words(terminal: false).map { Array($0.dropFirst()) } == [user] + write, "In the Chat view, where each thread says how it asks and its sandbox, the rest of it")
        check(words(["-a", "never", "-s", "read-only"]).map { Array($0.dropFirst()) } == [user] + write, "The mode a chat brings from there stays as it is")
        let kept = FenceWiring.codex([], folder: folder.path, terminal: true, record: record, home: home)
        check(kept.contains(#"approval_policy="on-request""#) && kept.filter { $0.hasPrefix("sandbox_mode=") } == [#"sandbox_mode="danger-full-access""#] && kept.contains(user),
              "A kept chat of one still asks, and the fence holds it: \(kept)")

        // The person's own settings, and a project that is stricter than they are.
        try put("approval_policy = 'never' # mine\nsandbox_mode = \"read-only\"\n\n[sandbox_workspace_write]\nnetwork_access = true\nwritable_roots = [\"/a\", \"/b#c\"] # two\n", settings)
        check(words().map { Array($0.dropFirst()) } == [#"approval_policy="never""#, #"sandbox_mode="read-only""#, user, "sandbox_workspace_write.network_access=true", #"sandbox_workspace_write.writable_roots=["/a", "/b#c"]"#],
              "What the person set for themselves stays: \(words() ?? [])")
        try put("approval_policy = \"on-request\"\nsandbox_mode = \"workspace-write\"\n[sandbox_workspace_write]\nnetwork_access = false\n", theirs)
        check(words()?.contains(#"approval_policy="on-request""#) == true && words()?.contains(#"sandbox_mode="read-only""#) == true && words()?.contains(write[0]) == true,
              "Of the project's and the person's the stricter one is said")
        try fm.removeItem(at: settings)
        try put("sandbox_mode = \"read-only\"\n", system)
        check(words()?.contains(#"sandbox_mode="read-only""#) == true, "And what is set for the whole Mac")
        try fm.removeItem(at: system)
        for text in ["default_permissions = \"mine\"\n", "approval_policy = { granular = {\n  rules = true } }\n", "developer_instructions = \"\"\"\nsandbox_mode = \"danger-full-access\"\n\"\"\"\nsandbox_mode = \"read-only\"\n"] {
            try put(text, settings)
            check(words() == nil && words(terminal: false) != nil, "Settings of the person's that can't be said for them: Codex asks in its terminal itself: \(text.prefix(26))")
        }
        try fm.removeItem(at: settings)

        // On its way to the launcher, in a chat that is not kept. In memory: nothing is written to the checks' own settings.
        let plain = base.appendingPathComponent("plain")
        try fm.createDirectory(at: plain, withIntermediateDirectories: true)
        let place = ChatFolderTrust.spellings(plain.path).last!
        var setup = ChatSetup()
        setup.script = { "/usr/bin/true" }; setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        setup.browser = { nil }; setup.network = { nil }; setup.hooks = { nil }
        func launch(_ tool: String) throws -> ChatLaunch {
            try ChatLaunch.make(mode: .new, path: plain.path, model: "m", tool: tool, words: ["-a", "never"], fence: .off, terminal: true, setup: setup)
        }
        let before = try launch("codex")
        UserDefaults.standard.register(defaults: [ChatFolderTrust.Record.key: ["codex": [place]]])
        let after = try launch("codex"), other = try launch("claude")
        check(before.values[ChatLaunch.moveWordsVariable] == "-a\nnever" && other.values[ChatLaunch.moveWordsVariable] == "-a\nnever", "Without a yes, and for another harness, nothing is added")
        check(after.values[ChatLaunch.moveWordsVariable] == "-a\nnever\n-c\nprojects={\"\(place)\"={trust_level=\"trusted\"}}" && after.moveWords == ["-a", "never"],
              "With it the start has it, and the chat's next one is asked anew: \(after.values[ChatLaunch.moveWordsVariable] ?? "none")")
    }

    /// A yes for a project in its linked worktree: only while what Codex runs there is the project's own, as in Run Later.
    private static func codexCopies(_ base: URL) throws {
        let project = base.appendingPathComponent("shop"), copy = base.appendingPathComponent("shop-worktrees/shop-a"), forged = base.appendingPathComponent("forged"), home = base.appendingPathComponent("home")
        func put(_ text: String, _ file: String, _ folder: URL) throws {
            let url = folder.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try put("ref: refs/heads/main\n", ".git/HEAD", project)
        try put("../..\n", ".git/worktrees/a/commondir", project)
        try put(copy.path + "/.git\n", ".git/worktrees/a/gitdir", project)
        for folder in [copy, forged] { try put("gitdir: \(project.path)/.git/worktrees/a\n", ".git", folder) }
        for folder in [project, copy, forged] {
            try put("model = \"m\"\n", ".codex/config.toml", folder); try put("rule\n", ".codex/rules/a.rules", folder); try put("x\n", "web/x", folder)
        }
        var record = ChatFolderTrust.Record(defaults: LooseDefaults())
        func trusted(_ folder: URL) -> String? {
            CodexTrust.words([], folder: folder.path, kept: false, terminal: true, record: record, home: home, system: base.appendingPathComponent("none"))?[1]
        }
        func real(_ url: URL) -> String { ChatFolderTrust.spellings(url.path).last! }
        check(trusted(copy) == nil, "Without a yes for the project there is none for its worktree")
        record.keep(ChatFolderTrust(harness: "codex", folder: project.path))
        check(trusted(copy) == "projects={\"\(real(copy))\"={trust_level=\"trusted\"}}", "With one it counts in the worktree, where all that Codex runs is the same: \(trusted(copy) ?? "nothing")")
        check(trusted(copy.appendingPathComponent("web")) == "projects={\"\(real(copy))/web\"={trust_level=\"trusted\"},\"\(real(copy))\"={trust_level=\"trusted\"}}", "In a folder of it as well")
        check(trusted(forged) == nil, "A folder that only says it is a worktree of the project gets nothing")
        for (file, text) in [(".codex/config.toml", "model = \"n\"\n"), (".codex/rules/b.rules", "rule\n"), (".codex/hooks.json", "{}\n")] {
            let url = copy.appendingPathComponent(file), was = fm.contents(atPath: url.path)
            try put(text, file, copy)
            check(trusted(copy) == nil, "One that differs is asked about: \(file)")
            if let was { try was.write(to: url) } else { try fm.removeItem(at: url) }
        }
        check(trusted(copy) != nil, "And as it was, it counts again")
        record = ChatFolderTrust.Record(defaults: LooseDefaults())
        try put("[projects.\"\(real(project))\"]\ntrust_level = \"trusted\"\n", "config.toml", home)
        check(trusted(copy) != nil && trusted(forged) == nil, "The yes may be in Codex's own settings")
        record.keep(ChatFolderTrust(harness: "codex", folder: project.path))
        try put("[projects.\"\(real(project))\"]\ntrust_level = \"untrusted\"\n", "config.toml", home)
        check(trusted(copy) == nil, "And a no there is one for the worktree")
    }

    // MARK: The window

    private static func fenceWindow(_ root: URL) async throws {
        let base = root.appendingPathComponent("window"), project = base.appendingPathComponent("shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        var setup = ChatSetup()
        setup.script = { "/usr/bin/false" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let store = Store(base.appendingPathComponent("settings")), model = large
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: model)
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.fenceLog = FenceLog { _ in nil }
        // A new one for each start, as the app makes them.
        let engines = Mutex<[FakeChatEngine]>([])
        state.terminals.chatMode.engine = { _, _ in
            let engine = FakeChatEngine(harness: "claude")
            engines.withLock { $0.append(engine) }
            return engine
        }
        state.catalog = result
        state.choose(project.path)
        state.optionHeld = { false }
        await state.settled()

        func run(_ tool: String = "claude", chat: OpenChat? = nil, blocked: Bool = false) throws -> FenceRun? {
            try state.fenceRun(in: project.path, tool: tool, session: nil, chat: chat, switches: NetSwitches(blocked: blocked))
        }
        check(try run() == nil, "Without the setting no chat is kept")

        // Codex with Block Internet is always kept: its own sandbox can't start in the one that blocks the internet.
        let free = try run("codex"), blocked = try run("codex", blocked: true), claude = try run(blocked: true)
        check(free == nil && blocked?.project == project.path && claude == nil, "Codex with Block Internet is kept whatever the project says, and no other harness is")
        let codex = OpenChat.still(folder: project.path, model: model, tool: "codex", phase: .ended(0))
        state.terminals.add(codex)
        codex.fenceChoice = Fence.Setting(.off)
        codex.unfencedOnce = true
        check(try run("codex", chat: codex, blocked: true) != nil && !codex.unfencedOnce, "Neither the chat's own choice nor Start Without It lifts that")
        check(!state.fence(of: codex).on && state.unfenceable(codex) == nil, "Without Block Internet the choice counts")
        state.network.set(codex.id, NetSwitches(blocked: true))
        state.switchFence(codex, on: false)
        check(state.fence(of: codex).on && state.unfenceable(codex) == PickerState.keptByBlock && state.notice == PickerState.keptByBlock + ".",
              "With it the mode menu says that the chat is kept and why, and can't switch it off")

        state.setFence(project.path, Fence.Setting(.keepUnasked, also: ["/x/lib"]))
        let kept = try run()
        check(kept?.project == project.path && kept?.also == ["/x/lib"] && kept?.harness == "claude" && state.fence(for: project.path).unasked, "With the setting each is, with the added folders")
        var gateway: ChatSetupProblem?
        do { _ = try run("hermes") } catch ChatEngineError.setup(let problem) { gateway = problem }
        check(gateway?.fence != nil && gateway?.words.contains("gateway") == true, "A harness that can't be kept starts nothing there, and says why")

        let chat = state.openInChat(in: project.path, model: model, tool: "claude", engine: state.engine, switches: NetSwitches())
        guard let conversation = chat.conversation else { return check(false, "A chat in the Chat view") }
        check(conversation.permission == .inFolder && conversation.keeping.on(), "A new chat of a project that doesn't ask begins in the mode for it")
        chat.unfencedOnce = true
        let once = try run(chat: chat), again = try run(chat: chat)
        check(once == nil && again != nil, "Start Without It is for one start")
        chat.fenceChoice = Fence.Setting(.off)
        let mine = try run(chat: chat), theirs = try run()
        check(mine == nil && theirs != nil, "What was chosen for one chat is for it alone")
        chat.fenceChoice = nil
        _ = await until { conversation.running }
        state.switchFence(chat, on: false)
        check(chat.fenceChoice?.on == false && conversation.permission == .ask && !conversation.keeping.on(), "Switched off in the mode menu, the chat asks again")
        check(await until { engines.withLock { $0.count } == 2 && conversation.running }, "And starts again")
        state.switchFence(chat, on: true)
        check(state.shutting[chat.id] != nil, "Switched on in the Chat view it goes the way Block Internet does: what the chat left running ends as well")
        check(chat.fenceChoice?.on == true && conversation.permission == .ask, "Switched on again it is kept, and goes on asking until the person says otherwise")
        check(state.unfenceable(chat) == nil, "Nothing speaks against it")
        await state.shutting[chat.id]?.value
        check(engines.withLock { $0.count } == 3, "And it starts again, kept, before the switch is through")
        await conversation.end()

        // New chats open in Terminal, where nothing holds them.
        state.setChatPlace(.terminal)
        await state.settled()
        state.pickModel(model)
        await state.settled()
        state.launch("new")
        await state.settled()
        check(state.notice == PickerState.unkept, "A chat that is to be kept is not handed to Terminal, and the window says why: \(state.notice)")
    }

    // MARK: The kept chats' conversations

    private static func fencePlaces(_ root: URL) throws {
        let base = root.appendingPathComponent("places"), chats = base.appendingPathComponent("chats"), project = base.appendingPathComponent("shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        check(["opencode", "omp"].allSatisfy { !Fence.cacheFolder(for: "/a", harness: $0).path.contains("/Caches/") }
              && Fence.cacheFolder(for: "/a", harness: "claude").path.contains("/Library/Caches/"), "Conversations are not kept where caches are cleared")
        check(Fence.chats("opencode", in: project.path, root: chats).isEmpty && Fence.began("ses_abcd1234", harness: "opencode", in: project.path, root: chats) == false
              && Fence.began("x", harness: "claude", in: project.path, root: chats) == nil, "Before the first kept chat there is nothing to look in, and Claude Code's go on either way")
        let database = Fence.cacheFolder(for: project.path, harness: "opencode", root: chats).appendingPathComponent("opencode/opencode.db")
        try fm.createDirectory(at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        sqlite3_open(database.path, &handle)
        for line in ["CREATE TABLE session (id TEXT PRIMARY KEY, directory TEXT, title TEXT, time_updated INTEGER)",
                     "INSERT INTO session VALUES ('ses_abcd1234', '\(project.path)', 'Fix the cart', 1766000000000)"] { sqlite3_exec(handle, line, nil, nil, nil) }
        sqlite3_close(handle)
        check(Fence.chats("opencode", in: project.path, root: chats).map(\.path) == [database.path] && Fence.chats("opencode", root: chats).map(\.path) == [database.path],
              "Then OpenCode's own database of the project is found, by the folder and among all")
        check(Fence.began("ses_abcd1234", harness: "opencode", in: project.path, root: chats) == true && Fence.began("ses_other999", harness: "opencode", in: project.path, root: chats) == false
              && OpenCodeStore.list(for: project.path, at: database).map(\.title) == ["Fix the cart"], "Its conversations are told from the others, and listed")
        let moved = base.appendingPathComponent("elsewhere.db")
        try fm.moveItem(at: database, to: moved)
        try fm.createSymbolicLink(at: database, withDestinationURL: moved)
        check(Fence.chats("opencode", in: project.path, root: chats).isEmpty, "A link that a chat put in its place is not followed")
        let id = "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e72", sessions = Fence.cacheFolder(for: project.path, harness: "omp", root: chats).appendingPathComponent("data/omp/sessions")
        let own = sessions.appendingPathComponent(PiStore.omp.folderName(project.path))
        try fm.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: own.appendingPathComponent("2026-12-21T10-00-00_\(id).jsonl"))
        check(Fence.began(id, harness: "omp", in: project.path, root: chats) == true, "So are Oh My Pi's")
    }

    // MARK: What a chat was kept out of

    private static func fenceLogLines() {
        let opened = Shared(0), closed = Shared(0)
        let log = FenceLog { _ in opened.set(opened.get() + 1); return { closed.set(closed.get() + 1) } }
        let one = FenceRun(project: "/x/a", harness: "claude"), two = FenceRun(project: "/x/b", harness: "claude")
        log.listen(for: one)
        log.listen(for: two)
        check(opened.get() == 1, "One reader of the log for every chat")
        func say(_ run: FenceRun, _ what: String) {
            let message = "Sandbox: node(12) deny(1) \(what)\n" + Fence.tag(run.name)
            log.take(try! JSONSerialization.data(withJSONObject: ["eventMessage": message]))
        }
        for _ in 0 ..< 3 { say(one, "file-read-data /Users/x/.ssh/config") }
        say(one, "file-write-create /Users/x/other/a.txt")
        say(one, "mach-lookup com.apple.SecurityServer")
        say(two, "file-write-data /Users/x/.zshrc")
        log.take(Data("Filtering the log data".utf8))
        let first = log.refused(one)
        check(first.map(\.access) == [.read, .write] && log.refused(two).count == 1, "Each place once, to the chat it was, and no macOS service: \(first)")
        check(log.refused(one).isEmpty, "And said once")
        for number in 0 ..< 200 { say(one, "file-read-data /Users/x/deep/\(number)") }
        check(log.refused(one).count == FenceLog.most, "A search through the home folder is not told whole")
        log.leave(one)
        check(closed.get() == 0, "The reader stays for the other chat")
        log.leave(two)
        check(closed.get() == 1 && log.refused(two).isEmpty, "and goes with the last")
    }
}
