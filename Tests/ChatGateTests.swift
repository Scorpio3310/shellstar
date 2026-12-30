import Foundation
import Synchronization

// A chat's pipe and the person's own startup files, which run with it as their input: nothing may reach them. Each check
// starts a real login shell on a home folder of its own, with a stand-in for the launcher script. No harness runs.

/// A home folder with these startup files for zsh, and a stand-in for the launcher script. The stand-in says that it
/// holds the pipes, keeps the first line it reads, and ends.
struct GateHome {
    let folder: URL
    var got: String { (try? String(contentsOf: folder.appendingPathComponent("got"), encoding: .utf8)) ?? "" }
    var project: String { folder.appendingPathComponent("Project").path }

    init(_ root: URL, _ files: String, script: String? = nil) throws {
        folder = root.appendingPathComponent("home-" + UUID().uuidString.prefix(8))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Project"), withIntermediateDirectories: true)
        try files.write(to: folder.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let own = folder.appendingPathComponent("Shellstar.command")
        try """
            #!/bin/sh
            printf '\\nshellstar-ready %s\\n' "$SHELLSTAR_PIPE_READY"
            IFS= read -r line; printf '%s\\n' "$line" > "$HOME/got"
            printf '{"got":true}\\n'
            echo 'the stand-in is over' >&2
            exit 3
            """.write(to: own, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: own.path)
        self.script = script ?? own.path
    }
    private let script: String

    func launch(_ tool: String = "claude") throws -> ChatLaunch {
        var setup = ChatSetup()
        setup.script = { [script] in script }
        setup.shell = ChatShell(path: "/bin/zsh")
        setup.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "SHELL": "/bin/zsh", "TMPDIR": folder.path + "/"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        return try ChatLaunch.make(mode: .new, path: project, model: "Qwen4", tool: tool, setup: setup)
    }
    /// The engine of a harness, as the app makes it, on this home's shell.
    func engine(_ tool: String, patience: Duration = .seconds(20)) throws -> any ChatEngine {
        let launch = try launch(tool)
        switch tool {
        case "claude": return ClaudeStreamEngine(patience: patience) { _, words in ClaudeStreamLink(try ChatPipe.start(launch.piped(words))) }
        case "codex": return CodexAppServerEngine(patience: patience, connect: { _, words in .pipe(try ChatPipe.start(launch.piped(words))) })
        case "pi": return PiRpcEngine(extensionFile: folder.path + "/extension.ts", patience: patience,
                                      connect: { _, words in .pipe(try ChatPipe.start(launch.piped(words))) })
        default: return AcpEngine(harness: tool, patience: patience, connect: { _, words in .pipe(try ChatPipe.start(launch.piped(words))) })
        }
    }
}

extension Tests {
    static func chatGate(_ base: URL) async throws {
        let root = base.appendingPathComponent("chat-gate")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try await gateOpens(root)
        try await gateRefuses(root)
        try await gateScript(root)
        try await gateEngines(root)
        try await gateComposer(root)
        try await gateWaits(root)
    }

    /// The words an error says, or nil when nothing is thrown.
    private static func refused(_ work: () async throws -> Void) async -> ChatEngineError? {
        do { try await work(); return nil } catch { return error as? ChatEngineError ?? .refused("\(error)") }
    }
    private static func words(_ error: ChatEngineError?) -> String { error?.errorDescription ?? "nothing" }

