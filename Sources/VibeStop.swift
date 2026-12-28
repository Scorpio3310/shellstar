import Foundation

/// Stop for one of Mistral Vibe's subagents. `vibe-acp` passes on no request that ends one alone, and only the end of its program
/// ends them all. But before each request of a session to the model, and before each of its tools, Vibe runs hooks (`pre_llm`,
/// `pre_tool`) that are told whose session it is, and an answer of "deny" ends that session's turn. Vibe reads hooks from
/// `.vibe/hooks.toml` of every folder that is open in a session. So the app has a folder of its own opened beside the project
/// (`additionalDirectories`), and no file of the person's is written. The hook looks there for a file named after the session.
/// An agent ends before its next step: what the model is writing goes on to its end. Seen with Mistral Vibe 3.2.4 and 3.2.9.
struct VibeStop: Sendable {
    let folder: URL
    /// The sessions that are to end, a file each.
    private var asked: URL { folder.appendingPathComponent("stopped", isDirectory: true) }

    /// Writes the folder where it isn't there or isn't as it should be. Nil where that can't be done: the chat then starts without it.
    init?(in folder: URL) {
        self.folder = folder
        let files = FileManager.default, hooks = folder.appendingPathComponent(".vibe", isDirectory: true)
        let script = folder.appendingPathComponent("stop.sh"), list = hooks.appendingPathComponent("hooks.toml")
        do {
            for place in [folder, asked] { try files.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
            try Self.put(Self.script, at: script, mode: 0o500)
            // Closed while it is right: an agent that edits files without asking leaves it as it is.
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: hooks.path)
            try files.createDirectory(at: hooks, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Self.put(Self.hooks(running: script.path), at: list, mode: 0o400)
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: hooks.path)
        } catch { return nil }
        // What a crash left behind names sessions that are long over.
        let old = Date(timeIntervalSinceNow: -86_400)
        for left in (try? files.contentsOfDirectory(at: asked, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let made = (try? left.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, made < old { try? files.removeItem(at: left) }
        }
    }

    /// Asks that the session ends before its next step. False where that can't be written down.
    func stop(_ session: String) -> Bool {
        VibeCrew.named(session) && FileManager.default.createFile(atPath: asked.appendingPathComponent(session).path, contents: nil, attributes: [.posixPermissions: 0o600])
    }
    /// It has ended. The main agent may have it go on when the person says so.
    func forget(_ session: String) {
        guard VibeCrew.named(session) else { return }
        try? FileManager.default.removeItem(at: asked.appendingPathComponent(session))
    }

    private static func put(_ text: String, at place: URL, mode: Int) throws {
        let files = FileManager.default
        if (try? String(contentsOf: place, encoding: .utf8)) != text {
            try? files.removeItem(at: place)
            try text.write(to: place, atomically: true, encoding: .utf8)
        }
        try files.setAttributes([.posixPermissions: mode], ofItemAtPath: place.path)
    }

    /// What an agent that is stopped, and who started it, read of it.
    static let reason = "The person stopped this agent. Don't start it again unless they ask for it."
    /// Vibe gives the hook one line of JSON, with the session's id as the first of its ids. No other program is started: it runs before every step.
    static let script = """
        #!/bin/sh
        # Shellstar: ends one of Mistral Vibe's subagents that the person stopped. It changes nothing, and lets everything else go on.
        IFS= read -r line
        rest=${line#*\\"session_id\\":}
        [ "$rest" != "$line" ] || exit 0
        id=${rest#*\\"}
        id=${id%%\\"*}
        case $id in '' | *[!A-Za-z0-9_-]*) exit 0 ;; esac
        [ -e "${0%/*}/stopped/$id" ] || exit 0
        printf '%s' '{"decision":"deny","reason":"The person stopped this agent. Don\\u0027t start it again unless they ask for it."}'

        """
    static func hooks(running script: String) -> String {
        // Quoted for the shell that runs it, and that for TOML.
        let word = "'" + script.replacing("'", with: "'\\''") + "'", said = word.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"")
        return ["pre_llm", "pre_tool"].map { "[[hooks]]\nname = \"shellstar-stop-\($0)\"\ntype = \"\($0)\"\ncommand = \"\(said)\"\ntimeout = 5\n" }.joined(separator: "\n")
    }
}
