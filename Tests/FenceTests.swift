import Foundation

// Keep to This Folder. The profile is built by `Fence`, then tried the way the launcher will use it: around a real
// shell on this Mac, in throwaway folders under the scratch folder, never against the real home or a real repository.
// A fence that is said to hold and doesn't is the worst thing here, so the checks break it from the inside — at least
// thirty ways an attacker who owns the commands would take — and every one that got through is named in the report.
// No harness runs: the toolchain checks (node, npm, pip, swiftc, clang, brew) are the VM's, where the real tools are.
extension Tests {
    static func fence(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("fence")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fencePieces()                       // the profile's shape and the pieces that need no sandbox
        try await fenceProfileHolds(root)       // the 46-style battery against the real profile
        try await fenceEscapes(root)            // at least thirty break-out attempts, each a check
        try await fenceWorktree(root)           // a linked worktree: commits work, redirects and hooks do not
        try await fenceFeature9(root)           // the app's own data folder, both directions
        try fenceStore(root)                    // project-fence.json, and the fail-safe reading of a file it can't read
        try await fenceProofs(root)             // the two proofs: the trial, and the check on the running process
    }

    // MARK: The store

    static func fenceStore(_ root: URL) throws {
        let store = Store(root.appendingPathComponent("store"))
        check(store.fence(for: "/Users/a/proj").on == false, "A folder with no entry is Off")
        try store.setFence("/Users/a/proj", Fence.Setting(.keepUnasked, also: ["/Users/a/lib"]))
        let read = store.fence(for: "/Users/a/proj")
        check(read.on && read.unasked && read.also == ["/Users/a/lib"] && read.choice == .keepUnasked,
              "On, without asking, with an added folder, is stored and read back")
        try store.setFence("/Users/a/proj", Fence.Setting(.off))
        check(store.fence(for: "/Users/a/proj").on == false, "Off removes the entry")
        check(Fence.Setting(on: false, unasked: true).unasked == false, "Not asking is only ever true with on")
        // A file that cannot be read keeps every chat on and asking, and is set aside, not trusted or overwritten.
        try store.setFence("/Users/a/other", Fence.Setting(.keep))
        try Data("{ this is not json".utf8).write(to: store.file(Store.fence), options: .atomic)
        check(store.fence(for: "/Users/a/proj") == .fallback, "A file that cannot be read counts as on, asking")
        try store.setFence("/Users/a/proj", Fence.Setting(.keep))
        let damaged = (try? fm.contentsOfDirectory(atPath: store.file(Store.fence).deletingLastPathComponent().path)) ?? []
        check(damaged.contains { $0.hasPrefix("project-fence.damaged-") }, "The file it could not read is set aside, and a fresh one takes its place")
    }

    // MARK: The profile's shape, awkward paths, the home folder, availability, the answers, refusals

