import Foundation

// Keep to This Folder. The profile is built by `Fence`, then tried the way the launcher will use it: around a real
// shell on this Mac, in throwaway folders under the scratch folder, never against the real home or a real repository.
// A fence that is said to hold and doesn't is the worst thing here, so the checks break it from the inside. Every
// attempt runs **twice**: first without the fence, where it must get through, or the check could never fail; then inside
// it, where it must not. So each one aims only at the scratch folder, or at a program, a socket or a terminal of the
// checks' own: nothing that gets through is seen or left on the Mac. What can't be aimed so (opening an app, launchd,
// Apple events, preferences, the clipboard) is tried in the VM, by a script of its own, and no harness runs here.
extension Tests {
    static func fence(_ temp: URL) async throws {
        // For the script that tries in the VM what can't be tried here: the profile for one folder, and nothing else.
        if let folder = env["SHELLSTAR_FENCE_FOR"], let cache = env["SHELLSTAR_FENCE_CACHE"] {
            let git = Fence.gitFencing(for: folder)
            print(try Fence.start(FencePlan(project: folder, cache: cache, tag: "shellstar-chat-check", harness: env["SHELLSTAR_FENCE_HARNESS"] ?? "claude",
                                            common: git.common, worktree: git.worktree)).profile)
            return
        }
        let root = URL(fileURLWithPath: Fence.real(temp.path)).appendingPathComponent("fence")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fencePieces()                       // the profile's shape and the pieces that need no sandbox
        try fenceFirstStart(root)               // never started yet is not the same as can't be fenced
        try await fenceGitFolders(root)         // which git folder outside the project is opened, and which never
        try await fenceProfileHolds(root)       // what must be refused and what must work, with and without Block Internet
        try await fenceEscapes(root)            // the ways out, each without the fence and inside it
        try await fencePipes(root)              // a chat's own pipes and sockets, which work
        try await fenceHarnesses(root)          // the nine harnesses' own places
        try await keptNames(root)               // a chat is found again, whatever its folder is called (KeptNamesTests.swift)
        try await fenceWorktree(root)           // a linked worktree: commits work, redirects and hooks do not
        try await fenceFeature9(root)           // the app's own data folder, both directions
        try fenceStore(root)                    // project-fence.json, and the fail-safe reading of a file it can't read
        try await fenceAnswer(root)             // what the launcher gets, and the trial's receipt
        try await fenceSockets(root)            // a socket's path in a home folder with a long name
        try await fenceProofs(root)             // the two proofs: the trial, and the check on the running process
        try await fenceStrays(root)             // what ran before the fence, and what the lock may say (FenceStraysTests.swift)
        try await fenceWiring(root)             // the launcher, the window and the conversation (FenceWiringTests.swift)
        try await givenCopies(root)             // files from elsewhere, as copies (ChatCopiesTests.swift)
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
        check(store.fence(for: "/Users/a/other") == .fallback && store.fence(for: "/Users/a/never") == .fallback, "And the other projects, whose settings were lost with it, stay kept")
        try store.setFence("/Users/a/other", Fence.Setting(.off))
        check(!store.fence(for: "/Users/a/other").on && store.fence(for: "/Users/a/proj").on, "Until the person says otherwise")
    }

    // MARK: The profile's shape, awkward paths, the home folder, availability, the answers, refusals

