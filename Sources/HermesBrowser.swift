import CryptoKit
import Foundation

/// The browser for Hermes Agent, which is told of it in another way than every other harness. Its own source
/// gives two reasons:
/// - It takes no MCP server for one run: it reads its servers from its `config.yaml` alone. A skill it is asked
///   to load at the start (`-s`) has to be in its own skills folder, and a session whose only such skill is
///   missing or turned off is refused.
/// - Its chat is a client. The agent and its tools run in a gateway of Hermes's own, which macOS starts apart
///   from the chat (launchd is its parent), so the app cannot tell from a command's process which chat it is for.
///
/// What Hermes does hand from the chat that starts a session to that session's commands is `PATH`. So:
/// - The skill goes into Hermes's own skills folder once, when the person turns on
///   Settings › Browser for Agents › Browser Skill for Hermes Agent, and goes again when they turn it off. Hermes
///   lists it with its other skills, and loads it when a page is to be seen. It is not loaded with `-s`, so that a
///   skill the person turned off in Hermes never keeps a chat from starting.
/// - Each Hermes chat gets a folder of the app's own at the front of `PATH`, with a `shellstar-browser` script in it
///   that runs the helper with the socket and the project's pass. The app takes that pass for the one living Hermes
///   chat in the project (see `BrowserControl.route`).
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

    /// Whether Hermes has the app's skill.
    enum Skill: Equatable, Sendable {
        case absent
        case ours
        /// A skill of the same name that the app did not write.
        case theirs
    }

    // MARK: Each chat

    /// The variables a Hermes chat starts with beside the socket and the helper: `PATH` with the project's folder
    /// in front, and the folder for the launcher. Nothing when the script cannot be written, or the folder's path
    /// would break `PATH`.
    static func environment(_ setup: BrowserWiring.Setup, project: String?, base: [String: String]) -> [String: String] {
        guard let project, project.hasPrefix("/"), printable(project), setup.files.hasPrefix("/") else { return [:] }
        let commands = scriptFolder(for: project, in: setup.files)
        let text = script(helper: setup.helper, socket: setup.socket, pass: pass(for: project))
        guard printable(commands), !commands.contains(":"),
              BrowserWiring.save(Data(text.utf8), as: name, in: commands, mode: 0o700) != nil else { return [:] }
        let path = base["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        return ["PATH": commands + ":" + path, pathVariable: commands]
    }

    /// The project's folder for the script, in the app's own folder for the harnesses' files. One per project and
    /// not per chat: Hermes keeps a session's `PATH` as it was when the session began, and a chat that goes on with
    /// an earlier conversation still finds the script there, written again for it.
    static func scriptFolder(for project: String, in files: String) -> String {
        let digest = SHA256.hash(data: Data(BrowserHub.standard(project).utf8))
        let tag = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return (files as NSString).appendingPathComponent("hermes/" + tag)
    }

    /// The `shellstar-browser` command a Hermes chat's commands find first on `PATH`: the helper, with the socket and
    /// the pass, which the gateway does not hand on from the chat.
    static func script(helper: String, socket: String, pass: String) -> String {
        "#!/bin/sh\n"
            + "# Shellstar's browser for Hermes Agent. Shellstar writes this file again each time it starts Hermes Agent in this project.\n"
            + "export \(BrowserWire.socketVariable)=\(quoted(socket))\n"
            + "export \(BrowserWire.passVariable)=\(quoted(pass))\n"
            + "exec \(quoted(helper)) \"$@\"\n"
    }
    /// A word for `sh` in single quotes, which keep every character but the single quote as it is.
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    /// A key of this run of the app. The passes are made from it, so another program cannot know one in advance,
    /// and a script from an earlier run names no chat until a Hermes chat in its project starts and writes it again.
    private static let secret: [UInt8] = (0 ..< 32).map { _ in UInt8.random(in: .min ... .max) }
    /// The pass of a project's Hermes chats: the same for the same folder, however its path is written.
    static func pass(for project: String) -> String {
        let code = HMAC<SHA256>.authenticationCode(for: Data(BrowserHub.standard(project).utf8), using: SymmetricKey(data: secret))
        return code.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
    /// A chat's pass: a Hermes chat's alone.
    @MainActor static func pass(for chat: OpenChat) -> String? {
        chat.tool == tool ? pass(for: chat.folder) : nil
    }

    // MARK: The skill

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

    /// Whether the skill in Hermes's folder is there, and whose it is. A folder of the skill's name that is a link
    /// counts as the person's.
    static func state(home: String) -> Skill {
        let skill = skillFolder(home: home)
        var info = stat()
        guard lstat(skill, &info) == 0 else { return .absent }
        guard info.st_mode & S_IFMT == S_IFDIR else { return .theirs }
        guard lstat(skill + "/SKILL.md", &info) == 0 else { return .absent }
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
            - `\(name)` is there in chats that Shellstar started. If the terminal does not find it, this chat is not one of them: use your own browser tools instead.

            """
    }
}
