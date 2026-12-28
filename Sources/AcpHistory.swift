import Foundation

/// The conversations of the harnesses whose Chat view speaks ACP, read from their own records without starting them:
/// what a chat restored in the Chat view shows at once, before its program has started and said its turns again
/// (`session/load`), and the first prompt a list can call it by. Each harness keeps them its own way, and a reader
/// beside this file knows each (`AcpHistory+<Harness>.swift`): a JSONL file of records (Copilot CLI, Qwen Code, Oh My
/// Pi), a store of JSON files (Mistral Vibe) or a database (Hermes Agent, Goose, OpenCode). A reader turns them into
/// the events a run gives, as `ChatHistory` does for Claude Code and Codex, and `ChatHistory.of` adds those up.
///
/// The records are the harnesses' own and are only read: of a file its newest part (`ChatHistory.most`), of a
/// database its newest rows. What the turns said is kept as it was; what a harness adds to a prompt for its model,
/// such as Goose's turn context or Copilot's reminders, is left out.
enum AcpHistory {
    /// Where the harnesses keep their records: where each one's store finds them, or folders of the checks' own.
    struct Places: Sendable {
        var copilot = CopilotStore.root
        var qwen = QwenStore.root
        var vibe = VibeStore.root
        var omp = PiStore.omp.root
        var hermes = HermesStore.database
        var goose = GooseStore.database
        var opencode = OpenCodeStore.database
        /// Where the chats of OpenCode and Oh My Pi that are kept to their project have theirs (`Fence.chats`).
        var fence = Fence.chatRoot
    }

    /// The harnesses with a reader: every one the Chat view speaks ACP with.
    static let harnesses: Set<String> = ["copilot", "qwen", "vibe", "omp", "hermes", "goose", "opencode"]
    /// The most rows of a database that are read, newest first, and the largest JSON file of a store.
    static let rows = 4000, largest = 8 << 20

    /// The conversation `session` of `harness`. `folder`, where the chat knows it, is where to look first for a
    /// harness that keeps a folder's conversations apart. Nil for a harness without a reader, an id that is none of
    /// the harness's, or a conversation that is not there or has no prompt.
    static func read(harness: String, session: String, folder: String? = nil, places: Places = Places()) -> ChatHistory? {
        guard KeptChat.named(session), harnesses.contains(harness) else { return nil }
        let events: [ChatEvent]? = switch harness {
        case "copilot": copilot(session, in: places.copilot)
        case "qwen": qwen(session, folder: folder, in: places.qwen)
        case "vibe": vibe(session, in: places.vibe)
        // The conversations of kept chats are apart (`Fence.chats`).
        case "omp": omp(session, folder: folder, in: places.omp) ?? Fence.chats("omp", root: places.fence).lazy.compactMap { omp(session, folder: folder, in: $0) }.first
        case "hermes": hermes(session, at: places.hermes)
        case "goose": goose(session, at: places.goose)
        // A database that has no such conversation gives one without a word.
        case "opencode": ([places.opencode] + Fence.chats("opencode", root: places.fence)).lazy.compactMap { opencode(session, at: $0) }.first(where: spoken)
        default: nil
        }
        guard let events, spoken(events) else { return nil }
        return ChatHistory.of(events, harness: harness, folder: folder ?? "")
    }

    /// Whether there is a prompt in it.
    private static func spoken(_ events: [ChatEvent]) -> Bool { events.contains { if case .user = $0 { true } else { false } } }

    /// The first prompt of a conversation as read, in one line: what a list can call a chat by when the harness's
    /// own list leaves it out, as Goose's does the conversations its agent began (`session_type` "acp") and Hermes
    /// Agent's those of its agent ("local", where its list reads "cli" and "tui").
    static func title(_ history: ChatHistory) -> String? {
        for turn in history.turns {
            for item in turn.items {
                if case .user(let message) = item.content, let line = Sessions.tidy(message.text) { return line }
            }
        }
        return nil
    }

    // MARK: Events

    /// Whether a failed call's words say the person, or the mode, refused it, rather than that it went wrong: "Tool call
    /// rejected by user (bash)" (Oh My Pi), "The user rejected permission to use this specific tool call." (OpenCode),
    /// "The user rejected this tool call." (Copilot CLI), "The user has declined to run this tool." (Goose), "Tool
    /// execution denied by approval callback" (Mistral Vibe). Qwen Code's "was canceled by the user" is said of a
    /// stopped call too, and is not taken for one.
    static func refused(_ output: String) -> Bool {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 1000 else { return false }
        if text.hasPrefix(host) { return true }
        return text.firstMatch(of: /(?i)\b(user (has )?(rejected|declined|denied)|(rejected|declined|denied) by (the )?(user|approval))\b/) != nil
    }

