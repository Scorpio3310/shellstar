import AppKit
import CryptoKit
import Foundation
import SwiftUI

/// Payloads of the events that end a tool call, in each harness's own shape. Codex's and Copilot CLI's come from the
/// recorded runs in HookTests (Codex 0.177.4, Copilot CLI 1.0.125); the failures, and the events of the app's plugin and
/// extensions, are made from the harnesses' own docs and sources (Claude Code 2.1.348, Qwen Code 0.30, Copilot CLI's
/// hooks reference, OpenCode 1.19.6, Pi 1.10.0, Oh My Pi 19.7). Paths, commands and errors are made up.
private enum Ends {
    static let claudeFailed = #"{"session_id":"b14b69a7","transcript_path":"/Users/person/.claude/projects/p/b14b69a7.jsonl","cwd":"/Users/person/project","hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"cd /Users/person/project && npm run test:contrast","description":"Run the contrast check"},"tool_use_id":"toolu_01","error":"Exit code 1\nError: button-secondary on dark: 3.9:1, WCAG AA asks for 4.5:1 (412ms)","is_interrupt":false}"#
    static let claudeWorked = #"{"session_id":"b14b69a7","cwd":"/Users/person/project","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"cd /Users/person/project && npm run test:contrast","description":"Check again"},"tool_response":{"stdout":"ok","stderr":"","interrupted":false},"tool_use_id":"toolu_02"}"#
    static let claudeEdit = #"{"session_id":"b14b69a7","cwd":"/Users/person/project","hook_event_name":"PostToolUseFailure","tool_name":"Edit","tool_input":{"file_path":"/Users/person/project/tokens/color.json","old_string":"grey-500","new_string":"grey-600"},"tool_use_id":"toolu_03","error":"String to replace not found in file.","is_interrupt":false}"#
    static let claudeInterrupted = #"{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"npm test"},"tool_use_id":"toolu_04","error":"Interrupted","is_interrupt":true}"#
    static let claudeRead = #"{"hook_event_name":"PostToolUse","tool_name":"Read","tool_input":{"file_path":"/Users/person/project/README.md"},"tool_response":{"type":"text"},"tool_use_id":"toolu_05"}"#

    static let copilotFailed = #"{"sessionId":"29e76e86","timestamp":1797288450202,"cwd":"/Users/person/project","toolCallId":"call_agent23","toolName":"bash","toolArgs":"{\"command\":\"npm run test:contrast\",\"description\":\"Run it\"}","toolResult":{"resultType":"success","textResultForLlm":"Error: 3.9:1\n<shellId: 3 completed with exit code 1>"}}"#
    static let copilotThrew = #"{"sessionId":"29e76e86","timestamp":1797288450202,"cwd":"/Users/person/project","toolName":"edit","toolArgs":{"path":"/Users/person/project/src/app.ts","old_str":"a","new_str":"b"},"error":"No match found for old_str"}"#

    static let qwenFailed = #"{"session_id":"bcff7b8a","cwd":"/Users/person/project","hook_event_name":"PostToolUseFailure","permission_mode":"auto","tool_use_id":"call_1","tool_name":"run_shell_command","tool_input":{"command":"npm run lint"},"error":"Command exited with code 2: 3 problems","is_interrupt":false}"#
    static let qwenEdit = #"{"hook_event_name":"PostToolUseFailure","tool_use_id":"call_2","tool_name":"edit","tool_input":{"file_path":"/Users/person/project/src/App.tsx","old_string":"x","new_string":"y"},"error":"Failed to edit, 0 occurrences found"}"#

    // What the app's OpenCode plugin passes on of a tool's part, and its Pi and Oh My Pi extensions of a tool's result.
    static let opencodeExit = #"{"tool":"bash","input":{"command":"npm run test:contrast","description":"Check"},"status":"completed","exit":1,"interrupted":false,"error":"Error: 3.9:1"}"#
    static let opencodeThrew = #"{"tool":"edit","input":{"filePath":"/Users/person/project/src/a.ts","oldString":"a","newString":"b"},"status":"error","exit":null,"interrupted":false,"error":"oldString not found in content"}"#
    static let opencodeWorked = #"{"tool":"bash","input":{"command":"npm run test:contrast"},"status":"completed","exit":0,"interrupted":false,"error":null}"#
    static let opencodeStopped = #"{"tool":"bash","input":{"command":"npm run dev"},"status":"error","exit":null,"interrupted":true,"error":"Tool execution aborted"}"#
    static let piFailed = #"{"toolName":"bash","input":{"command":"npm run test:contrast"},"isError":true,"error":"Error: 3.9:1\n\nCommand exited with code 1"}"#
    static let piWorked = #"{"toolName":"edit","input":{"path":"src/app.ts","oldText":"a","newText":"b"},"isError":false,"error":null}"#
    static let ompEdit = #"{"toolName":"edit","input":{"input":"*** Begin Patch","path":"src/app.ts"},"isError":true,"error":"Patch did not apply"}"#
}

extension Tests {
    static func stuck(_ root: URL) async throws {
        stuckPrints()
        stuckPayloads()
        stuckWatch()
        stuckWords()
        try stoppedReplies(root)
        try stuckWiring(root)
        try await stuckChats(root)
        try await crewCircles(root)
        try await stuckAsk(root)
        try await stuckHelper(root)
    }

    // MARK: Fingerprints

