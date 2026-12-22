import Foundation
import Synchronization

/// The browser for Hermes Agent in its terminal, which is told of it in another way than every other harness. (In the Chat
/// view its session gets the server itself, with the chat's pass: `BrowserWiring.Session`.) Its own source gives two reasons:
/// - It takes no MCP server for one run: it reads its servers from its `config.yaml` alone. A skill it is asked
///   to load at the start (`-s`) has to be in its own skills folder, and a session whose only such skill is
///   missing or turned off is refused.
/// - Its chat is a client. The agent and its tools run in a gateway of Hermes's own, which macOS starts apart
///   from the chat (launchd is its parent), so the app cannot tell from a command's process which chat it is for.
///
/// What Hermes does hand from the terminal that starts a session to that session's commands is `PATH`. So:
/// - The skill goes into Hermes's own skills folder once, when the person turns on
///   Settings › Browser for Agents › Browser Skill for Hermes Agent, and goes again when they turn it off. Hermes
///   lists it with its other skills, and loads it when a page is to be seen. It is not loaded with `-s`, so that a
///   skill the person turned off in Hermes never keeps a chat from starting.
/// - Each Hermes chat gets a folder of its own at the front of `PATH`, with a `shellstar-browser` script in it that
///   runs the helper with the socket and the chat's pass. The app takes that pass only from a process below a gateway
///   of Hermes's, and only for the one living chat that was given it (see `BrowserControl.route`).
enum HermesBrowser {
    static let tool = "hermes"
    /// The skill's name and folder in Hermes's skills folder, and the command the skill teaches.
    static let name = BrowserWiring.server
    /// The folder again, for Shellstar.command: the person's shell files run after the app sets `PATH`, and one
    /// of them may set a `PATH` of its own. The launcher then puts the folder in front again.
    static let pathVariable = "SHELLSTAR_BROWSER_PATH"
    /// The line in the skill's head that says the app wrote it. A skill of the same name without it is the
    /// person's own, and the app neither changes nor removes it.
    static let mark = "author: Shellstar"
    /// The folder of the chats' folders, in the app's own folder for the harnesses' files.
    static let chats = "hermes"

    /// Whether Hermes has the app's skill.
    enum Skill: Equatable, Sendable {
        case absent
        case ours
        /// A skill of the same name that the app did not write.
        case theirs
    }

    // MARK: Each chat

    /// A Hermes chat's pass, and the folder of its script. Both are made at random as the chat starts: a pass names one
    /// chat and no other, says nothing another program could work out, and goes with the folder when the chat ends.
    struct Pass: Equatable, Sendable {
        let code: String
        let folder: String
    }
    /// A new pass, its folder in `files`. Nil when the folder's path would break `PATH`.
    static func pass(in files: String) -> Pass? {
        let folder = (files as NSString).appendingPathComponent(chats + "/" + random(8))
        guard files.hasPrefix("/"), printable(folder), !folder.contains(":") else { return nil }
        return Pass(code: random(16), folder: folder)
    }
    /// Hex of `count` bytes from the system's random source, which is fit for a secret.
    private static func random(_ count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return (0 ..< count).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }

    /// The variables a Hermes chat starts with beside the socket and the helper: `PATH` with the chat's folder in
    /// front, and the folder for the launcher. Nothing without a pass, or when the script cannot be written.
    static func environment(_ setup: BrowserWiring.Setup, pass: Pass?, base: [String: String]) -> [String: String] {
        guard let pass, setup.files.hasPrefix("/"), pass.folder.hasPrefix(setup.files + "/"), printable(pass.folder),
              !pass.folder.contains(":") else { return [:] }
        let text = script(helper: setup.helper, socket: setup.socket, pass: pass.code)
        guard BrowserWiring.save(Data(text.utf8), as: name, in: pass.folder, mode: 0o700) != nil else {
            discard(pass)
            return [:]
        }
        let path = base["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let folders = self.folders(pass)
        // Best effort: without it the browser works in this chat, and not once its conversation is resumed in another.
        _ = BrowserWiring.save(Data(script(helper: setup.helper, socket: setup.socket, pass: nil).utf8), as: name, in: shared(pass), mode: 0o700)
        return ["PATH": folders + ":" + path, pathVariable: pass.folder]
    }
    /// What goes in front of `PATH`: the chat's folder, and one of every chat's, whose script carries no pass. Hermes keeps a
    /// session's `PATH` as it was when the session began. In a chat that resumes it later the first folder has gone, and
    /// the command is found in the second: which chat it is of, the session says that Hermes names to it.
    static func folders(_ pass: Pass) -> String { pass.folder + ":" + shared(pass) }
    private static func shared(_ pass: Pass) -> String {
        ((pass.folder as NSString).deletingLastPathComponent as NSString).appendingPathComponent("session")
    }

    /// The `shellstar-browser` command a Hermes chat's commands find first on `PATH`: the helper, with the socket and
    /// the pass, which the gateway does not hand on from the chat.
    static func script(helper: String, socket: String, pass: String?) -> String {
        "#!/bin/sh\n"
            + "# Shellstar's browser for " + (pass == nil ? "a conversation of Hermes Agent's that goes on in another chat.\n" : "one Hermes Agent chat. It goes when the chat ends.\n")
            + "export \(BrowserWire.socketVariable)=\(quoted(socket))\n"
            + (pass.map { "export \(BrowserWire.passVariable)=\(quoted($0))\n" } ?? "")
            + "exec \(quoted(helper)) \"$@\"\n"
    }
    /// A word for `sh` in single quotes, which keep every character but the single quote as it is.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    /// Removes a chat's folder and its script, once the chat has ended or was never started. Only a folder of the
    /// app's own for the chats: never one a link leads to.
    static func discard(_ pass: Pass) {
        let parent = (pass.folder as NSString).deletingLastPathComponent
        guard (parent as NSString).lastPathComponent == chats, own(pass.folder) else { return }
        try? fm.removeItem(atPath: pass.folder)
    }
    /// Removes every chat's folder in `files`. As the app starts, none of them belongs to a chat that runs: the
    /// passes in them were of an earlier run, or of chats that ended without the app.
    static func sweep(files: String) {
        let parent = (files as NSString).appendingPathComponent(chats)
        guard files.hasPrefix("/"), own(parent) else { return }
        for item in (try? fm.contentsOfDirectory(atPath: parent)) ?? [] {
            try? fm.removeItem(atPath: (parent as NSString).appendingPathComponent(item))
        }
    }
    /// The folders whose chats the app has looked for in this run. Each is swept once, as the browser is first told of it.
    private static let swept = Mutex<Set<String>>([])
    static func sweepOnce(files: String) {
        if swept.withLock({ $0.insert(files).inserted }) { sweep(files: files) }
    }
    /// A folder, not a link, of this account's.
    private static func own(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
    }

    // MARK: Where Hermes runs its commands

    /// Whether a process is a gateway of Hermes Agent's that runs its sessions: this account's, a Python interpreter by
    /// the file it runs, and started with the words of Hermes's gateway. It is asked again whether it is the same process
    /// afterwards, so that a number that went to another meanwhile counts for nothing.
    ///
    /// The words only say how a process was started. A program of this account's could start a Python with the same
    /// words, and so could make a gateway of its own: this keeps a chat's pass from counting outside Hermes, not from
    /// someone who can already run anything as this account.
    static func gateway(_ entry: ProcessEntry) -> Bool {
        guard entry.pid > 1, entry.user == getuid(), !entry.zombie,
              let program = ProcessTree.executable(of: entry.pid), python((program as NSString).lastPathComponent),
              gateway(ProcessTree.arguments(of: entry.pid)) else { return false }
        return ProcessTree.alive(entry)
    }
    /// Whether these are the words of Hermes's gateway: `gateway run` given to Hermes's own program, which is Python
    /// running its `hermes_cli.main`. Hermes 1.0.4 starts it that way for a chat, with `-m hermes_cli.main`
    /// (`spawn_unmanaged_gateway` in `hermes_cli/gateway_runtime_start.py`); its launchd service through its `hermes`
    /// launcher, Python with code of its own for `-c` that runs the program in the same process (`_launcher_script` and
    /// `runtime_command` in `hermes_cli/_launchers.py`); and an older install through a `hermes` script. These are the
    /// shapes Hermes itself takes for its gateway (`_gateway_command_subcommand` in `gateway/status.py`). Any other is
    /// not taken for one: Python's own code for `-c` is matched whole at both ends, as Hermes matches it, and the words
    /// after code of anyone else's are that code's, not the process's.
    static func gateway(_ words: [String]) -> Bool {
        guard let program = words.first, python((program as NSString).lastPathComponent) else { return false }
        var index = 1, rest: ArraySlice<String>?
        while index < words.count, rest == nil {
            let word = words[index]
            switch word {
            case "-m":
                guard index + 1 < words.count, words[index + 1] == "hermes_cli.main" else { return false }
                rest = words[(index + 2)...]
            case "-c":
                guard index + 1 < words.count, launches(words[index + 1]) else { return false }
                rest = words[(index + 2)...]
            // Python's own options that take the next word.
            case "-X", "-W", "-Q", "--check-hash-based-pycs", "--jit": index += 2
            case "-", "--": return false
            default:
                guard !word.hasPrefix("-") else { index += 1; continue }
                // A script run by the interpreter: Hermes's own, by its name.
                guard (word as NSString).lastPathComponent == "hermes" else { return false }
                rest = words[(index + 1)...]
            }
        }
        // The launcher's own switches run something else than Hermes's program.
        guard let rest, rest.first != "--run-module", rest.first != "--print-runtime-command" else { return false }
        // Hermes takes a profile anywhere in its words, and drops it before it reads the command.
        var command: [String] = [], skip = false
        for word in rest {
            if skip { skip = false; continue }
            if word == "--profile" || word == "-p" { skip = true; continue }
            if word.hasPrefix("--profile=") || word.hasPrefix("-p=") { continue }
            command.append(word)
        }
        // The command is `gateway`, and what it does is `run`: named, or left out, as `hermes gateway` runs too.
        let named = command.filter { !$0.hasPrefix("-") }
        guard named.first == "gateway", !command.contains("--run-module"), !command.contains("-h"), !command.contains("--help") else { return false }
        return named.count == 1 || named[1] == "run"
    }
    /// `python`, `python3`, `python3.14`, and `Python`, the program in a framework's Python.app: an interpreter.
    static func python(_ name: String) -> Bool {
        let name = name.lowercased()
        guard name.hasPrefix("python") else { return false }
        let version = name.dropFirst(6)
        return version.isEmpty || version == "w"
            || (version.first?.isNumber == true && version.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") })
    }
    /// Whether code for `-c` is Hermes's own start of its program in the same process. Its runtime command begins
    /// with `import os, sys, runpy;`, loads `hermes_bootstrap` and ends by running `hermes_cli.main`; its launcher begins
    /// with `import os, re, sys`, loads `hermes_bootstrap`, imports `main` from `hermes_cli.main` and ends by calling it.
    static func launches(_ code: String) -> Bool {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.hasPrefix("import os, sys, runpy;") {
            return code.contains("import hermes_bootstrap;")
                && code.hasSuffix("runpy.run_module('hermes_cli.main', run_name='__main__', alter_sys=True)")
        }
        return code.hasPrefix("import os, re, sys\n") && code.contains("\n    import hermes_bootstrap\n")
            && code.contains("\nfrom hermes_cli.main import main\n") && code.hasSuffix("\nsys.exit(main())")
    }

    // MARK: The skill

    /// Hermes's home for this app: where the skill goes, and where the list of earlier chats reads Hermes's sessions
    /// (`HermesStore`). Both read it here, so that they never take two different homes.
    static var current: String { home(environment: env, user: NSHomeDirectory()) }
    /// Hermes's home, as a plain `hermes` finds it: `HERMES_HOME`, else `~/.hermes`. There the profile that
    /// `active_profile` names is used instead, unless `HERMES_HOME` already names a profile's own folder.
    static func home(environment: [String: String], user: String) -> String {
        var root = (user as NSString).appendingPathComponent(".hermes")
        if let named = environment["HERMES_HOME"]?.trimmingCharacters(in: .whitespaces), !named.isEmpty {
            var path = (named as NSString).expandingTildeInPath
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            if path.hasPrefix("/") {
                if ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent == "profiles" { return path }
                root = path
            }
        }
        let sticky = ((try? String(contentsOfFile: root + "/active_profile", encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let profile = root + "/profiles/" + sticky
        if sticky != "default", sticky.range(of: "^[a-z0-9][a-z0-9_-]{0,63}$", options: .regularExpression) != nil, folder(profile) {
            return profile
        }
        return root
    }
    static func skillFolder(home: String) -> String { (home as NSString).appendingPathComponent("skills/" + name) }

    /// Whether the skill in Hermes's folder is there, and whose it is. A folder of the skill's name that is a link,
    /// or that holds no `SKILL.md`, counts as the person's: the app makes the folder with the file and takes them away
    /// together, so one without it is someone else's, and nothing is written into it.
    static func state(home: String) -> Skill {
        let skill = skillFolder(home: home)
        var info = stat()
        guard lstat(skill, &info) == 0 else { return .absent }
        guard info.st_mode & S_IFMT == S_IFDIR else { return .theirs }
        guard lstat(skill + "/SKILL.md", &info) == 0 else { return .theirs }
        guard info.st_mode & S_IFMT == S_IFREG, let text = try? String(contentsOfFile: skill + "/SKILL.md", encoding: .utf8),
              ours(text) else { return .theirs }
        return .ours
    }
    /// Whether a skill's head has the app's mark.
    static func ours(_ text: String) -> Bool {
        guard text.hasPrefix("---\n"), let end = text.dropFirst(4).range(of: "\n---\n") else { return false }
        return text[text.index(text.startIndex, offsetBy: 4) ..< end.lowerBound].components(separatedBy: "\n").contains(mark)
    }

    /// Writes the skill, made from the app's own, into Hermes's folder, or writes it again where it has changed. Not
    /// where Hermes has no home, nor over a skill of the person's. Whether the app's skill is there afterwards.
    @discardableResult static func install(home: String, resources: String) -> Bool {
        guard home.hasPrefix("/"), folder(home), state(home: home) != .theirs,
              let source = try? String(contentsOfFile: (resources as NSString).appendingPathComponent(BrowserWiring.skill + "/SKILL.md"), encoding: .utf8),
              let text = skill(from: source) else { return false }
        return BrowserWiring.save(Data(text.utf8), as: "SKILL.md", in: skillFolder(home: home)) != nil && state(home: home) == .ours
    }
    /// Removes the app's skill, and its folder when nothing else is in it. A skill of the person's stays. Whether the
    /// app's skill is gone afterwards.
    @discardableResult static func remove(home: String) -> Bool {
        let skill = skillFolder(home: home)
        if state(home: home) == .ours {
            unlink(skill + "/SKILL.md")
            rmdir(skill)
        }
        return state(home: home) != .ours
    }

    /// The app's skill in Hermes's words: the same rules, commands and example with the command's name in place of
    /// the helper's path, which Hermes's commands do not have; a head with the app's mark; and in place of the part
    /// on MCP tools, what is different in Hermes. Nil when the app's skill is not of the form this expects.
    ///
    /// Hermes lists its skills to the model by the first 60 characters of their descriptions (`index_desc_limit` in
    /// `agent/skill_utils.py`), so the description is one sentence that fits there, as its own skills' are.
    static let description = "Open and check web pages in the browser the person watches."
    static func skill(from source: String) -> String? {
        guard source.hasPrefix("---\n"), let head = source.dropFirst(4).range(of: "\n---\n") else { return nil }
        var body = String(source[head.upperBound...])
        guard let tools = body.range(of: "\n## Tools\n") else { return nil }
        body = String(body[..<tools.lowerBound]).replacingOccurrences(of: #""$SHELLSTAR_BROWSER_HELPER""#, with: name)
        guard !body.contains("SHELLSTAR_BROWSER_HELPER") else { return nil }
        return """
            ---
            name: \(name)
            description: \(description)
            \(mark)
            platforms: [macos]
            ---

            """ + body + """

            ## In Hermes Agent

            - Run the commands with the `terminal` tool. A command that opens a site beyond this Mac waits up to 2 minutes for the person to allow it: give it a `timeout` of 210.
            - Your own browser tools, such as `browser_exec`, drive another browser, which the person does not see. Use `\(name)` for the pages the person should see, and your own browser only when the person asks for it.
            - Where `tool_search` lists tools such as `browser_open` from `shellstar_browser`, use those: they are these commands, for this chat.
            - `\(name)` is there in chats that Shellstar started. If the terminal does not find it, this chat is not one of them: use your own browser tools instead.

            """
    }
}
