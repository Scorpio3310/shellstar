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
        try claudeMemoryLinks(root)
        try claudeTranscript(root)
        try codexRollout(root)
        try contextAlong(root)
        try contextSessions(root)
        contextNews(root)
        contextPanels()
        contextWeights()
        contextFilled()
        try contextNonsense(root)
        contextThinking()
        contextMeasured()
        contextFirst()
        contextFell()
        contextCountedTwice()
        contextStart()
        try await contextPressed(root)
        try await contextOthers(root)
        contextCompaction(root)
        try contextFiles(root)
        try contextStatusItem()
        try await contextStatusNarrow()
        try await contextChatMode(root)
        try contextEngineCap()
        try contextUsageReports()
        try await contextChatModeExact(root)
        try await contextChatModeStale(root)
        try await contextOneSource(root)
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
        // AGENTS.md beside CLAUDE.md, which Claude Code reads too in the app's chats.
        try write(work.appendingPathComponent("AGENTS.md"), text("Work agents\n", 110))
        // Imports: a path after `@`, relative to the file, not in code, not an address, each file once, four hops deep.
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

        let files = ClaudeMemory.files(for: app.path, config: config, managed: managed, projects: projects, top: top.path, home: base)
        func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        let first = index.split(separator: "\n").prefix(200).joined(separator: "\n").utf16.count
        let expected: [(URL, Int)] = [
            (managed.appendingPathComponent("CLAUDE.md"), 100), (config.appendingPathComponent("CLAUDE.md"), 200),
            (config.appendingPathComponent("rules/style.md"), 50),
            (work.appendingPathComponent("CLAUDE.md"), 300), (work.appendingPathComponent("shared/AGENTS.md"), 120),
            (work.appendingPathComponent("AGENTS.md"), 110),
            (app.appendingPathComponent("CLAUDE.md"), 400), (app.appendingPathComponent("AGENTS.md"), 500),
            (app.appendingPathComponent("deep/one.md"), 30), (app.appendingPathComponent("deep/two.md"), 30),
            (app.appendingPathComponent("deep/three.md"), 30),
            (app.appendingPathComponent("docs/style.md"), 60), (app.appendingPathComponent("settings.json"), 70),
            (app.appendingPathComponent(".claude/CLAUDE.md"), 80), (app.appendingPathComponent("CLAUDE.local.md"), 90),
            (app.appendingPathComponent(".claude/rules/tests.md"), 40),
            (projects.appendingPathComponent(Sessions.folderName(app.path) + "/memory/MEMORY.md"), first),
        ]
        check(files == expected.map { ClaudeMemory.File(path: path($0.0), characters: $0.1) },
              "Claude Code's memory files: the administrator's, the person's and their rules, those of the folder and the folders above it with what "
              + "they import, four hops deep, their AGENTS.md, the folder's rules and the first 200 lines of the auto memory. Each file once, by its size")
        check(ClaudeMemory.files(for: "relative/folder", config: base.appendingPathComponent("none"), managed: base.appendingPathComponent("none"),
                                 projects: projects, top: top.path).isEmpty,
              "A folder that is not a path has none, and folders without the files have none")
    }

    /// Memory files reached through links and imports: counted where they really are, each once, through no loop, and
    /// only inside the home folder, the folder and the administrator's folder.
    static func claudeMemoryLinks(_ root: URL) throws {
        let base = root.appendingPathComponent("claude-memory-links")
        let home = base.appendingPathComponent("someone"), outside = base.appendingPathComponent("outside")
        let config = home.appendingPathComponent(".claude"), dotfiles = home.appendingPathComponent("dotfiles")
        let shop = home.appendingPathComponent("Sites/shop")
        func write(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        func link(_ url: URL, to destination: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: url.path, withDestinationPath: destination)
        }
        func text(_ head: String, _ length: Int) -> String { head + String(repeating: "m", count: length - head.utf16.count) }
        // The person's CLAUDE.md and rules folder are links into their dotfiles; the rules link on to a shared folder,
        // back to themselves, and out of the home folder.
        try write(dotfiles.appendingPathComponent("claude.md"), text("Mine\n", 100))
        try link(config.appendingPathComponent("CLAUDE.md"), to: "../dotfiles/claude.md")
        try write(dotfiles.appendingPathComponent("rules/own.md"), text("Own\n", 50))
        try write(home.appendingPathComponent("shared-rules/team.md"), text("Team\n", 40))
        try write(outside.appendingPathComponent("rules/far.md"), text("Far\n", 70))
        try link(config.appendingPathComponent("rules"), to: "../dotfiles/rules")
        try link(dotfiles.appendingPathComponent("rules/shared"), to: "../../shared-rules")
        try link(dotfiles.appendingPathComponent("rules/again"), to: ".")
        try link(dotfiles.appendingPathComponent("rules/away"), to: outside.appendingPathComponent("rules").path)
        // The folder's CLAUDE.md is a link to its AGENTS.md, which imports through `~/`, out of the home folder, through
        // a link out of it, and two files that import each other. `.claude/CLAUDE.md` is a link to itself.
        let agents = "Shop @~/dotfiles/team.md @../../../outside/secret.md @notes/away.md @loop-a.md\n"
        try write(shop.appendingPathComponent("AGENTS.md"), text(agents, 300))
        try link(shop.appendingPathComponent("CLAUDE.md"), to: "AGENTS.md")
        try write(dotfiles.appendingPathComponent("team.md"), text("Team notes\n", 60))
        try write(outside.appendingPathComponent("secret.md"), text("Secret\n", 80))
        try write(outside.appendingPathComponent("away.md"), text("Away\n", 90))
        try link(shop.appendingPathComponent("notes/away.md"), to: outside.appendingPathComponent("away.md").path)
        try write(shop.appendingPathComponent("loop-a.md"), text("A @loop-b.md\n", 30))
        try write(shop.appendingPathComponent("loop-b.md"), text("B @loop-a.md\n", 20))
        try link(shop.appendingPathComponent(".claude/CLAUDE.md"), to: "../.claude/CLAUDE.md")

        func files(home: URL) -> [ClaudeMemory.File] {
            ClaudeMemory.files(for: shop.path, config: config, managed: base.appendingPathComponent("managed"),
                               projects: base.appendingPathComponent("projects"), top: home.path, home: home)
        }
        func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        let expected: [(URL, Int)] = [
            (dotfiles.appendingPathComponent("claude.md"), 100),
            (dotfiles.appendingPathComponent("rules/own.md"), 50), (home.appendingPathComponent("shared-rules/team.md"), 40),
            (shop.appendingPathComponent("AGENTS.md"), 300), (dotfiles.appendingPathComponent("team.md"), 60),
            (shop.appendingPathComponent("loop-a.md"), 30), (shop.appendingPathComponent("loop-b.md"), 20),
        ]
        let found = files(home: home)
        check(found == expected.map { ClaudeMemory.File(path: path($0.0), characters: $0.1) },
              "Memory files reached through a link, a linked rules folder, a link inside it and an import count where they are, "
              + "each once and through no loop, and nothing outside the home folder does")
        let far = ["rules/far.md", "secret.md", "away.md"].map { path(outside.appendingPathComponent($0)) }
        check(!found.contains { far.contains($0.path) } && Set(far).isSubset(of: files(home: base).map(\.path)),
              "The files outside the home folder are left out because they are outside it: with a wider home they count")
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
                ContextReport.Part(kind: .other, tokens: 5_805, exact: false, includes: [.systemPrompt, .systemTools, .mcpTools, .skills]),
                ContextReport.Part(kind: .memoryFiles, tokens: 100, exact: false, items: [.init(name: "/p/CLAUDE.md", tokens: 100)]),
                // Of the messages' 430 characters the call to Read took 30, the prompt 400, and the reply only thought. Its 900 characters of
                // thinking may still be there, in the same turn: a row of their own.
                ContextReport.Part(kind: .messages, tokens: 309, exact: false, items: [.init(name: "Tool calls", tokens: 11, count: 1),
                                                                                       .init(name: "Thinking", tokens: 199), .init(name: "User", tokens: 99)]),
                ContextReport.Part(kind: .toolResults, tokens: 500, exact: false),
                ContextReport.Part(kind: .freeSpace, tokens: 26_054, exact: true)],
              "Claude Code's total is what its newest request read, the input and the cache. The system prompt and the tools are what the first "
              + "request took beyond its prompt; the memory files their size; the rest is shared between messages and tool results, and the "
              + "messages between the tool calls, the replies and the prompts: \(contextSaid(first))")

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
        check(next?.total == 6_834 && next?.tokens(.other) == 5_805 && next?.tokens(.messages) == 354 && next?.tokens(.toolResults) == 575,
              "Only what was written since is read: the first request still counts as it was read: \(contextSaid(next))")
        let grown = try fm.attributesOfItem(atPath: url.path)[.size] as! Int
        check(tally.read(url) && tally.offset == UInt64(grown), "The tally reads on from where it stopped")

        // A record that is still being written waits for its end.
        let half = contextLines([said("half")])
        try contextAppend(url, String(half.dropLast(6)))
        check(report() == next && !tally.read(url) && tally.offset == UInt64(grown), "Half a record is not read")
        try contextAppend(url, String(half.suffix(6)) + contextLines([reply("msg_4", [], input: 6, read: 6_900)]))
        check(report()?.total == 6_906 && report()?.tokens(.messages) == 369 && tally.read(url), "Its end is: \(contextSaid(report()))")

        // A compacted conversation has no count until its next request, and then starts over from the summary.
        try contextAppend(url, contextLines([["type": "system", "subtype": "compact_boundary", "content": "Conversation compacted",
                                              "compactMetadata": ["trigger": "manual", "preTokens": 6_906]]]))
        check(report() == nil, "After a compact the context is not known until the next request")
        try contextAppend(url, contextLines([
            ["type": "user", "isCompactSummary": true, "message": ["role": "user", "content": String(repeating: "s", count: 800)]],
            reply("msg_5", [["type": "text", "text": "Back"]], input: 6_150),
        ]))
        let compacted = report()
        check(compacted?.total == 6_150 && compacted?.tokens(.other) == 5_805 && compacted?.tokens(.memoryFiles) == 100
              && compacted?.tokens(.messages) == 245 && compacted?.tokens(.toolResults) == 0,
              "The system prompt and the tools are still what the first request took beyond its prompt, and the summary is the rest: \(contextSaid(compacted))")

        // Another file in the same place, and the same file cut short, are read from their start.
        try contextLines([said(String(repeating: "n", count: 40_000)), reply("msg_9", [], input: 12_000)])
            .write(to: url, atomically: true, encoding: .utf8)
        check(report()?.total == 12_000 && report()?.tokens(.other) == 1_900 && report()?.tokens(.messages) == 10_000,
              "A transcript that was replaced is read anew")
        let cut = try FileHandle(forWritingTo: url)
        try cut.truncate(atOffset: 0)
        try cut.write(contentsOf: Data(contextLines([said("Short"), reply("msg_10", [], input: 800)]).utf8))
        try cut.close()
        check(report()?.total == 800 && report()?.tokens(.messages) == 1, "And so is one that was cut short: \(contextSaid(report()))")
        let empty = root.appendingPathComponent("claude-no-reply.jsonl")
        try contextLines([said("Just asked")]).write(to: empty, atomically: true, encoding: .utf8)
        check(ContextReading.claude(transcript: empty, folder: "/p", window: nil, memory: { _ in [] }) == nil
              && ContextReading.claude(transcript: root.appendingPathComponent("gone.jsonl"), folder: "/p", window: nil, memory: { _ in [] }) == nil,
              "A conversation without a reply, or without a file, has no report")
    }

    // MARK: Codex's rollout

    /// What goes along with the first message is the message's: a file that is named in it, by its text, and a picture, whose size nobody says, by
    /// leaving the system prompt unsure. In the records of Claude Code 2.1.353, as it wrote them, and of Codex.
    static func contextAlong(_ root: URL) throws {
        func claude(_ name: String, _ input: Int, _ records: [[String: Any]]) throws -> ContextReport? {
            let url = root.appendingPathComponent("along-\(name).jsonl")
            let reply: [String: Any] = ["type": "assistant", "isSidechain": false, "timestamp": "2026-12-28T09:00:00.000Z",
                                        "message": ["id": "msg_1", "model": "m", "role": "assistant", "content": [["type": "text", "text": "Nothing."]],
                                                    "usage": ["input_tokens": input, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0, "output_tokens": 3]]]
            try contextLines(records + [reply]).write(to: url, atomically: true, encoding: .utf8)
            return ContextReading.claude(transcript: url, folder: "/p", window: 131_072, memory: { _ in [] })
        }
        func said(_ content: Any, meta: Bool = false) -> [String: Any] {
            ["type": "user", "isSidechain": false, "isMeta": meta, "message": ["role": "user", "content": content]]
        }
        func along(_ what: [String: Any]) -> [String: Any] { ["type": "attachment", "isSidechain": false, "attachment": what] }
        func start(_ report: ContextReport?) -> ContextPanel.Start? { ContextPanel.make(report, contextFacts()).start }
        let notes = along(["type": "skill_listing", "content": String(repeating: "- a skill\n", count: 400)])
        let plain = try claude("plain", 12_010, [said("What is odd here?"), notes])
        check(plain?.doubt == nil && abs((plain?.tokens(.other) ?? 0) - 12_000) < 20 && start(plain) != nil, "Without anything along, what came before it is the system prompt's, Claude Code's own notes with it: \(plain?.tokens(.other) ?? 0)")

        let numbers = contextNumbers(150), listed = numbers.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { "\($0.offset + 1)\t\($0.element)" }.joined(separator: "\n")
        let size = ContextReport.tokens(characters: ContextMeasure.length(listed))
        let file = try claude("file", 12_010 + size, [
            said("What is odd in @numbers.csv ?"),
            along(["type": "file", "filename": "/p/numbers.csv", "displayPath": "numbers.csv",
                   "content": ["type": "text", "file": ["filePath": "/p/numbers.csv", "content": numbers, "numLines": 150, "startLine": 1, "totalLines": 150]]]), notes])
        check(size > 1_000 && abs((file?.tokens(.other) ?? 0) - 12_000) < 20 && (file?.categories.first { $0.kind == .messages }?.items.first { $0.name == ContextReport.user }?.tokens ?? 0) >= size,
              "A file that the first message names is the message's, as long as its text: \(file?.tokens(.other) ?? 0), \(size)")
        let folder = try claude("folder", 12_010, [said("What is odd in @sub ?"), along(["type": "directory", "path": "/p/sub", "content": "a.txt", "displayPath": "sub"])])
        check(folder?.doubt == nil && start(folder) != nil, "and a folder by its list")

        let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "iVBORw0KGgo="]]
        let pictures = [
            try claude("picture", 13_500, [said("What is odd in @pic.png ?"), along(["type": "file", "filename": "/p/pic.png", "content": ["type": "image", "file": ["base64": "iVBORw0KGgo=", "type": "image/png"]]])]),
            try claude("pasted", 13_500, [said([["type": "text", "text": "What is odd here?"], picture]), said([["type": "text", "text": "[Image: source: /p/pic.png]"]], meta: true)]),
            try claude("resource", 13_500, [said("What is odd in @docs:shop://cart ?"), along(["type": "mcp_resource", "server": "docs", "uri": "shop://cart"])]),
        ]
        check(pictures.allSatisfy { $0?.total == 13_500 && $0?.doubt == .opening && $0?.unsure?.range.contains(12_000) == true && start($0) == nil },
              "A picture with the first message is not taken for the system prompt, and nothing is said of what came before it: \(pictures.map { "\(String(describing: $0?.doubt))" })")

        let url = root.appendingPathComponent("rollout-2026-12-28T09-00-00-01a27400-0000-7000-8000-000000000009.jsonl")
        try contextLines([
            ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "What is odd here?"], ["type": "input_image", "image_url": "data:image/png;base64,iVBORw0KGgo="]]]],
            ["type": "response_item", "payload": ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": "Nothing."]]]],
            ["type": "event_msg", "timestamp": "2026-12-28T09:00:00.000Z",
             "payload": ["type": "token_count", "info": ["last_token_usage": ["input_tokens": 10_000, "output_tokens": 3, "total_tokens": 10_003], "model_context_window": 124_518]]],
        ]).write(to: url, atomically: true, encoding: .utf8)
        let codex = ContextReading.codex(rollout: url, window: 131_072)
        let later = ContextReport.total(12_000, window: 131_072, at: Date()).flatMap { codex?.grown(to: $0, since: ContextWeight(results: 6_000)) }
        check(codex?.total == 10_003 && codex?.doubt == .opening && start(codex) == nil && later?.total == 12_000 && later?.unsure == codex?.unsure && later?.doubt == .opening && start(later) == nil,
              "Nor with Codex, also while the turn goes on: \(String(describing: codex?.doubt)), \(String(describing: later?.doubt))")
    }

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
        // The first request's prompt took 9,000 tokens, and the file held 3,223 characters without the reply: 806 tokens. The reply took 600
        // more, 200 of them its reasoning.
        let first = ContextReading.codex(rollout: url, window: 131_072)
        check(first?.total == 9_600 && first?.window == 258_400 && first?.source == .codexRollout
              && first?.measuredAt == contextMoment("2026-12-20T09:02:00.000Z") && first?.harnessWindow == true
              && first?.categories == [
                ContextReport.Part(kind: .other, tokens: 8_190, exact: false, includes: [.systemPrompt, .systemTools, .mcpTools]),
                ContextReport.Part(kind: .memoryFiles, tokens: 301, exact: false, items: [.init(name: "/Users/a/shop/AGENTS.md", tokens: 301)]),
                ContextReport.Part(kind: .messages, tokens: 395, exact: false, items: [.init(name: "Tool calls", tokens: 16, count: 1), .init(name: "Thinking", tokens: 200),
                                                                                       .init(name: "Assistant", tokens: 1), .init(name: "User", tokens: 178)]),
                ContextReport.Part(kind: .toolResults, tokens: 714, exact: false),
                ContextReport.Part(kind: .freeSpace, tokens: 248_800, exact: true)],
              "Codex's total and window are its newest request's own, not the sum over the conversation. AGENTS.md and the messages are "
              + "estimated, the reasoning is a row of its own, and the rest, the system prompt and the tools, is other: \(contextSaid(first))")
        try contextAppend(url, contextLines([message("user", String(repeating: "q", count: 800)), count(10_000)]))
        let next = ContextReading.codex(rollout: url, window: nil)
        // Nothing is seen of the 600 tokens of the newest reply: it was thinking.
        check(next?.total == 10_000 && next?.tokens(.other) == 8_190 && next?.tokens(.messages) == 1_109 && next?.tokens(.toolResults) == 400,
              "The next count is read from where the last read stopped: \(contextSaid(next))")
        // Codex notes a request's tokens before what the reply's calls gave back, and counts them after: a large file read by the first call
        // was no part of the first prompt.
        let noted = root.appendingPathComponent("rollout-noted.jsonl")
        let usage: [String: Any] = ["input_tokens": 9_100, "output_tokens": 4_020, "reasoning_output_tokens": 0, "total_tokens": 13_120]
        try contextLines([message("user", String(repeating: "p", count: 400)), item(["type": "reasoning", "summary": [["type": "summary_text", "text": String(repeating: "t", count: 20_000)]]]),
                          item(["type": "function_call", "name": "shell", "arguments": String(repeating: "c", count: 75), "call_id": "call_1"]),
                          ["type": "token_usage_record", "payload": ["usage": usage]],
                          item(["type": "function_call_output", "call_id": "call_1", "output": String(repeating: "o", count: 24_000)]),
                          ["type": "event_msg", "timestamp": "2026-12-20T09:02:00.000Z", "payload": ["type": "token_count", "info": ["last_token_usage": usage]]]])
            .write(to: noted, atomically: true, encoding: .utf8)
        let read = ContextReading.codex(rollout: noted, window: 131_072)
        check(read?.total == 13_120 && read?.tokens(.other) == 9_000 && read?.tokens(.toolResults) == 0
              && read?.categories.first { $0.kind == .messages }?.items.first { $0.name == "Thinking" }?.tokens == 4_000,
              "Neither that nor what the model thought is taken for the system prompt: \(read?.categories.map { "\($0.kind) \($0.tokens)" } ?? [])")
        // Ten kilobytes of numbers in the first message: not sure, and what the app knows better takes its place.
        let table = root.appendingPathComponent("rollout-table.jsonl")
        try contextLines([message("user", contextNumbers(220)), message("assistant", "Nothing is odd."),
                          ["type": "event_msg", "payload": ["type": "token_count", "info": ["last_token_usage": ["input_tokens": 18_891, "output_tokens": 6, "total_tokens": 18_897]]]]])
            .write(to: table, atomically: true, encoding: .utf8)
        let pasted = ContextReading.codex(rollout: table, window: 131_072), settled = pasted?.settled(ContextBase(fixed: 8_600, beside: 0, model: "m", doubt: .opening))
        check(pasted?.unsure?.range.contains(8_600) == true && pasted?.doubt == .opening && settled?.tokens(.other) == 8_600 && (settled?.tokens(.messages) ?? 0) == 18_897 - 8_600
              && (settled?.categories.first { $0.kind == .messages }?.items.first { $0.name == "User" }?.tokens ?? 0) > 10_250 && settled?.total == 18_897,
              "What came with the first message is the person's: \(contextSaid(pasted)) and \(contextSaid(settled))")
        // After a compact Codex keeps the summary, and AGENTS.md as it was given at the start.
        try contextAppend(url, contextLines([["type": "compacted", "payload": ["message": String(repeating: "s", count: 600)]]]))
        check(ContextReading.codex(rollout: url, window: nil) == nil, "After a compact the context is not known until the next count")
        try contextAppend(url, contextLines([count(3_000)]))
        check(ContextReading.codex(rollout: url, window: nil) == nil, "What Codex counts before it asks the model again is an estimate without its tools")
        try contextAppend(url, contextLines([message("assistant", "On I go"), count(9_600)]))
        let compacted = ContextReading.codex(rollout: url, window: nil)
        check(compacted?.total == 9_600 && compacted?.tokens(.other) == 8_190 && compacted?.categories.filter(\.kind.used).reduce(0, { $0 + $1.tokens }) == 9_600,
              "Then the system prompt and the tools are what they were, and the rest is what was kept: \(contextSaid(compacted))")
        let bare = root.appendingPathComponent("rollout-bare.jsonl")
        try contextLines([message("user", "Hi"), count(2_000, window: nil)]).write(to: bare, atomically: true, encoding: .utf8)
        check(ContextReading.codex(rollout: bare, window: 131_072)?.window == 131_072
              && ContextReading.codex(rollout: bare, window: nil)?.tokens(.freeSpace) == 0,
              "A count without Codex's window takes the one the app knows, and without either there is no free space")
        // Codex fills 95% of the model's window, and says that part: the model's window stands, with Codex's part apart.
        let usable = root.appendingPathComponent("rollout-usable.jsonl")
        try contextLines([message("user", "Hi"), count(8_192, window: 124_518)]).write(to: usable, atomically: true, encoding: .utf8)
        let part = ContextReading.codex(rollout: usable, window: 131_072)
        check(part?.window == 131_072 && part?.usable == 124_518 && part?.harnessWindow == false && part?.tokens(.freeSpace) == 131_072 - 8_192
              && ContextReading.codex(rollout: usable, window: nil)?.window == 124_518
              && part.flatMap { ContextPanel.make($0, contextFacts("codex")).footer.first } == "Window 131,072 tokens from oMLX; Codex uses 124,518.",
              "Codex's 124,518 of a model's 131,072 is its part of the window: the window is the model's, as the status bar's, and the "
              + "popover says Codex's part")
        let windows = [ContextReport.codexWindow(own: 124_518, listed: 131_072), ContextReport.codexWindow(own: 131_072, listed: 131_072),
                       ContextReport.codexWindow(own: 258_400, listed: 131_072), ContextReport.codexWindow(own: 131_072, listed: 1_048_576),
                       ContextReport.codexWindow(own: nil, listed: 131_072), ContextReport.codexWindow(own: 124_518, listed: nil)]
        check(windows.map(\.window) == [131_072, 131_072, 258_400, 131_072, 131_072, 124_518]
              && windows.map(\.usable) == [124_518, nil, nil, nil, nil, nil] && windows.map(\.harness) == [false, true, true, true, false, true],
              "Any other window of Codex's is the one it was given, and stands over the engine's")
    }

    /// Claude Code's room for compacting in its terminal, which its transcript does not say: as its own count in the
    /// Chat view said it for the window, else by its rule.
    static func contextCompaction(_ root: URL) {
        let at = Date(timeIntervalSince1970: 1_800_000_000), clock = at.formatted(ContextPanel.clock)
        check(ContextReport.claudeCompaction(window: 131_072) == 98_072 && ContextReport.claudeCompaction(window: 1_000_000) == 967_000
              && ContextReport.claudeCompaction(window: 262_144) == 229_144 && ContextReport.claudeCompaction(window: 32_768) == 11_576
              && ContextReport.claudeCompaction(window: 16_384) == nil,
              "Claude Code's rule keeps 13,000 tokens and the replies' longest, up to 20,000, at the window's end")
        // At 94% of 131,072 the conversation has gone past the point: what is left of the buffer, and nothing free.
        let full = contextEstimateReport(at, total: 123_676), past = full.compacting(at: 98_072, exact: false)
        check(past.compactsAt == 98_072 && past.total == 123_676 && past.tokens(.freeSpace) == 0 && past.tokens(.autoCompactBuffer) == 7_396
              && past.categories.filter { !$0.kind.used }.map(\.exact) == [false, false] && past.categories.reduce(0) { $0 + $1.tokens } == 131_072
              && past.categories.filter(\.kind.used) == full.categories.filter(\.kind.used),
              "The buffer comes out of the free space: past the point what is left of it, so that the parts add up to the window")
        let panel = ContextPanel.make(past, contextFacts())
        check(panel.room.map(\.title) == ["Free space", "Auto-compact buffer"] && panel.room.map(\.tokens) == [0, 7_396]
              && panel.room.allSatisfy { $0.exact == false } && panel.crowded
              && panel.footer == ["Window 131,072 tokens from oMLX.", "Auto-compact at about 98,072 (75%) · updated \(clock)",
                                  "Only the total is exact; parts are estimated"],
              "Its popover: Free space 0, the buffer estimated, and where compacting begins, about, by Claude Code's rule")
        let roomy = contextEstimateReport(at).compacting(at: 98_072, exact: true)
        check(roomy.tokens(.freeSpace) == 131_072 - 54_000 - 33_000 && roomy.tokens(.autoCompactBuffer) == 33_000
              && ContextPanel.make(roomy, contextFacts()).footer.dropFirst() == ["Auto-compact at 98,072 (75%) · updated \(clock)",
                                                                                 "Only the total is exact; parts are estimated"],
              "Where Claude Code said the point, it is no estimate")
        check(contextOwnReport(at).compacting(at: 90_000, exact: false) == contextOwnReport(at)
              && contextEstimateReport(at, window: nil).compacting(at: 98_072, exact: false) == contextEstimateReport(at, window: nil)
              && full.compacting(at: 131_072, exact: false) == full,
              "Claude Code's own count says its buffer itself, and without a window, or a point in it, there is none")

        let state = PickerState(store: Store(root.appendingPathComponent("context-compaction")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let ruled = state.compacted(full)
        state.compactPoints[131_072] = 110_072
        let said = state.compacted(full)
        state.compactPoints[131_072] = 0
        check(ruled == past && said.compactsAt == 110_072 && said.tokens(.autoCompactBuffer) == 131_072 - 123_676
              && said.categories.first { $0.kind == .autoCompactBuffer }?.exact == true && state.compacted(full) == full,
              "A terminal's estimate takes the point Claude Code said in the Chat view for the window, none where it said it does not "
              + "compact, and its rule otherwise")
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
                             files: Bool = true, compacts: Bool = false) -> ContextPanel.Facts {
        let folder = "/Users/someone/Sites/coffee-store"
        return ContextPanel.Facts(tool: tool, model: "Qwen4-35B-A3B", engine: "oMLX", engineWindow: window, tokens: 0, folder: folder,
                                  running: running, chatMode: chatMode, compacts: compacts, busy: busy,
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
        check(codex.subtitle == "Codex · Qwen4-35B-A3B" && codex.percent == "47%" && codex.totalTag && codex.memory.title == "Instructions…"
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
        check(none.segments == [ContextPanel.Segment(kind: .messages, tokens: 20_000), ContextPanel.Segment(kind: .freeSpace, tokens: 111_072)],
              "and its bar is as full as its total says, not empty: \(none.segments.map(\.tokens))")
        let chat = ContextReport.total(54_000, window: 131_072, harnessWindow: true, at: at)
        let chatMode = ContextPanel.make(chat, contextFacts(window: nil, chatMode: true))
        check(chat?.source == .total && chat?.exact == true && chat?.categories == [ContextReport.Part(kind: .freeSpace, tokens: 77_072, exact: true)]
              && ContextReport.total(0, window: 1_000, at: at) == nil && ContextReport.total(10, window: nil, at: at)?.categories == []
              && chatMode.rows.isEmpty && chatMode.percent == "41%"
              && chatMode.footer == ["Window 131,072 tokens from Claude Code.", "What fills it is read after the next reply · updated \(clock)"]
              && ContextPanel.make(chat, contextFacts("codex", window: nil, chatMode: true)).footer.last
                == "What fills it is read after the next reply · updated \(clock)",
              "In the Chat view the engine's count is the total alone while the app has nothing of the chat, and the window the harness said")
        let alone = ContextPanel.make(ContextReport.total(54_000, window: nil, at: at), contextFacts("codex", window: nil, chatMode: true))
        check(chatMode.segments.map(\.tokens) == [54_000, 77_072] && chatMode.segments.first?.kind == .messages
              && alone.segments.map(\.tokens) == [54_000] && own.segments.reduce(0) { $0 + $1.tokens } == 131_072
              && ContextPanel.make(nil, contextFacts()).segments.allSatisfy { $0.kind == .freeSpace },
              "With the total alone the bar is filled to it, without a window it is full, and with nothing used it is empty")

        // The buttons.
        check(own.compact.enabled && own.note == nil && own.compact.help.hasPrefix("Types /compact into the chat")
              && own.compact.help.hasSuffix("Press Return to send it.")
              && own.mcp.enabled && own.mcp.title == "MCP Settings…" && own.mcp.help == "Opens .mcp.json, where Claude Code keeps the MCP servers it starts"
              && own.memory.enabled && own.memory.title == "Instructions…"
              && own.memory.help == "Shows CLAUDE.md and what each harness reads in this project. New chats get the changes."
              && codex.mcp.help == "Opens ~/.codex/config.toml, where Codex keeps the MCP servers it starts",
              "Compact, MCP Settings… and Instructions…, each saying what it does")
        let busy = ContextPanel.make(contextOwnReport(at), contextFacts(busy: true))
        let viewed = ContextPanel.make(contextOwnReport(at), contextFacts(chatMode: true))
        let compacting = ContextPanel.make(contextOwnReport(at), contextFacts(chatMode: true, running: false, compacts: true))
        let viewedBusy = ContextPanel.make(contextOwnReport(at), contextFacts(busy: true, chatMode: true, compacts: true))
        let ended = ContextPanel.make(contextOwnReport(at), contextFacts(running: false))
        let bare = ContextPanel.make(contextOwnReport(at), contextFacts(files: false))
        check(!busy.compact.enabled && busy.note == "Compact works when the chat is idle." && busy.compact.help == busy.note
              && !viewed.compact.enabled && viewed.note == "Claude Code cannot compact in the Chat view."
              && compacting.compact.enabled && compacting.note == nil
              && compacting.compact.help == "Has Claude Code summarize the conversation so far, and the summary takes its place in the context."
              && !viewedBusy.compact.enabled && viewedBusy.note == "Compact works when the chat is idle."
              && !ended.compact.enabled && ended.note == "Compact works while the chat runs."
              && bare.memory.enabled && bare.memory.help.hasPrefix("Write what every agent should know") && !bare.mcp.enabled
              && bare.mcp.help == "Claude Code has no file of MCP servers for this project" && bare.compact.enabled,
              "Compact waits for an idle chat in its terminal, a file that is not there cannot be opened, and instructions can be written")
        check(ContextPanel.busy(.working) && ContextPanel.busy(.waiting(ChatCall(headline: "Asks", text: "approve")))
              && !ContextPanel.busy(.done) && !ContextPanel.busy(.idle) && !ContextPanel.busy(nil),
              "A chat at work, or waiting for the person, is not idle")
        check(ContextPanel.tokens(980) == "980" && ContextPanel.tokens(1_000) == "1000" && ContextPanel.tokens(1_024) == "1.0K"
              && ContextPanel.tokens(54_000) == "52.7K" && ContextPanel.tokens(1_234_567) == "1.2M"
              && ContextPanel.tokens(1_029_769) == "1.0M" && ContextPanel.tokens(1_023_948) == "999.9K" && ContextPanel.percent(0.004) == "<1%"
              && ContextPanel.percent(0) == "0%" && ContextPanel.share(0.0024) == "0.2%",
              "Tokens in the status bar's unit, where a K is 1,024 of them, and shares as the rows and the heading give them")
    }

    // MARK: The app's own estimate

    /// The transcript keeps up what the conversation is made of as its items come, and it is what the whole conversation read
    /// again would say.
    static func contextWeights() {
        var transcript = ChatTranscript(session: ChatSession(harness: "vibe", folder: "/p", model: "m", permission: .ask))
        func whole() -> ContextWeight { .of(transcript.turns) }
        let events: [ChatEvent] = [
            .turnStarted(id: "1"), .user(id: "u1", ChatUserMessage(text: "Read the cart")), .thinkingDelta(id: "th", "The person wants it read"),
            .textDelta(id: "a1", "I read "), .textDelta(id: "a1", "it."), .text(id: "a1", "I will read it."),
            .toolStarted(id: "t1", name: "read", kind: .read, title: "cart.ts"), .toolInputDelta(id: "t1", #"{"path":"#), .toolInput(id: "t1", #"{"path":"cart.ts"}"#),
            .toolOutputDelta(id: "t1", "const "), .toolOutputDelta(id: "t1", "cart = []"), .toolFinished(id: "t1", output: "const cart = []\n", failed: false),
            .toolStarted(id: "t2", name: "task", kind: .other, title: "Look around"),
            .child(of: "t2", .textDelta(id: "c1", "What a subagent says is its own")), .toolFinished(id: "t2", output: "Nothing there", failed: false),
        ]
        var same = true
        for event in events { transcript.apply(event); same = same && transcript.weight == whole() }
        // What still comes counts by its bytes: here the reply and the thinking, which nothing has ended yet.
        let size = ContextMeasure.length
        check(same && transcript.weight == ContextWeight(user: size("Read the cart"), assistant: 15, calls: 4 + size(#"{"path":"cart.ts"}"#) + 4 + size("Look around"),
                                                         results: size("const cart = []\n") + size("Nothing there"), count: 2, thinking: 24),
              "The prompts, the replies, the calls with their input and what they gave back, piece by piece, the thinking apart and without a subagent's own words: \(transcript.weight)")
        transcript.apply(.turnEnded(.endTurn, usage: nil))
        transcript.apply(.turnStarted(id: "2"))
        transcript.apply(.user(id: "u2", ChatUserMessage(text: "And now?")))
        transcript.forget(from: "u2")
        check(transcript.weight == whole() && transcript.weight.user == size("Read the cart"), "A message taken back is not in it")
        transcript.carry(transcript.turns)
        check(transcript.weight == whole() && transcript.weight.count == 2, "and turns put in the place of others are")
        transcript.apply(.compaction(id: "c", ChatCompaction(automatic: true, before: 100, done: true)))
        transcript.apply(.textDelta(id: "a2", "Go on"))
        check(transcript.weight == ContextWeight(assistant: 5) && transcript.weight == whole() && transcript.compactions == 1,
              "After a compaction it is what came since, also read again from the turns")
        transcript.apply(.cleared(session: nil))
        check(transcript.weight == ContextWeight(), "and a cleared conversation is made of nothing")

        // A long chat costs no more than a new one: what an event adds is added, and nothing is gone through again.
        func write(_ long: inout ChatTranscript, _ id: String) -> Double {
            let clock = ContinuousClock(), piece = "word "
            return clock.measure { for _ in 0 ..< 20_000 { long.apply(.textDelta(id: id, piece)) } } / .microseconds(20_000)
        }
        var short = ChatTranscript(session: ChatSession(harness: "vibe", folder: "/p", model: "m", permission: .ask)), long = short
        short.apply(.turnStarted(id: "0"))
        for turn in 0 ..< 40 {
            long.apply(.turnStarted(id: "l\(turn)"))
            for step in 0 ..< 25 {
                long.apply(.toolStarted(id: "l\(turn)-\(step)", name: "read", kind: .read, title: "cart.ts"))
                long.apply(.toolFinished(id: "l\(turn)-\(step)", output: String(repeating: "const cart = []\n", count: 105), failed: false))
            }
        }
        long.apply(.turnStarted(id: "last"))
        let one = write(&short, "s"), many = write(&long, "s"), clock = ContinuousClock()
        let base = ContextBase(fixed: 10_000, beside: 0, model: "m"), total = ContextReport.total(460_000, window: 1_000_000, at: .distantPast), weight = long.weight
        let made = clock.measure { for _ in 0 ..< 1_000 { _ = total?.filled(weight, base: base) } } / .microseconds(1_000)
        check(long.weight.tokens > 400_000 && many < one * 10 + 20, String(format: "A piece of a reply takes %.2f µs in a new chat and %.2f µs in one of %d tokens; the parts take %.1f µs, once the popover asks",
                                                                          one, many, long.weight.tokens, made))
    }

    static func contextFilled() {
        let at = contextMoment("2026-12-27T21:00:00.000Z")
        func parts(_ report: ContextReport?) -> Int { report?.categories.filter(\.kind.used).reduce(0) { $0 + $1.tokens } ?? 0 }
        let weight = ContextWeight(user: 400, assistant: 1_600, calls: 2_000, results: 36_000, count: 12)
        let total = ContextReport.total(22_000, window: 131_072, harnessWindow: true, at: at)
        let known = total?.filled(weight, base: ContextBase(fixed: 12_000, beside: 100, model: "m"))
        check(known?.source == .chat && known?.tokens(.other) == 12_000 && known?.tokens(.toolResults) == 9_000 && known?.tokens(.messages) == 1_000 && parts(known) == 22_000
              && known?.categories.first { $0.kind == .messages }?.items == [.init(name: "Tool calls", tokens: 500, count: 12), .init(name: "Assistant", tokens: 400), .init(name: "User", tokens: 100)]
              && known?.categories.filter(\.kind.used).allSatisfy { !$0.exact } == true && known?.tokens(.freeSpace) == 109_072 && known?.harnessWindow == true,
              "With the first request's count known, the rest of the total is the conversation, shared by the length of its text: \(known?.categories.map { "\($0.kind) \($0.tokens)" } ?? [])")
        let guessed = total?.filled(weight, base: ContextBase(fixed: 10_400, beside: 0, model: "m", doubt: .late))
        check(parts(guessed) == 22_000 && guessed?.guessed == true && known?.guessed == false
              && ContextPanel.make(guessed, contextFacts("vibe", chatMode: true)).footer.last == "System prompt is a guess: this chat began before the app counted.",
              "A guess of the system prompt is said to be one")
        let sums = [4_401, 4_407, 10_001, 12_001, 21_999, 404_321].map { total in
            parts(ContextReport.total(total, window: 1_000_000, at: at)?.filled(weight, base: ContextBase(fixed: 4_400, beside: 0, model: "m"))) - total
        }
        check(sums.allSatisfy { $0 == 0 }, "Whatever the total, the parts are never more than it nor less: \(sums)")
        check(total?.filled(weight, base: nil) == nil && total?.filled(ContextWeight(), base: ContextBase(fixed: 10, beside: 0, model: "m")) == nil && total?.filled(weight, base: ContextBase(fixed: 22_000, beside: 0, model: "m")) == nil,
              "With nothing of the chat's text, or nothing left for it, no part is said")
        let panel = ContextPanel.make(known, contextFacts("vibe", window: 131_072, chatMode: true, compacts: true))
        check(panel.rows.map(\.title) == ["System prompt and tools", "Messages"] && panel.rows.allSatisfy { $0.exact == false } && panel.totalTag
              && panel.row("messages")?.children.map(\.title) == ["Tool results", "Tool calls", "Assistant", "User"]
              && panel.footer.last?.hasPrefix("Only the total is exact; parts are estimated") == true && panel.compact.offered && !panel.mcp.offered,
              "Mistral Vibe's popover: its parts, each an estimate, the total exact, and Compact, which it has, but no MCP Settings: \(panel.footer)")
        let none = ContextPanel.make(known, contextFacts("opencode", window: 131_072, chatMode: true))
        check(!none.compact.offered && !none.mcp.offered && none.memory.offered && none.note == "OpenCode cannot compact in the Chat view.",
              "One that can't compact has no button for it, and the popover says so")

        check(ChatSurface.harnesses.allSatisfy { (ContextBase.usual[$0] ?? 0) > 1_000 },
              "Each harness has a usual figure, for a chat that nobody counted from its beginning")
        // What Hermes Agent says only the start of counts as long as it says it was.
        func tool(_ output: String, in harness: String = "hermes") -> ContextWeight {
            var call = ChatToolCall(name: "terminal", kind: .execute, title: "head cart.ts")
            call.output = output
            return ContextWeight(ChatItem(id: "t", content: .tool(call)), harness: harness)
        }
        check(tool("import Foundation\n... (23996 chars total, truncated)\n- **exit_code:** 0").results == 23_996 && tool("a (12 chars total) b").results == 20,
              "An output cut by its harness counts whole")
        func said(_ length: String) -> String { "The order\n... (\(length) chars total, truncated)" }
        check(["vibe", "claude"].allSatisfy { tool(said("23996"), in: $0).results == said("23996").utf8.count },
              "The same words in a page or a file that another harness's agent read are words like any other")
        check(["-5", "3", "99999999999999999999"].allSatisfy { tool(said($0)).results == said($0).utf8.count } && tool(said("\(Int.max)")).results == 1 << 26,
              "A length that can't be true is not believed, and none counts for more than a context holds")

        // A newer total under a harness's own count.
        let own = contextOwnReport(at)
        func newer(_ total: Int) -> ContextReport { ContextReport.total(total, window: 131_072, harnessWindow: true, at: at.addingTimeInterval(60))! }
        let more = own.grown(to: newer(64_000), since: ContextWeight(user: 100, assistant: 900, results: 9_000))
        check(more?.tokens(.toolResults) == 14_200 + 9_000 && parts(more) == 64_000 && more?.tokens(.systemTools) == 14_600 && more?.countedAt == at
              && more?.categories.first { $0.kind == .mcpTools }?.items.count == 2 && more?.compactsAt == 98_072 && more?.tokens(.autoCompactBuffer) == 33_000,
              "What came since is shared by its length, the parts beside the messages stay: \(more?.categories.map { "\($0.kind) \($0.tokens)" } ?? [])")
        let less = own.grown(to: newer(42_500), since: ContextWeight(user: 100))
        check(less?.tokens(.toolResults) == 7_100 && less?.tokens(.messages) == 4_400 && parts(less) == 42_500, "One that grew smaller takes from each its share")
        check(own.grown(to: newer(30_000), since: ContextWeight()) == nil, "A total smaller than what was counted beside the messages makes it untrue")
    }

    /// A model that thinks for 4,000 tokens before each reply, with each way a harness counts and each way a chat template keeps what
    /// was thought: the system prompt and the tools stay what they are, and the thinking is told apart from the messages.
    static func contextThinking() {
        enum Way: CaseIterable { case apart, whole, prompt }
        let system = 10_000, thinks = 4_000
        for (inTurn, after) in [(false, false), (true, false), (true, true)] {
            for way in Way.allCases {
                for shows in [1.0, 1.3] {
                    let name = "\(way), \(inTurn ? after ? "all of it stays" : "it stays in the turn" : "it goes"), shown as \(Int(Double(thinks) * shows))"
                    var ledger = ContextLedger(), text = 0, turn = 0, past = 0, worst = 0, off = 0, missed = 0
                    let shown = Int(Double(thinks) * shows)
                    // The person's message, then a small and a large result, in each of six turns. `replies`: the model's requests in a turn.
                    for round in 0 ..< 6 {
                        past += turn
                        turn = 0
                        var fresh = round > 0
                        text += 20
                        for result in round == 0 ? [] : [30, 6_000] {
                            step(reply: 25, fresh)
                            fresh = false
                            text += 25 + result
                            turn += 1
                        }
                        step(reply: 40, fresh)
                        text += 40
                        turn += 1
                    }
                    func step(reply: Int, _ fresh: Bool) {
                        let kept = ((inTurn ? turn : 0) + (after ? past : 0)) * thinks, prompt = system + text + kept
                        let context = way == .prompt ? prompt : prompt + reply + thinks
                        let count = ContextLedger.Count(context: context, prompt: way == .whole ? nil : prompt, text: text, reply: reply, thought: way == .prompt ? 0 : shown,
                                                        turn: turn * shown, past: past * shown, fresh: fresh)
                        ledger.take(count)
                        // What it says from the second turn on, once it could tell.
                        guard let base = ledger.base else { return check(false, name) }
                        off = max(off, abs(base.fixed - system))
                        guard text > 100 else { return }
                        missed = max(missed, abs(ledger.thinking(beside: base.fixed) - kept - (way == .prompt ? 0 : thinks)))
                        worst = max(worst, kept)
                    }
                    // Only shown and never counted, its size is the estimate's: a third more is the most it is off by until the counts tell it.
                    let slack = way == .whole && shows > 1 ? shown - thinks + 50 : 50
                    check(off <= slack, "\(name): the system prompt and the tools are 10,000, off by \(off)")
                    check(missed <= max(slack, way == .apart ? 50 : (worst + thinks) * 35 / 100), "\(name): what is thinking of up to \(worst + thinks), off by \(missed)")
                }
            }
        }
        // Said to be as large as it is, a harness that neither shows the thinking nor counts it has it in the system prompt: nothing tells it.
        var counted = ContextLedger()
        counted.take(.init(context: 14_020, prompt: 10_010, text: 10, reply: 10))
        check(counted.base?.fixed == 10_000 && counted.thinking(beside: 10_000) == 4_000, "Thinking that is only counted, and never shown, is told by the reply's count")
        var long = ContextLedger()
        long.take(.init(context: 40_000, prompt: 40_000, text: 29_000, turn: 4_000))
        check(long.base?.sure == false, "A first count long after the beginning is not sure")
        var picture = ContextLedger()
        picture.take(.init(context: 12_000, prompt: 12_000, text: 10, blind: true))
        check(picture.base?.sure == false, "nor is one with a picture beside the words, whose size nobody says")
        check(counted.repeats(.init(context: 14_020, text: 900)) && !counted.repeats(.init(context: 14_050, text: 900)), "A count said again tells nothing")

        // In the parts it is a row of the messages, and everything still adds up.
        let at = contextMoment("2026-12-28T00:00:00.000Z"), weight = ContextWeight(user: 400, assistant: 1_600, calls: 2_000, results: 36_000, count: 12, thinking: 16_000)
        let report = ContextReport.total(26_000, window: 131_072, at: at)?.filled(weight, base: ContextBase(fixed: 12_000, beside: 100, model: "m"), thinking: 4_000)
        check(report?.total == 26_000 && report?.tokens(.other) == 12_000 && report?.tokens(.toolResults) == 9_000 && report?.tokens(.messages) == 5_000 && report?.tokens(.freeSpace) == 105_072
              && report?.categories.first { $0.kind == .messages }?.items.map(\.name) == ["Tool calls", "Thinking", "Assistant", "User"]
              && report?.categories.reduce(0, { $0 + $1.tokens }) == 131_072, "Thinking is a row under Messages, and swells no other: \(report?.categories.map { "\($0.kind) \($0.tokens)" } ?? [])")
        let newer = ContextReport.total(68_000, window: 131_072, harnessWindow: true, at: at)!
        let grown = contextOwnReport(at).grown(to: newer, since: ContextWeight(user: 100, assistant: 900, results: 9_000, thinking: 16_000), thinking: 4_000)
        check(grown?.categories.first { $0.kind == .messages }?.items.first { $0.name == "Thinking" }?.tokens == 4_000 && grown?.tokens(.toolResults) == 14_200 + 9_000
              && grown?.tokens(.systemTools) == 14_600, "nor under Claude Code's own count while it works")
    }

    /// The kinds of text, against Qwen3's own tokenizer: four characters to a token are four times too few for a table of numbers.
    static func contextMeasured() {
        let numbers = contextNumbers(150)
        func hex(_ start: Int) -> String {
            var value = UInt32(start), all = ""
            for _ in 0 ..< 5 { value = value &* 1_103_515_245 &+ 12_345; all += String(format: "%08x", value) }
            return all
        }
        let hashes = (0 ..< 120).map { hex($0 + 1) + "  Sources/File\($0).swift" }.joined(separator: "\n")
        let log = (0 ..< 120).map { String(format: "192.168.%d.%d - - [28/Dec/2026:%02d:%02d:07 +0100] \"GET /cart/%d HTTP/1.1\" 200 %d", $0 % 7, $0 * 3 % 250, $0 % 24, $0 % 60, $0 * 37, $0 * 7_919 % 99_991) }
            .joined(separator: "\n")
        let prose = String(repeating: "The cart keeps what the person put into it until they pay. When a price changes in between, the page says so before the order goes, and asks once more. ", count: 40)
        let code = String(repeating: "    func total(_ cart: Cart, with coupon: Coupon?) -> Decimal {\n        let sum = cart.items.reduce(0) { $0 + $1.price * Decimal($1.count) }\n"
            + "        guard let coupon, coupon.isValid else { return sum }\n        return sum * (1 - coupon.share)\n    }\n\n", count: 30)
        let slovene = String(repeating: "Košarica hrani izdelke, dokler jih kupec ne plača. Če se cena vmes spremeni, ga stran na to opozori, še preden naročilo odda. ", count: 40)
        for (name, text, real) in [("numbers", numbers, 7_001), ("hashes", hashes, 5_099), ("a log", log, 7_796), ("prose", prose, 1_361), ("code", code, 1_920), ("Slovene", slovene, 2_082)] {
            let said = ContextReport.tokens(characters: ContextMeasure.length(text))
            check(abs(said - real) * 100 <= real * 22, "\(name) of \(text.count) characters takes \(real) tokens, and is thought to take \(said)")
        }
        check(ContextMeasure.length("") == 0 && ContextMeasure.length("a") > 0, "Nothing takes nothing")
    }
    /// A report's parts as a failed check shows them.
    static func contextSaid(_ report: ContextReport?) -> String {
        report.map { "\($0.total): " + $0.categories.map { "\($0.kind) \($0.tokens)" + ($0.items.isEmpty ? "" : "(" + $0.items.map { "\($0.name) \($0.tokens)" }.joined(separator: ", ") + ")") }.joined(separator: ", ") } ?? "none"
    }
    static func contextNumbers(_ rows: Int) -> String {
        (0 ..< rows).map { row in
            let a = row * 7_919 % 9_973, b = row * 104_729 % 997
            return String(format: "2026-12-%02dT%02d:%02d:00,%d.%03d,%d.%03d,%d.%03d", row % 28 + 1, row % 24, row * 7 % 60, a, b, a * 31 % 9_973, b * 17 % 997, a * 57 % 9_973, b * 41 % 997)
        }.joined(separator: "\n")
    }

    /// What the person's first message brings along is theirs, not the system prompt's: ten kilobytes of numbers, or a file.
    static func contextFirst() {
        func first(_ system: Int, _ real: Int, thought to: Int, blind: Bool = false) -> ContextLedger {
            var ledger = ContextLedger()
            ledger.take(.init(context: system + real + 6, prompt: system + real, text: to, reply: 6, blind: blind, begins: true, alone: true))
            return ledger
        }
        let small = first(1_316, 40, thought: 30).base
        check(small?.sure == true && small?.fixed == 1_326, "Beside a short first message it is sure: \(String(describing: small))")
        // 10 KB of numbers in Pi, as the estimate has them, and as one that thought four characters to a token had them.
        for estimate in [9_300, 2_646] {
            let pasted = first(1_316, 10_422, thought: estimate)
            check(pasted.base?.sure == false && pasted.base?.doubt == .opening, "Beside ten kilobytes of numbers it is not: \(String(describing: pasted.base))")
            check(estimate < 5_000 || pasted.base?.range.contains(1_300) == true, "What the harness usually takes is possible then: \(String(describing: pasted.base?.range))")
            check(pasted.owed(beside: 1_316) == 10_422 - estimate, "and what is left over is the message's")
        }
        // A project with much of its own: the usual figure can't be it, so the app's own estimate stands, as a guess.
        let own = first(7_100, 800, thought: 760).base
        check(own?.sure == false && own?.range.contains(4_400) == false && own?.fixed == 7_140, "More than usual is seen to be: \(String(describing: own))")
        let picture = first(10_400, 1_500, thought: 8, blind: true)
        check(picture.base?.sure == false && picture.base?.range.contains(10_400) == true && picture.owed(beside: 10_400) == 1_492, "A picture is the message's too")

        // A file's text goes in the message's words, and stays counted though the chat doesn't show it.
        var message = ChatUserMessage(text: "What is odd in this file?", attachments: [ChatAttachment(path: "/p/numbers.csv", kind: .file, words: contextNumbers(150))])
        message.attachments[0].length = ContextLength(characters: message.attachments[0].words.map(ContextMeasure.length))
        guard case .text(let sent)? = message.parts.first else { return check(false, "It is sent as words") }
        message.attachments[0].words = nil
        let shown = ContextWeight(ChatItem(id: "u", content: .user(message))).user, read = ContextWeight(ChatItem(id: "u", content: .user(.restored(sent)))).user
        check(shown > 24_000 && abs(shown - read) < 100, "A file of 7,001 tokens counts with the message, now and read back: \(shown) and \(read)")
        check(ChatUserMessage.restored(sent) == message, "and the message is the same as ever")
    }

    /// A model thinks for 5,000 tokens over one reply, and its chat template drops that with the next message: nobody compacted. A
    /// harness that did, without a word, is still seen, also with a model that thinks.
    static func contextFell() {
        for system in [1_316, 4_322, 10_352] {
            for says in [true, false] {
                func count(_ text: Int, _ reply: Int, thought: Int = 0, past: Int = 0, kept: Int? = nil) -> ContextLedger.Count {
                    let prompt = system + (kept ?? text)
                    return .init(context: prompt + reply + thought, prompt: says ? prompt : nil, text: text, reply: reply, thought: thought, past: past, fresh: true, begins: text < 50, alone: text < 50)
                }
                var ledger = ContextLedger()
                ledger.take(count(3, 6))
                ledger.take(count(5_800, 40))
                ledger.take(count(5_860, 10, thought: 5_000))
                check(ledger.thinking(beside: system) == 5_000, "While the reply that thought is the newest, its thinking is told apart: \(ledger.thinking(beside: system))")
                let next = count(5_890, 6, past: 5_000)
                check(!ledger.fell(next), "\(system), \(says): thinking that is dropped is no compaction")
                ledger.take(next)
                check(ledger.thinking(beside: system) == 0 && ledger.staysAfter == false && ledger.kept(beside: system) == 0, "and is gone from the count: \(ledger.thinking(beside: system))")
                ledger.take(count(5_920, 10, thought: 5_000, past: 5_000))
                let compacted = count(5_950, 6, past: 10_000, kept: 700)
                check(ledger.fell(compacted), "\(system), \(says): a conversation of 700 tokens where 5,950 are known was compacted")
                ledger.restart()
                ledger.take(count(30, 6, kept: 700))
                check(ledger.kept(beside: system) == 670 && ledger.base?.sure == says, "and what is beyond the new texts was kept: \(ledger.kept(beside: system))")
            }
        }
    }

    /// Claude Code counts a request as it begins and as its reply is there, sometimes only once the reply's call is over. A Goose turn may leave a
    /// reply's thinking out. Neither makes up thinking.
    static func contextCountedTwice() {
        var ledger = ContextLedger()
        ledger.take(.init(context: 12_001, prompt: 12_000, text: 5, begins: true, alone: true))
        ledger.take(.init(context: 16_030, prompt: 12_000, text: 5_745, turn: 4_000, begins: true))
        check(ledger.thinking(beside: 11_995) == 4_030 && ledger.base?.fixed == 11_995, "The reply took 4,030, also where its call is over: \(ledger.thinking(beside: 11_995))")
        ledger.take(.init(context: 21_776, prompt: 21_775, text: 5_775, turn: 4_000))
        ledger.take(.init(context: 25_816, prompt: 21_775, text: 5_775, reply: 40, thought: 4_000, turn: 4_000))
        check(ledger.staysInTurn == true && abs(ledger.thinking(beside: 11_995) - 8_005) < 60, "Thinking that stays in the turn is there once: \(ledger.thinking(beside: 11_995))")
        // The count as it begins may be missed: the next one is of the same reply all the same, and its thinking is there once.
        ledger.take(.init(context: 21_870, prompt: 17_840, text: 12_875, turn: 4_000, past: 8_000, fresh: true))
        ledger.take(.init(context: 28_871, prompt: 28_870, text: 12_875, turn: 4_000, past: 8_000))
        check(abs(ledger.thinking(beside: 11_995) - 4_000) < 60, "In a turn whose first count came late too: \(ledger.thinking(beside: 11_995))")
        // Three requests of a turn: the third one's prompt has the thinking of the first alone.
        var goose = ContextLedger()
        goose.take(.init(context: 4_330, prompt: 4_325, text: 3, reply: 5, begins: true, alone: true))
        for turn in 0 ..< 2 { goose.take(.init(context: 4_322 + 40 + turn * 4_040, prompt: 4_322 + 40 + turn * 4_040, text: 40 + turn * 40, turn: turn * 4_000, fresh: turn == 0)) }
        check(goose.staysInTurn == true, "It stays in the turn")
        goose.take(.init(context: 8_500, prompt: 8_500, text: 178, turn: 8_000))
        check(goose.thinking(beside: 4_322) == 4_000, "and one that the harness leaves out is not counted: \(goose.thinking(beside: 4_322))")
    }

    /// What came before the first word is the rows over Messages, never a figure of its own, in every harness.
    static func contextStart() {
        let at = contextMoment("2026-12-28T05:00:00.000Z"), weight = ContextWeight(user: 400, assistant: 1_600, results: 6_000)
        for tool in ChatSurface.harnesses.sorted() {
            let base = ContextBase(fixed: ContextBase.usual[tool] ?? 0, beside: 3, model: "m")
            var facts = contextFacts(tool, chatMode: true)
            facts.reads = 800
            let panel = ContextPanel.make(ContextReport.total(base.fixed + 2_000, window: 131_072, at: at)?.filled(weight, base: base), facts)
            let above = panel.rows.filter { $0.kind != .messages }.reduce(0) { $0 + $1.tokens }, seconds = Int((Double(base.fixed) / 800).rounded())
            check(panel.start?.tokens == above && above == base.fixed && panel.start?.exact == false
                  && panel.start?.words == "Before your first word: ≈ \(ContextPanel.tokens(above))" + (base.fixed >= 1_600 ? ", about \(seconds) s to read" : ""),
                  "\(tool): what came before the first word is the rows over Messages: \(panel.start?.words ?? "none")")
        }
        // Claude Code's own count: every part, and no ≈ where all of them are exact.
        let own = contextOwnReport(at), panel = ContextPanel.make(own, contextFacts())
        check(panel.start?.tokens == panel.rows.filter { $0.kind != .messages }.reduce(0) { $0 + $1.tokens } && panel.start?.exact == panel.rows.filter { $0.kind != .messages }.allSatisfy { $0.exact == true }
              && panel.start?.time == nil && panel.start?.help.contains("tokens a second") == false, "Claude Code's own parts, and no time where no speed was measured: \(panel.start?.words ?? "none")")
        check(panel.start?.help == "What Claude Code, your instructions and Shellstar send before your first message. An engine with a cache reads it once, for as long as it keeps it.",
              "Its help promises no cache that the engine may not have: \(panel.start?.help ?? "")")
        // Not while only the total is known, nor beside a guess or a figure of another chat's.
        let total = ContextReport.total(30_000, window: 131_072, at: at)
        check(ContextPanel.make(total, contextFacts("pi", chatMode: true)).start == nil && ContextPanel.make(nil, contextFacts("pi", chatMode: true)).start == nil, "A total alone says nothing of it")
        for doubt in [ContextBase.Doubt.late, .opening, .thinking, .borrowed] {
            check(ContextPanel.make(total?.filled(weight, base: ContextBase(fixed: 10_400, beside: 0, model: "m", doubt: doubt)), contextFacts("vibe", chatMode: true)).start == nil, "nor does a figure that is not the chat's own: \(doubt)")
        }
        check(ContextPanel.Start.time(19) == "19 s" && ContextPanel.Start.time(60) == "1 min" && ContextPanel.Start.time(80) == "1 min 20 s", "Seconds up to a minute, then minutes")
    }

    /// Numbers that a page, a file, an engine or a harness gives may be anything. No sum of them brings the app down, and none is more than counts
    /// as tokens at all.
    static func contextNonsense(_ root: URL) throws {
        let most = HookWire.mostTokens, words = "The order\n... (\(Int.max) chars total, truncated)"
        for harness in ["hermes", "vibe"] {
            var transcript = ChatTranscript(session: ChatSession(harness: harness, folder: "/p", model: "m", permission: .ask))
            transcript.apply(.turnStarted(id: "1"))
            transcript.apply(.user(id: "u", ChatUserMessage(text: "Read the orders")))
            for id in ["a", "b", "c"] {
                transcript.apply(.toolStarted(id: id, name: "read", kind: .read, title: "orders"))
                transcript.apply(.toolFinished(id: id, output: words, failed: false))
            }
            check(transcript.weight.tokens > 0 && transcript.weight.tokens < most && transcript.weight == .of(transcript.turns, harness: harness),
                  "\(harness): a page that names a length beyond all numbers leaves a chat that can be counted, also when it is read again: \(transcript.weight.tokens)")
        }
        let huge = ContextWeight(user: .max, assistant: .max, calls: .max, results: .max, summary: .max, count: .max, thinking: .max)
        check((huge + huge).tokens > 0 && ((huge + huge) - huge).floored.tokens >= 0 && (ContextWeight() - huge - huge).floored == ContextWeight(), "Weights can be added and taken away whatever is in them")

        var usage = ChatUsage(input: .max, cachedInput: .max, output: -7, context: .max, prompt: .max, window: .max)
        usage = usage.and(usage).and(usage)
        usage.window = .max
        check(usage.input == most && usage.output == 0 && usage.context == most && usage.window == most && ChatUsage().input == nil, "What a harness says of its tokens is held to what counts as tokens: \(usage)")
        let numbers = "{\"inputTokens\":\(Int.max),\"cachedInputTokens\":\(Int.min),\"outputTokens\":\(Int.max),\"totalTokens\":0}"
        let codex = CodexAppServerEngine.usage(try JSONDecoder().decode(CodexAppServer.TokenUsage.self, from: Data("{\"last\":\(numbers),\"total\":\(numbers),\"modelContextWindow\":\(Int.max)}".utf8)))
        check(codex.input == most && codex.context == most && codex.window == most, "Codex's too, which are read as they come: \(codex)")
        check(ContextReport.codexWindow(own: .max - 1, listed: .max).window == most, "and a window that an engine lists")
        let part = "{\"id\":\"mcp_tools\",\"name\":\"MCP tools\",\"tokens\":8000000000000000}"
        let own = try JSONDecoder().decode(ClaudeStreamJSON.self, from: Data("""
            {"categories":[\(Array(repeating: part, count: 1_300).joined(separator: ","))],"totalTokens":-4,"maxTokens":131072,"messageBreakdown":{"toolResultTokens":-9,"userMessageTokens":5}}
            """.utf8))
        let report = ClaudeStreamContextUsage(own).flatMap { ContextReport.claudeCode($0, at: .distantPast) }
        check(report?.categories.allSatisfy { $0.tokens >= 0 } == true && ContextPanel.make(report, contextFacts()).percent != nil, "Claude Code's own count as well: \(report?.total ?? -1)")

        // And what the status bar reads of the records in a terminal.
        let claude = root.appendingPathComponent("nonsense.jsonl"), rollout = root.appendingPathComponent("rollout-nonsense.jsonl")
        try contextLines([["type": "assistant", "isSidechain": false,
                           "message": ["model": "m", "usage": ["input_tokens": Int.max, "cache_creation_input_tokens": Int.max, "cache_read_input_tokens": Int.max, "output_tokens": 7]]]])
            .write(to: claude, atomically: true, encoding: .utf8)
        try contextLines([["type": "event_msg", "payload": ["type": "token_count", "info": ["last_token_usage": ["total_tokens": Int.max]]]]]).write(to: rollout, atomically: true, encoding: .utf8)
        check(LiveSession.facts(in: claude)?.tokens == 7 && CodexStore.facts(in: rollout)?.tokens == 0, "Counts in the records that can be none are none")

        let row = #"{"request_id":"r","processed":1e300,"total":1e301,"speed":1e-300,"eta":1e300,"cached_tokens":1e300,"prompt_tokens":1e300,"elapsed":1e300}"#
        let activity = EngineTurnActivity.omlx(Data("""
            {"active_models":{"models":[{"id":"m","is_loading":true,"loading_elapsed_seconds":1e300,"loading_remaining_seconds_estimate":1e300,"prefilling":[\(row),\(row),\(row)],
             "generating":[{"request_id":"g","generated_tokens":1e300,"tokens_per_second":1e300}]}]}}
            """.utf8), model: ["m"])
        var end = ChatReadingEnd()
        for _ in 0 ..< 3 { if let reading = activity?.reading { end.take(reading, at: .distantPast) } }
        let left = end.end.map { ChatReadingEnd.words($0.timeIntervalSince(.distantPast)) } ?? ""
        check(!left.isEmpty && !ChatTurnPhase.loading(left: activity?.loading?.left).words.isEmpty && Speed(generation: activity?.writing?.speed ?? 0).text.hasSuffix("tok/s"),
              "An engine that answers nonsense gives words, if foolish ones: \(left)")
        check(Speed(generation: 1e300, about: true).text.hasSuffix("tok/s") && Speed.whole(.nan) == 0 && Speed.whole(-3) == 0, "nor does a speed out of its history")
        let above = [ContextPanel.Row(id: "other", title: "System prompt and tools", kind: .other, tokens: 10_000, exact: false)]
        check(ContextPanel.Start(above, harness: "Pi", speed: 1e-300).map { $0.time == nil && $0.tokens == 10_000 } == true && ContextPanel.Start(above, harness: "Pi", speed: 1e300)?.time == nil,
              "A reading that would take days has no time")
    }

    /// Every chat's figure opens the popover once something has counted, and only then does it light up under the pointer.
    static func contextPressed(_ root: URL) async throws {
        let state = PickerState(store: Store(root.appendingPathComponent("context-pressed")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        for harness in Harness.known.map(\.id) where ChatSurface.offered(harness) {
            let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: harness, phase: .running, activity: .idle)
            state.network.set(chat.id, NetSwitches())
            state.terminals.add(chat)
            chat.limit = 131_072
            chat.hookReported(HookReport(context: 54_000))
            state.chatContext[chat.id] = ContextReport.total(54_000, window: 131_072, at: Date())
            let window = LauncherWindow.make(root: VStack(spacing: 0) { Spacer(); ChatStatusLine(state: state, chat: chat) }, size: CGSize(width: 1_100, height: 60), minimum: CGSize(width: 100, height: 40))
            try await settle(window)
            let found = elements(window).filter { $0.role == "AXButton" && $0.text.hasPrefix("Tokens the conversation takes") }
            check(found.count == 1, "\(harness): the context's figure is a button: \(found.count)")
            check(state.contextOpen == nil && found.first?.press() == true, "\(harness): it can be pressed")
            try await settle(window)
            check(state.contextOpen == chat.id, "\(harness): and opens what fills the context")
            window.contentViewController = nil
            window.close()
            state.contextOpen = nil
            state.terminals.close(chat)
        }
        let item = StatusItem(kind: .context, text: "1M", help: "The window")
        check(!item.counted, "Before anything is counted there is nothing to press")
    }

    /// The other harnesses' chats at work in the Chat view, and in their terminal.
    static func contextOthers(_ root: URL) async throws {
        let reads = Shared(0)
        var services = inert
        services.weight = { tool, _, _ in
            reads.update { $0 += 1 }
            return tool == "goose" ? ContextWeight(user: 400, results: 3_600) : nil
        }
        services.activity = { _ in nil }
        services.rollout = { _, window in
            ContextReport.estimate(total: 30_000, window: window, fixed: 11_000, memory: [.init(name: "/p/AGENTS.md", tokens: 1_000)], messages: 1_000, results: 3_000,
                                   rest: [.systemPrompt, .systemTools, .mcpTools], source: .codexRollout, at: Date(), talk: .init(user: 1_000))
        }
        let state = PickerState(store: Store(root.appendingPathComponent("context-others")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: services)
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        state.terminals.chatMode.history = { _, _, _ in nil }
        state.terminals.chatMode.retire = { _ in }
        func opened(_ tool: String, _ session: String) async -> (OpenChat, FakeChatEngine) {
            let engine = FakeChatEngine(harness: tool)
            state.terminals.chatMode.engine = { _, _ in engine }
            let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: tool, mode: .resume, phase: .running, activity: .idle)
            chat.note(session: session)
            state.network.set(chat.id, NetSwitches())
            state.terminals.add(chat)
            _ = await chat.switchToChat()
            _ = await until { chat.running && chat.conversation != nil }
            return (chat, engine)
        }
        let (vibe, engine) = await opened("vibe", "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e80")
        try await vibe.conversation?.send("Read the cart")
        await engine.say(.usage(ChatUsage(context: 5_000, prompt: 5_000, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 5_000 } && ContextPanel.busy(vibe.activity), "A Mistral Vibe chat at work")
        let base = vibe.conversation?.contextBase
        check(base?.fixed == 5_000 - (base?.beside ?? 0) && (base?.beside ?? 99) < 10, "Its first request tells the system prompt and the tools: \(String(describing: base))")
        await engine.say(.toolStarted(id: "r1", name: "read_file", kind: .read, title: "cart.ts"))
        await engine.say(.toolFinished(id: "r1", output: String(repeating: "const cart = []; ", count: 12_000), failed: false))
        await engine.say(.usage(ChatUsage(context: 56_000, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 56_000 }, "It has read a file")
        let panel = state.contextPanel(vibe)
        check(panel.total == 56_000 && panel.rows.map(\.title) == ["System prompt and tools", "Messages"] && panel.rows.reduce(0) { $0 + $1.tokens } == 56_000
              && panel.row("other")?.tokens == base?.fixed && (panel.row("messages.results")?.tokens ?? 0) > 50_000 && panel.rows.allSatisfy { $0.exact == false },
              "While it works, the popover says what fills the context: \(panel.rows.map { "\($0.title) \($0.tokens)" })")
        check(panel.footer.contains { $0.hasPrefix("Auto-compact at 988,576 (94%)") } && panel.room.map(\.title) == ["Free space", "Auto-compact buffer"] && panel.room.reduce(56_000) { $0 + $1.tokens } == 1_048_576,
              "and where Vibe compacts by itself, which the app told it: \(panel.footer) \(panel.room.map(\.tokens))")
        await engine.say(.compaction(id: "c1", ChatCompaction(automatic: true, done: true)))
        check(await until { vibe.conversation?.awaitsCount == true } && state.contextPanel(vibe).total == 0 && state.contextPanel(vibe).footer.last == "Compacted, counted again with the next message.",
              "Once it has compacted, the count from before is no more, and the popover says when the next one comes: \(state.contextPanel(vibe).footer)")
        await engine.say(.usage(ChatUsage(context: 700, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 700 } && state.contextPanel(vibe).rows.isEmpty && state.contextPanel(vibe).footer.last == "Compacted, counted again with the next message",
              "What a harness thinks is left, without its system prompt, is no count: \(state.contextPanel(vibe).footer)")
        await engine.say(.usage(ChatUsage(context: 7_000, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 7_000 } && state.contextPanel(vibe).row("other")?.tokens == base?.fixed
              && state.contextPanel(vibe).row("messages.Kept from earlier")?.tokens == 7_000 - (base?.fixed ?? 0),
              "After it compacted, the system prompt is the same and the rest is what was kept: \(state.contextPanel(vibe).allRows.map { "\($0.title) \($0.tokens)" })")
        await engine.say(.textDelta(id: "a9", String(repeating: "word ", count: 800)))
        await engine.say(.usage(ChatUsage(context: 8_000, window: 1_048_576)))
        check(await until { (state.contextPanel(vibe).row("messages.Assistant")?.tokens ?? 0) > 800 }, "and what comes after it goes beside it")
        // Copilot CLI and Goose don't say that they compacted: a much smaller count does.
        await engine.say(.toolStarted(id: "r2", name: "read_file", kind: .read, title: "shop.ts"))
        await engine.say(.toolFinished(id: "r2", output: String(repeating: "const shop = []; ", count: 8_000), failed: false))
        await engine.say(.usage(ChatUsage(context: 44_000, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 44_000 } && (state.contextPanel(vibe).row("messages.results")?.tokens ?? 0) > 30_000, "It has read another file")
        await engine.say(.textDelta(id: "a10", "Done."))
        await engine.say(.usage(ChatUsage(context: 6_500, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 6_500 } && (state.contextPanel(vibe).row("messages.results")?.tokens ?? 0) == 0
              && (state.contextPanel(vibe).row("messages.Kept from earlier")?.tokens ?? 0) > 1_400,
              "It compacted by itself: \(state.contextPanel(vibe).allRows.map { "\($0.title) \($0.tokens)" })")
        for id in ["r3", "r4"] {
            await engine.say(.toolStarted(id: id, name: "read_file", kind: .read, title: "page.html"))
            await engine.say(.toolFinished(id: id, output: "The order\n... (\(Int.max) chars total, truncated)", failed: false))
        }
        await engine.say(.usage(ChatUsage(context: 6_600, window: 1_048_576)))
        check(await until { vibe.conversation?.usage?.context == 6_600 } && state.contextPanel(vibe).rows.reduce(0) { $0 + $1.tokens } == 6_600,
              "A page that names a length beyond all numbers is read like any other: \(state.contextPanel(vibe).allRows.map { "\($0.title) \($0.tokens)" })")
        check(reads.get() == 0, "None of this reads the harness's records")
        // The record keeps what its system prompt takes, for when it is gone on with and for the next chat of the same project.
        state.noteViewChats()
        let kept = state.viewChatRecord().first { $0.harness == "vibe" }
        check(kept?.system == base?.fixed && kept?.system != nil, "The app's record keeps it: \(String(describing: kept?.system))")
        state.terminals.close(vibe)
        let (again, more) = await opened("vibe", "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e80")
        try await again.conversation?.send(String(repeating: "A long story. ", count: 4_000))
        await more.say(.usage(ChatUsage(context: 30_000, window: 1_048_576)))
        check(await until { again.conversation?.usage?.context == 30_000 } && again.conversation?.contextBase?.sure == false
              && state.contextPanel(again).row("other")?.tokens == base?.fixed && !state.contextPanel(again).footer.contains { $0.contains("guess") },
              "Gone on with, the chat has it from there, and not what the first count now would say: \(state.contextPanel(again).rows.map(\.tokens))")
        state.terminals.close(again)
        // Another chat of the project, which began before the app counted: the figure is borrowed, and said to be.
        let (old, longer) = await opened("vibe", "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e82")
        try await old.conversation?.send(String(repeating: "A long story. ", count: 4_000))
        await longer.say(.usage(ChatUsage(context: 30_000, window: 1_048_576)))
        check(await until { old.conversation?.usage?.context == 30_000 } && state.contextPanel(old).row("other")?.tokens == base?.fixed
              && state.contextPanel(old).footer.last == "System prompt is an estimate, taken from another chat.", "One that is lent says so: \(state.contextPanel(old).footer)")
        state.noteViewChats()
        check(state.viewChatRecord().first { $0.session == "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e82" }?.system == nil, "and is not kept as the chat's own")
        state.terminals.close(old)
        // A first message with ten kilobytes of numbers in it, and one with a reply that thought where nobody says how long: neither figure is
        // kept, nor lent to the chats after it.
        let (qwen, table) = await opened("qwen", "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e83")
        try await qwen.conversation?.send("What is odd in these numbers? " + contextNumbers(220))
        await table.say(.textDelta(id: "a1", "Nothing is."))
        await table.say(.usage(ChatUsage(context: 10_352 + 10_300 + 6, prompt: 10_352 + 10_300, window: 1_048_576)))
        check(await until { (qwen.conversation?.usage?.context ?? 0) > 20_000 } && state.contextPanel(qwen).row("other")?.tokens == 10_300
              && (state.contextPanel(qwen).row("messages.User")?.tokens ?? 0) > 10_250 && state.contextPanel(qwen).footer.last?.contains("too much came with the first message") == true,
              "The numbers are the person's: \(state.contextPanel(qwen).allRows.map { "\($0.title) \($0.tokens)" }) \(state.contextPanel(qwen).footer)")
        let (thinks, slow) = await opened("goose", "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e84")
        try await thinks.conversation?.send("Say hello")
        await slow.say(.thinkingDelta(id: "t1", String(repeating: "maybe the person wants this ", count: 600)))
        await slow.say(.textDelta(id: "a1", "Hello."))
        await slow.say(.usage(ChatUsage(context: 4_322 + 3 + 3_000 + 2, window: 1_048_576)))
        check(await until { thinks.conversation?.usage?.context == 7_327 } && thinks.conversation?.contextBase?.sure == false
              && state.contextPanel(thinks).row("other")?.tokens == 4_400 && (state.contextPanel(thinks).row("messages.Thinking")?.tokens ?? 0) > 2_700,
              "Nor is thinking the system prompt's: \(state.contextPanel(thinks).allRows.map { "\($0.title) \($0.tokens)" })")
        state.noteViewChats()
        check(state.viewChatRecord().filter { ["qwen", "goose"].contains($0.harness) }.allSatisfy { $0.system == nil }, "Neither is kept")
        // At the turn's end Goose says the prompt apart: then it is.
        await slow.say(.usage(ChatUsage(output: 3_002, context: 7_327, prompt: 4_325, window: 1_048_576)))
        check(await until { thinks.conversation?.contextBase?.sure == true } && state.contextPanel(thinks).row("other")?.tokens == thinks.conversation?.contextBase?.fixed
              && abs((thinks.conversation?.contextBase?.fixed ?? 0) - 4_322) < 5, "until the harness says the prompt apart: \(String(describing: thinks.conversation?.contextBase))")
        let thought = state.contextPanel(thinks).row("messages.Thinking")?.tokens ?? 0
        await slow.say(.turnEnded(.endTurn, usage: ChatUsage(output: 9_000, context: 7_327, window: 1_048_576)))
        check(await until { thinks.conversation?.busy == false } && state.contextPanel(thinks).row("messages.Thinking")?.tokens == thought && abs(thought - 3_000) < 20,
              "What all of a turn's replies took says nothing of one: \(thought) and \(state.contextPanel(thinks).row("messages.Thinking")?.tokens ?? 0)")
        state.terminals.close(qwen)
        state.terminals.close(thinks)
        let (omp, first) = await opened("omp", "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e81")
        try await omp.conversation?.send(String(repeating: "A long story. ", count: 4_000))
        await first.say(.usage(ChatUsage(context: 30_000, window: 1_048_576)))
        check(await until { omp.conversation?.usage?.context == 30_000 } && state.contextPanel(omp).row("other")?.tokens == 10_100
              && state.contextPanel(omp).footer.last?.hasPrefix("System prompt is a guess") == true,
              "One that nobody counted from its beginning has the harness's usual figure, and says that it is a guess: \(state.contextPanel(omp).footer)")
        state.terminals.close(omp)

        let (codex, server) = await opened("codex", "01a27400-0000-7000-8000-0000000000c2")
        try await codex.conversation?.send("Read the cart")
        await server.say(.usage(ChatUsage(context: 30_000, window: 131_072)))
        check(await until { state.rolloutContext[codex.id] != nil } && state.contextPanel(codex).rows.map(\.id) == ["other", "memoryFiles", "messages"]
              && state.contextPanel(codex).total == 30_000, "Codex in the Chat view has the parts its rollout says, as in its terminal: \(state.contextPanel(codex).rows.map(\.id))")
        await server.say(.usage(ChatUsage(context: 34_000, window: 131_072)))
        check(await until { state.contextPanel(codex).total == 34_000 } && state.contextPanel(codex).rows.reduce(0) { $0 + $1.tokens } == 34_000
              && state.contextPanel(codex).row("other")?.tokens == 10_000, "and a newer count than the rollout's goes to the messages")
        state.terminals.close(codex)

        // In its terminal a chat of another harness is read only while its popover is open.
        let goose = OpenChat.still(folder: root.path, model: "demo-model", tool: "goose", mode: .resume, phase: .running, activity: .idle)
        goose.note(session: "20261227_4")
        state.network.set(goose.id, NetSwitches())
        state.terminals.add(goose)
        goose.hookReported(HookReport(context: 5_000))
        state.measureContext(goose)
        try? await Task.sleep(for: .milliseconds(100))
        check(reads.get() == 0 && state.contextPanel(goose).rows.isEmpty, "Its records are not read while nobody looks")
        state.openedContext(goose, true)
        check(await until { !state.contextPanel(goose).rows.isEmpty } && reads.get() == 1 && state.contextPanel(goose).rows.map(\.tokens) == [4_400, 600],
              "They are once the popover opens: \(state.contextPanel(goose).rows.map { "\($0.title) \($0.tokens)" })")
        for total in 0 ..< 5 { goose.hookReported(HookReport(context: 6_000 + total)) }
        try? await Task.sleep(for: .milliseconds(100))
        check(reads.get() == 1 && state.contextPanel(goose).total == 6_004 && state.contextPanel(goose).rows.map(\.tokens) == [4_400, 1_604],
              "While the chat works the newest total stands, and the records are not read again at every count: \(reads.get())")
        state.contextPause = .milliseconds(150)
        goose.hookReported(HookReport(context: 7_000))
        check(await until { reads.get() == 2 }, "but once the pause is over they are")
        state.openedContext(goose, false)
        state.measureContext(goose)
        try? await Task.sleep(for: .milliseconds(100))
        check(reads.get() == 2 && state.contextOpen == nil, "Closed, no more")
        state.terminals.close(goose)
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
        check(StatusItem.window(131_072) == "128K" && StatusItem.window(1_048_576) == "1M" && StatusItem.window(124_518) == "122K"
              && StatusItem.window(1_000_000) == "1M" && StatusItem.window(200_000) == "200K" && StatusItem.window(2_500_000) == "2.4M"
              && StatusItem.line(launched: large, facts: ChatFacts(model: large, tokens: 8 * 1024), catalog: catalog, window: 124_518)
                .first { $0.kind == .context }?.text == "8K of 122K",
              "A window the harness says is in K as well: the engines' sizes, the round thousands of a model's maker, and the nearest K "
              + "for the rest, as the part of a window Codex fills")
        check(known?.short == "256K" && unknown?.short == "48K" && full?.short == "900K",
              "The context's short form is its tokens alone, for a bar too narrow for the window they count against")
        typealias Layout = ChatStatusBar.Layout
        check(ChatStatusBar.layouts(3, lead: true) == [Layout(count: 3), Layout(count: 2), Layout(count: 1), Layout(count: 1, tight: true),
                                                         Layout(count: 1, tight: true, short: true), Layout(count: 0, tight: true, short: true)]
              && ChatStatusBar.layouts(2, lead: false).last == Layout(count: 1, tight: true, short: true)
              && ChatStatusBar.layouts(0, lead: true).last == Layout(count: 0, tight: true, short: true),
              "A narrow bar leaves out facts first, then shortens the model's name, then says the context short, and at the last keeps what leads it")
    }

    /// The bar under a chat beside an open pane, as narrow as it gets there: facts go, the least telling first, and the context's
    /// figure is never cut in its middle, as "8…8K" was. Its short form, "8K", comes before it goes.
    static func contextStatusNarrow() async throws {
        let context = StatusItem(kind: .context, text: "8K of 128K", short: "8K", help: "Tokens the conversation takes", fraction: 0.06)
        let items = [context, StatusItem(kind: .speed, text: "47 tok/s", help: "Speed"), StatusItem(kind: .cpu, text: "CPU 9%", help: "CPU"),
                     StatusItem(kind: .memory, text: "24 of 48 GB", help: "Memory")]
        let lead = Text("Custom Endpoint · demo-model").font(.callout).fixedSize()
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = LauncherWindow.make(root: VStack(spacing: 0) { Spacer(); ChatStatusBar(items: items, lead: { _ in AnyView(lead) }) },
                                         size: CGSize(width: 700, height: 60), minimum: CGSize(width: 100, height: 40))
        defer { window.contentViewController = nil; window.close() }
        /// What the bar shows at a width: the facts' texts, and the context's width.
        func bar(_ width: CGFloat) async throws -> (shown: [String], context: CGFloat?) {
            window.setContentSize(CGSize(width: width, height: 60))
            try await settle(window)
            let found = elements(window)
            let shown = items.filter { item in found.contains { $0.text == item.help + ": " + item.text && $0.frame.width > 0 } }.map(\.text)
            return (shown, found.first { $0.text == context.help + ": " + context.text }?.frame.width)
        }
        let wide = try await bar(700), middle = try await bar(390), narrow = try await bar(330), narrowest = try await bar(250)
        check(wide.shown == items.map(\.text), "Wide, every fact: \(wide.shown)")
        check(middle.shown == ["8K of 128K"] || middle.shown == ["8K of 128K", "47 tok/s"],
              "Narrower, the least telling go first, memory and the processors, and the context stays whole: \(middle.shown)")
        check(narrow.shown == ["8K of 128K"] && (narrow.context ?? 0) < (middle.context ?? 0),
              "Narrower still, the context alone, in its short form, \(narrow.context ?? 0) points against \(middle.context ?? 0)")
        check(narrowest.shown.isEmpty, "Too narrow even for that: what leads the bar alone, no figure cut in its middle")
    }

    // MARK: Chat mode

    static func contextChatMode(_ root: URL) async throws {
        let config = Store(root.appendingPathComponent("context-chat-mode"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let engine = FakeChatEngine()
        state.terminals.chatMode.engine = { _, _ in engine }
        state.terminals.chatMode.history = { _, _, _ in nil }
        state.terminals.chatMode.retire = { _ in }
        // As every start in the app tells the network: a chat it was never told of starts blocked, and waits for the sandbox
        // to be tried out first, which takes seconds on a busy Mac.
        func add(_ chat: OpenChat) {
            state.network.set(chat.id, NetSwitches())
            state.terminals.add(chat)
        }
        let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c40")
        add(chat)
        let moved = await chat.switchToChat()
        func until(_ done: () -> Bool) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while !done() {
                if clock.now >= end { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        check(chat.conversation != nil, "A chat moves to the Chat view: \(moved)")
        check(await until { chat.running }, "Its program starts there: \(chat.phase), \(chat.conversation.map { "\($0.phase)" } ?? "no conversation")")
        check(state.chatContext[chat.id] == nil, "With no count yet: \(String(describing: state.chatContext[chat.id]))")
        await engine.say(.usage(ChatUsage(input: 100, cachedInput: 53_900, output: 50, context: 54_000, window: 131_072)))
        check(await until { state.chatContext[chat.id] != nil } && state.chatContext[chat.id]?.total == 54_000
              && state.chatContext[chat.id]?.window == 131_072 && state.chatContext[chat.id]?.source == .total
              && state.chatContext[chat.id]?.harnessWindow == true,
              "In the Chat view the engine's count is the chat's report: the total and the window, and nothing of what fills them")
        let panel = state.contextPanel(chat)
        check(panel.percent == "41%" && panel.rows.isEmpty && panel.compact.enabled && panel.note == nil
              && panel.footer.first == "Window 131,072 tokens from Claude Code.",
              "Its popover says the total, the window from the harness, and Compact works there")
        await engine.say(.usage(ChatUsage(context: 60_000, window: 131_072)))
        check(await until { state.chatContext[chat.id]?.total == 60_000 }, "The next count replaces it")
        state.terminals.close(chat)

        // Codex says the part of the model's window it fills: the window is the model's, as the engine lists it and as in its
        // terminal. The engine's count sets the chat's window to Codex's, which is not the model's.
        let codexEngine = FakeChatEngine()
        state.terminals.chatMode.engine = { _, _ in codexEngine }
        state.catalog = try Catalog.parse(contextList, tool: "codex", settings: LocalSettings(), defaultID: "Qwen4-35B-A3B")
        let codex = OpenChat.still(folder: root.path, model: "Qwen4-35B-A3B", tool: "codex", mode: .resume, phase: .running, activity: .idle)
        codex.note(session: "01a27400-0000-7000-8000-0000000000c1")
        add(codex)
        _ = await codex.switchToChat()
        check(await until { codex.running } && codex.conversation != nil, "A Codex chat in the Chat view")
        // What a resumed Codex says before the person writes is the conversation's history: the count of this run's request.
        try await codex.conversation?.send("Add input validation")
        await codexEngine.say(.usage(ChatUsage(context: 8 * 1024, window: 124_518)))
        check(await until { state.chatContext[codex.id] != nil } && state.chatContext[codex.id]?.window == 131_072
              && state.chatContext[codex.id]?.usable == 124_518 && state.chatContext[codex.id]?.harnessWindow == false
              && state.status(of: codex).first { $0.kind == .context }?.text == "8K of 128K"
              && state.contextPanel(codex).footer.first?.hasSuffix("; Codex uses 124,518.") == true,
              "Codex's 124,518 is its part of the model's 131,072: the status bar says 128K, as in its terminal, and the popover Codex's part")
        state.terminals.close(codex)

        // Pi and an ACP agent count against the window they say their model has, which the app gave them, rather than the
        // most the engine's list says the model takes; before they say one, against the list's.
        state.catalog = try Catalog.parse(contextList, tool: "pi", settings: LocalSettings(), defaultID: "Qwen4-35B-A3B")
        for (tool, name) in [("pi", "Pi"), ("goose", "Goose")] {
            let other = FakeChatEngine(harness: tool)
            state.terminals.chatMode.engine = { _, _ in other }
            let chat = OpenChat.still(folder: root.path, model: "Qwen4-35B-A3B", tool: tool, mode: .resume, phase: .running, activity: .idle)
            chat.note(session: tool == "pi" ? "0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b" : "20261221_1")
            add(chat)
            _ = await chat.switchToChat()
            check(await until { chat.running } && chat.conversation != nil, "A \(name) chat in the Chat view")
            func line() -> String? { state.status(of: chat).first { $0.kind == .context }?.text }
            await other.say(.usage(ChatUsage(context: 8 * 1024)))
            check(await until { line() == "8K of 128K" } && state.contextPanel(chat).window == 131_072,
                  "\(name) has not said its window: the engine's list's, 128K: \(line() ?? "-")")
            await other.say(.usage(ChatUsage(context: 8 * 1024, window: 32_768)))
            check(await until { line() == "8K of 32K" } && state.chatContext[chat.id] == nil
                  && state.contextPanel(chat).window == 32_768 && state.contextPanel(chat).percent == "25%"
                  && state.contextPanel(chat).footer.first?.hasPrefix("Window 32,768 tokens from \(name); ") == true
                  && state.contextPanel(chat).footer.first?.hasSuffix(" lists 131,072.") == true,
                  "\(name)'s window is the one it says, 32K, in the status bar and the popover: \(line() ?? "-") \(state.contextPanel(chat).footer)")
            // One larger than oMLX holds the model to is not the window: oMLX refuses a prompt past its own (QA round 7, R7-2).
            await other.say(.usage(ChatUsage(context: 8 * 1024, window: 262_144)))
            check(await until { line() == "8K of 128K" } && state.contextPanel(chat).window == 131_072
                  && state.contextPanel(chat).percent == "6%" && state.shownContext(chat)?.claimed == 262_144
                  && state.contextPanel(chat).footer.first == "Window 131,072 tokens, the most oMLX takes; \(name) counts against 262,144.",
                  "\(name)'s 256K is more than oMLX takes, so the status bar and the popover count against oMLX's 128K: \(line() ?? "-") \(state.contextPanel(chat).footer)")
            state.terminals.close(chat)
        }

        // Back from its terminal, a chat keeps the count its hooks said there until its engine says one: Copilot CLI's says
        // none until a while after it has started (QA round 5, R11). A turn that ends with none takes it away.
        let copilotEngine = FakeChatEngine(harness: "copilot")
        state.terminals.chatMode.engine = { _, _ in copilotEngine }
        let copilot = OpenChat.still(folder: root.path, model: "Qwen4-35B-A3B", tool: "copilot", mode: .resume, phase: .running, activity: .idle)
        copilot.note(session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e73")
        add(copilot)
        copilot.hookReported(HookReport(context: 15 * 1024))
        func figure() -> String? { state.status(of: copilot).first { $0.kind == .context }?.text }
        check(figure() == "15K of 128K", "Copilot CLI's count in its terminal: \(figure() ?? "-")")
        await state.move(copilot, to: .chat)
        check(await until { copilot.running } && copilot.conversation != nil && copilot.usage == nil && figure() == "15K of 128K",
              "In the Chat view, before its engine counts, the status bar says the terminal's count: \(figure() ?? "-")")
        await copilotEngine.say(.usage(ChatUsage(context: 16 * 1024, window: 32_768)))
        check(await until { figure() == "16K of 32K" }, "The engine's count takes its place, with the window it says: \(figure() ?? "-")")
        state.terminals.close(copilot)
        let quiet = FakeChatEngine(harness: "copilot")
        state.terminals.chatMode.engine = { _, _ in quiet }
        let later = OpenChat.still(folder: root.path, model: "Qwen4-35B-A3B", tool: "copilot", mode: .resume, phase: .running, activity: .idle)
        later.note(session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e74")
        add(later)
        later.hookReported(HookReport(context: 15 * 1024))
        await state.move(later, to: .chat)
        check(await until { later.running } && state.terminalCount(later) != nil, "Another, with the terminal's count")
        try await later.conversation?.send("Hi")
        await quiet.say(.turnEnded(.endTurn, usage: nil))
        check(await until { later.conversation?.turns.last?.stop != nil && state.terminalCount(later) == nil }
              && state.shownContext(later) == nil,
              "A turn of the Chat view's own that ends without a count takes the terminal's away")
        state.terminals.close(later)

        // To the terminal and back with no turn there: Qwen Code's and Mistral Vibe's terminals say no count, nor Copilot
        // CLI's hooks before a turn. The Chat view's own count stands until the engine counts again (QA round 6, R11).
        let made = Shared(0), qwenFirst = FakeChatEngine(harness: "qwen"), qwenAgain = FakeChatEngine(harness: "qwen")
        state.terminals.chatMode.engine = { _, _ in
            made.update { $0 += 1 }
            return made.get() == 1 ? qwenFirst : qwenAgain
        }
        let resume = state.terminals.chatMode.resume
        // As the terminal that takes its place does (`PickerState.open`).
        state.terminals.chatMode.resume = { [weak state] chat, session, _ in state?.leaveCounts(of: chat, goesOn: session == chat.conversationID) }
        let qwen = OpenChat.still(folder: root.path, model: "Qwen4-35B-A3B", tool: "qwen", mode: .resume, phase: .running, activity: .idle)
        qwen.note(session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e76")
        add(qwen)
        await state.move(qwen, to: .chat)
        func qwenFigure() -> String? { state.status(of: qwen).first { $0.kind == .context }?.text }
        check(await until { qwen.running } && (state.status(of: qwen).first { $0.kind == .context }?.fraction ?? 0) == 0,
              "A Qwen Code chat in the Chat view, with no count yet: \(qwenFigure() ?? "-")")
        await qwenFirst.say(.usage(ChatUsage(context: 16 * 1024, window: 32_768)))
        check(await until { qwenFigure() == "16K of 32K" }, "Its engine counts: \(qwenFigure() ?? "-")")
        await state.move(qwen, to: .terminal)
        check(qwen.surface == .terminal && state.carriedContext[qwen.id]?.total == 16 * 1024, "To its terminal, the count goes with it")
        await state.move(qwen, to: .chat)
        check(await until { qwen.running } && qwen.conversation?.usage == nil && qwenFigure() == "16K of 32K",
              "Back in the Chat view, before its engine counts again, the status bar says it: \(qwenFigure() ?? "-")")
        await qwenAgain.say(.usage(ChatUsage(context: 17 * 1024, window: 32_768)))
        check(await until { qwenFigure() == "17K of 32K" }, "The engine's new count takes its place: \(qwenFigure() ?? "-")")
        await state.move(qwen, to: .terminal)
        state.leaveCounts(of: qwen, goesOn: false)
        check(state.carriedContext[qwen.id] == nil, "With another conversation in the row, or another model, it goes")
        state.terminals.close(qwen)
        state.terminals.chatMode.resume = resume
        state.catalog = Catalog(state: .offline)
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

        // Past the auto-compact point Claude Code's parts stop at it, with Free space 0 (Claude Code 2.1.353, asked at 111,553 of
        // 131,072, said parts of 98,072, its point, with the messages among them), while its total is the model's count.
        guard let past = try pastContextUsage().flatMap({ ContextReport.claudeCode($0, at: at) }) else {
            check(false, "Claude Code's answer past its auto-compact point is read")
            return
        }
        check(past.total == 123_676 && past.window == 131_072 && past.compactsAt == 98_072 && past.exact
              && past.categories == [
                Part(kind: .systemPrompt, tokens: 1_878, exact: true),
                Part(kind: .systemTools, tokens: 9_008, exact: true),
                Part(kind: .skills, tokens: 2_147, exact: true, items: skills),
                Part(kind: .messages, tokens: 85_039 + 25_604 - 97, exact: true,
                     items: [Item(name: "Tool calls", tokens: 123), Item(name: "Assistant", tokens: 76), Item(name: "User", tokens: 110_347)]),
                Part(kind: .toolResults, tokens: 97, exact: true),
                Part(kind: .freeSpace, tokens: 0, exact: true),
                Part(kind: .autoCompactBuffer, tokens: 131_072 - 123_676, exact: true),
              ] && past.categories.reduce(0) { $0 + $1.tokens } == 131_072,
              "Past the point the messages take what the total holds beyond the parts, nothing is free, and the buffer is what is left, "
              + "so that the parts, the free space and the buffer add up to the window: \(past.categories)")
        let full = ContextPanel.make(past, contextFacts())
        check(full.percent == "94%" && full.crowded && full.row("messages")?.tokens == 110_643
              && full.room.map(\.title) == ["Free space", "Auto-compact buffer"] && full.room.map(\.tokens) == [0, 7_396]
              && full.room.compactMap { $0.share.map(ContextPanel.share) } == ["0.0%", "5.6%"]
              && full.segments.reduce(0) { $0 + $1.tokens } == 131_072
              && full.footer == ["Window 131,072 tokens from oMLX; Claude Code agrees.",
                                 "Auto-compact at 98,072 (75%) · counted by Claude Code at \(at.formatted(ContextPanel.clock))"],
              "Its popover says Free space 0 rather than leaving the row out, and its bar ends at the window")

        // An answer that says nothing is used is no count: the engine's total stands alone.
        let empty = try recordedContextUsage("controls") { line in
            line.replacingOccurrences(of: #""totalTokens":13033"#, with: #""totalTokens":0"#)
                .replacingOccurrences(of: #""toolCallTokens":123,"toolResultTokens":97"#, with: #""toolCallTokens":0,"toolResultTokens":0"#)
                .replacingOccurrences(of: #""assistantMessageTokens":76,"userMessageTokens":23"#, with: #""assistantMessageTokens":0,"userMessageTokens":0"#)
        }
        check(empty != nil && empty.flatMap { ContextReport.claudeCode($0, at: at) } == nil, "An answer of nothing used is no report")
    }

    /// The recorded answer, made the one Claude Code gives past its auto-compact point in a window of 131,072: its parts,
    /// the messages among them, stop at the point, 98,072, nothing is free, and its total is the model's count, 123,676.
    static func pastContextUsage() throws -> ClaudeStreamContextUsage? {
        try recordedContextUsage("controls") { line in
            line.replacingOccurrences(of: #""maxTokens":1000000"#, with: #""maxTokens":131072"#)
                .replacingOccurrences(of: #""autoCompactThreshold":967000"#, with: #""autoCompactThreshold":98072"#)
                .replacingOccurrences(of: #"{"id":"autocompact_buffer""#,
                                      with: #"{"id":"messages","name":"Messages","tokens":85039,"kind":"used"},{"id":"autocompact_buffer""#)
                .replacingOccurrences(of: #""tokens":953967"#, with: #""tokens":0"#)
                .replacingOccurrences(of: #""totalTokens":13033"#, with: #""totalTokens":123676"#)
        }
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
        let line = { state.status(of: chat).first { $0.kind == .context } }
        check(line()?.text == "13K of 1M" && state.compactPoints[1_000_000] == 967_000,
              "The status bar says Claude Code's count too, had after the engine's, and the point it compacts at is kept for the window")

        try await chat.conversation?.send("Check the cart")
        check(await until { ContextPanel.busy(chat.activity) }, "A turn begins")
        await engine.say(.usage(ChatUsage(context: 60_000, window: 1_000_000)))
        check(await until { report()?.total == 60_000 } && report()?.source == .total && asks.asked == 2 && line()?.text == "59K of 1M",
              "During a turn nothing is asked: the engine's total is the count, in the status bar too")
        // What fills it doesn't go away while the turn works: the last count's parts stand, and the messages take the rest.
        let own = ContextReport.claudeCode(usage!, at: Date())
        func grown() -> ContextReport? { state.filledContext(chat) }
        let kept: [ContextReport.Kind] = [.systemPrompt, .systemTools, .mcpTools, .memoryFiles, .skills, .other]
        let working = grown(), rows = state.contextPanel(chat)
        check(working?.source == .grown && working?.total == 60_000 && kept.allSatisfy { working?.tokens($0) == own?.tokens($0) }
              && (working?.categories.filter(\.kind.used).reduce(0) { $0 + $1.tokens }) == 60_000
              && (working?.categories.reduce(0) { $0 + $1.tokens }) == 1_000_000 && working?.compactsAt == 967_000
              && (working?.categories.filter { $0.kind.used }.allSatisfy { $0.exact == kept.contains($0.kind) }) == true,
              "At work the last count's system prompt, tools and skills stand, the messages are the rest, as an estimate, and all of it is the total: "
              + "\(working?.categories.map { "\($0.kind) \($0.tokens)" } ?? [])")
        check(rows.rows.map(\.id) == panel.rows.map(\.id) && rows.row("messages")?.exact == false && rows.footer.last?.hasPrefix("Claude Code counted all but the messages at ") == true,
              "and the popover keeps its rows, and says when they were counted: \(rows.footer)")
        await engine.say(.toolStarted(id: "read-1", name: "Read", kind: .read, title: "cart.ts"))
        await engine.say(.toolFinished(id: "read-1", output: String(repeating: "const cart = []; ", count: 4_000), failed: false))
        await engine.say(.usage(ChatUsage(context: 80_000, window: 1_000_000)))
        check(await until { grown()?.total == 80_000 } && (grown()?.tokens(.toolResults) ?? 0) - (working?.tokens(.toolResults) ?? 0) > 18_000,
              "What came since goes to what it was: a file that was read, to the tool results: \(grown()?.tokens(.toolResults) ?? 0)")
        // Other tools than were counted: what was counted of them is not true any more.
        let setup = state.contextSetup, had = Shared(7)
        state.contextCounters[chat.id]?.last?.setup = 7
        state.contextSetup = { _ in had.get() }
        check(grown()?.source == .grown, "With the tools and MCP servers it was counted with, the count stands")
        had.set(8)
        check(grown()?.source != .grown, "With others it goes: \(grown().map { "\($0.source)" } ?? "-")")
        state.contextSetup = setup
        await engine.say(.compaction(id: "compact-1", ChatCompaction(automatic: true, before: 80_000, done: true)))
        await engine.say(.usage(ChatUsage(context: 60_000, window: 1_000_000)))
        check(await until { chat.conversation?.usage?.context == 60_000 && chat.conversation?.contextEpoch == 1 } && grown()?.source != .grown,
              "and after a compaction, until Claude Code counts again")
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
              && state.filledContext(chat)?.source == .grown,
              "With no answer in time the engine's total is the count, not an older one, with the last count's parts")


        // After a compact and a resume the engine's last count is of a conversation that is no more: Claude Code's own,
        // had after it, is what the status bar says, and the chat's row with it, almost full or not.
        asks.answer(with: try pastContextUsage())
        await engine.say(.usage(ChatUsage(context: 5_000, window: 131_072)))
        check(await until { report()?.total == 123_676 } && line()?.text == "121K of 128K" && line()?.pressure == .warning && chat.crowded
              && state.contextPanel(chat).percent == "94%",
              "The status bar follows Claude Code's count when it is newer than the engine's, with its warning, as the popover does")
        try await chat.conversation?.send("Compact it")
        check(await until { ContextPanel.busy(chat.activity) }, "A turn begins")
        await engine.say(.usage(ChatUsage(context: 6_000, window: 131_072)))
        check(await until { report()?.total == 6_000 } && line()?.text == "6K of 128K" && line()?.pressure == .normal && !chat.crowded,
              "Then the engine counts a request: the newest count is the engine's again")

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

    /// The status bar, the context's popover, the strip over the composer, the chat's row and the /status panel say one
    /// count against one window (QA round 3, L4: the bar said the engine's newest, the popover an older count).
    static func contextOneSource(_ root: URL) async throws {
        check(Chat.size(15_327) == "15K" && Chat.size(15_000) == "15K" && Chat.size(1_000) == "1000" && Chat.size(1_048_100) == "1.0M",
              "Tokens round to the nearest K, as the popover's rows do: 15,327 are 15K, not 14K")
        let config = Store(root.appendingPathComponent("context-one-source"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let engine = FakeChatEngine()
        var host = ChatModeHost()
        host.engine = { _, _ in engine }
        host.history = { _, _, _ in nil }
        host.retire = { _ in }
        state.terminals.chatMode = host
        let chat = OpenChat.still(folder: root.path, model: "demo-model", tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c43")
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
        guard await until({ chat.running }), let conversation = chat.conversation,
              let usage = try recordedContextUsage("controls"), let older = ContextReport.claudeCode(usage, at: Date()) else {
            return check(false, "A Claude Code chat in the Chat view, and a count of Claude Code's")
        }
        /// What each of them says: the bar's text, the popover's total and window, the strip, the row and /status.
        func said() -> (bar: String?, total: Int, window: Int?, strip: Bool, row: Bool, status: String?) {
            state.markCrowded(chat)
            let panel = state.contextPanel(chat)
            return (state.status(of: chat).first { $0.kind == .context }?.text, panel.total, panel.window,
                    ChatContextStrip.shown(panel, putAway: nil), chat.crowded,
                    ChatStatusPanel.lines(state: state, chat: chat, conversation: conversation).first { $0.0 == "Context" }?.1)
        }
        await engine.say(.usage(ChatUsage(context: 20_000, window: 1_000_000)))
        check(await until { conversation.usage?.context == 20_000 }, "The engine counts the conversation")
        // Claude Code's count from before the engine's newest: its window holds, its total does not.
        state.chatContext[chat.id] = older
        let now = said()
        check(older.total == 13_352 && now.bar == "20K of 1M" && now.total == 20_000 && now.window == 1_000_000 && !now.strip && !now.row
              && now.status == "20K of 1M", "Each says the engine's newest count: \(now)")
        await engine.say(.usage(ChatUsage(context: 120_000, window: 131_072)))
        check(await until { conversation.usage?.context == 120_000 }, "The context fills up")
        state.chatContext[chat.id] = ContextReport.total(120_000, window: 131_072, harnessWindow: true, at: Date())
        let full = said()
        check(full.bar == "117K of 128K" && full.total == 120_000 && full.window == 131_072 && full.strip && full.row
              && full.status == "117K of 128K" && state.contextPanel(chat).percent == "92%",
              "Nearly full, each says the same, and the strip and the row say it is: \(full)")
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
        check(state.screen == .instructions && state.instructions.path == project.path && state.instructions.files.claudeOnly
              && opened.isEmpty && state.contextPanel(chat).memory.enabled,
              "Instructions… opens the Instructions sheet for the chat's folder, and opens no file")
        state.show(.projects)
        state.openMCPSettings(chat)
        check(opened == [project.appendingPathComponent(".mcp.json").path] && state.notice.isEmpty, "MCP Settings… opens its .mcp.json")
        opens = false
        state.openMCPSettings(chat)
        check(state.notice == "Could not open \(shortened(project.appendingPathComponent(".mcp.json").path)).", "A file that does not open says so")
        state.notice = ""
        try fm.removeItem(at: project.appendingPathComponent(".mcp.json"))
        state.openMCPSettings(chat)
        check(opened.count == 2 && state.notice == "That file is not there any more." && !state.contextPanel(chat).mcp.enabled,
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
    /// oMLX's status for a model whose own context, 262,144, its settings cap at 32,768 (`max_context_window_policy`), as
    /// oMLX 0.8.6 says it: `max_context_window` is what it holds the model to, and `model_context_length` the model's own.
    nonisolated static let cappedList = Data(#"""
    {"models":[
      {"id":"Qwen3-4B-Instruct-2507-4bit","model_type":"llm","loaded":false,"max_context_window":32768,"model_context_length":262144}
    ]}
    """#.utf8)

    /// The window oMLX holds a model to, rather than the model's own, in the list, the status bar and the popover; and the
    /// report capped at it (QA round 7, R7-2).
    static func contextEngineCap() throws {
        let catalog = try Catalog.parse(cappedList, tool: "opencode", settings: LocalSettings(), defaultID: "")
        let model = catalog.model("Qwen3-4B-Instruct-2507-4bit")
        check(model?.limit == 32_768 && model?.context == "32K"
              && StatusItem.line(launched: model?.id ?? "", facts: ChatFacts(model: model?.id ?? "", tokens: 11 * 1024), catalog: catalog)
                .first { $0.kind == .context }?.text == "11K of 32K",
              "Choose Model… and the status bar say the 32K oMLX holds the model to, not the model's own 256K")
        let wide = ContextReport.total(11 * 1024, window: 262_144, harnessWindow: true, at: .distantPast)
        let capped = wide?.capped(at: 32_768)
        check(capped?.window == 32_768 && capped?.claimed == 262_144 && capped?.harnessWindow == false
              && capped?.tokens(.freeSpace) == 32_768 - 11 * 1024 && wide?.capped(at: 300_000) == wide && wide?.capped(at: nil) == wide,
              "A window past the engine's is capped at it, with its free space, and one within it stays")
        var compacting = ContextReport.total(11 * 1024, window: 262_144, at: .distantPast)?.compacting(at: 229_000, exact: false)
        check(compacting?.capped(at: 32_768).compactsAt == nil && compacting?.capped(at: 32_768).tokens(.autoCompactBuffer) == 0
              && compacting?.capped(at: 32_768).tokens(.freeSpace) == 32_768 - 11 * 1024,
              "Compacting past the engine's window goes: the engine refuses first")
        compacting = ContextReport.total(11 * 1024, window: 262_144, at: .distantPast)?.compacting(at: 20_000, exact: true)
        check(compacting?.capped(at: 32_768).compactsAt == 20_000 && compacting?.capped(at: 32_768).tokens(.autoCompactBuffer) == 12_768
              && compacting?.capped(at: 32_768).tokens(.freeSpace) == 20_000 - 11 * 1024,
              "Compacting within it keeps its room, of the engine's window")
    }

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
            ("Beside an open pane: the facts go, the context says its tokens alone", items(StatusItem(kind: .context, text: "8K of 128K", short: "8K",
                                                                                          help: "Tokens the conversation takes", fraction: 0.06)), nil),
        ]
        check(rows[2].1[2].symbol == "exclamationmark.triangle.fill" && rows[3].1[2].fraction == nil,
              "The pictures of the context item: normal, open, almost full with its warning, and without a window or a bar")
        return AnyView(VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    Text(rows[index].0).font(.caption).foregroundStyle(.secondary)
                    VStack(spacing: 0) {
                        Divider()
                        // The last, beside a pane, under the engine and the model as the bar under a chat has them: the model
                        // is not said again after them.
                        let last = index == rows.count - 1
                        ChatStatusBar(items: rows[index].1.filter { !last || $0.kind != .model }, lead: last ? { _ in
                            AnyView(Label("Custom Endpoint · demo-model", systemImage: "circle.fill").labelStyle(.titleAndIcon))
                        } : nil, context: { panel }).environment(\.contextStandIn, rows[index].2)
                    }
                    .frame(width: index == rows.count - 1 ? 330 : 560).background(.background)
                    .overlay(Rectangle().strokeBorder(.quaternary))
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
    }

    /// The popover open over a chat, for Claude Code's own count, for its transcript's estimate, for Codex, and almost full.
    /// Off screen a popover is not drawn: the status bar draws its content where it would be (`ContextStandIn`).
    static func renderContext(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        try render(contextStatusBars(), "ContextStatus-" + suffix, CGSize(width: 600, height: 350))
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
        // The total alone, as while Claude Code's first turn runs: the bar is as full as the number over it says.
        if let total = ContextReport.total(54_000, window: 131_072, at: at) { try picture(working, total, "Total", open: []) }
        // The estimate from its transcript, idle, with the messages opened, and Claude Code's room for compacting by its rule.
        try picture(claude, state.compacted(contextEstimateReport(at, folder: project.path)), "Estimate", open: ["messages"])
        check(state.contextPanel(claude).compact.enabled && state.contextPanel(claude).totalTag
              && state.contextPanel(claude).room.map(\.title) == ["Free space", "Auto-compact buffer"], "Idle, Compact can be used · " + suffix)
        // Almost full, past the auto-compact point: nothing is free.
        try picture(claude, state.compacted(contextEstimateReport(at, total: 112_400, folder: project.path)), "Full", open: [])
        check(state.contextPanel(claude).crowded && state.contextPanel(claude).room.map(\.tokens) == [0, 131_072 - 112_400],
              "Almost full, the popover says so · " + suffix)
        // Claude Code's own count past the point, as the Chat view has it: Free space 0, and what is left of the buffer.
        if let usage = try pastContextUsage(), let past = ContextReport.claudeCode(usage, at: at) {
            try picture(claude, past, "Past", open: [])
            check(state.status(of: claude).contains { $0.text == "121K of 128K" } && state.contextPanel(claude).percent == "94%",
                  "Past the point the status bar and the popover say the same · " + suffix)
        }
        // Codex: only the total is exact, and it fills 95% of the model's window.
        var rollout = contextEstimateReport(at, codex: true, total: 61_300, folder: project.path)
        (rollout.harnessWindow, rollout.usable) = (false, 124_518)
        try picture(codex, rollout, "Codex", open: ["memoryFiles"])
        let panel = state.contextPanel(codex)
        check(panel.memory.title == "Instructions…" && panel.footer.first == "Window 131,072 tokens from oMLX; Codex uses 124,518."
              && (!madeUp || panel.mcp.enabled && panel.memory.enabled),
              "Over a Codex chat: the model's window, the part of it Codex fills, and Instructions… · " + suffix)

        for chat in [working, claude, codex] { terminals.close(chat) }
        (state.catalog, state.recent) = kept
        (state.chatFacts, state.chatContext) = ([:], [:])
        state.select(state.projects[0])
        check(terminals.chats.isEmpty, "The pictures of the context leave no chat behind · " + suffix)
    }
}
