import Foundation

// MARK: Why a connection was made: the tool calls the hooks tell of

/// One tool call of a chat's harness, as its hooks told of it: which tool, the host a web tool read or a command's
/// first words, and the time it covers. Nothing else of the call is known to the app.
struct ToolCall: Sendable, Equatable {
    var name: String
    /// The harness's id for the call, which matches its end to its start.
    var id: String?
    /// For a tool that reads the web: the host of its address.
    var host: String?
    /// For a command: its first words, `npm install`.
    var command: String?
    /// When it started, or, when only its end was told, as far back as it may have started: the end of the call
    /// before it, at most `NetworkHub.reach` before its own end.
    var from: Date
    /// Only its end was told, as Codex does: when it started is a guess, and it may have been long after.
    var guessed = false
    /// When it ended. Nil while it runs, or when its end was never told: it then covers `NetworkHub.reach` from its start.
    var to: Date?

    /// Whether a connection that began at `time` falls in this call. A connection is seen a moment after the hook that
    /// came before it, and the clocks of the two are not the same, so the edges are given a second.
    func covers(_ time: Date) -> Bool {
        let end = to ?? from.addingTimeInterval(NetworkHub.reach)
        return time >= from.addingTimeInterval(-NetworkHub.slack) && time <= end.addingTimeInterval(NetworkHub.slack)
    }
    /// Whether `time` falls in the call itself, not only at its edges.
    func holds(_ time: Date) -> Bool {
        time >= from && time <= (to ?? from.addingTimeInterval(NetworkHub.reach))
    }
    /// The program of its command: `npm` for `npm install`.
    var program: String? { command?.split(separator: " ").first.map(String.init) }
    /// Whether this is the start of `tool`, which ends it.
    func starts(_ tool: HookTool) -> Bool {
        if let id, let other = tool.id { return id == other }
        return name == tool.name && host == tool.host && command == tool.command
    }
}

extension NetworkHub {
    /// How many tool calls are kept for each chat: enough for the connections that are still open.
    nonisolated static let recentCalls = 200
    /// The longest a call is taken to have run when one of its ends is not known, in seconds.
    nonisolated static let reach: TimeInterval = 300
    /// The play at a call's edges, in seconds.
    nonisolated static let slack: TimeInterval = 1

    /// A tool call a chat's hooks told of, its start or its end, at `time`. The chat's connections that fall in it are
    /// labelled again.
    func called(_ tool: HookTool, chat: UUID, at time: Date = Date()) {
        var list = toolCalls[chat] ?? []
        let call: ToolCall
        if tool.phase == .post, let open = list.lastIndex(where: { $0.to == nil && $0.starts(tool) }) {
            list[open].to = max(time, list[open].from)
            call = list[open]
        } else {
            let earlier = list.last.map { $0.to ?? $0.from } ?? .distantPast
            call = ToolCall(name: tool.name, id: tool.id, host: tool.host, command: tool.command,
                            from: tool.phase == .pre ? time : max(earlier, time.addingTimeInterval(-Self.reach)),
                            guessed: tool.phase != .pre, to: tool.phase == .pre ? nil : time)
            list.append(call)
            if list.count > Self.recentCalls { list.removeFirst(list.count - Self.recentCalls) }
        }
        toolCalls[chat] = list
        if tool.phase == .post, call.name == "WebSearch" { searched(chat, from: call.from, to: time) }
        for flow in flows[chat] ?? [] where call.covers(flow.started) {
            let labelled = Self.label(flow, calls: list)
            if labelled != flow { record(labelled) }
        }
    }
    /// A chat's recent tool calls, the oldest first.
    func calls(_ chat: UUID) -> [ToolCall] { toolCalls[chat] ?? [] }

    /// A connection with its cause as the chat's tool calls tell it, when one fits:
    /// - one the harness's own process made, while a tool that reads the web ran, to the host that tool read, was made
    ///   by that tool: `Tool · WebFetch`, the host in the details;
    /// - one a program under the harness made while a command ran was made by that command: `Command · npm install`.
    /// A connection known to be the model's, an MCP server's or another tool's keeps its cause, and so does one whose
    /// program is not known. So does one of a program that the harness started by itself, such as Codex's git for its plugins: what it was
    /// for is known by its own processes, and a command that ran at about that time says nothing of it. Of a command whose start nobody
    /// told only the connections of its own program are its. A cause that is missing is better than a wrong one. Called by `record` for every
    /// connection, with the chat's calls.
    nonisolated static func label(_ flow: NetFlow, calls: [ToolCall]) -> NetFlow {
        guard !calls.isEmpty, !flow.chain.isEmpty else { return flow }
        switch flow.cause {
        case .unknown, .harness, .command: break
        default: return flow
        }
        // The newest call that fits is the likeliest, and one the connection began in, not at its edge, more so: calls
        // close together both fit at their edges.
        let near = calls.reversed().filter { $0.covers(flow.started) }
        let fitting = near.filter { $0.holds(flow.started) } + near.filter { !$0.holds(flow.started) }
        var result = flow
        if flow.chain.count == 1 {
            if case .command = flow.cause { return flow }
            guard let host = flow.host.map(bare),
                  let call = fitting.first(where: { $0.host.map { same(host, bare($0)) } ?? false }) else { return flow }
            result.cause = .tool(call.name)
            result.detail = call.host
        } else {
            if case .harness = flow.cause { return flow }
            // A command whose program made the connection before any other: `npm view` for a connection of npm's.
            let program: String? = if case .command(let known) = flow.cause { known.split(separator: " ").first.map(String.init) } else { flow.chain.last }
            let commands = fitting.filter { $0.command != nil }
            guard let words = (commands.first { $0.program != nil && $0.program == program } ?? commands.first { !$0.guessed })?.command else { return flow }
            if case .command = flow.cause {
                if result.detail == nil { result.detail = words }
                return result
            }
            result.cause = .command(words)
            result.detail = words
        }
        return result
    }
    /// A host as it is compared: in small letters, without a port or a final dot.
    private nonisolated static func bare(_ host: String) -> String {
        var name = host.lowercased()
        if name.hasPrefix("[") { name = String(name.dropFirst().prefix { $0 != "]" }) }
        else if name.filter({ $0 == ":" }).count == 1, let colon = name.firstIndex(of: ":") { name = String(name[..<colon]) }
        if name.hasSuffix(".") { name.removeLast() }
        return name
    }
    /// The same site: the same host, or one inside the other, as `www.example.com` and `example.com`.
    private nonisolated static func same(_ one: String, _ other: String) -> Bool {
        !one.isEmpty && !other.isEmpty && (one == other || one.hasSuffix("." + other) || other.hasSuffix("." + one))
    }

    /// When a hook started, from the system's clock of its start (mach absolute time), which is when the harness ran
    /// it. Now, for a time that is not one of the last minute.
    nonisolated static func moment(_ started: UInt64, now: Date = Date()) -> Date {
        var base = mach_timebase_info_data_t()
        let current = mach_absolute_time()
        guard mach_timebase_info(&base) == KERN_SUCCESS, base.denom > 0, started > 0, started <= current else { return now }
        let seconds = Double(current - started) * Double(base.numer) / Double(base.denom) / 1e9
        return seconds <= 60 ? now.addingTimeInterval(-seconds) : now
    }
}
