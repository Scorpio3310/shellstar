import Foundation

// Whose a program is once its parent has gone, and what a switch such as Block Internet ends of a chat's. Every program here
// is started by the check itself, writes its own number down, and is ended by that number alone. Each also ends by itself after
// two minutes, should the check stop before.

extension Tests {
    static func processKin(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("process-kin")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        kinKinds()
        try await kinFollows(root)
        try await kinLeaves(root)
        try await kinNet(root)
        try await kinShell(root)
        try await kinEngines(root)
        try await kinDoubt(root)
        try await kinNext()
        try await kinSwitch(root)
        try await kinBuild(root)
        try await networkStrays(root)
    }

    // MARK: Helpers

    /// A program that has left its parent: how it is started, and by what name it writes its number down.
    private struct Escape {
        var name: String
        var line: String
        /// Whether macOS shows its environment: it shows none of its own programs'.
        var shown = false
    }
    /// A loop for /bin/sh that lives until it is told to end, two minutes at most.
    private static let loop = "i=0; while [ $i -lt 400 ]; do sleep 0.3; i=$((i+1)); done"
    private static func escapes() -> [Escape] {
        let body = "echo $$ > \"$KIN/$NAME\"; " + loop
        var all = [
            Escape(name: "nohup", line: "NAME=nohup nohup /bin/sh -c '\(body)' >/dev/null 2>&1 &"),
            Escape(name: "disown", line: "/bin/bash -c 'set -m; NAME=disown /bin/sh -c \"$BODY\" >/dev/null 2>&1 & disown'"),
            Escape(name: "twice", line: "( ( NAME=twice /bin/sh -c '\(body)' >/dev/null 2>&1 & ) & )"),
            Escape(name: "daemon", line: "NAME=daemon /usr/bin/perl -MPOSIX -e 'exit if fork; setsid(); exit if fork; open STDIN, \"/dev/null\"; open STDOUT, \">/dev/null\"; open STDERR, \">/dev/null\"; exec \"/bin/sh\", \"-c\", $ENV{BODY}'"),
        ]
        let python = ["/Applications/Xcode.app/Contents/Developer/usr/bin/python3", "/Library/Developer/CommandLineTools/usr/bin/python3"].first { fm.isExecutableFile(atPath: $0) }
        if let python {
            all.append(Escape(name: "python", line: "'\(python)' -c 'import os,subprocess,sys;subprocess.Popen([sys.executable,\"-c\",\"import os,time;open(os.environ[\\\"KIN\\\"]+\\\"/python\\\",\\\"w\\\").write(str(os.getpid())+chr(10));time.sleep(120)\"],start_new_session=True,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)'"))
        }
        if let node = EngineRun.find("node", in: ProcessInfo.processInfo.environment) {
            all.append(Escape(name: "node", line: "'\(node)' -e 'require(\"child_process\").spawn(process.execPath, [\"-e\", \"require(\\\"fs\\\").writeFileSync(process.env.KIN + \\\"/node\\\", process.pid + \\\"\\\\n\\\"); require(\\\"http\\\").createServer().listen(0, \\\"127.0.0.1\\\"); setTimeout(() => process.exit(), 120000)\"], {detached: true, stdio: \"ignore\"}).unref()'", shown: true))
        }
        return all
    }
    private static func number(_ name: String, in folder: URL) async -> pid_t? {
        let file = folder.appendingPathComponent(name)
        for _ in 0 ..< 600 {
            if let text = try? String(contentsOf: file, encoding: .utf8), text.hasSuffix("\n"), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 { return pid }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }
    /// Starts lines of shell as a chat's program is started, in a session of its own.
    private static func chat(_ script: String, _ folder: URL, _ more: [String: String] = [:]) throws -> ChatPipe {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let values = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "KIN": folder.path, "BODY": "echo $$ > \"$KIN/$NAME\"; " + loop].merging(more) { $1 }
        return try ChatPipe.start(["/bin/sh", "-c", script], environment: ChatEnvironment.list(values), directory: folder.path)
    }
    private static func over(_ pipe: ChatPipe) async { for await output in pipe.output { if case .ended = output { return } } }
    /// Ends one program that a check started, by the number it wrote down and its start.
    private static func end(_ entry: ProcessEntry?) { if let entry, ProcessTree.alive(entry) { kill(entry.pid, SIGKILL) } }
    private static func wait(_ limit: Duration = .seconds(20), _ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while !done() {
            if clock.now > end { return false }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return true
    }

    // MARK: What a program is

    private static func kinKinds() {
        let xcode = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"
        let own = [(xcode, ["Python", "-m", "http.server"]), ("/bin/sh", []), ("/usr/bin/curl", []), ("/opt/homebrew/bin/node", ["node", "server.js"]),
                   ("/Users/me/shop/dist/mac/Shop.app/Contents/MacOS/Shop", ["Shop"]), ("/opt/homebrew/bin/postgres", ["postgres", "-D", "data"])]
        for (path, words) in own { check(ProcessKin.kind(path, words) == nil, "A chat's own: \(path)") }
        let person = ["/Applications/Cursor.app/Contents/MacOS/Cursor", "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper.app/Contents/MacOS/Cursor Helper",
                      "/System/Applications/TextEdit.app/Contents/MacOS/TextEdit", "/opt/homebrew/bin/tmux", "/usr/bin/screen", "/opt/homebrew/bin/colima", "/opt/homebrew/bin/qemu-system-aarch64"]
        for path in person { check(ProcessKin.kind(path, [path]) == .person, "One that may hold the person's work is not a chat's to end: \(path)") }
        let shared = [("/opt/homebrew/bin/omp", ["omp", "daemon"], "omp"), ("/opt/homebrew/bin/opencode", ["opencode", "serve", "--service"], "opencode"),
                      ("/opt/homebrew/bin/opencode-pty", ["opencode-pty", "daemon", "--runtime-dir", "/tmp/x"], "opencode"), ("/Users/me/.local/share/claude/versions/2.1.353", ["claude"], "claude"),
                      ("/opt/homebrew/bin/python3.12", ["python3.12", "/Users/me/.local/bin/hermes", "gateway", "run"], "hermes"),
                      ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/openclaw/openclaw.mjs", "gateway"], "openclaw")]
        for (path, words, id) in shared { check(ProcessKin.kind(path, words) == .shared(id), "A harness's background program is its other chats' as well: \(words.joined(separator: " "))") }
        for (path, words) in [("/opt/homebrew/bin/python3.12", ["python3.12", "pi.py"]), ("/opt/homebrew/bin/node", ["node", "/Users/me/shop/pi.js"]), ("/opt/homebrew/bin/node", ["node", "/Users/me/omp/server.js"])] {
            check(ProcessKin.kind(path, words) == nil, "A script of the project's that is called like a harness is the chat's own: \(words.joined(separator: " "))")
        }
        check(ProcessKin.kind("/opt/homebrew/bin/node", ["node", "/opt/homebrew/lib/node_modules/@earendil-works/pi-coding-agent/dist/cli.js"]) == .shared("pi"), "and Pi itself is known by its package")
        check(ProcessKin.engine("/Applications/Ollama.app/Contents/Resources/ollama", ["ollama", "serve"]) && ProcessKin.engine("/opt/homebrew/bin/ollama", ["ollama", "runner"])
              && ProcessKin.engine("/Applications/oMLX.app/Contents/Resources/Python/bin/python3", ["python3", "-m", "omlx.cli", "serve"]) && !ProcessKin.engine("/usr/bin/python3", ["python3", "ollama_test.py"]),
              "oMLX and Ollama are known by their programs")
        for (path, words) in [("/opt/homebrew/bin/llama-server", ["llama-server", "-m", "model.gguf"]), ("/opt/homebrew/bin/python3.12", ["python3.12", "-m", "mlx_lm.server"]), ("/opt/homebrew/bin/python3.12", ["python3.12", "/opt/homebrew/bin/mlx_lm.server"])] {
            check(ProcessKin.kind(path, words) == .person && !ProcessKin.serves(path, words), "A server for models may be the chats' own endpoint: it is named, and never ended by itself: \(words.joined(separator: " "))")
        }
        check(ProcessKin.kind("/opt/homebrew/bin/python3.12", ["python3.12", "-m", "mlx_lm.generate"]) == nil, "but not a program that only runs one")
        check(ProcessKin.kind("/opt/homebrew/bin/ollama", ["ollama", "serve"]) == .person && ProcessKin.kind("/usr/local/bin/omlx-cli", ["omlx-cli", "launch", "codex"]) == .person,
              "One that a chat was seen to start is named and not ended: the person's model may run in it")
        check(ProcessKin.serves("/opt/homebrew/bin/ollama", ["ollama", "serve"]) && ProcessKin.serves("/Applications/oMLX.app/Contents/Resources/Python/bin/python3", ["python3", "-m", "omlx.cli", "serve"])
              && !ProcessKin.serves("/usr/local/bin/omlx-cli", ["omlx-cli", "launch", "codex", "--", "serve"]) && !ProcessKin.serves("/Users/me/shop/ollama", ["ollama"]),
              "and only one that serves is left out by its name, never one that starts a harness")
        check(!ProcessKin.app(xcode) && ProcessKin.app(person[0]), "macOS's python3 is no app of the person's, though it is in one")
    }

    // MARK: Seen as it starts

    /// Every way to leave a parent: the chat is still known, by what was seen while the parent lived.
    private static func kinFollows(_ root: URL) async throws {
        // macOS holds the checks' own starter responsible for all of them. Here they are the app's, as in the real one.
        let ours = Shared<Set<pid_t>>([getpid()]), app = getpid()
        let folder = root.appendingPathComponent("follows"), kin = ProcessKin(responsible: { ours.get().contains($0) ? app : $0 }), id = UUID(), mark = "HTTPS_PROXY=http://127.0.0.1:1/" + UUID().uuidString
        kin.start()
        defer { kin.stop() }
        let all = escapes()
        let pipe = try chat("sleep 0.3; " + all.map(\.line).joined(separator: "\n") + "\nsleep 1.5", folder, ["HTTPS_PROXY": String(mark.dropFirst(12))])
        guard let leader = pipe.leader else { return check(false, "The program is listed") }
        kin.follow(leader, chat: id, folder: folder.path, mark: mark)
        var started: [String: ProcessEntry] = [:]
        for one in all { if let pid = await number(one.name, in: folder) { started[one.name] = ProcessTree.entry(pid) } }
        await over(pipe)
        defer { for entry in started.values { end(entry) } }
        check(started.count == all.count, "Each of them runs: \(started.keys.sorted())")
        ours.update { $0.formUnion(started.values.map(\.pid)) }
        let table = ProcessTree.table(), strays = kin.strays(of: id, in: table)
        // One that forks twice into a session of its own may be too quick for a busy Mac: then the net has it.
        let quick = Set(["daemon", "python", "node"])
        var netted: [String] = []
        for one in all {
            guard let entry = started[one.name] else { continue }
            let kind = strays.first { $0.entry == entry }?.kind
            check(ProcessTree.alive(entry) && (kind == .own || quick.contains(one.name) && kind == .unclear), "\(one.name): it has lost its parent, and is known as \(kind == .own ? "the chat's own" : "ours: \(String(describing: kind))")")
            if kind != .own { netted.append(one.name); continue }
            check(ProcessTree.members(of: leader.pid, in: table).contains(entry) || kin.owns(entry, leader: leader, in: table), "\(one.name): the watch and the chat's proxy count it as the chat's")
            let origin = NetChain.origin(entry.pid, leader: leader.pid, table: table, tool: "claude")
            check(origin.chain.count > 1 && origin.chain.first == "claude" && (origin.command != nil || !["python", "node"].contains(one.name)), "\(one.name): and its connections as those of a command, not of the harness itself: \(origin.chain)")
        }
        // How they were looked for before: by the mark in the environment, which macOS does not show of its own programs, and
        // leaving out whatever is in an app's folder, as macOS's own python3 is.
        let before = table.filter { entry in
            ProcessTree.environment(of: entry.pid).contains(mark) && ProcessTree.executable(of: entry.pid)?.contains(".app/Contents/MacOS/") != true
        }
        let missed = all.filter { one in started[one.name].map { !before.contains($0) } ?? false }.map(\.name)
        check(missed.contains("nohup") && missed.contains("daemon") && missed.allSatisfy { name in !all.first { $0.name == name }!.shown },
              "By the mark in their environment alone these were not found: \(missed)")
        check(ProcessTree.members(of: leader.pid, in: ProcessTree.table()).allSatisfy { $0 != started["daemon"] }, "nor was a daemon with a session of its own by the tree")

        // One that needs longer than it gets is named and not killed.
        let deaf = try chat("NAME=deaf nohup /bin/sh -c 'trap \"\" TERM; echo $$ > \"$KIN/deaf\"; \(loop)' >/dev/null 2>&1 & sleep 1", folder)
        if let second = deaf.leader { kin.follow(second, chat: id, folder: folder.path) }
        let stubborn = await number("deaf", in: folder).flatMap(ProcessTree.entry)
        await over(deaf)
        defer { end(stubborn) }
        check(kin.strays(of: id).filter { $0.kind == .own }.count >= all.count - netted.count + 1, "What earlier runs of the same row left is still known")
        let left = await ProcessKin.end(kin.strays(of: id).filter { $0.kind == .own }, patience: .seconds(3))
        check(left.map(\.entry) == [stubborn].compactMap { $0 } && started.allSatisfy { ProcessTree.alive($0.value) == netted.contains($0.key) },
              "The switch ends all of them, and what does not end for a request is left and told of: \(left.count)")
    }

    // MARK: The person's shell

    /// A chat starts through the person's shell, whose files start programs of their own. Those are not the chat's; what the
    /// harness or its commands start is, whatever its name. Here a shell stands in for it, and becomes a launcher of that name.
    private static func kinShell(_ root: URL) async throws {
        let ours = Shared<Set<pid_t>>([getpid()]), app = getpid()
        let folder = root.appendingPathComponent("shell"), kin = ProcessKin(responsible: { ours.get().contains($0) ? app : $0 })
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let launcher = folder.appendingPathComponent(ProcessKin.launcher)
        try Data("#!/bin/bash\neval \"$COMMANDS\"\nsleep 3\n".utf8).write(to: launcher)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
        kin.start()
        defer { kin.stop() }
        var all: [String: ProcessEntry] = [:]
        defer { for entry in all.values { end(entry) } }
        /// As a daemon does: twice forked, in a session of its own.
        func forks(_ name: String) -> String {
            "NAME=\(name) /usr/bin/perl -MPOSIX -e 'exit if fork; setsid(); exit if fork; open STDIN, \"/dev/null\"; open STDOUT, \">/dev/null\"; open STDERR, \">/dev/null\"; exec \"/bin/sh\", \"-c\", $ENV{BODY}'"
        }
        func own(_ name: String) -> String { "NAME=\(name) nohup /bin/sh -c \"$BODY\" >/dev/null 2>&1 &" }
        /// One start: an agent and a daemon of the shell's files, a helper of theirs that starts another program once the
        /// launcher runs, and what the launcher starts. The helper stays a moment on either side, so that a busy Mac sees it: of one
        /// that nobody saw, what it starts later counts as the chat's.
        func start(_ number: Int, _ id: UUID, kept: Bool, unseen: Bool = false) async throws {
            let files = [own("agent\(number)"), forks("forks\(number)"),
                         "/bin/sh -c 'sleep 1.5; NAME=later\(number) nohup /bin/sh -c \"$BODY\" >/dev/null 2>&1 & sleep 1' >/dev/null 2>&1 &"]
            let pipe = try chat("sleep 0.5; " + files.joined(separator: "\n") + "\nexec '\(launcher.path)'", folder, ["COMMANDS": own("command\(number)")])
            guard let leader = pipe.leader else { return check(false, "The shell runs") }
            kin.follow(leader, chat: id, folder: folder.path, kept: kept)
            for name in ["agent", "forks", "later", "command"] { if let pid = await Self.number(name + "\(number)", in: folder) { all[name + "\(number)"] = ProcessTree.entry(pid) } }
            await over(pipe)
            ours.update { $0.formUnion(all.values.map(\.pid)) }
        }
        func names(_ strays: [ProcessStray]) -> [String] { all.filter { one in strays.contains { $0.entry == one.value } }.map(\.key).sorted() }
        let row = UUID()
        try await start(1, row, kept: false)
        check(all.count == 4 && all.values.allSatisfy { ProcessTree.alive($0) }, "The shell's files and the launcher have started theirs: \(all.keys.sorted())")
        check(names(kin.strays(of: row)) == ["command1"] && names(kin.loose(of: row)) == ["command1"], "What the person's shell started is not the chat's, nor what that starts later; what a command left is: \(names(kin.strays(of: row)))")
        try await start(2, row, kept: true)
        check(names(kin.strays(of: row)) == ["command1", "command2"] && names(kin.loose(of: row)) == ["command1"],
              "In the fence nothing without a sandbox is the harness's, and what a command left before still counts: \(names(kin.strays(of: row))), \(names(kin.loose(of: row)))")
        // SSH's agent, as a harness starts it that reads the shell's files for a command.
        let asks = try chat("sleep 0.5; /usr/bin/ssh-agent -a \"$KIN/s\" > \"$KIN/said\"; sed -n 's/.*Agent pid \\([0-9]*\\).*/\\1/p' \"$KIN/said\" > \"$KIN/ssh\"; sleep 1", URL(fileURLWithPath: "/private/tmp/kin-\(getpid())"))
        defer { try? fm.removeItem(atPath: "/private/tmp/kin-\(getpid())") }
        if let leader = asks.leader { kin.follow(leader, chat: row, folder: folder.path) }
        all["ssh"] = await number("ssh", in: URL(fileURLWithPath: "/private/tmp/kin-\(getpid())")).flatMap(ProcessTree.entry)
        await over(asks)
        ours.update { $0.formUnion(all.values.map(\.pid)) }
        check(all["ssh"] != nil && names(kin.strays(of: row)).contains("ssh") && names(kin.loose(of: row)) == ["command1"], "SSH's agent is what a command left, and undoes no fence: its socket is shut there: \(names(kin.loose(of: row)))")
        end(all["command1"])
        check(await wait { names(kin.loose(of: row)).isEmpty }, "With that one gone nothing undoes the fence")
        let fresh = UUID()
        try await start(3, fresh, kept: true)
        check(names(kin.loose(of: fresh)).isEmpty && names(kin.strays(of: fresh)) == ["command3"], "Nor does anything in a chat that was kept from its first start: \(names(kin.loose(of: fresh)))")

        // One that nobody saw start may be a chat's that ever ran without the fence, and no other's.
        let pipe = try chat("sleep 1; " + forks("unseen") + "\nsleep 4", folder)
        guard let leader = pipe.leader, let pid = await number("unseen", in: folder), let unseen = ProcessTree.entry(pid) else { return check(false, "One more runs") }
        all["unseen"] = unseen
        ours.update { $0.insert(pid) }
        await over(pipe)
        for kept in [true, false] {
            let late = ProcessKin(responsible: { ours.get().contains($0) ? app : $0 }), id = UUID()
            late.start()
            defer { late.stop() }
            late.follow(leader, chat: id, folder: "/elsewhere", kept: kept)
            check(late.strays(of: id).contains { $0.entry == unseen && $0.kind == .unclear } && late.loose(of: id).contains { $0.entry == unseen } == !kept,
                  kept ? "In a chat that was always kept a program that nobody saw start undoes nothing" : "In one that ever ran without the fence it does")
        }
    }

    // MARK: The net

    /// A program that nobody saw start, and an app that asks what its last run left.
    private static func kinNet(_ root: URL) async throws {
        let folder = root.appendingPathComponent("net")
        let pipe = try chat("NAME=daemon /usr/bin/perl -MPOSIX -e 'exit if fork; setsid(); exit if fork; open STDIN, \"/dev/null\"; open STDOUT, \">/dev/null\"; open STDERR, \">/dev/null\"; exec \"/bin/sh\", \"-c\", $ENV{BODY}'; NAME=group nohup /bin/sh -c \"$BODY\" >/dev/null 2>&1 & sleep 2", folder)
        let daemon = await number("daemon", in: folder).flatMap(ProcessTree.entry), group = await number("group", in: folder).flatMap(ProcessTree.entry)
        await over(pipe)
        defer { end(daemon); end(group) }
        guard let daemon, let group, let leader = pipe.leader else { return check(false, "Both run") }
        // It is asked only now: no event was heard of either. macOS holds the app responsible for both, as in the real app.
        let ours: Set<pid_t> = [getpid(), daemon.pid, group.pid], id = UUID(), app = getpid()
        let late = ProcessKin(responsible: { ours.contains($0) ? app : $0 })
        late.start()
        defer { late.stop() }
        late.follow(leader, chat: id, folder: folder.path)
        let found = late.strays(of: id)
        check(found.contains { $0.entry == group && $0.kind == .own }, "One that nobody saw start is known by the group of the chat's program")
        check(found.contains { $0.entry == daemon && $0.kind == .unclear } && late.certain, "and a daemon by macOS's word that it is ours: whose, is not clear")
        let named = await NetStray.outside([id], kin: late, fenced: { _ in false })[id] ?? []
        check(named.contains { $0.id == NetStray.id(daemon) && $0.unclear } && named.contains { $0.id == NetStray.id(group) && !$0.unclear && $0.sharedBy == nil },
              "Both are named to the window: \(named.map(\.name))")
        // Between two of its commands a loop has none below it for a moment, on a busy Mac a longer one.
        let below = await wait { late.strays(of: id).count > 2 }
        check(named.count == 2 && below, "and not the commands below them: \(named.count)")
        check(await NetStray.outside([id], kin: late, fenced: { _ in true })[id] == [], "What a sandbox keeps off the network is not")
        await OpenChats.sweep(id, kin: late)
        check(ProcessTree.alive(daemon) && !ProcessTree.alive(group), "The switch ends the chat's own, and never what is not clear")

        // An engine that the app itself started, which went into the background before anybody looked.
        let (reserved, port) = try BenchProxy.listen()
        close(reserved)
        let engine = Process()
        engine.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        engine.arguments = ["-MSocket", "-MPOSIX", "-e", "exit if fork; setsid(); if (fork) { select(undef,undef,undef,0.3); exit } socket(S,PF_INET,SOCK_STREAM,0); setsockopt(S,SOL_SOCKET,SO_REUSEADDR,1); bind(S,sockaddr_in(\(port),INADDR_LOOPBACK)); listen(S,1); open(F,'>',\"$ENV{KIN}/engine\"); print F \"$$\\n\"; close F; sleep 120"]
        engine.environment = ["PATH": "/usr/bin:/bin", "KIN": folder.path]
        try engine.run()
        engine.waitUntilExit()
        guard let serving = await number("engine", in: folder).flatMap(ProcessTree.entry) else { return check(false, "The engine runs") }
        defer { end(serving) }
        // The one in the middle ends a moment after the engine has written its number, on a busy Mac up to 140 ms. Until then
        // the engine has a parent, and nobody would take it for one that lost it.
        check(await wait { ProcessTree.entry(serving.pid)?.parent == 1 }, "It has lost its parent")
        let theirs = ProcessKin(responsible: { ours.contains($0) || $0 == serving.pid ? app : $0 })
        theirs.start()
        defer { theirs.stop() }
        theirs.follow(leader, chat: id, folder: folder.path)
        let first = theirs.strays(of: id).first { $0.entry == serving }?.kind
        check(first == .unclear, "An engine that the app started, and that nobody saw start, is not clear until its port is known: \(String(describing: first))")
        await OpenChats.sweep(id, kin: theirs)
        check(ProcessTree.alive(serving), "and not ended for that")
        theirs.serve([port])
        check(NetSockets.listening(serving.pid) == [port], "It serves at its port: \(String(describing: NetSockets.listening(serving.pid)))")
        check(!theirs.strays(of: id).contains { $0.entry == serving }, "By that port it is no chat's")
        let page = await NetStray.outside([id], kin: theirs, fenced: { _ in false })[id] ?? []
        check(!page.contains { $0.id == NetStray.id(serving) }, "and not named: \(page.map(\.name))")
        await OpenChats.sweep(id, kin: theirs)
        check(ProcessTree.alive(serving), "and never ended")

        // Programs that only have an engine's name: one of the project's, and oMLX's tool as it starts a harness. Copies of this
        // program, which only wait.
        let me = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        for name in ["ollama", "omlx-cli"] { try fm.copyItem(at: me, to: folder.appendingPathComponent(name)) }
        let named2 = try chat("export SHELLSTAR_TEST_STANDIN=wait; nohup \"$KIN/ollama\" >/dev/null 2>&1 & echo $! > \"$KIN/one\"; SHELLSTAR_TEST_STANDIN=wait nohup \"$KIN/omlx-cli\" launch codex >/dev/null 2>&1 & echo $! > \"$KIN/two\"; sleep 2", folder)
        let names = ProcessKin(), row = UUID()
        names.start()
        defer { names.stop() }
        if let leader = named2.leader { names.follow(leader, chat: row, folder: folder.path) }
        let one = await number("one", in: folder).flatMap(ProcessTree.entry), two = await number("two", in: folder).flatMap(ProcessTree.entry)
        await over(named2)
        defer { end(one); end(two) }
        await OpenChats.sweep(row, kin: names)
        let shown = Set((await NetStray.outside([row], kin: names, fenced: { _ in false })[row] ?? []).map(\.id))
        check([one, two].allSatisfy { entry in entry.map { ProcessTree.alive($0) && shown.contains(NetStray.id($0)) } ?? false },
              "A program called ollama that serves at no engine's port, and omlx-cli launch, are named to the window, and the switch leaves them")

        // Without macOS's word nothing breaks, and the app says that it is not sure.
        let blind = ProcessKin(responsible: { _ in nil })
        blind.start()
        defer { blind.stop() }
        blind.follow(leader, chat: id, folder: folder.path)
        check(!blind.certain && !blind.strays(of: id).contains { $0.entry == daemon }, "Where macOS does not say whose a program is, the app knows that it may miss one")

        // The app's next run, and a chat in the same folder.
        let kept = [ProcessLeft(pid: daemon.pid, started: daemon.started, folder: folder.path), ProcessLeft(pid: getpid(), started: 1, folder: folder.path)]
        let store = Store(root.appendingPathComponent("store"))
        try store.record(leftRunning: kept)
        let mode = (try? fm.attributesOfItem(atPath: store.file(Store.leftRunning).path))?[.posixPermissions] as? Int
        check(store.leftRunning() == kept && mode.map { $0 & 0o077 == 0 || umask0() } == true, "What ran on is kept for the app's next run")
        let next = ProcessKin(responsible: { $0 })
        next.start(before: store.leftRunning())
        defer { next.stop() }
        let new = try chat("sleep 3", folder), other = try chat("sleep 3", root.appendingPathComponent("elsewhere")), here = UUID(), there = UUID()
        if let one = new.leader, let two = other.leader {
            next.follow(one, chat: here, folder: folder.path)
            next.follow(two, chat: there, folder: root.appendingPathComponent("elsewhere").path)
        }
        let told = Shared<[ProcessLeft]>([]), teller = ProcessKin(responsible: { $0 })
        teller.start(tell: { told.set($0) })
        defer { teller.stop() }
        if let one = new.leader { teller.follow(one, chat: UUID(), folder: folder.path) }
        teller.report()
        let young = told.get()
        teller.report(all: true)
        check(young.isEmpty && told.get().contains { $0.pid == new.pid && $0.folder == folder.path }, "As the app quits it tells of all its chats' programs, and before that of those that stay")
        check(next.strays(of: here).map(\.entry) == [daemon] && next.strays(of: here).allSatisfy { $0.kind == .unclear } && next.strays(of: there).isEmpty,
              "It is named again in the chats of its folder, as not clear, and one whose number is another's by now is not")
        await new.stop(grace: .milliseconds(200))
        await other.stop(grace: .milliseconds(200))
        try store.record(leftRunning: [])
        check(store.leftRunning().isEmpty && !fm.fileExists(atPath: store.file(Store.leftRunning).path), "With nothing left the record goes")
    }
    // MARK: Engines

    /// An engine is nobody's to end from its first moment, also when it serves at no port yet: Ollama as it is started, and a
    /// server that loads its model for minutes.
    private static func kinEngines(_ root: URL) async throws {
        let folder = root.appendingPathComponent("engines"), me = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Copies of this program. `models` stands for an Ollama whose file has another name. In a full run this program itself
        // has a name for each group, and macOS calls it by any of them.
        for name in ["ollama", "models", "llama-server"] { try fm.copyItem(at: me, to: folder.appendingPathComponent(name)) }
        /// The helper's `--run ollama start`, which waits for the answer, and the engine with a process that has the model.
        func starts(_ file: String, as name: String, waits: Int) -> [String: String] { Self.starts(folder.appendingPathComponent(file), as: name, waits: waits, me) }
        func both(_ name: String) async -> [ProcessEntry] {
            let one = await number(name, in: folder).flatMap(ProcessTree.entry), two = await number(name + "-model", in: folder).flatMap(ProcessTree.entry)
            return [one, two].compactMap { $0 }
        }

        // The launcher in a chat starts Ollama, and the chat ends before that has answered.
        for file in ["ollama", "models"] {
            let name = "starting-" + file, kin = ProcessKin(), id = UUID()
            kin.start()
            defer { kin.stop() }
            let pipe = try chat("\"$ME\" --run ollama start; sleep 60", folder, starts(file, as: name, waits: 60))
            guard let leader = pipe.leader else { return check(false, "The launcher runs") }
            kin.follow(leader, chat: id, folder: folder.path)
            let engine = await both(name)
            defer { engine.forEach { end($0) } }
            check(engine.count == 2 && ProcessTree.members(of: leader.pid, in: ProcessTree.table()).contains(engine[0]), "\(file): it is below the chat while the launcher waits for it")
            await ProcessTree.end(ProcessTree.targets(for: leader), grace: .milliseconds(400))
            await over(pipe)
            check(!ProcessTree.alive(leader), "\(file): The chat has ended")
            check(ProcessTree.alive(engine[0]), "\(file): The chat's end, and a switch, leave the engine that its launcher has just started")
            check(ProcessTree.alive(engine[1]), "\(file): with the process that has its model")
            await OpenChats.sweep(id, kin: kin)
            let kinds = Dictionary(kin.strays(of: id).map { ($0.entry, $0.kind) }) { one, _ in one }
            check(engine.allSatisfy(ProcessTree.alive) && engine.allSatisfy { kinds[$0] == .person }, "\(file): and so does what looks for what the chat left: \(engine.map { String(describing: kinds[$0]) })")
            let named = await NetStray.outside([id], kin: kin, fenced: { _ in false })[id] ?? []
            check(named.map(\.id) == engine.prefix(1).map(NetStray.id) && named.allSatisfy { !$0.alone }, "\(file): It is named while it serves at no engine's port, and Stop All leaves it")
            await ProcessTree.end(ProcessTree.Targets(leftovers: Array(engine.prefix(1))), grace: .milliseconds(400), engines: true)
            check(!engine.contains(where: ProcessTree.alive), "\(file): Only the person's own Stop ends it")
        }

        // It has answered, and the chat goes on and ends by itself: the process with its model is not the chat's either.
        let after = ProcessKin(), one = UUID()
        after.start()
        defer { after.stop() }
        let pipe = try chat("\"$ME\" --run ollama start; sleep 1", folder, starts("ollama", as: "answered", waits: 2))
        if let leader = pipe.leader { after.follow(leader, chat: one, folder: folder.path) }
        let engine = await both("answered")
        defer { engine.forEach { end($0) } }
        await over(pipe)
        await OpenChats.sweep(one, kin: after)
        check(engine.count == 2 && engine.allSatisfy(ProcessTree.alive), "The switch leaves the process that Ollama has its model in")

        // A server for models that an agent put into the background, before it listens; and one whose port can't be read.
        let blind = Shared(false), servers = ProcessKin(ports: { blind.get() ? nil : NetSockets.listening($0) }), two = UUID()
        servers.start()
        defer { servers.stop() }
        servers.serve([1])
        let started = try chat("SHELLSTAR_TEST_STANDIN=wait nohup \"$KIN/llama-server\" -m model.gguf >/dev/null 2>&1 & echo $! > \"$KIN/loading\"; NAME=server nohup /bin/sh -c \"$BODY\" >/dev/null 2>&1 & sleep 2", folder)
        if let leader = started.leader { servers.follow(leader, chat: two, folder: folder.path) }
        let loading = await number("loading", in: folder).flatMap(ProcessTree.entry), server = await number("server", in: folder).flatMap(ProcessTree.entry)
        defer { end(loading); end(server) }
        await over(started)
        blind.set(true)
        await OpenChats.sweep(two, kin: servers)
        let unread = Set((await NetStray.outside([two], kin: servers, fenced: { _ in false })[two] ?? []).map(\.id))
        check(server.map { ProcessTree.alive($0) && unread.contains(NetStray.id($0)) } == true, "While macOS doesn't say where a server listens, it may be an engine: it is named, and not ended")
        blind.set(false)
        await OpenChats.sweep(two, kin: servers)
        check(server.map(ProcessTree.alive) == false, "Once it does, the chat's own server ends as before")
        check(loading.map(ProcessTree.alive) == true && servers.strays(of: two).contains { $0.entry == loading && $0.kind == .person }, "A llama-server that still loads its model is named and left")

        // Started from the window: it is no chat's while the helper waits, nor after it, nor when nobody saw it start.
        let own = ProcessKin(), three = UUID(), helper = Process()
        own.start()
        defer { own.stop() }
        helper.executableURL = me
        helper.arguments = ["--run", "ollama", "start"]
        helper.environment = ["PATH": "/usr/bin:/bin", "KIN": folder.path].merging(starts("ollama", as: "window", waits: 3)) { $1 }
        let idle = try chat("sleep 30", folder)
        if let leader = idle.leader { own.follow(leader, chat: three, folder: folder.path) }
        try helper.run()
        let window = await both("window")
        defer { window.forEach { end($0) } }
        let waiting = own.strays(of: three)
        await OpenChats.sweep(three, kin: own)
        helper.waitUntilExit()
        await OpenChats.sweep(three, kin: own)
        check(window.count == 2 && waiting.isEmpty && own.strays(of: three).isEmpty && window.allSatisfy(ProcessTree.alive), "Ollama started from the window is no chat's from its first moment: it is neither named nor ended")
        let app = getpid(), numbers = Set(window.map(\.pid) + [app]), late = ProcessKin(responsible: { numbers.contains($0) ? app : $0 })
        late.start()
        defer { late.stop() }
        if let leader = idle.leader { late.follow(leader, chat: three, folder: folder.path) }
        await OpenChats.sweep(three, kin: late)
        check(!late.strays(of: three).contains { window.contains($0.entry) } && window.allSatisfy(ProcessTree.alive), "nor when nobody saw it start, before it has a port")
        await idle.stop(grace: .milliseconds(200))
    }

    /// What the stand-in for the helper's `--run ollama start` is given, for an engine with a process that has the model.
    private static func starts(_ engine: URL, as name: String, waits: Int, _ me: URL) -> [String: String] {
        ["SHELLSTAR_TEST_STANDIN": "engine", "SHELLSTAR_TEST_ENGINE": engine.path, "SHELLSTAR_TEST_WAIT": String(waits), "NAME": name,
         "SHELLSTAR_TEST_THEN": "echo $$ > \"$KIN/$NAME-model\"; " + loop, "ME": me.path]
    }

    /// In doubt nothing is ended: a fork that nobody heard of, and a program that macOS says nothing of just then.
    private static func kinDoubt(_ root: URL) async throws {
        let all = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        check(ProcessTree.read(all, room: -300).contains { $0.pid == getpid() }, "More programs that start than there was room for are no empty list: a chat would have none, and nothing of it would be ended")
        let folder = root.appendingPathComponent("doubt"), me = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["models", "server"] { try fm.copyItem(at: me, to: folder.appendingPathComponent(name)) }
        func both(_ name: String) async -> [ProcessEntry] {
            let one = await number(name, in: folder).flatMap(ProcessTree.entry), two = await number(name + "-model", in: folder).flatMap(ProcessTree.entry)
            return [one, two].compactMap { $0 }
        }

        // Every fork is lost. What is left is found by the chat's mark, which its launcher passes on to the engine as well.
        let mark = "HTTPS_PROXY=http://127.0.0.1:1/" + UUID().uuidString, kin = ProcessKin(), id = UUID()
        kin.start()
        defer { kin.stop() }
        kin.deafen()
        let own = "SHELLSTAR_TEST_STANDIN=wait /usr/bin/perl -MPOSIX -e 'exit if fork; setsid(); open(F,\">\",\"$ENV{KIN}/server-number\"); print F \"$$\\n\"; close F; exec \"$ENV{KIN}/server\"'"
        let pipe = try chat("sleep 0.5; \(own); \"$ME\" --run ollama start; sleep 60", folder,
                            starts(folder.appendingPathComponent("models"), as: "unheard", waits: 60, me).merging(["HTTPS_PROXY": String(mark.dropFirst(12))]) { $1 })
        guard let leader = pipe.leader else { return check(false, "The launcher runs") }
        kin.follow(leader, chat: id, folder: folder.path, mark: mark)
        let engine = await both("unheard"), server = await number("server-number", in: folder).flatMap(ProcessTree.entry)
        defer { engine.forEach { end($0) }; end(server) }
        await ProcessTree.end(ProcessTree.targets(for: leader), grace: .milliseconds(400))
        await over(pipe)
        check(engine.count == 2 && server.map(ProcessTree.alive) == true && !(engine.map(\.pid) + [server?.pid ?? 0]).contains(where: kin.saw), "Nobody has heard of the engine's fork, nor of the server's")
        let kinds = Dictionary(kin.strays(of: id).map { ($0.entry, $0.kind) }) { one, _ in one }
        await OpenChats.sweep(id, kin: kin)
        check(engine.allSatisfy(ProcessTree.alive), "With every fork lost the switch still leaves the engine and its model")
        check(kinds[engine[0]] == .person, "It is found by the chat's mark, and known for an engine by its own: \(String(describing: kinds[engine[0]]))")
        check(server.map(ProcessTree.alive) == false, "and the chat's own server goes, though nobody heard of its start either")

        // macOS says nothing of the launcher's helper just then, and next nothing of the engine either.
        for quiet in ["helper", "both"] {
            let pipe = try chat("\"$ME\" --run ollama start; sleep 60", folder, starts(folder.appendingPathComponent("models"), as: quiet, waits: 60, me))
            guard let leader = pipe.leader else { return check(false, "The launcher runs") }
            let engine = await both(quiet)
            defer { engine.forEach { end($0) } }
            guard engine.count == 2, let helper = ProcessTree.entry(engine[0].pid)?.parent, helper > 1 else { return check(false, "\(quiet): it is started") }
            ProcessTree.silent.withLock { $0 = quiet == "both" ? [helper, engine[0].pid] : [helper] }
            await ProcessTree.end(ProcessTree.targets(for: leader), grace: .milliseconds(400))
            ProcessTree.silent.withLock { $0 = [] }
            await over(pipe)
            check(!ProcessTree.alive(leader), "\(quiet): The chat has ended")
            check(engine.allSatisfy(ProcessTree.alive), "\(quiet): What macOS says nothing of may be an engine: the chat's end leaves it")
        }

        // macOS calls the helper by another name of its file, as it does for one that has several.
        let other = me.deletingLastPathComponent().appendingPathComponent("other-name-\(getpid())")
        try fm.linkItem(at: me, to: other)
        defer { try? fm.removeItem(at: other) }
        let named = try chat("\"$ME\" --run ollama start; sleep 60", folder, starts(folder.appendingPathComponent("models"), as: "named", waits: 60, me))
        guard let first = named.leader else { return check(false, "The launcher runs") }
        let two = await both("named")
        defer { two.forEach { end($0) } }
        guard two.count == 2, let helper = ProcessTree.entry(two[0].pid)?.parent else { return check(false, "named: it is started") }
        _ = fm.fileExists(atPath: other.path)
        let called = ProcessTree.executable(of: helper).map { ($0 as NSString).lastPathComponent }
        await ProcessTree.end(ProcessTree.targets(for: first), grace: .milliseconds(400))
        await over(named)
        check(called != nil && !ProcessTree.alive(first) && two.allSatisfy(ProcessTree.alive), "Whatever macOS calls the helper, here \(called ?? "nothing"), the engine it has started stays")
    }

    /// One that is stopped takes nothing of the next one's: each of the checks above has its own, one after the other.
    /// What a turn leaves at work, by name: what goes on without the chat's program, but no server and nothing from before the turn.
    private static func kinLeaves(_ root: URL) async throws {
        let ours = Shared<Set<pid_t>>([getpid()]), app = getpid()
        let folder = root.appendingPathComponent("leaves"), kin = ProcessKin(responsible: { ours.get().contains($0) ? app : $0 }), id = UUID()
        kin.start()
        defer { kin.stop() }
        // The server as a dev server is one: started by another program that waits for it, and with a helper beside it.
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = { (name: String) in "open F, \">$ENV{KIN}/\(name)\"; print F \"$$\\n\"; close F;" }
        try "use IO::Socket::INET; my $s = IO::Socket::INET->new(Listen => 1, LocalAddr => \"127.0.0.1\"); if (!fork) { \(note("helps")) exec \"/usr/bin/tail\", \"-f\", \"/dev/null\" } \(note("serves")) sleep 100;\n"
            .write(to: folder.appendingPathComponent("serve.pl"), atomically: false, encoding: .utf8)
        try "\(note("launches")) system \"/usr/bin/perl\", \"$ENV{KIN}/serve.pl\";\n".write(to: folder.appendingPathComponent("launch.pl"), atomically: false, encoding: .utf8)
        let began = Date()
        let pipe = try chat("sleep 0.3; NAME=writes nohup /bin/sh -c '\("echo $$ > \"$KIN/$NAME\"; " + loop)' >/dev/null 2>&1 &\nnohup /usr/bin/perl \"$KIN/launch.pl\" >/dev/null 2>&1 &\nsleep 2", folder)
        guard let leader = pipe.leader else { return check(false, "The program is listed") }
        kin.follow(leader, chat: id, folder: folder.path, mark: "KIN=leaves")
        var started: [ProcessEntry] = []
        for name in ["writes", "launches", "serves", "helps"] { if let pid = await number(name, in: folder), let entry = ProcessTree.entry(pid) { started.append(entry) } }
        await over(pipe)
        defer { started.forEach(end) }
        check(started.count == 4, "All of them run: \(started.count)")
        ours.update { $0.formUnion(started.map(\.pid)) }
        // The loop goes by the command it is at, or by its shell's name between two of them. Never by both.
        var all = Set<String>(), most = 0
        for _ in 0 ..< 200 {
            let names = LeftAtWork.names(chat: id, leader: leader, tool: "claude", since: began.addingTimeInterval(-1), kin: kin)
            (all, most) = (all.union(names), max(most, names.count))
        }
        check(most == 1 && all.contains("sleep") && all.isSubset(of: ["sleep", "sh", "bash"]), "What a turn left at work is named, and a server that waits for calls isn't, nor what started it or helps it: \(all.sorted()), \(most) at once")
        let twice = started + started.reversed()
        check(LeftAtWork.once(twice) == started, "Each is looked at once, though it is in two lists: \(LeftAtWork.once(twice).count)")
        check(LeftAtWork.names(chat: id, leader: leader, tool: "claude", since: Date(), kin: kin).isEmpty, "Nor is what runs since before the turn")
        started.forEach(end)
        check(await wait { LeftAtWork.names(chat: id, leader: leader, tool: "claude", since: began.addingTimeInterval(-1), kin: kin).isEmpty }, "Nor one that has ended")
    }

    private static func kinNext() async throws {
        func run(_ path: String, _ words: [String]) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = words
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            return process
        }
        var missed = 0
        for _ in 0 ..< 60 {
            let last = ProcessKin(), next = ProcessKin(), id = UUID()
            last.start()
            // A build and a few looks, so that the last one's thread is told of forks and has to wait as it is stopped.
            let build = try run("/bin/sh", ["-c", "i=0; while [ $i -lt 60 ]; do /usr/bin/true; i=$((i+1)); done"])
            if let entry = ProcessTree.entry(build.processIdentifier) { last.follow(entry, chat: id, folder: "/", mark: "KIN=next") }
            let looks = Task.detached { for _ in 0 ..< 4 { _ = last.strays(of: id) } }
            try await Task.sleep(for: .milliseconds(Int.random(in: 5 ... 30)))
            last.stop()
            next.start()
            let one = try run("/bin/sleep", ["20"])
            if await !wait(.seconds(20), { next.saw(one.processIdentifier) }) { missed += 1 }
            next.stop()
            one.terminate()
            one.waitUntilExit()
            build.waitUntilExit()
            await looks.value
        }
        check(missed == 0, "What starts after one was stopped is seen by the next: \(missed) of 60 were not")
    }

    private static func umask0() -> Bool {
        let mask = umask(0o077)
        umask(mask)
        return mask != 0o077
    }

    // MARK: The switch

    /// A chat in its terminal, as the window has it: what it left in the background goes as the chat is stopped for a switch.
    @MainActor private static func kinSwitch(_ root: URL) async throws {
        let folder = root.appendingPathComponent("switch")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        ProcessKin.shared.start()
        defer { ProcessKin.shared.stop() }
        let body = "echo $$ > \"$KIN/$NAME\"; " + loop
        let values = ["PATH": "/usr/bin:/bin", "HOME": folder.path, "KIN": folder.path, "BODY": body]
        let launch = ChatLaunch(executable: "/bin/sh", arguments: ["-c", escapes().map(\.line).joined(separator: "\n") + "\nsleep 60"], environment: ChatEnvironment.list(values),
                                directory: folder.path, start: folder.path)
        let chat = OpenChat(launch, mode: .new, model: large, tool: Harness.standard, font: .systemFont(ofSize: 12), theme: .light)
        chat.begin()
        var started: [ProcessEntry] = []
        for one in escapes() { if let entry = await number(one.name, in: folder).flatMap(ProcessTree.entry) { started.append(entry) } }
        defer { for entry in started { end(entry) } }
        check(started.count == escapes().count && chat.process != nil, "The chat runs, with \(started.count) programs in the background")
        // The real responsible process is the checks' own starter's, so what nobody saw start is not known here.
        let shell = chat.process, tree = Set(shell.map { ProcessTree.members(of: $0.pid, in: ProcessTree.table()) } ?? [])
        let known = started.filter { entry in tree.contains(entry) || ProcessKin.shared.strays(of: chat.id).contains { $0.entry == entry && $0.kind == .own } }
        await OpenChats().halt(chat)
        check(await wait { known.allSatisfy { !ProcessTree.alive($0) } } && known.count >= 3 && !chat.running,
              "Block Internet stops the chat and what it left in the background: \(known.count) of \(started.count) were seen as they started")
        check(chat.over && chat.stop == nil && !chat.stopped && SidebarMood.of(chat) == .ended && !chat.attention,
              "Its row has no red sign: the app stopped it, and no failure did (\(chat.phase), \(SidebarMood.of(chat)))")
        // What the row said before the app kept its own stops apart.
        chat.halted = false
        check(SidebarMood.of(chat) == .stopped, "Had a signal ended it from elsewhere, the row would say so")
    }

    // MARK: What it costs

    /// A chat that starts thousands of programs.
    private static func kinBuild(_ root: URL) async throws {
        let folder = root.appendingPathComponent("build"), kin = ProcessKin(), id = UUID(), count = 2000
        kin.start()
        defer { kin.stop() }
        func spent() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let clock = ContinuousClock(), began = clock.now, before = spent()
        let pipe = try chat("/usr/bin/seq \(count) | /usr/bin/xargs -P 8 -n 1 /usr/bin/true; NAME=last nohup /bin/sh -c \"$BODY\" >/dev/null 2>&1 & wait; sleep 0.5", folder)
        if let leader = pipe.leader { kin.follow(leader, chat: id, folder: folder.path) }
        let last = await number("last", in: folder).flatMap(ProcessTree.entry)
        let took = (clock.now - began) / .seconds(1), used = spent() - before
        defer { end(last) }
        check(used / took < 0.5, "Following a build of \(count) programs, \(Int(Double(count) / took)) a second, takes \(Int(used / took * 100))% of one processor")
        check(last.map { one in kin.strays(of: id).contains { $0.entry == one } || pipe.leader.map { ProcessTree.members(of: $0.pid, in: ProcessTree.table()).contains(one) } == true } == true,
              "and what it leaves running is known")
        end(last)
        await pipe.stop(grace: .milliseconds(300))
    }
}
