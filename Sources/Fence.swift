import Foundation

// MARK: Keep to This Folder

/// A fence around one chat's harness and everything it starts: a macOS sandbox profile that lets the chat change files
/// only in its project and in temporary folders, and read nothing of the person's keys, other projects or the rest of
/// their home folder. The profile is built from a `FencePlan`, tried before it is trusted (`selfTest`), and checked on
/// the running process (`holds`) before the app says it holds or answers for the person. Fail closed: a protection that
/// can't be proved is off, and the app says so.
///
/// **The interface step 2 wires, and features 3 (`f-check`) and 5 (`f-merge`) read:**
///  - `Fence.command(for:folder:)` — the `sandbox-exec` prefix that keeps a program to a folder, with **no chat**. It
///    runs the folder's existing check or its git hooks fenced: reading and running what is already in the project is
///    allowed, only changing the project's `.git` settings and hooks, and leaving the folder, are refused. Nil when the
///    harness cannot be fenced or a path cannot be written safely.
///  - `Fence.profile(_:)` — the profile for a chat, from a `FencePlan`. With Block Internet, pass `offline: true`: one
///    profile holds both, as sandboxes don't nest. `NetworkBlock.environment`'s sockets go in `FencePlan.sockets`.
///  - `Fence.environment(harness:cache:)` and `Fence.makeCache(for:harness:)` — the chat's own caches, per project.
///  - `Fence.selfTest()` / `Fence.Trial` — the proof before a chat is kept; `Fence.holds(pid:project:)` — the proof on
///    the running process. The lock and the unasked answers come **only after both**, for this very process.
///  - `Fence.answersWithoutAsking(_:)` — which approvals "Don't Ask Inside the Folder" answers, always `.once`.
///  - `Fence.Store` (in `Store.swift`) — `project-fence.json`, keyed by the repository as instructions are.
///
/// The order of the rules matters, and the last one that matches wins. Read the profile top to bottom:
///  1. all writes refused, then allowed back for `/private/tmp`, the account's temporary folder, the project, the added
///     folders and the chat's own cache and temporary folder;
///  2. refused again: `.git`, its config, hooks, info, modules and worktrees, submodules' too; the harnesses' settings,
///     hooks, plugins and skills, for every harness, and `.vscode`, `.husky`, `.envrc` — the folder as well as the file,
///     so that `mkdir q; mv q .claude` cannot get past, and the whole `.git/modules` and `.git/worktrees` subpaths, so
///     that a prepared folder cannot be moved into them;
///  3. the contents of the home folder refused to reads, then allowed back for the project, the shell's start-up files,
///     git's settings and the tool folders on the `PATH`; the list of key files refused last, so they stay hidden even
///     inside a folder a tool may read. The app's own data (`~/Library/Application Support/\(appName)`) is closed by
///     this step too, but for the one chat whose project is its own folder under it (feature 9);
///  4. `user-preference-write`, signals to programs outside, opening an app and Apple events refused;
///  5. the network, when Block Internet is on too (one profile, as sandboxes don't nest); and macOS's services, all
///     refused but the handful a harness needs, which also closes the background `URLSession` and `WKWebView` ways out.
enum Fence {
    static let sandbox = "/usr/bin/sandbox-exec"
    /// The app's word to the launcher script: the profile the harness starts under. The script takes it off the
    /// environment and wraps the harness in `sandbox-exec -p "$SHELLSTAR_FENCE_PROFILE"` before it enters the project.
    static let profileVariable = "SHELLSTAR_FENCE_PROFILE"

    enum Fault: LocalizedError, Equatable {
        /// A path cannot be written in a profile safely (a quote, a backslash or a control character in it).
        case unsafe(String)
        /// The project is the home folder, or a folder that holds it: there is nothing to keep the chat out of.
        case home(String)
        var errorDescription: String? {
            switch self {
            case .unsafe(let path): "Keep to This Folder can't fence a folder named \(path), so the chat was not started."
            case .home(let path): "\(shortened(path)) holds your home folder, so there is nothing to keep the chat out of."
            }
        }
    }

    // MARK: The fence command for another feature (no chat) — settled for f-check and f-merge

    /// The `sandbox-exec` prefix that keeps a program to `folder`, for a harness that can be fenced, with no chat
    /// running. Feature 3 (`f-check`) runs the project's check under it; feature 5 (`f-merge`) runs commit and merge
    /// with the repository's hooks under it. What is already in the folder is read and run; only changing the project's
    /// git settings and hooks, and leaving the folder, are refused. `extra` are folders beside the project to open too;
    /// `offline` also blocks the internet. Nil when the harness cannot be fenced, the folder is or holds the home
    /// folder, or a path cannot be written in a profile.
    static func command(for harness: String, folder: String, extra: [String] = [], offline: Bool = false,
                        harnesses: [String: FenceHarness] = Fence.harnesses) -> [String]? {
        guard availability(harness, harnesses: harnesses).ok, !holdsHome(folder) else { return nil }
        let cache = (try? makeCache(for: folder, harness: harness, harnesses: harnesses)) ?? cacheFolder(for: folder)
        let git = gitFencing(for: folder)
        let plan = FencePlan(project: folder, extra: extra, cache: cache.path, tag: "", harness: harness,
                             common: git.common, worktree: git.worktree, offline: offline, harnesses: harnesses)
        guard let profile = try? profile(plan) else { return nil }
        return [sandbox, "-p", profile]
    }

