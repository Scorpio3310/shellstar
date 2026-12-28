import Foundation

// When a step's time begins, and how one ends that never ran or that the person stopped: found by the tester of 1.0.4, in OpenCode and in
// Claude Code. SHELLSTAR_TEST_ONLY=stepends runs these alone.
extension Tests {
    @MainActor static func chatStepEnds() {
        chatStepBegins()
    }

    // MARK: Its time begins as it does

    @MainActor private static func chatStepBegins() {
        func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        func calls(_ clock: ChatStepClock) {
            for id in ["save", "bo", "ann"] { clock.take(.toolStarted(id: id, name: "browser_click", kind: .other, title: id), at: at(0)) }
            clock.take(.child(of: "agent", .toolStarted(id: "agents", name: "Bash", kind: .execute, title: "npm test")), at: at(0))
            for id in ["save", "bo", "ann"] { clock.take(.toolUpdated(id: id, ChatToolUpdate(status: .running)), at: at(1)) }
            clock.take(.child(of: "agent", .toolUpdated(id: "agents", ChatToolUpdate(status: .running))), at: at(1))
            // Claude Code asks about the first once the model has written all three.
            clock.take(.toolUpdated(id: "save", ChatToolUpdate(status: .pending)), at: at(2))
            clock.take(.approval(id: "ask", ChatApproval(tool: "save", kind: .other, summary: "Click Save")), at: at(2))
        }
        let clock = ChatStepClock()
        clock.inOrder = true
        calls(clock)
        check(clock.words("bo", running: true, at: at(702)) == nil && clock.words("ann", running: true, at: at(702)) == nil,
              "A step behind one that waits for the person has no time yet: \(clock.words("bo", running: true, at: at(702)) ?? "none")")
        check(clock.words("agents", running: true, at: at(62)) == "1:01", "An agent's step has gone on meanwhile")
        // The question is said again with better words, and the time goes on standing still.
        clock.take(.approval(id: "ask", ChatApproval(tool: "save", kind: .other, summary: "Click Save in Settings")), at: at(500))
        clock.take(.toolUpdated(id: "bo", ChatToolUpdate(status: .running)), at: at(600))
        check(clock.words("bo", running: true, at: at(702)) == nil, "Nor when the harness says again that it runs")
        clock.take(.approvalResolved(id: "ask", .chosen(.once)), at: at(703))
        clock.take(.toolUpdated(id: "save", ChatToolUpdate(status: .running)), at: at(703))
        check(["save", "bo", "ann"].map { clock.words($0, running: true, at: at(711)) } == ["0:08", "0:08", "0:08"],
              "Once the person has answered, their time begins: \(["save", "bo", "ann"].map { clock.words($0, running: true, at: at(711)) ?? "none" })")
        clock.take(.toolFinished(id: "bo", output: nil, failed: false), at: at(715))
        check(clock.took["bo"] == 12, "and is right at the end: \(clock.took["bo"] ?? -1)")
        // Others run a turn's calls side by side: the second is at work while the first waits.
        let beside = ChatStepClock()
        calls(beside)
        check(beside.words("bo", running: true, at: at(62)) == "1:01", "Where calls run side by side, one that runs goes on")

        // The line at the turn's foot names the command: the time beside it is the command's, not the turn's.
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "opencode", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "turn"))
        chat.apply(.user(id: "user", ChatUserMessage(text: "Read this slowly")))
        chat.apply(.toolStarted(id: "sleep", name: "bash", kind: .execute, title: "sleep 25"))
        func line(_ ran: TimeInterval?) -> String {
            ChatPhaseLine.words(.of(doing: ChatProgress.doing(chat.openTurn), engine: nil, waiting: nil, crew: nil, framed: false, runs: true), turn: chat.openTurn, left: nil, elapsed: 43, ran: { $0 == "sleep" ? ran : nil }, folder: "/p")
        }
        chat.apply(.toolUpdated(id: "sleep", ChatToolUpdate(status: .running)))
        check(line(9) == "Running sleep 25 · 0:09", "Half a minute went by before the person allowed it, and the command has run for nine seconds: \(line(9))")
        check(line(2) == "Running sleep 25" && line(nil) == "Running sleep 25", "At first there is nothing to say of its time, and not the turn's: \(line(2))")
        chat.apply(.toolFinished(id: "sleep", output: "", failed: false))
        chat.apply(.textDelta(id: "text", "Done"))
        check(line(nil).hasSuffix("· 0:43"), "What is no step has the turn's: \(line(nil))")
    }

    // MARK: Asked about, never allowed, and then a quit

    // MARK: Failed after the person's Stop
}