    static func stuckPrints() {
        let text = HookPrint.newKey(), other = HookPrint.newKey()
        guard let key = HookPrint.key(text), let second = HookPrint.key(other) else { return check(false, "A new key reads back") }
        let print = HookPrint.of("Bash\nnpm test", key: key)
        check(text.count == 64 && text != other && text.allSatisfy(\.isHexDigit) && print.count == HookPrint.length && print.allSatisfy(\.isHexDigit),
              "Each run gets a key of its own, 64 hex digits, and a fingerprint is 16")
        check(HookPrint.of("Bash\nnpm test", key: key) == print && HookPrint.of("Bash\nnpm test", key: second) != print
              && HookPrint.of("Bash\nnpm tests", key: key) != print,
              "The same text gives the same fingerprint with the same key, and another with another key or text")
        check(HookPrint.key(nil) == nil && HookPrint.key("") == nil && HookPrint.key(String(repeating: "g", count: 64)) == nil
              && HookPrint.key(String(text.dropLast())) == nil,
              "Without a key of 64 hex digits there are no fingerprints")
        check(HookPrint.canonical(["b": 1, "a": ["y": true, "x": "s"]]) == HookPrint.canonical(["a": ["x": "s", "y": true], "b": 1])
              && HookPrint.canonical(#"{"b":1,"a":{"y":true,"x":"s"}}"#) == HookPrint.canonical(["b": 1, "a": ["y": true, "x": "s"]])
              && HookPrint.canonical(["command": "ls", "description": "List"]) == HookPrint.canonical(["command": "ls", "description": "Look"])
              && HookPrint.canonical(["command": "ls"]) != HookPrint.canonical(["command": "ls -a"])
              && HookPrint.canonical("plain words") == "plain words" && HookPrint.canonical(nil) == "",
              "An input is the same in any order of its keys, as JSON text too. The model's description beside a command does not count")
        check(HookPrint.error("Failed in 412ms at line 31\n\n  expected 4.5") == HookPrint.error("Failed in 9ms at line 31 expected 4.5")
              && HookPrint.error("Failed in 412ms") != HookPrint.error("Passed in 412ms"),
              "The same error with other times, counts or spaces is the same error")
        func same(_ a: String, _ b: String, exact: Bool = false) -> Bool { HookPrint.answer(a, exact: exact) == HookPrint.answer(b, exact: exact) }
        check(same("12 passed in 1.24 s", "12 passed in 980ms") && same("Built at 14:02:11", "Built at 9:15") && same("2026-12-27 done", "2026-12-28 done")
              && same(#"{"stdout":"ok","durationMs":412}"#, #"{"stdout":"ok","durationMs":9}"#) && same("written\n<shellId: 3 completed with exit code 0>", "written\n<shellId: 4 completed with exit code 0>")
              && !same("12 passed in 1.24 s", "13 passed in 1.24 s") && !same("40 % done", "42 % done") && !same("Quantity: 3", "Quantity: 4"),
              "What a call gives back is the same with another time in it, and not with another figure: a job that comes along is news")
        for (a, b) in [("at 2026-12-28T05:12:33Z ok", "at 2026-12-28T05:12:41Z ok"), ("2026-12-28 05:12:33.123", "2026-12-29 06:00:01.9"), ("2026-12-28T05:12:33+01:00", "2026-12-28T06:12:34+01:00"),
                       ("2026-12-28T05:12Z", "2026-12-28T05:13Z"), ("20261228T051233Z", "20261228T051240Z"), ("at 1798424105", "at 1798424999"), ("ts=1798424105123", "ts=1798424999456"), ("1798424105.52", "1798424106.01")] {
            check(same(a, b), "A moment is no news, however it is written: \(a)")
        }
        check(!same("order 31424105", "order 31424106") && !same("0123456789", "0123456780") && !same("v2.1.353", "v2.1.354"), "Other figures are")
        check(!same("Ships in 2 days, 14:02", "Ships in 2 days, 14:03", exact: true) && same("a", "a", exact: true), "Of a page in the browser every sign counts")
        let long = String(repeating: "x", count: 200_000)
        check(HookPrint.answer(long).utf8.count == 65_536 && !same(long + "a", long + "b") && !same("a" + long, "b" + long), "Of a very long text its beginning and its end count")
        check(["npm test", "sed -i '' s/a/b/ x", "cat a > b", "ls && rm a", "cd app && npm test", "\"$HELPER\" click e5", "git commit -m x", "cat <<EOF"].allSatisfy { HookEvents.alters($0) }
              && ["ls -la", "cat a.ts", "cd /Users/person/app && git status", "git diff --stat", "grep -rn foo src", "rg foo"].allSatisfy { !HookEvents.alters($0) }
              && !HookEvents.alters(["bash", "-lc", "git log -3"]) && HookEvents.alters(["bash", "-lc", "make"]) && !HookEvents.alters(nil) && !HookEvents.alters(5),
              "A command may change something unless its programs only look")
        check(["ls -la | head -5", "sleep 1 && echo waiting", "cd app; git status", "git diff 2>/dev/null | wc -l", "ls 2>&1"].allSatisfy { !HookEvents.alters($0) }
              && ["ls; make", "git log > x", "echo `date`", "cat a | sh"].allSatisfy { HookEvents.alters($0) }, "Several that only look change nothing either")
        // Codex says each command inside the shell that runs it.
        func inner(_ value: Any) -> String { HookEvents.inside(value) as? String ?? "" }
        check(inner("/bin/zsh -lc 'git status'") == "git status" && inner(#"/bin/zsh -lc "grep 'x' a \"b\" \$c""#) == #"grep 'x' a "b" $c"# && inner("bash -c ls") == "ls" && inner(["bash", "-lc", "ls -la"]) == "ls -la"
              && inner(#"zsh -lc 'echo '\''a'\'' b'"#) == "echo 'a' b", "It is the command inside: \(inner(#"/bin/zsh -lc "grep 'x' a \"b\" \$c""#))")
        check(["zsh -lc 'a' && zsh -lc 'b'", "git status", "zsh script.sh", "bash -c"].allSatisfy { inner($0) == $0 }, "Anything more stays as it is")
        let codex = [HookEvents.step(name: "shell", input: ["command": "/bin/zsh -lc 'git status --short'"], failed: false, error: nil, key: key), HookEvents.step(name: "shell", input: ["command": "/bin/zsh -lc 'npm run test:unit'"], failed: false, error: nil, key: key)]
        check(codex[0]?.command == "git status" && codex[0]?.changes == nil && codex[1]?.command == "npm run test:unit" && codex[1]?.changes == true, "and what is said and counted goes by it")
        check([("Bash", "sleep 5"), ("Bash", "sleep 60 && gh run list"), ("Bash", "while ! test -f a; do sleep 1; done"), ("BashOutput", nil), ("read_agent", nil), ("browser_wait", nil), ("mcp__shellstar_browser__browser_wait", nil), ("bash", "\"$SHELLSTAR_BROWSER_HELPER\" wait Saved"), ("Bash", "npm start & wait")]
                .allSatisfy { HookEvents.waits($0.0, $0.1) }
              && [("Bash", "ls"), ("Bash", "echo sleep 5"), ("Edit", nil), ("Bash", "cat waiting.txt"), ("Bash", "npm run wait-less")].allSatisfy { !HookEvents.waits($0.0, $0.1) }, "What waits is known by its words")
    }

    // MARK: Each harness's end of a tool call

    static func stuckPayloads() {
        let key = HookPrint.key(HookPrint.newKey())!
        func report(_ harness: String, _ event: String, _ payload: String, key: SymmetricKey? = key) -> HookReport? {
            HookEvents.report(harness: harness, event: event, payload: Data(payload.utf8), key: key)
        }
        func print(_ text: String) -> String { HookPrint.of(text, key: key) }

        // Claude Code
        let failed = report("claude", "PostToolUseFailure", Ends.claudeFailed)
        let worked = report("claude", "PostToolUse", Ends.claudeWorked)
        check(failed?.step?.name == "Bash" && failed?.step?.command == "npm run test:contrast" && failed?.step?.failed == true
              && failed?.step?.error != nil && failed?.step?.file == nil && failed?.tool == nil && failed?.state == nil,
              "Claude Code: a command that failed is its first words, its call and its error in fingerprints, and nothing for the network")
        check(worked?.step?.answer?.count == HookPrint.length && failed?.step?.answer == nil && worked?.step?.changes == true,
              "What it gave back when it worked is a fingerprint too, and that a command may have changed something is said")
        check(worked?.step?.failed == false && worked?.step?.call == failed?.step?.call && worked?.step?.error == nil
              && worked?.tool == HookTool(phase: .post, name: "Bash", id: "toolu_02", command: "npm run"),
              "The same command that worked is the same call, whatever the model wrote about it, and still tells the network what ran")
        for (harness, event, name) in [("claude", "PostToolUse", "agent_id"), ("codex", "PostToolUse", "agent_id"), ("qwen", "PostToolUse", "agent_id"), ("copilot", "postToolUse", "agentId"), ("omp", "tool_result", "agent_id")] {
            func whose(_ agent: String) -> String? {
                let called = harness == "copilot" ? #""toolName":"bash","toolArgs":{"command":"ls"},"toolResult":{"resultType":"success","textResultForLlm":"a"}"#
                    : harness == "omp" ? #""toolName":"bash","input":{"command":"ls"},"isError":false"# : #""tool_name":"Bash","tool_input":{"command":"ls"},"tool_response":"a""#
                return report(harness, event, "{" + called + agent + "}")?.step?.agent
            }
            check(whose("") == nil && whose(#","\#(name)":"a""#) == print("a") && whose(#","\#(name)":"b""#) == print("b"), "\(harness): in its terminal each step says which agent did it")
        }
        let edit = report("claude", "PostToolUseFailure", Ends.claudeEdit)?.step
        check(edit?.name == "Edit" && edit?.file == print("/Users/person/project/tokens/color.json") && edit?.fileName == "color.json"
              && edit?.command == nil && edit?.failed == true,
              "An edit that failed names its file, and the path is only a fingerprint")
        check(report("claude", "PostToolUseFailure", Ends.claudeInterrupted) == nil
              && report("claude", "PostToolUse", Ends.claudeRead)?.step?.failed == false
              && report("claude", "PostToolUse", Ends.claudeRead)?.tool == nil
              && report("claude", "PostToolUse", Ends.claudeRead, key: nil) == nil
              && report("claude", "PostToolUseFailure", Ends.claudeFailed, key: nil) == nil,
              "A call the person interrupted did not fail; another tool's end is a step only; without a key nothing is sent")

        for stopped in ["false", "true"] {
            let search = report("claude", "PostToolUseFailure", #"{"tool_name":"WebSearch","tool_input":{"query":"a"},"tool_use_id":"toolu_05","error":"Interrupted","is_interrupt":\#(stopped)}"#)
            check(search?.tool == HookTool(phase: .post, name: "WebSearch", id: "toolu_05") && (search?.step == nil) == (stopped == "true"), "A web search that failed or was stopped had gone out, so the network hears of it: \(String(describing: search?.tool))")
        }

        // Codex: no word of how a call went.
        let codex = #"{"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":["bash","-lc","npm run test:contrast"]},"tool_response":"Error","tool_use_id":"c1"}"#
        let codexStep = report("codex", "PostToolUse", codex)
        check(codexStep?.state == .working && codexStep?.step?.failed == nil && codexStep?.step?.command == "npm run test:contrast"
              && codexStep?.tool?.command == "npm run",
              "Codex: the call, its first words from a shell's script, and nothing of whether it failed")

        // Copilot CLI
        let copilot = report("copilot", "postToolUse", Ends.copilotFailed)?.step
        let copilotWorked = HookEvents.report(harness: "copilot", event: "postToolUse", payload: Data(#"{"toolName":"bash","toolArgs":{"command":"touch hook-check.txt && echo written","description":"Write a file for the hook check"},"toolResult":{"resultType":"success","textResultForLlm":"written\n<shellId: 0 completed with exit code 0>"}}"#.utf8), key: key)?.step
        check(copilot?.failed == true && copilot?.error != nil && copilot?.command == "npm run test:contrast"
              && copilotWorked?.failed == false && copilotWorked?.error == nil && HookEvents.exitCode("x <shellId: 12 completed with exit code 127>") == 127,
              "Copilot CLI: a command counts as failed by the exit code it adds to the text, though it calls it a success")
        let threw = report("copilot", "postToolUseFailure", Ends.copilotThrew)?.step
        check(threw?.failed == true && threw?.fileName == "app.ts" && threw?.file == print("/Users/person/project/src/app.ts"),
              "Copilot CLI: a tool that failed, here an edit, says so in an event of its own")

        // Qwen Code
        let qwen = report("qwen", "PostToolUseFailure", Ends.qwenFailed)
        check(qwen?.state == .working && qwen?.step?.failed == true && qwen?.step?.command == "npm run lint"
              && report("qwen", "PostToolUseFailure", Ends.qwenEdit)?.step?.fileName == "App.tsx"
              && report("qwen", "PostToolUse", #"{"tool_name":"run_shell_command","tool_input":{"command":"npm run lint"}}"#)?.step?.call == qwen?.step?.call,
              "Qwen Code: a command that exited with an error fails, and so does an edit; the same command that works is the same call")

        // OpenCode, through the app's plugin
        let exit = report("opencode", "tool", Ends.opencodeExit)?.step
        let back = report("opencode", "tool", Ends.opencodeWorked)?.step
        check(exit?.failed == true && exit?.error != nil && back?.failed == false && back?.call == exit?.call
              && report("opencode", "tool", Ends.opencodeThrew)?.step?.fileName == "a.ts"
              && report("opencode", "tool", Ends.opencodeThrew)?.step?.failed == true
              && report("opencode", "tool", Ends.opencodeStopped) == nil && report("opencode", "tool", Ends.opencodeStopped, key: nil) == nil,
              "OpenCode: a command's exit code and a tool that threw say it failed; one the person stopped says nothing. The same command that works is the same call")

        // Pi and Oh My Pi, through the app's extensions
        check(report("pi", "tool_result", Ends.piFailed)?.step?.failed == true && report("pi", "tool_result", Ends.piFailed)?.step?.command == "npm run test:contrast"
              && report("pi", "tool_result", Ends.piWorked)?.step == HookStep(name: "edit", call: report("pi", "tool_result", Ends.piWorked)!.step!.call,
                                                                               failed: false, changes: true, file: print("src/app.ts"), fileName: "app.ts")
              && report("omp", "tool_result", Ends.ompEdit)?.step?.fileName == "app.ts" && report("omp", "tool_result", Ends.ompEdit)?.step?.failed == true,
              "Pi and Oh My Pi: a tool's result says whether it failed, and an edit which file it was for")

        // Nothing of what a call was given or gave back leaves the helper: no command past its first words, no path,
        // no error text.
        var sent = ""
        for (harness, event, payload) in [("claude", "PostToolUseFailure", Ends.claudeFailed), ("claude", "PostToolUseFailure", Ends.claudeEdit),
                                          ("claude", "PostToolUse", Ends.claudeWorked), ("claude", "PostToolUse", Ends.claudeRead), ("copilot", "postToolUse", Ends.copilotFailed), ("qwen", "PostToolUseFailure", Ends.qwenEdit),
                                          ("opencode", "tool", Ends.opencodeExit), ("pi", "tool_result", Ends.piFailed)] {
            if let made = report(harness, event, payload), let data = try? JSONEncoder().encode(made) { sent += String(decoding: data, as: UTF8.self) }
        }
        check(!sent.isEmpty && ["/Users/person", "WCAG", "3.9:1", "not found", "grey-500", "old_str", "description", "Run the contrast", "exited", "stdout", "interrupted"]
                .allSatisfy { !sent.contains($0) },
              "What is sent holds fingerprints, names and first words only: no path, input or error")
        check(HookEvents.stepWords("FOO=1 npm run test:contrast -- --watch") == "npm run test:contrast"
              && HookEvents.stepWords("cd app && pnpm run build") == "pnpm run build"
              && HookEvents.stepWords("npm run ../secret/path") == "npm run" && HookEvents.stepWords("npm test") == "npm test"
              && HookEvents.stepWords("./scripts/check.sh /Users/person") == "check.sh" && HookEvents.stepWords(5) == nil,
              "A command's first words, with the script that npm run ran when it is a script's name, and never a path")
    }

    // MARK: What the watch finds

    static func stuckWatch() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        func step(_ call: String, failed: Bool?, error: String? = "e", command: String? = "npm run test:contrast", name: String = "Bash",
                  file: String? = nil) -> HookStep {
            HookStep(name: name, command: file == nil ? command : nil, call: call, failed: failed, error: failed == true ? error : nil,
                     file: file, fileName: file.map { $0 + ".swift" })
        }

        // (a) The same call in the same failure.
        var watch = StuckWatch(at: start)
        watch.record(step("c1", failed: true), at: at(10))
        watch.record(step("c1", failed: true), at: at(20))
        check(watch.shown == nil, "Twice is not yet a pattern")
        watch.record(step("c1", failed: true, error: "other"), at: at(30))
        check(watch.shown == nil, "The same call in another failure is another failure")
        watch.record(step("c1", failed: true), at: at(40))
        check(watch.shown?.kind == .failing && watch.shown?.count == 3 && watch.shown?.command == "npm run test:contrast",
              "The same call in the same failure three times is found")
        watch.record(step("c1", failed: true), at: at(50))
        check(watch.shown?.count == 4, "Its count follows")
        watch.record(step("c1", failed: false), at: at(60))
        check(watch.shown == nil, "A run of the call that works takes it back, and its six runs are not a repeat: it got somewhere")
        for second in 61 ... 63 { watch.record(step("c1", failed: false), at: at(Double(second))) }
        check(watch.shown == nil, "Its runs count afresh from the one that worked")
        watch.record(step("c1", failed: false), at: at(64))
        check(watch.shown?.kind == .repeating && watch.shown?.count == 5, "Five runs that work, with the same input, are a repeat")

        // (b) The same call five times, where what came of it is not known.
        watch.begin(at: start)
        for second in 1 ... 4 { watch.record(step("c2", failed: nil), at: at(Double(second))) }
        check(watch.shown == nil, "Four times is not yet a pattern")
        watch.record(step("c2", failed: false), at: at(5))
        check(watch.shown?.kind == .repeating && watch.shown?.count == 5, "Five times with the same input is found, even when it works")
        // A call that fails is said as a failure, not as a repeat as well.
        watch.begin(at: start)
        for second in 1 ... 5 { watch.record(step("c3", failed: true), at: at(Double(second))) }
        check(watch.shown?.kind == .failing && watch.shown?.count == 5, "A call that fails five times is one finding, the failure")
        watch.dismiss()
        check(watch.shown == nil, "Put away, it does not come back as a repeat")

        // Each agent by itself.
        func acts(_ agent: String?, _ call: String, failed: Bool = false, changes: Bool = false) -> HookStep {
            HookStep(name: "Bash", command: call, call: call, failed: failed, error: failed ? "e" : nil, answer: failed ? nil : "same", changes: changes ? true : nil, agent: agent)
        }
        func after(_ steps: [HookStep]) -> StuckWatch {
            var watch = StuckWatch(at: start)
            for (index, step) in steps.enumerated() { watch.record(step, at: at(Double(index))) }
            return watch
        }
        let agents = ["a", "b", "c", "d", "e"]
        check(after(agents.map { acts($0, "ls") } + [acts(nil, "ls")]).shown == nil && after(agents.map { acts($0, "test", failed: true) }).shown == nil, "Five agents that each look once, or fail once, are no circle")
        var circle = after((1 ... 5).flatMap { round in [acts("a", "ls"), acts("b", "read \(round)", changes: false)] })
        check(circle.shown?.kind == .repeating && circle.shown?.count == 5 && circle.ending != nil, "One of them that goes round is one")
        for step in 1 ... 6 { circle.record(acts(nil, "own \(step)"), at: at(20)) }
        for step in 1 ... 6 { circle.record(acts("b", "on \(step)"), at: at(21)) }
        check(circle.shown == nil, "It goes once the others have gone on")
        check(after((1 ... 4).flatMap { _ in [acts("a", "test")] } + [acts(nil, "new edit", changes: true)] + (1 ... 4).map { _ in acts("a", "test") }).shown == nil, "What another agent changed is news for all")

        // Side by side is not again: five at once are one time, and only five times one after the other are a circle.
        func beside(_ call: String, failed: Bool = false) -> HookStep { var step = acts(nil, call, failed: failed); step.beside = true; return step }
        let batch = [acts(nil, "task"), beside("task"), beside("task"), beside("task"), beside("task")], broken = [acts(nil, "task", failed: true), beside("task", failed: true), beside("task", failed: true)]
        check(after(batch).shown == nil && after(broken).shown == nil, "The same five times at once, or failed three times at once, is no circle")
        check(after(Array(repeating: batch, count: 4).flatMap { $0 }).shown == nil && after(Array(repeating: batch, count: 5).flatMap { $0 }).shown?.count == 5
              && after(Array(repeating: broken, count: 3).flatMap { $0 }).shown?.count == 3, "But five times five are, and three times three that fail")
        var order = StepOrder()
        for id in ["1", "2", "3"] { order.begins(id) }
        let sides = [order.ends("1", as: "x"), order.ends("2", as: "x"), order.ends("3", as: "y")]
        order.begins("4")
        order.begins("4")
        check(sides == [false, true, false] && !order.ends("4", as: "x") && !order.ends("unheard of", as: "x"), "Two that ran at once are told from two in a row: \(sides)")
        // Nobody says whose it is.
        func loose(_ call: String, changes: Bool = false) -> HookStep { var step = acts(nil, call, changes: changes); step.loose = true; return step }
        check(after((1 ... 9).map { _ in loose("ls") }).shown == nil, "What is nobody's counts for no one")
        check(after((1 ... 4).map { _ in acts(nil, "test") } + [loose("npm install", changes: true)] + (1 ... 4).map { _ in acts(nil, "test") }).shown == nil
              && after((1 ... 4).map { _ in acts(nil, "test") } + [loose("ls"), acts(nil, "test")]).shown?.count == 5, "What it changed is news for all, and a look is none")

        // A circle of several steps is one.
        for length in 1 ... 8 {
            var watch = StuckWatch(at: start), subjects: [String] = [], told = 0
            for index in 0 ..< length * 9 {
                watch.record(acts(nil, "step \(index % length)"), at: at(Double(index)))
                if let shown = watch.shown {
                    if subjects.last != shown.subject { subjects.append(shown.subject) }
                    if watch.tell(shown) { told += 1 }
                } else if !subjects.isEmpty { subjects.append("-") }
            }
            check(subjects.count == 1 && told == 1 && watch.shown?.count == 9, "\(length) steps round and round are told once, and as long as it goes on: \(subjects), \(told)")
        }

        // Waiting is none.
        func waits(_ call: String = "sleep") -> HookStep { HookStep(name: "Bash", command: call, call: call, failed: false, answer: "same", waits: true) }
        let polls = after((1 ... 9).map { _ in waits("sleep 60 && gh run list") }), long = after((1 ... 10).map { _ in waits("sleep 60 && gh run list") })
        check(polls.shown == nil && long.shown?.kind == .looking && long.shown?.count == 10 && long.ending == nil, "A look with a wait before it is told at the tenth, and ends no task: \(String(describing: long.shown))")
        let apart = after((1 ... 10).flatMap { _ in [waits(), acts(nil, "gh run list")] }), down = after((1 ... 10).flatMap { _ in [waits(), acts(nil, "curl", failed: true)] })
        check(apart.shown?.kind == .looking && apart.shown?.command == "gh run list" && apart.ending == nil && down.shown?.kind == .looking && down.ending == nil, "Also where it waits in a step of its own, and where the look fails: \(String(describing: apart.shown)), \(String(describing: down.shown))")
        check(after((1 ... 5).map { _ in acts(nil, "gh run list") }).ending?.kind == .repeating, "Without a wait it is a circle")

        // What a task of Run Later ends for: three of the same failure with nothing new between them, or five in all.
        func night(_ words: String) -> (shown: Int?, ends: Int?) {
            var watch = StuckWatch(at: start), edits = 0
            for word in words {
                let next: HookStep
                switch word {
                case "x", "o": next = step("t", failed: word == "x")
                case "l": next = HookStep(name: "Read", call: "look", failed: false)
                case "e":
                    edits += 1
                    next = HookStep(name: "Edit", call: "edit \(edits)", failed: false, changes: true, file: "f", fileName: "f.swift")
                default: next = HookStep(name: "Edit", call: "the same edit", failed: false, changes: true, file: "f", fileName: "f.swift")
                }
                watch.record(next, at: at(1))
            }
            return (watch.shown?.count, watch.ending?.count)
        }
        for (words, shown, ends) in [("xx", nil, nil), ("xxx", 3, 3), ("xlxlx", 3, 3), ("xexex", 3, nil), ("xexexex", 4, nil), ("xexexexex", 5, 5), ("xexxx", 4, 4), ("xxexx", 4, nil), ("xexexoxexex", 3, nil),
                                     ("xsxsx", 3, nil), ("xssxsxx", 4, 4)] as [(String, Int?, Int?)] {
            let got = night(words)
            check(got.shown == shown && got.ends == ends, "\(words): the chat says \(got.shown.map(String.init) ?? "nothing"), and a task of Run Later \(got.ends == nil ? "goes on" : "ends")")
        }
        var behind = StuckWatch(at: start)
        for (index, call) in ["t", "e1", "t", "e2", "t"].enumerated() { behind.record(call == "t" ? step("t", failed: true) : HookStep(name: "Edit", call: call, failed: false, changes: true, file: call, fileName: call), at: at(Double(index))) }
        behind.stand((name: "Save", times: 5, key: false))
        check(behind.shown?.kind == .failing && behind.ending?.kind == .clicking, "A circle that stands behind a failure that is being worked at ends the task all the same")
        check(!StuckFinding(kind: .writing, count: 25, name: "m", subject: "writing").ends && StuckFinding(kind: .editing, count: 3, name: "Edit", subject: "e").ends, "One long reply ends nothing, and edits that fail do")

        // Nothing new in between, and the same answer: only that is a circle.
        func ran(_ call: String, _ answer: String?, _ command: String? = nil, changes: Bool = false, file: String? = nil) -> HookStep {
            HookStep(name: file == nil ? "Bash" : "Edit", command: command, call: call, failed: false, answer: answer, changes: changes || file != nil ? true : nil,
                     file: file, fileName: file.map { $0 + ".swift" })
        }
        func found(_ steps: [HookStep]) -> StuckFinding? {
            var watch = StuckWatch(at: start)
            for (index, step) in steps.enumerated() { watch.record(step, at: at(Double(index))) }
            return watch.shown
        }
        let test = ran("npm test", "12 passed", "npm test", changes: true)
        check(found((1 ... 8).flatMap { [ran("edit \($0)", "ok", file: "f"), test] }) == nil, "The tests after each of eight edits, each time the same, are no circle")
        check(found((1 ... 8).flatMap { [ran("sed \($0)", "", "sed", changes: true), test, ran("git status", "M a", "git status")] }) == nil,
              "Nor after each command that may have changed something, with the repository asked each time")
        check(found((1 ... 8).flatMap { [ran("read \($0)", "text \($0)"), test] })?.count == 8, "To read another file in between is nothing new done: the same tests eight times are")
        func reads(_ rounds: Int, _ others: Int) -> Int? {
            var watch = StuckWatch(at: start), time = 0.0
            for round in 1 ... rounds {
                for step in [ran("read README", "text")] + (0 ..< others).map({ ran("read \(round) \($0)", "text \(round) \($0)") }) {
                    watch.record(step, at: at(time))
                    time += 1
                    if let ends = watch.ending { return ends.count }
                }
            }
            return nil
        }
        check(reads(20, 9) == nil && reads(20, 4) == nil, "A file that is read again while the others of a project are read, one after the other, is no circle: \(String(describing: reads(20, 4)))")
        check(reads(5, 0) == 5 && reads(5, 1) == 5 && reads(20, 2) == 5, "With only one or two others in between it is one, if later: \(String(describing: reads(20, 2)))")
        check(found([ran("edit 1", "ok", file: "f")] + Array(repeating: test, count: 5))?.count == 5 && found([ran("edit 1", "ok", file: "f")] + Array(repeating: test, count: 4)) == nil,
              "After the last edit the runs count afresh")
        check(found((1 ... 5).flatMap { _ in [ran("to blue", "ok", file: "f"), ran("to red", "ok", file: "f")] })?.kind == .repeating, "An edit and its opposite by turns are one")
        check(found((1 ... 5).flatMap { _ in [ran("grep", "a.ts"), ran("cat a.ts", "code")] })?.count == 5, "So are the same two looks by turns")
        check(found((1 ... 9).map { ran("click", "Quantity: \($0)", changes: true) }) == nil && found((1 ... 9).map { ran("curl", "\($0 * 10) %", "curl", changes: true) }) == nil,
              "A call that comes to something else each time gets on: a counter, a job that is waited for")
        check(found((1 ... 4).map { ran("curl", "\($0) %", "curl", changes: true) } + Array(repeating: ran("curl", "4 %", "curl", changes: true), count: 4))?.count == 5,
              "Until it stands still")
        // Three other steps, and it has moved on: what it repeated goes, and comes back with the next of it, for nobody to be called again.
        var past = StuckWatch(at: start)
        for second in 1 ... 5 { past.record(ran("grep", "none", "grep"), at: at(Double(second))) }
        let called = past.shown.map { past.tell($0) } ?? false
        past.record(ran("read 1", "a"), at: at(6))
        past.record(ran("read 2", "b"), at: at(7))
        check(called && past.shown?.count == 5, "Two other steps may be part of the round")
        past.record(ran("read 3", "c"), at: at(8))
        check(past.shown == nil, "After three it has moved on")
        past.record(ran("grep", "none", "grep"), at: at(9))
        check(past.shown?.count == 6 && !past.tell(past.shown!), "Back at it, it shows again, and nobody is called twice")
        past.record(ran("edit new", "ok", file: "h"), at: at(10))
        check(past.shown == nil, "An edit that worked ends it at once")
        var fails = StuckWatch(at: start)
        for second in 1 ... 3 { fails.record(step("make", failed: true), at: at(Double(second))) }
        for second in 4 ... 6 { fails.record(ran("look \(second)", "x"), at: at(Double(second))) }
        check(fails.shown == nil, "So it is with a failure")
        // A click in the browser is the hub's to count, by what was seen of it. A look at the page is a step as any other.
        func helper(_ words: String) -> HookStep? { HookEvents.step(name: "bash", input: ["command": "\"$SHELLSTAR_BROWSER_HELPER\" " + words], failed: false, error: nil, answer: "same", key: HookPrint.key(HookPrint.newKey())!) }
        check(helper("click e5 && \"$SHELLSTAR_BROWSER_HELPER\" snapshot")?.clicks == true && helper("press Enter")?.clicks == true && helper("snapshot")?.clicks == nil
              && HookEvents.step(name: "mcp__shellstar-browser__browser_click", input: ["ref": "e5"], failed: false, error: nil, key: HookPrint.key(HookPrint.newKey())!)?.clicks == true,
              "Which steps click, by the tool and by the command")
        var clicked = ran("click", "same", changes: true)
        clicked.clicks = true
        check(found(Array(repeating: clicked, count: 9)) == nil && found(Array(repeating: ran("snapshot", "same"), count: 5))?.kind == .repeating, "Nine clicks are left to the hub, and five same looks are a circle")
        var standing = StuckWatch(at: start)
        standing.stand((name: "Place Order", times: 4, key: false))
        check(standing.shown == nil, "The hub tells of the fourth, and nobody is told")
        standing.stand((name: "Place Order", times: 5, key: false))
        check(standing.shown == StuckFinding(kind: .clicking, count: 5, name: "Place Order", subject: "clicking Place Order"), "The fifth is a circle")
        let told = standing.tell(standing.shown!)
        standing.stand((name: "Place Order", times: 6, key: false))
        check(told && standing.shown?.count == 6 && !standing.tell(standing.shown!), "It goes on counting, told once")
        standing.record(clicked, at: at(1))
        for step in 1 ... 2 { standing.record(ran("on \(step)", "x"), at: at(2)) }
        check(standing.shown?.count == 6, "Two other steps may be part of it")
        standing.record(ran("on 3", "x"), at: at(3))
        check(standing.shown == nil && standing.ending == nil, "Three, none of them in the browser, and it has moved on")
        standing.stand((name: "Place Order", times: 7, key: false))
        check(standing.shown?.count == 7 && !standing.tell(standing.shown!), "The next click brings it back, and nobody is called twice")
        // The steps of another agent are not its own.
        var clicks = clicked
        clicks.agent = "a"
        standing.record(clicks, at: at(4))
        for step in 1 ... 5 { standing.record(acts("b", "on \(step)"), at: at(5)) }
        check(standing.shown?.count == 7, "Another agent that goes on hides no circle: \(String(describing: standing.shown))")
        for step in 6 ... 12 { standing.record(acts("b", "on \(step)"), at: at(6)) }
        check(standing.shown == nil, "but once the others have gone on for long it goes")
        standing.stand((name: "Place Order", times: 8, key: false))
        standing.stand(nil)
        check(standing.shown == nil, "Something else done in the browser ends it")
        var failedEdit = ran("edit 9", nil, file: "g")
        failedEdit.failed = true
        check(found([test, test, test, failedEdit, test, test])?.count == 5, "An edit that failed changed nothing")

        // (c) Edits to one file.
        watch.begin(at: start)
        watch.record(step("e1", failed: true, name: "Edit", file: "f1"), at: at(1))
        watch.record(step("e2", failed: true, error: "x", name: "Edit", file: "f1"), at: at(2))
        watch.record(step("e3", failed: true, error: "y", name: "Edit", file: "f1"), at: at(3))
        check(watch.shown?.kind == .editing && watch.shown?.file == "f1.swift" && watch.shown?.count == 3,
              "Three edits of one file that fail, each its own way, are found")
        watch.record(step("e4", failed: false, name: "Edit", file: "f1"), at: at(4))
        check(watch.shown == nil, "An edit of the file that works takes it back")

        // No flicker: what shows stays while it lasts; another waits behind it, and shows once this one is put away.
        watch.begin(at: start)
        for second in 1 ... 3 {
            watch.record(step("c4", failed: true), at: at(Double(2 * second - 1)))
            watch.record(step("e5", failed: true, name: "Edit", file: "f2"), at: at(Double(2 * second)))
        }
        check(watch.shown?.kind == .failing && watch.shown?.count == 3, "A second finding does not take the place of the first")
        watch.record(step("c4", failed: true), at: at(7))
        check(watch.shown?.kind == .failing && watch.shown?.count == 4, "The first goes on, counted")
        let first = watch.shown!
        watch.dismiss()
        check(watch.shown?.kind == .editing, "Put away, it gives way to the other")
        watch.record(step("c4", failed: true), at: at(8))
        let edits = watch.shown!, once = watch.tell(edits), twice = watch.tell(edits)
        check(edits.kind == .editing && once && !twice && watch.tell(first) && !watch.tell(first),
              "What was put away stays away for the turn. The person is told of each finding once")
        watch.begin(at: at(9))
        check(watch.shown == nil, "A new turn starts from nothing")

        // (d) One reply for minutes.
        watch.begin(at: start)
        watch.sample([EngineReply(seconds: 7 * 60, tokens: 30_000)], model: "Qwen3.8-27B", at: at(7 * 60 + 5))
        check(watch.shown == nil, "Seven minutes is not yet long")
        watch.sample([EngineReply(seconds: 9 * 60 + 10, tokens: 41_200), EngineReply(seconds: 30, tokens: 100)], model: "Qwen3.8-27B", at: at(9 * 60 + 15))
        check(watch.shown == StuckFinding(kind: .writing, count: 9, name: "Qwen3.8-27B", tokens: 41_200, subject: "writing"),
              "A reply of nine minutes is found, with its tokens: the longest of the model's")
        watch.sample(nil, model: "Qwen3.8-27B", at: at(9 * 60 + 40))
        check(watch.shown == nil, "A reply that is over takes it back")
        watch.record(step("c5", failed: false), at: at(600))
        watch.sample([EngineReply(seconds: 9 * 60, tokens: 50_000)], model: "m", at: at(605))
        check(watch.shown == nil, "A reply that began before the chat's last tool call ended is not one without a tool call")
        watch.sample([EngineReply(seconds: nil, tokens: nil)], model: "m", at: at(600 + 8 * 60 + 1))
        check(watch.shown?.kind == .writing && watch.shown?.count == 8 && watch.shown?.tokens == nil,
              "A reply of a length the engine does not say counts from the chat's last tool call")
        watch.record(step("c6", failed: true), at: at(1200))
        check(watch.shown == nil, "A tool call ends the long reply")
    }

    // MARK: Words

    static func stuckWords() {
        let failing = StuckFinding(kind: .failing, count: 5, name: "Bash", command: "npm run test:contrast", subject: "a")
        let tool = StuckFinding(kind: .failing, count: 3, name: "WebFetch", subject: "b")
        let editing = StuckFinding(kind: .editing, count: 3, name: "Edit", file: "color.json", subject: "c")
        let repeating = StuckFinding(kind: .repeating, count: 5, name: "Read", subject: "d")
        let writing = StuckFinding(kind: .writing, count: 9, name: "Qwen3.8-27B-oQ4e-mtp", tokens: 41_200, subject: "writing")
        check(StuckWords.interrupt("claude", "Claude Code", terminal: true) == "Presses Escape in the chat, which stops Claude Code's turn. Claude Code goes on running."
              && StuckWords.interrupt("codex", "Codex", terminal: true).hasSuffix("Codex goes on running. A command that has started goes on as a background terminal: /stop ends it, and with it the servers that Codex runs there.")
              && StuckWords.interrupt("codex", "Codex", terminal: false) == "Stops Codex's turn. Codex goes on running.",
              "Interrupt says what it does, and what Codex leaves running in its own terminal")
        check(StuckWords.title(failing, harness: "Claude Code") == "Claude Code ran the same failing command 5 times"
              && StuckWords.detail(failing).code == "npm run test:contrast"
              && StuckWords.detail(failing).rest == " fails with the same error each time. The model may be going in circles."
              && StuckWords.line(failing) == "Same error 5×"
              && StuckWords.notice(failing) == "The same failing command 5 times: npm run test:contrast",
              "A failing command: the bar, the row and the notification")
        check(StuckWords.title(tool, harness: "Pi") == "Pi ran the same failing WebFetch step 3 times" && StuckWords.line(tool) == "Same error 3×"
              && StuckWords.title(editing, harness: "Codex") == "Codex's edits to color.json failed 3 times"
              && StuckWords.line(editing) == "Edits failed 3×" && StuckWords.notice(editing) == "Edits to color.json failed 3 times"
              && StuckWords.title(repeating, harness: "OpenCode") == "OpenCode repeated the same step 5 times" && StuckWords.line(repeating) == "Same step 5×",
              "Another tool, a file and a repeat")
        check(StuckWords.title(writing, harness: "Claude Code") == "Qwen3.8 has written one reply for 9 minutes"
              && StuckWords.detail(writing).rest == "41K tokens without a tool call. It may be reasoning in circles."
              && StuckWords.line(writing) == "One reply for 9 min" && StuckWords.question(writing) == nil,
              "A long reply, by the model's family name, with its tokens, and nothing to ask about")
        let clicking = StuckFinding(kind: .clicking, count: 7, name: "Place Order", subject: "e"), key = StuckFinding(kind: .clicking, count: 5, name: "Enter", key: true, subject: "f")
        check(StuckWords.title(clicking, harness: "Mistral Vibe") == "Clicked “Place Order” 7 times, and nothing changes" && StuckWords.detail(clicking).rest == "The model may be going in circles."
              && StuckWords.detail(clicking).code == nil && StuckWords.line(clicking) == "Same click 7×" && StuckWords.line(key) == "Same key 5×"
              && StuckWords.notice(clicking) == "Clicked “Place Order” 7 times, and nothing changes" && StuckWords.title(key, harness: "Codex") == "Pressed Enter 5 times, and nothing changes"
              && StuckWords.title(StuckFinding(kind: .clicking, count: 5, name: "", subject: "g"), harness: "Codex") == "Clicked the same place 5 times, and nothing changes"
              && StuckWords.question(clicking) == "You clicked “Place Order” 7 times and nothing changed. Stop, tell me what blocks you, and propose another approach before you go on.",
              "The same click in the browser, in the words of its button")
        check(StuckWords.question(failing) == "You ran `npm run test:contrast` 5 times and it failed the same way each time. Stop, tell me what blocks you, and propose another approach before you go on."
              && StuckWords.question(editing)?.hasPrefix("Your edits to `color.json` failed 3 times. Stop,") == true
              && StuckWords.question(repeating)?.hasPrefix("You ran the same Read step 5 times with the same input.") == true,
              "Ask Why sends one fixed message, with the command's first words, the file's name or the tool's")
        check(StuckWords.model("Qwen3.8-27B-oQ4e-mtp") == "Qwen3.8" && StuckWords.model("mlx-community/gpt-oss-20b-MXFP4") == "gpt-oss"
              && StuckWords.model("Qwen4-35B-A3B-Dflash2") == "Qwen4" && StuckWords.model("Llama-3.3-70B-Instruct") == "Llama-3.3"
              && StuckWords.model("Devstral-Small-2507") == "Devstral-Small-2507" && StuckWords.tokenCount(950) == "950 tokens",
              "A model by its family's name")
        check(StuckKeys.escapes("claude") == 1 && StuckKeys.escapes("opencode") == 2 && StuckKeys.escapes("copilot") == 2
              && StuckKeys.escapes("hermes") == nil && StuckKeys.escapes("goose") == nil
              && StuckKeys.answers("codex") && !StuckKeys.answers("copilot") && !StuckKeys.answers("vibe")
              && StuckKeys.escape(enhanced: false) == [0x1B] && StuckKeys.escape(enhanced: true) == Array("\u{1B}[27u".utf8)
              && StuckKeys.enter(allKeys: false) == [0x0D],
              "Escape stops a turn, twice where the harness asks; Hermes and Goose have no key that does it safely")
    }

    // MARK: What each harness is given

    /// The plugins themselves, run by Node.js when it is installed, with a helper that writes down what it is told: a
    /// reply the person stopped is no failure, and one that failed is.
    static func stoppedReplies(_ root: URL) throws {
        guard let node = EngineRun.find("node", in: ProcessInfo.processInfo.environment) else { return }
        let lab = root.appendingPathComponent("stopped-replies")
        try fm.createDirectory(at: lab, withIntermediateDirectories: true)
        let helper = lab.appendingPathComponent("helper.sh"), told = lab.appendingPathComponent("told")
        try "#!/bin/sh\nprintf '%s ' \"$2\" >> \"$TOLD\"; cat >> \"$TOLD\"; echo >> \"$TOLD\"\n".write(to: helper, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        /// What the app understands of the end of each of the turns that `body` plays, by the last event's name.
        func ends(_ tool: String, _ plugin: String, _ file: String, last: String, _ body: String) throws -> [HookReport?] {
            let module = lab.appendingPathComponent(file), runner = lab.appendingPathComponent(tool + "-run.mjs")
            try plugin.write(to: module, atomically: true, encoding: .utf8)
            try "const plugin = await import(process.argv[2])\n\(body)\n".write(to: runner, atomically: true, encoding: .utf8)
            try? fm.removeItem(at: told)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: node)
            process.arguments = [runner.path, module.path]
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": lab.path, "TOLD": told.path, HookWire.helperVariable: helper.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return ((try? String(contentsOf: told, encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.hasPrefix(last + " ") }.map {
                HookEvents.report(harness: tool, event: last, payload: Data($0.dropFirst(last.count + 1).utf8))
            }
        }
        // As OpenCode 1.24 has it: the stop comes as an error of the session, and in the reply it cut off.
        let opencode = try ends("opencode", HookWiring.opencodePlugin, "opencode.mjs", last: "session.idle", """
            const { event } = await plugin.ShellstarHooks(), sessionID = "ses_1"
            const send = (type, properties) => event({ event: { type, properties: { sessionID, ...properties } } })
            const stopped = { name: "MessageAbortedError", data: { message: "Aborted" } }
            const failed = { name: "APIError", data: { message: "Prompt is too long" } }
            const reply = (error) => send("message.updated", { info: { id: "m", sessionID, role: "assistant", time: { completed: 1 }, error } })
            for (const errors of [[stopped], [failed], [failed, stopped]]) {
              for (const error of errors) { await send("session.error", { error }); await reply(error) }
              await send("session.idle", {})
            }
            """)
        check(opencode == [HookReport(state: .done), HookReport(state: .failed, text: "Prompt is too long"), HookReport(state: .done)],
              "OpenCode: a reply stopped with Escape is no failure, and one that failed is: \(opencode)")
        // Version 2's events as recorded in the VM (2.6.6): a command that is asked about and ends with 3, a turn the person
        // stops, one that fails, and a helper's, which is not the chat's.
        let second = """
            let hand, waiting = []
            const events = { async *[Symbol.asyncIterator]() { for (;;) { while (waiting.length) yield waiting.shift(); await new Promise((done) => { hand = done }) } } }
            await plugin.default.setup({ event: { subscribe: () => events } })
            const send = (type, data) => { waiting.push({ type, data: { sessionID: "ses_1", ...data } }); if (hand) hand() }
            send("session.created", {})
            send("session.created", { sessionID: "ses_2", parentID: "ses_1" })
            send("session.execution.started", {})
            send("session.execution.started", { sessionID: "ses_2" })
            send("session.tool.input.started", { id: "call_1", name: "shell" })
            send("session.tool.called", { id: "call_1", input: { command: "echo oh no; exit 3" } })
            send("permission.asked", { action: "shell", resources: ["echo oh no", "exit 3"], source: { type: "tool", id: "call_1" } })
            send("permission.replied", { reply: "once" })
            send("session.tool.success", { id: "call_1", content: [{ type: "text", text: "oh no" }], metadata: { exit: 3 } })
            for (const again of [1, 2]) send("session.step.ended", { assistantMessageID: "msg_1", tokens: { input: 3068, output: 27, reasoning: 0, cache: { read: 5, write: 0 } } })
            send("session.execution.succeeded", {})
            send("session.execution.succeeded", { sessionID: "ses_2" })
            send("session.execution.started", {})
            send("session.step.failed", { assistantMessageID: "msg_2", error: { type: "aborted", message: "Step interrupted" } })
            send("session.execution.interrupted", { reason: "user" })
            send("session.execution.started", {})
            send("session.execution.failed", { error: { type: "provider.transport", message: "Unable to connect" } })
            await new Promise((done) => setTimeout(done, 1500))
            """
        for (last, wanted) in [("session.idle", [HookReport(state: .done), HookReport(state: .done), HookReport(state: .failed, text: "Unable to connect")]),
                               ("session.status", Array(repeating: HookReport(state: .working), count: 3)), ("permission.replied", [HookReport(state: .working)]),
                               ("permission.asked", [HookReport(state: .waiting, kind: "permission", text: "approve shell: echo oh no; exit 3")]),
                               ("message.updated", [HookReport(context: 3100, input: 3073, output: 27)])] {
            let reports = try ends("opencode", HookWiring.opencodePlugin, "opencode2.mjs", last: last, second)
            check(reports == wanted, "OpenCode 2: \(last) says what the chat does: \(reports)")
        }
        for (tool, plugin, last, file) in [("pi", HookWiring.piExtension, "agent_settled", "pi.cjs"),
                                           ("omp", HookWiring.ompExtension, "agent_end", "omp.mjs")] {
            let reports = try ends(tool, plugin, file, last: last, """
                const on = {}
                plugin.default({ on: (name, act) => { on[name] = act } })
                for (const [stopReason, errorMessage] of [["aborted", "Request was aborted."], ["error", "Prompt is too long"]]) {
                  await on.agent_start({})
                  await on.message_end({ message: { role: "assistant", stopReason, errorMessage } })
                  await on.\(last)({ aborted: stopReason === "aborted" })
                }
                """)
            check(reports == [HookReport(state: .done), HookReport(state: .failed, text: "Prompt is too long")],
                  "\(tool): a reply the person stopped is no failure either: \(reports)")
        }
    }

    static func stuckWiring(_ root: URL) throws {
        let hooks = HookWiring.claudeHooks
        func matcher(_ event: String) -> String? { ((hooks[event] as? [[String: Any]])?.first)?["matcher"] as? String }
        check(Set(hooks.keys) == ["PreToolUse", "PostToolUse", "PostToolUseFailure"] && matcher("PreToolUse") == HookWiring.claudeTools
              && matcher("PostToolUse") == "*" && matcher("PostToolUseFailure") == "*"
              && Set(HookWiring.claudeTools.split(separator: "|").map(String.init)) == HookEvents.networkTools,
              "Claude Code tells of every tool's end, and of its failure; before a tool, of the network's only")
        check(HookWiring.copilotEvents.contains("postToolUseFailure") && Recipe.qwenEvents.contains("PostToolUseFailure")
              && HookWiring.codexEvents.contains("PostToolUse"),
              "Copilot CLI and Qwen Code tell of a tool that failed, Codex of each tool's end")
        for (name, text) in [("OpenCode", HookWiring.opencodePlugin), ("Pi", HookWiring.piExtension), ("Oh My Pi", HookWiring.ompExtension)] {
            check(text.contains(HookPrint.keyVariable) && (text.contains(#"tell("tool""#) || text.contains(#"tell("tool_result""#)),
                  "\(name) passes on the ends of tool calls only in a chat with a key")
        }
        check(ChatEnvironment.foreign.contains(HookPrint.keyVariable), "A chat never inherits a key")

        // A chat with hooks gets a key of its own while Notice Stuck Chats is on, and none while it is off.
        let script = root.appendingPathComponent("stuck-launch.command")
        try "#!/bin/sh\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let project = root.appendingPathComponent("stuck-project")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin", HookPrint.keyVariable: String(repeating: "a", count: 64)]
        setup.browser = { nil }
        setup.network = { nil }
        let hookSetup = HookWiring.Setup(helper: "/Applications/Shellstar.app/Contents/Helpers/shellstar-hook",
                                         socket: root.appendingPathComponent("s.sock").path, files: root.appendingPathComponent("stuck-hooks").path)
        setup.hooks = { hookSetup }
        func key(_ tool: String, on: Bool) throws -> String? {
            setup.steps = { on }
            let launch = try ChatLaunch.make(mode: .new, path: project.path, model: "m", tool: tool, setup: setup)
            return launch.environment.first { $0.hasPrefix(HookPrint.keyVariable + "=") }.map { String($0.dropFirst(HookPrint.keyVariable.count + 1)) }
        }
        let one = try key("claude", on: true), two = try key("claude", on: true)
        check(one.flatMap(HookPrint.key) != nil && two != nil && one != two && one != String(repeating: "a", count: 64),
              "Each run of a chat with hooks gets a new key, never one it would inherit")
        check(try key("claude", on: false) == nil && key("hermes", on: true) == nil && key("vibe", on: true) == nil,
              "No key with Notice Stuck Chats off, nor for a harness without hooks")
        setup.hooks = { nil }
        check(try key("claude", on: true) == nil, "Nor without the app's hook socket")
    }

    // MARK: A chat that may be going in circles

    static func stuckChats(_ root: URL) async throws {
        let chats = OpenChats()
        var notices: [ChatNotice] = [], withdrawn: [OpenChat.ID] = [], badges: [Int] = [], front = false
        chats.effects = ChatEffects(active: { front }, bounce: {}, badge: { badges.append($0) }, bell: { _ in }, notify: { notices.append($0) },
                                    withdraw: { withdrawn.append($0) })
        let chat = OpenChat.still(folder: root.appendingPathComponent("design-system").path, model: "Qwen3.8-27B-oQ4e-mtp", tool: "codex",
                                  phase: .running, activity: .working)
        chats.add(chat)
        func fail(_ times: Int, call: String = "c1") {
            for _ in 0 ..< times {
                chat.hookReported(HookReport(step: HookStep(name: "Bash", command: "npm run test:contrast", call: call, failed: true, error: "e")))
            }
        }
        fail(2)
        check(chat.stuck == nil && notices.isEmpty && SidebarMood.of(chat) == .working, "Twice, nothing shows")
        fail(1)
        check(chat.stuck?.count == 3 && chat.attention && chat.call?.stuck == true && SidebarMood.of(chat) == .stuck
              && notices.last?.project == "design-system" && notices.last?.subtitle == "Codex may be stuck"
              && notices.last?.body == "The same failing command 3 times: npm run test:contrast" && notices.last?.sound == true
              && badges.last == 1 && MenuBarItem.symbol(chat) == StuckWords.symbol,
              "The third time the chat is marked, counted on the Dock and notified, in the harness's name")
        fail(2)
        check(notices.count == 1 && chat.stuck?.count == 5 && SidebarWords.line(chat) == "Same error 5×" && chat.subtitle == "Same error 5×",
              "More of the same says nothing new; the row's line follows the count")
        front = true
        chats.show(chat)
        check(withdrawn.count == 1 && !chat.attention && SidebarMood.of(chat) == .stuck && chat.status == "May be stuck",
              "Looked at, the mark goes, and the row still says it")
        chats.show(nil)
        front = false

        // Waiting and stopped come before it, and it shows only while the program works.
        chat.hookReported(HookReport(state: .waiting, kind: "permission", text: "approve Bash: npm test"))
        check(chat.stuck == nil && SidebarMood.of(chat) == .waiting, "A chat that waits shows that it waits")
        chat.hookReported(HookReport(state: .working))
        check(chat.stuck?.count == 5 && notices.count == 2, "Back at work, the same finding shows again, without a second notification")
        chat.dismissStuck()
        check(chat.stuck == nil && SidebarMood.of(chat) == .working, "Put away, it is gone for the turn")
        fail(3, call: "c2")
        check(chat.stuck?.count == 3 && notices.count == 3 && notices.last?.body == "The same failing command 3 times: npm run test:contrast",
              "Another pattern still shows, and is told of")

        // The turn's end takes it away, mark and all.
        check(chat.attention && chat.call?.stuck == true, "Not looked at, it is marked")
        chat.hookReported(HookReport(state: .done))
        check(chat.stuck == nil && !(chat.attention && chat.call?.stuck == true) && SidebarMood.of(chat) != .stuck,
              "When the turn ends, what it repeated is over, and so is its mark")

        // The person typing starts afresh.
        chat.hookReported(HookReport(state: .working))
        fail(3)
        check(chat.stuck != nil, "Found again in the next turn")
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                   characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        _ = chat.intercept(key)
        check(chat.stuck == nil, "The person typing in the chat starts afresh")

        // Notice Stuck Chats off.
        fail(3)
        check(chat.stuck != nil, "Found once more")
        chats.setNoticesStuck(false)
        check(chat.stuck == nil && !chat.noticesStuck, "Off, nothing shows")
        fail(3)
        check(chat.stuck == nil, "Nor is anything new shown")
        chats.setNoticesStuck(true)
        check(chat.stuck != nil, "On again, what the turn repeated shows")

        // The buttons: Interrupt where the harness has a safe key, Ask Why where it says when its turn is over.
        check(chat.interrupts && chat.asksWhy, "Codex can be interrupted and asked")
        let hermes = OpenChat.still(folder: root.path, model: "m", tool: "hermes", phase: .running, activity: .working)
        let copilot = OpenChat.still(folder: root.path, model: "m", tool: "copilot", phase: .running, activity: .working)
        chats.add(hermes)
        chats.add(copilot)
        copilot.hookReported(HookReport(step: HookStep(name: "bash", command: "npm test", call: "x", failed: true)))
        copilot.hookReported(HookReport(step: HookStep(name: "bash", command: "npm test", call: "x", failed: true)))
        copilot.hookReported(HookReport(step: HookStep(name: "bash", command: "npm test", call: "x", failed: true)))
        check(!hermes.interrupts && copilot.stuck != nil && copilot.interrupts && !copilot.asksWhy,
              "Hermes has no safe key; Copilot CLI has one, but does not say when its turn is over, so it is not asked")

        // A long reply, from what oMLX says.
        let state = PickerState(store: Store(root.appendingPathComponent("stuck-store")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: {
                                    var services = inert
                                    services.writing = { _ in ["Qwen3.8-27B-oQ4e-mtp": [EngineReply(seconds: 9 * 60 + 5, tokens: 41_200)]] }
                                    return services
                                }())
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let long = OpenChat.still(folder: root.appendingPathComponent("long").path, model: "Qwen3.8-27B-oQ4e-mtp", tool: "vibe", phase: .running,
                                  activity: .working, engine: OMLXEngine(cli: "/nonexistent/omlx-cli"))
        state.terminals.add(long)
        await state.watchReplies()
        check(long.stuck == nil, "A reply that began before the chat's turn did is not the chat's")
        await state.watchReplies(at: Date().addingTimeInterval(10 * 60))
        check(long.stuck?.kind == .writing && long.stuck?.tokens == 41_200 && long.stuck?.count == 9 && long.interrupts && !long.asksWhy,
              "A reply of nine minutes in a turn of ten shows; Mistral Vibe can be interrupted, and there is nothing to ask")
        let twin = OpenChat.still(folder: root.path, model: "Qwen3.8-27B-oQ4e-mtp", tool: "pi", phase: .running, activity: .working,
                                  engine: OMLXEngine(cli: "/nonexistent/omlx-cli"))
        state.terminals.add(twin)
        await state.watchReplies(at: Date().addingTimeInterval(10 * 60))
        check(twin.stuck == nil && long.stuck == nil, "Two chats at work on one model cannot be told apart, and neither is told")
        state.terminals.close(twin)
        await state.watchReplies(at: Date().addingTimeInterval(10 * 60))
        check(long.stuck?.kind == .writing, "Alone again on its model, it is told")
        for each in state.terminals.chats { state.terminals.close(each) }

        // oMLX's list of what each model does.
        let activity = Data(#"{"active_models":{"models":[{"id":"Qwen3.8-27B","generating":[{"request_id":"r1","elapsed_seconds":545.2,"generated_tokens":41200,"tokens_per_second":61.0}],"prefilling":[],"waiting":[]},{"id":"idle","generating":[]},{"id":"old","generating":[{"generated_tokens":12}]}]}}"#.utf8)
        check(Catalog.writing(activity) == ["Qwen3.8-27B": [EngineReply(seconds: 545.2, tokens: 41_200)], "old": [EngineReply(seconds: nil, tokens: 12)]]
              && Catalog.writing(Data("{}".utf8)) == nil,
              "oMLX says for how long each reply has been written and its tokens; a model that writes none is left out")
        for each in chats.chats { chats.close(each) }
    }

    // MARK: Interrupt and Ask Why, in a terminal

    /// A program in raw mode stands in for Claude Code: it says through the terminal that it works, reads the key that
    /// stops it, says that its turn is over, then reads a line and shows it.
    static func stuckAsk(_ root: URL) async throws {
        let folder = root.appendingPathComponent("stuck-ask")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let project = folder.appendingPathComponent("design-system")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try #"""
        stty raw -echo
        printf '\033]7501;state=working:app=claude-code\007'
        printf 'READY\r\n'
        b=$(dd bs=1 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')
        printf 'KEY:%s\r\n' "$b"
        stty sane -echo
        printf '\033]7501;state=idle:app=claude-code\007'
        IFS= read -r line
        printf 'GOT:%s\r\n' "$line"
        printf '\033]7501;state=working:app=claude-code\007'
        IFS= read -r line
        """#.write(to: project.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin"]
        setup.browser = { nil }
        setup.network = { nil }
        setup.hooks = { nil }
        let terminals = OpenChats()
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = terminals.open(try ChatLaunch.make(mode: .new, path: project.path, model: "m", setup: setup), mode: .new, model: "m")
        chat.begin()
        check(await until { screen(chat).contains("READY") && chat.activity == .working }, "The stand-in works")
        for _ in 0 ..< 3 {
            chat.hookReported(HookReport(step: HookStep(name: "Bash", command: "npm run test:contrast", call: "c1", failed: true, error: "e")))
        }
        check(chat.stuck?.count == 3 && chat.interrupts && chat.asksWhy, "Claude Code can be interrupted, and asked")
        chat.interruptAndAsk()
        check(await until { screen(chat).contains("KEY:1b") }, "Interrupt presses Escape, once")
        let asked = await until {
            screen(chat).replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
                .contains("GOT:You ran `npm run test:contrast` 3 times and it failed the same way each time.")
        }
        check(asked && chat.stuck == nil, "Once the program says that its turn is over, the question is typed and sent")
        check(await until { chat.activity == .working } && chat.stuck == nil, "The question starts a turn of its own, from nothing")
        await terminals.closeAll()
    }

    // MARK: Pictures

    /// The bar over a chat that ran the same failing command 5 times, and over one whose model has written one reply for
    /// 9 minutes, with their rows in the sidebar beside a chat at work and one whose edits failed while nobody looked.
    static func renderStuck(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folders = state.projects.map(\.path), terminals = state.terminals
        let working = OpenChat.still(folder: folders[0], model: large, phase: .running, title: "Add dark mode to the settings", activity: .working)
        let failing = OpenChat.still(folder: folders[1], model: large, phase: .running, title: "Fix the contrast of the buttons", activity: .working)
        let editing = OpenChat.still(folder: folders[1], model: large, tool: "pi", phase: .running, title: "Tidy the colour tokens", activity: .working)
        let writing = OpenChat.still(folder: folders[2], model: medium, tool: "codex", phase: .running, title: "Plan the checkout flow",
                                     activity: .working)
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        for chat in [working, failing, editing, writing] { terminals.add(chat) }
        state.show(working)
        for _ in 0 ..< 5 {
            failing.hookReported(HookReport(step: HookStep(name: "Bash", command: "npm run test:contrast", call: "contrast", failed: true, error: "e")))
        }
        for at in 0 ..< 3 {
            editing.hookReported(HookReport(step: HookStep(name: "edit", call: "edit \(at)", failed: true, error: "e\(at)", file: "tokens", fileName: "color.json")))
        }
        writing.heard(replies: [EngineReply(seconds: 9 * 60 + 12, tokens: 41_200)], at: Date().addingTimeInterval(9 * 60 + 20))
        check(failing.attention && failing.call?.stuck == true && editing.attention && writing.attention && SidebarMood.of(failing) == .stuck
              && SidebarWords.line(failing) == "Same error 5×" && SidebarWords.line(editing) == "Edits failed 3×"
              && SidebarWords.line(writing) == "One reply for 9 min" && terminals.attention == 3,
              "Three chats that may be going in circles while nobody looked: marked, with what each repeats · " + suffix)
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        state.show(failing)
        check(!failing.attention && failing.stuck != nil && failing.interrupts && failing.asksWhy && state.resumesElsewhere(failing)
              && StuckWords.title(failing.stuck!, harness: failing.harness.name) == "Claude Code ran the same failing command 5 times",
              "Looked at, the bar over the chat offers Interrupt, Interrupt and Ask Why and Resume with Another Model · " + suffix)
        try render(window, "Stuck-" + suffix, LauncherLayout.chat)
        try render(window, "Stuck-" + suffix + "-Small", LauncherLayout.minimum)
        state.show(writing)
        check(writing.interrupts && !writing.asksWhy && state.resumesElsewhere(writing)
              && StuckWords.title(writing.stuck!, harness: writing.harness.name) == "Qwen3.8 has written one reply for 9 minutes",
              "Over a long reply: Interrupt and Resume with Another Model, and nothing to ask · " + suffix)
        try render(window, "Stuck-Reply-" + suffix, LauncherLayout.chat)
        for chat in terminals.chats { terminals.close(chat) }
        state.select(state.projects[0])
        check(terminals.chats.isEmpty && !terminals.busy, "The pictures of stuck chats leave no chat behind · " + suffix)
    }

    // MARK: The helper, as a harness runs it

    static func stuckHelper(_ root: URL) async throws {
        let helper = URL(fileURLWithPath: "build/shellstar-hook").standardizedFileURL.path
        guard fm.isExecutableFile(atPath: helper) else { return check(false, "The hook helper is built for the checks") }
        let folder = URL(fileURLWithPath: "/tmp/shellstar-stuck-helper-\(getpid())")
        try BrowserHub.guarded(folder)
        defer { try? fm.removeItem(at: folder) }
        let socket = folder.appendingPathComponent(HookWire.socketName)
        var delivered: [HookReport] = []
        let control = HookControl(socket: socket, leaders: { [(UUID(), getpid())] }, deliver: { report, _, _ in delivered.append(report) },
                                  keys: { _ in nil })
        try control.start()
        defer { control.stop() }
        func hook(_ arguments: [String], _ input: String, key: String?) async {
            await withCheckedContinuation { done in
                Thread {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: helper)
                    process.arguments = arguments
                    var values = ["PATH": "/usr/bin:/bin", "HOME": root.path, HookWire.socketVariable: socket.path, HookWire.helperVariable: helper]
                    if let key { values[HookPrint.keyVariable] = key }
                    process.environment = values
                    let feed = Pipe()
                    process.standardInput = feed
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    try? process.run()
                    try? feed.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                    try? feed.fileHandleForWriting.close()
                    process.waitUntilExit()
                    done.resume()
                }.start()
            }
        }
        let key = HookPrint.newKey()
        await hook(["claude", "PostToolUseFailure"], Ends.claudeFailed, key: key)
        let expected = HookEvents.report(harness: "claude", event: "PostToolUseFailure", payload: Data(Ends.claudeFailed.utf8), key: HookPrint.key(key))
        check(expected?.step != nil && delivered.last == expected, "With the chat's key, the helper sends the fingerprints of a call that failed")
        let count = delivered.count
        await hook(["claude", "PostToolUseFailure"], Ends.claudeFailed, key: nil)
        await hook(["claude", "PostToolUse"], Ends.claudeRead, key: nil)
        check(delivered.count == count, "Without a key, the end of a call that tells the network nothing is not sent at all")
    }
}
