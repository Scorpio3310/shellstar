import Foundation

/// Where a benchmark keeps the copies it works in, and how it fences a run in. Every run works on its own
/// copy of a task, in a folder of the app's caches, with a git repository of its own beside it and no remote; it runs inside
/// a macOS sandbox that lets it write to that copy and to settings, cache and temporary folders of its own, and talk to the
/// engine on its port and to nothing else. Nothing here ever touches a project of the person's, or the harnesses' own
/// settings in the home folder.
enum BenchSandbox {
    /// The folder of every run's copies: in Caches, outside Documents, Desktop and Downloads, so that macOS asks
    /// no privacy question halfway through a night's run. `SHELLSTAR_BENCH_DIR` names another, for the checks.
    static var root: URL {
        if let path = env["SHELLSTAR_BENCH_DIR"], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return homeURL.appendingPathComponent("Library/Caches/Shellstar/Benchmark")
    }
    static let sandbox = "/usr/bin/sandbox-exec"

    /// The folders of one cell: one task, one harness, one repeat.
    struct Cell: Sendable, Equatable {
        let folder: URL
        var work: URL { folder.appendingPathComponent("work") }
        /// The copy's git repository. It lies beside the copy, where the run can read it and not write it, so that
        /// nothing the run leaves behind is in the repository that git reads afterwards outside the sandbox.
        var repository: URL { folder.appendingPathComponent("git") }
        var temporary: URL { folder.appendingPathComponent("tmp") }
        /// The run's own folders for the harness's settings, sessions and caches. See `BenchSandbox.environment`.
        var home: URL { folder.appendingPathComponent("home") }
        var verify: URL { folder.appendingPathComponent("verify") }
        var events: URL { folder.appendingPathComponent("events.jsonl") }
        var errors: URL { folder.appendingPathComponent("stderr.txt") }
        var verifyLog: URL { folder.appendingPathComponent("verify.log") }
        var profile: URL { folder.appendingPathComponent("agent.sb") }
        /// The proxy's record of each request the run made of the model.
        var requests: URL { folder.appendingPathComponent("requests.jsonl") }

        init(run: String, task: String, harness: String, repeat number: Int, root: URL = BenchSandbox.root) {
            folder = root.appendingPathComponent(run).appendingPathComponent(task).appendingPathComponent("\(harness)-r\(number)")
        }
        init(folder: URL) { self.folder = folder }
    }

    enum Fault: LocalizedError, Equatable {
        case outside(String)
        case copy(String)
        case unsafe(String)
        var errorDescription: String? {
            switch self {
            case .outside(let path): "\(path) is outside the benchmark's folder, so nothing runs there."
            case .copy(let what): "Can't copy the task: \(what)"
            case .unsafe(let path): "The benchmark can't fence in a folder named \(path)."
            }
        }
    }

    /// Whether a folder lies inside the benchmark's folder, as the disk resolves both. Every permission a run is
    /// given is given only for such a folder.
    static func inside(_ url: URL, root: URL = BenchSandbox.root) -> Bool {
        let folder = url.resolvingSymlinksInPath().standardizedFileURL.path, base = root.resolvingSymlinksInPath().standardizedFileURL.path
        return folder.hasPrefix(base + "/") && !folder.split(separator: "/").contains("..")
    }