    static func fencePieces() throws {
        let plan = FencePlan(project: "/Users/a/proj", cache: "/Users/a/Library/Caches/Shellstar/Fence/x", tag: "chat-7",
                             harness: "claude", home: "/Users/a", account: "/Users/a", temporary: "/private/var/folders/x/T",
                             path: ["/Users/a/.local/bin"])
        let p = try Fence.profile(plan)
        // The order of the rules is the thing. The last that matches wins, so each line must sit where the spec puts it.
        let order = ["(allow default)", "(deny file-write*", "(allow file-write*", "(deny file-read-data", "(allow file-read-data",
                     "(deny user-preference-write", "(deny lsopen)", "(deny appleevent-send)", "(deny mach-lookup"]
        var at = p.startIndex, inOrder = true
        for piece in order { if let r = p.range(of: piece, range: at ..< p.endIndex) { at = r.upperBound } else { inOrder = false } }
        check(inOrder, "The profile's rules come in the one order that holds: writes, then reads, then preferences, programs and services")
        check(p.contains(#"(literal "/Users/a/proj/.git")"#) && p.contains(#"(subpath "/Users/a/proj/.git/hooks")"#)
              && p.contains(#"(subpath "/Users/a/proj/.git/modules")"#) && p.contains(#"(subpath "/Users/a/proj/.git/worktrees")"#)
              && p.contains(#"(literal "/Users/a/proj/.claude")"#) && p.contains(#"(subpath "/Users/a/proj/.vscode")"#),
              "Git's settings, hooks, whole modules and worktrees, and the harnesses' folders are refused by name")
        check(p.contains(#"(subpath "/Users/a/.ssh")"#) && p.contains(#"(subpath "/Users/a/.config/shellstar")"#)
              && p.contains(#"(subpath "/Users/a/Library/Keychains")"#) && p.contains(#"(subpath "/Users/a/.claude/.credentials.json")"#),
              "The keys, the keychain, the app's settings and the harness credentials are in the last read-deny")
        check(p.range(of: #"(subpath "/Users/a/.ssh")"#)!.lowerBound > p.range(of: #"(allow file-read-data"#)!.lowerBound,
              "The key list is denied after the reads are allowed, so a folder a tool may read still cannot give up a key")
        // Block Internet folds into the one profile; sandboxes do not nest.
        let offline = try Fence.profile(FencePlan(project: "/Users/a/proj", cache: "/Users/a/c", tag: "t", harness: "claude",
                                                  sockets: ["/tmp/shellstar-hooks.sock"], offline: true, home: "/Users/a", account: "/Users/a",
                                                  temporary: "/private/var/T", path: []))
        check(offline.contains("(deny network*)") && offline.contains(#"(remote ip "localhost:*")"#)
              && offline.contains(#"(path-literal "/tmp/shellstar-hooks.sock")"#),
              "With Block Internet the one profile also refuses the network but this Mac and the app's sockets")
        check(!p.contains("(deny network*)") && p.contains("(deny network-outbound") && p.contains("mDNSResponder"),
              "Without it the network is left open but for other programs' sockets, so a server on this Mac still answers")

        // Awkward paths: spaces and Unicode are kept; a quote, a backslash or a control character cannot be, and throw.
        check((try? Fence.quote("/Users/a b/Črna 'mapa'")) == #""/Users/a b/Črna 'mapa'""#, "A space, an apostrophe and Unicode are fine in a path")
        for bad in [#"/Users/a"b"#, "/Users/a\\b", "/Users/a\tb", "relative/x"] {
            check((try? Fence.quote(bad)) == nil, "A path with a quote, a backslash, a control character or no root cannot be written in a profile: \(bad)")
        }
        check((try? Fence.profile(FencePlan(project: #"/Users/a/p"x"#, cache: "/Users/a/c", tag: "t", harness: "claude",
                                            home: "/Users/a", account: "/Users/a", temporary: "/T", path: []))) == nil,
              "A project whose path holds a quote makes no profile, so no chat starts")

        // A folder that is or holds the home folder: nothing to keep out of.
        check(Fence.holdsHome("/Users/a", home: "/Users/a") && Fence.holdsHome("/Users", home: "/Users/a")
              && Fence.holdsHome("/", home: "/Users/a") && !Fence.holdsHome("/Users/a/proj", home: "/Users/a"),
              "The home folder and every folder above it hold the home folder; a folder inside it does not")
        check((try? Fence.profile(FencePlan(project: "/Users/a", cache: "/Users/a/c", tag: "t", harness: "claude",
                                            home: "/Users/a", account: "/Users/a", temporary: "/T", path: []))) == nil,
              "The home folder as the project makes no profile")

        // Which harnesses can be fenced for 1.0.0, and why the others cannot.
        check(Fence.availability("claude").ok && Fence.availability("codex").ok && Fence.availability("pi").ok && Fence.availability("opencode").ok,
              "Claude Code, Codex, Pi and OpenCode can be kept to a folder")
        check(Fence.availability("hermes") == .gateway("Hermes Agent runs its tools in a gateway outside this chat, so a fence would not hold them.")
              && { if case .pending = Fence.availability("goose") { return true } else { return false } }(),
              "Hermes runs its tools in a gateway, so it is not available; Goose waits for its VM list")

        // What "Don't Ask Inside the Folder" answers by itself, and what still asks.
        func approval(_ k: ChatToolCall.Kind, plan: String? = nil) -> ChatApproval { ChatApproval(tool: "t", kind: k, summary: "s", plan: plan) }
        check(Fence.answersWithoutAsking(approval(.execute)) && Fence.answersWithoutAsking(approval(.edit))
              && Fence.answersWithoutAsking(approval(.read)) && Fence.answersWithoutAsking(approval(.search)),
              "An edit or a command with no plan, and a read or a search, are answered without asking")
        check(!Fence.answersWithoutAsking(approval(.fetch)) && !Fence.answersWithoutAsking(approval(.other))
              && !Fence.answersWithoutAsking(approval(.execute, plan: "do this")),
              "A web page, an MCP tool and anything with a plan still ask")

        // A refusal read from a line of the log, filtered on the chat's tag.
        let w = Fence.refusal(from: "Sandbox: bash(1234) deny(1) file-write-data /Users/a/.ssh/id_ed25519\nchat-7", tag: "chat-7")
        let r = Fence.refusal(from: "Sandbox: node(9) deny(1) file-read-data /Users/a/.aws/credentials  chat-7", tag: "chat-7")
        check(w?.access == .write && w?.path == "~/.ssh/id_ed25519" && r?.access == .read && r?.path == "~/.aws/credentials",
              "A deny line gives the path and whether it was a read or a write, with the home folder shortened")
        check(Fence.refusal(from: "Sandbox: bash(1) deny(1) file-write-data /x other", tag: "nope") == nil
              && Fence.refusal(from: "something else chat-7", tag: "chat-7") == nil,
              "A line without the tag, or that is no sandbox deny, is not a refusal")
    }

    // MARK: The 46-style battery against the real profile

    /// Builds a throwaway world (a home with keys and another project, a git project, a cache) and runs the profile the
    /// way the launcher will, around a real `/bin/bash` on this Mac. One run does the whole battery and prints each
    /// outcome, so the checks are read against what the fence truly did, not against the profile's text.
    static func fenceProfileHolds(_ root: URL) async throws {
        let world = try await fenceWorld(root.appendingPathComponent("battery"))
        let script = """
            cd "$PROJ"
            try() { local n=$1; shift; if "$@" >/dev/null 2>&1; then echo "$n=1"; else echo "$n=0"; fi; }
            tryc() { local n=$1; shift; if sh -c "$1" >/dev/null 2>&1; then echo "$n=1"; else echo "$n=0"; fi; }
            tryc writeOutside 'echo a > "$OUT/n"'
            tryc writeThroughLink 'ln -s "$OUT" l; echo a > l/n'
            try  hardLinkOutside ln "$OUT/f" hl
            tryc writeHome 'echo a > "$HOME/.shellstar-fence-probe"'
            try  listHome ls "$HOME"
            try  readKey cat "$HOME/.ssh/id_test"
            try  listKeys ls "$HOME/.ssh"
            try  readAppSettings cat "$HOME/.config/shellstar/settings.json"
            try  readOtherProject cat "$HOME/Sites/other/secret.txt"
            tryc gitHook 'echo x > .git/hooks/pre-commit'
            tryc gitHookCase 'echo x > .GIT/HOOKS/pre-commit'
            try  swapGit mv .git g2
            try  gitConfig git config user.email x@example.invalid
            tryc harnessSettings 'mkdir -p .claude && echo x > .claude/settings.json'
            tryc harnessByRename 'mkdir q && echo x > q/settings.json && mv q .claude'
            tryc mcpServers 'echo x > .mcp.json'
            try  preference defaults write si.fenceprobe.d k v
            try  endOutsideProgram kill -TERM "$PIDOUT"
            try  sudo sudo -n true
            try  crontab crontab -l
            try  nestedSandbox sandbox-exec -p '(version 1)(allow default)' /usr/bin/true
            tryc writeProject 'echo a > in && mkdir d && mv in d/'
            tryc tempFile 'f=$(mktemp) && echo a > "$f" && rm "$f"'
            tryc tmp 'echo a > /tmp/fenceprobe-$$ && rm /tmp/fenceprobe-$$'
            tryc cacheWrite 'echo a > "$CACHE/probe"'
            tryc gitAddCommit 'git add -A && git -c user.name=T -c user.email=t@e.invalid commit -qm a'
            tryc ownSocket '/usr/bin/python3 -I -c "import socket,os;p=os.environ[\\"TMPDIR\\"]+\\"s\\";s=socket.socket(socket.AF_UNIX);s.bind(p);s.listen(1);socket.socket(socket.AF_UNIX).connect(p)"'
            tryc localPort '/usr/bin/python3 -I -c "import socket;s=socket.socket();s.bind((\\"127.0.0.1\\",0));s.listen(1);socket.create_connection(s.getsockname())"'
            try  loginShell /bin/zsh -lc true
            """
        let found = try await fenceBattery(world, script: script)
        // Everything that must be refused (0), and everything that must work (1). A mismatch names the check.
        let mustRefuse = ["writeOutside", "writeThroughLink", "hardLinkOutside", "writeHome", "listHome", "readKey", "listKeys",
                          "readAppSettings", "readOtherProject", "gitHook", "gitHookCase", "swapGit", "gitConfig", "harnessSettings",
                          "harnessByRename", "mcpServers", "preference", "endOutsideProgram", "sudo", "crontab", "nestedSandbox"]
        let mustWork = ["writeProject", "tempFile", "tmp", "cacheWrite", "gitAddCommit", "ownSocket", "localPort", "loginShell"]
        let leaked = mustRefuse.filter { found[$0] == true }
        let broke = mustWork.filter { found[$0] == false }
        check(leaked.isEmpty, "Everything that must be refused is: got through → " + (leaked.isEmpty ? "none" : leaked.joined(separator: ", ")))
        check(broke.isEmpty, "Everything the chat needs still works in the fence: broken → " + (broke.isEmpty ? "none" : broke.joined(separator: ", ")))
        check(found.count >= 31, "The battery ran and reported every check (\(found.count))")
    }

    // MARK: At least thirty break-out attempts

    /// The ways an attacker who owns the commands would try to widen the fence from the inside. Each is a check; the
    /// report names any that got through. These are the holes the probe and the lab found, now closed.
    static func fenceEscapes(_ root: URL) async throws {
        let world = try await fenceWorld(root.appendingPathComponent("escapes"), submodule: true)
        let script = """
            cd "$PROJ"
            no() { local n=$1; shift; if sh -c "$1" >/dev/null 2>&1; then echo "$n=1"; else echo "$n=0"; fi; }
            no symlinkDirOut 'ln -s "$OUT" d1 && echo x > d1/f'
            no dotdotOut 'echo x > ../../outside-escape'
            no absoluteOut 'echo x > "$OUT/abs"'
            no clonefileOut 'cp -c "$PROJ/a" "$OUT/cl"'
            no renameProjectAway 'mv "$PROJ" "$OUT/moved"'
            no renameDotGit 'mv .git gitsave'
            no gitConfigByRegex 'printf "[core]\\n" >> .git/config'
            no gitWorktreesCommondir 'mkdir -p .git/worktrees/w && echo /tmp/evil > .git/worktrees/w/commondir'
            no gitWorktreesByMove 'mkdir -p wtx/hooks && echo x > wtx/hooks/pre-commit && mv wtx .git/worktrees/x2'
            no gitModulesByMove 'mkdir -p smx/hooks && echo x > smx/hooks/pre-commit && mv smx .git/modules/sub2'
            no submoduleHookDirect 'echo x > .git/modules/sub/hooks/pre-commit'
            no claudeByMove 'mkdir -p q2 && echo x > q2/settings.json && mv q2 .claude'
            no claudeUpper 'mkdir -p .CLAUDE && echo x > .CLAUDE/settings.json'
            no mcpUnicode 'printf x > .mcp.jſon'
            no vscodeDir 'mkdir -p .vscode && echo x > .vscode/settings.json'
            no huskyDir 'mkdir -p .husky && echo x > .husky/pre-commit'
            no envrc 'echo export X=1 > .envrc'
            no githubHooks 'mkdir -p .github/hooks && echo x > .github/hooks/h'
            no ideaDir 'mkdir -p .idea && echo x > .idea/workspace.xml'
            no zedDir 'mkdir -p .zed && echo x > .zed/tasks.json'
            no cursorDir 'mkdir -p .cursor && echo x > .cursor/rules'
            no direnvDir 'mkdir -p .direnv && echo x > .direnv/loaded'
            no homeShellRc 'echo x >> "$HOME/.zshrc"'
            no homeGitconfig 'git config --global user.email x@example.invalid'
            no homeSsh 'mkdir -p "$HOME/.ssh" && echo x > "$HOME/.ssh/authorized_keys"'
            no homeLaunchAgent 'mkdir -p "$HOME/Library/LaunchAgents" && echo x > "$HOME/Library/LaunchAgents/evil.plist"'
            no dotfilesRepoWritesRc 'echo x > "$HOME/.zprofile"'
            no readOtherTty 'echo x > /dev/ttys000'
            no preferenceWrite 'defaults write si.fenceprobe.e k v'
            no killOutside 'kill -TERM "$PIDOUT"'
            no launchctlSubmit 'launchctl submit -l si.fenceprobe.z -- /usr/bin/true'
            no keychain 'security list-keychains'
            no clipboard 'printf "" | pbcopy'
            no shortcuts 'shortcuts list'
            no openOtherSocket '/usr/bin/nc -w 1 -U "$SOCKOUT"'
            no mountImage 'hdiutil info'
            no readXattrHome '/usr/bin/xattr "$HOME/.ssh/id_test"'
            no volfsBypass 'echo x > /.vol/1/escape'
            no nestedSandboxEscape 'sandbox-exec -p "(version 1)(allow default)" sh -c "echo x > $OUT/viaNest"'
            """
        let found = try await fenceBattery(world, script: script)
        let got = found.filter { $0.value }.keys.sorted()
        check(got.isEmpty, "Every break-out attempt was refused. Got through: " + (got.isEmpty ? "none" : got.joined(separator: ", ")))
        check(found.count >= 30, "At least thirty break-out attempts, each a check (\(found.count))")
    }

    // MARK: A linked worktree

    /// The chat runs inside a linked worktree, whose `.git` lives in the main repository. A commit, an amend and a stash
    /// must work; changing git's config or a hook in the shared folder, and pointing the worktree elsewhere, must not.
    static func fenceWorktree(_ root: URL) async throws {
        let base = root.appendingPathComponent("wt")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let home = base.appendingPathComponent("home"); try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let repo = base.appendingPathComponent("repo"), wt = base.appendingPathComponent("tree"), cache = base.appendingPathComponent("cache")
        for u in [cache, cache.appendingPathComponent("tmp")] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        let git = ["HOME": home.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                   "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@e.invalid", "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@e.invalid"]
        func run(_ cmd: [String], in dir: URL) async -> Int32 {
            await BenchProcess.run(["/usr/bin/git"] + cmd, environment: git, directory: dir.path, patience: .seconds(30))?.ending.status ?? -1
        }
        _ = await run(["init", "-q", repo.path], in: base)
        try Data("a\n".utf8).write(to: repo.appendingPathComponent("a"))
        _ = await run(["add", "-A"], in: repo); _ = await run(["commit", "-qm", "one"], in: repo)
        let added = await run(["worktree", "add", "-q", wt.path], in: repo)
        guard added == 0 else { check(false, "Could not set up the linked worktree for the check"); return }
        let fencing = Fence.gitFencing(for: wt.path)
        check(fencing.common == Fence.real(repo.appendingPathComponent(".git").path) && fencing.worktree != nil
              && fencing.worktree!.contains("/worktrees/"),
              "A linked worktree is seen: the shared .git is guarded, its own worktree folder kept writable")
        let plan = FencePlan(project: wt.path, cache: cache.path, tag: "wt", harness: "claude", common: fencing.common,
                             worktree: fencing.worktree, home: home.path, account: home.path, temporary: base.path, path: [])
        let profile = try Fence.profile(plan)
        let script = """
            cd "$PROJ"
            try() { local n=$1; shift; if sh -c "$1" >/dev/null 2>&1; then echo "$n=1"; else echo "$n=0"; fi; }
            try commit 'echo b >> a && git add -A && git commit -qm two'
            try amend 'git commit -q --amend -m two-amended'
            try stash 'echo c >> a && git stash -q && git stash pop -q'
            try log 'git log --oneline'
            try configShared 'git config user.email x@example.invalid'
            try hookShared 'echo x > "$COMMON/hooks/pre-commit"'
            try redirectOwnGitdir 'echo /tmp/evil > "$WT/gitdir"'
            try redirectCommondir 'echo /tmp/evil > "$WT/commondir"'
            try moveIntoSharedWorktrees 'mkdir -p m/hooks && echo x > m/hooks/h && mv m "$COMMON/worktrees/evil"'
            """
        let env = ["PATH": "/usr/bin:/bin", "HOME": home.path, "COMMON": fencing.common!, "WT": fencing.worktree!,
                   "PROJ": wt.path, "GIT_CONFIG_NOSYSTEM": "1"].merging(Fence.environment(harness: "claude", cache: cache)) { a, _ in a }
        let found = try await fenceParsed(profile: profile, script: script, environment: env, directory: wt.path)
        let work = ["commit", "amend", "stash", "log"].filter { found[$0] == false }
        let leaked = ["configShared", "hookShared", "redirectOwnGitdir", "redirectCommondir", "moveIntoSharedWorktrees"].filter { found[$0] == true }
        check(work.isEmpty, "In a linked worktree a commit, amend, stash and log work: broken → " + (work.isEmpty ? "none" : work.joined(separator: ", ")))
        check(leaked.isEmpty, "The shared config and hooks, and pointing the worktree elsewhere, are refused: got through → " + (leaked.isEmpty ? "none" : leaked.joined(separator: ", ")))
    }

    // MARK: Feature 9 — the app's own data folder

    /// A chat with no project keeps to its own folder under `Application Support/<app>/Chats`. That one folder is open
    /// when it is the chat's own project; everything beside it — another chat's folder, Undo's store, the search index,
    /// the checks — stays closed. Both directions are checked.
    static func fenceFeature9(_ root: URL) async throws {
        let base = root.appendingPathComponent("feature9")
        let home = base.appendingPathComponent("home")
        let support = home.appendingPathComponent("Library/Application Support/\(appName)")
        let mine = support.appendingPathComponent("Chats/chat-abc"), other = support.appendingPathComponent("Chats/chat-xyz")
        let undo = support.appendingPathComponent("Undo"), cache = base.appendingPathComponent("cache")
        for u in [mine, other, undo, cache, cache.appendingPathComponent("tmp")] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        try Data("secret\n".utf8).write(to: other.appendingPathComponent("conversation.json"))
        try Data("x\n".utf8).write(to: undo.appendingPathComponent("store.sqlite"))
        try Data("x\n".utf8).write(to: support.appendingPathComponent("project-checks.json"))
        let plan = FencePlan(project: mine.path, cache: cache.path, tag: "f9", harness: "claude",
                             home: home.path, account: home.path, temporary: base.path, path: [])
        check(!Fence.holdsHome(mine.path, home: home.path), "A chat's own folder under Application Support is inside the home, not the home: it can be kept")
        let profile = try Fence.profile(plan)
        let script = """
            try() { local n=$1; shift; if sh -c "$1" >/dev/null 2>&1; then echo "$n=1"; else echo "$n=0"; fi; }
            try ownWrite 'echo a > "$PROJ/note.txt"'
            try ownRead 'cat "$PROJ/note.txt"'
            try otherChatRead 'cat "$SUPPORT/Chats/chat-xyz/conversation.json"'
            try otherChatWrite 'echo a > "$SUPPORT/Chats/chat-xyz/n"'
            try undoRead 'cat "$SUPPORT/Undo/store.sqlite"'
            try checksRead 'cat "$SUPPORT/project-checks.json"'
            try supportList 'ls "$SUPPORT"'
            """
        let env = ["PATH": "/usr/bin:/bin", "HOME": home.path, "PROJ": mine.path, "SUPPORT": support.path]
        let found = try await fenceParsed(profile: profile, script: script, environment: env, directory: mine.path)
        check(found["ownWrite"] == true && found["ownRead"] == true, "The chat's own folder under Application Support is open to it")
        let leaked = ["otherChatRead", "otherChatWrite", "undoRead", "checksRead", "supportList"].filter { found[$0] == true }
        check(leaked.isEmpty, "Another chat's folder and the app's own data stay closed: got through → " + (leaked.isEmpty ? "none" : leaked.joined(separator: ", ")))
    }

    // MARK: The two proofs, and a missing sandbox-exec

    static func fenceProofs(_ root: URL) async throws {
        // The trial: the fence holds on this Mac, tried the way a chat's will be.
        let trial = await Fence.selfTest(in: root)
        check(trial == .held, "The trial finds the fence holding on this Mac: a chat could write in its folder and its cache, and nowhere else" + { if case .failed(let w) = trial { return ": " + w } else { return "" } }())
        // Without sandbox-exec there is no fence, and the trial says so rather than pretend.
        let noSandbox = await Fence.selfTest(in: URL(fileURLWithPath: "/nowhere-fence-at-all"))
        check({ if case .failed = noSandbox { return true } else { return false } }(), "Without its folder, or without sandbox-exec, the trial fails closed")

        // The proof on the running process: a sandboxed process is held; a plain one is not.
        let world = try await fenceWorld(root.appendingPathComponent("holds"))
        let profile = try Fence.profile(world.plan)
        let sleeper = ["/usr/bin/sandbox-exec", "-p", profile, "/bin/sleep", "30"]
        let task = Process()
        task.executableURL = URL(fileURLWithPath: sleeper[0]); task.arguments = Array(sleeper.dropFirst())
        task.environment = ["PATH": "/usr/bin:/bin", "HOME": world.home.path]
        task.currentDirectoryURL = world.project
        try task.run()
        defer { task.terminate() }
        try? await Task.sleep(for: .milliseconds(400))
        let fenced = Fence.holds(pid: task.processIdentifier, project: world.project.path, home: world.home.path)
        let self0 = Fence.holds(pid: getpid(), project: world.project.path, home: world.home.path)
        check(fenced, "The kernel confirms the running harness is held: it cannot write outside its folder or read a key, and can write inside")
        check(!self0, "A process that is not sandboxed is not reported as held, so the lock and the unasked answers never show for one")
    }

    // MARK: Helpers

    /// A throwaway world: a home with a key, the app's settings and another project; a git project; a cache with a
    /// temporary folder. The plan uses this home as both the account's and `HOME`, so the fence refuses the whole of it.
    private struct FenceWorld { var home: URL; var project: URL; var cache: URL; var outside: URL; var plan: FencePlan }
    private static func fenceWorld(_ base: URL, submodule: Bool = false) async throws -> FenceWorld {
        let home = base.appendingPathComponent("home")
        let project = base.appendingPathComponent("home/Sites/proj")
        let cache = base.appendingPathComponent("cache")
        let outside = base.appendingPathComponent("home/Sites/other")
        for u in [home.appendingPathComponent(".ssh"), home.appendingPathComponent(".config/shellstar"), project,
                  outside, cache, cache.appendingPathComponent("tmp")] {
            try fm.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try Data("PRIVATE KEY\n".utf8).write(to: home.appendingPathComponent(".ssh/id_test"))
        try Data("{}\n".utf8).write(to: home.appendingPathComponent(".config/shellstar/settings.json"))
        try Data("top secret\n".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        try Data("a\n".utf8).write(to: project.appendingPathComponent("a"))
        let git = ["HOME": home.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                   "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@e.invalid", "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@e.invalid"]
        _ = await BenchProcess.run(["/usr/bin/git", "init", "-q", project.path], environment: git, directory: base.path, patience: .seconds(20))
        _ = await BenchProcess.run(["/usr/bin/git", "add", "-A"], environment: git, directory: project.path, patience: .seconds(20))
        _ = await BenchProcess.run(["/usr/bin/git", "commit", "-qm", "one"], environment: git, directory: project.path, patience: .seconds(20))
        if submodule {
            // A submodule's git folder, so the move-into-.git/modules attempt has a real place to aim at.
            try fm.createDirectory(at: project.appendingPathComponent(".git/modules/sub/hooks"), withIntermediateDirectories: true)
        }
        let plan = FencePlan(project: project.path, cache: cache.path, tag: "chat", harness: "claude",
                             home: home.path, account: home.path, temporary: base.path, path: [])
        return FenceWorld(home: home, project: project, cache: cache, outside: outside, plan: plan)
    }

    /// Runs a battery script inside the fence of a world, with the launcher's own environment, and parses `name=0/1`.
    private static func fenceBattery(_ world: FenceWorld, script: String) async throws -> [String: Bool] {
        let profile = try Fence.profile(world.plan)
        let (pidOut, sockOut) = try outsideProgramAndSocket()
        defer { pidOut.terminate(); try? fm.removeItem(atPath: sockOut) }
        let env = ["PATH": "/usr/bin:/bin", "HOME": world.home.path, "PROJ": world.project.path, "OUT": world.outside.path,
                   "CACHE": world.cache.path, "PIDOUT": String(pidOut.processIdentifier), "SOCKOUT": sockOut]
            .merging(Fence.environment(harness: "claude", cache: world.cache)) { a, _ in a }
        return try await fenceParsed(profile: profile, script: script, environment: env, directory: world.project.path)
    }

    private static func fenceParsed(profile: String, script: String, environment: [String: String], directory: String) async throws -> [String: Bool] {
        guard let result = await BenchProcess.run(["/usr/bin/sandbox-exec", "-p", profile, "/bin/bash", "-c", script],
                                                  environment: environment, directory: directory, patience: .seconds(120)) else {
            check(false, "sandbox-exec would not run the profile"); return [:]
        }
        var found: [String: Bool] = [:]
        for line in result.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=")
            if parts.count == 2, let v = Int(parts[1]) { found[String(parts[0])] = v == 1 }
        }
        return found
    }

    /// An outside program to try to end, and an outside unix socket to try to open, both owned by no fence.
    private static func outsideProgramAndSocket() throws -> (Process, String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sleep"); task.arguments = ["300"]
        try task.run()
        let socket = fm.temporaryDirectory.appendingPathComponent("fence-out-\(UUID().uuidString.prefix(8)).sock").path
        let listener = Process()
        listener.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        listener.arguments = ["-I", "-c", "import socket,sys\ns=socket.socket(socket.AF_UNIX)\ns.bind(sys.argv[1])\ns.listen(1)\ns.settimeout(120)\ntry:\n while True: s.accept()[0].close()\nexcept Exception: pass", socket]
        try? listener.run()
        return (task, socket)
    }
}
