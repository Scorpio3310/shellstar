import Foundation
import SQLite3

// What fills a chat's context: the estimate and Claude Code's own count, the memory files Claude Code loads, Claude
// Code's transcript and Codex's rollout as they grow, and the news that has a chat's context read again. Every file
// here is made up by the checks, in the shape the harnesses write. `SHELLSTAR_TEST_ONLY=context`.
extension Tests {
    static func contextReports(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("context")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        ContextReading.forget()
        contextEstimate()
        contextOwnCount()
        try claudeMemory(root)
        try claudeTranscript(root)
        try codexRollout(root)
        try contextSessions(root)
        contextNews(root)
    }

    /// One record a line, compact, as Claude Code and Codex write them.
    static func contextLines(_ records: [[String: Any]]) -> String {
        records.map { record in
            String(decoding: try! JSONSerialization.data(withJSONObject: record, options: [.withoutEscapingSlashes, .sortedKeys]), as: UTF8.self) + "\n"
        }.joined()
    }
    static func contextAppend(_ url: URL, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }
    static func contextMoment(_ text: String) -> Date {
        try! Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
    }

    // MARK: The report

    static func contextEstimate() {
        typealias Part = ContextReport.Part
        let at = contextMoment("2026-12-20T09:00:00.000Z")
        check(ContextReport.tokens(characters: 0) == 0 && ContextReport.tokens(characters: 1) == 1 && ContextReport.tokens(characters: 4) == 1
              && ContextReport.tokens(characters: 5) == 2, "Four characters make a token, and a part of one counts as one")
        let rest: [ContextReport.Kind] = [.systemPrompt, .systemTools, .mcpTools, .skills]
        let report = ContextReport.estimate(total: 10_000, window: 40_000, fixed: 3_000, memory: [.init(name: "/a/CLAUDE.md", tokens: 200), .init(name: "/b/CLAUDE.md", tokens: 300)],
                                            messages: 3_000, results: 1_000, rest: rest, source: .claudeTranscript, at: at)
        check(report.categories == [
                Part(kind: .other, tokens: 2_500, exact: false, includes: rest),
                Part(kind: .memoryFiles, tokens: 500, exact: false, items: [.init(name: "/b/CLAUDE.md", tokens: 300), .init(name: "/a/CLAUDE.md", tokens: 200)]),
                Part(kind: .messages, tokens: 5_250, exact: false), Part(kind: .toolResults, tokens: 1_750, exact: false),
                Part(kind: .freeSpace, tokens: 30_000, exact: true)]
              && report.total == 10_000 && report.window == 40_000 && report.fraction == 0.25 && !report.crowded && !report.exact
              && report.source == .claudeTranscript && report.measuredAt == at,
              "An estimate: the fixed part less the memory files is the system prompt and the tools, and the rest of the exact total is shared "
              + "between the messages and the tool results by their characters. What is left of the window is no estimate")
        let used = report.categories.filter(\.kind.used).reduce(0) { $0 + $1.tokens }
        check(used == report.total && report.tokens(.toolResults) == 1_750 && report.tokens(.skills) == 0, "The parts add up to the total")
        let tight = ContextReport.estimate(total: 1_000, window: nil, fixed: 5_000, memory: [.init(name: "/CLAUDE.md", tokens: 2_000)],
                                           messages: 0, results: 0, rest: rest, source: .claudeTranscript, at: at)
        check(tight.categories.map(\.kind) == [.memoryFiles] && tight.tokens(.memoryFiles) == 1_000 && tight.fraction == nil && !tight.crowded,
              "No part is larger than the total, a part of no tokens is left out, and without a window there is no free space")
        let talk = ContextReport.estimate(total: 900, window: 1_000, fixed: 100, memory: [], messages: 0, results: 0, rest: rest,
                                          source: .codexRollout, at: at)
        check(talk.tokens(.messages) == 800 && talk.tokens(.toolResults) == 0 && talk.tokens(.freeSpace) == 100 && talk.crowded,
              "A conversation of no characters is all messages, and one of 90% of the window is almost full")
    }