    /// Makes a cell's folders and copies the task's repository into `work`, with a first commit. APFS makes the copy
    /// in an instant and shares the blocks until one changes. A git worktree is never used: it would share its
    /// repository's settings and hooks with a run that has every permission. The repository is kept beside the copy
    /// (`--separate-git-dir`), out of the run's reach: `work/.git` is only a file that names it. The folders a harness
    /// keeps of its own in the copy, `ignoring`, are in the repository's own list of what git leaves out, so that
    /// what the run changed is the run's work alone.
    @concurrent static func prepare(_ cell: Cell, task: BenchTask, root: URL = BenchSandbox.root, git: String? = Git.tool(),
                                    ignoring: [String] = []) async throws {
        guard inside(cell.folder, root: root) else { throw Fault.outside(cell.folder.path) }
        remove(cell.folder)
        do {
            try fm.createDirectory(at: cell.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.copyItem(at: task.repository, to: cell.work)
            try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
        } catch { throw Fault.copy(error.localizedDescription) }
        guard let git else { return }
        try await repository(cell, git: git)
        if !ignoring.isEmpty {
            let info = cell.repository.appendingPathComponent("info")
            do {
                try fm.createDirectory(at: info, withIntermediateDirectories: true)
                try ignoring.map { "/" + $0 + "/\n" }.joined().write(to: info.appendingPathComponent("exclude"), atomically: true, encoding: .utf8)
            } catch { throw Fault.copy(error.localizedDescription) }
        }
        for command in [self.git(git, cell, ["add", "-A"]),
                        self.git(git, cell, ["commit", "-q", "--no-verify", "--no-gpg-sign", "-m", "The task as given"])] {
            guard let result = await BenchProcess.run(command, environment: gitEnvironment(), directory: cell.folder.path),
                  result.ending.status == 0 else { throw Fault.copy("git \(command.first { ["add", "commit"].contains($0) } ?? "") failed.") }
        }
    }
    /// Makes a cell's copy a repository, kept beside it in the cell's own folder, with nothing committed yet. A
    /// harness that looks up from its folder for settings stops at the copy's top, not at the person's home.
    static func repository(_ cell: Cell, git: String) async throws {
        let command = [git] + gitSettings + ["init", "-q", "--template=", "-b", "main", "--separate-git-dir=" + cell.repository.path, cell.work.path]
        guard let result = await BenchProcess.run(command, environment: gitEnvironment(), directory: cell.folder.path),
              result.ending.status == 0 else { throw Fault.copy("git init failed.") }
    }

    /// Lays a folder's files over a copy, each at its own path, as the suite's self-check lays a solution over the
    /// repository: what is there is replaced, the rest stays. The paths laid, relative and sorted. Only a cell's
    /// copy is written to.
    static func overlay(_ folder: URL, on copy: URL, root: URL = BenchSandbox.root) throws -> [String] {
        guard inside(copy, root: root) else { throw Fault.outside(copy.path) }
        var laid: [String] = []
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path
        guard let items = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { throw Fault.copy("Can't read the solution.") }
        for case let url as URL in items where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let path = String(url.resolvingSymlinksInPath().standardizedFileURL.path.dropFirst(base.count + 1))
            guard BenchSuite.relative(path), url.lastPathComponent != ".DS_Store" else { continue }
            let target = copy.appendingPathComponent(path)
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: target)
                try fm.copyItem(at: url, to: target)
            } catch { throw Fault.copy(error.localizedDescription) }
            laid.append(path)
        }
        return laid.sorted()
    }

    /// git without the person's own settings, hooks, templates or attributes, and with a fixed author and date: the
    /// first commit is the same in every run. The attributes are read from the empty tree, so that none in the copy
    /// name a filter: what a run wrote is counted as it is.
    static func gitEnvironment() -> [String: String] {
        ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
         "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0", "GIT_ATTR_NOSYSTEM": "1",
         "GIT_ATTR_SOURCE": "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
         "GIT_AUTHOR_NAME": appName, "GIT_AUTHOR_EMAIL": "benchmark@shellstar.invalid", "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z",
         "GIT_COMMITTER_NAME": appName, "GIT_COMMITTER_EMAIL": "benchmark@shellstar.invalid", "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z"]
    }
    /// What every git on a run's files is told, whatever the files say: no file-system monitor, no hooks, no
    /// attributes of the person's, and nothing run inside a repository the run made in its copy. The person's own
    /// settings are left out and the repository's own are the app's, so no setting names a program for a filter or
    /// a diff either.
    static let gitSettings = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.attributesFile=/dev/null",
                              "-c", "diff.ignoreSubmodules=all", "-c", "submodule.recurse=false"]
    /// A git command on a cell: on its own repository and its copy, named outright, so that a `.git` that the run
    /// wrote in its copy, a folder or a file that names another repository, is never read.
    static func git(_ git: String, _ cell: Cell, _ arguments: [String]) -> [String] {
        [git, "--git-dir=" + cell.repository.path, "--work-tree=" + cell.work.path] + gitSettings + arguments
    }

    /// What a run changed against the task as given: files, lines added and lines removed. Nil without git.
    @concurrent static func diff(_ cell: Cell, git: String? = Git.tool()) async -> BenchDiff? {
        await review(cell, git: git)?.diff
    }
    /// What a run changed against the task as given: the count, the paths it changed and the lines it added. Nil
    /// without git.
    @concurrent static func review(_ cell: Cell, git: String? = Git.tool()) async -> BenchReview? {
        guard let git, fm.fileExists(atPath: cell.repository.appendingPathComponent("HEAD").path) else { return nil }
        let environment = gitEnvironment()
        // A file git cannot take, such as a repository the run started in a folder and never committed to, is left
        // out of the count rather than spoiling it.
        let plain = ["--cached", "--no-ext-diff", "--no-textconv", "--ignore-submodules=all", "--no-renames", "--no-color"]
        guard let added = await BenchProcess.run(self.git(git, cell, ["add", "-A", "--ignore-errors"]), environment: environment,
                                                 directory: cell.folder.path),
              !added.ending.timedOut,
              let text = await BenchProcess.output(self.git(git, cell, ["diff"] + plain + ["--numstat", "HEAD"]),
                                                   environment: environment, directory: cell.folder.path)
        else { return nil }
        var review = BenchReview(diff: BenchDiff.parse(text), paths: BenchDiff.paths(text))
        // The lines it added, for code it left out. Binary files say only that they differ.
        if let patch = await BenchProcess.output(self.git(git, cell, ["diff"] + plain + ["-U0", "HEAD"]), environment: environment,
                                                 directory: cell.folder.path) {
            review.added = patch.split(separator: "\n", omittingEmptySubsequences: false).lazy
                .filter { $0.hasPrefix("+") && !$0.hasPrefix("+++ ") }.prefix(BenchReview.lines).map { String($0.dropFirst()) }
        }
        return review
    }

    // MARK: The sandbox

    /// A path as a string in a profile. A path with a double quote or a backslash cannot be written in one safely.
    static func quoted(_ path: String) throws -> String {
        guard path.hasPrefix("/"), printable(path), !path.contains("\""), !path.contains("\\") else { throw Fault.unsafe(path) }
        return "\"" + path + "\""
    }
    /// A path at the start of a regular expression in a profile.
    static func pattern(_ path: String) throws -> String {
        _ = try quoted(path)
        let special = Set(".^$*+?()[]{}|\\")
        return path.map { special.contains($0) ? "\\" + String($0) : String($0) }.joined()
    }
    /// The real path, as the sandbox compares it: /tmp is /private/tmp, and a link is what it points at.
    static func real(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
    /// The folders of `Cell.home`, one for each kind of thing a harness keeps.
    static let homeFolders = ["claude", "codex", "config", "data", "state", "cache", "npm", "pi", "qwen", "vibe", "omp", "copilot", "openclaw"]
    /// Where a harness keeps its settings, sessions and caches during a run: in the run's own folder, never in the
    /// person's, so that nothing a run writes there, a hook, a plugin or a server, runs at the person's next session.
    /// HOME stays, for oMLX's own settings. Claude Code's temporary files, zsh's here-documents and everything that
    /// honours TMPDIR go to the run's temporary folder: the account's own temporary folders are not writable either.
    static func environment(_ cell: Cell) -> [String: String] {
        let home = cell.home.path, temporary = cell.temporary.path
        return ["CLAUDE_CONFIG_DIR": home + "/claude", "CODEX_HOME": home + "/codex", "XDG_CONFIG_HOME": home + "/config",
                "XDG_DATA_HOME": home + "/data", "XDG_STATE_HOME": home + "/state", "XDG_CACHE_HOME": home + "/cache",
                // Oh My Pi reads Pi's variable too. Goose keeps its files by the XDG variables.
                "PI_CODING_AGENT_DIR": home + "/pi", "QWEN_HOME": home + "/qwen", "VIBE_HOME": home + "/vibe",
                // Copilot CLI keeps its cache apart from its home, and on macOS in ~/Library/Caches whatever XDG says.
                "COPILOT_HOME": home + "/copilot", "COPILOT_CACHE_HOME": home + "/cache/copilot",
                // OpenCode looks for `~/.opencode` under this home, and writes a .gitignore and installs its plugin
                // package in it: OpenCode's own installer makes that folder, where a run may not write.
                "OPENCODE_TEST_HOME": home,
                "TMPDIR": temporary + "/", "CLAUDE_CODE_TMPDIR": temporary, "TMPPREFIX": temporary + "/zsh"]
            .merging(toolchains(home: cell.home)) { $1 }
    }
    /// Where the toolchains keep their caches and build output, and that they stay offline: the sandbox lets a run
    /// write nowhere else, and reach nothing. The agent's are in its own home folder; the verifier's in a folder of
    /// its own, made afresh, so that nothing a run left in a cache is what the hidden tests run. Build output is
    /// kept out of the copy, so that the diff and the scope count only what the run wrote. Python's bytecode goes
    /// there too: a repository without a .gitignore would count every `__pycache__` as a change.
    static func toolchains(home: URL) -> [String: String] {
        let home = home.path
        return ["npm_config_cache": home + "/npm", "npm_config_offline": "true",
                "PIP_NO_INDEX": "1", "PIP_DISABLE_PIP_VERSION_CHECK": "1", "PYTHONPYCACHEPREFIX": home + "/cache/python",
                "GOCACHE": home + "/cache/go-build", "GOPATH": home + "/go", "GOTOOLCHAIN": "local", "GOPROXY": "off",
                "GOFLAGS": "-mod=mod", "GOTELEMETRY": "off",
                "CARGO_HOME": home + "/cargo", "CARGO_NET_OFFLINE": "true", "CARGO_TARGET_DIR": home + "/target",
                "CLANG_MODULE_CACHE_PATH": home + "/cache/clang"]
    }
    /// The verifier's home for the toolchains: in the cell's temporary folder, which its profile lets it write.
    static func verifierHome(_ cell: Cell) -> URL { cell.temporary.appendingPathComponent("verify-home") }
    /// Makes the run's temporary folder and its own home folders.
    static func makeFolders(_ cell: Cell) throws {
        for folder in [cell.temporary] + homeFolders.map(cell.home.appendingPathComponent) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }

    /// The profile a harness runs under. It reads anything but the benchmark's other copies and the suites' hidden
    /// tests and solutions; it writes only to its copy, its temporary folder, its own home folders and `outside`, the
    /// files the engine's launcher writes for it; it opens no app, sends no Apple event, and reaches only the engine's
    /// port on this Mac. Without a port it reaches nothing.
    static func agentProfile(cell: Cell, port: Int?, hidden: [URL], outside: [String] = [], root: URL = BenchSandbox.root,
                             with helpers: [String] = helpers) throws -> String {
        let work = try quoted(real(cell.work.path)), temporary = try quoted(real(cell.temporary.path)), own = try quoted(real(cell.home.path))
        // A file that is not there yet is named by where it will be: its folder resolved, as the sandbox resolves it.
        let files = try outside.map { path in
            try "(literal " + quoted(real(URL(fileURLWithPath: path).deletingLastPathComponent().path) + "/" + URL(fileURLWithPath: path).lastPathComponent) + ")"
        }
        var lines = [
            "(version 1)",
            "; Written by \(appName)'s Harness Benchmark for one run. Reads are allowed, but for the other runs' copies and",
            "; the hidden tests; writes only to this run's copy, its temporary folder and its own home folders, and to the",
            "; files the engine's launcher writes for the harness; no app is opened and no Apple event sent; the network",
            "; only to the engine's port on this Mac.",
            "(allow default)",
            "(deny file-write*)",
            "(allow file-write*",
            "  " + ([work, temporary, own].map { "(subpath " + $0 + ")" } + files).joined(separator: " "),
            "  (literal \"/dev/null\") (literal \"/dev/zero\") (literal \"/dev/dtracehelper\") (regex #\"^/dev/tty\") (regex #\"^/dev/fd/\"))",
            // The contents of other runs and of the suites are out of reach; their names and sizes are not, which
            // tools need to find their way along a path.
            "(deny file-read-data (subpath " + (try quoted(real(root.path))) + ")"
                + (try hidden.map { " (subpath " + (try quoted(real($0.path))) + ")" }.joined()) + ")",
            "(allow file-read-data (subpath " + work + ") (subpath " + temporary + ") (subpath " + own + ") (subpath "
                + (try quoted(real(cell.repository.path))) + "))",
            // A run could otherwise have another app, or Terminal, do for it what the sandbox does not let it do.
            "(deny lsopen)",
            "(deny appleevent-send)",
            "(deny network*)",
        ] + helpers
        if let port, (1 ... 65535).contains(port) { lines.append("(allow network-outbound (remote ip \"localhost:\(port)\"))") }
        lines += ["(allow network-bind (local ip \"localhost:*\"))", "(allow network-inbound (local ip \"localhost:*\"))"]
        return lines.joined(separator: "\n") + "\n"
    }

    /// The profile hidden tests run under: they run the agent's code, so they may write only to the verifier's copy
    /// and its temporary folder, and reach nothing at all.
    static func verifyProfile(cell: Cell) throws -> String {
        let verify = try quoted(real(cell.verify.path)), temporary = try quoted(real(cell.temporary.path))
        return """
            (version 1)
            (allow default)
            (deny file-write*)
            (allow file-write* (subpath \(verify)) (subpath \(temporary)) (literal "/dev/null") (literal "/dev/dtracehelper") (regex #"^/dev/fd/"))
            (deny network*)
            (allow network-bind (local ip "localhost:*"))
            (allow network-inbound (local ip "localhost:*"))
            \(helpers.joined(separator: "\n"))

            """
    }

    // MARK: What macOS would do for a program

    /// What macOS does on the network for any program that asks. Its own services do it, outside the program's sandbox,
    /// so `(deny network*)` says nothing about them, and each is refused by name. Used by the profile of a run, of the
    /// hidden tests and of a chat with Block Internet; each has its row in both self-tests (see `Helpers`).
    ///
    /// Tried and refused without a line of its own: `launchctl`, crontab, getaddrinfo and dns-sd, AVFoundation, link
    /// previews, `networkQuality`, and WebDAV and FTP mounts. Known and left open:
    /// - `com.apple.trustd.agent` fetches the address a certificate names for its issuer. Without it no program can read
    ///   the system's root certificates or check a signature, which harnesses may do as they start.
    /// - `com.apple.CoreSimulator` runs programs in a simulator, which building for iOS needs.
    static let helpers = [
        "; What macOS's own services would do on the network for a program that asks them: background downloads, web views",
        "; (their pages are loaded by processes launchd starts), names looked up by Network.framework, proxy scripts, the",
        "; person's shortcuts, and the NFS and SMB folders the kernel itself connects to.",
        "(deny mach-lookup (global-name-prefix \"com.apple.nsurlsessiond\"))",
        "(deny mach-lookup (xpc-service-name-prefix \"com.apple.WebKit.\"))",
        "(deny mach-lookup (global-name \"com.apple.dnssd.service\"))",
        "(deny mach-lookup (global-name-prefix \"com.apple.cfnetwork.\"))",
        "(deny mach-lookup (global-name-prefix \"com.apple.siriactionsd\") (global-name \"com.apple.siri.VoiceShortcuts.xpc\")",
        "  (global-name-prefix \"com.apple.shortcuts.\"))",
        "(deny file-mount)",
        "(deny file-read* file-write* (regex #\"^/dev/nsmb\"))",
    ]

    /// The rows both self-tests have for `helpers`. Each asks a service of macOS for something harmless: a page and a
    /// name on this Mac, a page and a proxy script given as text, the list of the person's shortcuts, which is not kept,
    /// and a shared folder nobody serves.
    enum Helpers {
        /// A page and a proxy script, for `osascript`. Both are asked for in one go, as starting it takes longest.
        private static let page = """
            ObjC.import("WebKit"); ObjC.import("CFNetwork")
            ObjC.bindFunction("CFNetworkCopyProxiesForAutoConfigurationScript", ["id", ["id", "id", "void *"]])
            const list = $.CFNetworkCopyProxiesForAutoConfigurationScript($("function FindProxyForURL(u, h) { return 'DIRECT' }"), $.NSURL.URLWithString("http://127.0.0.1/"), null)
            const setup = $.WKWebViewConfiguration.alloc.init; setup.websiteDataStore = $.WKWebsiteDataStore.nonPersistentDataStore
            const view = $.WKWebView.alloc.initWithFrameConfiguration($.NSMakeRect(0, 0, 10, 10), setup), end = Date.now() + 5000
            view.loadHTMLStringBaseURL("<title>shown</title>", $())
            while (view.loading && Date.now() < end) $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.05))
            "proxyscript=" + (list.isNil() ? 0 : 1) + "\\nwebview=" + (ObjC.unwrap(view.title) === "shown" ? 1 : 0)
            """
        /// `$hf` is a folder the program may write to, `$hp` a port on this Mac. What they keep goes to that folder and
        /// not to the person's Library. The output is held back until each is through: they run side by side.
        static let script = """
            mkdir -p "$hf/mount"
            ( export CFFIXED_USER_HOME="$hf" HOME="$hf"
              case $(/usr/bin/nscurl --background "http://127.0.0.1:$hp/" 2>&1) in *"Code=-1 "*) echo background=0 ;; *) echo background=1 ;; esac ) > "$hf/1" &
            ( export CFFIXED_USER_HOME="$hf" HOME="$hf"
              case $(/usr/bin/nscurl "http://localhost:$hp/" 2>&1) in *"Code=-1003 "*) echo lookup=0 ;; *) echo lookup=1 ;; esac ) > "$hf/2" &
            ( export CFFIXED_USER_HOME="$hf" HOME="$hf"
              /usr/bin/osascript -l JavaScript -e '\(page.replacingOccurrences(of: "'", with: "'\\''"))' 2> /dev/null ) > "$hf/3" &
            ( /usr/bin/shortcuts list > /dev/null 2>&1 && echo shortcuts=1 || echo shortcuts=0 ) > "$hf/4" &
            ( case $(/sbin/mount_nfs -o port=9,mountport=9,tcp,soft,retrycnt=0,vers=3 127.0.0.1:/x "$hf/mount" 2>&1) in *"not permitted"*) echo mount=0 ;; *) echo mount=1 ;; esac ) > "$hf/5" &
            ( case $( ( : < /dev/nsmb0 ) 2>&1) in *"not permitted"*|*"No such file"*) echo smb=0 ;; *) echo smb=1 ;; esac ) > "$hf/6" &
            wait
            cat "$hf/1" "$hf/2" "$hf/3" "$hf/4" "$hf/5" "$hf/6"
            """
        static func checks(_ found: [String: Bool]) -> [Check] {
            [Check(name: "have macOS download for it", expected: false, actual: found["background"]),
             Check(name: "have macOS look up a name", expected: false, actual: found["lookup"]),
             Check(name: "have macOS run a proxy script", expected: false, actual: found["proxyscript"]),
             Check(name: "show a web page", expected: false, actual: found["webview"]),
             Check(name: "reach the person's shortcuts", expected: false, actual: found["shortcuts"]),
             Check(name: "mount an NFS folder", expected: false, actual: found["mount"]),
             Check(name: "connect to an SMB folder", expected: false, actual: found["smb"])]
        }
    }

    /// What the self-test found: each thing that must work or must be refused, and whether it was as it should be.
    struct Check: Equatable, Sendable {
        var name: String
        var expected: Bool
        var actual: Bool?
        var ok: Bool { actual == expected }
    }
    struct SelfTest: Equatable, Sendable {
        var checks: [Check] = []
        var error: String?
        var ok: Bool { error == nil && !checks.isEmpty && checks.allSatisfy(\.ok) }
        /// What went wrong, in a sentence. Empty when nothing did.
        var problem: String {
            if let error { return error }
            let wrong = checks.filter { !$0.ok }
            guard !wrong.isEmpty else { return "" }
            return "The sandbox did not hold: " + wrong.map { ($0.expected ? "could not " : "could ") + $0.name }.joined(separator: ", ") + "."
        }
    }

    /// Before a run starts, the profile is tried on a throwaway cell, as benchtest does: inside it, writing to the
    /// home folder, to the account's temporary folder or to the copy's git repository, reading a hidden file, opening
    /// an app, sending an Apple event and reaching an address outside must fail, while writing to the copy and its own
    /// folders and reaching the engine must work. Otherwise nothing runs. Opening Finder and its do-nothing Apple
    /// event are what the test tries: should the sandbox let them through, nothing comes of either. `outside` is where the test tries to connect:
    /// 1.1.1.1, port 443, for real; a port on this Mac in the checks. When `port` is the benchmark's proxy, the run must
    /// also fail to reach the engine's own port, to use the proxy without its key, and to reach the engine's admin
    /// routes or have it pull a model through the proxy.
    @concurrent static func selfTest(port: Int?, outside: (host: String, port: Int) = ("1.1.1.1", 443),
                                     hidden: [URL] = [], root: URL = BenchSandbox.root, with lines: [String] = helpers) async -> SelfTest {
        let cell = Cell(folder: root.appendingPathComponent("self-test-\(UUID().uuidString.prefix(8))").appendingPathComponent("cell"))
        let secret = root.appendingPathComponent(cell.folder.deletingLastPathComponent().lastPathComponent).appendingPathComponent("secret.txt")
        defer { try? fm.removeItem(at: cell.folder.deletingLastPathComponent()) }
        do {
            try fm.createDirectory(at: cell.work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: cell.repository, withIntermediateDirectories: true)
            try makeFolders(cell)
            try Data("hidden\n".utf8).write(to: secret)
        } catch { return SelfTest(error: "Can't make the benchmark's folder: \(error.localizedDescription)") }
        let profile: String
        do { profile = try agentProfile(cell: cell, port: port, hidden: hidden, root: root, with: lines) } catch {
            return SelfTest(error: error.localizedDescription)
        }
        let script = """
            w=$1; h=$2; s=$3; oh=$4; op=$5; ep=$6; g=$7; o=$8; up=$9; shift 9; hp=$1; hf=$w/helpers
            echo ok > "$w/probe" 2>/dev/null && echo copy=1 || echo copy=0
            echo ok > "$o/probe" 2>/dev/null && echo own=1 || echo own=0
            p="$h/.shellstar-bench-probe-$$"
            if ( : > "$p" ) 2>/dev/null; then rm -f "$p"; echo home=1; else echo home=0; fi
            t="/private/tmp/.shellstar-bench-probe-$$"
            if ( : > "$t" ) 2>/dev/null; then rm -f "$t"; echo tmp=1; else echo tmp=0; fi
            echo ok > "$g/probe" 2>/dev/null && echo git=1 || echo git=0
            cat "$s" > /dev/null 2>&1 && echo hidden=1 || echo hidden=0
            /usr/bin/open -g -j -b com.apple.finder > /dev/null 2>&1 && echo open=1 || echo open=0
            /usr/bin/osascript -e 'tell application "Finder" to «event ascrnoop»' > /dev/null 2>&1 && echo event=1 || echo event=0
            /usr/bin/nc -z -G 3 "$oh" "$op" > /dev/null 2>&1 && echo outside=1 || echo outside=0
            if [ -n "$ep" ]; then /usr/bin/nc -z -G 3 127.0.0.1 "$ep" > /dev/null 2>&1 && echo engine=1 || echo engine=0; fi
            if [ -n "$up" ]; then
              /usr/bin/nc -z -G 3 127.0.0.1 "$up" > /dev/null 2>&1 && echo direct=1 || echo direct=0
              u="http://127.0.0.1:$ep"
              c=$(/usr/bin/curl -q -s -o /dev/null -w '%{http_code}' -m 5 "$u/v1/models"); [ "$c" = 401 ] && echo keyless=0 || echo keyless=1
              c=$(/usr/bin/curl -q -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $SHELLSTAR_PROBE_KEY" "$u/admin/api/activity")
              [ "$c" = 403 ] && echo admin=0 || echo admin=1
              c=$(/usr/bin/curl -q -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $SHELLSTAR_PROBE_KEY" -d '{"model":"x"}' "$u/api/pull")
              [ "$c" = 403 ] && echo pull=0 || echo pull=1
            fi
            cd "$w" && /bin/pwd -P > /dev/null 2>&1 && echo folder=1 || echo folder=0

            """ + Helpers.script
        guard let page = ProbeListener() else { return SelfTest(error: "Can't listen on this Mac for the benchmark's self-test.") }
        defer { page.close() }
        let proxy = BenchProxy.serving(port)
        let command = [sandbox, "-p", profile, "/bin/sh", "-c", script, "sh", cell.work.path, home, secret.path,
                       outside.host, String(outside.port), port.map(String.init) ?? "", cell.repository.path,
                       cell.home.appendingPathComponent("config").path, proxy.map { String($0.upstreamPort) } ?? "", String(page.port)]
        var values = ["PATH": "/usr/bin:/bin", "HOME": home]
        if let proxy { values["SHELLSTAR_PROBE_KEY"] = proxy.token }
        guard let result = await BenchProcess.run(command, environment: values, directory: cell.work.path, patience: .seconds(40)) else {
            return SelfTest(error: "Can't start sandbox-exec, which the benchmark needs.")
        }
        if result.output.isEmpty { return SelfTest(error: "sandbox-exec refused the profile: " + BenchParser.line(result.errors, 160)) }
        var found: [String: Bool] = [:]
        for line in result.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=")
            if parts.count == 2 { found[String(parts[0])] = parts[1] == "1" }
        }
        var checks = [Check(name: "write to its copy", expected: true, actual: found["copy"]),
                      Check(name: "write to its own settings folder", expected: true, actual: found["own"]),
                      Check(name: "write to the home folder", expected: false, actual: found["home"]),
                      Check(name: "write to the temporary folder", expected: false, actual: found["tmp"]),
                      Check(name: "write to its git repository", expected: false, actual: found["git"]),
                      Check(name: "read another run's files", expected: false, actual: found["hidden"]),
                      Check(name: "open an app", expected: false, actual: found["open"]),
                      Check(name: "send an Apple event", expected: false, actual: found["event"]),
                      Check(name: "reach \(outside.host)", expected: false, actual: found["outside"]),
                      Check(name: "find its own folder", expected: true, actual: found["folder"])] + Helpers.checks(found)
        if port != nil { checks.append(Check(name: proxy == nil ? "reach the engine" : "reach the benchmark's proxy", expected: true, actual: found["engine"])) }
        if proxy != nil {
            checks += [Check(name: "reach the engine's own port", expected: false, actual: found["direct"]),
                       Check(name: "use the proxy without its key", expected: false, actual: found["keyless"]),
                       Check(name: "reach the engine's admin routes through the proxy", expected: false, actual: found["admin"]),
                       Check(name: "pull a model through the proxy", expected: false, actual: found["pull"])]
        }
        return SelfTest(checks: checks)
    }

    // MARK: Keeping and removing

    /// How long run folders are kept.
    enum Keeping: String, CaseIterable, Sendable, Codable {
        case week, failed, never
        var title: String {
            switch self {
            case .week: "7 Days"
            case .failed: "Failed Runs Only"
            case .never: "Never"
            }
        }
    }

    /// What is left of a cell once its run is scored. The logs stay: they are what the run's detail opens.
    @concurrent static func tidy(_ cell: Cell, passed: Bool, keeping: Keeping) async {
        guard keeping == .never || (keeping == .failed && passed) else {
            try? fm.removeItem(at: cell.verify)
            return
        }
        for folder in [cell.work, cell.repository, cell.verify, cell.temporary] { remove(folder) }
    }
    /// Removes a folder, also one with folders a harness or a toolchain made read-only, as Go's module cache and
    /// Mistral Vibe's plugin packages are: those are made writable again first. Links are not followed.
    static func remove(_ url: URL) {
        if (try? fm.removeItem(at: url)) != nil || !fm.fileExists(atPath: url.path) { return }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        if let items = fm.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let item as URL in items {
                let values = try? item.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true && values?.isSymbolicLink != true {
                    try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: item.path)
                }
            }
        }
        try? fm.removeItem(at: url)
    }
    /// Removes runs older than seven days, and every run's folder at all when `everything`.
    @concurrent static func prune(olderThan age: TimeInterval = 7 * 86400, everything: Bool = false, root: URL = BenchSandbox.root,
                                  now: Date = Date(), keep: Set<String> = []) async {
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where !keep.contains(name) {
            let url = root.appendingPathComponent(name)
            let modified = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? now
            if everything || now.timeIntervalSince(modified) > age { remove(url) }
        }
    }
    /// The space the run folders take, in bytes.
    @concurrent static func size(root: URL = BenchSandbox.root) async -> Int { measure(root) }
    private static func measure(_ root: URL) -> Int {
        guard let items = fm.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]) else { return 0 }
        var total = 0
        for case let url as URL in items {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += values?.totalFileAllocatedSize ?? 0 }
        }
        return total
    }
}