    private static func gateOpens(_ root: URL) async throws {
        // Startup files that say all they know, the launch's own word too, and a line nearly like the script's.
        let home = try GateHome(root, """
            env; set -x; echo "$SHELLSTAR_PIPE_READY"; printenv SHELLSTAR_PIPE_READY; set +x
            echo "shellstar-ready 1"; echo "{\\"type\\":\\"from the shell\\"}"; sleep 0.6; printf 'no line break'
            """)
        let launch = try home.launch().piped(["--words"]), another = try home.launch().piped(["--words"]), terminal = try home.launch()
        check(launch.gate != nil && launch.gate != another.gate && terminal.gate == nil,
              "Every launch on pipes has a word of its own for the script to write back, and a terminal's has none")
        let pipe = try ChatPipe.start(launch), log = ChatPipeLog(pipe)
        try await Task.sleep(for: .milliseconds(200))
        check(!pipe.send(Data("{\"early\":true}".utf8)), "Nothing is sent while the shell reads its startup files")
        try await pipe.ready()
        check(pipe.send(Data("{\"first\":true}".utf8)), "Once the script holds the pipes, a message goes")
        let all = await log.wait()
        check(home.got == "{\"first\":true}\n" && all.contains(.line(Data("{\"got\":true}".utf8))) && log.ended == 3,
              "It reaches the script whole: \(home.got)")
        check(log.objects.count == 1 && !all.contains { if case .line(let line) = $0 { line.starts(with: Data("shellstar-ready".utf8)) } else { false } },
              "What the startup files print, the launch's own word too, is neither the script's line nor the harness's")
        _ = await pipe.stop()
    }

    private static func gateRefuses(_ root: URL) async throws {
        func outcome(_ files: String, patience: Duration? = nil) async throws -> (GateHome, ChatEngineError?) {
            let home = try GateHome(root, files)
            let pipe = try ChatPipe.start(home.launch().piped(["--words"]), patience: patience)
            let error = await refused { try await pipe.ready() }
            check(!pipe.send(Data("touch \"$HOME/ran\"".utf8)), "A pipe whose shell strayed takes no message")
            try await Task.sleep(for: .milliseconds(300))
            check(!fm.fileExists(atPath: home.folder.appendingPathComponent("ran").path), "and nothing of the app's ran in that shell")
            _ = await pipe.stop()
            return (home, error)
        }
        let (_, other) = try await outcome("exec /bin/sh")
        check(words(other) == "A startup file of your shell runs sh in the shell’s place, so the chat could not start.",
              "A startup file that puts another shell in this one's place is named: \(words(other))")
        let (_, gone) = try await outcome("echo 'no such theme' >&2; exit 4")
        check(words(gone) == "Your shell ended before the chat could start (exit code 4). It said: “no such theme”.",
              "A shell that ends early gives its last words: \(words(gone))")
        let (_, asking) = try await outcome("read answer; echo \"$answer\" > \"$HOME/answer\"", patience: .seconds(2))
        check(words(asking).hasPrefix("Your shell’s startup files had not finished after 2 seconds."),
              "One that waits for an answer is given up on, once its time is over: \(words(asking))")

        let home = try GateHome(root, "sleep 20")
        let pipe = try ChatPipe.start(home.launch().piped(["--words"]))
        async let waited = refused { try await pipe.ready() }
        try await Task.sleep(for: .milliseconds(200))
        _ = await pipe.stop(grace: .milliseconds(200))
        check(await waited == .notRunning, "A chat that is stopped meanwhile blames nobody's startup files")
    }

    /// The launcher script itself, as far as its first refusal: the app's helper is not beside this copy.
    private static func gateScript(_ root: URL) async throws {
        let copy = root.appendingPathComponent("copy/Shellstar.command")
        try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(atPath: fm.currentDirectoryPath + "/Shellstar.command", toPath: copy.path)
        let home = try GateHome(root, "echo hello", script: copy.path)
        let pipe = try ChatPipe.start(home.launch().piped(["--words"])), log = ChatPipeLog(pipe)
        let error = await refused { try await pipe.ready() }
        let all = await log.wait()
        check(error == nil && !all.contains { if case .line = $0 { true } else { false } } && log.ended != 0,
              "The launcher script says that it holds the pipes before it does anything else: \(words(error)), \(all)")
        _ = await pipe.stop()
    }

