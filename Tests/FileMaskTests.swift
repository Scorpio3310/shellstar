import Foundation

// Who may read what is made: files, folders and programs that a started program makes in the person's folders, by every way
// the app starts one, and the app's own files and folders. No harness runs: the program is a line for /bin/sh.

extension Tests {
    static func fileMask(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("file-mask"), project = root.appendingPathComponent("project"), house = root.appendingPathComponent("house")
        for folder in [project, house] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        func mode(_ path: String) -> String {
            var info = stat()
            return lstat(path, &info) == 0 ? String(info.st_mode & 0o777, radix: 8) : "none"
        }
        // As the app and its helper begin, where Terminal's programs have the mask 022.
        let before = umask(0o022)
        FileMask.begin()
        defer { FileMask.end(before) }
        let plain = ["PATH": "/usr/bin:/bin", "HOME": house.path, "TMPDIR": root.path + "/"]

        // MARK: What a started program makes

        func script(_ name: String, in folder: URL) -> String {
            "cd '\(folder.path)' && umask > 'mask-\(name)' && echo x > 'file-\(name)' && mkdir 'folder-\(name)' && echo '#!/bin/sh' > 'run-\(name)' && chmod +x 'run-\(name)'"
        }
        func made(_ name: String, in folder: URL, _ way: String) {
            let found = ["file-", "folder-", "run-"].map { mode(folder.appendingPathComponent($0 + name).path) }
            let mask = (try? String(contentsOf: folder.appendingPathComponent("mask-" + name), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "none"
            check(found == ["644", "755", "755"] && Int(mask, radix: 8) == 0o022, "\(way): a file, a folder and a program it makes are the person's as from Terminal: \(found) \(mask)")
        }
        let shell = ChatShell(path: "/bin/sh", flags: [])

        // What each of them did before, as the mask is inherited.
        let inherits = Process()
        inherits.executableURL = URL(fileURLWithPath: "/bin/sh")
        inherits.arguments = ["-c", script("inherits", in: project)]
        inherits.environment = plain
        try inherits.run()
        inherits.waitUntilExit()
        let inherited = ["file-", "folder-", "run-"].map { mode(project.appendingPathComponent($0 + "inherits").path) }
        check(inherited == ["600", "700", "700"], "A program that is started without more makes its files for this account alone: \(inherited)")

        // The Chat view's program, and its words as they were given.
        let odd = ["one", "two words", "", "*", "$HOME `x` 'q' \"d\" \\", "č\nline"]
        let pipe = try ChatPipe.start(["/bin/sh", "-c", script("pipe", in: project) + "; printf '%s|' \"$@\"; echo; echo \"$A $$\"", "sh"] + odd,
                                      environment: ChatEnvironment.list(plain.merging(["A": "a 'b' \"c\" $d"]) { $1 }), directory: house.path)
        var said = "", status: Int32 = -1
        for await output in pipe.output {
            if case .line(let line) = output { said += String(decoding: line, as: UTF8.self) + "\n" }
            if case .ended(let code) = output { status = code }
        }
        made("pipe", in: project, "A chat in the Chat view")
        check(status == 0 && said == odd.joined(separator: "|") + "|\na 'b' \"c\" $d \(pipe.pid)\n",
              "and it is the program that was asked for, with its words, its variables and the process the app knows: \(said)")
        check((try? ChatPipe.start(["/nowhere/program"], environment: [], directory: "/")) == nil, "One that is not there still fails to start")

        // A chat in its terminal.
        let launch = ChatLaunch(executable: "/bin/sh", arguments: ["-c", script("terminal", in: project)], environment: ChatEnvironment.list(plain),
                                directory: project.path, start: house.path)
        let ran: Bool = await terminalRun(launch)
        check(ran, "A chat's terminal program ends")
        made("terminal", in: project, "A chat in its terminal")

        // The project's check.
        let checked = await CheckRunner(shell: ChatShell(path: "/bin/zsh", flags: []), environment: plain.merging(["ZDOTDIR": house.path]) { $1 },
                                        lanes: CheckLanes(), limit: { _ in .seconds(60) }, keeps: 1 << 16, floods: 1 << 20)
            .run(ProjectCheck(command: script("check", in: project)), folder: project.path)
        check(checked.state == .passed, "The project's check passes: \(checked.state)")
        made("check", in: project, "The project's check")

        // What the account's shell is asked for a harness.
        _ = await Harness.version(["/bin/sh", "-c", script("survey", in: project)], environment: plain)
        made("survey", in: project, "The shell that is asked for a harness's version")

        // The helper, which becomes the harness on another engine and has the app's mask itself until then.
        let become = Process(), command = FileMask.handing([URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path, "/bin/sh", "-c", script("helper", in: project)])
        become.executableURL = URL(fileURLWithPath: command[0])
        become.arguments = Array(command.dropFirst())
        become.environment = plain.merging(["SHELLSTAR_TEST_STANDIN": "become"]) { $1 }
        try become.run()
        become.waitUntilExit()
        made("helper", in: project, "The harness that the helper becomes")

        // git, and a hook of the repository's that a commit runs.
        if let git = Git.tool() {
            let work = GitWork(tool: git, shell: shell, environment: plain.merging(["GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]) { $1 })
            let shop = root.appendingPathComponent("shop")
            try fm.createDirectory(at: shop, withIntermediateDirectories: true)
            func run(_ words: String...) async -> Bool { await work.run(["-C", shop.path, "-c", "user.name=A", "-c", "user.email=a@example.com"] + words, fenced: nil).ok }
            try "a\n".write(to: shop.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
            guard await run("init", "-q", "-b", "trunk") else { return check(false, "git init") }
            let hook = shop.appendingPathComponent(".git/hooks/pre-commit")
            try fm.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ("#!/bin/sh\n" + script("hook", in: project) + "\n").write(to: hook, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
            guard await run("add", "."), await run("commit", "-qm", "one") else { return check(false, "git commit") }
            made("hook", in: project, "A repository's hook")
            let index = mode(shop.path + "/.git/index"), objects = mode(shop.path + "/.git/logs")
            check(index == "644" && objects == "755", "git's own files are as git makes them: \(index) \(objects)")
            let plan = try Git.plan(for: shop.path, branch: "side")
            let failed = await Git.addWorktree(plan, tool: git, shell: shell, environment: work.environment)
            check(failed == nil && mode(plan.folder) == "755" && mode(plan.folder + "/a.txt") == "644",
                  "A new worktree's folder and files are the person's as from Terminal: \(failed ?? "made") \(mode(plan.folder)) \(mode(plan.folder + "/a.txt"))")
        }

        // MARK: What the app writes in the person's folders

        let agents = project.appendingPathComponent("AGENTS.md"), kept = project.appendingPathComponent("CLAUDE.md")
        try "old".write(to: kept, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: kept.path)
        for file in [agents, kept] { try ProjectInstructions.write("Use tabs.\n", to: file.path) }
        check(mode(agents.path) == "644" && mode(kept.path) == "640", "New instructions are a file as any other of the project, and one that was there keeps its permissions")
        try FileMask.makeFolder(project.appendingPathComponent("a/b"))
        check(mode(project.path + "/a") == "755" && mode(project.path + "/a/b") == "755", "So are the folders on the way to a file that is put back")

        // MARK: The app's own

        let own = root.appendingPathComponent("settings"), store = Store(own)
        try store.record(project.path, time: 1_700_000_000, limit: 15)
        try store.assign(project.path, engine: .ollama)
        let files = try fm.contentsOfDirectory(atPath: own.path)
        check(!files.isEmpty && mode(own.path) == "700" && files.allSatisfy { mode(own.path + "/" + $0) == "600" },
              "The app's settings are for this account alone: \(files.map { $0 + " " + mode(own.path + "/" + $0) })")
        // Also while programs are being started, on other threads.
        let many = root.appendingPathComponent("many")
        try fm.createDirectory(at: many, withIntermediateDirectories: true)
        let done = Shared(false)
        let starts = Task.detached {
            for _ in 0 ..< 40 { _ = await Harness.version(["/bin/sh", "-c", ":"], environment: plain) }
            done.set(true)
        }
        var count = 0
        while count < 200 || count < 20_000 && !done.get() {
            fm.createFile(atPath: many.path + "/\(count)", contents: nil)
            count += 1
        }
        await starts.value
        check((0 ..< count).allSatisfy { mode(many.path + "/\($0)") == "600" }, "and so is each of \(count) files that it writes while programs are started")

        // Its folders, one made by hand or by something that didn't look, with what a harness writes in it.
        let home = root.appendingPathComponent("home"), places = FileMask.folders(home: home)
        let digest = home.appendingPathComponent("Library/Caches/Shellstar/Fence/0123456789ab"), loose = home.appendingPathComponent("Library/Application Support/Shellstar/Chats")
        for folder in places + [digest, loose.appendingPathComponent("Today")] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let elsewhere = root.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: places[0].appendingPathComponent("link"), withDestinationURL: elsewhere)
        for folder in places + [digest.deletingLastPathComponent(), digest, loose, loose.appendingPathComponent("Today"), elsewhere] {
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        FileMask.close(places)
        let modes = (places + [digest.deletingLastPathComponent(), digest, loose]).map { mode($0.path) }
        check(modes == Array(repeating: "700", count: 7), "Each of the app's folders is closed to other accounts as the app begins, also one that was open: \(modes)")
        check(mode(loose.path + "/Today") == "755" && mode(elsewhere.path) == "755", "but not the person's own folder in Chats, or where a link leads")
        _ = await Harness.version(["/bin/sh", "-c", script("database", in: digest)], environment: plain)
        check(mode(digest.path + "/file-database") == "644" && mode(digest.path) == "700", "What a harness then writes there, with the usual mask, is behind that folder")
        let all = FileMask.folders().map(\.path)
        check(all.contains { Fence.cacheRoot.path.hasPrefix($0 + "/") } && all.allSatisfy { $0.hasSuffix("/Shellstar") || $0.hasSuffix("/shellstar") },
              "A kept chat's conversations are in one of those: \(Fence.cacheRoot.path)")
    }

    @MainActor private static func terminalRun(_ launch: ChatLaunch) async -> Bool {
        let chat = OpenChat(launch, mode: .new, model: large, tool: Harness.standard, font: .systemFont(ofSize: 12), theme: .light)
        chat.begin()
        return await until { !chat.running }
    }
}