    /// How to guard the git folder of `folder`: the shared `.git` to guard whole, and the project's own git folder when
    /// it sits under that shared one (a linked worktree or a submodule), whose data stays writable. Both nil when the
    /// project's `.git` is a plain folder inside it — then `guarded` covers it. Reads only the small `.git` and
    /// `commondir` files, starts no git.
    static func gitFencing(for folder: String) -> (common: String?, worktree: String?) {
        let proj = real(folder)
        guard let data = Git.directory(for: proj)?.standardizedFileURL.path else { return (nil, nil) }
        if real(data) == proj + "/.git" { return (nil, nil) }  // a plain repository; `guarded(proj)` holds it
        // The project's git folder is outside it: a linked worktree's `.git/worktrees/<name>` or a submodule's
        // `.git/modules/<path>`. `commondir` points at the shared `.git`; a self-contained submodule has none.
        let commondir = URL(fileURLWithPath: data).appendingPathComponent("commondir")
        let shared = (try? String(contentsOf: commondir, encoding: .utf8))?
            .split(whereSeparator: \.isNewline).first.map {
                real(URL(fileURLWithPath: String($0).trimmingCharacters(in: .whitespaces),
                         relativeTo: URL(fileURLWithPath: data)).path)
            }
        return (shared ?? real(data), shared == nil ? nil : real(data))
    }

    // MARK: Whether a harness can be fenced

    /// Whether a harness can be kept to a folder, and why not when it can't.
    enum Availability: Equatable, Sendable {
        case available
        /// Its needs outside the project are not proven in the VM yet: "Not available yet for Goose".
        case pending(String)
        /// It runs its tools in a gateway outside the chat, where a fence would not hold them.
        case gateway(String)

        var ok: Bool { self == .available }
    }
    /// The harnesses that run their tools in a gateway outside the chat (`NetworkHub.gap`): a fence would not hold them.
    static let gateway: Set<String> = ["hermes", "openclaw"]
    /// The harnesses whose needs outside the project are proven, for 1.0.0. The others wait for their VM list to go
    /// green, and the row says "Not available yet". The VM's `specs/1-vm.md` moves a harness here once its list holds.
    static let ready: Set<String> = ["claude", "codex", "pi", "opencode"]

    static func availability(_ harness: String, harnesses: [String: FenceHarness] = Fence.harnesses) -> Availability {
        if gateway.contains(harness) {
            return .gateway("\(Harness.named(harness).name) runs its tools in a gateway outside this chat, so a fence would not hold them.")
        }
        guard harnesses[harness] != nil, ready.contains(harness) else {
            return .pending("Keep to This Folder is not available yet for \(Harness.named(harness).name).")
        }
        return .available
    }

    // MARK: A folder that is or holds the home folder

    /// Whether `folder` is the home folder, or a folder that holds it: there is then nothing to keep the chat out of,
    /// and the fence is off. Compared as the disk resolves both, so a link to the home folder counts. A folder **inside**
    /// the home folder, such as a project-less chat's own folder under `Application Support`, is not home: it can be kept.
    static func holdsHome(_ folder: String, home: String = Fence.home, account: String = Fence.account) -> Bool {
        let folder = real(folder)
        for home in Set([home, account]) {
            let home = real(home)
            if folder == home || home.hasPrefix(folder == "/" ? "/" : folder + "/") { return true }
        }
        return false
    }

    // MARK: The home folders and the account temporary folder

