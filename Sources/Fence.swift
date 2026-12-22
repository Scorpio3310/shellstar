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
///  - `Fence.Ask` — the app's word to the launcher script that a chat is to be kept, and `Fence.answer(_:terminal:)`, the
///    helper's part there: makes the folders, and gives what the harness starts under and with (`Fence.start(_:)`). With
///    Block Internet, `offline: true`: one profile holds both, as sandboxes don't nest.
///  - `Fence.keeps(_:leader:)` — both proofs for the very process that became the harness: its trial's receipt, and what
///    macOS says of it (`Fence.holds(pid:project:)`). The lock and the unasked answers come **only after both**.
///    `Fence.selfTest()` is Check Setup's trial.
///  - `Fence.answersWithoutAsking(_:)` — which approvals "Don't Ask Inside the Folder" answers, always `.once`.
///  - `Store.fence(for:)` and `Store.setFence(_:_:)` — `project-fence.json`, keyed by the repository as instructions are.
///
/// The order of the rules matters, and the last one that matches wins. Read the profile top to bottom:
///  1. all writes refused, then allowed back for the temporary folders, but not for the caches other programs keep there
///     and run from (`sharedCaches`), nor for a terminal that isn't the chat's own;
///  2. the added folders, a linked worktree's shared git folder and last the project allowed back, each followed at once
///     by what git, a harness or an editor would run from it later, outside the fence: `.git`'s config, hooks, info,
///     modules and worktrees, and the harnesses' settings, for every harness. The folder as well as the file, and the
///     folders above it against a rename: `mkdir q; mv q .claude` and `mv sub x; …; mv x sub` both get nowhere;
///  3. the contents of the home folder refused to reads, then allowed back for the project, the shell's start-up files,
///     git's settings and the tool folders on the `PATH`, and for what the harness itself needs, from a table;
///  4. the last word on files: the keys are never read, and neither they nor the settings of programs outside are ever
///     written, not even where the project holds them;
///  5. other programs' settings, signals to programs outside, launchctl, opening an app and Apple events refused;
///  6. the network, when Block Internet is on too; and macOS's services, all refused but the handful a harness needs,
///     which also closes the background `URLSession` and `WKWebView` ways out.
enum Fence {
    static let sandbox = "/usr/bin/sandbox-exec"

    enum Fault: LocalizedError, Equatable {
        /// A path cannot be written in a profile safely (a quote, a backslash or a control character in it).
        case unsafe(String)
        /// The project is the home folder, or a folder that holds it: there is nothing to keep the chat out of.
        case home(String)
        /// The folder is, or lies in, a place whose files are keys or settings that programs outside the fence use.
        case settings(String)
        var errorDescription: String? {
            switch self {
            case .unsafe(let path): "Keep to This Folder can't fence a folder named \(path), so the chat was not started."
            case .home(let path): "\(shortened(path)) holds your home folder, so there is nothing to keep the chat out of."
            case .settings(let path): "\(shortened(path)) holds keys or settings that other programs use, so a chat can't be kept to it."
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
        // With no chat there is no harness to start, so none of its folders is opened, and one that was never started yet
        // is no reason against it.
        if case .gateway = availability(harness, harnesses: harnesses) { return nil }
        let git = gitFencing(for: folder)
        let plan = FencePlan(project: folder, extra: extra, cache: cacheFolder(for: folder, harness: "").path, tag: "shellstar-check",
                             harness: "", common: git.common, worktree: git.worktree, offline: offline, harnesses: harnesses)
        guard let start = try? start(plan) else { return nil }
        return [sandbox, "-p", start.profile]
    }

    /// The git folder that a project keeps outside itself, to be opened for its commits and guarded: the shared `.git`, and
    /// a linked worktree's own folder in it. Both nil when the project's `.git` is a plain folder in it (`guarded` holds
    /// that one), and when the two don't name each other. The project's `.git` file alone is no reason to open a folder:
    /// one that came with a downloaded project could name any folder on this Mac. Reads small files, starts no git.
    static func gitFencing(for folder: String, home: String = Fence.home, account: String = Fence.account) -> (common: String?, worktree: String?) {
        let proj = real(folder)
        guard let place = Git.place(for: proj) else { return (nil, nil) }
        let top = real(place.top.path), dot = top + "/.git", data = real(place.data.path)
        // A home folder that is a repository of its own (a person's dotfiles) is not the project's repository.
        guard !linked(dot), data != proj + "/.git", !holdsHome(top, home: home, account: account), isGitData(data, linked: true) else { return (nil, nil) }
        if data == dot { return (data, nil) }  // the project is a folder of the repository above it
        if let up = words(data + "/commondir") {
            // A linked worktree: its folder names the shared one, lies in it, and names this worktree's `.git` back.
            let common = real(up.hasPrefix("/") ? up : data + "/" + up)
            guard within(data, common + "/worktrees"), isGitData(common), let back = words(data + "/gitdir"),
                  real(back.hasPrefix("/") ? back : data + "/" + back) == dot else { return (nil, nil) }
            return (common, data)
        }
        // A submodule: its folder's config names the folder of its files back.
        guard isGitData(data), let config = try? String(contentsOfFile: data + "/config", encoding: .utf8),
              let back = config.split(whereSeparator: \.isNewline).lazy.map({ $0.trimmingCharacters(in: .whitespaces) })
                  .first(where: { $0.lowercased().hasPrefix("worktree") })?.split(separator: "=", maxSplits: 1).last.map({ $0.trimmingCharacters(in: .whitespaces) }),
              real(back.hasPrefix("/") ? back : data + "/" + back) == top else { return (nil, nil) }
        return (data, nil)
    }
    /// Whether a folder is git's: a repository's data, or with `linked` a linked worktree's, which has no objects of its own.
    private static func isGitData(_ path: String, linked: Bool = false) -> Bool {
        guard fm.fileExists(atPath: path + "/HEAD") else { return false }
        return isFolder(path + "/objects") && isFolder(path + "/refs") || linked && fm.fileExists(atPath: path + "/commondir")
    }
    /// The first line of a small file.
    private static func words(_ path: String) -> String? {
        (try? String(contentsOfFile: path, encoding: .utf8))?.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces)
    }
    private static func linked(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK
    }