    static func contextOwnCount() {
        let at = contextMoment("2026-12-20T09:00:00.000Z")
        let counted: [(name: String, tokens: Int)] = [
            ("System prompt", 2_600), ("system_tools", 13_400), ("MCP tools", 41_100), ("mcp_instructions", 300), ("Memory files", 2_400),
            ("Skills", 900), ("Messages", 8_000), ("system_tools_deferred", 5_000), ("MCP tools (deferred)", 7_000), ("Custom agents", 200),
            ("Free space", 86_100), ("Autocompact buffer", 45_000),
        ]
        let own = ContextReport.claudeCode(counted, toolResults: 3_000, at: at)
        check(own?.categories.map(\.kind) == [.systemPrompt, .systemTools, .mcpTools, .memoryFiles, .skills, .messages, .toolResults, .other,
                                               .freeSpace, .autoCompactBuffer]
              && own?.tokens(.mcpTools) == 41_400 && own?.tokens(.messages) == 5_000 && own?.tokens(.toolResults) == 3_000
              && own?.tokens(.other) == 200 && own?.total == 68_900 && own?.window == 200_000 && own?.exact == true && own?.source == .claudeCode,
              "Claude Code's own count, by its names or its ids: exact, without the tools it holds back, and its window is what is used, free and kept back")
        check(ContextReport.claudeCode(counted, window: 1_000_000, at: at)?.window == 1_000_000
              && ContextReport.claudeCode([("Messages", 10)], at: at)?.window == nil
              && ContextReport.claudeCode([("Free space", 10)], at: at) == nil && ContextReport.claudeCode([], at: at) == nil,
              "A window that Claude Code says wins, one it does not say is not made up, and a count of nothing used is none")
        check(ContextReport.kind(claude: "Auto-compact buffer") == .autoCompactBuffer && ContextReport.kind(claude: "compact_buffer") == .autoCompactBuffer
              && ContextReport.kind(claude: "memory_files") == .memoryFiles && ContextReport.kind(claude: "Something new") == .other
              && ContextReport.kind(claude: "mcp_tools_deferred") == nil,
              "A category Claude Code adds later is counted as other")
    }

    // MARK: Claude Code's memory files

