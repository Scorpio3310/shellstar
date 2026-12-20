import Foundation
import SQLite3
import SwiftUI
import Synchronization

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
        contextPanels()
        try contextFiles(root)
        try contextStatusItem()
        try await contextChatMode(root)
        try contextUsageReports()
        try await contextChatModeExact(root)
        try await contextChatModeStale(root)
        try contextActions(root)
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
                // Of the messages' 430 characters the call to Read took 30, the prompt 400, and the reply only thought.
                ContextReport.Part(kind: .messages, tokens: 143, exact: false, items: [.init(name: "Tool calls", tokens: 10, count: 1),
                                                                                       .init(name: "User", tokens: 133)]),
                ContextReport.Part(kind: .toolResults, tokens: 667, exact: false),
                ContextReport.Part(kind: .freeSpace, tokens: 26_054, exact: true)],
              "Claude Code's total is what its newest request read, the input and the cache. The system prompt and the tools are what the first "
              + "request took beyond its prompt; the memory files their size; the rest is shared between messages and tool results, and the "
              + "messages between the tool calls, the replies and the prompts")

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
              && first?.measuredAt == contextMoment("2026-12-20T09:02:00.000Z") && first?.harnessWindow == true
              && first?.categories == [
                ContextReport.Part(kind: .other, tokens: 8_793, exact: false, includes: [.systemPrompt, .systemTools, .mcpTools]),
                ContextReport.Part(kind: .memoryFiles, tokens: 300, exact: false, items: [.init(name: "/Users/a/shop/AGENTS.md", tokens: 300)]),
                ContextReport.Part(kind: .messages, tokens: 107, exact: false, items: [.init(name: "Tool calls", tokens: 6, count: 1),
                                                                                       .init(name: "Assistant", tokens: 1), .init(name: "User", tokens: 100)]),
                ContextReport.Part(kind: .toolResults, tokens: 400, exact: false),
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

    // MARK: The popover

    /// A Claude Code count as `/context` gives it, for the popover's rows: what the mock of the popover shows.
    static func contextOwnReport(_ at: Date, folder: String = "/Users/someone/Sites/coffee-store") -> ContextReport {
        ContextReport.claudeCode([("System prompt", 3_100), ("System tools", 14_600), ("MCP tools", 9_800), ("Memory files", 2_400), ("Skills", 1_100),
                                  ("Messages", 23_000), ("Free space", 44_072), ("Autocompact buffer", 33_000)],
                                 window: 131_072, toolResults: 14_200,
                                 servers: [.init(name: "context7", tokens: 3_900, count: 2), .init(name: "shellstar-browser", tokens: 5_900, count: 14)],
                                 memory: [.init(name: folder + "/CLAUDE.md", tokens: 1_800), .init(name: home + "/.claude/CLAUDE.md", tokens: 600)],
                                 at: at)!
    }
    /// The estimate from a transcript or a rollout, of the same conversation.
    static func contextEstimateReport(_ at: Date, codex: Bool = false, total: Int = 54_000, window: Int? = 131_072,
                                      folder: String = "/Users/someone/Sites/coffee-store") -> ContextReport {
        let memory: [ContextReport.Item] = codex ? [.init(name: folder + "/AGENTS.md", tokens: 1_200)]
            : [.init(name: folder + "/CLAUDE.md", tokens: 1_800), .init(name: home + "/.claude/CLAUDE.md", tokens: 600)]
        return ContextReport.estimate(total: total, window: window, fixed: codex ? 12_900 : 31_000, memory: memory, messages: 35_000, results: 57_000,
                                      rest: codex ? [.systemPrompt, .systemTools, .mcpTools] : [.systemPrompt, .systemTools, .mcpTools, .skills],
                                      source: codex ? .codexRollout : .claudeTranscript, at: at,
                                      talk: ContextReport.Talk(user: 9_600, assistant: 17_000, calls: 8_400, count: 19), harnessWindow: codex)
    }
    static func contextFacts(_ tool: String = "claude", window: Int? = 131_072, busy: Bool = false, chatMode: Bool = false, running: Bool = true,
                             files: Bool = true) -> ContextPanel.Facts {
        let folder = "/Users/someone/Sites/coffee-store"
        return ContextPanel.Facts(tool: tool, model: "Qwen4-35B-A3B", engine: "oMLX", engineWindow: window, tokens: 0, folder: folder,
                                  running: running, chatMode: chatMode, busy: busy,
                                  memoryFile: files ? folder + "/" + ContextFiles.memoryName(tool) : nil,
                                  mcpFile: files ? (tool == "codex" ? home + "/.codex/config.toml" : folder + "/.mcp.json") : nil)
    }

    static func contextPanels() {
        let at = contextMoment("2026-12-20T13:06:12.000Z"), clock = at.formatted(ContextPanel.clock)
        // Claude Code's own count: every part exact, the MCP tools by their servers, the memory files by their paths.
        let own = ContextPanel.make(contextOwnReport(at), contextFacts())
        check(own.percent == "41%" && own.headline == "54,000 of 131,072 tokens" && !own.crowded && !own.totalTag
              && own.subtitle == "Claude Code · Qwen4-35B-A3B",
              "The popover's heading: the share of the window, the tokens of the window, the harness and the model")
        check(own.rows.map(\.id) == ["systemPrompt", "systemTools", "mcpTools", "memoryFiles", "skills", "messages"]
              && own.rows.map(\.title) == ["System prompt", "System tools", "MCP tools", "Memory files", "Skills", "Messages"]
              && own.rows.map(\.tokens) == [3_100, 14_600, 9_800, 2_400, 1_100, 23_000] && own.rows.allSatisfy { $0.exact == true }
              && own.rows.map { ContextPanel.tokens($0.tokens) } == ["3.0K", "14.3K", "9.6K", "2.3K", "1.1K", "22.5K"]
              && own.rows.compactMap { $0.share.map(ContextPanel.share) } == ["2.4%", "11.1%", "7.5%", "1.8%", "0.8%", "17.5%"],
              "A row for each part of Claude Code's count, in the order it fills the context, with its tokens, its share of the window and Exact")
        check(own.row("mcpTools")?.children.map(\.title) == ["shellstar-browser", "context7"] && own.row("mcpTools")?.children.map(\.detail) == ["14 tools", "2 tools"]
              && own.row("memoryFiles")?.children.map(\.title) == ["CLAUDE.md", "~/.claude/CLAUDE.md"]
              && own.row("messages")?.children.map(\.title) == ["Tool results", "Prompts, replies and tool calls"]
              && own.row("messages")?.children.map(\.tokens) == [14_200, 8_800] && own.allRows.filter { $0.kind == nil }.allSatisfy { $0.exact == nil },
              "Opened, MCP tools has its servers with their tools, Memory files the files, the project's from the project, and Messages its tool results")
        check(own.room.map(\.title) == ["Free space", "Auto-compact buffer"] && own.room.map(\.tokens) == [44_072, 33_000]
              && own.segments.map(\.kind) == [.systemPrompt, .systemTools, .mcpTools, .memoryFiles, .skills, .messages, .freeSpace, .autoCompactBuffer]
              && own.segments.reduce(0) { $0 + $1.tokens } == 131_072,
              "Under them the free space and the room kept for compacting, which the bar ends with")
        check(own.footer == ["Window 131,072 tokens from oMLX; Claude Code agrees.", "Auto-compact at 98,072 (75%) · counted by Claude Code at \(clock)"],
              "The footer: where the window comes from, where compacting starts, and when Claude Code counted")

        // The estimate from Claude Code's transcript: the total is exact, the parts are not.
        let estimate = ContextPanel.make(contextEstimateReport(at), contextFacts())
        let messages = estimate.row("messages")
        check(estimate.rows.map(\.title) == ["System prompt and tools", "Memory files", "Messages"] && estimate.totalTag
              && estimate.rows.allSatisfy { $0.exact == false } && estimate.room.map(\.title) == ["Free space"] && estimate.room.first?.exact == true
              && estimate.footer.last == "Only the total is exact; parts are estimated · updated \(clock)",
              "An estimate: the system prompt and the tools in one row, every part ≈ Estimate, the total and the free space exact")
        check(messages?.children.map(\.title) == ["Tool results", "Tool calls", "Assistant", "User"] && messages?.children[1].detail == "19 calls"
              && messages?.children.reduce(0) { $0 + $1.tokens } == messages?.tokens && messages?.tokens == 23_000,
              "Opened, Messages has the tool results, the tool calls and how many, the model's replies and the person's prompts, which add up to it")

        // Codex: its own window, the engine's agreeing or not, and AGENTS.md.
        let codex = ContextPanel.make(contextEstimateReport(at, codex: true, total: 61_300), contextFacts("codex"))
        check(codex.subtitle == "Codex · Qwen4-35B-A3B" && codex.percent == "47%" && codex.totalTag && codex.memory.title == "Open AGENTS.md"
              && codex.row("memoryFiles")?.children.map(\.title) == ["AGENTS.md"]
              && codex.footer == ["Window 131,072 tokens from oMLX; Codex agrees.", "Only the total is exact; parts are estimated · updated \(clock)"],
              "Codex's popover: only the total is exact, its window agrees with the engine's, and its memory file is AGENTS.md")
        check(ContextPanel.make(contextEstimateReport(at, codex: true), contextFacts("codex", window: 262_144)).footer.first
              == "Window 131,072 tokens from Codex; oMLX lists 262,144."
              && ContextPanel.make(contextEstimateReport(at, codex: true), contextFacts("codex", window: nil)).footer.first == "Window 131,072 tokens from Codex."
              && ContextPanel.make(contextEstimateReport(at), contextFacts(window: 131_072)).footer.first == "Window 131,072 tokens from oMLX.",
              "A window Codex says that the engine does not list, or lists otherwise, is said as such")

        // Almost full, and a window that is not known.
        let full = ContextPanel.make(contextEstimateReport(at, total: 111_412), contextFacts())
        let short = ContextPanel.make(contextEstimateReport(at, total: 111_000), contextFacts())
        check(full.crowded && full.percent == "85%" && !short.crowded && short.percent == "85%" && ContextReport.Kind.allCases.count == 10,
              "From 85% of the window on, the popover says that the context is almost full, as the status bar does")
        let unknown = ContextPanel.make(contextEstimateReport(at, window: nil), contextFacts(window: nil))
        check(unknown.percent == nil && unknown.headline == "54,000 tokens" && unknown.rows.allSatisfy { $0.share == nil } && unknown.room.isEmpty
              && unknown.footer.first == "The model's context window is not known." && unknown.fraction == nil
              && unknown.segments.reduce(0) { $0 + $1.tokens } == 54_000,
              "Without a window: the tokens alone, no shares, no free space, and the bar over the total")

        // Before a report: the status bar's tokens, and nothing on what fills them.
        var waiting = contextFacts()
        waiting.tokens = 20_000
        let none = ContextPanel.make(nil, waiting)
        check(none.total == 20_000 && none.rows.isEmpty && none.room.map(\.tokens) == [111_072] && !none.totalTag
              && none.footer == ["Window 131,072 tokens from oMLX.", "What fills it is read after the next reply"],
              "A chat whose file has not been read yet shows the status bar's total and the free space")
        let chat = ContextReport.total(54_000, window: 131_072, harnessWindow: true, at: at)
        let chatMode = ContextPanel.make(chat, contextFacts(window: nil, chatMode: true))
        check(chat?.source == .total && chat?.exact == true && chat?.categories == [ContextReport.Part(kind: .freeSpace, tokens: 77_072, exact: true)]
              && ContextReport.total(0, window: 1_000, at: at) == nil && ContextReport.total(10, window: nil, at: at)?.categories == []
              && chatMode.rows.isEmpty && chatMode.percent == "41%"
              && chatMode.footer == ["Window 131,072 tokens from Claude Code.", "Claude Code says what fills it between turns · updated \(clock)"]
              && ContextPanel.make(chat, contextFacts("codex", window: nil, chatMode: true)).footer.last
                == "The Chat view reports the total alone · updated \(clock)",
              "In the Chat view the engine's count is the total alone until Claude Code says its parts, and the window the harness said")

        // The buttons.
        check(own.compact.enabled && own.note == nil && own.compact.help.hasPrefix("Types /compact into the chat")
              && own.compact.help.hasSuffix("Press Return to send it.")
              && own.mcp.enabled && own.mcp.title == "MCP Settings…" && own.mcp.help == "Opens .mcp.json, where Claude Code keeps the MCP servers it starts"
              && own.memory.enabled && own.memory.title == "Open CLAUDE.md"
              && codex.mcp.help == "Opens ~/.codex/config.toml, where Codex keeps the MCP servers it starts",
              "Compact, MCP Settings… and Open CLAUDE.md, each saying what it does")
        let busy = ContextPanel.make(contextOwnReport(at), contextFacts(busy: true))
        let viewed = ContextPanel.make(contextOwnReport(at), contextFacts(chatMode: true))
        let ended = ContextPanel.make(contextOwnReport(at), contextFacts(running: false))
        let bare = ContextPanel.make(contextOwnReport(at), contextFacts(files: false))
        check(!busy.compact.enabled && busy.note == "Compact works when the chat is idle." && busy.compact.help == busy.note
              && !viewed.compact.enabled && viewed.note == "Compact works in the chat's terminal."
              && !ended.compact.enabled && ended.note == "Compact works while the chat runs."
              && !bare.memory.enabled && bare.memory.help == "This project has no CLAUDE.md" && !bare.mcp.enabled
              && bare.mcp.help == "Claude Code has no file of MCP servers for this project" && bare.compact.enabled,
              "Compact waits for an idle chat in its terminal, and a file that is not there cannot be opened")
        check(ContextPanel.busy(.working) && ContextPanel.busy(.waiting(ChatCall(headline: "Asks", text: "approve")))
              && !ContextPanel.busy(.done) && !ContextPanel.busy(.idle) && !ContextPanel.busy(nil),
              "A chat at work, or waiting for the person, is not idle")
        check(ContextPanel.tokens(980) == "980" && ContextPanel.tokens(1_000) == "1000" && ContextPanel.tokens(1_024) == "1.0K"
              && ContextPanel.tokens(54_000) == "52.7K" && ContextPanel.tokens(1_234_567) == "1.2M" && ContextPanel.percent(0.004) == "<1%"
              && ContextPanel.percent(0) == "0%" && ContextPanel.share(0.0024) == "0.2%",
              "Tokens in the status bar's unit, where a K is 1,024 of them, and shares as the rows and the heading give them")
    }

    // MARK: The files the buttons open

    static func contextFiles(_ root: URL) throws {
        let base = root.appendingPathComponent("context-files"), project = base.appendingPathComponent("shop")
        let claude = base.appendingPathComponent("claude.json"), codex = base.appendingPathComponent("codex")
        try fm.createDirectory(at: project.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createDirectory(at: codex, withIntermediateDirectories: true)
        func write(_ url: URL) throws { try "x".write(to: url, atomically: true, encoding: .utf8) }
        check(ContextFiles.memory("claude", folder: project.path) == nil && ContextFiles.mcp("claude", folder: project.path, claude: claude, codex: codex) == nil
              && ContextFiles.mcp("codex", folder: project.path, claude: claude, codex: codex) == nil
              && ContextFiles.mcp("pi", folder: project.path, claude: claude, codex: codex) == nil,
              "Without the files there is nothing to open")
        try write(project.appendingPathComponent(".claude/CLAUDE.md"))
        check(ContextFiles.memory("claude", folder: project.path) == project.appendingPathComponent(".claude/CLAUDE.md").path,
              "Claude Code's CLAUDE.md may be in the project's .claude folder")
        try write(project.appendingPathComponent("CLAUDE.md"))
        try fm.createDirectory(at: project.appendingPathComponent("AGENTS.md"), withIntermediateDirectories: true)
        check(ContextFiles.memory("claude", folder: project.path) == project.appendingPathComponent("CLAUDE.md").path
              && ContextFiles.memory("codex", folder: project.path) == nil,
              "The project's own CLAUDE.md comes first, and a folder by the name is no file")
        try fm.removeItem(at: project.appendingPathComponent("AGENTS.md"))
        try write(project.appendingPathComponent("AGENTS.md"))
        try write(claude)
        try write(codex.appendingPathComponent("config.toml"))
        check(ContextFiles.memory("codex", folder: project.path) == project.appendingPathComponent("AGENTS.md").path
              && ContextFiles.mcp("claude", folder: project.path, claude: claude, codex: codex) == claude.path
              && ContextFiles.mcp("codex", folder: project.path, claude: claude, codex: codex) == codex.appendingPathComponent("config.toml").path,
              "Codex's AGENTS.md, Claude Code's own .claude.json, and Codex's config.toml")
        try write(project.appendingPathComponent(".mcp.json"))
        check(ContextFiles.mcp("claude", folder: project.path, claude: claude, codex: codex) == project.appendingPathComponent(".mcp.json").path
              && ContextFiles.claudeFile.path.hasSuffix("/claude-config/.claude.json"),
              "The project's .mcp.json comes before Claude Code's own file, which is in CLAUDE_CONFIG_DIR when that is set")
    }

    // MARK: The status bar's item

    static func contextStatusItem() throws {
        let catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let known = StatusItem.line(launched: large, facts: ChatFacts(model: large, tokens: 256 * 1024), catalog: catalog).first { $0.kind == .context }
        let full = StatusItem.line(launched: large, facts: ChatFacts(model: large, tokens: 900 * 1024), catalog: catalog).first { $0.kind == .context }
        let unknown = StatusItem.line(launched: large, facts: ChatFacts(model: "Elsewhere", tokens: 48 * 1024), catalog: catalog).first { $0.kind == .context }
        check(known?.text == "256K of 1M" && known?.fraction == 0.25 && known?.pressure == .normal && known?.symbol == "text.alignleft"
              && full?.pressure == .warning && full?.symbol == "exclamationmark.triangle.fill" && (full?.fraction ?? 0) > 0.85
              && unknown?.text == "48K tokens" && unknown?.fraction == nil,
              "The context's figure has its share of the window for the small bar, turns orange with a warning from 85%, and without a window "
              + "says its tokens alone, with no bar")
    }

    // MARK: Chat mode

    static func contextChatMode(_ root: URL) async throws {
        let config = Store(root.appendingPathComponent("context-chat-mode"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let engine = FakeChatEngine()
        state.terminals.chatMode.engine = { _, _ in engine }
        state.terminals.chatMode.history = { _, _, _ in nil }
        state.terminals.chatMode.retire = { _ in }
        let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c40")
        state.terminals.add(chat)
        _ = await chat.switchToChat()
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        check(await until { chat.running } && chat.conversation != nil && state.chatContext[chat.id] == nil, "A chat in the Chat view, with no count yet")
        await engine.say(.usage(ChatUsage(input: 100, cachedInput: 53_900, output: 50, context: 54_000, window: 131_072)))
        check(await until { state.chatContext[chat.id] != nil } && state.chatContext[chat.id]?.total == 54_000
              && state.chatContext[chat.id]?.window == 131_072 && state.chatContext[chat.id]?.source == .total
              && state.chatContext[chat.id]?.harnessWindow == true,
              "In the Chat view the engine's count is the chat's report: the total and the window, and nothing of what fills them")
        let panel = state.contextPanel(chat)
        check(panel.percent == "41%" && panel.rows.isEmpty && !panel.compact.enabled && panel.note == "Compact works in the chat's terminal."
              && panel.footer.first == "Window 131,072 tokens from Claude Code.",
              "Its popover says the total, the window from the harness, and that Compact is the terminal's")
        await engine.say(.usage(ChatUsage(context: 60_000, window: 131_072)))
        check(await until { state.chatContext[chat.id]?.total == 60_000 }, "The next count replaces it")
        state.terminals.close(chat)
    }

    // MARK: Claude Code's own count in the Chat view

    /// Claude Code's answer to `get_context_usage` as it was recorded (Tests/Fixtures/claude-stream/recorded), the
    /// `index`th of the recording, with `edit` made to its line.
    static func recordedContextUsage(_ name: String, _ index: Int = 0, edit: (String) -> String = { $0 }) throws -> ClaudeStreamContextUsage? {
        let text = try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/\(name).jsonl", encoding: .utf8)
        let answers = text.split(separator: "\n").filter { $0.hasPrefix("< ") && $0.contains("\"control_response\"") && $0.contains("\"categories\"") }
        guard index < answers.count else { return nil }
        let response = try JSONDecoder().decode(ClaudeStreamControlResponse.self, from: Data(edit(String(answers[index].dropFirst(2))).utf8))
        guard case .success(let json) = response.outcome else { return nil }
        return ClaudeStreamContextUsage(json)
    }

    static func contextUsageReports() throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        guard let usage = try recordedContextUsage("controls"), let report = ContextReport.claudeCode(usage, at: at) else {
            check(false, "Claude Code's recorded answer to get_context_usage is read")
            return
        }
        typealias Part = ContextReport.Part
        typealias Item = ContextReport.Item
        let skills = usage.skills.map { Item(name: $0.name, tokens: $0.tokens) }.sorted { $0.tokens > $1.tokens }
        check(report.source == .claudeCode && report.exact && report.window == 1_000_000 && report.harnessWindow && report.measuredAt == at
              && report.total == 13_033 + 319 && report.total == usage.total + (usage.messages?.total ?? 0)
              && report.categories == [
                Part(kind: .systemPrompt, tokens: 1_878, exact: true),
                Part(kind: .systemTools, tokens: 9_008, exact: true),
                Part(kind: .skills, tokens: 2_147, exact: true, items: skills),
                Part(kind: .messages, tokens: 222, exact: true,
                     items: [Item(name: "Tool calls", tokens: 123), Item(name: "Assistant", tokens: 76), Item(name: "User", tokens: 23)]),
                Part(kind: .toolResults, tokens: 97, exact: true),
                Part(kind: .freeSpace, tokens: 1_000_000 - 13_352 - 33_000, exact: true),
                Part(kind: .autoCompactBuffer, tokens: 33_000, exact: true),
              ] && skills.first == Item(name: "dataviz", tokens: 482) && skills.count == 13,
              "Claude Code's answer to get_context_usage is its exact count: its parts, without the tools it holds back, the messages by their breakdown, and the total with them, as /context says it: \(report.categories)")

        let panel = ContextPanel.make(report, contextFacts(window: nil))
        check(panel.rows.map(\.title) == ["System prompt", "System tools", "Skills", "Messages"] && panel.allRows.allSatisfy { $0.exact != false }
              && panel.row("messages")?.children.map(\.title) == ["Tool results", "Tool calls", "Assistant", "User"]
              && panel.row("messages")?.tokens == 319 && panel.room.map(\.title) == ["Free space", "Auto-compact buffer"]
              && panel.headline == "13,352 of 1,000,000 tokens" && !panel.totalTag
              && panel.footer == ["Window 1,000,000 tokens from Claude Code.", "Auto-compact at 967,000 (97%) · counted by Claude Code at \(at.formatted(ContextPanel.clock))"],
              "Its popover: every row exact, the messages open to their tool results, calls, replies and prompts, and the window Claude Code's")

        // A project with memory files and MCP servers: the files by their paths, the tools by their servers.
        let fuller = try recordedContextUsage("controls") { line in
            line.replacingOccurrences(of: #""memoryFiles":[]"#, with: #""memoryFiles":[{"path":"/Users/someone/project/CLAUDE.md","type":"Project","tokens":1200},{"path":"/Users/someone/.claude/CLAUDE.md","type":"User","tokens":300}]"#)
                .replacingOccurrences(of: #""mcpTools":[]"#, with: #""mcpTools":[{"name":"mcp__context7__resolve-library-id","serverName":"context7","tokens":800},{"name":"mcp__context7__get-library-docs","serverName":"context7","tokens":700},{"name":"mcp__shellstar-browser__browser_click","tokens":500}]"#)
                .replacingOccurrences(of: #"{"id":"skills","name":"Skills","tokens":2147,"color":"warning","kind":"used"}"#,
                                      with: #"{"id":"skills","name":"Skills","tokens":2147,"color":"warning","kind":"used"},{"id":"memory_files","name":"Memory files","tokens":1500,"kind":"used"},{"id":"mcp_tools","name":"MCP tools","tokens":2000,"kind":"used"}"#)
                .replacingOccurrences(of: #""totalTokens":13033"#, with: #""totalTokens":16533"#)
        }.flatMap { ContextReport.claudeCode($0, at: at) }
        check(fuller?.total == 16_533 + 319 && fuller?.categories.first { $0.kind == .memoryFiles }?.items
                == [Item(name: "/Users/someone/project/CLAUDE.md", tokens: 1_200), Item(name: "/Users/someone/.claude/CLAUDE.md", tokens: 300)]
              && fuller?.categories.first { $0.kind == .mcpTools }?.items
                == [Item(name: "context7", tokens: 1_500, count: 2), Item(name: "shellstar-browser", tokens: 500, count: 1)]
              && fuller?.tokens(.memoryFiles) == 1_500 && fuller?.tokens(.mcpTools) == 2_000 && fuller?.tokens(.freeSpace) == 1_000_000 - 16_852 - 33_000,
              "The memory files come by their paths, and the MCP tools by their servers, the server a tool's name holds where none is said")

        // After /compact, with the automatic compaction's buffer no longer counted apart.
        let later = try recordedContextUsage("session", 1).flatMap { ContextReport.claudeCode($0, at: at) }
        check(later?.total == 13_033 + 612 && later?.tokens(.autoCompactBuffer) == 0 && later?.tokens(.freeSpace) == 1_000_000 - 13_645
              && later?.categories.first { $0.kind == .messages }?.items == [Item(name: "Assistant", tokens: 26), Item(name: "User", tokens: 586)],
              "An answer with no buffer leaves the rest of the window free")

        // An answer that says nothing is used is no count: the engine's total stands alone.
        let empty = try recordedContextUsage("controls") { line in
            line.replacingOccurrences(of: #""totalTokens":13033"#, with: #""totalTokens":0"#)
                .replacingOccurrences(of: #""toolCallTokens":123,"toolResultTokens":97"#, with: #""toolCallTokens":0,"toolResultTokens":0"#)
                .replacingOccurrences(of: #""assistantMessageTokens":76,"userMessageTokens":23"#, with: #""assistantMessageTokens":0,"userMessageTokens":0"#)
        }
        check(empty != nil && empty.flatMap { ContextReport.claudeCode($0, at: at) } == nil, "An answer of nothing used is no report")
    }

    /// Scripted answers of Claude Code's to the app's question, and how many times it was asked.
    final class ContextAsks: Sendable {
        private let state = Mutex<(asked: Int, answer: ClaudeStreamContextUsage?)>((0, nil))
        var asked: Int { state.withLock { $0.asked } }
        func answer(with usage: ClaudeStreamContextUsage?) { state.withLock { $0.answer = usage } }
        func ask() throws -> ClaudeStreamContextUsage {
            let answer = state.withLock { $0.asked += 1; return $0.answer }
            guard let answer else { throw ChatEngineError.refused("Claude Code did not answer.") }
            return answer
        }
    }

    /// A Claude Code chat in the Chat view is asked for its own count when it has started and after each turn, never
    /// during one, and keeps the engine's total when no answer comes.
    static func contextChatModeExact(_ root: URL) async throws {
        let config = Store(root.appendingPathComponent("context-chat-mode-exact"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let engine = FakeChatEngine(), asks = ContextAsks()
        state.askContext = { _ in try asks.ask() }
        var host = ChatModeHost()
        host.engine = { _, _ in engine }
        host.history = { _, _, _ in nil }
        host.retire = { _ in }
        state.terminals.chatMode = state.countingContext(host)
        let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c41")
        state.terminals.add(chat)
        _ = await chat.switchToChat()
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        let report = { state.chatContext[chat.id] }
        check(await until { chat.running && asks.asked == 1 } && state.contextCounters[chat.id] != nil && report() == nil,
              "Once the program has started, Claude Code is asked for its count; with no answer and no tokens yet there is no report")

        let usage = try recordedContextUsage("controls")
        asks.answer(with: usage)
        await engine.say(.usage(ChatUsage(context: 20_000, window: 1_000_000)))
        check(await until { report()?.source == .claudeCode } && asks.asked == 2 && report()?.total == 13_352 && report()?.exact == true
              && report()?.categories.first { $0.kind == .messages }?.items.map(\.name) == ["Tool calls", "Assistant", "User"],
              "News while the chat is idle asks again, and the answer is the chat's report: every part exact")
        let panel = state.contextPanel(chat)
        check(panel.rows.count == 4 && panel.footer.first == "Window 1,000,000 tokens from Claude Code."
              && panel.footer.last?.hasPrefix("Auto-compact at 967,000 (97%) · counted by Claude Code at ") == true,
              "Its popover shows Claude Code's own count")

        try await chat.conversation?.send("Check the cart")
        check(await until { ContextPanel.busy(chat.activity) }, "A turn begins")
        await engine.say(.usage(ChatUsage(context: 60_000, window: 1_000_000)))
        check(await until { report()?.total == 60_000 } && report()?.source == .total && asks.asked == 2,
              "During a turn nothing is asked: the engine's total stands alone")
        await engine.say(.turnEnded(.endTurn, usage: ChatUsage(context: 61_000, window: 1_000_000)))
        check(await until { report()?.source == .claudeCode && !ContextPanel.busy(chat.activity) } && asks.asked == 3,
              "Once the turn has ended, Claude Code is asked again")
        try? await Task.sleep(for: .milliseconds(1_300))
        check(asks.asked == 3 && report()?.source == .claudeCode, "The same tokens ask nothing more, when the turn's end is told again a moment later")

        asks.answer(with: nil)
        try await chat.conversation?.send("And the checkout")
        check(await until { ContextPanel.busy(chat.activity) }, "Another turn begins")
        await engine.say(.turnEnded(.endTurn, usage: ChatUsage(context: 70_000, window: 1_000_000)))
        check(await until { report()?.total == 70_000 && asks.asked >= 4 } && report()?.source == .total
              && state.contextPanel(chat).footer.last?.hasPrefix("Claude Code says what fills it between turns") == true,
              "With no answer in time the engine's total stands alone, not an older count")

        state.terminals.close(chat)
        check(await until { state.contextCounters[chat.id] == nil }, "A closed chat's engine is asked nothing more")
    }

    /// Claude Code's answers, each when the check lets it go.
    final class HeldAsks: Sendable {
        private let state = Mutex<(asked: Int, answers: [ClaudeStreamContextUsage?])>((0, []))
        var asked: Int { state.withLock { $0.asked } }
        func release(_ answer: ClaudeStreamContextUsage?) { state.withLock { $0.answers.append(answer) } }
        func ask() async throws -> ClaudeStreamContextUsage {
            let mine = state.withLock { $0.asked += 1; return $0.asked }
            while state.withLock({ $0.answers.count < mine }) { try await Task.sleep(for: .milliseconds(5)) }
            guard let answer = state.withLock({ $0.answers[mine - 1] }) else { throw ChatEngineError.refused("Claude Code did not answer.") }
            return answer
        }
    }

    /// An answer asked for before a turn that has run since is not the chat's count, though the chat is idle again
    /// when it comes: Claude Code is asked once more.
    static func contextChatModeStale(_ root: URL) async throws {
        let config = Store(root.appendingPathComponent("context-chat-mode-stale"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let engine = FakeChatEngine(), asks = HeldAsks()
        state.askContext = { _ in try await asks.ask() }
        var host = ChatModeHost()
        host.engine = { _, _ in engine }
        host.history = { _, _, _ in nil }
        host.retire = { _ in }
        state.terminals.chatMode = state.countingContext(host)
        let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c42")
        state.terminals.add(chat)
        _ = await chat.switchToChat()
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        let report = { state.chatContext[chat.id] }
        check(await until { chat.running && asks.asked == 1 }, "Once the program has started, Claude Code is asked for its count")
        // A turn runs and ends while the question is out.
        try await chat.conversation?.send("Check the cart")
        check(await until { ContextPanel.busy(chat.activity) }, "A turn begins")
        await engine.say(.turnEnded(.endTurn, usage: ChatUsage(context: 40_000, window: 1_000_000)))
        check(await until { !ContextPanel.busy(chat.activity) }, "and ends")
        guard let old = try recordedContextUsage("session", 0), let new = try recordedContextUsage("session", 1),
              let fresh = ContextReport.claudeCode(new, at: Date()) else { check(false, "Two recorded answers"); return }
        asks.release(old)
        check(await until { asks.asked == 2 } && report()?.source != .claudeCode,
              "The answer to the question from before the turn is not the chat's count, and Claude Code is asked again")
        asks.release(new)
        check(await until { report()?.source == .claudeCode } && report()?.total == fresh.total && asks.asked == 2,
              "The answer to that is: \(String(describing: report()?.total)) \(fresh.total)")
        state.terminals.close(chat)
    }

    // MARK: What the buttons do

    static func contextActions(_ root: URL) throws {
        let config = Store(root.appendingPathComponent("context-actions"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let project = root.appendingPathComponent("context-actions-shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        try "Rules".write(to: project.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "{}".write(to: project.appendingPathComponent(".mcp.json"), atomically: true, encoding: .utf8)
        var opened: [String] = [], opens = true
        state.openFile = { opened.append($0.path); return opens }
        let chat = OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .running, activity: .idle)
        state.terminals.add(chat)
        state.openMemoryFile(chat)
        state.openMCPSettings(chat)
        check(opened == [project.appendingPathComponent("CLAUDE.md").path, project.appendingPathComponent(".mcp.json").path] && state.notice.isEmpty,
              "Open CLAUDE.md opens the project's CLAUDE.md, and MCP Settings… its .mcp.json")
        opens = false
        state.openMemoryFile(chat)
        check(state.notice == "Could not open \(shortened(project.appendingPathComponent("CLAUDE.md").path)).", "A file that does not open says so")
        state.notice = ""
        try fm.removeItem(at: project.appendingPathComponent("CLAUDE.md"))
        state.openMemoryFile(chat)
        check(opened.count == 3 && state.notice == "That file is not there any more." && !state.contextPanel(chat).memory.enabled,
              "One that has gone since the popover opened is not opened")
        state.notice = ""
        let working = OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .running, activity: .working)
        let ended = OpenChat.still(folder: project.path, model: "m", tool: "claude", phase: .ended(0))
        let other = OpenChat.still(folder: project.path, model: "m", tool: "pi", phase: .running, activity: .idle)
        check(chat.compactContext() && !working.compactContext() && !ended.compactContext()
              && state.measures(chat) && !state.measures(other) && !state.contextPanel(working).compact.enabled,
              "Compact types the harness's command into an idle chat's terminal, and not into one at work or one that ended")
        state.terminals.close(chat)
    }

    // MARK: Pictures

    /// The model of the pictures: a window of 131,072 tokens, as the mock of the popover has it.
    nonisolated static let contextList = Data(#"""
    {"final_ceiling":51539607552,"current_model_memory":20401094656,"models":[
      {"id":"Qwen4-35B-A3B","model_type":"llm","loaded":true,"max_context_window":131072,"estimated_size":19327352832,"actual_size":20401094656}
    ]}
    """#.utf8)

    /// The status bar's context item: as it is, with its popover open, almost full, and with a window that is not known.
    static func contextStatusBars() -> AnyView {
        func items(_ context: StatusItem) -> [StatusItem] {
            [StatusItem(kind: .model, text: "Qwen4-35B-A3B", help: "The model"), StatusItem(kind: .effort, text: "high", help: "Effort"), context,
             StatusItem(kind: .speed, text: "47 tok/s", help: "Speed"), StatusItem(kind: .cpu, text: "CPU 9%", help: "CPU")]
        }
        let panel = ContextPanel.make(contextOwnReport(Date()), contextFacts())
        let rows: [(String, [StatusItem], ContextStandIn?)] = [
            ("41% full", items(StatusItem(kind: .context, text: "52K of 128K", help: "Tokens the conversation takes", fraction: 0.41)), nil),
            ("Popover open", items(StatusItem(kind: .context, text: "52K of 128K", help: "Tokens the conversation takes", fraction: 0.41)),
             ContextStandIn(card: false)),
            ("85% or more", items(StatusItem(kind: .context, text: "109K of 128K", help: "Tokens the conversation takes", pressure: .warning,
                                             fraction: 0.85)), nil),
            ("Window unknown", items(StatusItem(kind: .context, text: "52K tokens", help: "Tokens the conversation takes")), nil),
        ]
        check(rows[2].1[2].symbol == "exclamationmark.triangle.fill" && rows[3].1[2].fraction == nil,
              "The pictures of the context item: normal, open, almost full with its warning, and without a window or a bar")
        return AnyView(VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    Text(rows[index].0).font(.caption).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        Divider()
                        ChatStatusBar(items: rows[index].1, context: { panel }).environment(\.contextStandIn, rows[index].2)
                    }
                    .frame(width: 560).background(.background)
                    .overlay(Rectangle().strokeBorder(.quaternary))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }

    /// The popover open over a chat, for Claude Code's own count, for its transcript's estimate, for Codex, and almost full.
    /// Off screen a popover is not drawn: the status bar draws its content where it would be (`ContextStandIn`).
    static func renderContext(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        try render(contextStatusBars(), "ContextStatus-" + suffix, CGSize(width: 600, height: 290))
        let kept = (state.catalog, state.recent)
        state.catalog = try Catalog.parse(contextList, tool: "claude", settings: LocalSettings(), defaultID: "Qwen4-35B-A3B")
        state.recent = ["Qwen4-35B-A3B": Speed(generation: 47, prompt: 1040)]
        let gigabyte = UInt64(Tests.gigabyte)
        state.load.run(false)
        state.load.take(LoadSample(processors: [[0, 0, 0, 0]], gpu: 64, used: 31 * gigabyte, total: 64 * gigabyte))
        state.load.take(LoadSample(processors: [[9, 0, 91, 0]], gpu: 64, used: 31 * gigabyte, total: 64 * gigabyte))
        guard let project = state.projects.first(where: { $0.name == "coffee-store" }) else { fatalError("FAILED: The pictures have coffee-store") }
        // The project's CLAUDE.md, AGENTS.md and .mcp.json, and Codex's config.toml, for buttons that can be used. Only in
        // the made-up home folder the pictures are drawn in, never a real one.
        let temporary = [NSTemporaryDirectory(), "/private" + NSTemporaryDirectory(), "/var/folders/", "/private/var/folders/"]
        let madeUp = temporary.contains { home.hasPrefix($0) } && fm.fileExists(atPath: project.path)
        let files = [project.path + "/CLAUDE.md", project.path + "/AGENTS.md", project.path + "/.mcp.json", home + "/.codex/config.toml"]
        if madeUp {
            try fm.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
            for file in files { try "x".write(toFile: file, atomically: true, encoding: .utf8) }
        }
        defer { if madeUp { for file in files { try? fm.removeItem(atPath: file) } } }
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let at = Calendar.current.date(bySettingHour: 14, minute: 6, second: 12, of: Date()) ?? Date()
        let working = OpenChat.still(folder: project.path, model: "Qwen4-35B-A3B", phase: .running, title: "Check the cart in the browser",
                                     activity: .working)
        let claude = OpenChat.still(folder: project.path, model: "Qwen4-35B-A3B", phase: .running, title: "Explain the checkout flow",
                                    activity: .idle)
        let codex = OpenChat.still(folder: project.path, model: "Qwen4-35B-A3B", tool: "codex", phase: .running, title: "Add input validation",
                                   activity: .idle)
        for chat in [working, claude, codex] { terminals.add(chat) }
        state.chatFacts[claude.id] = ChatFacts(model: "Qwen4-35B-A3B", effort: "high", tokens: 54_000)
        state.chatFacts[codex.id] = ChatFacts(model: "Qwen4-35B-A3B", effort: "high", tokens: 61_300)
        func window(_ open: Set<String>) -> AnyView {
            AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
                .environment(\.contextStandIn, ContextStandIn(open: open)))
        }
        func picture(_ chat: OpenChat, _ report: ContextReport, _ name: String, open: Set<String>) throws {
            state.chatContext[chat.id] = report
            state.chatFacts[chat.id] = ChatFacts(model: "Qwen4-35B-A3B", effort: "high", tokens: report.total)
            state.show(chat)
            try render(window(open), "OpenChat-Context-" + name + "-" + suffix, LauncherLayout.chat)
        }

        // Claude Code's own count, the MCP tools and the memory files opened, while the chat works: Compact waits.
        try picture(working, contextOwnReport(at, folder: project.path), "Claude", open: ["mcpTools", "memoryFiles"])
        let own = state.contextPanel(working)
        check(own.percent == "41%" && own.subtitle == "Claude Code · Qwen4-35B-A3B" && !own.compact.enabled
              && own.note == "Compact works when the chat is idle." && (!madeUp || own.memory.enabled && own.mcp.enabled)
              && own.footer.first == "Window 131,072 tokens from oMLX; Claude Code agrees.",
              "Over a Claude Code chat at work: its own count, Compact waiting for it, and the project's files · " + suffix)
        // The estimate from its transcript, idle, with the messages opened.
        try picture(claude, contextEstimateReport(at, folder: project.path), "Estimate", open: ["messages"])
        check(state.contextPanel(claude).compact.enabled && state.contextPanel(claude).totalTag, "Idle, Compact can be used · " + suffix)
        // Almost full.
        try picture(claude, contextEstimateReport(at, total: 112_400, folder: project.path), "Full", open: [])
        check(state.contextPanel(claude).crowded, "Almost full, the popover says so · " + suffix)
        // Codex: only the total is exact.
        try picture(codex, contextEstimateReport(at, codex: true, total: 61_300, folder: project.path), "Codex", open: ["memoryFiles"])
        let panel = state.contextPanel(codex)
        check(panel.memory.title == "Open AGENTS.md" && panel.footer.first == "Window 131,072 tokens from oMLX; Codex agrees."
              && (!madeUp || panel.mcp.enabled && panel.memory.enabled),
              "Over a Codex chat: its window agrees with the engine's, and Open AGENTS.md · " + suffix)

        for chat in [working, claude, codex] { terminals.close(chat) }
        (state.catalog, state.recent) = kept
        (state.chatFacts, state.chatContext) = ([:], [:])
        state.select(state.projects[0])
        check(terminals.chats.isEmpty, "The pictures of the context leave no chat behind · " + suffix)
    }
}
