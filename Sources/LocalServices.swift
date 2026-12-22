import Foundation

/// The person's own services on this Mac that run commands for whoever reaches them. A chat with Block Internet reaches this
/// Mac, and they run outside its sandbox: what they do for it has the internet. So the profile shuts the ones that nobody
/// needs for work on this Mac, by their port or by the file that holds their key; where a harness's own is meant, it is
/// looked at instead (`NetworkGateway`).
///
/// Shut without a word here: every Unix socket but the ones the profile names, and with them Docker's, tmux's, an editor's, the
/// agents for ssh's and gpg's keys, Codex's shared server and Hermes's gateway; programs with set-user-ID, such as crontab and at,
/// which macOS starts for nobody in a sandbox; and launchd's `submit`. Left open, as local work needs them: databases, a
/// build's daemon that already runs, a browser opened for remote control, and the engines. The guide says so.
enum LocalServices {
    /// `tool`: the harness of the chat, whose own files stay readable.
    static func lines(tool: String, home: String, environment: [String: String] = env) throws -> [String] {
        var shut: [String] = []
        // Its token, and what it runs with it. An OpenClaw chat needs both.
        if tool != "openclaw" { shut.append(NetworkGateway.settings(environment: environment, user: home)) }
        // The key of Hermes Agent's HTTP server, for who has turned it on.
        if tool != "hermes" { shut.append(HermesBrowser.home(environment: environment, user: home) + "/.env") }
        let files = try Set(shut + shut.map(BenchSandbox.real)).sorted().map { "(literal " + (try quoted($0)) + ")" }
        // The keys of the notebook servers and kernels that run. The chat's own are in its temporary folder (`runtime`).
        let runtime = try paths(home + "/Library/Jupyter/runtime"), agents = try paths(home + "/Library/LaunchAgents")
        return ["; The person's services that run commands: their ports, and the files with their keys."]
            + ports(tool: tool, home: home, environment: environment)
            + (files.isEmpty ? [] : ["(deny file-read* file-write* " + files.joined(separator: " ") + ")"])
            + ["(deny file-read* file-write* " + runtime + ")",
               // The token of an editor's server, by which Claude Code has it run code.
               #"(deny file-read-data (regex #"/\.claude/ide/[^/]*\.lock$"))"#,
               // What launchd would start as the person signs in the next time.
               "(deny file-write* " + agents + ")"]
    }
    /// SSH to this very Mac, Docker's port where somebody has opened it, and OpenClaw's gateway, but for its own chats.
    static func ports(tool: String, home: String, environment: [String: String] = env) -> [String] {
        ([22, 2375, 2376] + (tool == "openclaw" ? [] : [NetworkGateway.port(environment: environment, user: home)]))
            .map { "(deny network-outbound (remote tcp \"*:\($0)\"))" }
    }
    /// Where the notebooks of a chat with Block Internet keep the keys of their kernels, in its temporary folder.
    static func runtime(in temporary: String) -> String { "JUPYTER_RUNTIME_DIR=" + temporary + "/jupyter" }

    private static func paths(_ folder: String) throws -> String {
        try Set([folder, BenchSandbox.real(folder)]).sorted().map { "(subpath " + (try quoted($0)) + ")" }.joined(separator: " ")
    }
    private static func quoted(_ path: String) throws -> String {
        guard let quoted = try? BenchSandbox.quoted(path) else { throw NetworkBlock.Fault.unsafe(path) }
        return quoted
    }
}