    static func claudeMemory(_ root: URL) throws {
        let base = root.appendingPathComponent("claude-memory")
        let managed = base.appendingPathComponent("managed"), config = base.appendingPathComponent("config")
        let projects = base.appendingPathComponent("projects"), top = base.appendingPathComponent("top")
        let work = top.appendingPathComponent("work"), app = work.appendingPathComponent("app")
        func write(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func text(_ head: String, _ length: Int) -> String { head + String(repeating: "m", count: length - head.utf16.count) }
        try write(managed.appendingPathComponent("CLAUDE.md"), text("Company rules\n", 100))
        try write(config.appendingPathComponent("CLAUDE.md"), text("Mine\n", 200))
        try write(config.appendingPathComponent("rules/style.md"), text("Style\n", 50))
        // A rule for some paths only is loaded when Claude Code works on those, not at the start.
        try write(config.appendingPathComponent("rules/web.md"), "---\npaths:\n  - \"src/**/*.ts\"\n---\nOnly for TypeScript\n")
        // The folder the walk up stops at is not read.
        try write(top.appendingPathComponent("CLAUDE.md"), text("Above\n", 999))
        try write(work.appendingPathComponent("CLAUDE.md"), text("Work: see @shared/AGENTS.md\n", 300))
        try write(work.appendingPathComponent("shared/AGENTS.md"), text("Shared\n", 120))
        // Imports: a path after `@`, relative to the file, not in code, not an address, each file once, five files deep.
        let main = "Read @AGENTS.md and @docs/style.md, also @settings.json.\nMail me@example.com about `@inline.md`.\n```\n@fenced.md\n```\n"
        try write(app.appendingPathComponent("CLAUDE.md"), text(main, 400))
        try write(app.appendingPathComponent("AGENTS.md"), text("Agents @CLAUDE.md @deep/one.md\n", 500))
        try write(app.appendingPathComponent("docs/style.md"), text("Docs\n", 60))
        try write(app.appendingPathComponent("settings.json"), String(repeating: "j", count: 70))
        for name in ["inline.md", "fenced.md"] { try write(app.appendingPathComponent(name), "Never") }
        let deep = ["one", "two", "three", "four", "five"]
        for (index, name) in deep.enumerated() {
            let next = index + 1 < deep.count ? " @\(deep[index + 1]).md" : ""
            try write(app.appendingPathComponent("deep/\(name).md"), text("Deep\(next)\n", 30))
        }
        try write(app.appendingPathComponent(".claude/CLAUDE.md"), text("Hidden\n", 80))
        try write(app.appendingPathComponent("CLAUDE.local.md"), text("Local\n", 90))
        try write(app.appendingPathComponent(".claude/rules/tests.md"), text("Tests\n", 40))
        // The auto memory's index: only its first 200 lines are loaded.
        let index = (1 ... 250).map { "- line \($0)" }.joined(separator: "\n")
        try write(projects.appendingPathComponent(Sessions.folderName(app.path) + "/memory/MEMORY.md"), index)

        let files = ClaudeMemory.files(for: app.path, config: config, managed: managed, projects: projects, top: top.path)
        func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        let first = index.split(separator: "\n").prefix(200).joined(separator: "\n").utf16.count
        let expected: [(URL, Int)] = [
            (managed.appendingPathComponent("CLAUDE.md"), 100), (config.appendingPathComponent("CLAUDE.md"), 200),
            (config.appendingPathComponent("rules/style.md"), 50),
            (work.appendingPathComponent("CLAUDE.md"), 300), (work.appendingPathComponent("shared/AGENTS.md"), 120),
            (app.appendingPathComponent("CLAUDE.md"), 400), (app.appendingPathComponent("AGENTS.md"), 500),
            (app.appendingPathComponent("deep/one.md"), 30), (app.appendingPathComponent("deep/two.md"), 30),
            (app.appendingPathComponent("deep/three.md"), 30), (app.appendingPathComponent("deep/four.md"), 30),
            (app.appendingPathComponent("docs/style.md"), 60), (app.appendingPathComponent("settings.json"), 70),
            (app.appendingPathComponent(".claude/CLAUDE.md"), 80), (app.appendingPathComponent("CLAUDE.local.md"), 90),
            (app.appendingPathComponent(".claude/rules/tests.md"), 40),
            (projects.appendingPathComponent(Sessions.folderName(app.path) + "/memory/MEMORY.md"), first),
        ]
        check(files == expected.map { ClaudeMemory.File(path: path($0.0), characters: $0.1) },
              "Claude Code's memory files: the administrator's, the person's and their rules, those of the folder and the folders above it with what "
              + "they import, five files deep, the folder's rules and the first 200 lines of the auto memory. Each file once, by its size")
        check(ClaudeMemory.files(for: "relative/folder", config: base.appendingPathComponent("none"), managed: base.appendingPathComponent("none"),
                                 projects: projects, top: top.path).isEmpty,
              "A folder that is not a path has none, and folders without the files have none")
    }

    // MARK: Claude Code's transcript

    static func claudeTranscript(_ root: URL) throws {
        let url = root.appendingPathComponent("claude-transcript.jsonl")
        let memory = [ClaudeMemory.File(path: "/p/CLAUDE.md", characters: 400)]
        func report() -> ContextReport? { ContextReading.claude(transcript: url, folder: "/p", window: 32_768, memory: { _ in memory }) }
        func reply(_ id: String, model: String = "Qwen4-35B-A3B-oQ6e-mtp", sidechain: Bool = false, at: String = "2026-12-20T09:00:00.000Z",
                   _ content: [[String: Any]], input: Int, created: Int = 0, read: Int = 0) -> [String: Any] {
            ["type": "assistant", "isSidechain": sidechain, "timestamp": at,
             "message": ["id": id, "model": model, "role": "assistant", "content": content,
                         "usage": ["input_tokens": input, "cache_creation_input_tokens": created, "cache_read_input_tokens": read, "output_tokens": 30]]]
        }
        func said(_ text: String) -> [String: Any] {
            ["type": "user", "isSidechain": false, "message": ["role": "user", "content": text]]
        }
        let prompt = "Fix the login redirect " + String(repeating: "x", count: 377)
        try contextLines([
            ["type": "permission-mode", "permissionMode": "default"],
            said(prompt),
            // Each part of a reply is a record of its own, with the same id and the same counts. Thinking is not sent again.
            reply("msg_1", [["type": "thinking", "thinking": String(repeating: "t", count: 900)]], input: 4, created: 6_000),
            reply("msg_1", [["type": "tool_use", "id": "toolu_1", "name": "Read", "input": ["file_path": "/x/a.swift"]]], input: 4, created: 6_000),
            ["type": "user", "isSidechain": false, "toolUseResult": ["file": ["content": String(repeating: "r", count: 5_000)]],
             "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "toolu_1",
                                                      "content": [["type": "text", "text": String(repeating: "y", count: 2_000)]]]]]],
            // A helper's reply, Claude Code's note in place of a reply, and a record of another kind are not the conversation's.
            reply("msg_s", sidechain: true, [["type": "text", "text": String(repeating: "z", count: 5_000)]], input: 99_999),
            reply("msg_e", model: "<synthetic>", [["type": "text", "text": "API Error: 500"]], input: 1),
            ["type": "file-history-snapshot", "snapshot": ["note": ["type": "user", "message": ["content": String(repeating: "q", count: 3_000)]]]],
            reply("msg_2", at: "2026-12-20T09:01:30.500Z", [["type": "text", "text": "Done."]], input: 10, created: 700, read: 6_004),
        ]).write(to: url, atomically: true, encoding: .utf8)
        // The first request took 6,004 tokens, its prompt 100 of them: the rest is the system prompt, the tools and the memory
        // files. The newest took 6,714. Before it the conversation had 430 characters of messages and tool calls and 2,000 of results.
        let first = report()
        check(first?.total == 6_714 && first?.window == 32_768 && first?.source == .claudeTranscript
              && first?.measuredAt == contextMoment("2026-12-20T09:01:30.500Z")
              && first?.categories == [
                ContextReport.Part(kind: .other, tokens: 5_804, exact: false, includes: [.systemPrompt, .systemTools, .mcpTools, .skills]),
                ContextReport.Part(kind: .memoryFiles, tokens: 100, exact: false, items: [.init(name: "/p/CLAUDE.md", tokens: 100)]),
                ContextReport.Part(kind: .messages, tokens: 143, exact: false), ContextReport.Part(kind: .toolResults, tokens: 667, exact: false),
                ContextReport.Part(kind: .freeSpace, tokens: 26_054, exact: true)],
              "Claude Code's total is what its newest request read, the input and the cache. The system prompt and the tools are what the first "
              + "request took beyond its prompt; the memory files their size; the rest is shared between messages and tool results")

        // The next read goes on where the last one stopped: a change in what was read before is not seen.
        let size = try fm.attributesOfItem(atPath: url.path)[.size] as! Int
        var tally = ContextTally(.claude)
        check(tally.read(url) && tally.offset == UInt64(size) && !tally.read(url), "A tally reads the file to its end once, and then nothing that is not new")
        let written = try Data(contentsOf: url), old = Data(#""cache_creation_input_tokens":6000"#.utf8)
        let place = try written.range(of: old).map { written.distance(from: written.startIndex, to: $0.lowerBound) } ?? { throw CocoaError(.fileReadCorruptFile) }()
        let patch = try FileHandle(forWritingTo: url)
        try patch.seek(toOffset: UInt64(place))
        try patch.write(contentsOf: Data(#""cache_creation_input_tokens":9000"#.utf8))
        try patch.close()
        try contextAppend(url, contextLines([said("Next"), reply("msg_3", [["type": "text", "text": "Ok"]], input: 20, created: 100, read: 6_714)]))
        let next = report()
        check(next?.total == 6_834 && next?.tokens(.other) == 5_804 && next?.tokens(.messages) == 167 && next?.tokens(.toolResults) == 763,
              "Only what was written since is read: the first request still counts as it was read")
        let grown = try fm.attributesOfItem(atPath: url.path)[.size] as! Int
        check(tally.read(url) && tally.offset == UInt64(grown), "The tally reads on from where it stopped")

        // A record that is still being written waits for its end.
        let half = contextLines([said("half")])
        try contextAppend(url, String(half.dropLast(6)))
        check(report() == next && !tally.read(url) && tally.offset == UInt64(grown), "Half a record is not read")
        try contextAppend(url, String(half.suffix(6)) + contextLines([reply("msg_4", [], input: 6, read: 6_900)]))
        check(report()?.total == 6_906 && report()?.tokens(.messages) == 182 && tally.read(url), "Its end is")

        // A compacted conversation has no count until its next request, and then starts over from the summary.
        try contextAppend(url, contextLines([["type": "system", "subtype": "compact_boundary", "content": "Conversation compacted",
                                              "compactMetadata": ["trigger": "manual", "preTokens": 6_906]]]))
        check(report() == nil, "After a compact the context is not known until the next request")
        try contextAppend(url, contextLines([
            ["type": "user", "isCompactSummary": true, "message": ["role": "user", "content": String(repeating: "s", count: 800)]],
            reply("msg_5", [["type": "text", "text": "Back"]], input: 5_000),
        ]))
        let compacted = report()
        check(compacted?.total == 5_000 && compacted?.tokens(.other) == 4_700 && compacted?.tokens(.memoryFiles) == 100
              && compacted?.tokens(.messages) == 200 && compacted?.tokens(.toolResults) == 0,
              "The first request after it measures the fixed part again")

        // Another file in the same place, and the same file cut short, are read from their start.
        try contextLines([said(String(repeating: "n", count: 40_000)), reply("msg_9", [], input: 12_000)])
            .write(to: url, atomically: true, encoding: .utf8)
        check(report()?.total == 12_000 && report()?.tokens(.other) == 1_900 && report()?.tokens(.messages) == 10_000,
              "A transcript that was replaced is read anew")
        let cut = try FileHandle(forWritingTo: url)
        try cut.truncate(atOffset: 0)
        try cut.write(contentsOf: Data(contextLines([said("Short"), reply("msg_10", [], input: 800)]).utf8))
        try cut.close()
        check(report()?.total == 800 && report()?.tokens(.messages) == 2, "And so is one that was cut short")
        let empty = root.appendingPathComponent("claude-no-reply.jsonl")
        try contextLines([said("Just asked")]).write(to: empty, atomically: true, encoding: .utf8)
        check(ContextReading.claude(transcript: empty, folder: "/p", window: nil, memory: { _ in [] }) == nil
              && ContextReading.claude(transcript: root.appendingPathComponent("gone.jsonl"), folder: "/p", window: nil, memory: { _ in [] }) == nil,
              "A conversation without a reply, or without a file, has no report")
    }

    // MARK: Codex's rollout

    static func codexRollout(_ root: URL) throws {
        let url = root.appendingPathComponent("rollout-2026-12-20T09-00-00-01a27400-0000-7000-8000-000000000001.jsonl")
        func item(_ payload: [String: Any]) -> [String: Any] { ["type": "response_item", "timestamp": "2026-12-20T09:00:00.000Z", "payload": payload] }
        func message(_ role: String, _ text: String) -> [String: Any] {
            item(["type": "message", "role": role, "content": [["type": role == "assistant" ? "output_text" : "input_text", "text": text]]])
        }
        func count(_ total: Int, reasoning: Int = 0, window: Int? = 258_400, at: String = "2026-12-20T09:02:00.000Z") -> [String: Any] {
            var info: [String: Any] = ["total_token_usage": ["input_tokens": 90_000, "output_tokens": 9_999, "total_tokens": 99_999],
                                       "last_token_usage": ["input_tokens": total - 600, "cached_input_tokens": 8_000, "output_tokens": 600,
                                                            "reasoning_output_tokens": reasoning, "total_tokens": total]]
            if let window { info["model_context_window"] = window }
            return ["type": "event_msg", "timestamp": at, "payload": ["type": "token_count", "info": info]]
        }
        let head = "# AGENTS.md instructions for /Users/a/shop\n\n<INSTRUCTIONS>\n"
        let agents = head + String(repeating: "a", count: 1_200 - head.utf16.count - 16) + "\n</INSTRUCTIONS>"
        check(agents.utf16.count == 1_200, "The made-up AGENTS.md is 1,200 characters")
        try contextLines([
            ["type": "session_meta", "payload": ["id": "01a27400-0000-7000-8000-000000000001", "cwd": "/Users/a/shop",
                                                 "instructions": String(repeating: "i", count: 800)]],
            // Codex's own instructions and its note of the folder are with the system prompt. AGENTS.md is a memory file.
            message("developer", "<permissions instructions>" + String(repeating: "d", count: 3_000)),
            message("user", agents),
            message("user", "<environment_context>" + String(repeating: "e", count: 500)),
            ["type": "event_msg", "payload": ["type": "token_count", "info": NSNull(), "rate_limits": ["primary": ["used_percent": 4]]]],
            message("user", String(repeating: "p", count: 400)),
            item(["type": "reasoning", "summary": [], "encrypted_content": String(repeating: "c", count: 4_000)]),
            item(["type": "function_call", "name": "shell", "arguments": #"{"command":["ls"]}"#, "call_id": "call_1"]),
            item(["type": "function_call_output", "call_id": "call_1", "output": String(repeating: "o", count: 1_600)]),
            ["type": "event_msg", "payload": ["type": "agent_message", "message": String(repeating: "w", count: 4_000)]],
            message("assistant", "Done"),
            count(9_600, reasoning: 200),
            ["type": "turn_context", "payload": ["model": "Qwen4-35B-A3B-oQ6e-mtp", "effort": "high"]],
        ]).write(to: url, atomically: true, encoding: .utf8)
        // The first count took 9,600 tokens, 200 of them the reply's reasoning, and the file held 3,227 characters: 807 tokens.
        let first = ContextReading.codex(rollout: url, window: 131_072)
        check(first?.total == 9_600 && first?.window == 258_400 && first?.source == .codexRollout
              && first?.measuredAt == contextMoment("2026-12-20T09:02:00.000Z")
              && first?.categories == [
                ContextReport.Part(kind: .other, tokens: 8_793, exact: false, includes: [.systemPrompt, .systemTools, .mcpTools]),
                ContextReport.Part(kind: .memoryFiles, tokens: 300, exact: false, items: [.init(name: "/Users/a/shop/AGENTS.md", tokens: 300)]),
                ContextReport.Part(kind: .messages, tokens: 107, exact: false), ContextReport.Part(kind: .toolResults, tokens: 400, exact: false),
                ContextReport.Part(kind: .freeSpace, tokens: 248_800, exact: true)],
              "Codex's total and window are its newest request's own, not the sum over the conversation. AGENTS.md and the messages are "
              + "estimated, and the rest, the system prompt, the tools and the reasoning, is other")
        try contextAppend(url, contextLines([message("user", String(repeating: "q", count: 800)), count(10_000)]))
        let next = ContextReading.codex(rollout: url, window: nil)
        check(next?.total == 10_000 && next?.tokens(.other) == 8_593 && next?.tokens(.messages) == 480 && next?.tokens(.toolResults) == 627,
              "The next count is read from where the last read stopped")
        // After a compact Codex keeps the summary, and AGENTS.md as it was given at the start.
        try contextAppend(url, contextLines([["type": "compacted", "payload": ["message": String(repeating: "s", count: 600)]]]))
        check(ContextReading.codex(rollout: url, window: nil) == nil, "After a compact the context is not known until the next count")
        try contextAppend(url, contextLines([count(3_000)]))
        let compacted = ContextReading.codex(rollout: url, window: nil)
        check(compacted?.total == 3_000 && compacted?.tokens(.memoryFiles) == 200 && compacted?.tokens(.other) == 2_650
              && compacted?.tokens(.messages) == 150, "Then the fixed part is measured again")
        let bare = root.appendingPathComponent("rollout-bare.jsonl")
        try contextLines([message("user", "Hi"), count(2_000, window: nil)]).write(to: bare, atomically: true, encoding: .utf8)
        check(ContextReading.codex(rollout: bare, window: 131_072)?.window == 131_072
              && ContextReading.codex(rollout: bare, window: nil)?.tokens(.freeSpace) == 0,
              "A count without Codex's window takes the one the app knows, and without either there is no free space")
    }

    // MARK: The conversation under a chat

    static func contextSessions(_ root: URL) throws {
        // Codex: the conversation by its id, from its list.
        let codex = root.appendingPathComponent("codex-home"), day = codex.appendingPathComponent("sessions/2026/12/20")
        try fm.createDirectory(at: day, withIntermediateDirectories: true)
        let session = "01a27400-0000-7000-8000-000000000002"
        let rollout = day.appendingPathComponent("rollout-2026-12-20T09-00-00-\(session).jsonl")
        try contextLines([
            ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "Hello"]]]],
            ["type": "event_msg", "payload": ["type": "token_count", "info": ["last_token_usage": ["total_tokens": 4_000], "model_context_window": 64_000]]],
        ]).write(to: rollout, atomically: true, encoding: .utf8)
        let list = database(codex.appendingPathComponent("state_5.sqlite"), [
            "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT NOT NULL)",
            "INSERT INTO threads VALUES ('\(session)', '\(rollout.path)')",
        ])
        sqlite3_close(list)
        check(CodexStore.context(of: session, window: nil, in: codex)?.total == 4_000
              && CodexStore.context(of: session, window: nil, in: codex)?.window == 64_000
              && CodexStore.context(of: "01a27400-0000-7000-8000-000000000003", window: nil, in: codex) == nil
              && CodexStore.context(of: "not-an-id", window: nil, in: codex) == nil
              && CodexStore.rollout(of: session, in: codex)?.path == rollout.path,
              "A Codex conversation is found by its id in Codex's list")

        // Claude Code: the conversation that the process lists as its own, in the folder it runs in.
        let records = root.appendingPathComponent("claude-live"), registry = records.appendingPathComponent("sessions")
        let projects = records.appendingPathComponent("projects"), folder = records.appendingPathComponent("app")
        let id = "6b1f3c2a-1111-4222-8333-444455556666"
        // A chat's shell is a process below the app's, never the app itself.
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sleep")
        shell.arguments = ["30"]
        try shell.run()
        defer { shell.terminate() }
        guard let leader = ProcessTree.entry(shell.processIdentifier) else { fatalError("FAILED: The stand-in for a chat's shell is listed") }
        try fm.createDirectory(at: registry, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = projects.appendingPathComponent(Sessions.folderName(folder.path))
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        try contextLines([["pid": Int(leader.pid), "sessionId": id, "cwd": folder.path, "startedAt": Int(Date().timeIntervalSince1970 * 1000)]])
            .write(to: registry.appendingPathComponent("\(leader.pid).json"), atomically: true, encoding: .utf8)
        try contextLines([
            ["type": "user", "message": ["role": "user", "content": "Hello"]],
            ["type": "assistant", "message": ["id": "msg_1", "model": "m", "content": [], "usage": ["input_tokens": 3_000, "cache_read_input_tokens": 1_000]]],
        ]).write(to: place.appendingPathComponent(id + ".jsonl"), atomically: true, encoding: .utf8)
        let live = LiveSession.context(of: leader, window: 8_192, registry: registry, root: projects)
        check(live?.total == 4_000 && live?.window == 8_192 && live?.source == .claudeTranscript
              && LiveSession.context(of: leader, window: nil, registry: records.appendingPathComponent("none"), root: projects) == nil,
              "A Claude Code chat's report is its running conversation's, with the window the app knows")
    }

    // MARK: When a chat's context is read again

    static func contextNews(_ root: URL) {
        let chats = OpenChats()
        chats.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in }, notify: { _ in }, withdraw: { _ in })
        var counted: [OpenChat.ID] = []
        chats.counted = { counted.append($0.id) }
        let chat = OpenChat.still(folder: root.path, model: "m", tool: "claude", phase: .running)
        chats.add(chat)
        chat.hookReported(HookReport(context: 1_200, totalInput: 5_000, totalOutput: 300))
        chat.hookReported(HookReport(state: .working))
        chat.hookReported(HookReport(input: 40, output: 4))
        chat.hookReported(HookReport(state: .done, context: 1_300))
        check(counted == [chat.id, chat.id], "A request's count from the hooks or the status line has the chat's context read again, and nothing else does")
        let waiting = OpenChat.still(folder: root.path, model: "m", tool: "codex", phase: .starting)
        chats.add(waiting)
        waiting.hookReported(HookReport(context: 900))
        check(counted.count == 2, "Nor does a count for a chat that does not run")
    }
}