    private static func gateEngines(_ root: URL) async throws {
        // Slow startup files, as nvm's or conda's, longer than the engine waits for any answer of its harness.
        let first = ["claude": "initialize", "codex": "initialize", "goose": "initialize", "pi": "get_state"]
        for tool in first.keys.sorted() {
            let home = try GateHome(root, "sleep 1.2")
            let engine = try home.engine(tool, patience: .milliseconds(500))
            let error = await refused { try await engine.start(ChatStart(folder: home.project, model: "Qwen4", permission: .ask)) }
            // Claude Code's first request has nobody waiting for its answer, so it may still be on its way.
            let there = await until { home.got.contains("\"\(first[tool]!)\"") }
            check(there && !words(error).contains("in time"),
                  "\(tool): the first request waits for a slow shell, and its own time begins after it: \(home.got) \(words(error))")
            await engine.stop()
        }
    }

    @MainActor private static func gateComposer(_ root: URL) async throws {
        for tool in ["claude", "codex", "goose", "pi"] {
            for (files, said) in [("exec /bin/sh", "in the shell’s place"), ("exit 0", "ended before the chat could start.")] {
                let home = try GateHome(root, files)
                let chat = ChatSessionController(harness: tool, folder: home.project, model: "Qwen4", permission: .ask) { _ in try home.engine(tool) }
                chat.draft = "Fix the cart\nand its tests"
                let error = await refused { try await chat.submit() }
                var ended: String?
                if case .ended(let words) = chat.phase { ended = words }
                check(error != nil && chat.draft.isEmpty && chat.way?.one.text == "Fix the cart\nand its tests" && chat.way?.failed == chat.setup?.words && chat.queued.count == 1,
                      "\(tool): a message whose shell never got to the chat stays in the conversation, with why (\(files)): \(words(error)), “\(chat.draft)”")
                check(chat.setup?.title == "Your shell didn’t start the chat" && ended?.contains(said) == true && ended == chat.setup?.words && chat.setup?.advice.isEmpty == false,
                      "\(tool): and the chat says why, and what to do (\(files)): \(ended ?? "running")")
                check(!fm.fileExists(atPath: home.folder.appendingPathComponent("got").path), "\(tool): no harness started (\(files))")
            }
        }
    }

    @MainActor private static func gateWaits(_ root: URL) async throws {
        let home = try GateHome(root, "sleep 1.5")
        let chat = ChatSessionController(harness: "claude", folder: home.project, model: "Qwen4", permission: .ask) { _ in FakeChatEngine() }
        chat.note("from before")
        let told = Mutex<[Bool]>([])
        let run = ChatPipeRun(chat: UUID(), slow: .milliseconds(300)) { waits in told.withLock { $0.append(waits) } }
        let pipe = try run.start(home.launch(), words: ["--words"])
        try await pipe.ready()
        _ = await until { told.withLock { $0.count } == 2 }
        check(told.withLock { $0 } == [true, false], "A shell that takes its time is told of, and that it is done: \(told.withLock { $0 })")
        run.end()
        let quick = ChatPipeRun(chat: UUID(), slow: .seconds(3)) { waits in told.withLock { $0.append(waits) } }
        let other = try quick.start(try GateHome(root, "").launch(), words: ["--words"])
        try await other.ready()
        try await Task.sleep(for: .milliseconds(100))
        check(told.withLock { $0 }.count == 2, "and a quick one is not")
        quick.end()

        chat.shell(slow: true)
        check(chat.notice == "from before", "A chat that is not starting says nothing of a shell")
        let engine = try home.engine("claude")
        let starting = ChatSessionController(harness: "claude", folder: home.project, model: "Qwen4", permission: .ask) { _ in engine }
        starting.note("from before")
        starting.draft = "Hello"
        let sent = Task { try? await starting.submit() }
        _ = await until { starting.phase == .starting }
        starting.shell(slow: true)
        check(starting.notice == ChatSessionController.shellSlow, "While the shell is at its startup files, the chat says that it waits for them")
        starting.shell(slow: false)
        check(starting.notice == "from before", "and the line from before comes back")
        await engine.stop()
        await sent.value
    }
}