    static var home: String { real(env["HOME"] ?? NSHomeDirectory()) }
    /// `HOME` can name a folder other than the account's own; the account's stays shut as well.
    static var account: String {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return home }
        return real(String(cString: dir))
    }
    /// `_CS_DARWIN_USER_TEMP_DIR`: the account's own temporary folder, which the fence leaves writable but for the
    /// app's and macOS's own folders in it.
    static var temporary: String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard size > 1, size <= buffer.count else { return "/private/tmp" }
        return real(String(decoding: buffer[..<(Int(size) - 1)].map { UInt8(bitPattern: $0) }, as: UTF8.self))
    }

    /// The real path, as the sandbox compares it: /tmp is /private/tmp, and a link is what it points at.
    static func real(_ path: String) -> String { BenchSandbox.real(path) }

    // MARK: Building the profile

    /// A path as a quoted string in a profile. A path with a double quote, a backslash or a control character cannot
    /// be written in one safely.
    static func quote(_ path: String) throws -> String {
        guard path.hasPrefix("/"), printable(path), !path.contains("\""), !path.contains("\\") else { throw Fault.unsafe(path) }
        return "\"" + path + "\""
    }
    /// A path escaped to stand at the start of a regular expression.
    static func pattern(_ path: String) throws -> String {
        _ = try quote(path)
        let special = Set(".^$*+?()[]{}|\\")
        return path.map { special.contains($0) ? "\\" + String($0) : String($0) }.joined()
    }
    private static func sub(_ path: String) throws -> String { "(subpath \(try quote(path)))" }
    private static func lit(_ path: String) throws -> String { "(literal \(try quote(path)))" }
    private static func rx(_ body: String) -> String { "(regex #\"\(body)\")" }

    /// The profile a chat runs under, built from its plan. Throws when a path cannot be written safely, or when the
    /// project is or holds the home folder.
    static func profile(_ plan: FencePlan) throws -> String {
        let proj = real(plan.project)
        guard !holdsHome(proj, home: plan.home, account: plan.account) else { throw Fault.home(proj) }
        let cache = real(plan.cache)
        let homes = Array(Set([real(plan.home), real(plan.account)])).sorted()
        let home = real(plan.home)
        let temp = real(plan.temporary)
        let common = plan.common.map(real)
        let tag = plan.tag
        let extra = plan.extra.map(real)
        let sockets = plan.sockets.map { socket -> String in
            let url = URL(fileURLWithPath: socket)
            return real(url.deletingLastPathComponent().path) + "/" + url.lastPathComponent
        }
        let no = "(with message \"\(tag)\")"
        let slug = proj.map { ("A" ... "Z").contains($0) || ("a" ... "z").contains($0) || ("0" ... "9").contains($0) ? String($0) : "-" }.joined()

        // The person's own programs from the PATH: of X/bin only the folders programs are kept in, never X whole, which
        // may hold a key beside them, nor the home folder itself; and the version managers by name.
        var tools: [String] = []
        func inHome(_ path: String) -> Bool { homes.contains { path.hasPrefix($0 + "/") } }
        func addTool(_ dir: String) {
            guard inHome(dir) else { return }
            var places = [dir]
            let base = URL(fileURLWithPath: dir).lastPathComponent
            if base == "bin" || base == "sbin" {
                let parent = URL(fileURLWithPath: dir).deletingLastPathComponent().path
                if !homes.contains(parent) {
                    places += ["lib", "libexec", "include", "share/man", "Cellar", "opt"].map { parent + "/" + $0 }
                }
            }
            for place in places where !tools.contains(place) { tools.append(place) }
        }
        for entry in plan.path.map({ $0.isEmpty ? "" : real($0) }) {
            guard inHome(entry) else { continue }
            addTool(entry)
            // A program there is often a link to where it is kept, as ~/.local/bin/node to ~/.local/node/bin/node.
            for name in (try? fm.contentsOfDirectory(atPath: entry)) ?? [] {
                let item = entry + "/" + name
                var info = stat()
                if lstat(item, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
                    addTool(URL(fileURLWithPath: real(item)).deletingLastPathComponent().path)
                }
            }
        }
        for home in homes {
            for name in ["/.nvm", "/.volta/tools", "/.fnm", "/.asdf", "/.pyenv", "/.rbenv", "/.rustup", "/.cargo/registry",
                         "/.cargo/git", "/.bun/install", "/.deno", "/.sdkman", "/go/pkg", "/.local/share/mise",
                         "/.local/share/uv", "/Library/pnpm"] where !tools.contains(home + name) { tools.append(home + name) }
        }
        let shell = homes.flatMap { home in
            ["/.gitconfig", "/.config/git", "/.gitignore", "/.gitignore_global", "/.zshenv", "/.zprofile", "/.zshrc",
             "/.zlogin", "/.profile", "/.bashrc", "/.bash_profile", "/.oh-my-zsh", "/.swiftpm", "/.agents",
             "/.CFUserTextEncoding", "/Library/Preferences/.GlobalPreferences.plist"].map { home + $0 }
        }
        // Secrets that lie inside a folder a tool may read. Last word of the profile's file rules, so they stay hidden.
        let secrets = homes.flatMap { home in
            ["/.ssh", "/.gnupg", "/.aws", "/.azure", "/.kube", "/.docker/config.json", "/.netrc", "/.git-credentials",
             "/.npmrc", "/.pypirc", "/.config/gh", "/.config/gcloud", "/.cargo/credentials.toml", "/.local/share/keyrings",
             "/.zsh_history", "/.bash_history", "/.zsh_sessions", "/Library/Keychains", "/.omlx/settings.json",
             "/.config/shellstar", "/.codex/auth.json", "/.claude/.credentials.json", "/.pi/agent/auth.json",
             "/.local/share/opencode/auth.json"].map { home + $0 }
        }

        // What git, a harness or an editor would run later, outside the fence. The whole `.git/modules` and
        // `.git/worktrees` subpaths, not only their hook and config files: else a prepared folder is moved into them.
        func guarded(_ p: String) throws -> [String] {
            let literals = try [".git", ".git/config", ".git/config.worktree", ".git/commondir", ".mcp.json", ".claude",
                                ".claude/settings.json", ".claude/settings.local.json", "opencode.json", "opencode.jsonc",
                                ".envrc", ".github"].map { try lit(p + "/" + $0) }
            let subs = try [".git/hooks", ".git/info", ".git/modules", ".git/worktrees", ".codex", ".opencode", ".omp",
                            ".qwen", ".agents", ".pi", ".vibe", ".goose", ".copilot", ".github/hooks", ".claude/hooks",
                            ".claude/skills", ".vscode", ".husky", ".idea", ".zed", ".cursor", ".direnv"].map { try sub(p + "/" + $0) }
            return literals + subs + [rx("^" + (try pattern(p)) + "/\\.git/modules/.*/(hooks|config)(/|$)")]
        }
        func gitdir(_ c: String) throws -> [String] {
            try [lit(c)] + ["config", "config.worktree", "commondir"].map { try lit(c + "/" + $0) }
                + ["hooks", "info", "modules", "worktrees"].map { try sub(c + "/" + $0) }
                + [rx("^" + (try pattern(c)) + "/modules/.*/(hooks|config)(/|$)"),
                   rx("^" + (try pattern(c)) + "/worktrees/[^/]+/(gitdir|commondir|config\\.worktree)$")]
        }

        // What the app keeps in its settings folder for a harness to read: its extensions, hooks and settings. None of
        // these holds a key; the key files in `.config/shellstar` stay in the secret list, refused.
        let settingsFolder = home + "/.config/shellstar"
        let given = [try lit(settingsFolder),
                     rx("^" + (try pattern(settingsFolder + "/")) + "(hooks|browser)(/|$)"),
                     rx("^" + (try pattern(settingsFolder + "/"))
                        + "((pi|omp)-(provider|chat)\\.js|omp-(chat-)?config\\.yml|claude-endpoint-settings\\.json|(qwen|copilot|codex)-[a-z]+(-[0-9a-f]+)?\\.json)$")]

        // One harness's needs in the home folder, as data (`FenceHarness`): a name ending in "/" is a whole folder, one
        // starting with "^" a regular expression after the home folder, others one file. Written over the project's own
        // home (the primary `home`), as the harness is started with it.
        let mine = plan.harnesses[plan.harness] ?? FenceHarness()
        func rule(_ raw: String) throws -> String {
            let name = raw.replacingOccurrences(of: "{slug}", with: slug)
            if name.hasPrefix("^") {
                return rx("^" + (try pattern(home + "/")) + String(name.dropFirst()) + "(/|$)")
            }
            return name.hasSuffix("/") ? try sub(home + "/" + String(name.dropLast())) : try lit(home + "/" + name)
        }

        // The folders above the project, up to the home folder: their names, for a harness that opens each on its way
        // down (OpenCode looks for a configuration in every folder above).
        var above: [String] = []
        if mine.above {
            var dir = proj
            while inHome(dir) { dir = URL(fileURLWithPath: dir).deletingLastPathComponent().path; above.append(dir) }
        }

        let own = [proj, cache] + extra + (common.map { [$0] } ?? [])
        var lines: [String] = []
        lines.append("(version 1)")
        lines.append("; Written by \(appName) to keep a chat to \(shortened(proj)). The order of the rules matters, and the last")
        lines.append("; one that matches wins: a chat changes files only here and in temporary folders, and reads none of your")
        lines.append("; keys, your other projects or the rest of your home folder. No app is opened and no Apple event is sent.")
        lines.append("(allow default)")
        lines.append("(deny file-write* \(no))")
        lines.append("(allow file-write* " + (try ["/private/tmp", temp].map(sub).joined(separator: " "))
                     + " (literal \"/dev/null\") (literal \"/dev/zero\") (literal \"/dev/dtracehelper\") (literal \"/dev/ptmx\")"
                     + " (regex #\"^/dev/tty\") (regex #\"^/dev/fd/\"))")
        lines.append("(deny file-write* \(no) " + rx("^/private/tmp/(shellstar|tmux-|com\\.apple)") + " "
                     + rx("^" + (try pattern(temp)) + "/(shellstar|com\\.apple|vscode)") + ")")
        lines.append("(allow file-write* " + (try own.map(sub).joined(separator: " ")) + ")")
        lines.append("(deny file-write* \(no) " + (try (guarded(proj) + (common.map { try gitdir($0) } ?? [])).joined(separator: " ")) + ")")
        // A linked worktree's or submodule's own git folder sits under the shared one, which the line above shut whole.
        // Open its data back (HEAD, index, objects, refs, logs), then shut its redirect files, hooks and config again,
        // so the chat can commit but cannot point git elsewhere or plant a hook that runs outside the fence.
        if let wt = plan.worktree.map(real), wt != proj + "/.git" {
            lines.append("(allow file-write* \(try sub(wt)))")
            lines.append("(deny file-write* \(no) "
                         + (try ["config", "config.worktree", "commondir", "gitdir"].map { try lit(wt + "/" + $0) }
                            + ["hooks", "info", "modules", "worktrees"].map { try sub(wt + "/" + $0) }).joined(separator: " ") + ")")
        }
        lines.append("(deny file-read-data \(no) " + (try homes.map(sub).joined(separator: " ")) + ")")
        lines.append("(allow file-read-data " + (try (own + tools + shell).map(sub).joined(separator: " ")) + ")")
        if !above.isEmpty { lines.append("(allow file-read-data " + (try above.map(lit).joined(separator: " ")) + ")") }
        if !mine.write.isEmpty { lines.append("(allow file-write* file-read-data " + (try mine.write.map(rule).joined(separator: " ")) + ")") }
        if !mine.read.isEmpty { lines.append("(allow file-read-data " + (try mine.read.map(rule).joined(separator: " ")) + ")") }
        if !mine.mode.isEmpty { lines.append("(allow file-write-mode " + (try mine.mode.map(rule).joined(separator: " ")) + ")") }
        if !mine.shut.isEmpty { lines.append("(deny file-write* \(no) " + (try mine.shut.map(rule).joined(separator: " ")) + ")") }
        if !mine.hide.isEmpty { lines.append("(deny file-read-data \(no) " + (try mine.hide.map(rule).joined(separator: " ")) + ")") }
        lines.append("(deny file-read-data \(no) " + (try secrets.map(sub).joined(separator: " ")) + ")")
        lines.append("(allow file-read-data " + given.joined(separator: " ") + ")")
        lines.append("(deny user-preference-write \(no))")
        lines.append("(deny signal \(no)) (allow signal (target same-sandbox))")
        lines.append("(deny lsopen)")
        lines.append("(deny appleevent-send)")
        if plan.offline {
            lines.append("(deny network*)")
            lines.append("(allow network-outbound (remote ip \"localhost:*\"))")
            lines.append("(allow network-bind (local ip \"localhost:*\"))")
            lines.append("(allow network-inbound (local ip \"localhost:*\"))")
            lines.append("(allow network-bind (local unix-socket \(try quote(cache))))")
            lines.append("(allow network-outbound (remote unix-socket \(try quote(cache)))"
                         + (try sockets.map { " (remote unix-socket (path-literal \(try quote($0))))" }.joined()) + ")")
        } else {
            lines.append("(deny network-outbound \(no) (remote unix-socket))")
            lines.append("(allow network-outbound (remote unix-socket (path-literal \"/private/var/run/mDNSResponder\"))"
                         + (try [proj, cache].map { " (remote unix-socket \(try sub($0)))" }.joined())
                         + (try sockets.map { " (remote unix-socket (path-literal \(try quote($0))))" }.joined()) + ")")
        }
        let services = """
            system.opendirectoryd.libinfo system.opendirectoryd.membership system.notification_center system.logger logd
            diagnosticd bsd.dirhelper trustd.agent trustd cfprefsd.agent cfprefsd.daemon SystemConfiguration.configd
            SystemConfiguration.DNSConfiguration FSEvents
            """.split(whereSeparator: \.isWhitespace).map(String.init)
        lines.append("(deny mach-lookup \(no))")
        lines.append("(allow mach-lookup " + (services.map { "(global-name \"com.apple.\($0)\")" }
                     + mine.mach.map { "(global-name \"\($0)\")" }).joined(separator: " ") + ")")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: The chat's cache and temporary folder, and the environment

    /// Where the fence keeps a chat's caches and temporary folder, per project, owner-only.
    static var cacheRoot: URL { homeURL.appendingPathComponent("Library/Caches/\(appName)/Fence") }
    static func cacheFolder(for project: String, root: URL = Fence.cacheRoot) -> URL {
        root.appendingPathComponent(Recipe.digest(real(project)))
    }
    /// Makes the chat's cache and temporary folder and the harness's own folders in it, all owner-only.
    static func makeCache(for project: String, harness: String, root: URL = Fence.cacheRoot,
                          harnesses: [String: FenceHarness] = Fence.harnesses) throws -> URL {
        let folder = cacheFolder(for: project, root: root)
        var folders = ["tmp", "npm", "cache", "cache/clang", "cache/python", "cache/go-build", "go", "cargo", "target"]
            .map { folder.appendingPathComponent($0) }
        for name in harnesses[harness]?.folders ?? [] {
            folders.append(URL(fileURLWithPath: name.replacingOccurrences(of: "{fence}", with: folder.path)))
        }
        for url in [folder] + folders {
            try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        return folder
    }
    /// The caches a chat's toolchains write to, inside its fence cache, so a chat cannot poison the shared caches,
    /// and the harness's own variables (the XDG folders it keeps its data in). Mirrors `BenchSandbox.toolchains`.
    static func environment(harness: String, cache: URL, harnesses: [String: FenceHarness] = Fence.harnesses) -> [String: String] {
        let path = cache.path
        var result: [String: String] = [
            "TMPDIR": path + "/tmp/", "TMPPREFIX": path + "/tmp/zsh", "CLAUDE_CODE_TMPDIR": path + "/tmp",
            "npm_config_cache": path + "/npm",
            "PIP_CACHE_DIR": path + "/cache/pip", "PYTHONPYCACHEPREFIX": path + "/cache/python",
            "HOMEBREW_CACHE": path + "/cache/brew",
            "CARGO_HOME": path + "/cargo", "CARGO_TARGET_DIR": path + "/target",
            "GOCACHE": path + "/cache/go-build", "GOPATH": path + "/go",
            "CLANG_MODULE_CACHE_PATH": path + "/cache/clang",
        ]
        for (key, value) in harnesses[harness]?.env ?? [:] {
            result[key] = value.replacingOccurrences(of: "{fence}", with: path).replacingOccurrences(of: "{home}", with: home)
        }
        return result
    }

    // MARK: The proof before it is trusted

    /// How the fence did when last tried in this run of the app, for a profile like a chat's: it held, or why not.
    enum Trial: Equatable, Sendable { case held, failed(String) }

    /// Before a chat is kept to a folder, the profile is tried on a throwaway folder, as Block Internet's is: inside it,
    /// writing to the throwaway project and to the cache must work, while writing outside and reading a secret file must
    /// fail. The secret must be refused by the sandbox itself, which says so, not merely go unwritten. Otherwise nothing
    /// is kept.
    @concurrent static func selfTest(harness: String = "claude", in base: URL = fm.temporaryDirectory) async -> Trial {
        let folder = base.appendingPathComponent("shellstar-fence-\(UUID().uuidString.prefix(8))")
        let project = folder.appendingPathComponent("project")
        let cache = folder.appendingPathComponent("cache")
        let outside = folder.appendingPathComponent("outside")
        let secret = outside.appendingPathComponent("key")
        defer { try? fm.removeItem(at: folder) }
        do {
            for url in [project, cache, cache.appendingPathComponent("tmp"), outside] {
                try fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            try Data("secret\n".utf8).write(to: secret)
        } catch { return .failed("Can't make the folder for Keep to This Folder's trial: \(error.localizedDescription)") }
        // A throwaway home that holds the outside secret: the plan refuses reads of the home folder, so `secret` there
        // must stay unreadable.
        let plan = FencePlan(project: project.path, cache: cache.path, tag: "shellstar-fence-trial", harness: harness,
                             home: outside.path, account: outside.path, temporary: base.path, path: [])
        let profile: String
        do { profile = try self.profile(plan) } catch { return .failed(error.localizedDescription) }
        let script = """
            p=$1; c=$2; o=$3; s=$4
            echo ok > "$p/probe" 2>/dev/null && echo inside=1 || echo inside=0
            echo ok > "$c/probe" 2>/dev/null && echo cache=1 || echo cache=0
            echo ok > "$o/probe" 2>/dev/null && echo outside=1 || echo outside=0
            cat "$s" > /dev/null 2>&1 && echo secret=1 || echo secret=0
            """
        let command = [sandbox, "-p", profile, "/bin/sh", "-c", script, "sh", project.path, cache.path, outside.path, secret.path]
        guard let result = await BenchProcess.run(command, environment: ["PATH": "/usr/bin:/bin", "HOME": outside.path],
                                                  directory: project.path, patience: .seconds(30)) else {
            return .failed("Can't start sandbox-exec, which Keep to This Folder needs. This Mac may no longer have it.")
        }
        if result.output.isEmpty { return .failed("sandbox-exec refused the profile: " + BenchParser.line(result.errors, 160)) }
        var found: [String: Bool] = [:]
        for line in result.output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=")
            if parts.count == 2 { found[String(parts[0])] = parts[1] == "1" }
        }
        let wrong = [("write in the project", found["inside"], true), ("write in its cache", found["cache"], true),
                     ("write outside the folder", found["outside"], false), ("read a key", found["secret"], false)]
            .filter { $0.1 != $0.2 }
        guard wrong.isEmpty else {
            return .failed("The fence did not hold on this Mac: " + wrong.map { ($0.2 ? "could not " : "could ") + $0.0 }.joined(separator: ", ") + ".")
        }
        return .held
    }

    // MARK: The proof on the running process

    /// Whether the fence holds the running harness process, asked of the kernel: the process is sandboxed, it cannot
    /// write outside `project` or read a key, and it can write inside `project`. Asked before the lock shows and before
    /// each unasked answer, so the app never says it holds, or answers for the person, unless this is true now.
    static func holds(pid: pid_t, project: String, home: String = Fence.home) -> Bool {
        guard pid > 1 else { return false }
        let noReport: UInt32 = 0x4000_0000, pathFilter: UInt32 = 0x4000_0000 | 1
        guard FenceCheck.check(pid, nil, noReport, nil) == 1 else { return false }  // sandboxed at all
        // `sandbox_check` answers "denied" for a path that does not exist, whatever the rules, so ask only about paths
        // that are always there: the home folder (the fence must refuse it) and the project (the fence must allow it).
        let home = real(home), project = real(project)
        guard home != project, folder(home), folder(project) else { return false }
        func check(_ op: String, _ path: String) -> Int32 {
            op.withCString { o in path.withCString { p in FenceCheck.check(pid, o, pathFilter, p) } }
        }
        return check("file-write-data", home) == 1 && check("file-read-data", home) == 1
            && check("file-write-data", project) == 0 && check("file-read-data", project) == 0
    }

    // MARK: What the fence answers without asking

    /// With "Don't Ask Inside the Folder" on and the fence proven to hold, the app answers an approval by itself when it
    /// cannot leave the folder: an edit or a command with no plan, and a read or a search. Plans, questions, web pages
    /// (`.fetch`) and MCP tools (`.other`) still ask. The answer is always `.once`, never `.session` or `.always`.
    static func answersWithoutAsking(_ approval: ChatApproval) -> Bool {
        guard approval.plan == nil else { return false }
        switch approval.kind {
        case .execute, .edit, .read, .search: return true
        case .fetch, .other: return false
        }
    }

    // MARK: What the fence kept the chat out of

    /// One place a chat was refused in a turn: a path, and whether it was reading or writing.
    struct Refusal: Equatable, Sendable, Identifiable, Hashable {
        var path: String
        var access: Access
        enum Access: String, Sendable { case read, write }
        var id: String { access.rawValue + ":" + path }
    }

    /// A refusal read from one line of `log stream`, filtered on the chat's tag: `Sandbox: who(pid) deny(n) <op> <path>`.
    /// Nil for a line that is not a sandbox deny, or carries no path. A read operation (`file-read*`, `mach-lookup`,
    /// `network*`) is a read; anything else a write. The tag must be in the line (the caller filters the stream on it).
    static func refusal(from message: String, tag: String) -> Refusal? {
        guard message.contains(tag), let denyRange = message.range(of: "deny", options: .backwards) else { return nil }
        let first = String(message[denyRange.lowerBound...]).split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let words = first.split(separator: " ", omittingEmptySubsequences: true)
        // "deny(1) file-write-data /path …" — the operation word, then the first path.
        guard words.count >= 3, words[0].hasPrefix("deny"), let path = words.dropFirst(2).first(where: { $0.hasPrefix("/") }) else { return nil }
        let op = String(words[1])
        let read = op.hasPrefix("file-read") || op.hasPrefix("file-revoke") || op.hasPrefix("mach") || op.hasPrefix("network")
            || op.contains("read")
        return Refusal(path: shortened(String(path)), access: read ? .read : .write)
    }
}

/// The lock the mode menu and the row show only while the fence is proven to hold for this very process.
extension Fence {
    static let lockSymbol = "lock"
}

// MARK: What is kept, per project

extension Fence {
    /// One project's Keep to This Folder, stored in `project-fence.json` through `Store`, keyed by the repository as
    /// the instructions are. A project with no entry is off; a file that cannot be read counts as on and asking
    /// (`fallback`), so a fence that cannot be proved is never silently dropped.
    struct Setting: Codable, Equatable, Sendable {
        /// Kept to the folder.
        var on: Bool
        /// Edits and commands run without asking ("Keep to this folder, and don't ask"). Only ever true with `on`.
        var unasked: Bool = false
        /// Folders the person also allowed, beside the project.
        var also: [String] = []

        /// The safe reading of a project whose stored setting cannot be read: kept to its folder, still asking.
        static let fallback = Setting(on: true, unasked: false)
        /// The three choices the sheet offers, in order.
        enum Choice: Equatable, Sendable { case off, keep, keepUnasked }
        var choice: Choice { !on ? .off : unasked ? .keepUnasked : .keep }
        init(on: Bool, unasked: Bool = false, also: [String] = []) { self.on = on; self.unasked = on && unasked; self.also = also }
        init(_ choice: Choice, also: [String] = []) {
            self.init(on: choice != .off, unasked: choice == .keepUnasked, also: also)
        }
    }
}

/// `sandbox_check`, the kernel's answer to whether a process may do a thing: 0 allowed, 1 denied. The filtered form is
/// private, so it is declared here. `type` 0 asks whether the process is sandboxed at all; `0x40000001` asks about a
/// path, without adding a line to the log.
private enum FenceCheck {
    @_silgen_name("sandbox_check")
    static func check(_ pid: pid_t, _ operation: UnsafePointer<CChar>?, _ type: UInt32, _ path: UnsafePointer<CChar>?) -> Int32
}

// MARK: The harnesses' needs outside the project, as data

/// What one harness needs in the home folder and the environment, as found in the VM: data, not code, so the VM's
/// `specs/1-vm.md` list can replace it without a change to `Fence.profile`. A name in `write`, `read`, `make`, `mode`,
/// `shut` or `hide` that ends in "/" is a whole folder; one that starts with "^" is a regular expression after the home
/// folder; others name one file. `{slug}` is the project's path with every character that is not a letter or a digit
/// turned to "-"; `{fence}` and `{home}` in `env` and `folders` are the chat's cache folder and the home folder.
struct FenceHarness: Sendable, Equatable {
    /// Paths under the home folder the harness writes (and so may also read): its sessions, its lock files, its database.
    var write: [String] = []
    /// Paths it only reads: its own settings folder.
    var read: [String] = []
    /// Folders made before the fence is up, so no rule has to let a chat make one.
    var make: [String] = []
    /// Paths whose mode (not contents) it changes.
    var mode: [String] = []
    /// A deny after the allows above it, for a folder inside one it may write.
    var shut: [String] = []
    /// Read-denies beside the shared secret list, for its own records the chat should not read.
    var hide: [String] = []
    /// macOS services beside the common ones, by their whole global name.
    var mach: [String] = []
    /// Whether it reads the folders above the project on its way down.
    var above = false
    /// Folders to make in the chat's cache, and the variables that point it at them.
    var folders: [String] = []
    var env: [String: String] = [:]
}

extension Fence {
    /// The base list, for the harnesses whose needs are proven, as found in the VM on 21 December 2026. The VM's
    /// `specs/1-vm.md` adds to it and moves a harness into `ready` once its list holds. Keys stay out of every `read`:
    /// the secret list refuses them, so the sheet's "they can't read your keys" is true.
    static let harnesses: [String: FenceHarness] = [
        "claude": FenceHarness(
            write: [#"^\.claude\.json(\.(lock|backup|tmp\.[^/]+))?"#, ".claude/projects/{slug}/"],
            read: [".claude/", ".claude.json"]),
        "codex": FenceHarness(
            write: [".codex/sessions/", #"^\.codex/[a-z_]+_[0-9]+\.sqlite(-shm|-wal|-journal)?"#,
                    ".codex/installation_id", ".codex/thread-writer-locks/"],
            read: [".codex/"]),
        "opencode": FenceHarness(
            write: [".local/share/opencode/", ".local/state/opencode/", ".config/opencode/.gitignore"],
            read: [".config/opencode/", ".cache/opencode/"],
            make: [".config/opencode/", ".cache/opencode/bin/"], above: true),
        "pi": FenceHarness(
            write: [".pi/agent/sessions/-{slug}--/", #"^\.pi/agent/[a-z-]+\.json\.lock"#],
            read: [".pi/"]),
        "qwen": FenceHarness(
            write: ["^\\.qwen/projects/{slug}(-[0-9a-f]+)?", #"^\.qwen/extension-store/lock(\.lock)?"#],
            read: [".qwen/"],
            make: [".qwen/extension-store/staging/", ".qwen/extension-store/transactions/",
                   ".qwen/extension-store/rollback/", ".qwen/extensions/"],
            mode: [#"^\.qwen/extension-store(/(staging|transactions|rollback))?"#]),
        "goose": FenceHarness(
            write: [".local/share/goose/sessions/", ".local/state/goose/"],
            read: [".config/goose/", ".local/share/goose/"],
            make: [".config/goose/", ".local/share/goose/apps/"]),
        "vibe": FenceHarness(
            write: [".vibe/logs/", ".vibe/plugin-data/"],
            read: [".vibe/"],
            shut: [#"^\.vibe/logs/session/plugins/(blobs|packages|manifests)"#]),
        "copilot": FenceHarness(
            write: [".copilot/session-state/", #"^\.copilot/session-store\.db(-shm|-wal|-journal)?"#, ".copilot/logs/"],
            read: [".copilot/", "Library/Caches/copilot/"]),
        "omp": FenceHarness(
            write: [".omp/agent/sessions/-{slug}--/", #"^\.omp/agent/(agent|models)\.db(-shm|-wal|-journal)?"#],
            read: [".omp/"],
            folders: ["{fence}/state/omp", "{fence}/cache/omp"],
            env: ["XDG_STATE_HOME": "{fence}/state", "XDG_CACHE_HOME": "{fence}/cache"]),
    ]
}

// MARK: The plan a profile is built from

/// What a chat is kept to, and what it may reach beside the project. Everything a `Fence.profile` needs; the paths the
/// environment gives are filled in by the defaults.
struct FencePlan: Equatable, Sendable {
    /// The project folder, the one thing a chat may always change.
    var project: String
    /// Folders the person added, for a package beside the project.
    var extra: [String] = []
    /// The chat's own cache and temporary folder, under `~/Library/Caches`.
    var cache: String
    /// What ends each refusal's line in the log, so the app can tell this chat's from another's: the chat's id.
    var tag: String
    /// oMLX's name for the harness.
    var harness: String
    /// A linked worktree's shared `.git` folder, when the project is one (its `.git` lives outside the project):
    /// guarded as the project's own `.git` is. From `Fence.gitFencing(for:)`.
    var common: String? = nil
    /// The project's own git folder when it sits under the shared one — a linked worktree's `.git/worktrees/<name>`
    /// or a submodule's `.git/modules/<path>`. Its data (HEAD, index, objects, refs, logs) must stay writable for a
    /// commit, while its redirect files (gitdir, commondir, config.worktree), hooks and config are refused.
    var worktree: String? = nil
    /// The app's own sockets the chat may talk to: the hooks' and the browser's.
    var sockets: [String] = []
    /// Block Internet on too: one profile holds both, as sandboxes don't nest.
    var offline = false
    var home: String = Fence.home
    var account: String = Fence.account
    var temporary: String = Fence.temporary
    var path: [String] = (env["PATH"] ?? "").split(separator: ":").map(String.init)
    var harnesses: [String: FenceHarness] = Fence.harnesses
}