    /// Copilot CLI 1.0.129's words for a call whose question was taken back. A rule of its own could have the same.
    static let host = "Permission denied by host policy"
    /// Oh My Pi's for a call whose question went with the chat.
    static let unanswered = "Permission request cancelled"

    /// Whether a failed call's few words say it was cancelled or interrupted, rather than that it went wrong. Qwen Code
    /// says more, after a mark of its own, and Oh My Pi puts one behind what a command had printed, as OpenCode 2 does with
    /// a line that names the command's shell.
    static func stopped(_ output: String) -> Bool {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("[Operation Cancelled]") || text.hasSuffix("[aborted]") || text == "client interrupt" || text == toolAborted { return true }
        if let last = text.split(separator: "\n").last, last.wholeMatch(of: /Command interrupted by the user \(shell ID: \w+\)\.?/) != nil { return true }
        guard !text.isEmpty, text.count <= 200 else { return false }
        return text.firstMatch(of: /(?i)\b(cancell?ed|interrupted)\b/) != nil
    }

    /// What OpenCode 1 says of any other tool that was stopped while it ran, a server's among them (1.19.6).
    static let toolAborted = "Tool execution aborted"
    /// What OpenCode 1 puts at the end of a stopped command's output, whose call it says is completed.
    static func aborted(_ output: String) -> Bool { output.hasSuffix("<shell_metadata>\nUser aborted the command\n</shell_metadata>") }

    /// A conversation's events in the order its records say them. A prompt begins a turn, and what comes before the
    /// first one, the end of a piece that was cut, is left out. A turn ends as the next begins, cancelled when the
    /// records say it was stopped; a call that never got its result ends with it.
    struct Builder {
        let tag: String
        /// The model of the newest reply, where the records say.
        var model: String?
        private(set) var events: [ChatEvent] = []
        private var turns = 0, items = 0
        private var open = false
        /// The harness goes on by itself after a notice (`notice`).
        private var goesOn = false
        private var stop = ChatTurn.Stop.endTurn
        /// The calls that have begun and not ended, by the harness's ids, in the order they began.
        private var calls: [String] = []
        /// What the ones that edit were given.
        private var edits: [String: [String: Any]] = [:]
        /// A call with those words, and how many events there were then.
        private var unallowed: (key: String, at: Int)?
        /// When the open turn's records were, where they say.
        private var times = ChatRecordTimes()

        /// It reads an agent's own record (`AgentRecords`), which may begin without a prompt. `lives`: the agent is at work, so what is
        /// open in the record goes on.
        private let lives: Bool

        init(_ harness: String, agent: Bool = false, lives: Bool = false) {
            (tag, goesOn, self.lives) = ("history-" + harness, agent, lives)
        }

