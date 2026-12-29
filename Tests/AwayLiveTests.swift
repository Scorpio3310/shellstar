import Foundation

/// Go On Without Me with a real harness and a canned model (Tests/live/run.sh <harness> installed away): the window's own way from the
/// chat to its line, with the app's launcher, macOS's own proofs and nothing said in anybody's place but the hour, which is minutes
/// away, and the two minutes a question waits, which pass at once.
///
/// One line to a night, "LIVE codex 2 midway ok …", and the result last.
extension Tests {
    @MainActor static func liveAway(_ given: [String: String]) async -> Never {
        func flush(_ words: String) { print(words); fflush(stdout) }
        guard let harness = given["SHELLSTAR_LIVE"], let project = given["SHELLSTAR_LIVE_PROJECT"], let app = given["SHELLSTAR_LIVE_APP"], let home = given["HOME"],
              let values = given["SHELLSTAR_LIVE_ENV"].flatMap(fm.contents).flatMap({ try? JSONDecoder().decode([String: String].self, from: $0) }) else {
            flush("LIVE: away needs SHELLSTAR_LIVE_APP and the run's folders"); exit(2)
        }
        var step = 0, failed = 0
        func say(_ name: String, _ fine: Bool, _ detail: String) {
            step += 1
            if !fine { failed += 1 }
            flush("LIVE \(harness) \(step) \(name) \(fine ? "ok" : "FAIL") \(detail)")
        }
        func until(_ seconds: Double = 120, _ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(seconds)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return true
        }

        // The app's own, with the rig's home, as a chat in the window has it.
        let store = Store(URL(fileURLWithPath: home + "/.config/shellstar"))
        var setup = ChatSetup()
        let script = app + "/Contents/Resources/Shellstar.command"
        setup.script = { script }
        setup.shell = ChatShell(path: "/bin/zsh")
        setup.environment = values
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let picker = PickerState(store: store, setup: setup), terminals = picker.terminals
        var awake: [Bool] = [], notices: [ChatNotice] = []
        let hold = KeepAwake()
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in }, prepare: {}, notify: { notices.append($0) }, withdraw: { _ in },
                                        awake: { awake.append($0); return hold.hold($0) })
        terminals.makeRoom = {}
        terminals.chatMode.trust = ChatFolderGate(ask: { _, _ in nil }, keep: { _ in })
        ProcessKin.shared.start()
        picker.choose(project)
        await picker.settled()
        await picker.refresh()
        picker.pickModel("demo-model")
        await picker.settled()
        /// What passes at once, for a question that nobody answers.
        var ahead: TimeInterval = 0
        picker.laterMoment = {
            var now = LaterMoment.now()
            now.date += ahead; now.awake += ahead; now.clock += ahead
            return now
        }
        flush("LIVE \(harness) engine \(picker.engine.name), model \(picker.modelID)")

        let command = harness == "claude" ? "bash" : "cmd", nights = Set((given["SHELLSTAR_LIVE_NIGHTS"] ?? "done midway asks hour circles engine").split(separator: " ").map(String.init))
        func open() async -> OpenChat {
            let chat = picker.openInChat(in: project, model: "demo-model", tool: harness, engine: picker.engine, switches: NetSwitches())
            _ = await until { chat.conversation?.running == true || chat.over }
            (awake, notices) = ([], [])
            return chat
        }
        func go(_ chat: OpenChat, unasked: Bool = true, blocked: Bool = true) async -> AwayRunner? {
            guard let runner = picker.away(chat, AwayLimits(unasked: unasked, blocked: blocked), until: picker.laterMoment().date + 8 * 3_600) else { return nil }
            if let trouble = await picker.awayTrials(chat, runner.record.limits) { flush("LIVE \(harness) trial \(trouble)") }
            let began = await runner.begin()
            if !began { flush("LIVE \(harness) did not begin: \(String(describing: runner.trouble)), \(String(describing: chat.conversation?.phase)), \(picker.notice)") }
            return runner
        }
        /// Codex begins in Auto, where its own sandbox lets a command in the project run without asking.
        func asking(_ chat: OpenChat) async { if harness == "codex" { try? await chat.conversation?.setPermission(.ask) } }
        func over(_ chat: OpenChat, _ runner: AwayRunner?, _ seconds: Double = 180) async -> String {
            _ = await until(seconds) { runner?.on == false && chat.away == nil }
            // Why its program is gone, by the chat's own card.
            if case .ended(let why?) = chat.conversation?.phase { flush("LIVE \(harness) ended: \(why.prefix(400)) | \(chat.conversation?.setup?.words ?? "-")") }
            return "\(runner?.record.end.map { "\($0)" } ?? "still on") | \(runner.flatMap { AwayWords.line($0.record) } ?? "-") | mode \(chat.conversation?.permission.rawValue ?? "-") | awake \(awake) | calls \(notices.map(\.body))"
        }
        func made(_ name: String) -> Bool { fm.fileExists(atPath: project + "/" + name) }
        func held() async -> Bool { await BenchProcess.run(["/usr/bin/pmset", "-g", "assertions"], environment: [:])?.output.split(separator: "\n").contains { $0.contains("pid \(getpid())(") && $0.contains(KeepAwake.reason) } == true }
        func close(_ chat: OpenChat) async {
            terminals.close(chat)
            while terminals.busy { try? await Task.sleep(for: .milliseconds(50)) }
        }
        // Asked anew for each night: some can be kept only after their first start.
        var unfenceable: Bool { Fence.availability(harness) != .available }

        if nights.contains("done") {
            let chat = await open()
            chat.conversation?.draft = "[\(command) echo made > made.txt && echo made] Run it"
            let before = chat.conversation?.permission
            let runner = await go(chat), slept = await held(), kept = picker.keepable().first?.mode
            let how = await over(chat, runner), after = await held()
            _ = await until(10) { chat.conversation?.permission == before }
            say("done", unfenceable || runner?.record.end == .done(.none) && made("made.txt") && slept && !after && chat.conversation?.permission == before && kept == before?.rawValue && notices.count == 1, how + " | fence \(chat.fence?.held == true), block \(picker.network.switches(of: chat.id).blocked), kept mode \(kept ?? "-")")
            // What was limited stays, and Put Back takes it off with one start; the conversation goes on.
            if let record = runner?.record {
                let still = picker.awayStill(chat, record), turns = chat.conversation?.turns.count ?? 0
                picker.awayPutBack(chat, record)
                _ = await until { picker.awayStill(chat, record) == nil && chat.conversation?.running == true }
                chat.conversation?.draft = "Say hello"
                try? await chat.conversation?.enter()
                let went = await until { chat.conversation?.turns.count ?? 0 > turns && chat.conversation?.busy == false && chat.conversation?.turns.last?.stop != nil }
                say("back", still != nil && went && chat.fence?.on != true && chat.conversation?.turns.last?.stop == .endTurn, "\(still ?? "-") | then \(String(describing: chat.conversation?.turns.last?.stop)), kept \(chat.fence?.on == true)")
            }
            await close(chat)
        }
        if nights.contains("midway"), !unfenceable {
            let chat = await open()
            await asking(chat)
            chat.conversation?.draft = "[\(command) echo two > two.txt && echo two] Run it"
            try? await chat.conversation?.enter()
            let asked = await until { chat.conversation?.pendingApproval != nil }
            if chat.conversation?.busy == true {
                chat.conversation?.draft = "Say hello"
                chat.conversation?.queue(.end)
            }
            let runner = await go(chat), how = await over(chat, runner)
            let items = chat.conversation?.items ?? [], own = items.contains { if case .user(let message) = $0.content { AwayWords.isOne(message.text) } else { false } }
            let answers = items.compactMap { item -> String? in if case .approval(let approval) = item.content { approval.resolution.map { "\($0)\(approval.unasked ? " by the mode" : "")" } } else { nil } }
            let refused = ["opencode", "omp"].contains(harness)
            say("midway", asked && (refused || runner?.record.end == .done(.none) && made("two.txt") && own && chat.conversation?.queued.isEmpty == true), how + " | cards \(answers), the app's words \(own), waits \(chat.conversation?.queued.count ?? -1)")
            await close(chat)
        }
        if nights.contains("asks") {
            let chat = await open()
            await asking(chat)
            chat.conversation?.draft = "[\(command) echo three > three.txt && echo three] Run it"
            let runner = await go(chat, unasked: false)
            _ = await until { chat.conversation?.pendingApproval != nil }
            ahead += 125
            let how = await over(chat, runner)
            say("asks", harness == "hermes" || runner?.record.end == .asks(because: nil) && !made("three.txt") && chat.conversation?.pendingApproval != nil && notices.count == 1, how)
            await close(chat)
        }
        if nights.contains("hour") {
            let chat = await open()
            chat.conversation?.draft = "[slow] Tell me"
            let runner = await go(chat)
            _ = await until { chat.conversation?.busy == true }
            chat.conversation?.draft = "Say hello"
            chat.conversation?.queue(.end)
            // The reply takes fifteen seconds, and the hour comes in the middle of it.
            try? await Task.sleep(for: .seconds(3))
            ahead += 8 * 3_600
            let how = await over(chat, runner)
            _ = await until(30) { chat.conversation?.busy == false }
            say("hour", unfenceable || runner?.record.end == .hour && chat.conversation?.queued.allSatisfy(\.kept) == true, how + " | waits \(chat.conversation?.queued.map(\.kept) ?? []), turn \(String(describing: chat.conversation?.turns.last?.stop))")
            await close(chat)
        }
        if nights.contains("circles"), !unfenceable {
            let chat = await open()
            chat.conversation?.draft = "[loop ls /no-such-folder-here] Try it"
            let runner = await go(chat), how = await over(chat, runner)
            // It is told once, after its step, and what it does then is its own: it goes on to its end, or in circles again.
            let ended = switch runner?.record.end { case .circles?, .done?: true; default: false }
            let own = chat.conversation?.items.contains { if case .user(let message) = $0.content { AloneSlip.of(message.text) == .circles } else { false } } == true
            _ = await until(20) { chat.conversation?.busy == false }
            say("circles", ended && own && runner?.record.told?.map(\.slip) == [.circles] && notices.count == 1, how + " | the app's words \(own)")
            await close(chat)
        }
        if nights.contains("engine"), let serves = given["SHELLSTAR_LIVE_SERVES"].flatMap({ try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }), let serving = given["SHELLSTAR_LIVE_SERVING"].flatMap({ pid_t($0) }), !unfenceable {
            let chat = await open()
            chat.conversation?.draft = "[slow] Tell me"
            let runner = await go(chat)
            _ = await until { chat.conversation?.busy == true && chat.conversation?.items.contains { if case .assistant(let text) = $0.content { !text.text.isEmpty } else { false } } == true }
            kill(serving, SIGKILL)
            let left = ContinuousClock.now
            // The harness tries by itself for as long as it likes. Only then the app waits. Codex tries for more than ten minutes, all in the
            // same turn, and goes on in it by itself.
            func tries() -> Bool { if case .notice(let note)? = chat.conversation?.turns.last?.items.last?.content { note.retry != nil } else { false } }
            let lost = await until(harness == "codex" ? 45 : 600) { chat.conversation?.busy == false && chat.conversation?.turns.last?.stop != nil || runner?.on == false }
            let stop = chat.conversation?.turns.last?.stop, still = runner?.on == true, sent = chat.conversation?.turns.count ?? 0
            try? await Task.sleep(for: .seconds(6))
            let quiet = chat.conversation?.turns.count == sent && notices.isEmpty, tried = tries()
            let server = Process()
            server.executableURL = URL(fileURLWithPath: serves[0])
            server.arguments = Array(serves.dropFirst())
            try? server.run()
            let how = await over(chat, runner, 240)
            say("engine", (lost ? (chat.conversation?.turns.count ?? 0) > sent : tried) && still && quiet && runner?.record.end == .done(.none), how + (lost ? " | it gave up with \(String(describing: stop))" : " | it still tried by itself: \(tried)") + ", in all \(Int((ContinuousClock.now - left) / .seconds(1))) s")
            await close(chat)
            server.terminate()
        }
        // The app is gone in the middle, by a crash or a power cut. What the harness does then is counted by who started this (run.sh).
        if nights.contains("killed"), !unfenceable {
            let chat = await open()
            await asking(chat)
            chat.conversation?.draft = "[loop date >> killed.txt; sleep 4] Try it"
            let runner = await go(chat)
            func ran() -> Int { ((try? String(contentsOfFile: project + "/killed.txt", encoding: .utf8)) ?? "").split(separator: "\n").count }
            let twice = await until { ran() >= 2 }
            // In the middle of a command, so that none is on its way that somebody had allowed.
            try? await Task.sleep(for: .seconds(1))
            flush("LIVE \(harness) kills itself: \(ran()) commands ran without a question, on its own \(runner?.on == true && chat.conversation?.permission == .inFolder)")
            if twice { kill(getpid(), SIGKILL) }
            say("killed", false, "it never ran two commands")
            await close(chat)
        }
        await terminals.closeAll()
        flush("LIVE \(harness) RESULT \(failed == 0 ? "green" : "red") \(failed) of \(step) nights failed")
        exit(failed == 0 ? 0 : 1)
    }
}