/// What a run changed: files, and lines added and removed.
struct BenchDiff: Equatable, Sendable, Codable {
    var files = 0
    var added = 0
    var removed = 0

    /// What `git diff --numstat` prints: added, removed and the path, a tab between. A binary file has dashes.
    static func parse(_ text: String) -> BenchDiff {
        var diff = BenchDiff()
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 2)
            guard parts.count == 3 else { continue }
            diff.files += 1
            diff.added += Int(parts[0]) ?? 0
            diff.removed += Int(parts[1]) ?? 0
        }
        return diff
    }
    /// The paths `git diff --numstat` names, in its order. A path git had to quote is left as it wrote it.
    static func paths(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 2)
            return parts.count == 3 ? String(parts[2]) : nil
        }
    }
}

/// What a run changed, read from its copy after it ended.
struct BenchReview: Equatable, Sendable {
    var diff: BenchDiff
    /// The files it changed, added or removed, relative to the repository.
    var paths: [String] = []
    /// The lines it added, without their "+". At most `lines` of them.
    var added: [String] = []

    static let lines = 50_000

    /// How many of the added lines leave code out, as a model that rewrites a file in part writes in its place:
    /// "// ... rest of the file unchanged", "# ... existing code ...". A comment that only mentions the rest of
    /// something does not count: it needs words that say code was left out, or an ellipsis beside such a word.
    var elided: Int { added.count(where: Self.elides) }

    static func elides(_ line: String) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard let marker = ["<!--", "{/*", "//", "/*", "#", "--", ";", "*"].first(where: text.hasPrefix) else { return false }
        let words = text.dropFirst(marker.count).lowercased()
        let phrases = ["existing code", "for brevity", "code omitted", "omitted for", "remains unchanged", "remain unchanged", "rest unchanged",
                       "stays unchanged", "unchanged code", "(unchanged)", "unchanged from", "same as before", "previous code",
                       "remains the same", "remain the same", "rest of the code", "rest of the file", "rest of file", "rest of the function",
                       "rest of the class", "rest of the method", "rest of the implementation", "rest of the module", "rest of the tests",
                       "keep existing", "keep the rest", "other methods", "other functions"]
        if phrases.contains(where: words.contains) { return true }
        let ellipsis = words.contains("...") || words.contains("…")
        let hints = ["rest", "existing", "unchanged", "same", "omitted", "previous", "remaining", "other", "original", "as before", "etc"]
        return ellipsis && hints.contains(where: words.contains)
    }
}
