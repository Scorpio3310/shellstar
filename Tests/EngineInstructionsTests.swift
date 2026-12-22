import AppKit
import SwiftUI

// A project's instructions: what each harness reads of a folder's AGENTS.md and CLAUDE.md, the project page's row, the
// Instructions sheet's Save (the only thing that writes a file of the folder), the choice for a folder with CLAUDE.md
// alone, and what a chat is given when it starts. SHELLSTAR_TEST_ONLY=instructions runs them alone.
extension Tests {
    static func instructions(_ root: URL) async throws {
        let base = root.appendingPathComponent("instructions")
        try? fm.removeItem(at: base)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        try instructionReadings(base)
        try instructionPlans(base)
        try instructionLauncher(base)
        try await instructionSheet(base)
    }

    private static func lines(_ count: Int, _ word: String = "Rule") -> String {
        (1 ... count).map { "- \(word) \($0)" }.joined(separator: "\n") + "\n"
    }
    private static func put(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    private static func states(_ files: InstructionFiles, readsClaude: Bool = false) -> [String: InstructionState] {
        Dictionary(uniqueKeysWithValues: ProjectInstructions.harnesses.map { ($0, ProjectInstructions.reading($0, files, readsClaude: readsClaude).state) })
    }

    // MARK: What each harness reads, and the row

    static func instructionReadings(_ base: URL) throws {
        let empty = base.appendingPathComponent("empty")
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        let none = InstructionFiles.scan(empty.path)
        let noneLine = InstructionsRow.line(.init(files: none))
        check(none.empty && states(none).filter { $0.value != .none }.keys.sorted() == ["openclaw"]
              && noneLine.text == "None" && noneLine.empty && noneLine.sign == nil && noneLine.help.contains("saves them as AGENTS.md"),
              "A folder without instructions: nothing to read, the row says None and offers Add…, OpenClaw cannot have them anyway")

        // AGENTS.md alone: every harness but OpenClaw reads it.
        let agents = base.appendingPathComponent("agents")
        try put(lines(15), agents.appendingPathComponent("AGENTS.md"))
        let agentsFiles = InstructionFiles.scan(agents.path)
        let agentsLine = InstructionsRow.line(.init(files: agentsFiles))
        check(agentsFiles.agents == agents.appendingPathComponent("AGENTS.md").path && agentsFiles.agentsText == lines(15)
              && states(agentsFiles).values.filter { $0 == .reads }.count == 10 && states(agentsFiles)["openclaw"] == .cannot
              && ProjectInstructions.reading("vibe", agentsFiles).why == "AGENTS.md, in a folder it trusts"
              && agentsLine.text == "AGENTS.md · 15 lines" && agentsLine.sign == nil && !agentsLine.empty,
              "AGENTS.md alone: ten harnesses read it, the row says its length")

        // CLAUDE.md alone: four harnesses miss it, until the person has it read in every one that can.
        let claude = base.appendingPathComponent("claude")
        try put(lines(6), claude.appendingPathComponent("CLAUDE.md"))
        let claudeFiles = InstructionFiles.scan(claude.path)
        let claudeLine = InstructionsRow.line(.init(files: claudeFiles))
        check(claudeFiles.claudeOnly && claudeFiles.claudeHere && claudeFiles.claudeText == lines(6)
              && ProjectInstructions.missing(claudeFiles, readsClaude: false) == ["Codex", "Qwen Code", "Goose", "Mistral Vibe"]
              && states(claudeFiles)["claude"] == .reads && states(claudeFiles)["hermes"] == .reads && states(claudeFiles)["copilot"] == .reads
              && claudeLine.text == "CLAUDE.md · 6 lines" && claudeLine.sign == .misses
              && claudeLine.help.contains("Codex, Qwen Code, Goose and Mistral Vibe don't see what it says"),
              "CLAUDE.md alone: Codex, Qwen Code, Goose and Mistral Vibe miss it, and the row warns of it: \(claudeLine.help)")
        let bridged = states(claudeFiles, readsClaude: true)
        let bridgedLine = InstructionsRow.line(.init(files: claudeFiles, readsClaude: true))
        check(bridged["codex"] == .bridged && bridged["qwen"] == .bridged && bridged["goose"] == .bridged && bridged["vibe"] == .misses
              && ProjectInstructions.missing(claudeFiles, readsClaude: true) == ["Mistral Vibe"]
              && bridgedLine.sign == .misses && bridgedLine.help.contains("Mistral Vibe doesn't see"),
              "Read in every harness that can: Codex, Qwen Code and Goose are given it, Mistral Vibe still cannot be")

        // Both: Claude Code reads both in the app's chats, the others AGENTS.md.
        let both = base.appendingPathComponent("both")
        try put(lines(15), both.appendingPathComponent("AGENTS.md"))
        try put(ProjectInstructions.importLine(both.appendingPathComponent("CLAUDE.md").path, folder: both.path), both.appendingPathComponent("CLAUDE.md"))
        let bothFiles = InstructionFiles.scan(both.path)
        let bothLine = InstructionsRow.line(.init(files: bothFiles))
        check(states(bothFiles)["claude"] == .bridged && states(bothFiles)["codex"] == .reads && !bothFiles.claudeOnly
              && bothLine.text == "AGENTS.md + CLAUDE.md" && bothLine.sign == .bridged && bothLine.help.hasPrefix("Claude Code reads both files")
              && ProjectInstructions.imports(bothFiles.claudeText, from: bothFiles.claude ?? "", folder: both.path)
              && !ProjectInstructions.imports("See @AGENTS.md\n", from: bothFiles.claude ?? "", folder: both.path),
              "AGENTS.md and CLAUDE.md: Claude Code reads both in the app's chats, and the row says so")

        // The person's own beside the project's.
        let mineLine = InstructionsRow.line(.init(files: agentsFiles, personal: "One\nTwo\nThree\n"))
        let onlyMine = InstructionsRow.line(.init(files: none, personal: "One\n"))
        check(mineLine.text == "AGENTS.md · 15 lines + 3 lines for you" && onlyMine.text == "1 line for you" && !onlyMine.empty
              && mineLine.help.contains("Your own instructions, kept in"),
              "The person's own lines are counted beside the project's")

        // The traps: AGENTS.override.md, Hermes Agent's own file, and more than Codex reads.
        let override = base.appendingPathComponent("override")
        try put(lines(3), override.appendingPathComponent("AGENTS.md"))
        try put(lines(2), override.appendingPathComponent("AGENTS.override.md"))
        let overridden = InstructionFiles.scan(override.path)
        check(states(overridden)["codex"] == .misses && states(overridden)["pi"] == .misses && states(overridden)["hermes"] == .misses
              && states(overridden)["opencode"] == .reads
              && ProjectInstructions.reading("codex", overridden).why == "Reads AGENTS.override.md in place of AGENTS.md"
              && InstructionsRow.line(.init(files: overridden)).sign == .misses,
              "AGENTS.override.md: Codex, Pi and Hermes Agent read it in place of AGENTS.md")
        let hermes = base.appendingPathComponent("hermes")
        try put(lines(3), hermes.appendingPathComponent("AGENTS.md"))
        try put("Mine\n", hermes.appendingPathComponent(".hermes.md"))
        let hermesFiles = InstructionFiles.scan(hermes.path)
        check(states(hermesFiles)["hermes"] == .misses && ProjectInstructions.reading("hermes", hermesFiles).why.contains(".hermes.md"),
              "Hermes Agent reads its own .hermes.md in place of the others")
        let long = base.appendingPathComponent("long")
        try put(String(repeating: "x", count: ProjectInstructions.codexLimit + 10), long.appendingPathComponent("AGENTS.md"))
        let longFiles = InstructionFiles.scan(long.path)
        check(states(longFiles)["codex"] == .misses && states(longFiles)["claude"] == .reads
              && ProjectInstructions.reading("codex", longFiles).why == "Reads only the first 32 KB",
              "Codex reads the first 32 KB of a longer AGENTS.md")

        // A folder inside a repository, with AGENTS.md at the top; a worktree's instructions are its repository's.
        let repository = base.appendingPathComponent("repo"), inside = repository.appendingPathComponent("web/app")
        try fm.createDirectory(at: repository.appendingPathComponent(".git/worktrees/fix"), withIntermediateDirectories: true)
        try fm.createDirectory(at: inside, withIntermediateDirectories: true)
        try put(lines(4), repository.appendingPathComponent("AGENTS.md"))
        let above = InstructionFiles.scan(inside.path)
        check(above.anyAgents && above.agents == nil && InstructionsRow.line(.init(files: above)).text == "From a Folder Above"
              && states(above)["codex"] == .reads,
              "AGENTS.md at the top of the repository counts for a folder inside it, and the row says where it is")
        let worktree = base.appendingPathComponent("repo-fix")
        try fm.createDirectory(at: worktree.appendingPathComponent("web"), withIntermediateDirectories: true)
        try put("gitdir: \(repository.path)/.git/worktrees/fix\n", worktree.appendingPathComponent(".git"))
        // Its word alone does not make it one: a folder that came with a download could say the same.
        check(ProjectInstructions.owner(worktree.appendingPathComponent("web").path) == worktree.appendingPathComponent("web").path, "A folder that only says it is a worktree has its own instructions")
        // As git keeps it: its data in the repository names the worktree back.
        try put("\(worktree.path)/.git\n", repository.appendingPathComponent(".git/worktrees/fix/gitdir"))
        check(ProjectInstructions.owner(worktree.appendingPathComponent("web").path) == repository.appendingPathComponent("web").path
              && ProjectInstructions.owner(inside.path) == inside.path && ProjectInstructions.owner(empty.path) == empty.path,
              "A worktree's folder has its repository's instructions, at the same place in it")

        check(ProjectInstructions.lines("") == 0 && ProjectInstructions.lines("a\nb\n") == 2 && ProjectInstructions.lineCount("a") == "1 line"
              && ProjectInstructions.tokens("") == 0 && ProjectInstructions.tokens(String(repeating: "x", count: 4_000)) == 1_000,
              "Lines, and about four characters a token")
    }

    // MARK: What a chat is given

    static func instructionPlans(_ base: URL) throws {
        let claude = InstructionFiles.scan(base.appendingPathComponent("claude").path)
        let agents = InstructionFiles.scan(base.appendingPathComponent("agents").path)
        let mine = "- Answer in Slovenian.\n- Keep it short."
        func plan(_ tool: String, _ files: InstructionFiles = agents, readsClaude: Bool = false, personal: String = mine,
                  base: [String: String] = [:], codexOwn: String? = nil) -> InstructionWiring.Plan {
            InstructionWiring.plan(tool: tool, files: files, readsClaude: readsClaude, personal: personal,
                                   personalFile: personal.isEmpty ? nil : "/config/instructions/abc/AGENTS.md", base: base, codexOwn: codexOwn)
        }
        check(plan("claude").words == ["--append-system-prompt=" + mine] && plan("omp").words == ["--append-system-prompt=" + mine]
              && plan("pi").words == ["--append-system-prompt", "\n" + mine] && plan("pi", personal: "Be brief.").words == ["--append-system-prompt", "Be brief."]
              && plan("qwen").words == ["--append-system-prompt=" + mine] && plan("goose").words == ["--system=" + mine]
              && plan("claude").environment.isEmpty,
              "The person's own go after the harness's system prompt, as one word where a list's \"-\" cannot pass for an option")
        check(plan("codex").words == ["-c", "developer_instructions=" + Recipe.toml(mine)]
              && plan("codex", codexOwn: "Be terse.").words == ["-c", "developer_instructions=" + Recipe.toml("Be terse.\n\n" + mine)],
              "Codex is given them as developer instructions, after its own, which the word would take the place of")
        let opencode = plan("opencode", base: [BrowserWiring.opencodeVariable: #"{"plugin":["file:///hook.js"]}"#])
        check(opencode.words.isEmpty
              && opencode.environment[BrowserWiring.opencodeVariable] == #"{"plugin":["file:///hook.js"],"instructions":["/config/instructions/abc/AGENTS.md"]}"#
              && plan("opencode", base: [BrowserWiring.opencodeVariable: "not json"]).environment.isEmpty,
              "OpenCode reads the app's file among its instructions, beside its inline configuration, which a broken one keeps out")
        check(plan("copilot").environment == ["COPILOT_CUSTOM_INSTRUCTIONS_DIRS": "/config/instructions/abc"]
              && plan("copilot", base: ["COPILOT_CUSTOM_INSTRUCTIONS_DIRS": "/theirs"]).environment["COPILOT_CUSTOM_INSTRUCTIONS_DIRS"]
                == "/theirs,/config/instructions/abc"
              && plan("hermes", base: ["HERMES_EPHEMERAL_SYSTEM_PROMPT": "Theirs."]).environment == ["HERMES_EPHEMERAL_SYSTEM_PROMPT": "Theirs.\n\n" + mine],
              "Copilot CLI reads the app's folder beside the person's, and Hermes Agent's prompt for the run has theirs first")
        check(plan("vibe") == InstructionWiring.Plan() && plan("openclaw") == InstructionWiring.Plan()
              && ProjectInstructions.harnesses.allSatisfy { plan($0, personal: "") == InstructionWiring.Plan() },
              "Mistral Vibe and OpenClaw take nothing for one run, and with nothing of the person's no harness is given anything")

        // CLAUDE.md alone, read in every harness that can.
        let chain = claude.claudeChain.trimmingCharacters(in: .whitespacesAndNewlines)
        check(plan("codex", claude, readsClaude: true, personal: "").words == ["-c", #"project_doc_fallback_filenames=["CLAUDE.md"]"#]
              && plan("qwen", claude, readsClaude: true, personal: "").words == ["--append-system-prompt=" + chain]
              && plan("goose", claude, readsClaude: true).words == ["--system=" + chain + "\n\n" + mine]
              && plan("claude", claude, readsClaude: true, personal: "").words.isEmpty
              && plan("codex", claude, personal: "").words.isEmpty && plan("qwen", agents, readsClaude: true, personal: "").words.isEmpty,
              "CLAUDE.md for Codex by its fallback name, in Qwen Code's and Goose's system prompt, only for a folder without AGENTS.md")

        check(InstructionWiring.clean("a\u{1E}b\u{7}\r\nc\td  ") == "ab\nc\td" && InstructionWiring.clean("\n\n") == "",
              "What a word may not hold is taken out: the separator, control characters, a carriage return")

        // Codex's own developer instructions, from its configuration's top level.
        check(InstructionWiring.codexInstructions(text: "model = \"x\"\ndeveloper_instructions = \"Be \\\"terse\\\".\\nTwo\"\n") == "Be \"terse\".\nTwo"
              && InstructionWiring.codexInstructions(text: "developer_instructions='C:\\path'\n") == "C:\\path"
              && InstructionWiring.codexInstructions(text: "developer_instructions = \"\"\"\nOne\nTwo\"\"\"\n") == "One\nTwo"
              && InstructionWiring.codexInstructions(text: "developer_instructions = '''\nRaw \\n'''\n") == "Raw \\n"
              && InstructionWiring.codexInstructions(text: "[profiles.a]\ndeveloper_instructions = \"No\"\n") == nil
              && InstructionWiring.codexInstructions(text: "developer_instructions_x = \"No\"\n") == nil
              && InstructionWiring.codexInstructions(text: "model = \"x\"\n") == nil,
              "Codex's developer_instructions: basic, literal and multi-line strings at the top level, not in a table")
        let prelude = "model = \"x\" # [not a table]\nnotify = [\n  \"a\",\n  [\"developer_instructions = 'No'\"],\n]\nintro = \"\"\"\n[also not]\ndeveloper_instructions = \"No\"\n\"\"\"\n"
            + "a.b = 1\n\"c\".d = {e = \"]\"}\n"
        check(["developer_instructions = \"Mine\"\n", "\"developer_instructions\" = 'Mine'", "'developer_instructions'=\"Mine\""].allSatisfy { line in
            [line, prelude + line, (prelude + line).replacingOccurrences(of: "\n", with: "\r\n")].allSatisfy {
                InstructionWiring.codexInstructions(text: $0) == "Mine"
            }
        }, "They are found after values of several lines, under a quoted name, and in a file with Windows line ends")
        check(InstructionWiring.codexInstructions(text: prelude) == nil && InstructionWiring.codexInstructions(text: prelude + "[t]\ndeveloper_instructions = 'No'") == nil
              && InstructionWiring.codexInstructions(text: "x = \"\"\"\nnever closed\ndeveloper_instructions = 'No'") == nil,
              "and not in another value, a table or a text that is never closed")
        let commented = "{\n  // mine\n  \"instructions\": [\"a.md\",],\n}"
        check(InstructionWiring.opencode(file: "/b.md", existing: commented) == #"{"instructions":["a.md","/b.md"]}"#
              && HookWiring.opencode(plugin: "/p.js", existing: commented) == #"{"instructions":["a.md"],"plugin":["file:///p.js"]}"#,
              "OpenCode's own configuration may have comments and trailing commas, as OpenCode reads it")

        // The store: the person's own in the app's folder, never in the project's.
        let store = Store(base.appendingPathComponent("config"))
        let project = base.appendingPathComponent("agents")
        let before = try fm.contentsOfDirectory(atPath: project.path).sorted()
        try store.assign(project.path, personal: "Be brief.\n")
        let file = store.personalFile(project.path), after = try fm.contentsOfDirectory(atPath: project.path).sorted()
        check(store.personalInstructions(project.path) == "Be brief.\n" && file.path.hasPrefix(store.dir.path + "/instructions/")
              && file.lastPathComponent == "AGENTS.md" && (try? String(contentsOf: file.deletingLastPathComponent().appendingPathComponent("project"), encoding: .utf8)) == project.path + "\n"
              && ((try? fm.attributesOfItem(atPath: file.path))?[.posixPermissions] as? Int) == 0o600
              && after == before,
              "Just for Me is kept in the app's folder, the person's alone, and nothing is written in the project's")
        let environment = InstructionWiring.environment(tool: "claude", path: project.path, base: [:], store: store)
        let copilot = InstructionWiring.environment(tool: "copilot", path: project.path, base: [:], store: store)
        check(environment == [InstructionWiring.wordsVariable: "--append-system-prompt=Be brief."]
              && copilot == ["COPILOT_CUSTOM_INSTRUCTIONS_DIRS": file.deletingLastPathComponent().path]
              && InstructionWiring.personal(for: project.path, store: store) == "Be brief."
              && InstructionWiring.environment(tool: "claude", path: base.appendingPathComponent("empty").path, base: [:], store: store).isEmpty,
              "A chat in the project gets the person's own, and an agent started some other way can ask for them")
        try store.assign(project.path, personal: "  \n")
        check(store.personalInstructions(project.path).isEmpty && !fm.fileExists(atPath: file.deletingLastPathComponent().path),
              "Emptied, the app's copy goes")
        let claudeFolder = base.appendingPathComponent("claude").path
        try store.assign(claudeFolder, readsClaude: true)
        let codex = InstructionWiring.environment(tool: "codex", path: claudeFolder, base: [:], store: store)
        check(store.readsClaudeEverywhere(claudeFolder) && !store.readsClaudeEverywhere(project.path)
              && codex[InstructionWiring.wordsVariable] == ["-c", #"project_doc_fallback_filenames=["CLAUDE.md"]"#].joined(separator: InstructionWiring.separator),
              "The choice to read CLAUDE.md everywhere is kept per folder, and Codex then reads it")
        try store.assign(claudeFolder, readsClaude: false)
        check(!store.readsClaudeEverywhere(claudeFolder), "And it can be taken back")

        // Claude Code reads AGENTS.md beside CLAUDE.md in every chat the app starts.
        let settings = (try? JSONSerialization.jsonObject(with: Data(("{" + ProjectInstructions.claudeBridgeJSON + "}").utf8))) as? [String: Any]
        let plugin = ((settings?["pluginConfigs"] as? [String: Any])?["cc-plugin-agents-md@builtin"] as? [String: Any])?["options"] as? [String: Any]
        check(plugin?["instructionFiles"] as? String == "claude-md-and-agents-md"
              && NSDictionary(dictionary: settings?["pluginConfigs"] as? [String: Any] ?? [:]).isEqual(to: ProjectInstructions.claudeBridge),
              "The setting that has Claude Code's built-in plugin read both files, the same as JSON and as a value")
        check(ChatEnvironment.foreign.contains(InstructionWiring.wordsVariable), "A chat never inherits the words from the app's own environment")
    }

    // MARK: The launcher script's part

    static func instructionLauncher(_ base: URL) throws {
        let words = ["--append-system-prompt=- Answer in Slovenian.\n- Keep it \"short\".", "-c", "a=b"]
        let driver = """
            eval "$(sed -n '/^instruction_words() {/,/^}/p' Shellstar.command)"
            EMBEDDED=1; instruction_words; printf '[%s]' "${INSTRUCTION_WORDS[@]}"; printf '%s\\n' "${SHELLSTAR_INSTRUCTION_WORDS-unset}"
            EMBEDDED=0; SHELLSTAR_INSTRUCTION_WORDS=--yolo; instruction_words; printf '%s:%s\\n' "${#INSTRUCTION_WORDS[@]}" "${SHELLSTAR_INSTRUCTION_WORDS-unset}"
            """
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", driver]
        process.environment = ["PATH": "/usr/bin:/bin", InstructionWiring.wordsVariable: words.joined(separator: InstructionWiring.separator)]
        process.currentDirectoryURL = URL(fileURLWithPath: fm.currentDirectoryPath)
        process.standardOutput = out
        try process.run()
        process.waitUntilExit()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check(said == words.map { "[\($0)]" }.joined() + "unset\n0:unset\n",
              "The launcher script gives the harness the words, lines and all, in the window only, and the variable goes no further: \(said)")
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        check(script.contains("((${#QUIET_WORDS[@]})) && words+=(\"${QUIET_WORDS[@]}\")\n    ((${#INSTRUCTION_WORDS[@]})) && words+=(\"${INSTRUCTION_WORDS[@]}\")")
              && script.contains("  quiet_words\n  instruction_words\n"),
              "The script reads the words with the others and puts them after Quiet's")

        // ChatLaunch hands them on, with what the instructions add to the environment.
        let project = base.appendingPathComponent("launch")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let stub = base.appendingPathComponent("stub.command")
        try "exit 0\n".write(to: stub, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let asked = Shared<[String]>([])
        var setup = ChatSetup()
        setup.script = { stub.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", InstructionWiring.wordsVariable: "--theirs"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        setup.instructions = { tool, path, _ in
            asked.set(asked.get() + [tool + " " + path])
            return [InstructionWiring.wordsVariable: "--append-system-prompt=Be brief."]
        }
        let launch = try ChatLaunch.make(mode: .new, path: project.path, model: large, tool: "claude", setup: setup)
        setup.instructions = { _, _, _ in [:] }
        let plain = try ChatLaunch.make(mode: .new, path: project.path, model: large, tool: "claude", setup: setup)
        check(launch.environment.contains(InstructionWiring.wordsVariable + "=--append-system-prompt=Be brief.") && asked.get() == ["claude " + project.path]
              && !plain.environment.contains { $0.hasPrefix(InstructionWiring.wordsVariable + "=") },
              "Every chat asks for its folder's instructions as it starts, and none comes from the app's own environment")
    }

    // MARK: The sheet

    static func instructionSheet(_ base: URL) async throws {
        // The editor keeps what is typed: smart dashes made `--test` "—test" in the saved AGENTS.md (QA round 3, L10).
        let typed = NSTextView()
        PlainTextEditor.plain(typed)
        typed.insertText("Run `swift test --test` and \"quote\" it", replacementRange: NSRange(location: NSNotFound, length: 0))
        typed.checkTextInDocument(nil)
        check(!typed.isAutomaticDashSubstitutionEnabled && !typed.isAutomaticQuoteSubstitutionEnabled && !typed.isAutomaticTextReplacementEnabled
              && !typed.isAutomaticSpellingCorrectionEnabled && !typed.isRichText && typed.string == "Run `swift test --test` and \"quote\" it",
              "The instructions' editor changes no dash or quote of what is typed: \(typed.string)")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let store = Store(base.appendingPathComponent("sheet-config"))
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] },
                                fetch: { _, _ in result }, services: inert)
        state.catalog = result
        let project = base.appendingPathComponent("sheet")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let agents = project.appendingPathComponent("AGENTS.md"), claude = project.appendingPathComponent("CLAUDE.md")
        state.choose(project.path)
        await state.settled()
        func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

        // Nothing is written until Save, and an empty sheet makes no file.
        state.showInstructions()
        check(state.screen == .instructions && state.instructions.path == project.path && state.instructions.draft.isEmpty
              && !state.instructions.changed, "Edit… opens the sheet for the project, with nothing in it yet")
        state.instructions.draft = "- Run the tests with make test.\n"
        check(state.instructions.changed && !fm.fileExists(atPath: agents.path)
              && ProjectInstructions.reading("codex", state.instructions.preview).state == .reads,
              "A draft writes nothing, and the list says what Save would lead to")
        state.show(.projects)
        check(!fm.fileExists(atPath: agents.path), "Cancel writes nothing")
        state.showInstructions()
        state.saveInstructions()
        await state.settled()
        check(!fm.fileExists(atPath: agents.path) && state.screen == .projects, "Save with nothing in the sheet makes no AGENTS.md")
        state.showInstructions()
        state.instructions.draft = "- Run the tests with make test.\n"
        state.saveInstructions()
        await state.settled()
        let row = state.instructions.summary(project.path).map { InstructionsRow.line($0) }
        check(text(agents) == "- Run the tests with make test.\n" && !fm.fileExists(atPath: claude.path) && state.screen == .projects
              && row?.text == "AGENTS.md · 1 line" && state.notice.hasPrefix("Made AGENTS.md"),
              "Save writes AGENTS.md, and the row says what is in it: \(state.notice)")

        // A file that changed on disk since the sheet opened is not written over without the person's word.
        state.showInstructions()
        state.instructions.draft = "Mine\n"
        try "Theirs\n".write(to: agents, atomically: true, encoding: .utf8)
        state.saveInstructions()
        await state.settled()
        check(text(agents) == "Theirs\n" && state.instructions.conflict == "AGENTS.md" && state.screen == .instructions,
              "A changed AGENTS.md stays as it is, and the sheet asks")
        state.saveInstructions(replacing: true)
        await state.settled()
        check(text(agents) == "Mine\n" && state.screen == .projects, "Replace writes the sheet's text over it")
        state.showInstructions()
        state.instructions.draft = "Other\n"
        try "Theirs again\n".write(to: agents, atomically: true, encoding: .utf8)
        state.saveInstructions()
        state.reloadInstructions()
        check(state.instructions.draft == "Theirs again\n" && state.instructions.conflict == nil && text(agents) == "Theirs again\n",
              "Use Theirs shows the file as it is now")
        state.show(.projects)

        // What the app adds as a chat starts is for the chats in its window, and the sheet says so while new ones open in
        // Terminal. Pi reads AGENTS.md by itself, so a sheet that promises nothing more would have nothing to say.
        state.showInstructions()
        state.instructions.scope = .personal
        check(state.instructions.inTerminal(.window) == nil && state.instructions.inTerminal(.terminal)?.contains("only to chats in this window") == true,
              "With chats in Terminal, the sheet says that Just for Me does not reach them")
        state.instructions.scope = .project
        state.show(.projects)

        // Just for Me: kept in the app, nothing in the folder.
        let listed = try fm.contentsOfDirectory(atPath: project.path).sorted()
        state.showInstructions(scope: .personal)
        state.instructions.personalDraft = "Answer in Slovenian.\n"
        state.saveInstructions()
        await state.settled()
        let still = try fm.contentsOfDirectory(atPath: project.path).sorted()
        check(store.personalInstructions(project.path) == "Answer in Slovenian.\n" && still == listed
              && text(agents) == "Theirs again\n" && state.instructions.summary(project.path)?.personal == "Answer in Slovenian.\n",
              "Just for Me is saved in the app, and the folder stays as it was")

        // CLAUDE.md alone: read it everywhere (no file changes), or move it to AGENTS.md (with the person's Save).
        try fm.removeItem(at: agents)
        try lines(6).write(to: claude, atomically: true, encoding: .utf8)
        state.showInstructions()
        check(state.instructions.files.claudeOnly && state.instructions.claudeChoice == .leave && !state.instructions.changed,
              "A folder with CLAUDE.md alone offers its choices, and leaves it until one is made")
        state.instructions.claudeChoice = .everywhere
        check(state.instructions.changed && state.instructions.previewReadsClaude
              && ProjectInstructions.reading("qwen", state.instructions.preview, readsClaude: true).state == .bridged,
              "Read it everywhere: the list shows Qwen Code given it")
        state.saveInstructions()
        await state.settled()
        check(store.readsClaudeEverywhere(project.path) && text(claude) == lines(6) && !fm.fileExists(atPath: agents.path),
              "Read it everywhere changes no file")
        state.showInstructions()
        check(state.instructions.claudeChoice == .everywhere, "The sheet shows the choice made")
        state.instructions.claudeChoice = .move
        check(state.instructions.draft == lines(6) && !fm.fileExists(atPath: agents.path) && text(claude) == lines(6),
              "Move shows what AGENTS.md will say, CLAUDE.md's text, and writes nothing yet")
        state.instructions.claudeChoice = .leave
        check(state.instructions.draft.isEmpty, "Taken back, the text goes")
        state.instructions.claudeChoice = .move
        state.saveInstructions()
        await state.settled()
        check(text(agents) == lines(6) && text(claude) == "@AGENTS.md\n" && !store.readsClaudeEverywhere(project.path)
              && state.instructions.summary(project.path).map { InstructionsRow.line($0).text } == "AGENTS.md + CLAUDE.md + 1 line for you",
              "Move writes AGENTS.md with the text, and CLAUDE.md becomes the line that imports it, on Save")

        // From .claude/CLAUDE.md the import goes up a folder, where AGENTS.md is, as Claude Code reads it.
        let dotted = base.appendingPathComponent("dotted"), dottedClaude = dotted.appendingPathComponent(".claude/CLAUDE.md")
        try put(lines(4), dottedClaude)
        state.choose(dotted.path)
        await state.settled()
        state.showInstructions()
        state.instructions.claudeChoice = .move
        state.saveInstructions()
        await state.settled()
        let imported = ClaudeMemory.imports(in: text(dottedClaude) ?? "", from: dottedClaude.deletingLastPathComponent())
        check(text(dottedClaude) == "@../AGENTS.md\n" && text(dotted.appendingPathComponent("AGENTS.md")) == lines(4)
              && imported.count == 1 && fm.fileExists(atPath: imported[0].path)
              && ProjectInstructions.imports(text(dottedClaude) ?? "", from: dottedClaude.path, folder: dotted.path)
              && !ProjectInstructions.imports("@AGENTS.md\n", from: dottedClaude.path, folder: dotted.path),
              "Move from .claude/CLAUDE.md imports ../AGENTS.md, the file it moved to")

        // A linked AGENTS.md is the file it leads to: read, and saved through the link, which stays.
        let shared = base.appendingPathComponent("dotfiles"), linked = base.appendingPathComponent("linked")
        try put("Shared\n", shared.appendingPathComponent("AGENTS.md"))
        try fm.createDirectory(at: linked, withIntermediateDirectories: true)
        let link = linked.appendingPathComponent("AGENTS.md")
        try fm.createSymbolicLink(atPath: link.path, withDestinationPath: "../dotfiles/AGENTS.md")
        try fm.createSymbolicLink(atPath: linked.appendingPathComponent("CLAUDE.md").path, withDestinationPath: "AGENTS.md")
        let linkedFiles = InstructionFiles.scan(linked.path)
        check(linkedFiles.agents == link.path && linkedFiles.agentsText == "Shared\n" && linkedFiles.agentsBytes == 7
              && linkedFiles.claudeHere && linkedFiles.claudeText == "Shared\n" && !linkedFiles.claudeOnly,
              "A linked AGENTS.md, and CLAUDE.md linked to it, count as the files they lead to")
        state.choose(linked.path)
        await state.settled()
        state.showInstructions()
        check(state.instructions.draft == "Shared\n" && state.instructions.existed, "The sheet opens a linked AGENTS.md with its text")
        state.instructions.draft = "Shared\nMore\n"
        state.saveInstructions()
        await state.settled()
        check(text(shared.appendingPathComponent("AGENTS.md")) == "Shared\nMore\n"
              && (try? fm.destinationOfSymbolicLink(atPath: link.path)) == "../dotfiles/AGENTS.md" && state.notice.hasPrefix("Saved AGENTS.md"),
              "Save writes through the link to the file it leads to, and the link stays: \(state.notice)")

        // A link to nowhere is not written over; a CLAUDE.md linked elsewhere, maybe shared, is not moved.
        let nowhere = base.appendingPathComponent("nowhere")
        try fm.createDirectory(at: nowhere, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: nowhere.appendingPathComponent("AGENTS.md").path, withDestinationPath: "../gone/AGENTS.md")
        var said = ""
        do { try ProjectInstructions.write("x\n", to: nowhere.appendingPathComponent("AGENTS.md").path) } catch { said = error.localizedDescription }
        check(said == "AGENTS.md is a link to a file that is not there." && !fm.fileExists(atPath: base.appendingPathComponent("gone").path)
              && (try? fm.destinationOfSymbolicLink(atPath: nowhere.appendingPathComponent("AGENTS.md").path)) == "../gone/AGENTS.md",
              "A link that leads nowhere is not written, and says why")
        let sharing = base.appendingPathComponent("sharing")
        try put(lines(3), shared.appendingPathComponent("CLAUDE.md"))
        try fm.createDirectory(at: sharing, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: sharing.appendingPathComponent("CLAUDE.md").path, withDestinationPath: shared.appendingPathComponent("CLAUDE.md").path)
        state.choose(sharing.path)
        await state.settled()
        state.showInstructions()
        check(state.instructions.files.claudeOnly, "A linked CLAUDE.md alone counts as CLAUDE.md alone")
        state.instructions.claudeChoice = .move
        state.saveInstructions()
        await state.settled()
        check(text(shared.appendingPathComponent("CLAUDE.md")) == lines(3) && !fm.fileExists(atPath: sharing.appendingPathComponent("AGENTS.md").path)
              && state.notice.contains("is a link to another file"),
              "Move leaves a linked CLAUDE.md as it is, and says why: \(state.notice)")
    }
}

// MARK: Pictures

extension Tests {
    /// The project page's row and the sheet, in the made-up home folder the pictures are drawn in.
    static func renderInstructions(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        guard let project = state.projects.first(where: { $0.name == "coffee-store" }) else { fatalError("FAILED: The pictures have coffee-store") }
        let temporary = [NSTemporaryDirectory(), "/private" + NSTemporaryDirectory(), "/var/folders/", "/private/var/folders/"]
        guard temporary.contains(where: { home.hasPrefix($0) }) && fm.fileExists(atPath: project.path) else {
            fatalError("FAILED: The pictures of the instructions are drawn in a made-up home folder only")
        }
        let agents = project.path + "/AGENTS.md", claude = project.path + "/CLAUDE.md"
        defer { for file in [agents, claude] { try? fm.removeItem(atPath: file) } }
        let sample = """
            # Coffee Store

            Next.js 16 with the App Router, TypeScript strict, Tailwind.

            ## Commands
            - `pnpm dev` starts it on port 3000.
            - `pnpm test` runs Vitest; run it before you say it works.
            - `pnpm lint --fix` before every commit.

            ## Rules
            - Prices are integer cents, never floats.
            - Every new page gets a Playwright check in e2e/.
            - Ask before you add a dependency.
            - Commit messages in English, the imperative mood.

            """
        state.path = project.path
        state.show(.projects)
        try sample.write(toFile: agents, atomically: true, encoding: .utf8)
        state.refreshInstructions(project.path)
        try render(AnyView(PickerView(state: state)), "Instructions-Page-" + suffix, LauncherLayout.standard)
        state.showInstructions(project.path)
        let sheet = NSHostingView(rootView: InstructionsSheet(state: state)).fittingSize
        check(sheet.width == 660 && sheet.height > 300 && sheet.height < 620, "The sheet is as tall as what it says: \(sheet)")
        try render(AnyView(InstructionsSheet(state: state)), "Instructions-Sheet-" + suffix, sheet)
        state.instructions.scope = .personal
        state.instructions.personalDraft = "Answer in Slovenian.\nExplain a change before you make it.\nNo emojis.\n"
        try render(AnyView(InstructionsSheet(state: state)), "Instructions-Personal-" + suffix,
                   NSHostingView(rootView: InstructionsSheet(state: state)).fittingSize)
        state.show(.projects)

        // CLAUDE.md alone.
        try fm.removeItem(atPath: agents)
        try "# Coffee Store\n\nUse pnpm, never npm.\nRun pnpm test before you commit.\nPrices are integer cents.\nAsk before new dependencies.\n"
            .write(toFile: claude, atomically: true, encoding: .utf8)
        state.refreshInstructions(project.path)
        try render(AnyView(PickerView(state: state)), "Instructions-PageClaude-" + suffix, LauncherLayout.standard)
        state.showInstructions(project.path)
        state.instructions.claudeChoice = .everywhere
        try render(AnyView(InstructionsSheet(state: state)), "Instructions-SheetClaude-" + suffix,
                   NSHostingView(rootView: InstructionsSheet(state: state)).fittingSize)
        state.show(.projects)
        try fm.removeItem(atPath: claude)
        state.refreshInstructions(project.path)
    }
}
