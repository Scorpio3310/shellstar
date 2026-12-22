import Foundation

/// The servers that end with a chat's programs as something that closes is switched on (`PickerState.shut`): a dev server
/// that the agent started before has the internet, or the whole Mac, for as long as it runs. The person reads which, and the
/// agent is told, so that it starts them again inside.
enum EndedServers {
    /// The ports that the chat's commands listen at, and what of them left the chat for the background. Not a port of the
    /// harness's own program.
    @MainActor static func ports(of chat: OpenChat) -> [Int] {
        guard let leader = chat.process else { return [] }
        let table = ProcessTree.table(), members = ProcessTree.members(of: leader.pid, in: table), below = Set(members.map(\.pid))
        let strays = ProcessKin.shared.strays(of: chat.id, in: table).filter { $0.kind == .own }.map(\.entry)
        // An engine that the chat's launcher has just started runs on.
        let engines = ProcessKin.engines(among: members).engines
        var ports: Set<Int> = []
        for entry in members + strays where !engines.contains(entry) {
            let open = NetSockets.tcp(of: entry.pid).filter { $0.tcp && $0.remotePort == 0 && $0.localPort > 0 }.map(\.localPort)
            guard !open.isEmpty, !below.contains(entry.pid) || NetChain.origin(entry.pid, leader: leader.pid, table: table, tool: chat.tool).command != nil else { continue }
            ports.formUnion(open)
        }
        return ports.sorted()
    }
    /// "server on port 5173", "servers on ports 3000, 5173 and 2 more".
    static func named(_ ports: [Int]) -> String {
        guard ports.count > 1 else { return "server on port \(ports.first ?? 0)" }
        let shown = ports.prefix(3).map(String.init), more = ports.count - shown.count
        return "servers on ports " + (more > 0 ? shown.joined(separator: ", ") + " and \(more) more" : shown.dropLast().joined(separator: ", ") + " and " + (shown.last ?? ""))
    }
    /// In the question before it, and in the line that says what happened. Empty without any.
    static func ends(_ ports: [Int]) -> String { ports.isEmpty ? "" : " Its \(named(ports)) \(ports.count == 1 ? "ends" : "end") too." }
    static func ended(_ ports: [Int]) -> String { ports.isEmpty ? "" : "Its \(named(ports)) ended too. " }

    /// The message with a line after it that tells the harness.
    static func told(_ text: String, _ ports: [Int], for what: String) -> String {
        guard !ports.isEmpty else { return text }
        let line = start + (what.hasPrefix("A ") ? "a " + what.dropFirst(2) : what) + ", and your \(named(ports)) ended with it." + ends[ports.count == 1 ? 0 : 1]
        return text.isEmpty ? line : text + "\n\n" + line
    }
    /// Whether a line is the one `told` puts after a message.
    static func tells(_ line: Substring) -> Bool { line.hasPrefix(start) && ends.contains(where: line.hasSuffix) }
    private static let start = "(I switched on ", ends = [" Start it again if you need it.)", " Start them again if you need them.)"]
}