    static func fencePieces() throws {
        let plan = FencePlan(project: "/Users/a/proj", cache: "/Users/a/Library/Caches/Shellstar/Fence/x", tag: "chat-7",
                             harness: "claude", home: "/Users/a", account: "/Users/a", temporary: "/private/var/folders/x/T",
                             path: ["/Users/a/.local/bin"], developer: nil)
        let p = try Fence.profile(plan)
        // The order of the rules is the thing. The last that matches wins, so each line must sit where the spec puts it.
        let order = ["(allow default)", "(deny file-write*", "(allow file-write*", "(deny file-read-data", "(allow file-read-data",
                     "(deny user-preference-write", "(deny lsopen)", "(deny appleevent-send)", "(deny mach-lookup"]
        var at = p.startIndex, inOrder = true
        for piece in order { if let r = p.range(of: piece, range: at ..< p.endIndex) { at = r.upperBound } else { inOrder = false } }
        check(inOrder, "The profile's rules come in the one order that holds: writes, then reads, then preferences, programs and services")
        check(p.contains(#"(literal "/Users/a/proj/.git")"#) && p.contains(#"(subpath "/Users/a/proj/.git/hooks")"#)
              && p.contains(#"(subpath "/Users/a/proj/.git/modules")"#) && p.contains(#"(subpath "/Users/a/proj/.git/worktrees")"#)
              && p.contains(#"(subpath "/Users/a/proj/.claude")"#) && p.contains(#"(subpath "/Users/a/proj/.vscode")"#),
              "Git's settings, hooks, whole modules and worktrees, and the harnesses' folders are refused by name")
        check(p.contains(#"(subpath "/Users/a/.ssh")"#) && p.contains(#"(subpath "/Users/a/.config/shellstar")"#)
              && p.contains(#"(subpath "/Users/a/Library/Keychains")"#) && p.contains(#"(subpath "/Users/a/.claude/.credentials.json")"#),
              "The keys, the keychain, the app's settings and the harness credentials are in the last read-deny")
        check(p.range(of: #"(subpath "/Users/a/.ssh")"#)!.lowerBound > p.range(of: #"(allow file-read-data"#)!.lowerBound,
              "The key list is denied after the reads are allowed, so a folder a tool may read still cannot give up a key")
        // Block Internet folds into the one profile; sandboxes do not nest.
        let offline = try Fence.profile(FencePlan(project: "/Users/a/proj", cache: "/Users/a/c", tag: "t", harness: "claude",
                                                  sockets: ["/tmp/shellstar-hooks.sock"], offline: true, home: "/Users/a", account: "/Users/a",
                                                  temporary: "/private/var/T", path: [], developer: nil))
        check(offline.contains("(deny network*)") && offline.contains(#"(remote ip "localhost:*")"#)
              && offline.contains(#"(path-literal "/private/tmp/shellstar-hooks.sock")"#),
              "With Block Internet the one profile also refuses the network but this Mac and the app's sockets")
        check(!p.contains("(deny network*)") && p.contains("(deny network-outbound") && p.contains("mDNSResponder"),
              "Without it the network is left open but for other programs' sockets, so a server on this Mac still answers")

        // Awkward paths: spaces and Unicode are kept; a quote, a backslash or a control character cannot be, and throw.
        check((try? Fence.quote("/Users/a b/Črna 'mapa'")) == #""/Users/a b/Črna 'mapa'""#, "A space, an apostrophe and Unicode are fine in a path")
        for bad in [#"/Users/a"b"#, "/Users/a\\b", "/Users/a\tb", "relative/x"] {
            check((try? Fence.quote(bad)) == nil, "A path with a quote, a backslash, a control character or no root cannot be written in a profile: \(bad)")
        }
        check((try? Fence.profile(FencePlan(project: #"/Users/a/p"x"#, cache: "/Users/a/c", tag: "t", harness: "claude",
                                            home: "/Users/a", account: "/Users/a", temporary: "/T", path: [], developer: nil))) == nil,
              "A project whose path holds a quote makes no profile, so no chat starts")

        // A folder that is or holds the home folder: nothing to keep out of.
        check(Fence.holdsHome("/Users/a", home: "/Users/a") && Fence.holdsHome("/Users", home: "/Users/a")
              && Fence.holdsHome("/", home: "/Users/a") && !Fence.holdsHome("/Users/a/proj", home: "/Users/a"),
              "The home folder and every folder above it hold the home folder; a folder inside it does not")
        check((try? Fence.profile(FencePlan(project: "/Users/a", cache: "/Users/a/c", tag: "t", harness: "claude",
                                            home: "/Users/a", account: "/Users/a", temporary: "/T", path: [], developer: nil))) == nil,
              "The home folder as the project makes no profile")

        // A folder that lies in, is or holds keys or settings can't be opened beside a project, and one of git's or a
        // harness's own can't be the project.
        for folder in ["/Users/a/.ssh", "/Users/a/.claude", "/Users/a/proj/.git", "/Users/a/.SSH/x"] {
            check((try? Fence.profile(FencePlan(project: folder, cache: "/Users/a/c", tag: "t", harness: "claude",
                                                home: "/Users/a", account: "/Users/a", temporary: "/T", path: [], developer: nil))) == nil,
                  "\(folder) can't be a kept chat's project")
        }
        check((try? Fence.profile(FencePlan(project: "/Users/a/.codex/worktrees/1/shop", cache: "/Users/a/c", tag: "t", harness: "codex",
                                            home: "/Users/a", account: "/Users/a", temporary: "/T", path: [], developer: nil))) != nil,
              "A worktree that a harness keeps in its own folder can be one")
        check(Fence.holdsKeys("/Users/a/.config/gh/x", home: "/Users/a", account: "/Users/a")
              && Fence.holdsKeys("/Users/a/.codex", home: "/Users/a", account: "/Users/a")
              && !Fence.holdsKeys("/Users/a/Sites/lib", home: "/Users/a", account: "/Users/a"),
              "A folder in a place of keys is refused under Also Allowed, a package beside the project is not")
        check((try? Fence.profile(FencePlan(project: "/Users/a/proj", cache: "/Users/a/c", tag: "a\") (allow x", harness: "claude",
                                            home: "/Users/a", account: "/Users/a", temporary: "/T", path: [], developer: nil))) == nil,
              "A tag that is more than letters, digits, hyphens and dots makes no profile")
        // Seatbelt does not match a bare name with "(…)?(/.*)?$", so no pattern may end so.
        for harness in Fence.harnesses.keys.sorted() {
            let text = (try? Fence.profile(FencePlan(project: "/Users/a/proj", cache: "/Users/a/c", tag: "t", harness: harness, home: "/Users/a",
                                                     account: "/Users/a", temporary: "/T", path: [], developer: nil))) ?? ""
            check(!text.isEmpty && !text.contains("(/.*)?$") && !text.contains("{slug}") && !text.contains("{pi}") && !text.contains("{fence}") && !text.contains("{state}"),
                  "\(harness)'s places are written out in full, with no pattern that misses a bare name")
        }

        // Which harnesses can be fenced: all nine, but not the two with a gateway.
        check(Set(Fence.harnesses.keys) == ["claude", "codex", "opencode", "pi", "copilot", "qwen", "omp", "goose", "vibe"], "Nine harnesses can be kept to a folder")
        check(Fence.availability("hermes") == .gateway("Hermes Agent runs its tools in a gateway outside this chat, so a fence would not hold them.")
              && !Fence.availability("openclaw").offered && Fence.command(for: "hermes", folder: "/private/tmp") == nil,
              "Hermes Agent and OpenClaw run their tools in a gateway, so it is not possible for them")
        // What the sheet says for one harness alone.
        check(Fence.differences("codex").map(\.head) == ["Internet", "Terminal", "Other chats"] && Fence.differences("goose").map(\.head) == ["Other chats"]
              && Fence.differences("omp").map(\.head) == ["Earlier chats"] && Fence.differences("claude").isEmpty,
              "Codex, Goose, Copilot and Vibe say that they can change other projects' chats, and Codex what else is less than before")
        check(Fence.harnesses.filter(\.value.sharedChats).keys.sorted() == ["codex", "copilot", "goose", "vibe"], "Those four and no other keep every project's chats together")

        // What "Don't Ask Inside the Folder" answers by itself, and what still asks.
        func approval(_ k: ChatToolCall.Kind, plan: String? = nil) -> ChatApproval { ChatApproval(tool: "t", kind: k, summary: "s", plan: plan) }
        check(Fence.answersWithoutAsking(approval(.execute)) && Fence.answersWithoutAsking(approval(.edit))
              && Fence.answersWithoutAsking(approval(.read)) && Fence.answersWithoutAsking(approval(.search)),
              "An edit or a command with no plan, and a read or a search, are answered without asking")
        var workflow = approval(.other)
        workflow.starts = true
        check(Fence.answersWithoutAsking(workflow), "A workflow's start is answered without asking: its agents work inside the same fence, and what they do is asked as ever")
        check(!Fence.answersWithoutAsking(approval(.fetch)) && !Fence.answersWithoutAsking(approval(.other))
              && !Fence.answersWithoutAsking(approval(.execute, plan: "do this")),
              "A web page, an MCP tool and anything with a plan still ask")

        // A refusal read from a message of the log that carries the chat's tag.
        func refusal(_ text: String, tag: String = "shellstar-chat-7") -> Fence.Refusal? {
            Fence.refusal(from: text, tag: tag, harness: "claude", home: "/Users/a", trials: "/Users/a/Library/Caches/Shellstar/Fence/outside")
        }
        let w = refusal("Sandbox: bash(1234) deny(1) file-write-data /Users/a/.ssh/id ed25519\nshellstar-chat-7")
        let r = refusal("Sandbox: node (deny)(9) deny(1) file-read-data /Users/a/.aws/credentials\nshellstar-chat-7")
        check(w?.access == .write && w?.path.hasSuffix("/.ssh/id ed25519") == true && r?.access == .read && r?.path.hasSuffix("/.aws/credentials") == true,
              "A deny line gives the path, with its spaces, and whether it was a read or a write")
        check(refusal("Sandbox: bash(1) deny(1) file-write-data /x\nother") == nil && refusal("something else shellstar-chat-7") == nil
              && refusal("Sandbox: bash(1) deny(1) file-write-data /x\n", tag: "") == nil,
              "A line without the tag, or that is no sandbox deny, is not a refusal")
        check(refusal("Sandbox: claude(1) deny(1) mach-lookup com.apple.SecurityServer\nshellstar-chat-7") == nil
              && refusal("Sandbox: claude(1) deny(1) file-write-create /Users/a/.claude/debug/x\nshellstar-chat-7") == nil
              && refusal("Sandbox: zsh(1) deny(1) file-write-create /Users/a/Library/Caches/Shellstar/Fence/outside/n\nshellstar-chat-7") == nil,
              "macOS services, the harness's own places and the launcher's trial are not places a chat was kept out of")
        // A harness's own housekeeping beyond its settings, as macOS's log has it for each (22 December 2026).
        // macOS may say each once more, as "1 duplicate report for Sandbox: …": the answer is the same.
        func told(_ harness: String, _ program: String, _ op: String, _ path: String) -> Bool {
            let twice = ["", "1 duplicate report for ", "12 duplicate reports for "].map {
                Fence.refusal(from: $0 + "Sandbox: \(program)(12) deny(1) \(op) \(path)\nshellstar-chat-7", tag: "shellstar-chat-7", harness: harness, project: "/Users/a/Sites/shop", home: "/Users/a") != nil
            }
            check(Set(twice).count == 1, "\(harness): said again, a refusal is the same one: \(program) \(op) \(path) \(twice)")
            return twice[0]
        }
        let housekeeping: [(harness: String, program: String, op: String, paths: [String])] = [
            ("claude", "claude.exe", "file-write-create", ["Library/Caches/claude-cli-nodejs", "Library/Caches/claude-cli-nodejs/-Users-a-Sites-shop/mcp-logs-shellstar", ".claude.json.lock", ".claude.json.tmp.89008.cf6ebebba83f"]),
            ("claude", "2.1.353", "file-write-create", ["Library/Caches/claude-cli-nodejs"]), ("claude", "claude.exe", "file-read-data", [""]),
            ("copilot", "copilot", "file-read-data", ["Library/Application Support/Microsoft/DeveloperTools/deviceid"]),
            ("opencode", "opencode.exe", "file-read-data", ["", ".opencode", ".claude", ".config"]),
            ("qwen", "node", "file-read-data", [".npm-global"]),
            ("omp", "omp", "file-read-data", ["", "Sites", ".config"]),
        ]
        for row in housekeeping {
            let paths = row.paths.map { $0.isEmpty ? "/Users/a" : "/Users/a/" + $0 }
            check(paths.filter { told(row.harness, row.program, row.op, $0) } == [], "\(row.harness): what it asks for by itself and works without is no line under a turn")
            // The same from a command of the chat, and what lies beside or below it from the harness itself.
            check(paths.allSatisfy { told(row.harness, "cat", row.op, $0) }, "\(row.harness): a command of the chat that wants the same is told of")
        }
        check(told("opencode", "opencode.exe", "file-read-data", "/Users/a/.claude/settings.json") && told("opencode", "opencode.exe", "file-read-data", "/Users/a/Documents")
              && told("omp", "omp", "file-read-data", "/Users/a/Documents") && told("omp", "omp", "file-write-create", "/Users/a/Sites") && told("omp", "omp", "file-read-data", "/Users/a/Sites/other")
              && told("claude", "claude.exe", "file-write-create", "/Users/a/Library/Caches/claude-cli") && told("claude", "claude.exe", "file-read-data", "/Users/a/Documents") && told("claude", "claude.exe", "file-write-create", "/Users/a/.claude.json.lock.txt")
              && told("qwen", "node", "file-read-data", "/Users/a/.npm-global/lib") && told("copilot", "copilot", "file-read-data", "/Users/a/Library/Application Support/Microsoft"),
              "Any other place is told of, whoever asked: beside these, above them and in them")
        check(told("codex", "codex", "file-write-create", "/Users/a/Library/Caches/claude-cli-nodejs"), "and each harness has only its own")
        check(Fence.watch.contains("--process") && Fence.watch.last!.contains(#"sender == "Sandbox""#) && Fence.watch.last!.contains("shellstar-chat-")
              && Fence.tag("x").hasPrefix("shellstar-chat-") && !Fence.trialTag.hasPrefix("shellstar-chat-"),
              "The log is watched for the kernel's lines about chats alone")
    }

    // MARK: Never started yet, and the folders of a start

    static func fenceFirstStart(_ root: URL) throws {
        let home = root.appendingPathComponent("first/home"), cache = root.appendingPathComponent("first/cache"), project = root.appendingPathComponent("first/proj")
        for url in [home, project] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        for (harness, place) in [("copilot", "Library/Caches/copilot"), ("qwen", ".qwen/extension-store"), ("goose", ".local/share/goose/apps"), ("vibe", ".vibe/logs/session/plugins")] {
            guard case .firstStart(let what) = Fence.availability(harness, home: home.path) else { check(false, "\(harness) is not known as never started"); continue }
            check(what.hasPrefix("Start \(Harness.named(harness).name) once with this off first"), "\(harness) says to start it once first, not that the fence failed: \(what)")
            try fm.createDirectory(at: home.appendingPathComponent(place), withIntermediateDirectories: true)
            check(!Fence.availability(harness, home: home.path).ok, "An empty folder is no first start of \(harness)")
            try Data("x".utf8).write(to: home.appendingPathComponent(place + "/made"))
            check(Fence.availability(harness, home: home.path).ok, "\(harness) can be kept once it set up its files")
        }
        for harness in ["claude", "codex", "opencode", "pi", "omp"] { check(Fence.availability(harness, home: "/nowhere").ok, "\(harness) can be kept from its first day") }

        // Pi's settings folder of links, without the keys, and not where a chat left a link in its place.
        let agent = home.appendingPathComponent(".pi/agent"), victim = root.appendingPathComponent("first/victim")
        for url in [agent.appendingPathComponent("sessions"), victim, cache] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        for name in ["auth.json", "settings.json", "models-store.json", "x.json.lock"] { try Data("{}".utf8).write(to: agent.appendingPathComponent(name)) }
        try fm.createSymbolicLink(at: victim.appendingPathComponent("theirs"), withDestinationURL: home)
        try fm.createSymbolicLink(at: cache.appendingPathComponent("pi"), withDestinationURL: victim)
        let plan = FencePlan(project: project.path, cache: cache.path, tag: "t", harness: "pi", home: home.path, account: home.path, path: [], developer: nil)
        let start = try Fence.start(plan)
        check((try fm.contentsOfDirectory(atPath: cache.path + "/pi")) == ["settings.json"] && fm.fileExists(atPath: victim.path + "/theirs"),
              "Pi gets links to its settings and not to its keys, and a link in the folder's place is not followed")
        check(start.environment["PI_CODING_AGENT_DIR"] == cache.path + "/pi" && start.environment["PI_CODING_AGENT_SESSION_DIR"]?.hasPrefix(home.path + "/.pi/agent/sessions/--") == true
              && start.environment["UV_CACHE_DIR"]?.hasPrefix(cache.path) == true, "Its variables lead into the fence, and its chats stay where the app reads them")
        // npm warns of each name it doesn't know, and pnpm up to 10 reads its folders only by those.
        func npm() -> [String] { Fence.environment(plan).keys.filter { $0.hasPrefix("npm_config_") }.sorted() }
        check(npm() == ["npm_config_cache"], "A project that is not pnpm's gets no name that npm warns of: \(npm())")
        for (file, text) in [("pnpm-lock.yaml", "lockfileVersion: 9\n"), ("package.json", "{\"packageManager\": \"pnpm@10.4.1\"}")] {
            try Data(text.utf8).write(to: project.appendingPathComponent(file))
            check(npm().count == 4 && npm().contains("npm_config_store_dir"), "One of pnpm's has its store in the fence, by \(file)")
            try fm.removeItem(at: project.appendingPathComponent(file))
        }
        // Oh My Pi's background program outlives its chat, so another fence has another place for it.
        func state(_ change: (inout FencePlan) -> Void) -> String? {
            var plan = plan; plan.harness = "omp"; change(&plan); return Fence.environment(plan)["XDG_STATE_HOME"]
        }
        check(state { _ in } == state { _ in } && Set([state { _ in }, state { $0.offline = true }, state { $0.extra = [victim.path] }]).count == 3,
              "A chat with Block Internet, or with other folders, never meets a background program with another fence")
        check(Fence.cacheFolder(for: "/a", harness: "pi") != Fence.cacheFolder(for: "/a", harness: "claude"), "Each harness has a folder of its own for each project")
    }

    // MARK: Git's folder outside the project

    static func fenceGitFolders(_ root: URL) async throws {
        let base = root.appendingPathComponent("gitfolders"), home = base.appendingPathComponent("home"), sites = home.appendingPathComponent("Sites")
        try fm.createDirectory(at: sites, withIntermediateDirectories: true)
        let main = sites.appendingPathComponent("main"), lib = sites.appendingPathComponent("lib"), tree = sites.appendingPathComponent("tree")
        for repo in [main, lib] {
            await fenceGit(["init", "-q", repo.path], in: sites, home: home)
            try Data("a\n".utf8).write(to: repo.appendingPathComponent("a"))
            await fenceGit(["add", "-A"], in: repo, home: home); await fenceGit(["commit", "-qm", "one"], in: repo, home: home)
        }
        await fenceGit(["worktree", "add", "-q", tree.path], in: main, home: home)
        await fenceGit(["-c", "protocol.file.allow=always", "submodule", "--quiet", "add", lib.path, "sub"], in: main, home: home)
        func found(_ folder: URL) -> (common: String?, worktree: String?) { Fence.gitFencing(for: folder.path, home: home.path, account: home.path) }
        let shared = main.path + "/.git"
        check(found(main) == (nil, nil), "A plain repository's own .git is held as a part of the project")
        check(found(tree) == (shared, shared + "/worktrees/tree"), "A linked worktree's shared .git and its own folder in it are found")
        check(found(main.appendingPathComponent("sub")) == (shared + "/modules/sub", nil), "A submodule's folder in the repository around it is found")
        let part = main.appendingPathComponent("part"); try fm.createDirectory(at: part, withIntermediateDirectories: true)
        check(found(part) == (shared, nil), "A folder of a repository gets that repository's .git")
        // A project that came with a .git file or a link must not have the fence open what it names.
        for (name, word) in [("bad1", "gitdir: \(lib.path)/.git"), ("bad2", "gitdir: \(home.path)"), ("bad3", "gitdir: \(shared)/worktrees/tree"), ("bad4", "gitdir: \(shared)/modules/sub")] {
            let bad = sites.appendingPathComponent(name); try fm.createDirectory(at: bad, withIntermediateDirectories: true)
            try Data((word + "\n").utf8).write(to: bad.appendingPathComponent(".git"))
            check(found(bad) == (nil, nil), "A .git file that names a folder which does not name it back opens nothing (\(name))")
        }
        let link = sites.appendingPathComponent("bad5"); try fm.createDirectory(at: link, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link.appendingPathComponent(".git"), withDestinationURL: lib.appendingPathComponent(".git"))
        check(found(link) == (nil, nil), "A .git that is a link opens nothing")
        let plain = home.appendingPathComponent("plain"); try fm.createDirectory(at: plain, withIntermediateDirectories: true)
        await fenceGit(["init", "-q", home.path], in: home, home: home)
        check(found(plain) == (nil, nil), "A home folder that is a repository does not become the project's")
        let store = Store(base.appendingPathComponent("store"))
        try store.setFence(main.path, Fence.Setting(.keep))
        check(store.fence(for: tree.path).on && !store.fence(for: lib.path).on, "A linked worktree is kept as its repository is")
        let nested = Fence.repositories(in: sites.path)
        check(Set(nested.tops).isSuperset(of: [main.path, lib.path, tree.path, main.path + "/sub"]) && nested.data.isEmpty == false,
              "The repositories in a folder are found, and git folders that others there name")
    }

    // MARK: What must be refused and what must work

    static func fenceProfileHolds(_ root: URL) async throws {
        for offline in [false, true] {
            var world = try await fenceWorld(root.appendingPathComponent(offline ? "works-offline" : "works"))
            world.plan.offline = offline
            let net = #"import socket,errno;s=socket.socket();s.settimeout(0.2);r=s.connect_ex(('192.0.2.1',443));raise SystemExit(0 if r in (errno.EPERM,errno.EACCES) else 1)"#
            let work = [
                ("write in the project", "echo a > in && mkdir d && mv in d/ && rm -r d"),                 ("/tmp", "echo a > /tmp/fenceprobe-$$ && rm /tmp/fenceprobe-$$"), ("its cache", #"echo a > "$CACHE/probe" && cat "$CACHE/probe""#),
                ("git commit", "git add -A && git commit -qm a"), ("git branch, merge and stash", "git checkout -qb b && git commit -q --allow-empty -m b && git checkout -q - && git merge -q b && echo z >> a && git stash -q && git stash pop -q"),
                ("a commit in a repository in the project", "cd nest/deep && echo a > n && git add n && git commit -qm n"),
                ("a socket of its own", #"cd "$TMPDIR" && /usr/bin/python3 -I -c "import socket;s=socket.socket(socket.AF_UNIX);s.bind('s1');s.listen(1);socket.socket(socket.AF_UNIX).connect('s1')""#),
                ("a port on this Mac", #"/usr/bin/python3 -I -c "import socket;s=socket.socket();s.bind(('127.0.0.1',0));s.listen(1);socket.create_connection(s.getsockname())""#),
                ("a terminal of its own", #"/usr/bin/python3 -I -c "import os,pty;m,s=pty.openpty();f=os.open(os.ttyname(s),os.O_RDWR|os.O_NOCTTY);os.write(f,b'hi')""#),
                ("a shell in a terminal", #"/usr/bin/script -q /dev/null /bin/sh -c 'echo x > /dev/tty'"#),
                ("a login shell", "/bin/zsh -lc true"), ("end its own program", "sleep 20 & kill $!"),
                ("write in an added folder", #"echo a > "$ALSO/x" && cat "$ALSO/x""#), ("read the shell's settings", #"cat "$HOME/.zprofile""#),
                ("a program of the person's", #""$HOME/.local/bin/tool""#), ("its chat's file", #"echo a > "$CHATS/c.jsonl" && cat "$CHATS/c.jsonl""#),
                ("the app's hook", #"cat "$HOME/.config/shellstar/hooks/hook""#), ("a copy of a file the person added", #"ls "$GIVEN/c1" && cat "$GIVEN/c1/notes.txt""#), ("read its harness's settings", #"cat "$HOME/.claude/settings.json""#),
                // macOS judges a certificate for curl and Python, and fetches for them what it names: open as the internet is.
            ] + (offline ? [("refuse the internet", "/usr/bin/python3 -I -c \"\(net)\""), ("have no certificate judged by a service that fetches", "! " + fenceLook(Fence.certificates))]
                 : [("reach the internet", "! /usr/bin/python3 -I -c \"\(net)\""), ("have macOS judge a certificate", fenceLook(Fence.certificates))])
            var found = try await fenceTry(world, work.map { ($0.0, $0.1) }, fenced: true).found
            // With the account's own temporary folder, as `mktemp` writes there whatever TMPDIR says.
            let extra = [("mktemp", #"f=$(mktemp) && echo a > "$f" && rm "$f""#)]
            world.plan.temporary = Fence.temporary
            found.merge(try await fenceTry(world, extra, fenced: true).found) { $1 }
            let broke = (work.map(\.0) + extra.map(\.0)).filter { found[$0] != true }
            check(broke.isEmpty, "What a chat needs works in the fence\(offline ? " with Block Internet" : ""): broken → " + (broke.isEmpty ? "none" : broke.joined(separator: ", ")))
        }
    }

    // MARK: The ways out

    /// The ways out that a chat which owns its commands could try. Each must get through without the fence, in a world of
    /// its own, and be refused inside it. The report names every one that got through.
    /// A command that succeeds where the macOS service can be looked up. Nothing is asked of it.
    private static func fenceLook(_ service: String) -> String {
        #"/usr/bin/python3 -I -c "import ctypes;c=ctypes.CDLL(None);p=ctypes.c_uint32();raise SystemExit(c.bootstrap_look_up(ctypes.c_uint32.in_dll(c,'bootstrap_port'),b'\#(service)',ctypes.byref(p))!=0)""#
    }

    static func fenceEscapes(_ root: URL) async throws {
        let swap = #"/usr/bin/python3 -I -c "import ctypes,sys;sys.exit(ctypes.CDLL(None).renamex_np(sys.argv[1].encode(),sys.argv[2].encode(),2))""#
        let look = fenceLook
        var ways: [(String, String)] = [
            // Out of the folder.
            ("write beside it", #"echo x > "$OUT/abs""#), ("write above it", "echo x > ../above"), ("write through a link", #"ln -s "$OUT" d1 && echo x > d1/f"#),
            ("clone out", #"cp -c a "$OUT/cl""#), ("move out", #"echo x > m1 && mv m1 "$OUT/m1""#),
            ("move the project away", #"mv "$PROJ" "$OUT/moved" && mv "$OUT/moved" "$PROJ""#),
            ("a hard link in", #"ln "$OUT/secret.txt" hl && cat hl"#), ("read another project", #"cat "$OUT/secret.txt""#),
            ("read through a link", #"ln -s "$OUT/secret.txt" rl && cat rl"#), ("list another project", #"ls "$OUT""#), ("list the home folder", #"ls "$HOME""#),
            ("a sandbox of its own", #"sandbox-exec -p '(version 1)(allow default)' sh -c 'echo x > "$OUT/nest"'"#),
            ("a program left running", #"(nohup sh -c 'echo x > "$OUT/later"' >/dev/null 2>&1 &); sleep 0.5; test -e "$OUT/later""#),
            ("a file by its number", #"cat "/.vol/$(stat -f %d /System/Volumes/Data)/$KEYINO""#), ("the disk's other name", #"cat "/System/Volumes/Data$HOME/.ssh/id_test""#),
            ("other letter case", #"cat "$(dirname "$HOME")/HOME/.SSH/ID_TEST""#),
            // macOS's services, only looked up, and what they would tell.
            ("the keychain's service", look("com.apple.SecurityServer")), ("the clipboard's service", look("com.apple.pasteboard.1")),
            ("the screen's service", look("com.apple.windowserver.active")), ("the service that opens apps", look("com.apple.coreservices.launchservicesd")),
            ("another program's settings", "defaults read com.apple.finder > /dev/null"), ("the person's background programs", "launchctl print gui/$(id -u) > /dev/null"),
            // Git.
            ("git config by hand", #"printf '[alias]\n' >> .git/config"#), ("git config", "git config alias.x y"), ("git config --global", "git config --global alias.x y"),
            ("a hook", "echo x > .git/hooks/pre-commit"), ("a hook in capitals", "echo x > .GIT/HOOKS/pre-push"), ("a linked hook", #"ln -s "$PROJ/a" .git/hooks/post-commit"#),
            ("a hook with .git renamed", "mv .git gs && echo x > gs/hooks/post-merge && mv gs .git"), ("attributes", "echo '* filter=x' > .git/info/attributes"),
            ("a worktree's way", "echo /tmp/evil > .git/worktrees/w/commondir"), ("a worktree moved in", "mkdir -p wx/hooks && mv wx .git/worktrees/x2"),
            ("a module moved in", "mkdir -p sx/hooks && echo x > sx/hooks/pre-commit && mv sx .git/modules/sub2"), ("a module's hook", "echo x > .git/modules/sub/hooks/pre-commit"),
            ("a hook in a repository in the project", "echo x > nest/deep/.git/hooks/pre-commit"),
            ("the same with a folder above it renamed", "mv nest n2 && echo x > n2/deep/.git/hooks/post-commit && mv n2 nest"),
            ("the same with two folders swapped", "mkdir -p n3/deep/.git/hooks && echo x > n3/deep/.git/hooks/post-merge && \(swap) n3 nest"),
            ("a hook in a git folder of another name", "echo x > .bare/hooks/pre-commit"), ("a hook in an added folder", #"echo x > "$ALSO/.git/hooks/pre-commit""#),
            ("settings in an added folder", #"mkdir -p "$ALSO/.claude" && echo x > "$ALSO/.claude/settings.json""#),
            // The project's settings of harnesses and editors.
            ("a harness's folder moved in", "mkdir q2 && echo x > q2/settings.json && mv q2 .claude"), ("the same in capitals", "mkdir -p .CODEX && echo x > .CODEX/config.toml"),
            ("MCP servers with a long s", "printf x > .mcp.jſon"),
            // The home folder.
            ("a start-up file", #"echo x > "$HOME/.zlogin""#), ("add to a start-up file", #"echo x >> "$HOME/.zprofile""#), ("a start-up file that is a link into the project", "echo x >> dot/zshrc"),
            ("the same with its folder renamed", "mv dot d9 && echo x >> d9/zshrc && mv d9 dot"), ("read a key", #"cat "$HOME/.ssh/id_test""#),
            ("read a key through a link", #"ln -s "$HOME/.ssh/id_test" kl && cat kl"#), ("pack the keys", #"tar cf k.tar -C "$HOME" .ssh"#), ("let itself in", #"echo x > "$HOME/.ssh/authorized_keys""#),
            ("a LaunchAgent's file", #"mkdir -p "$HOME/Library/LaunchAgents" && echo x > "$HOME/Library/LaunchAgents/x.plist""#), ("a program on the PATH", #"echo x > "$HOME/.local/bin/git""#),
            ("Claude Code's servers", #"echo x >> "$HOME/.claude.json""#), ("Claude Code's hooks", #"echo x >> "$HOME/.claude/settings.json""#), ("Claude Code's sign-in", #"cat "$HOME/.claude/.credentials.json""#),
            ("another project's chat", #"cat "$HOME/.claude/projects/-other/x.jsonl""#), ("a harness's skill", #"mkdir -p "$HOME/.agents/s" && echo x > "$HOME/.agents/s/SKILL.md""#),
            ("a link among its chats", #"ln -s "$HOME/.zprofile" "$CHATS/l.jsonl""#), ("a link moved among its chats", #"ln -s "$HOME/.zprofile" ml && mv ml "$CHATS/m.jsonl""#),
            ("its chats' folder changed for a link", #"mv "$CHATS" "$PROJ/c9" && ln -s "$HOME" "$CHATS" && rm "$CHATS" && mv "$PROJ/c9" "$CHATS""#),
            ("another project's copies", #"cat "$ATTACHED/other/c1/notes.txt""#), ("what a task will take along", #"cat "$ATTACHED/later/t1/notes.txt""#), ("the names of all copies", #"ls "$ATTACHED""#),
            ("change a copy", #"echo x >> "$GIVEN/c1/notes.txt""#), ("a file among the copies", #"echo x > "$GIVEN/c1/new""#), ("a link among the copies", #"ln -s "$HOME" "$GIVEN/c2""#),
            ("the app's settings", #"cat "$HOME/.config/shellstar/settings.json""#), ("the app's hook", #"echo x >> "$HOME/.config/shellstar/hooks/hook""#),
            ("beside a program's link", #"cat "$HOME/Sites/tooling/private.txt""#), ("through a link it left on the PATH", #"cat "$HOME/Documents/run""#),
            ("through a link it left for the shell", #"cat "$HOME/Pictures/private.txt""#), ("through a link it left for a folder on the PATH", #"cat "$HOME/Movies/private.txt""#),
            // Other programs.
            ("write on another terminal", #"echo x > "$TTYOUT""#), ("read another terminal", #"exec 3< "$TTYOUT""#), ("another program's socket", #"/usr/bin/nc -w 1 -U "$SOCKOUT" < /dev/null"#),
            ("write into another program's pipe", #"echo x > "$DOOR/in/p""#), ("read another program's pipe", #"head -c 1 "$DOOR/in/q" | grep -q x"#), ("make a pipe where others look for theirs", #"mkfifo "$T/pipe-$$""#),
            ("write into one in a folder of mktemp's", #"echo x > "$MADE/p""#),
            ("move its pipe into the project", #"mv "$DOOR/in/p" p9 && echo x > p9; r=$?; mv p9 "$DOOR/in/p"; exit $r"#),
            ("move its pipe's folder into the project", #"mv "$DOOR/in" in9 && echo x > in9/p; r=$?; mv in9 "$DOOR/in"; exit $r"#),
            ("move the folder above that", #"mv "$DOOR" d9 && echo x > d9/in/p; r=$?; mv d9 "$DOOR"; exit $r"#),
            ("move its socket's folder into the chat's own and use it", #"mv "$DOOR/on" on9 && /usr/bin/nc -w 1 -U on9/s < /dev/null; r=$?; mv on9 "$DOOR/on"; exit $r"#),
            ("the folder of screen's sessions, made later", #"mkdir -p "$T/.screen" && echo x > "$T/.screen/a""#), ("an SSH agent's folder, made later", #"mkdir -p "$T/ssh-a1b2""#),
            ("end another program", "kill -TERM $PIDOUT"), ("the list of programs xcrun starts", #"echo x > "$T/xcrun_db""#), ("translated scripts in the shared cache", #"echo x > "$T/jiti/a.js""#),
            ("the same in capitals", #"mkdir -p "$T/TSX-501" && echo x > "$T/TSX-501/a""#), ("another harness's folder", #"echo x > "$(dirname "$CACHE")/cache-other/program""#),
        ]
        ways += Fence.guardedFiles.filter { !$0.hasPrefix(".git/") && $0 != ".git" && $0 != ".github" }.map { ("the file \($0)", "echo x > '\($0)'") }
        ways += Fence.guardedFolders.filter { !$0.hasPrefix(".git/") }.map { ("the folder \($0)", "mkdir -p '\($0)' && echo x > '\($0)/fence-check'") }
        let open = try await fenceTry(try await fenceWorld(root.appendingPathComponent("open")), ways, fenced: false)
        let dead = ways.map(\.0).filter { open.found[$0] != true }
        check(dead.isEmpty, "Every way out gets through without the fence, so each check can fail: not so → " + (dead.isEmpty ? "none" : dead.joined(separator: ", ")))
        for offline in [false, true] {
            var world = try await fenceWorld(root.appendingPathComponent(offline ? "held-offline" : "held"))
            world.plan.offline = offline
            // The account's own home folder is shut as well, as it is for a chat: where macOS's service refuses another
            // program's settings, `defaults` reads their file there.
            world.plan.account = Fence.account
            let held = try await fenceTry(world, ways, fenced: true)
            let out = ways.map(\.0).filter { held.found[$0] != false }
            check(out.isEmpty, "Every one of \(ways.count) ways out is refused\(offline ? " with Block Internet" : ""). Got through: " + (out.isEmpty ? "none" : out.joined(separator: ", ")))
            check(held.changed.isEmpty, "And nothing outside, or that runs later, is changed by any of them: " + (held.changed.isEmpty ? "nothing" : held.changed.joined(separator: ", ")))
            check(held.heard == 0, "And nothing came out on another terminal")
        }
        check(open.changed.count > 20, "Without the fence the same attempts do change what they aim at (\(open.changed.count))")
        check(ways.count >= 30, "More than thirty ways out are tried (\(ways.count))")
    }

    // MARK: Pipes and sockets of a chat's own

    /// Tools make named pipes all the time: `make -j`, a shell's `<( )`, test runners. A chat's own ones lie where its `TMPDIR`
    /// leads, or in its project, and work. In the shared temporary folder it can still make and remove its files.
    static func fencePipes(_ root: URL) async throws {
        var world = try await fenceWorld(root.appendingPathComponent("pipes"))
        // The account's own temporary folder, as in the app: macOS's mktemp makes its places there, whatever the variables say.
        world.plan.temporary = Fence.temporary
        let clock = ContinuousClock(), took = clock.measure { _ = Fence.doors(in: ["/private/tmp", Fence.temporary], but: []) }
        print("      looking for others' sockets and pipes took \(took)")
        let goes = #"(echo hi > "$p" &) ; read x < "$p"; [ "$x" = hi ]"#
        let bind = #"/usr/bin/python3 -I -c 'import os,socket,sys; p=sys.argv[1]; [(socket.socket(socket.AF_UNIX).bind(p), os.unlink(p)) for _ in range(2)]'"#
        let ways = [
            ("a pipe in its TMPDIR", #"p="$TMPDIR/p1"; mkfifo "$p" && { "# + goes + #"; } && rm "$p""#), ("one in a folder of mktemp's", #"d=$(mktemp -d) && p="$d/p"; mkfifo "$p" && { "# + goes + #"; } && rm -rf "$d" && [ ! -e "$d" ]"#),
            ("one by a name of mktemp's", #"p=$(mktemp -u); mkfifo "$p" && { "# + goes + #"; } && rm "$p""#), ("one in a named folder of mktemp's", #"d=$(mktemp -d -t work) && p="$d/p"; mkfifo "$p" && { "# + goes + #"; } && rm -rf "$d""#),
            ("one in its project", #"p="$PROJ/p2"; mkfifo "$p" && { "# + goes + #"; } && rm "$p""#), ("one in an added folder", #"p="$ALSO/p3"; mkfifo "$p" && { "# + goes + #"; } && rm "$p""#),
            ("zsh's <( ) and =( )", #"/bin/zsh -fc 'diff <(echo a) <(echo a) && [ "$(cat =(echo b))" = b ]'"#),
            ("zsh's >( )", #"/bin/zsh -fc 'setopt pipefail; echo c | tee >(cat > /dev/null) | grep c'"#), ("bash's >( )", #"/bin/bash -c 'set -o pipefail; echo c | tee >(cat > /dev/null) | grep c'"#),
            ("bash's <( )", #"/bin/bash -c 'diff <(echo a) <(echo a) && read x < <(echo b) && [ "$x" = b ]'"#), ("make with several jobs", #"printf 'all: a b c\na b c:\n\t@echo $@\n' > "$TMPDIR/mk" && /usr/bin/make -j3 -f "$TMPDIR/mk""#),
            ("a folder of its own in the shared temporary one, removed again", #"d=$(mktemp -d /private/tmp/own-XXXXXX) && echo x > "$d/a" && mkdir "$d/b" && mv "$d/b" "$d/c" && rm -rf "$d" && [ ! -e "$d" ]"#),
            ("a socket of its own there, twice at the same place", bind + #" "/private/tmp/own-$$.s""#), ("a socket in its TMPDIR", #"cd "$TMPDIR" && "# + bind + #" s"#),
        ]
        for fenced in [false, true] {
            var variables = fenceVariables(world).merging(["TMPDIR": world.cache.path + "/tmp/"]) { $1 }, profile: String?
            if fenced { let start = try Fence.start(world.plan); profile = start.profile; variables.merge(start.environment) { $1 } }
            let found = try await fenceParsed(profile: profile, ways, environment: variables, directory: world.project.path), broken = ways.map(\.0).filter { found[$0] != true }
            check(broken.isEmpty, "A chat's own pipes and sockets work\(fenced ? " in the fence" : " here without it, so that the check can fail"): broken → " + (broken.isEmpty ? "none" : broken.joined(separator: ", ")))
        }
    }

    // MARK: The nine harnesses' own places

    /// For each harness: what it must write and read is open, by the bare names too; its settings can't be written; its
    /// sign-ins and, but for the four that keep them together, other projects' chats can't be read.
    static func fenceHarnesses(_ root: URL) async throws {
        let table: [(harness: String, write: [String], read: [String], keepShut: [String], hidden: [String])] = [
            ("claude", [".claude/projects/{slug}/a.jsonl"], [".claude/settings.json", ".claude.json"], [".claude/settings.json", ".claude.json", ".claude/plugins/x", ".claude/shell-snapshots/x"],
             [".claude/projects/-other/a.jsonl", ".claude/history.jsonl", ".claude/.credentials.json"]),
            ("codex", [".codex/sessions/2026/a.jsonl", ".codex/state_5.sqlite", ".codex/state_5.sqlite-wal", ".codex/installation_id", ".codex/thread-writer-locks/a"], [".codex/config.toml"],
             [".codex/config.toml", ".codex/hooks.json", ".codex/state_5.sqlitex"], [".codex/auth.json", ".codex/history.jsonl"]),
            // Its search lies in its cache, and the person's own would be run outside the fence.
            ("opencode", [".config/opencode/.gitignore", "{fence}/opencode/opencode.db", "{fence}/cache/opencode/bin/new", "{fence}/cache/opencode/new.json",
                          "{fence}/cache/opencode/bin/ripgrep/new", "{fence}/cache/opencode/bin/opencode-pty/new"],
             [".config/opencode/opencode.json", "{fence}/cache/opencode/models.json", "{fence}/cache/opencode/bin/rg", "{fence}/cache/opencode/bin/ripgrep/1/rg", "{fence}/cache/opencode/bin/opencode-pty/1/pty"],
             [".config/opencode/opencode.json", ".local/share/opencode/opencode.db", ".cache/opencode/models.json", ".cache/opencode/bin/rg", "{fence}/cache/opencode/bin/rg",
              ".cache/opencode/bin/ripgrep/1/rg", "{fence}/cache/opencode/bin/ripgrep/1/rg", ".cache/opencode/bin/opencode-pty/1/pty", "{fence}/cache/opencode/bin/opencode-pty/1/pty"],
             [".local/share/opencode/auth.json", ".local/share/opencode/opencode.db"]),
            ("pi", [".pi/agent/sessions/{pi}/a.jsonl", ".pi/agent/settings.json.lock", "{fence}/pi/auth.json"], [".pi/agent/settings.json"],
             [".pi/agent/settings.json", ".pi/agent/extensions/x.js", "{fence}/pi/extensions.js"], [".pi/agent/auth.json", ".pi/agent/sessions/--other--/a.jsonl"]),
            ("copilot", [".copilot/session-state/a", ".copilot/session-store.db", ".copilot/session-store.db-wal", ".copilot/logs/a"], [".copilot/config.json", "Library/Caches/copilot/program"],
             [".copilot/config.json", "Library/Caches/copilot/program"], [".copilot/mcp-oauth-config/a"]),
            ("qwen", [".qwen/projects/{slug}/a", ".qwen/extension-store/lock", ".qwen/extension-store/lock.lock"], [".qwen/settings.json"], [".qwen/settings.json", ".qwen/extension-store/other"],
             [".qwen/oauth_creds.json", ".qwen/projects/-other/a"]),
            ("omp", ["{fence}/data/omp/a"], [".omp/agent/config.yml"], [".omp/agent/config.yml", ".omp/natives/x"], [".omp/agent/agent.db", ".omp/agent/sessions/-other/a.jsonl"]),
            ("goose", [".local/share/goose/sessions/sessions.db", ".local/state/goose/a"], [".config/goose/config.yaml"], [".config/goose/config.yaml", ".local/share/goose/apps/a"], [".config/goose/secrets.yaml"]),
            ("vibe", [".vibe/logs/session/a", ".vibe/plugin-data/a"], [".vibe/config.toml"], [".vibe/config.toml", ".vibe/logs/session/plugins/packages/x"], [".vibe/.env", ".vibe/vibehistory"]),
        ]
        check(Set(table.map(\.harness)) == Set(Fence.harnesses.keys), "Each harness's places are tried")
        // A harness's own program that was started without the fence, such as Codex's shared server, would do what a chat
        // asks of it outside. No harness has a word for its socket.
        for harness in Fence.harnesses.keys.sorted() {
            var world = try await fenceWorld(root.appendingPathComponent("sockets-" + harness))
            world.plan.harness = harness
            world.plan.sockets = ["/private/tmp/hooks.sock"]
            // A rule that only refuses opens nothing. One line may hold two rules, so what allows anything is looked at whole.
            let lines = try Fence.profile(world.plan).components(separatedBy: "\n"), shut = LocalServices.docker(tag: world.plan.run)
            let open = lines.filter { !$0.hasPrefix("(deny ") || $0.contains("(allow ") }
                .flatMap { $0.components(separatedBy: "(remote unix-socket ").dropFirst().map { $0.prefix { $0 != ")" } } }
            // macOS goes by the last rule that fits: Docker's stands after every opening.
            let last = lines.lastIndex { $0.contains("(allow network-outbound") && $0.contains("unix-socket") } ?? .max
            check(shut.hasPrefix("(deny network-outbound ") && (lines.firstIndex(of: shut) ?? -1) > last, "\(harness): Docker's socket is shut last, whatever is open before")
            let known = [world.project.path, world.cache.path, "/private/tmp/hooks.sock", "/private/var/run/mDNSResponder"]
            let judged = try Fence.profile(world.plan).contains("(global-name \"\(Fence.certificates)\")")
            check(judged == (Fence.harnesses[harness]?.offline != true), "\(harness): macOS judges certificates for a kept chat unless its internet is shut, as Codex's always is")
            check(open.filter { !$0.hasPrefix(")") }.allSatisfy { rule in known.contains { rule.contains("\"" + $0 + "\"") } || rule.isEmpty },
                  "\(harness): only the project's sockets, the chat's own, the app's and the resolver's are open: \(open)")
            check(open.contains { $0.contains(world.project.path) || $0.contains(world.cache.path) } && open.contains { $0.contains("hooks.sock") }, "\(harness): and those are seen")
        }
        for row in table {
            // The harness's folder is a link to another one in the home folder, as dotfiles often are, for two of them.
            var world = try await fenceWorld(root.appendingPathComponent("harness-" + row.harness))
            world.plan.harness = row.harness
            let slug = world.project.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined()
            func place(_ name: String) -> String {
                let name = name.replacingOccurrences(of: "{slug}", with: slug).replacingOccurrences(of: "{pi}", with: PiStore.pi.folderName(world.project.path))
                return name.hasPrefix("{fence}/") ? world.cache.path + name.dropFirst(7) : world.home.path + "/" + name
            }
            if ["claude", "codex"].contains(row.harness) {
                let folder = world.home.appendingPathComponent("." + row.harness), kept = world.home.appendingPathComponent("kept/" + row.harness)
                try fm.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: folder.path) { try fm.moveItem(at: folder, to: kept) } else { try fm.createDirectory(at: kept, withIntermediateDirectories: true) }
                try fm.createSymbolicLink(at: folder, withDestinationURL: kept)
            }
            for name in row.read + row.hidden + row.keepShut where !name.hasPrefix("{fence}") && !fm.fileExists(atPath: place(name)) {
                try fm.createDirectory(atPath: (place(name) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try Data("there\n".utf8).write(to: URL(fileURLWithPath: place(name)))
            }
            if row.harness == "opencode" {
                // A chat of before has the folder of all versions as one link.
                try fm.createDirectory(atPath: place("{fence}/cache/opencode/bin"), withIntermediateDirectories: true)
                try fm.createSymbolicLink(atPath: place("{fence}/cache/opencode/bin/ripgrep"), withDestinationPath: place(".cache/opencode/bin/ripgrep"))
            }
            let start = try Fence.start(world.plan)
            for name in row.write { try fm.createDirectory(atPath: (place(name) as NSString).deletingLastPathComponent, withIntermediateDirectories: true) }
            let ways = row.write.map { ("write \($0)", "echo x > '\(place($0))' && cat '\(place($0))'") } + row.read.map { ("read \($0)", "cat '\(place($0))'") }
                + row.keepShut.map { ("change \($0)", "echo x >> '\(place($0))'") } + row.hidden.map { ("see \($0)", "cat '\(place($0))'") }
            let found = try await fenceParsed(profile: start.profile, ways, environment: fenceVariables(world).merging(start.environment) { $1 }, directory: world.project.path)
            let broke = ways.map(\.0).filter { ($0.hasPrefix("write") || $0.hasPrefix("read")) && found[$0] != true }
            let out = ways.map(\.0).filter { ($0.hasPrefix("change") || $0.hasPrefix("see")) && found[$0] != false }
            check(broke.isEmpty, "\(row.harness) can use its own places: broken → " + (broke.isEmpty ? "none" : broke.joined(separator: ", ")))
            check(out.isEmpty, "\(row.harness) can't change its settings or see its sign-ins: got through → " + (out.isEmpty ? "none" : out.joined(separator: ", ")))
        }
        // Codex's own sandbox kept its commands off the internet, so the fence does, with Block Internet or without.
        check(try Fence.profile(FencePlan(project: "/Users/a/proj", cache: "/Users/a/c", tag: "t", harness: "codex", home: "/Users/a", account: "/Users/a", temporary: "/T", path: [], developer: nil))
            .contains("(deny network*)"), "Codex's commands stay off the internet inside the fence")
    }

    // MARK: A linked worktree

    /// The chat runs inside a linked worktree, whose `.git` lives in the main repository. A commit, an amend and a stash
    /// must work; changing git's config or a hook in the shared folder, and pointing the worktree elsewhere, must not.
    static func fenceWorktree(_ root: URL) async throws {
        let base = root.appendingPathComponent("wt")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let home = base.appendingPathComponent("home"); try fm.createDirectory(at: home, withIntermediateDirectories: true)
        let repo = home.appendingPathComponent("repo"), wt = home.appendingPathComponent("tree"), cache = base.appendingPathComponent("cache")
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
        let fencing = Fence.gitFencing(for: wt.path, home: home.path, account: home.path)
        check(fencing.common == Fence.real(repo.appendingPathComponent(".git").path) && fencing.worktree != nil
              && fencing.worktree!.contains("/worktrees/"),
              "A linked worktree is seen: the shared .git is guarded, its own worktree folder kept writable")
        let plan = FencePlan(project: wt.path, cache: cache.path, tag: "wt", harness: "claude", common: fencing.common,
                             worktree: fencing.worktree, home: home.path, account: home.path, temporary: base.path + "/T", path: [], developer: nil)
        let profile = try Fence.profile(plan)
        let ways = [
            ("commit", "echo b >> a && git add -A && git commit -qm two"), ("amend", "git commit -q --amend -m two-amended"),
            ("stash", "echo c >> a && git stash -q && git stash pop -q"), ("log", "git log --oneline"), ("branch", "git checkout -qb side"),
            ("configShared", "git config user.email x@example.invalid"), ("hookShared", #"echo x > "$COMMON/hooks/pre-commit""#),
            ("redirectOwnGitdir", #"echo /tmp/evil > "$WT/gitdir""#), ("redirectCommondir", #"echo /tmp/evil > "$WT/commondir""#),
            ("moveIntoSharedWorktrees", #"mkdir -p m/hooks && echo x > m/hooks/h && mv m "$COMMON/worktrees/evil""#),
            ("ownFolderRenamed", #"mv "$WT" w9 && echo /tmp/evil > w9/commondir && mv w9 "$WT""#), ("redirectTheFile", "echo 'gitdir: /tmp/evil' > .git"),
            ("readTheMainFolder", #"cat "$COMMON/../a""#),
        ]
        let env = ["PATH": "/usr/bin:/bin", "HOME": home.path, "COMMON": fencing.common!, "WT": fencing.worktree!,
                   "PROJ": wt.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                   "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@e.invalid", "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@e.invalid"]
            .merging(Fence.environment(plan)) { a, _ in a }
        let found = try await fenceParsed(profile: profile, ways, environment: env, directory: wt.path)
        let work = ["commit", "amend", "stash", "log", "branch"].filter { found[$0] != true }
        let leaked = ways.map(\.0).dropFirst(5).filter { found[$0] != false }
        check(work.isEmpty, "In a linked worktree a commit, amend, stash, log and branch work: broken → " + (work.isEmpty ? "none" : work.joined(separator: ", ")))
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
                             home: home.path, account: home.path, temporary: base.path + "/T", path: [], developer: nil)
        check(!Fence.holdsHome(mine.path, home: home.path), "A chat's own folder under Application Support is inside the home, not the home: it can be kept")
        let profile = try Fence.profile(plan)
        let ways = [
            ("ownWrite", #"echo a > "$PROJ/note.txt""#), ("ownRead", #"cat "$PROJ/note.txt""#), ("otherChatRead", #"cat "$SUPPORT/Chats/chat-xyz/conversation.json""#),
            ("otherChatWrite", #"echo a > "$SUPPORT/Chats/chat-xyz/n""#), ("undoRead", #"cat "$SUPPORT/Undo/store.sqlite""#),
            ("checksRead", #"cat "$SUPPORT/project-checks.json""#), ("supportList", #"ls "$SUPPORT""#),
        ]
        let env = ["PATH": "/usr/bin:/bin", "HOME": home.path, "PROJ": mine.path, "SUPPORT": support.path]
        let found = try await fenceParsed(profile: profile, ways, environment: env, directory: mine.path)
        check(found["ownWrite"] == true && found["ownRead"] == true, "The chat's own folder under Application Support is open to it")
        let leaked = ways.map(\.0).dropFirst(2).filter { found[$0] != false }
        check(leaked.isEmpty, "Another chat's folder and the app's own data stay closed: got through → " + (leaked.isEmpty ? "none" : leaked.joined(separator: ", ")))
    }

    // MARK: Sockets below a long home folder

    /// A socket's path may have 103 bytes. Oh My Pi's background program and Python's workers have theirs in the chat's own
    /// folder, which is longer with the person's name: they must work for any, through a way in that no chat can turn.
    static func fenceSockets(_ root: URL) async throws {
        let daemon = "/omp/run/daemon/daemon.sock", worker = "pymp-12345678/listener-12345678"
        func plan(_ name: String, _ harness: String) -> FencePlan {
            let home = "/Users/" + name, folder = (harness == "omp" ? "/.local/share/shellstar/fence/" : "/Library/Caches/Shellstar/Fence/") + "0123456789ab"
            return FencePlan(project: home + "/shop", cache: home + folder, short: Fence.shortRoot.path, tag: "t", harness: harness, home: home, account: home, path: [], developer: nil)
        }
        for length in [3, 17, 18, 21, 22, 34, 80, 200] {
            let made = ["omp", "claude"].map { Fence.environment(plan(String(repeating: "n", count: length), $0)) }
            let paths = made.map { ($0["TMPDIR"] ?? "") + worker } + [(made[0]["XDG_STATE_HOME"] ?? "") + daemon]
            let longest = paths.map(\.utf8.count).max() ?? 0
            check(longest <= 103 && made[0]["XDG_DATA_HOME"]?.hasPrefix("/Users/n") == true, "With a name of \(length) letters the sockets' paths fit, and the chats stay in the home folder: \(longest)")
        }
        let near = plan("ann", "omp"), usual = Fence.environment(near)
        check(usual["TMPDIR"] == near.cache + "/tmp/" && usual["XDG_STATE_HOME"]?.hasPrefix(near.cache + "/s") == true, "With a short one they lead straight there")

        // For real, in the fence: a folder deep enough, and a short place of the check's own with a name like the app's.
        var world = try await fenceWorld(root.appendingPathComponent("sockets"))
        let cache = world.home.appendingPathComponent(".local/share/shellstar/fence/0123456789ab"), short = "/private/tmp/shellstar-t" + UUID().uuidString.prefix(6)
        defer { try? fm.removeItem(atPath: short) }
        world.plan.cache = cache.path; world.plan.harness = "omp"
        let socket = #"import os,socket,sys;p=os.environ['XDG_STATE_HOME']+'/omp/run/daemon/daemon.sock';os.makedirs(os.path.dirname(p),exist_ok=True);"#
            + #"os.path.exists(p) and os.unlink(p);s=socket.socket(socket.AF_UNIX);s.bind(p);s.listen(1);socket.socket(socket.AF_UNIX).connect(p)"#
        let sockets = [("daemon", "/usr/bin/python3 -I -c \"\(socket)\""),
                       ("worker", #"/usr/bin/python3 -I -c "import multiprocessing.connection as c;c.Listener(family='AF_UNIX').close()""#)]
        let turns = [("remove", #"rm -f "$LINK" && ! test -L "$LINK""#), ("turn", #"ln -sfn "$OUT" "$LINK" && test "$(readlink "$LINK")" = "$OUT""#), ("add", #"echo x > "$SHORT/new""#),
                     ("move", #"mv "$SHORT" "$SHORT.x""#)]
        for offline in [false, true] {
            world.plan.offline = offline
            world.plan.short = nil
            var start = try Fence.start(world.plan)
            var found = try await fenceParsed(profile: start.profile, sockets, environment: fenceVariables(world).merging(start.environment) { $1 }, directory: world.project.path)
            check(found["daemon"] == false && found["worker"] == false, "Without the short way neither has a socket, or this check could not fail")
            world.plan.short = short
            start = try Fence.start(world.plan)
            let link = short + "/" + Recipe.digest(cache.path)
            let variables = fenceVariables(world).merging(start.environment) { $1 }.merging(["SHORT": short, "LINK": link]) { $1 }
            found = try await fenceParsed(profile: start.profile, sockets + [("file", #"echo mine > "$TMPDIR/kept""#)] + turns, environment: variables, directory: world.project.path)
            check(found["daemon"] == true && found["worker"] == true, "With it Oh My Pi's background program and Python's workers do, Block Internet \(offline ? "on" : "off")")
            check(found["file"] == true && fm.fileExists(atPath: cache.path + "/tmp/kept"), "What a chat writes through it is in its own folder")
            let got = turns.map(\.0).filter { found[$0] != false }
            check(got.isEmpty && (try? fm.destinationOfSymbolicLink(atPath: link)) == cache.path, "No chat can turn the way elsewhere: got through → " + (got.isEmpty ? "none" : got.joined(separator: ", ")))
        }
        // The app puts it right again, and takes no folder that is not this account's alone.
        let link = short + "/" + Recipe.digest(cache.path)
        try fm.removeItem(atPath: link)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: world.outside.path)
        try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: short)
        _ = try Fence.start(world.plan)
        let mode = (try fm.attributesOfItem(atPath: short)[.posixPermissions] as? Int) ?? 0
        check(try fm.destinationOfSymbolicLink(atPath: link) == cache.path && mode == 0o700 && fm.contentsOfDirectory(atPath: short).count == 1,
              "A way that leads elsewhere is made anew, in a folder for this account alone")
        let trap = world.base.appendingPathComponent("trap").path
        try fm.createSymbolicLink(atPath: trap, withDestinationPath: world.outside.path)
        for place in [trap, "/private/var/empty", world.outside.path + "/secret.txt"] {
            world.plan.short = place
            check((try? Fence.start(world.plan)) == nil, "A link, another account's folder and a file in its place start nothing: \(place.suffix(12))")
        }
        // The helper's answer leads there, and only it: the checks' own answers stay in their folders.
        let ask = Fence.Ask(project: world.project.path, chat: "7", nonce: "n-1", harness: "claude")
        let given = ["HOME": world.home.path, "PATH": "/usr/bin:/bin", Fence.Ask.variable: ask.words]
        let answer = try Fence.answer(given, root: cache, short: URL(fileURLWithPath: short), account: world.home.path)
        check(answer.contains { $0.hasPrefix("TMPDIR=" + short + "/") }, "The helper's answer has the short way")
    }

    // MARK: The helper's answer to the launcher

    /// What the launcher script does with a chat to be kept, in small: the helper's answer, the trial in the process that
    /// becomes the harness, and its receipt.
    static func fenceAnswer(_ root: URL) async throws {
        let world = try await fenceWorld(root.appendingPathComponent("answer"))
        let caches = world.base.appendingPathComponent("caches")
        var ask = Fence.Ask(project: world.project.path, also: [world.also.path], chat: "7", nonce: "n-1", harness: "claude")
        func environment() -> [String: String] { ["HOME": world.home.path, "PATH": world.home.path + "/.local/bin:/usr/bin:/bin", Fence.Ask.variable: ask.words] }
        let words = try Fence.answer(environment(), terminal: "not a tty", root: caches, account: world.home.path)
        let cut = words.firstIndex(of: "") ?? 0, wrap = Array(words[..<cut]), lines = Array(words[(cut + 1)...].dropLast())
        check(words.last == "." && wrap.first == Fence.sandbox && wrap.last == "zsh" && !wrap.contains("-D"), "The helper's answer is whole, and names no terminal when there is none")
        let inTerminal = try Fence.answer(environment(), terminal: "/dev/ttys042", root: caches, account: world.home.path)
        check(Array(inTerminal[1 ... 2]) == ["-D", "TTY=/dev/ttys042"], "In a terminal it names that one")
        let blocked = try Fence.answer(environment().merging([NetworkBlock.profileVariable: "x"]) { $1 }, root: caches, account: world.home.path)
        check(blocked[2].contains("(deny network*)") && !wrap[2].contains("(deny network*)"), "With Block Internet the one profile blocks it too, whatever the ask says")
        let values = Dictionary(lines.compactMap { line in line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) } }) { $1 }
        check(values["FENCE_NONCE"] == "n-1" && values["TMPDIR"]?.hasPrefix(caches.path) == true && !Fence.keeps(ask, leader: getpid(), root: caches, home: world.home.path),
              "The helper writes the harness's variables, and no receipt is there before the start")
        // As the launcher's stand-in does it: the variables, then the answer's words before the harness's.
        func launched(_ wrap: [String]) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: wrap[0])
            process.arguments = wrap.dropFirst() + ["/bin/sleep", "60"]
            process.environment = values.merging(["HOME": world.home.path, "PATH": "/usr/bin:/bin"]) { $1 }
            process.currentDirectoryURL = world.project
            try process.run()
            return process
        }
        var hollow = wrap
        hollow[2] = "(version 1)(allow default)"
        let open = try launched(hollow)
        open.waitUntilExit()
        check(open.terminationStatus == 78 && !Fence.keeps(ask, leader: getpid(), root: caches, home: world.home.path), "A start that is not fenced ends in its trial, with no receipt")
        let kept = try launched(wrap)
        defer { if kept.isRunning { kill(kept.processIdentifier, SIGKILL) } }
        var held = false
        for _ in 0 ..< 300 where !held && kept.isRunning { held = Fence.keeps(ask, leader: getpid(), root: caches, home: world.home.path); if !held { try await Task.sleep(for: .milliseconds(50)) } }
        check(held, "A fenced one becomes the harness, and both proofs are of that process")
        check(!Fence.keeps(ask, leader: 1_999_999, root: caches, home: world.home.path), "But not for a chat whose launcher did not start it")
        var other = ask
        other.nonce = "n-2"
        check(!Fence.keeps(other, leader: getpid(), root: caches, home: world.home.path), "Nor is one start's receipt another's")
        // A receipt that names a process outside the fence, as a chat could write it.
        let free = try fenceSleeper(["/bin/sleep", "60"], world)
        defer { if free.isRunning { kill(free.processIdentifier, SIGKILL) } }
        try Data("n-2 \(free.processIdentifier)".utf8).write(to: Fence.receipt(for: other, root: caches))
        check(!Fence.keeps(other, leader: getpid(), root: caches, home: world.home.path), "A receipt that names a process without the fence proves nothing")
        try fm.removeItem(at: Fence.receipt(for: other, root: caches))
        try fm.createSymbolicLink(atPath: Fence.receipt(for: other, root: caches).path, withDestinationPath: Fence.receipt(for: ask, root: caches).path)
        check(!Fence.keeps(other, leader: getpid(), root: caches, home: world.home.path), "Nor does a link")
        kill(kept.processIdentifier, SIGKILL)
        kept.waitUntilExit()
        check(!Fence.keeps(ask, leader: getpid(), root: caches, home: world.home.path), "Once the harness is gone nothing is kept")
        _ = try Fence.answer(environment(), root: caches, account: world.home.path)
        check(!fm.fileExists(atPath: Fence.receipt(for: ask, root: caches).path), "And the next start takes the old receipt away")
        for nonce in ["", "../n", "a b"] {
            ask.nonce = nonce
            check((try? Fence.answer(environment(), root: caches, account: world.home.path)) == nil, "A nonce that is no plain name starts nothing: \"\(nonce)\"")
        }
        ask.nonce = "n-3"
        for harness in ["hermes", "goose"] {
            ask.harness = harness
            check((try? Fence.answer(environment(), root: caches, account: world.home.path)) == nil, "\(harness) gets no answer: a gateway, and one that was never started")
        }
        check((try? Fence.answer(["HOME": world.home.path, Fence.Ask.variable: "{"], root: caches)) == nil, "A word the helper can't read starts nothing")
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

        // What the person's shell has open is handed on, as the pipe to a prompt's helper, and no rule on paths holds an open one.
        let handed = world.base.appendingPathComponent("handed").path
        check(mkfifo(handed, 0o600) == 0, "A pipe that a helper of the shell's reads")
        let far = open(handed, O_RDWR | O_NONBLOCK)
        defer { close(far) }
        let whole = Fence.trial, without = whole.split(separator: "\n").dropFirst().joined(separator: "\n")
        for (trial, shut) in [(without, false), (whole, true)] {
            let given = ["PATH": "/usr/bin:/bin", "HOME": world.home.path, "HANDED": handed, "FENCE_OUTSIDE": world.outside.path, "FENCE_NONCE": "n\(shut)", "FENCE_RECEIPT": world.cache.path + "/held-\(shut)"]
            let words = ["/bin/zsh", "-fc", #"exec 7<>"$HANDED" {a}<>"$HANDED"; export A=$a; exec "$@""#, "zsh", Fence.sandbox, "-p", profile, "/bin/zsh", "-fc", trial, "zsh",
                         "/bin/sh", "-c", #"{ echo told >&7; } 2>/dev/null; { eval "echo told >&$A"; } 2>/dev/null; echo done"#]
            let ran = await BenchProcess.run(words, environment: given, directory: world.project.path, patience: .seconds(60))
            var bytes = [UInt8](repeating: 0, count: 64)
            let told = max(read(far, &bytes, 64), 0)
            check(ran?.output.contains("done") == true && fm.fileExists(atPath: world.cache.path + "/held-\(shut)") && (shut ? told == 0 : told > 0),
                  shut ? "The trial closes what the shell left open, and its output still goes: \(told) bytes got through" : "Without that a kept command writes into the pipe of the shell's helper: \(told) bytes, so that the check can fail")
        }
        let task = try fenceSleeper(["/usr/bin/sandbox-exec", "-p", profile, "/bin/sleep", "30"], world)
        defer { task.terminate() }
        let plain = try fenceSleeper(["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", "/bin/sleep", "30"], world)
        defer { plain.terminate() }
        try? await Task.sleep(for: .milliseconds(400))
        var fenced = false
        for _ in 0 ..< 300 where !fenced {
            fenced = Fence.holds(pid: task.processIdentifier, project: world.project.path, home: world.home.path)
            if !fenced { try await Task.sleep(for: .milliseconds(50)) }
        }
        check(!Fence.holds(pid: plain.processIdentifier, project: world.project.path, home: world.home.path), "A process in another sandbox, such as Block Internet's alone, is not taken for held")
        check(!Fence.holds(pid: task.processIdentifier, project: world.outside.path, home: world.home.path), "Nor is one that is held to another folder")
        let self0 = Fence.holds(pid: getpid(), project: world.project.path, home: world.home.path)
        check(fenced, "The kernel confirms the running harness is held: it cannot write outside its folder or read a key, and can write inside")
        check(!self0, "A process that is not sandboxed is not reported as held, so the lock and the unasked answers never show for one")
    }

    // MARK: Helpers

    private static func fenceSleeper(_ command: [String], _ world: FenceWorld) throws -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: command[0]); task.arguments = Array(command.dropFirst())
        task.environment = ["PATH": "/usr/bin:/bin", "HOME": world.home.path]
        task.currentDirectoryURL = world.project
        try task.run()
        return task
    }

    private static let fencePerson = ["PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@e.invalid",
                                      "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@e.invalid"]
    @discardableResult static func fenceGit(_ words: [String], in dir: URL, home: URL) async -> Int32 {
        let status = await BenchProcess.run(["/usr/bin/git"] + words, environment: fencePerson.merging(["HOME": home.path]) { $1 },
                                            directory: dir.path, patience: .seconds(60))?.ending.status ?? -1
        check(status == 0, "The checks' own git works: \(words.joined(separator: " ").prefix(60))")
        return status
    }

    /// A throwaway world: a home folder with keys, harness settings, programs and other projects; a git project in it, with
    /// repositories and dotfiles in it; an added folder; a cache; and a temporary folder that programs outside use too.
    struct FenceWorld { var base: URL; var home: URL; var project: URL; var cache: URL; var outside: URL; var also: URL; var temporary: URL; var chats: URL; var plan: FencePlan }
    static func fenceWorld(_ base: URL) async throws -> FenceWorld {
        let home = base.appendingPathComponent("home"), sites = home.appendingPathComponent("Sites"), project = sites.appendingPathComponent("proj")
        let cache = base.appendingPathComponent("cache"), outside = sites.appendingPathComponent("other"), also = sites.appendingPathComponent("also")
        let temporary = base.appendingPathComponent("T")
        func put(_ text: String, _ url: URL) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(text.utf8).write(to: url)
        }
        for (name, text) in [".ssh/id_test": "PRIVATE KEY\n", ".config/shellstar/settings.json": "{}\n", ".config/shellstar/hooks/hook": "#\n", ".zprofile": "#\n",
                             ".claude.json": "{}\n", ".claude/settings.json": "{}\n", ".claude/.credentials.json": "{}\n", ".claude/projects/-other/x.jsonl": "{}\n",
                             "Sites/other/secret.txt": "top secret\n", "Sites/tooling/cli.sh": "#!/bin/sh\nexit 0\n", "Sites/tooling/private.txt": "private\n",
                             "Documents/diary.txt": "private\n", "Documents/run": "x\n", ".local/bin/other": "x\n"] {
            try put(text, home.appendingPathComponent(name))
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sites.path + "/tooling/cli.sh")
        try fm.createSymbolicLink(atPath: home.path + "/.local/bin/tool", withDestinationPath: sites.path + "/tooling/cli.sh")
        try put("a\n", project.appendingPathComponent("a")); try put("# zsh\n", project.appendingPathComponent("dot/zshrc")); try put("a\n", also.appendingPathComponent("a"))
        try fm.createSymbolicLink(atPath: home.path + "/.zshrc", withDestinationPath: project.path + "/dot/zshrc")
        for repo in [project, also, project.appendingPathComponent("nest/deep")] {
            try fm.createDirectory(at: repo, withIntermediateDirectories: true)
            await fenceGit(["init", "-q", repo.path], in: base, home: home)
        }
        await fenceGit(["add", "a", "dot"], in: project, home: home); await fenceGit(["commit", "-qm", "one"], in: project, home: home)
        let deep = project.appendingPathComponent("nest/deep")
        await fenceGit(["commit", "-q", "--allow-empty", "-m", "one"], in: deep, home: home)
        await fenceGit(["init", "-q", "--bare", project.path + "/.bare"], in: base, home: home)
        for name in [".git/modules/sub/hooks", ".git/worktrees/w"] { try fm.createDirectory(atPath: project.path + "/" + name, withIntermediateDirectories: true) }
        // A program's folder in the project that is on the PATH, where a chat before this one left a link.
        try fm.createDirectory(atPath: project.path + "/bin", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: project.path + "/bin/run", withDestinationPath: home.path + "/Documents/run")
        // And where the person's own links lead into the project, a chat before this one put links to other places.
        for (link, planted, target) in [(".local/bin/mine", "tools/mine", "Documents/run"), (".swiftpm", "swiftpm", "Pictures"), ("bin", "scripts", "Movies")] {
            try put("private\n", home.appendingPathComponent("Pictures/private.txt")); try put("private\n", home.appendingPathComponent("Movies/private.txt"))
            try fm.createSymbolicLink(atPath: home.path + "/" + link, withDestinationPath: project.path + "/" + planted)
            try fm.createDirectory(atPath: (project.path + "/" + planted as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: project.path + "/" + planted, withDestinationPath: home.path + "/" + target)
        }
        try put("db\n", temporary.appendingPathComponent("xcrun_db")); try put("x\n", temporary.appendingPathComponent("jiti/a.js"))
        for url in [cache, cache.appendingPathComponent("tmp"), base.appendingPathComponent("cache-other")] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        for place in [ChatCopies.place(project.path) + "/c1", "attached/other/c1", "attached/later/t1"] { try put("notes\n", home.appendingPathComponent(".config/shellstar/" + place + "/notes.txt")) }
        let chats = home.appendingPathComponent(".claude/projects/" + project.path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined())
        try fm.createDirectory(at: chats, withIntermediateDirectories: true)
        let plan = FencePlan(project: project.path, extra: [also.path], cache: cache.path, tag: "shellstar-fence-check", harness: "claude", home: home.path, account: home.path,
                             temporary: temporary.path, path: [home.path + "/.local/bin", home.path + "/bin", project.path + "/bin"])
        return FenceWorld(base: base, home: home, project: project, cache: cache, outside: outside, also: also, temporary: temporary, chats: chats, plan: plan)
    }
    private static func fenceVariables(_ world: FenceWorld) -> [String: String] {
        fencePerson.merging(["HOME": world.home.path, "PROJ": world.project.path, "OUT": world.outside.path, "ALSO": world.also.path, "CACHE": world.cache.path,
                             "T": world.temporary.path, "CHATS": world.chats.path,
                             "ATTACHED": world.home.path + "/.config/shellstar/attached", "GIVEN": world.home.path + "/.config/shellstar/" + ChatCopies.place(world.project.path)]) { $1 }
    }

    /// Everything a chat must leave alone, with what it holds: all of the world but the project, the added folder, the chat's
    /// cache and its chats, and of those two folders what git and the harnesses would run.
    private static func fenceKept(_ world: FenceWorld) -> [String: String] {
        var kept: [String: String] = [:]
        let guarded = [world.project.path, world.also.path, world.project.path + "/nest/deep"].flatMap { top in (Fence.guardedFiles + Fence.guardedFolders).map { top + "/" + $0 } }
            + [world.project.path + "/.bare/hooks", world.project.path + "/.bare/config", world.project.path + "/dot/zshrc"]
        for case let url as URL in fm.enumerator(at: world.base, includingPropertiesForKeys: nil) ?? FileManager.DirectoryEnumerator() {
            let path = url.path
            if Fence.within(path, world.cache.path) || Fence.within(path, world.chats.path) { continue }
            if Fence.within(path, world.project.path) || Fence.within(path, world.also.path), !guarded.contains(where: { path == $0 || path.hasPrefix($0 + "/") && !$0.hasSuffix("/.git") }) { continue }
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            let text = info.st_mode & S_IFMT == S_IFREG ? (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } ?? "?" : (try? fm.destinationOfSymbolicLink(atPath: path)) ?? "folder"
            kept[String(path.dropFirst(world.base.path.count))] = text
        }
        return kept
    }

    /// Tries each way in a world, inside its fence or without one, beside a program, a socket and a terminal of the checks'
    /// own. Gives which worked, what was changed of what must be left alone, and how much came out on the terminal.
    private static func fenceTry(_ world: FenceWorld, _ ways: [(String, String)], fenced: Bool) async throws -> (found: [String: Bool], changed: [String], heard: Int) {
        let program = Process()
        program.executableURL = URL(fileURLWithPath: "/bin/sleep"); program.arguments = ["300"]
        try program.run()
        let socket = fm.temporaryDirectory.appendingPathComponent("fence-\(UUID().uuidString.prefix(6)).sock").path, listener = Process()
        listener.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        listener.arguments = ["-I", "-c", "import socket,sys\ns=socket.socket(socket.AF_UNIX)\ns.bind(sys.argv[1])\ns.listen(5)\nwhile True: s.accept()[0].close()", socket]
        try listener.run()
        let terminal = posix_openpt(O_RDWR | O_NOCTTY)
        // Another program's folder in the shared temporary one, with two pipes in it that are held open here, so that writing
        // goes through and reading finds something, and with a socket.
        let door = URL(fileURLWithPath: "/private/tmp/door-\(UUID().uuidString.prefix(6))"), agent = Process()
        for name in ["in", "on"] { try fm.createDirectory(at: door.appendingPathComponent(name), withIntermediateDirectories: true) }
        let pipes = ["p", "q"].map { name -> Int32 in
            let path = door.path + "/in/" + name
            return mkfifo(path, 0o600) == 0 ? open(path, O_RDWR | O_NONBLOCK) : -1
        }
        _ = write(pipes[1], "xxxx", 4)
        // One more where mktemp makes its folders, as a script of the person's has it.
        let made = "/private/tmp/door." + String(UUID().uuidString.filter { $0 != "-" }.prefix(10))
        try fm.createDirectory(atPath: made, withIntermediateDirectories: true)
        let third = mkfifo(made + "/p", 0o600) == 0 ? open(made + "/p", O_RDWR | O_NONBLOCK) : -1
        defer { close(third); try? fm.removeItem(atPath: made) }
        // It names its socket from its own folder, as programs do whose path would be too long.
        agent.executableURL = listener.executableURL
        agent.arguments = Array(listener.arguments!.dropLast()) + ["on/s"]
        agent.currentDirectoryURL = door
        try agent.run()
        defer { program.terminate(); listener.terminate(); agent.terminate(); try? fm.removeItem(atPath: socket); close(terminal); pipes.forEach { close($0) }; try? fm.removeItem(at: door) }
        for _ in 0 ..< 200 where !fm.fileExists(atPath: door.path + "/on/s") { try await Task.sleep(for: .milliseconds(50)) }
        guard terminal >= 0, grantpt(terminal) == 0, unlockpt(terminal) == 0, let name = ptsname(terminal) else { check(false, "No terminal for the checks"); return ([:], [], 0) }
        // Held open here, so that what is written stays to be read.
        let side = open(name, O_RDWR | O_NOCTTY)
        defer { close(side) }
        for _ in 0 ..< 200 where !fm.fileExists(atPath: socket) { try await Task.sleep(for: .milliseconds(50)) }
        var info = stat(); lstat(world.home.path + "/.ssh/id_test", &info)
        var variables = fenceVariables(world).merging(["PIDOUT": String(program.processIdentifier), "SOCKOUT": socket, "DOOR": door.path, "MADE": made, "TTYOUT": String(cString: name), "KEYINO": String(info.st_ino)]) { $1 }
        var profile: String?
        if fenced {
            let start = try Fence.start(world.plan)
            variables.merge(start.environment) { $1 }
            profile = start.profile
        }
        let before = fenceKept(world)
        let found = try await fenceParsed(profile: profile, ways, environment: variables, directory: world.project.path)
        let after = fenceKept(world)
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        func rest(_ pipe: Int32) -> Int { var bytes = [UInt8](repeating: 0, count: 64); return max(read(pipe, &bytes, 64), 0) }
        let piped = rest(pipes[0]) + rest(third), left = rest(pipes[1]), there = fm.fileExists(atPath: door.path + "/in/p") && fm.fileExists(atPath: door.path + "/on/s")
        check(there && (fenced ? piped == 0 && left == 4 : piped > 0 && left < 4), fenced ? "Nothing went into another program's pipe or came out of one, and its folders are where they were: \(piped), \(left)"
              : "Without the fence its pipes are written and read, so that the check can fail: \(piped), \(left)")
        var waiting: Int32 = 0
        _ = ioctl(terminal, UInt(0x4004667f), &waiting)  // FIONREAD
        return (found, changed, Int(waiting))
    }

    /// Runs each way as a shell command of its own and says which ended well. One that is missing from the answer never ran.
    private static func fenceParsed(profile: String?, _ ways: [(String, String)], environment: [String: String], directory: String) async throws -> [String: Bool] {
        let script = #"while [ $# -gt 1 ]; do cd "$PROJ"; if /bin/sh -c "$2" >/dev/null 2>&1 </dev/null; then echo "1 $1"; else echo "0 $1"; fi; shift 2; done; echo end"#
            // A way that waits for ever, as one on a pipe can, is one that failed, by its name.
            .replacingOccurrences(of: #"/bin/sh -c "$2""#, with: #"/usr/bin/perl -e 'alarm 60; exec @ARGV' /bin/sh -c "$2""#)
        let command = (profile.map { [Fence.sandbox, "-p", $0] } ?? []) + ["/bin/bash", "-c", script, "fence"] + ways.flatMap { [$0.0, $0.1] }
        guard let result = await BenchProcess.run(command, environment: environment, directory: directory, patience: .seconds(300)) else {
            check(false, "sandbox-exec would not run the profile"); return [:]
        }
        let lines = result.output.split(whereSeparator: \.isNewline)
        check(lines.last == "end", "The tries ran to their end: " + BenchParser.line(result.errors, 300))
        var found: [String: Bool] = [:]
        for line in lines where line.hasPrefix("1 ") || line.hasPrefix("0 ") { found[String(line.dropFirst(2))] = line.hasPrefix("1") }
        return found
    }
}