        /// A prompt someone wrote, which begins a turn. `within`: the harness says that it was read in the one that ran.
        mutating func prompt(_ text: String, within: Bool = false) {
            let text = ChatMidway.bare(text.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !text.isEmpty else { return }
            // One that was read within a turn stays in it, whatever the records say of the prompt it took the place of.
            if open, within || ChatMidway.isOne(text, orStopped: true) { stop = .endTurn } else {
                close()
                goesOn = false
                turns += 1
                events.append(.turnStarted(id: "\(tag)-turn-\(turns)"))
                open = true
            }
            for one in ChatMidway.apart(text) { events.append(.user(id: next(), ChatUserMessage.restored(one))) }
        }
        mutating func text(_ text: String?) {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, began() else { return }
            events.append(.text(id: next(), text))
        }
        mutating func thinking(_ text: String?) {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, began() else { return }
            events.append(.thinking(id: next(), text: text, summary: nil))
        }
        /// A call of a tool, with what it was given: a JSON object, or its text.
        mutating func call(_ id: String, name: String, input: Any?) {
            guard !id.isEmpty, !calls.contains(id), began() else { return }
            let arguments = input as? [String: Any] ?? (input as? String).flatMap(AcpHistory.object)
            // A program that the model wrote, as the running chat shows it (`AcpEngine.program`).
            let program = Acp.kind(named: name) == .other && arguments?["command"] == nil && arguments?["cmd"] == nil
                && (arguments?["code"] as? String)?.isEmpty == false
            let key = "\(tag)-tool-\(id)"
            events.append(.toolStarted(id: key, name: name, kind: program ? .execute : Acp.kind(named: name),
                                       title: program ? "a program" : AcpHistory.title(name: name, arguments)))
            events.append(.toolInput(id: key, arguments.flatMap(AcpHistory.json) ?? (input as? String)))
            if lives { events.append(.toolUpdated(id: key, ChatToolUpdate(status: .running))) }
            calls.append(id)
            if let arguments, Acp.kind(named: name) == .edit { edits[id] = arguments }
        }
        /// A call's result, once it ran. `diff`: the change it made, where the records keep that. `edited`: it went through, where
        /// a failure isn't told by `failed`. `new`: the file was not there before, where the records say that apart from its words.
        mutating func result(_ id: String, output: String?, failed: Bool, diff: String? = nil, edited: Bool = true, new: Bool? = nil) {
            guard open, let index = calls.firstIndex(of: id) else { return }
            calls.remove(at: index)
            let output = output.flatMap { $0.isEmpty ? nil : $0 }
            if let given = edits.removeValue(forKey: id), !failed, edited {
                let made = AcpHistory.diffs(given, output: output, diff: diff, new: new)
                if !made.isEmpty { events.append(.toolUpdated(id: "\(tag)-tool-\(id)", ChatToolUpdate(diffs: made))) }
            }
            events.append(.toolFinished(id: "\(tag)-tool-\(id)", output: output, failed: failed))
            // A call the person refused, or stopped, which the records keep as one that failed (Goose's "Tool call
            // cancelled"): it reads Denied, or Stopped, as it did live.
            guard let output else { return }
            if !failed {
                if tag == "history-opencode", AcpHistory.aborted(output) { events.append(.toolUpdated(id: "\(tag)-tool-\(id)", ChatToolUpdate(status: .cancelled))) }
            } else if output == AcpHistory.unanswered {
                neverAnswered("\(tag)-tool-\(id)")
            } else if AcpHistory.refused(output) {
                events.append(.toolUpdated(id: "\(tag)-tool-\(id)", ChatToolUpdate(denied: true)))
                if output.hasPrefix(AcpHistory.host) { unallowed = ("\(tag)-tool-\(id)", events.count) }
            } else if AcpHistory.stopped(output) {
                events.append(.toolUpdated(id: "\(tag)-tool-\(id)", ChatToolUpdate(status: .cancelled)))
            }
        }
        /// What a call that runs has printed so far.
        mutating func printed(_ id: String, _ output: String?) {
            if open, calls.contains(id), let output, !output.isEmpty { events.append(.toolOutputDelta(id: "\(tag)-tool-\(id)", output)) }
        }
        /// How a call stands that has its result.
        mutating func became(_ id: String, _ status: ChatToolCall.Status) { if open { events.append(.toolUpdated(id: "\(tag)-tool-\(id)", ChatToolUpdate(status: status))) } }
        /// The call's question was open when its turn ended: it never ran, and says that instead of the harness's own error.
        private mutating func neverAnswered(_ key: String) {
            events.append(.toolFinished(id: key, output: ChatToolCall.neverAnswered, failed: true))
            events.append(.toolUpdated(id: key, ChatToolUpdate(status: .cancelled, denied: false, unanswered: true)))
        }
        /// What the harness said beside the conversation, as that a task in the background is over. What comes after it
        /// goes on from it, in a turn of its own, as it was when it ran.
        mutating func notice(_ text: String, warning: Bool) {
            guard open || goesOn else { return }
            events.append(.notice(id: next(), ChatNote(level: warning ? .warning : .info, text: text)))
            close()
            goesOn = true
        }
        /// A turn that no prompt begins, once something is said in it.
        private mutating func began() -> Bool {
            if goesOn, !open {
                turns += 1
                events.append(.turnStarted(id: "\(tag)-turn-\(turns)"))
                open = true
            }
            goesOn = false
            return open
        }
        /// The turn was stopped before it ended.
        mutating func stopped() { if open { stop = .cancelled } }
        /// How a reply of the turn ended, where the records say: the turn's last one counts.
        mutating func finished(cut: Bool) {
            guard open, stop == (cut ? .endTurn : .maxTokens) else { return }
            stop = cut ? .maxTokens : .endTurn
        }
        /// The turn ended in an error, with the harness's words for it where the records keep them.
        mutating func failed(_ words: String?) {
            guard open else { return }
            let words = words?.trimmingCharacters(in: .whitespacesAndNewlines)
            stop = .error(words?.isEmpty == false ? words : nil)
        }
        /// A record of the open turn, at the moment it gives: text, or a number since 1970.
        mutating func at(_ text: String?) { if open { times.saw(text) } }
        mutating func at(epoch number: Double?) { if open { times.saw(epoch: number) } }

        mutating func close() {
            guard open else { return }
            // Where a rule said no the model goes on. After a question that nobody answered nothing comes.
            if let unallowed, unallowed.at == events.count { neverAnswered(unallowed.key) }
            unallowed = nil
            for id in calls { events.append(.toolUpdated(id: "\(tag)-tool-\(id)", ChatToolUpdate(status: .cancelled))) }
            calls = []
            edits = [:]
            events += times.said()
            events.append(.turnEnded(stop, usage: nil))
            open = false
            stop = .endTurn
        }
        /// The events, with the model first where the records said one.
        mutating func end() -> [ChatEvent] {
            if !lives { close() }
            if let model, !model.isEmpty { return [.session(id: nil, model: model, permission: nil)] + events }
            return events
        }

        private mutating func next() -> String {
            items += 1
            return "\(tag)-\(items)"
        }
    }

