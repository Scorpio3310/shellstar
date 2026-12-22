import Foundation

/// Who else writes a conversation. Claude Code appends a conversation to its transcript, and Codex to its rollout, from
/// the one program that has it open: a second program on the same conversation, in another chat here or outside the
/// app, writes its turns beside the first one's, and each goes on without what the other wrote. So a chat does not open
/// a conversation that another program has open: it says where that one runs instead (see `OpenChats.writing`).
enum ChatWriters {
    /// A program of the person's, other than `own`, that has the harness's conversation open now, by its process id.
    /// Claude Code lists each running session in its registry, a file to a process (`LiveSession.registry`); Codex keeps
    /// a conversation's rollout open while it runs it. Only names are read: no transcript and no rollout is opened.
    /// An ACP harness's terminal program is found by its words, as one that went on with the conversation by its id
    /// (`qwen --resume <id>`): one that opened it from its own list, or an editor's agent on it, is not. So is Pi's
    /// (`pi --session <id>`), which keeps no file open between its writes. Pi 1.10.0 names its process "pi" as it
    /// starts, over its words, so the process table no longer says which conversation it has: one of those is not
    /// found (checked in the VM).
    static func outside(_ harness: String, session: String, own: Set<pid_t>, table: [ProcessEntry] = ProcessTree.table(),
                        registry: URL = LiveSession.registry, codex: URL = CodexStore.root,
                        executable: (pid_t) -> String? = ProcessTree.executable(of:),
                        files: (pid_t) -> [String] = ProcessTree.files(of:),
                        arguments: (pid_t) -> [String] = ProcessTree.arguments(of:)) -> pid_t? {
        let wanted = session.lowercased(), user = getuid()
        let acp = AcpHarness.harnesses.contains(harness)
        guard acp ? KeptChat.named(session) : UUID(uuidString: wanted) != nil else { return nil }
        let others = table.filter { $0.pid > 1 && $0.user == user && !$0.zombie && !own.contains($0.pid) }
            .sorted { $0.started < $1.started }
        switch harness {
        case _ where acp:
            return others.first { process in
                guard let path = executable(process.pid), acpProgram(URL(fileURLWithPath: path).lastPathComponent) else { return false }
                return opens(arguments(process.pid), harness: harness, session: session)
            }?.pid
        case "claude":
            let listed = Set(((try? fm.contentsOfDirectory(atPath: registry.path)) ?? []).compactMap { name -> pid_t? in
                name.hasSuffix(".json") ? pid_t(name.dropLast(5)) : nil
            })
            return others.first { process in
                listed.contains(process.pid) && LiveSession.entry(for: [process], in: registry)?.id.lowercased() == wanted
            }?.pid
        case "pi":
            return others.first { process in
                guard let path = executable(process.pid), ["node", "bun", "pi"].contains(URL(fileURLWithPath: path).lastPathComponent) else { return false }
                return opens(arguments(process.pid), harness: harness, session: session)
            }?.pid
        case "codex":
            return others.first { process in
                guard let path = executable(process.pid), URL(fileURLWithPath: path).lastPathComponent.hasPrefix("codex") else { return false }
                return files(process.pid).contains { CodexStore.rollout($0, in: codex).flatMap(CodexStore.id(of:))?.lowercased() == wanted }
            }?.pid
        default:
            return nil
        }
    }

    /// The programs an ACP harness's terminal runs as: its own binary, or the Node, Bun or Python that runs its script.
    static func acpProgram(_ name: String) -> Bool {
        ["node", "bun", "goose", "opencode", "omp", "copilot", "qwen", "hermes", "vibe"].contains(name) || name.hasPrefix("python")
    }
    /// Whether a process's words are the harness's, going on with the conversation: its id as a word of its own, or
    /// after "=", and the harness's name in one of the words.
    static func opens(_ words: [String], harness: String, session: String) -> Bool {
        guard words.contains(where: { $0 == session || $0.hasSuffix("=" + session) }) else { return false }
        return words.contains { $0.lowercased().contains(harness) }
    }

    /// Why a chat does not open a conversation that another chat here runs.
    @MainActor static func here(_ other: OpenChat) -> String {
        // As its row says it, and without a full stop of its own in the middle of the sentence.
        var name = SidebarWords.own(other) ?? other.name
        while name.hasSuffix(".") { name.removeLast() }
        return "This conversation runs in another chat here, “\(name)”. Close that chat first: two programs writing one "
            + "conversation lose each other's messages."
    }
    /// Why a chat does not open a conversation that a program outside the app has open.
    static func elsewhere(_ harness: String, pid: pid_t) -> String {
        "This conversation is open in \(harness) outside \(appName), in process \(pid). Quit it there first: two programs "
            + "writing one conversation lose each other's messages."
    }
}

extension OpenChats {
    /// The chat here that runs the harness's conversation by this id now.
    func runs(_ session: String, tool: String, but others: [OpenChat] = []) -> OpenChat? {
        let id = session.lowercased()
        return chats.first { other in
            guard !others.contains(where: { $0 === other }), other.tool == tool,
                  (other.conversation?.session ?? other.session)?.lowercased() == id else { return false }
            if let conversation = other.conversation { return conversation.active }
            return !other.dormant && (other.running || other.phase == .starting)
        }
    }
    /// Why `chat` cannot open the harness's conversation by this id now: another chat here runs it, or a program outside
    /// the app has it open. Nil when nobody else writes it. `besides`: a chat whose program has ended, whose place the
    /// one that opens it takes.
    func writing(_ session: String, tool: String, harness: String, for chat: OpenChat?, besides: OpenChat? = nil) -> String? {
        if let other = runs(session, tool: tool, but: [chat, besides].compactMap { $0 }) { return ChatWriters.here(other) }
        let id = session.lowercased()
        // The app's own programs are the chats': each one's shell or program on pipes, and all they started.
        let table = ProcessTree.table()
        let own = Set(chats.compactMap(\.process).flatMap { [$0] + ProcessTree.members(of: $0.pid, in: table) }.map(\.pid))
        return outside(tool, id, own).map { ChatWriters.elsewhere(harness, pid: $0) }
    }
}

/// The conversation that a harness names in the words it quits with, as OpenCode's "opencode -s ses_…" and Pi's "pi
/// --session …" that go on with it. Said by a terminal, which any program can write in: whoever asks looks it up.
enum ChatFarewell {
    static let harnesses: Set<String> = ["opencode", "pi"]
    /// How far from the end it may stand.
    static let lines = 12

    static func session(_ screen: String, harness: String) -> String? {
        let last = screen.split(whereSeparator: \.isNewline).lazy.map { $0.replacing("\0", with: " ") }.filter { !$0.allSatisfy(\.isWhitespace) }.suffix(lines)
        for line in last.reversed() {
            let found: Substring? = switch harness {
            case "opencode": line.firstMatch(of: /\bopencode\s.*?(?:-s|--session)[ =](ses_[A-Za-z0-9]+)/)?.1
            case "pi": line.firstMatch(of: /\bpi\s.*?--session[ =]([A-Za-z0-9][A-Za-z0-9-]{7,99})/)?.1
            default: nil
            }
            if let found { return String(found) }
        }
        return nil
    }
}