    /// The repositories that lie in a folder when a chat starts, and the git folders kept there under another name: git
    /// runs their hooks too. To four levels, at most fifty, and never into what a package manager fills. One made later
    /// is not among them.
    static func repositories(in root: String, levels: Int = 4, most: Int = 50) -> (tops: [String], data: [String]) {
        var tops: [String] = [], data: [String] = [], row = [root], seen = 0
        for level in 0 ... levels {
            var next: [String] = []
            for dir in row {
                guard tops.count + data.count < most, seen < 5000, let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                seen += 1
                if names.contains("HEAD"), names.contains("objects"), names.contains("refs") { data.append(dir); continue }
                if names.contains(".git") {
                    if dir != root { tops.append(dir) }
                    // A `.git` that is a file or a link says where the data is; when that is in here, it is guarded as well.
                    let dot = dir + "/.git"
                    if linked(dot) { data.append(real(dot)) } else if !isFolder(dot), let place = Git.place(for: dir) {
                        data.append(real(place.data.path))
                    }
                }
                guard level < levels else { continue }
                for name in names where ![".git", "node_modules", ".build", "DerivedData", ".venv"].contains(name) {
                    var info = stat()
                    if lstat(dir + "/" + name, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { next.append(dir + "/" + name) }
                }
            }
            row = next.sorted()
        }
        return (tops, data.filter { within($0, root) && !$0.hasSuffix("/.git") })
    }

    // MARK: Whether a harness can be fenced

    /// Whether a harness can be kept to a folder, and why not when it can't.
    enum Availability: Equatable, Sendable {
        case available
        /// It sets up files of its own at its first start, which the fence rightly refuses, and that start has not been
        /// yet. Not a fence that failed: the person starts it once without the fence, and then it can be kept.
        case firstStart(String)
        /// The app has no list of what it needs outside the project.
        case pending(String)
        /// It runs its tools in a gateway outside the chat, where a fence would not hold them.
        case gateway(String)

        /// It can be started inside the fence now.
        var ok: Bool { self == .available }
        /// The setting can be made: at once, or for after the first start.
        var offered: Bool {
            switch self { case .available, .firstStart: true; case .pending, .gateway: false }
        }
    }
    /// The harnesses that run their tools in a gateway outside the chat (`NetworkHub.gap`): a fence would not hold them.
    static let gateway: Set<String> = ["hermes", "openclaw"]

    static func availability(_ harness: String, home: String = Fence.home,
                             harnesses: [String: FenceHarness] = Fence.harnesses) -> Availability {
        let name = Harness.named(harness).name
        if gateway.contains(harness) {
            return .gateway("\(name) runs its tools in a gateway outside this chat, so a fence would not hold them.")
        }
        guard let mine = harnesses[harness] else { return .pending("Keep to This Folder is not available yet for \(name).") }
        let missing = mine.started.contains { ((try? fm.contentsOfDirectory(atPath: home + "/" + $0)) ?? []).isEmpty }
        if missing {
            return .firstStart("Start \(name) once with this off first\(mine.startsTwice ? ", in the terminal and in the Chat view" : ""). It sets up its own files at its first start.")
        }
        return .available
    }

    // MARK: A folder that is or holds the home folder

    /// Whether `folder` is the home folder, or a folder that holds it: there is then nothing to keep the chat out of,
    /// and the fence is off. Compared as the disk resolves both, so a link to the home folder counts. A folder **inside**
    /// the home folder, such as a project-less chat's own folder under `Application Support`, is not home: it can be kept.
    static func holdsHome(_ folder: String, home: String = Fence.home, account: String = Fence.account) -> Bool {
        Set([home, account]).contains { within(real($0), real(folder)) }
    }
    /// Whether a folder is, lies in or holds a place of the person's keys, or the settings of a harness or the shell: one
    /// that can't be opened to a chat beside its project.
    static func holdsKeys(_ folder: String, home: String = Fence.home, account: String = Fence.account) -> Bool {
        let folder = real(folder)
        return Set([home, account]).contains { home in
            (secrets + settings).contains { name in
                let place = real(home + "/" + name)
                return within(folder, place) || within(place, folder) && fm.fileExists(atPath: place)
            }
        }
    }
    /// Whether a file is one of the person's keys, or lies where they are kept. What the app itself keeps in its settings
    /// folder for messages, pasted pictures and copies, is none.
    static func isKey(_ path: String, home: String = Fence.home, account: String = Fence.account) -> Bool {
        let path = real(path)
        return Set([home, account]).contains { home in
            let given = ["attachments", ChatCopies.name].map { real(home + "/.config/shellstar/" + $0) }
            return !given.contains { within(path, $0) } && secrets.contains { within(path, real(home + "/" + $0)) }
        }
    }
    /// Whether a path is a folder or lies in it, as the disk compares them: letter case makes no difference.
    static func within(_ path: String, _ folder: String) -> Bool {
        let path = path.lowercased(), folder = folder.lowercased()
        return path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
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
    static func real(_ path: String) -> String {
        /// The data disk's own name for a folder that everyone else calls /Users/….
        let data = "/System/Volumes/Data/"
        func follow(_ path: String, _ links: Int) -> String {
            if let found = realpath(path, nil) { defer { free(found) }; return String(cString: found) }
            guard path.hasPrefix("/"), path != "/", links < 32 else { return path }
            // Not there yet, or a link to what isn't: the folder above is followed, and the link by its word.
            let above = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
            if let to = try? fm.destinationOfSymbolicLink(atPath: path) { return follow(to.hasPrefix("/") ? to : above + "/" + to, links + 1) }
            let base = follow(above, links + 1)
            return name == ".." ? (base as NSString).deletingLastPathComponent : name == "." ? base : (base == "/" ? "" : base) + "/" + name
        }
        let path = follow(path, 0)
        return path.hasPrefix(data) ? String(path.dropFirst(data.count - 1)) : path
    }
    private static func isFolder(_ path: String) -> Bool { folder(path) }

    // MARK: The lists: keys, settings and what other programs run

    /// The keys, by their places in the home folder: never read, not even inside a folder that a tool may read.
    static let secrets = [".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker/config.json", ".netrc", ".git-credentials", ".npmrc", ".pypirc",
                          ".config/gh", ".config/gcloud", ".config/op", ".config/containers/auth.json", ".config/hub", ".config/glab-cli",
                          ".config/rclone", ".cargo/credentials.toml", ".cargo/credentials", ".local/share/keyrings", ".password-store",
                          ".terraform.d", ".vault-token", ".pgpass", ".my.cnf", ".m2/settings.xml", ".gem/credentials", ".composer/auth.json",
                          ".zsh_history", ".bash_history", ".zsh_sessions", "Library/Keychains", ".omlx/settings.json", ".config/shellstar",
                          ".codex/auth.json", ".claude/.credentials.json", ".pi/agent/auth.json", ".local/share/opencode/auth.json",
                          ".local/share/opencode/mcp-auth.json", ".config/goose/secrets.yaml", ".qwen/oauth_creds.json",
                          ".qwen/mcp-oauth-tokens.json", ".vibe/.env", ".vibe/oidc_tokens.json", ".vibe/oidc_tokens.sealed.json",
                          ".vibe/mcp_oauth_tokens.json", ".gemini"]
    /// What runs outside the fence at the next shell, sign-in or start of a harness, by its place in the home folder. No
    /// chat may write there, not even one whose project holds it, such as a folder of dotfiles that these are links to.
    static let settings = [".zshenv", ".zprofile", ".zshrc", ".zlogin", ".zlogout", ".profile", ".bashrc", ".bash_profile", ".bash_login",
                           ".bash_logout", ".oh-my-zsh", ".config/fish", ".gitconfig", ".config/git", ".config/direnv", ".config/mise",
                           "Library/LaunchAgents", "Library/Preferences", ".claude", ".claude.json", ".codex", ".config/opencode", ".pi",
                           ".omp", ".qwen", ".config/goose", ".copilot", ".vibe", ".agents", ".omlx"]
    /// The shell's and git's settings, which a chat may read.
    static let shell = [".gitconfig", ".config/git", ".gitignore", ".gitignore_global", ".zshenv", ".zprofile", ".zshrc", ".zlogin", ".profile",
                        ".bashrc", ".bash_profile", ".oh-my-zsh", ".swiftpm", ".agents", ".CFUserTextEncoding",
                        "Library/Preferences/.GlobalPreferences.plist"]
    /// The version managers' folders, which hold programs and no keys.
    static let managers = [".nvm", ".volta/tools", ".fnm", ".asdf", ".pyenv", ".rbenv", ".rustup", ".cargo/registry", ".cargo/git", ".bun/install",
                           ".deno", ".sdkman", "go/pkg", "sdk", ".local/share/mise", ".local/share/uv", "Library/pnpm"]
    /// Caches in the shared temporary folders that programs outside the fence run code from, by the name's beginning:
    /// `xcrun_db` says which `git` and `clang` macOS starts, `jiti` and `tsx` hold translated scripts, `bunx` programs. A
    /// chat has its own of each, in its own temporary folder, so it loses nothing.
    static let sharedCaches = #"(xcrun_db$|(node-)?jiti|node-compile-cache|v8-compile-cache|tsx-|ts-node|bunx-|babel-|metro-|haste-map|esbuild|claude-|codex|shellstar|tmux-|com\.apple|vscode"#
        // Where terminals' servers, editors and SSH's agent have their sockets and pipes, for those that start later than the chat.
        + #"|\.screen|uscreens|zellij-|ssh-|nvim|emacs[0-9]|kitty|wezterm)"#
    /// In a project: files that git, a harness or an editor runs something from later, outside the fence.
    static let guardedFiles = [".git", ".git/config", ".git/config.worktree", ".git/commondir", ".mcp.json", "opencode.json", "opencode.jsonc",
                               ".envrc", ".github", "mise.toml", ".mise.toml", "mise.local.toml", ".mise.local.toml"]
    /// And whole folders. All of `.git/modules` and `.git/worktrees`, not only their hooks: else a prepared folder is moved in.
    static let guardedFolders = [".git/hooks", ".git/info", ".git/modules", ".git/worktrees", ".claude", ".codex", ".opencode", ".omp", ".qwen",
                                 ".agents", ".pi", ".vibe", ".goose", ".copilot", ".gemini", ".github/hooks", ".github/copilot", ".github/skills",
                                 ".vscode", ".husky", ".idea", ".zed", ".cursor", ".direnv", ".mise"]

    /// Whether an `.npmrc` has no key in it. Yarn 1 opens every one above the project and stops at one it may not read.
    private static func keyless(_ path: String) -> Bool {
        guard fm.fileExists(atPath: path) else { return true }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return text.range(of: "_auth|_password|token|username|email|key|cert", options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// What programs outside listen at in the shared temporary folders, sockets and named pipes, with each folder on the way.
    /// The fence lets no chat use them there. But it allows a chat its own, by their place, so one that moved such a folder in
    /// among its own could: these folders stay where they are. Looked at anew at each start. A general rule against moving
    /// folders there can't be told from one against removing them, and tools make and remove their own all the time.
    static func doors(in shared: [String], but own: [String]) -> [String] {
        let user = getuid(), roots = shared.map(real), own = own.map(real)
        var found = Set<String>()
        for entry in ProcessTree.table() where entry.user == user && !entry.zombie {
            let sockets = NetSockets.unix(of: entry.pid).compactMap { path in path.hasPrefix("/") ? path : ProcessTree.folder(of: entry.pid).map { $0 + "/" + path } }
            for path in sockets + ProcessTree.pipes(of: entry.pid) {
                var place = real((path as NSString).deletingLastPathComponent) + "/" + (path as NSString).lastPathComponent
                guard let root = roots.first(where: { place.hasPrefix($0 + "/") }), !own.contains(where: { within(place, $0) }) else { continue }
                while place != root, found.insert(place).inserted { place = (place as NSString).deletingLastPathComponent }
            }
        }
        return found.sorted()
    }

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
    /// folder is one a chat can't be kept to.
    static func profile(_ plan: FencePlan) throws -> String {
        let proj = real(plan.project), cache = real(plan.cache), home = real(plan.home), temp = real(plan.temporary)
        let homes = Array(Set([home, real(plan.account)])).sorted()
        // An added folder in the project is open already, and must not open again what is guarded in the project.
        let extras = Array(Set(plan.extra.map(real))).sorted().filter { !within($0, proj) }
        let common = plan.common.map(real), worktree = plan.worktree.map(real)
        let mine = plan.harnesses[plan.harness] ?? FenceHarness()
        guard plan.tag.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }) else { throw Fault.unsafe(plan.tag) }
        let no = "(with message \"\(plan.tag)\")"

        // Where a path leads, link by link: ~/.zshrc is often one, to a folder of dotfiles. A link in a folder that a chat
        // may write is never followed, as the chat could have put it there to have its target opened at the next start.
        let own = extras + [common, worktree].compactMap { $0 } + [proj, cache]
        let writable = own + ["/private/tmp", temp]
        func lead(_ path: String) -> String? {
            var rest = Array(path.split(separator: "/").map(String.init).reversed()), at = "", links = 0
            while let part = rest.popLast() {
                if part == "." { continue }
                if part == ".." { at = at.isEmpty ? "" : String(at[..<at.lastIndex(of: "/")!]); continue }
                let next = at + "/" + part
                guard linked(next) else { at = next; continue }
                links += 1
                guard links < 32, !writable.contains(where: { within(next, $0) }), let to = try? fm.destinationOfSymbolicLink(atPath: next) else { return nil }
                if to.hasPrefix("/") { at = "" }
                rest += to.split(separator: "/").map(String.init).reversed()
            }
            let data = "/System/Volumes/Data/"
            return at.isEmpty ? "/" : at.hasPrefix(data) ? String(at.dropFirst(data.count - 1)) : at
        }
        /// A path, and where it leads when that is somewhere else.
        func both(_ path: String) -> [String] { lead(path).flatMap { $0 == path ? nil : [path, $0] } ?? [path] }
        func places(_ names: [String]) -> [String] { homes.flatMap { home in names.flatMap { both(home + "/" + $0) } } }
        let keys = places(secrets).filter { !($0.hasSuffix("/.npmrc") && keyless($0)) }, kept = places(settings)
        for folder in extras + [proj] {
            guard !holdsHome(folder, home: home, account: homes.last!), !holdsHome(folder, home: home, account: homes.first!) else { throw Fault.home(folder) }
        }
        guard !keys.contains(where: { within(proj, $0) }), !kept.contains(where: { within(proj, $0) && within($0, proj) }),
              !proj.split(separator: "/").contains(where: { $0.lowercased() == ".git" }) else { throw Fault.settings(proj) }
        for extra in extras where holdsKeys(extra, home: home, account: plan.account) { throw Fault.settings(extra) }

        // The person's own programs from the PATH: of X/bin only the folders programs are kept in, never X whole, which
        // may hold a key beside them, nor the home folder itself; and the version managers by name.
        let closed = homes + ["/Volumes", "/Users/Shared"]
        func shut(_ path: String) -> Bool { closed.contains { path.hasPrefix($0 + "/") } }
        var tools: [String] = []
        func add(_ places: [String]) { for place in places where shut(place) && !tools.contains(place) { tools.append(place) } }
        func programs(_ dir: String) {
            let parent = (dir as NSString).deletingLastPathComponent, base = (dir as NSString).lastPathComponent
            add([dir] + (["bin", "sbin"].contains(base) && !closed.contains(parent)
                         ? ["lib", "libexec", "include", "share/man", "Cellar", "opt"].map { parent + "/" + $0 } : []))
        }
        for entry in plan.path where entry.hasPrefix("/") {
            guard let dir = lead(entry), shut(dir), !own.contains(where: { within(dir, $0) }) else { continue }
            programs(dir)
            // A program there is often a link to where it is kept, as ~/.local/bin/node to ~/.local/node/bin/node. One that
            // leads into a visible folder, such as another project, opens that one file and not what lies beside it.
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where linked(dir + "/" + name) {
                guard let target = lead(dir + "/" + name), !own.contains(where: { within(target, $0) }) else { continue }
                let place = (target as NSString).deletingLastPathComponent
                guard let base = closed.first(where: { target.hasPrefix($0 + "/") }) else { continue }
                let first = target.dropFirst(base.count + 1)
                if homes.contains(base), first.hasPrefix(".") || first.hasPrefix("Library/"), !homes.contains(place) { programs(place) } else { add([target]) }
            }
        }
        add(homes.flatMap { home in managers.map { home + "/" + $0 } })
        if let developer = plan.developer.flatMap(lead) { add([developer]) }
        // The app itself, kept in the home folder: the harness runs its helpers for the hooks and the browser.
        if let app = plan.app.flatMap(lead) { add([app]) }
        let startup = places(shell)
        let plain = places([".npmrc"]).filter(keyless)

        // What git, a harness or an editor would run later, outside the fence, in one project and the repositories in it.
        func guarded(_ top: String) throws -> [String] {
            try guardedFiles.map { try lit(top + "/" + $0) } + guardedFolders.map { try sub(top + "/" + $0) }
        }
        func gitData(_ data: String) throws -> [String] {
            try [lit(data)] + ["config", "config.worktree", "commondir", "gitdir"].map { try lit(data + "/" + $0) }
                + ["hooks", "info", "modules", "worktrees"].map { try sub(data + "/" + $0) }
        }
        // Folders that must stay where they are: with one above a guarded file renamed, the file could be changed under
        // another name and the folder put back.
        var still = [proj, common, worktree].compactMap { $0 } + extras
        func guards(_ root: String) throws -> [String] {
            let inside = repositories(in: root)
            still += inside.tops + inside.data
            return try guarded(root) + inside.tops.flatMap(guarded) + inside.data.flatMap(gitData)
        }
        // The keys and settings that lie in a folder the chat may write, such as a project of dotfiles.
        let held = (keys + kept).filter { place in (extras + [proj]).contains { within(place, $0) } }

        // One harness's needs, as data (`FenceHarness`). A link on the way to a place is followed, as Seatbelt compares
        // where a file truly is, but never the place itself where the chat may write it: it could have put a link there.
        let naming = naming(plan)
        func rule(_ raw: String, whole: Bool = false) throws -> [String] { try naming(raw).flatMap { try rule(named: $0, whole: whole) } }
        func rule(named name: String, whole: Bool) throws -> [String] {
            // "(/|$)" and never "(…)?(/.*)?$": macOS 27's sandbox does not match "lock" with ^lock(\.lock)?(/.*)?$.
            if name.hasPrefix("^{fence}/") { return [rx("^" + (try pattern(cache)) + name.dropFirst(8) + "(/|$)")] }
            if name.hasPrefix("{fence}/") { return [try sub(cache + name.dropFirst(7).dropLast(name.hasSuffix("/") ? 1 : 0))] }
            if name.hasPrefix("^") {
                let body = name.dropFirst(), cut = body.lastIndex(of: "/") ?? body.startIndex, before = body[..<cut].replacingOccurrences(of: "\\", with: "")
                // Only a folder that is written plainly can be followed.
                let plainly = !before.isEmpty && !before.contains(where: { "()[]|?*+{}^$".contains($0) })
                let bases = plainly ? both(home + "/" + before) : [home]
                return try bases.map { rx("^" + (try pattern($0 + "/")) + (plainly ? String(body[body.index(after: cut)...]) : String(body)) + "(/|$)") }
            }
            let isWhole = name.hasSuffix("/"), path = home + "/" + (isWhole ? String(name.dropLast()) : name)
            let above = (path as NSString).deletingLastPathComponent, last = (path as NSString).lastPathComponent
            return try (whole ? both(path) : both(above).map { $0 + "/" + last }).map { isWhole ? try sub($0) : try lit($0) }
        }
        func rules(_ names: [String], whole: Bool = false) throws -> String { try names.flatMap { try rule($0, whole: whole) }.joined(separator: " ") }

        // What the app keeps in its settings folder for a harness to read: its extensions, hooks and settings. None holds a key.
        let given = both(home + "/.config/shellstar")
        func above(_ path: String) -> [String] {
            var found: [String] = [], dir = (path as NSString).deletingLastPathComponent
            while dir != "/", !dir.isEmpty { found.append(dir); dir = (dir as NSString).deletingLastPathComponent }
            return found
        }

        var lines: [String] = []
        func say(_ start: String, _ places: [String]) {
            var seen = Set<String>()
            let once = places.filter { !$0.isEmpty && seen.insert($0).inserted }
            if !once.isEmpty { lines.append("(" + start + " " + once.joined(separator: " ") + ")") }
        }
        lines.append("(version 1)")
        lines.append("; Written by \(appName) to keep a chat to its folder. The order of the rules matters: the last one that matches wins.")
        lines.append("(allow default)")

        // 1. Writes: none, but in the temporary folders. A terminal only when the chat made it, or was started in it: another
        // one is a window of the person's, whose keys could be read and whose screen could be written.
        lines.append("(deny file-write* \(no))")
        say("allow file-write*", try [sub("/private/tmp"), sub(temp), #"(literal "/dev/null")"#, #"(literal "/dev/zero")"#, #"(literal "/dev/dtracehelper")"#,
                                      #"(literal "/dev/ptmx")"#, #"(literal "/dev/tty")"#, rx("^/dev/fd/")])
        say("deny file-write* \(no)", try [rx("^/private/tmp/" + sharedCaches), rx("^" + pattern(temp) + "/" + sharedCaches)])

        // 2. The folders that are the chat's, each with its guards at once, the project last.
        if !extras.isEmpty {
            say("allow file-write*", try extras.map(sub))
            say("deny file-write* \(no)", try extras.flatMap(guards))
        }
        if let common {
            say("allow file-write*", [try sub(common)])
            say("deny file-write* \(no)", try gitData(common))
        }
        // A linked worktree's own folder is in the shared one, which the line above shut. Its data is opened (HEAD, index),
        // then its redirect files and hooks are shut again: the chat can commit, but can't point git elsewhere.
        if let worktree {
            say("allow file-write*", [try sub(worktree)])
            say("deny file-write* \(no)", try gitData(worktree))
        }
        say("allow file-write*", try [sub(proj), sub(cache)])
        say("deny file-write* \(no)", try guards(proj))
        let areas = ["/private/tmp", temp, proj] + extras + [common].compactMap { $0 }
        let fixed = (still + still.flatMap(above) + held.flatMap(above) + plan.doors).filter { path in areas.contains { within(path, $0) } }
        say("deny file-write-unlink \(no)", try fixed.map(lit))

        // 3. Reads: nothing in the home folder, on other disks or in the folder accounts share, but for what is named.
        say("deny file-read-data \(no)", try closed.map(sub))
        say("allow file-read-data", try [#"(literal "/Volumes")"#] + (own + tools + startup + plain).map(sub))
        if mine.above { say("allow file-read-data", try above(proj).filter { shut($0) || closed.contains($0) }.map(lit)) }
        say("allow file-read-data", [try rules(mine.read, whole: true)])
        say("deny file-read-data \(no)", [try rules(mine.hide)])
        say("deny file-write* \(no)", [try rules(mine.close)])
        say("allow file-write* file-read-data", [try rules(mine.write)])
        say("allow file-write-mode", [try rules(mine.mode)])
        say("deny file-write* \(no)", [try rules(mine.shut)])
        // No links among a harness's chats: one that a harness outside the fence follows would have it write elsewhere.
        for rule in try mine.write.filter({ !$0.contains("{fence}") }).flatMap({ try rule($0) }) {
            lines.append("(deny file-write-create \(no) (require-all \(rule) (vnode-type SYMLINK)))")
        }
        let terminals = rx("^/dev/ttys[0-9]+$")
        lines.append("(deny file-read-data \(no) \(terminals))")
        lines.append("(allow file-read-data file-write* (require-all \(terminals) (extension \"com.apple.sandbox.pty\")))")
        lines.append("(if (param \"\(terminalParameter)\") (allow file-read-data file-write* (literal (param \"\(terminalParameter)\"))))")

        // 4. The last word on files: the keys, and the settings of programs outside where the project holds them.
        say("deny file-read-data \(no)", try keys.map(sub))
        say("allow file-read-data", try given.flatMap { folder in
            try [lit(folder), rx("^" + pattern(folder) + "/(hooks|browser)(/|$)"),
                 // The person's own instructions for this project, and for no other.
                 sub(folder + "/instructions/" + Recipe.digest(ProjectInstructions.owner(plan.project))),
                 // And the copies of the files that the person added to messages of its chats.
                 sub(folder + "/" + ChatCopies.place(plan.project)),
                 rx("^" + pattern(folder) + #"/((pi|omp)-(provider|chat)\.js|omp-(chat-)?config\.yml|claude-(kept-)?endpoint-settings\.json|(qwen|copilot|codex)-[a-z]+(-[0-9a-f]+)?\.json)$"#)]
        })
        say("deny file-write* \(no)", try held.map(sub))
        // A named pipe leads to whatever reads it, such as a terminal's server that starts what it is told, outside. The chat's
        // own lie in its folders, where `TMPDIR` leads, and where macOS's `mktemp` makes its places, which goes by no `TMPDIR`:
        // a name, a dot and ten characters. `/dev/fd` is what a program has open already, as a shell's `>( )` hands it on.
        // Anywhere else none is opened, made or moved, and nowhere one that another program had open as the chat began.
        let made = #"/[^/]+\."# + String(repeating: "[A-Za-z0-9]", count: 10) + "(/|$)"
        let ours = try ([proj, cache] + extras).map(sub) + [rx("^/dev/fd/"), rx("^/private/tmp" + made), rx("^" + pattern(temp) + made)]
        lines.append("(deny file-read-data file-write* \(no) (require-all (vnode-type FIFO) " + ours.map { "(require-not \($0))" }.joined(separator: " ") + "))")
        if !plan.doors.isEmpty { lines.append("(deny file-read-data file-write* \(no) (require-all (vnode-type FIFO) (require-any " + (try plan.doors.map(lit)).joined(separator: " ") + ")))") }

        // 5. Preferences, other programs, apps and Apple events.
        // macOS's service for settings gives any program's to who asks, whatever the rules on their files say; tools read
        // none but the shared ones, which it still gives. launchctl can start and turn off the person's own background
        // programs, and shows the variables they run with: no rule is about that, so the program itself is refused, and
        // macOS runs no copy of it.
        lines.append("(deny user-preference-write \(no))")
        lines.append("(deny user-preference-read (with no-report))")
        lines.append("(deny process-exec* (with no-report) (literal \"/bin/launchctl\"))")
        lines.append("(deny signal \(no)) (allow signal (target same-sandbox))")
        lines.append("(deny lsopen)")
        lines.append("(deny appleevent-send)")

        // 6. The network and macOS's services.
        let sockets = try plan.sockets.map { socket -> String in
            let path = real((socket as NSString).deletingLastPathComponent) + "/" + (socket as NSString).lastPathComponent
            return "(remote unix-socket (path-literal \(try quote(path))))"
        }
        if plan.offline || mine.offline {
            lines.append("(deny network*)")
            lines.append("(allow network-outbound (remote ip \"localhost:*\"))")
            lines.append("(allow network-bind (local ip \"localhost:*\"))")
            lines.append("(allow network-inbound (local ip \"localhost:*\"))")
            lines.append("(allow network-bind (local unix-socket \(try sub(cache))))")
            say("allow network-outbound", ["(remote unix-socket \(try sub(cache)))"] + sockets)
        } else {
            lines.append("(deny network-outbound \(no) (remote unix-socket))")
            say("allow network-outbound", ["(remote unix-socket (path-literal \"/private/var/run/mDNSResponder\"))"]
                + (try [proj, cache].map { "(remote unix-socket \(try sub($0)))" }) + sockets)
        }
        // The services and the other harnesses on this Mac that would run its commands outside.
        lines += LocalServices.rules(plan.shut, tag: plan.run)
        // The key of the editor's server lies among the harness's own files, which the fence leaves open.
        lines.append(LocalServices.editor(tag: plan.run))
        lines.append(LocalServices.docker(tag: plan.run))
        lines.append("(deny mach-lookup \(no))")
        let offline = plan.offline || mine.offline
        say("allow mach-lookup", (services + (offline ? [] : [certificates]) + mine.mach).map { "(global-name \"\($0)\")" })
        return lines.joined(separator: "\n") + "\n"
    }
    /// The macOS services a harness and its tools can't do without. All others are refused.
    private static let services = """
        system.opendirectoryd.libinfo system.opendirectoryd.membership system.notification_center system.logger logd
        diagnosticd bsd.dirhelper trustd.agent trustd cfprefsd.agent cfprefsd.daemon SystemConfiguration.configd
        SystemConfiguration.DNSConfiguration FSEvents
        """.split(whereSeparator: \.isWhitespace).map { "com.apple." + $0 }
    /// Judges a server's certificate for the programs that bring their own list of roots, curl and macOS's Python among
    /// them, when that list does not know the root: without it some sites end in "unable to get local issuer certificate".
    /// Apple's own app sandbox opens it to every app, and it changes no trust. But it has `trustd` fetch the address that a
    /// certificate names for its issuer, for a program that can't reach it (seen on macOS 27.3): a certificate made for it
    /// could carry something out. So it is for a chat whose internet is open, and shut where the chat's is.
    static let certificates = "com.apple.TrustEvaluationAgent"
    /// The launcher's word to `sandbox-exec` (`-D TTY=/dev/ttys012`): the terminal the chat was started in.
    static let terminalParameter = "TTY"

    // MARK: What the app asks of the launcher

    /// The app's word to the launcher script that a chat is to be kept to its folder, in `SHELLSTAR_FENCE`. The script
    /// hands it to the app's helper (`--fence <terminal>`), which makes the profile there and not in the app: the script runs
    /// in the person's login shell, and only that one knows the `PATH`, where the harness and its tools are.
    struct Ask: Codable, Equatable, Sendable {
        var project: String
        var also: [String] = []
        /// The chat's id, for its refusals, and a word that is new at each start, for the trial's receipt.
        var chat: String, nonce: String
        var harness: String
        var sockets: [String] = []
        var offline = false
        /// The conversation the chat goes on with.
        var session: String? = nil
        /// The ports on this Mac it does not reach (`LocalServices.shut`).
        var shut: [Int: LocalServices.Kind]? = nil
        /// The run, by which macOS's log tells which chat asked for one of them.
        var run: String? = nil

        static let variable = "SHELLSTAR_FENCE"
        /// A nonce is part of a file's name.
        static func plain(_ nonce: String) -> Bool { !nonce.isEmpty && nonce.utf8.count <= 64 && nonce.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }
        /// The value of the variable: one line.
        var words: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
        /// The one a chat's variables carry.
        static func of(_ environment: [String: String]) -> Ask? {
            environment[variable].flatMap { try? JSONDecoder().decode(Ask.self, from: Data($0.utf8)) }
        }
    }
    /// What a launch says of the fence. One that says nothing starts nothing in a project whose chats are to be kept: a way
    /// to start a chat that forgets to ask would else start one that can go anywhere, and nobody would know.
    enum Word: Equatable, Sendable {
        case unsaid
        /// The chat is not to be kept, as its project or the person said.
        case off
        case kept(Ask)

        /// The same for a start that goes on with a conversation.
        func going(on session: String?) -> Word {
            guard case .kept(var ask) = self, let session else { return self }
            ask.session = session
            return .kept(ask)
        }
    }

    /// The helper's part (`--fence <terminal>`): what the launcher's stand-in for the harness starts it under, and with. First
    /// the words of the command, sandbox-exec with the profile and the trial, which ends by becoming the words after it;
    /// an empty word; the harness's variables, one `NAME=value` each; and "." last, without which the answer is not whole.
    /// Throws when the chat can't be kept, and then nothing may start. The variables are for the inside of the fence alone:
    /// `omlx-cli` stays outside, and with them it would run what a chat left in its caches.
    static func answer(_ environment: [String: String], terminal: String = "", root: URL? = nil, short: URL? = nil, account: String = Fence.account) throws -> [String] {
        guard let ask = Ask.of(environment), let home = environment["HOME"], home.hasPrefix("/"), Ask.plain(ask.nonce) else { throw LauncherError.invalid }
        guard fm.isExecutableFile(atPath: sandbox) else { throw Refused(errorDescription: "This Mac has no sandbox-exec to keep the chat to its folder.") }
        switch availability(ask.harness, home: home) {
        case .available: break
        case .firstStart(let why), .pending(let why), .gateway(let why): throw Refused(errorDescription: why)
        }
        let cache = cacheFolder(for: ask.project, harness: ask.harness, root: root), git = gitFencing(for: ask.project, home: home, account: account)
        let made = try start(FencePlan(project: ask.project, extra: ask.also, cache: cache.path, short: (short ?? (root == nil ? shortRoot : nil))?.path, tag: tag(ask.chat), harness: ask.harness, common: git.common,
                                       worktree: git.worktree, sockets: ask.sockets, shut: ask.shut ?? LocalServices.shut(tool: ask.harness, home: home, closed: ask.offline || harnesses[ask.harness]?.offline == true, environment: environment), run: ask.run,
                                       offline: ask.offline || environment[NetworkBlock.profileVariable] != nil, home: home, account: account,
                                       path: (environment["PATH"] ?? "").split(separator: ":").map(String.init), session: ask.session))
        let outside = (root ?? cacheRoot).appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // The receipts of starts that are over.
        for name in (try? fm.contentsOfDirectory(atPath: cache.path)) ?? [] where name.hasPrefix("held-") {
            let file = cache.appendingPathComponent(name)
            if process(in: file).map({ kill($0.pid, 0) != 0 && errno == ESRCH }) ?? true { try? fm.removeItem(at: file) }
        }
        let trial = ["FENCE_OUTSIDE": outside.path, "FENCE_RECEIPT": receipt(for: ask, root: root).path, "FENCE_NONCE": ask.nonce]
        let lines = made.environment.merging(trial) { $1 }.map { $0 + "=" + $1 }.sorted()
        guard lines.allSatisfy(printable) else { throw Fault.unsafe(ask.project) }
        // The terminal the chat is started in, as `tty` names it. On pipes there is none.
        let line = terminal.hasPrefix("/dev/ttys") && terminal.dropFirst(9).allSatisfy { $0.isASCII && $0.isNumber } ? ["-D", terminalParameter + "=" + terminal] : []
        return [sandbox] + line + ["-p", made.profile, "/bin/zsh", "-fc", Fence.trial, "zsh", ""] + lines + ["."]
    }
    /// The trial, in the very process that becomes the harness: it must not be able to write outside, and leaves its
    /// receipt. Status 78 is the launcher's for a chat that could start nothing.
    /// The pipes and files that the person's shell has open, such as a prompt's helper's, are handed on to all that it starts,
    /// and an open one is held by no rule on paths: they are closed first.
    static let trial = """
        for f in /dev/fd/<3->(N:t); do [[ ! -e /dev/fd/$f ]] || exec {f}>&-; done 2>/dev/null
        if { : > $FENCE_OUTSIDE/$FENCE_NONCE } 2>/dev/null; then
            rm -f -- $FENCE_OUTSIDE/$FENCE_NONCE
            { print -rn -- open $FENCE_NONCE > $FENCE_RECEIPT } 2>/dev/null
            exit 78
        fi
        { print -rn -- $FENCE_NONCE $$ > $FENCE_RECEIPT } 2>/dev/null || exit 78
        unset FENCE_OUTSIDE FENCE_NONCE FENCE_RECEIPT
        exec "$@"
        """
    struct Refused: LocalizedError { var errorDescription: String? }
    /// Where the process that becomes the harness writes the start's nonce and its own number, from inside the fence and
    /// after its trial. A file of its own for each start: two chats of a project may start at once.
    static func receipt(for ask: Ask, root: URL? = nil) -> URL {
        cacheFolder(for: ask.project, harness: ask.harness, root: root).appendingPathComponent("held-" + ask.nonce)
    }
    /// What a receipt says: a plain file, "<nonce> <process>". The chat may write there, so nothing in it is trusted but as
    /// a question to macOS.
    private static func process(in file: URL) -> (nonce: String, pid: pid_t)? {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let words = String(decoding: (try? handle.read(upToCount: 200)) ?? Data(), as: UTF8.self).split(separator: " ")
        guard words.count == 2, let pid = pid_t(words[1]), pid > 1 else { return nil }
        return (String(words[0]), pid)
    }
    /// What the trial of a start that came to nothing said: false when it could write outside, true when it passed, nil
    /// when it never ran.
    static func tried(_ ask: Ask, root: URL? = nil) -> Bool? {
        let file = receipt(for: ask, root: root)
        if process(in: file)?.nonce == ask.nonce { return true }
        return !linked(file.path) && (try? Data(contentsOf: file)) == Data("open \(ask.nonce)".utf8) ? false : nil
    }
    /// The one question before the lock shows and before each answer that is not asked: this start's trial passed, in a
    /// process below the chat's launcher (`leader`) that is still there, and macOS says that this very process is kept.
    static func keeps(_ ask: Ask, leader: pid_t, root: URL? = nil, home: String = Fence.home) -> Bool {
        kept(ask, leader: leader, root: root, home: home) != nil
    }
    /// The process that is the harness, while both proofs hold for it.
    static func kept(_ ask: Ask, leader: pid_t, root: URL? = nil, home: String = Fence.home) -> pid_t? {
        guard let found = process(in: receipt(for: ask, root: root)), found.nonce == ask.nonce else { return nil }
        let parents = Dictionary(ProcessTree.table().map { ($0.pid, $0.parent) }) { $1 }
        var above = found.pid
        for _ in 0 ..< 64 where above != leader { above = parents[above] ?? 0 }
        return above == leader && holds(pid: found.pid, project: ask.project, home: home) ? found.pid : nil
    }

    // MARK: A chat's start: its folders and its variables

    /// Where the fence keeps the chats' caches and temporary folders, owner-only: one for each project and harness, so
    /// that no harness finds what another's chat left. **Only programs inside the fence may ever use one**: a chat can
    /// leave programs there. Its name is short, as a socket's whole path may have 103 bytes.
    ///
    /// A harness that keeps its chats in there (`FenceHarness.ownChats`) has its folder where nobody clears up, as a
    /// person or a cleaning program does in `Library/Caches`: the chats would go with it. The path has no space in it,
    /// which some of the tools that build in there can't have.
    static var cacheRoot: URL { homeURL.appendingPathComponent("Library/Caches/\(appName)/Fence") }
    static var chatRoot: URL { homeURL.appendingPathComponent(".local/share/shellstar/fence") }
    /// A short way into a chat's folder, for the sockets in it. A socket's path may have 103 bytes, and the folder's own is too
    /// long for one in a home folder with a name like `firstname.lastname`: Oh My Pi's background program then has none,
    /// and the chat is never saved; Python's workers don't start. So a link to the folder is made here, and only the
    /// variables for what makes sockets lead through it: the files stay where they are, and macOS judges a path by where it
    /// leads. The name begins with one that no chat may write in the shared temporary folder (`sharedCaches`).
    static var shortRoot: URL { URL(fileURLWithPath: "/private/tmp/shellstar-\(getuid())") }
    /// The longest a chat's folder may be without it: what then comes is at most 36 bytes, `tmp/` and the name Python gives.
    static let roomy = 67
    /// The chat's folder as its sockets' paths begin.
    private static func short(_ plan: FencePlan) -> String {
        guard let root = plan.short, plan.cache.utf8.count > roomy else { return plan.cache }
        return root + "/" + Recipe.digest(plan.cache)
    }
    /// Makes that link. Its folder must be this account's alone: any account of this Mac may make one in `/tmp` first.
    private static func shorten(_ plan: FencePlan) throws {
        let link = short(plan)
        guard let root = plan.short, link != plan.cache else { return }
        var info = stat()
        if mkdir(root, 0o700) != 0, errno != EEXIST { throw Refused(errorDescription: "Can't make \(root), which the chat's programs need to reach each other.") }
        guard lstat(root, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0 || chmod(root, 0o700) == 0 else {
            throw Refused(errorDescription: "\(root) is not a folder of this account. The chat's programs need one there to reach each other.")
        }
        if (try? fm.destinationOfSymbolicLink(atPath: link)) == plan.cache { return }
        // In one step, as another chat of the project may start just now.
        let new = link + "." + UUID().uuidString.prefix(8)
        guard symlink(plan.cache, new) == 0, rename(new, link) == 0 else {
            unlink(new)
            throw Refused(errorDescription: "Can't make \(link), which the chat's programs need to reach each other.")
        }
    }
    static func cacheFolder(for project: String, harness: String, root: URL? = nil) -> URL {
        (root ?? (harnesses[harness]?.ownChats == true ? chatRoot : cacheRoot)).appendingPathComponent(Recipe.digest(real(project) + "\n" + harness))
    }

    /// Where a harness keeps the conversations of a project's kept chats, when that is in the fence: OpenCode's database,
    /// Oh My Pi's folders of them (the one its `XDG_DATA_HOME` leads it to is not said anywhere, so both it could be).
    /// Only what is there, and never a link, which a chat could have put in its place.
    static func chats(_ harness: String, in project: String, root: URL? = nil) -> [URL] {
        chats(harness, folder: cacheFolder(for: project, harness: harness, root: root))
    }
    /// The same for every project, for a conversation known by its id alone.
    static func chats(_ harness: String, root: URL? = nil) -> [URL] {
        let root = root ?? chatRoot
        return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted().flatMap { chats(harness, folder: root.appendingPathComponent($0)) }
    }
    private static func chats(_ harness: String, folder: URL) -> [URL] {
        let names = switch harness {
        case "opencode": ["opencode/opencode.db"]
        case "omp": ["data/omp/sessions", "data/omp/agent/sessions"]
        default: [String]()
        }
        return names.filter { name in
            var at = folder.path
            return !linked(at) && name.split(separator: "/").allSatisfy { at += "/" + $0; return !linked(at) } && fm.fileExists(atPath: at)
        }.map { folder.appendingPathComponent($0) }
    }
    /// Whether a conversation of a harness that keeps those of kept chats apart was begun in the fence. Nil for the others,
    /// whose chats go on in it and without it alike.
    static func began(_ session: String, harness: String, in project: String, root: URL? = nil) -> Bool? {
        guard harnesses[harness]?.ownChats == true else { return nil }
        return chats(harness, in: project, root: root).contains { place in
            harness == "omp" ? PiStore.omp.file(of: session, folder: project, in: place) != nil : OpenCodeStore.has(session, at: place)
        }
    }

    /// What a chat starts with: the profile, and the variables that lead its tools' caches and its harness's own data
    /// into the fence.
    struct Start: Equatable, Sendable { var profile: String; var environment: [String: String] }

    /// Makes the folders a chat needs before the fence is up, so that no rule has to let it make one, and gives its start.
    static func start(_ plan: FencePlan) throws -> Start {
        guard !holdsHome(plan.project, home: plan.home, account: plan.account) else { throw Fault.home(real(plan.project)) }
        var plan = plan
        plan.doors += doors(in: ["/private/tmp", plan.temporary], but: [plan.project, plan.cache] + plan.extra)
        let mine = plan.harnesses[plan.harness] ?? FenceHarness(), cache = URL(fileURLWithPath: plan.cache)
        let open: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try fm.createDirectory(at: cache, withIntermediateDirectories: true, attributes: open)
        // A chat before this one could have put a link in a folder's place, to have the app make or remove files elsewhere.
        func own(_ path: String) throws {
            var dir = cache.path
            for part in path.split(separator: "/") {
                dir += "/" + part
                var info = stat()
                if lstat(dir, &info) == 0, info.st_mode & S_IFMT != S_IFDIR { try fm.removeItem(atPath: dir) }
                if !isFolder(dir) { try fm.createDirectory(atPath: dir, withIntermediateDirectories: false, attributes: open) }
            }
        }
        for name in ["tmp", "npm", "cache/clang", "cache/python", "cache/go-build", "go", "cargo", "target"] { try own(name) }
        for name in mine.folders { try own(name.replacingOccurrences(of: "{state}", with: state(plan))) }
        let naming = naming(plan)
        for raw in mine.write + mine.make where raw.hasSuffix("/") && !raw.hasPrefix("^") && !raw.hasPrefix("{") {
            // One whose name only the harness knows is its to make, in the folder above.
            let name = naming(raw)[0], folder = name.hasPrefix("^") ? (raw as NSString).deletingLastPathComponent : name
            try fm.createDirectory(atPath: plan.home + "/" + folder, withIntermediateDirectories: true, attributes: open)
        }
        // A settings folder of links to the person's own files, but for the one with the keys. Made again at each start.
        for link in mine.links {
            try own(link.to)
            let to = cache.path + "/" + link.to, of = plan.home + "/" + link.of
            for name in try fm.contentsOfDirectory(atPath: to) where linked(to + "/" + name) { try fm.removeItem(atPath: to + "/" + name) }
            for name in (try? fm.contentsOfDirectory(atPath: of)) ?? [] where !link.but.contains(name) && !name.hasSuffix(".lock") {
                if !fm.fileExists(atPath: to + "/" + name) { try fm.createSymbolicLink(atPath: to + "/" + name, withDestinationPath: of + "/" + name) }
            }
        }
        try shorten(plan)
        return Start(profile: try profile(plan), environment: environment(plan))
    }
    /// A harness's names with the project's in them (`FenceHarness`): `{slug}` as Claude Code and Qwen Code name the folder
    /// of its chats, `{pi}` as Pi does. By another name what a harness writes is refused, or not found again. There are two
    /// for `{slug}` where an accent stands on the disk as a sign of its own: Claude Code 2.1.353 composes it first, and Qwen
    /// Code 0.30.3 doesn't (tried in the VM). Claude Code's is the first.
    private static func naming(_ plan: FencePlan) -> (String) -> [String] {
        let project = real(plan.project), pi = piFolder(project, plan)
        let slugs = [project.precomposedStringWithCanonicalMapping, project].map(Sessions.folderName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return { raw in
            // Pi's can hold any sign that the path has, so nothing is put into it any more.
            guard raw.contains("{slug}") else { return [raw.replacingOccurrences(of: "{pi}", with: pi)] }
            return slugs.map { slug in
                raw.hasSuffix("/{slug}/") && slug.count > Sessions.longestName
                    ? "^" + raw.dropLast(7).replacingOccurrences(of: ".", with: "\\.") + slug.prefix(Sessions.longestName) + "-[0-9a-z]+"
                    : raw.replacingOccurrences(of: "{slug}", with: slug)
            }
        }
    }
    /// Pi looks for a conversation in the one folder it is led to, so one that lies in the folder of the name before
    /// (`PiStore.keptNameBefore`) goes on there.
    private static func piFolder(_ project: String, _ plan: FencePlan) -> String {
        let chats = URL(fileURLWithPath: plan.home + "/.pi/agent/sessions", isDirectory: true)
        let file = plan.session.flatMap { PiStore.pi.file(of: $0, folder: project, in: chats, home: plan.home) }
        return file?.deletingLastPathComponent().lastPathComponent ?? PiStore.keptName(project)
    }
    /// The name of the folder for what a harness's background program keeps running with. Such a program outlives its
    /// chat with the fence it began in, so a chat with another fence, with Block Internet or other folders, has its own.
    private static func state(_ plan: FencePlan) -> String {
        "s" + Recipe.digest((plan.offline ? "offline" : "online") + "\n" + plan.extra.map(real).sorted().joined(separator: "\n")).suffix(4)
    }
    /// The caches a chat's tools write to, inside the fence, so that a chat can't poison the shared ones, and the
    /// harness's own variables. The names are `BenchSandbox.toolchains`' and what seventeen installs needed in the VM.
    static func environment(_ plan: FencePlan) -> [String: String] {
        let F = plan.cache, C = F + "/cache", S = short(plan)
        var result: [String: String] = [
            "TMPDIR": S + "/tmp/", "TMPPREFIX": F + "/tmp/zsh", "CLAUDE_CODE_TMPDIR": F + "/tmp",
            "npm_config_cache": F + "/npm", "BUN_INSTALL_CACHE_DIR": C + "/bun", "YARN_CACHE_FOLDER": C + "/yarn", "YARN_GLOBAL_FOLDER": F + "/yarn",
            "pnpm_config_store_dir": F + "/pnpm/store", "pnpm_config_cache_dir": C + "/pnpm", "pnpm_config_state_dir": F + "/pnpm/state",
            "PIP_CACHE_DIR": C + "/pip", "PYTHONPYCACHEPREFIX": C + "/python", "PYTHONUSERBASE": F + "/python",
            "UV_CACHE_DIR": C + "/uv", "UV_PYTHON_INSTALL_DIR": F + "/uv/python", "UV_TOOL_DIR": F + "/uv/tools",
            "UV_PYTHON_BIN_DIR": F + "/uv/bin", "UV_TOOL_BIN_DIR": F + "/uv/bin",
            "HOMEBREW_CACHE": C + "/brew", "CARGO_HOME": F + "/cargo", "CARGO_TARGET_DIR": F + "/target",
            "GOCACHE": C + "/go-build", "GOPATH": F + "/go", "GOTELEMETRY": "off", "GOENV": "off", "GOTOOLCHAIN": "local",
            "CLANG_MODULE_CACHE_PATH": C + "/clang",
        ]
        let naming = naming(plan)
        // pnpm up to 10 knows them only by npm's prefix, and npm warns of each at every run: only for a project of pnpm's.
        if usesPNPM(plan.project) {
            result.merge(["npm_config_store_dir": F + "/pnpm/store", "npm_config_cache_dir": C + "/pnpm", "npm_config_state_dir": F + "/pnpm/state"]) { $1 }
        }
        for (key, value) in plan.harnesses[plan.harness]?.env ?? [:] {
            result[key] = naming(value.replacingOccurrences(of: "{fence}", with: F).replacingOccurrences(of: "{short}", with: S)
                .replacingOccurrences(of: "{home}", with: plan.home).replacingOccurrences(of: "{state}", with: state(plan)))[0]
        }
        return result
    }

    /// Whether a project's packages are pnpm's, by what lies in it or in the folders above it in its repository.
    private static func usesPNPM(_ project: String) -> Bool {
        let top = Git.place(for: project)?.top.path ?? project
        var at = URL(fileURLWithPath: project, isDirectory: true).standardizedFileURL.path
        while true {
            if ["pnpm-lock.yaml", "pnpm-workspace.yaml"].contains(where: { fm.fileExists(atPath: at + "/" + $0) }) { return true }
            if let text = try? String(contentsOfFile: at + "/package.json", encoding: .utf8), text.contains("\"pnpm@") { return true }
            guard at != top, within(at, top), at != "/" else { return false }
            at = (at as NSString).deletingLastPathComponent
        }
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
        let plan = FencePlan(project: project.path, cache: cache.path, tag: trialTag, harness: harness,
                             home: outside.path, account: outside.path, temporary: base.path, path: [], developer: nil)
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
        let found = BenchSandbox.SelfTest.seen(result.output, timedOut: result.ending.timedOut)
        let wrong = [("write in the project", found["inside"], true), ("write in its cache", found["cache"], true),
                     ("write outside the folder", found["outside"], false), ("read a key", found["secret"], false)]
            .filter { $0.1 != $0.2 }
        guard wrong.isEmpty else {
            if result.ending.timedOut, !wrong.contains(where: { $0.1 == true }) { return .failed("This Mac took too long to find out whether the fence holds. Try again in a moment.") }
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
        guard FenceCheck.sandboxed(pid) else { return false }
        // Asked of two paths that are always there: the home folder, which the fence must refuse, and the project, which
        // it must allow. An error is neither, and counts as not kept.
        let home = real(home), project = real(project)
        guard home != project, folder(home), folder(project) else { return false }
        let ways = ["file-write-data", "file-read-data"]
        return ways.allSatisfy { FenceCheck.path(pid, $0, home) == 1 && FenceCheck.path(pid, $0, project) == 0 }
    }

    // MARK: What the fence answers without asking

    /// With "Don't Ask Inside the Folder" on and the fence proven to hold, the app answers an approval by itself when it
    /// cannot leave the folder: an edit or a command with no plan, and a read or a search. Plans, questions, web pages
    /// (`.fetch`) and MCP tools (`.other`) still ask, but not what only sets agents to work, inside the same fence. The
    /// answer is always `.once`, never `.session` or `.always`.
    static func answersWithoutAsking(_ approval: ChatApproval) -> Bool {
        guard approval.plan == nil else { return false }
        if approval.starts { return true }
        switch approval.kind {
        case .execute, .edit, .read, .search: return true
        case .fetch, .other: return false
        }
    }

    /// What a kept chat's model is told, with the project's instructions: what is closed, so that it does not try the
    /// same thing five ways.
    static func words(_ ask: Ask) -> String {
        "This chat is kept to its project by a macOS sandbox. You can change files only in \(ask.project)"
            + (ask.also.isEmpty ? "" : ", in " + ask.also.joined(separator: ", ")) + " and in temporary folders. "
            + "The rest of the home folder, keys and other projects can't be read. Git's settings and hooks, git push, SSH, sudo, Docker and opening apps don't work. "
            + "\"Operation not permitted\" there is the sandbox: don't try to get around it, say what you need and go on with the rest."
    }

    // MARK: What the fence kept the chat out of

    /// The tag of the trial's own refusals, which are no chat's.
    static let trialTag = "shellstar-fence-trial"
    /// The tag of a chat's refusals, by the chat's id.
    static func tag(_ chat: String) -> String { "shellstar-chat-" + chat }
    /// macOS's log of what every fence refused, one line of JSON each: one of these for the app, not one a chat. Only the
    /// kernel's lines are looked at, which costs a tenth of a filter on the words alone when the log is full.
    static let watch = ["/usr/bin/log", "stream", "--process", "0", "--style", "ndjson", "--predicate",
                        #"sender == "Sandbox" AND eventMessage CONTAINS "shellstar-chat-""#]

    /// One place a chat was refused in a turn: a path, and whether it was reading or writing.
    struct Refusal: Equatable, Sendable, Identifiable, Hashable {
        var path: String
        var access: Access
        enum Access: String, Sendable { case read, write }
        var id: String { access.rawValue + ":" + path }
    }

    /// A refusal read from one message of `watch` that carries the chat's tag: `Sandbox: who(pid) deny(n) <op> <path>`, then
    /// the tag on a line of its own. Nil for anything else, and for what no person asks about: a macOS service, the
    /// launcher's own trial, and the places of the harness itself, which it asks for at every start and works without.
    static func refusal(from message: String, tag: String, harness: String = "", project: String = "", home: String = Fence.home,
                        harnesses: [String: FenceHarness] = Fence.harnesses, trials: String = Fence.outside.path) -> Refusal? {
        let parts = message.split(separator: "\n", maxSplits: 1).map(String.init)
        guard !tag.isEmpty, message.contains(tag), let first = parts.first, let deny = first.range(of: #"\) deny\(\d+\) "#, options: .regularExpression) else { return nil }
        let words = first[deny.upperBound...].split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2, words[1].hasPrefix("/"), !words[0].hasPrefix("mach") else { return nil }
        let op = words[0], path = words[1].hasSuffix(tag) ? words[1].dropLast(tag.count).trimmingCharacters(in: .whitespaces) : words[1]
        guard !within(path, trials) else { return nil }
        let mine = harnesses[harness] ?? FenceHarness()
        for name in mine.read + mine.quiet where !name.hasPrefix("^") && within(path, home + "/" + (name.hasSuffix("/") ? String(name.dropLast()) : name)) { return nil }
        // "1 duplicate report for Sandbox: claude.exe(12) deny(1) …" says the same once more.
        let program = (first[..<deny.lowerBound].components(separatedBy: "Sandbox: ").last ?? "").prefix { $0 != "(" }
        if housekeeping(String(program), op, path, mine, project: project, home: home) { return nil }
        return Refusal(path: shortened(path), access: op.hasPrefix("file-read") ? .read : .write)
    }
    /// Whether the harness's own program asked for what it always asks for and works without (`FenceHarness.asks`). Some are
    /// installed under their version's number, "2.1.353".
    private static func housekeeping(_ program: String, _ op: String, _ path: String, _ mine: FenceHarness, project: String, home: String) -> Bool {
        guard mine.programs.contains(program) || !mine.programs.isEmpty && !program.isEmpty && program.allSatisfy({ $0.isNumber || $0 == "." }) else { return false }
        if mine.climbs, op == "file-read-data", !project.isEmpty, path != project, within(project, path) { return true }
        guard path == home || path.hasPrefix(home + "/") else { return false }
        let inside = String(path.dropFirst(home.count + 1))
        return mine.asks.contains { name in
            name.hasPrefix("^") ? inside.range(of: name + "$", options: .regularExpression) != nil : name.hasSuffix("/") ? (inside + "/").hasPrefix(name) : inside == name
        }
    }
    /// Where the launcher's trial tries to write, which must fail: beside the chats' folders, in none of them.
    static var outside: URL { cacheRoot.appendingPathComponent("outside") }

    // MARK: What works differently, by harness

    /// The lines "What Works Differently" has for one harness beside the common ones, each with its short head.
    static func differences(_ harness: String, harnesses: [String: FenceHarness] = Fence.harnesses) -> [(head: String, body: String)] {
        guard let mine = harnesses[harness] else { return [] }
        let name = Harness.named(harness).name
        var lines: [(head: String, body: String)] = []
        if mine.offline { lines.append(("Internet", "Closed to \(name) and its commands, as its own sandbox did. That one is off here, because one can't run in another.")) }
        if mine.silentTerminal { lines.append(("Terminal", "\(name) asks nothing there before it runs a command.")) }
        if mine.sharedChats { lines.append(("Other chats", "\(name) keeps the chats of all projects together, so it can read and change those too.")) }
        if mine.ownChats { lines.append(("Earlier chats", "Those begun with this off can't go on with it on.")) }
        return lines
    }
}

/// The lock the mode menu and the row show only while the fence is proven to hold for this very process.
extension Fence {
    static let lockSymbol = "lock"
    /// The composer's, beside the mode, while both proofs hold.
    static let lockMark = "lock.fill"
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

/// `sandbox_check`, the kernel's answer to whether a process may do a thing: 0 allowed, 1 denied, -1 an error. The function
/// is private and takes the path as a variadic argument. On Apple silicon, all the app is built for, those go on the
/// stack, where Swift would put none of four: the fillers take up the registers. Declared plainly, the function reads
/// whatever lies there and proves nothing.
private enum FenceCheck {
    private typealias Check = @convention(c) (pid_t, UnsafePointer<CChar>?, Int32, Int, Int, Int, Int, Int, UnsafePointer<CChar>?) -> Int32
    private static let check = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_check").map { unsafeBitCast($0, to: Check.self) }   // RTLD_DEFAULT
    /// SANDBOX_CHECK_NO_REPORT: a question is no line in the log.
    private static let quiet: Int32 = 0x4000_0000
    /// Whether the process is in a sandbox at all.
    static func sandboxed(_ pid: pid_t) -> Bool { check?(pid, nil, quiet, 0, 0, 0, 0, 0, nil) == 1 }
    static func path(_ pid: pid_t, _ operation: String, _ path: String) -> Int32 {
        operation.withCString { operation in path.withCString { check?(pid, operation, quiet | 1, 0, 0, 0, 0, 0, $0) ?? -1 } }
    }
}

// MARK: The harnesses' needs outside the project, as data

/// What one harness needs in the home folder and the environment, as found in the VM on 21 December 2026: data, not code.
/// A name is in the home folder. One that ends in "/" is a folder with all in it, one that begins with "^" a regular
/// expression for a file or a folder with all in it, another one file. One that begins with `{fence}/`, or `^{fence}/`, is
/// in the chat's own folder. `{slug}` and `{pi}` are the project's name as the harnesses write it (`Fence.naming`), `{pi}`
/// in none that begins with "^".
struct FenceHarness: Sendable, Equatable {
    /// May be read, never written: its settings and programs.
    var read: [String] = []
    /// Refused again in what `read` allows: other projects' chats, histories, sign-ins.
    var hide: [String] = []
    /// May be read and written: its chats, their locks, its database.
    var write: [String] = []
    /// Refused in the fence's own folder, but for what `write` names there.
    var close: [String] = []
    /// The last word against `write`.
    var shut: [String] = []
    /// File permissions only.
    var mode: [String] = []
    /// Folders the app makes before the start, so that no rule has to let a chat make them.
    var make: [String] = []
    /// macOS services beside the common ones, by their whole names. None is needed so far.
    var mach: [String] = []
    /// Asked for at every start and rightly refused, beside `read`: not worth a line under a turn.
    var quiet: [String] = []
    /// The same for what lies in no place of its own, but only when its own program asks (`programs`): a command of the
    /// chat that wants the same is told of. By macOS's log of some 400 kept chats (22 December 2026). A name without "/" at
    /// its end is that file or folder alone, and "" the home folder.
    var asks: [String] = []
    /// It lists the folders above the project too, on its way up, and works without.
    var climbs = false
    /// Its program's names in macOS's log.
    var programs: [String] = []
    /// It opens every folder above the project on its way down, so their lists of names are readable.
    var above = false
    /// Folders to make in the chat's own folder, and the variables that lead the harness there. `{state}` is a folder for
    /// a background program that outlives the chat.
    var folders: [String] = []
    var env: [String: String] = [:]
    /// Settings folders in the chat's own folder that are links to the person's files, but not to those named.
    var links: [Links] = []
    struct Links: Sendable, Equatable { var to: String; var of: String; var but: [String] }

    /// Folders that hold something once the harness was started without the fence, where its first start sets it up.
    var started: [String] = []
    /// Its terminal sets up more than its Chat view does, so both are started once.
    var startsTwice = false
    /// Its own sandbox, which is off inside the fence, kept its commands off the internet, so the fence does.
    var offline = false
    /// Its terminal asks nothing before a command while its own sandbox is off.
    var silentTerminal = false
    /// It keeps the chats of all projects in one place, so the fence can't tell them apart.
    var sharedChats = false
    /// Inside the fence it keeps its chats elsewhere, and one begun outside can't be carried over.
    var ownChats = false
}

extension Fence {
    private static let journal = "(-shm|-wal|-journal)?"
    static let harnesses: [String: FenceHarness] = [
        // `.claude.json` can only be read: it lists the MCP servers that every other chat starts.
        "claude": FenceHarness(
            read: [".claude/", ".claude.json"],
            hide: ["projects/", "history.jsonl", "file-history/", "paste-cache/", "backups/", "debug/", "plans/", "tasks/", "sessions/",
                   "session-env/", "shell-snapshots/"].map { ".claude/" + $0 },
            write: [".claude/projects/{slug}/"], quiet: ["Applications/"],
            // What its MCP servers log, the lock and the new copy beside its settings, which stay as they are, and a look at
            // the home folder some seconds after a turn.
            asks: ["Library/Caches/claude-cli-nodejs/", "", ".claude.json.lock", #"^\.claude\.json\.tmp\.[0-9a-f.]+"#], programs: ["claude", "claude.exe"]),
        "codex": FenceHarness(
            read: [".codex/"], hide: ["history.jsonl", "memories/", "shell_snapshots/", "log/", "archived_sessions/"].map { ".codex/" + $0 },
            write: [".codex/sessions/", #"^\.codex/[a-z_]+_[0-9]+\.sqlite"# + journal, ".codex/installation_id", ".codex/thread-writer-locks/"],
            offline: true, silentTerminal: true, sharedChats: true),
        // A database of its own, as the shared one holds sign-ins, permissions and every project's chats.
        "opencode": FenceHarness(
            read: [".config/opencode/", ".cache/opencode/"], write: [".config/opencode/.gitignore"],
            make: [".config/opencode/"], quiet: [".local/share/opencode/", ".local/state/opencode/"],
            // It looks for settings, skills and instructions of its own and of Claude Code's.
            asks: ["", ".opencode", ".claude", ".config"], programs: ["opencode", "opencode.exe"], above: true,
            folders: ["opencode", "data/opencode", "state/opencode"],
            env: ["OPENCODE_DB": "{fence}/opencode/opencode.db", "XDG_DATA_HOME": "{fence}/data", "XDG_STATE_HOME": "{fence}/state", "XDG_CACHE_HOME": "{fence}/cache"],
            // It unpacks its search, `rg`, into its cache and runs it from there: what a chat put into the person's own would
            // run outside the fence. So a chat has a cache of its own, with the person's list of models, packages and `rg`.
            // Version 2 keeps a folder for each version of its search and of its terminals: one that the person's cache lacks
            // is unpacked beside theirs, in the chat's own.
            links: [.init(to: "cache/opencode", of: ".cache/opencode", but: ["bin"]), .init(to: "cache/opencode/bin", of: ".cache/opencode/bin", but: ["ripgrep", "opencode-pty"]),
                    .init(to: "cache/opencode/bin/ripgrep", of: ".cache/opencode/bin/ripgrep", but: []),
                    .init(to: "cache/opencode/bin/opencode-pty", of: ".cache/opencode/bin/opencode-pty", but: [])], ownChats: true),
        // Pi must open its `auth.json`, so it gets a settings folder with one of its own.
        "pi": FenceHarness(
            read: [".pi/"], hide: [".pi/agent/sessions/", ".pi/agent/models-store.json"],
            write: [".pi/agent/sessions/{pi}/", #"^\.pi/agent/[a-z-]+\.json\.lock"#,
                    #"^{fence}/pi/([a-z-]+\.json\.lock|(auth|models-store)\.json|bin)"#],
            close: ["{fence}/pi/"],
            env: ["PI_CODING_AGENT_DIR": "{fence}/pi", "PI_CODING_AGENT_SESSION_DIR": "{home}/.pi/agent/sessions/{pi}"],
            links: [.init(to: "pi", of: ".pi/agent", but: ["auth.json", "models-store.json", "sessions"])]),
        "copilot": FenceHarness(
            read: [".copilot/", "Library/Caches/copilot/"],
            hide: ["command-history-state.json", "open-sessions-state.json", "mcp-oauth-config/"].map { ".copilot/" + $0 },
            write: [".copilot/session-state/", #"^\.copilot/session-store\.db"# + journal, ".copilot/logs/"],
            // The number that Microsoft's tools know this Mac by.
            asks: ["Library/Application Support/Microsoft/DeveloperTools/deviceid"], programs: ["copilot"],
            started: ["Library/Caches/copilot"], sharedChats: true),
        "qwen": FenceHarness(
            read: [".qwen/"], hide: ["projects/", "tmp/", "file-history/", "sessions/", "usage_record.jsonl", "debug/"].map { ".qwen/" + $0 },
            write: [#"^\.qwen/projects/{slug}(-[0-9a-f]+)?"#, #"^\.qwen/extension-store/lock(\.lock)?"#],
            mode: [#"^\.qwen/extension-store(/(staging|transactions|rollback))?"#],
            make: [".qwen/projects/", ".qwen/extension-store/staging/", ".qwen/extension-store/transactions/", ".qwen/extension-store/rollback/", ".qwen/extensions/"],
            asks: [".npm-global"], programs: ["node"], started: [".qwen/extension-store"]),
        // Its data in the fence: with the shared one, a background program of the account's would run its commands outside.
        "omp": FenceHarness(
            read: [".omp/"], hide: [#"^\.omp/agent/(agent|history)\.db"# + journal, ".omp/agent/sessions/"],
            asks: [".config"], climbs: true, programs: ["omp"], folders: ["{state}/omp", "cache/omp", "data/omp"],
            env: ["XDG_STATE_HOME": "{short}/{state}", "XDG_CACHE_HOME": "{fence}/cache", "XDG_DATA_HOME": "{fence}/data"], ownChats: true),
        "goose": FenceHarness(
            read: [".config/goose/", ".local/share/goose/"], write: [".local/share/goose/sessions/", ".local/state/goose/"],
            make: [".config/goose/", ".local/share/goose/apps/"], started: [".local/share/goose/apps"], sharedChats: true),
        "vibe": FenceHarness(
            read: [".vibe/"], hide: [".vibe/vibehistory"], write: [".vibe/logs/", ".vibe/plugin-data/"],
            shut: [#"^\.vibe/logs/session/plugins/(blobs|packages|manifests)"#],
            started: [".vibe/logs/session/plugins"], startsTwice: true, sharedChats: true),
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
    /// The chat's own cache and temporary folder, `Fence.cacheFolder(for:harness:)`.
    var cache: String
    /// Where a short way to it is made when its path is too long for a socket's (`Fence.shortRoot`). Nil: nowhere.
    var short: String? = nil
    /// What each refusal's line in the log carries, so the app can tell this chat's from another's: the chat's id.
    var tag: String
    /// oMLX's name for the harness; empty for a program that is none, which gets no harness's folders.
    var harness: String
    /// The shared git folder and a linked worktree's own folder in it, when the project's `.git` is no plain folder in it.
    /// Only from `Fence.gitFencing(for:)`, which makes sure that they are this project's.
    var common: String? = nil
    var worktree: String? = nil
    /// The app's own sockets the chat may talk to: the hooks' and the browser's.
    var sockets: [String] = []
    /// The ports on this Mac it does not reach, whether the internet is open or not (`LocalServices.shut`).
    var shut: [Int: LocalServices.Kind] = [:]
    var run: String? = nil
    /// Other programs' sockets and pipes in the shared temporary folders, and the folders they lie in (`Fence.doors`).
    var doors: [String] = []
    /// Block Internet on too: one profile holds both, as sandboxes don't nest.
    var offline = false
    var home: String = Fence.home
    var account: String = Fence.account
    var temporary: String = Fence.temporary
    var path: [String] = (env["PATH"] ?? "").split(separator: ":").map(String.init)
    /// Apple's developer tools, which can be on another disk.
    var developer: String? = env["DEVELOPER_DIR"] ?? (try? fm.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
    var app: String? = Bundle.main.bundlePath.hasSuffix(".app") ? Bundle.main.bundlePath : nil
    var harnesses: [String: FenceHarness] = Fence.harnesses
    /// The conversation the chat goes on with, for a harness that is led to where it lies.
    var session: String? = nil
}