    // MARK: Reading records

    /// A call's title as its card shows it: the command it runs, the file or the address it is about, else the
    /// tool's name. One line of it.
    static func title(name: String, _ input: [String: Any]?) -> String {
        let keys = ["command", "cmd", "file_path", "filePath", "path", "file", "url", "pattern", "query"]
        for key in keys {
            let value = input?[key]
            let text = value as? String ?? (value as? [String])?.joined(separator: " ")
            if let text, let line = text.split(whereSeparator: \.isNewline).first.flatMap({ AcpHarness.title(String($0)) }) {
                return String(line.prefix(300))
            }
        }
        return name
    }

    /// What an edit that went through changed, as the running chat has it from the agent: by the diff the records keep with it,
    /// else by what it was given to write or to replace. Without it a chat read from its records knew the harness's own edits
    /// only from Undo's pictures, and a file outside the project not at all.
    static func diffs(_ given: [String: Any], output: String?, diff: String?, new: Bool? = nil) -> [DiffModel] {
        guard let input = json(given).flatMap({ AcpJSON.parse($0) }) else { return [] }
        let new = new ?? output.map(created) ?? false
        let kept = diff.map { AcpJSON.object(["details": .object(["diff": .string($0)])]) }
        let path = AcpHarness.path(input)
        return AcpHarness.diffs(input: input, output: kept) { _ in new ? false : nil }.map { diff in
            var diff = diff
            // A kept diff may name the file alone, as Qwen Code's does: where it is, the call says.
            if let path { diff.path = path }
            guard new, !diff.hunks.contains(where: { $0.lines.contains { $0.kind != .added } }) else { return diff }
            (diff.created, diff.overwritten) = (true, false)
            return diff
        }
    }
    /// Whether the result of a write says that the file was not there: Qwen Code's "Successfully created and wrote to new file",
    /// Copilot CLI's and Goose's "Created …", Mistral Vibe's `file_existed`. OpenCode, Oh My Pi and Hermes don't say.
    private static func created(_ output: String) -> Bool {
        output.hasPrefix("Created ") || output.hasPrefix("Successfully created and wrote to new file") || output.contains(/"file_existed"\s*:\s*false/)
    }

    /// A JSON object from a line or a text, nil for anything else.
    static func object(_ text: some StringProtocol) -> [String: Any]? {
        guard let data = String(text).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
    /// A JSON array of objects from a text.
    static func list(_ text: String?) -> [[String: Any]]? {
        guard let data = text?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }
    /// A JSON file of a store that is an array of objects, no larger than `largest`.
    static func list(at url: URL) -> [[String: Any]]? {
        guard let stamp = Histories.stamp(url), stamp.size <= largest, let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }
    /// JSON text of an object, as a call's input is kept.
    static func json(_ object: [String: Any]) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
    /// The text of a message's parts: those of type `type` (or of none), by their `key`, one after another.
    static func texts(_ parts: Any?, type: String = "text", key: String = "text") -> String? {
        if let plain = parts as? String { return plain }
        guard let parts = parts as? [[String: Any]] else { return nil }
        let found = parts.compactMap { part -> String? in
            guard part["type"] == nil || part["type"] as? String == type else { return nil }
            return part[key] as? String
        }
        return found.isEmpty ? nil : found.joined(separator: "\n")
    }
}
