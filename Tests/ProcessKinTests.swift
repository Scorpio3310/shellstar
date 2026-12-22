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
        try await kinNet(root)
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
        check(named.count == 2 && late.strays(of: id).count > 2, "and not the commands below them")
        check(await NetStray.outside([id], kin: late, fenced: { _ in true })[id] == [], "What a sandbox keeps off the network is not")
        await OpenChats.sweep(id, kin: late)
        check(ProcessTree.alive(daemon) && !ProcessTree.alive(group), "The switch ends the chat's own, and never what is not clear")

        // An engine that the app itself started, which went into the background before anybody looked.
        let (reserved, port) = try BenchProxy.listen()
        close(reserved)
        let engine = Process()
        engine.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        engine.arguments = ["-MSocket", "-MPOSIX", "-e", "exit if fork; setsid(); exit if fork; socket(S,PF_INET,SOCK_STREAM,0); setsockopt(S,SOL_SOCKET,SO_REUSEADDR,1); bind(S,sockaddr_in(\(port),INADDR_LOOPBACK)); listen(S,1); open(F,'>',\"$ENV{KIN}/engine\"); print F \"$$\\n\"; close F; sleep 120"]
        engine.environment = ["PATH": "/usr/bin:/bin", "KIN": folder.path]
        try engine.run()
        engine.waitUntilExit()
        guard let serving = await number("engine", in: folder).flatMap(ProcessTree.entry) else { return check(false, "The engine runs") }
        defer { end(serving) }
        let theirs = ProcessKin(responsible: { ours.contains($0) || $0 == serving.pid ? app : $0 })
        theirs.start()
        defer { theirs.stop() }
        theirs.follow(leader, chat: id, folder: folder.path)
        let mistaken = theirs.strays(of: id).contains { $0.entry == serving }
        theirs.serve([port])
        let page = await NetStray.outside([id], kin: theirs, fenced: { _ in false })[id] ?? []
        await OpenChats.sweep(id, kin: theirs)
        check(mistaken && !theirs.strays(of: id).contains { $0.entry == serving } && !page.contains { $0.id == NetStray.id(serving) } && ProcessTree.alive(serving),
              "An engine that the app started is no chat's, is not named and is never ended, by the port it serves at")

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
