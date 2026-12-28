import Foundation

/// A conversation's turns as its harness keeps them, read without starting the harness: what a chat in Chat mode shows
/// after the app started again, until the next message starts the harness. The records are turned into the events a run
/// gives (`ChatEvent`), and a `ChatTranscript` adds those up, so that a turn read back looks as it did while it ran.
///
/// The files are the harnesses' own and are only read. Of a long conversation the newest part is read, from its first
/// prompt on. Nothing of what is read leaves the app.
struct ChatHistory: Equatable, Sendable {
    var turns: [ChatTurn]
    /// The model of the newest reply, where the records say.
    var model: String?
    /// The newest request's tokens, where the records say.
    var usage: ChatUsage?
    /// The mode the conversation was last in, and the reasoning effort of its newest reply, where the records say: a
    /// chat that goes on with it in the Chat view goes on in them.
    var permission: ChatPermission?
    var effort: String?

    /// The most of a file that is read, from its end.
    static let most = 16 << 20

    /// A word from the records that can be taken as a mode or an effort: short, and of letters, digits and dashes.
    static func plain(_ word: String) -> Bool {
        !word.isEmpty && word.count <= 32 && word.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// The conversation `session` in `folder`: Claude Code's transcript where `LiveSession` finds it, Codex's rollout
    /// where `CodexStore` does, Pi's file of it where `PiStore` does, or an ACP harness's records (`AcpHistory`). Nil for
    /// another harness, or when there is no such conversation.
    /// The pictures of Claude Code's transcript, which keeps them only in it, are kept in `pictures` to be shown.
    static func read(harness: String, folder: String, session: String, claude: URL = Sessions.root,
                     codex: URL = CodexStore.root, pi: URL? = nil, pictures: URL? = ChatAttachments.home) -> ChatHistory? {
        guard KeptChat.named(session) else { return nil }
        switch harness {
        case "claude":
            guard UUID(uuidString: session) != nil, folder.hasPrefix("/"),
                  let url = LiveSession.transcript(LiveSession.Entry(id: session, folder: folder), in: claude),
                  let read = lines(of: url) else { return nil }
            var history = of(ClaudeHistory.events(read.lines, folder: folder, cut: read.cut, pictures: pictures), harness: harness, folder: folder)
            (history.permission, history.effort) = ClaudeHistory.settings(read.lines)
            return history
        case "codex":
            guard let url = CodexStore.rollout(of: session, in: codex), let read = CodexHistory.lines(of: url, in: codex) else { return nil }
            var history = of(CodexHistory.events(read.lines, cut: read.cut, pictures: pictures), harness: harness, folder: folder)
            (history.permission, history.effort) = CodexHistory.settings(read.lines)
            return history
        case "pi":
            guard folder.hasPrefix("/"), let url = PiStore.pi.file(of: session, folder: folder, in: pi), let read = lines(of: url) else { return nil }
            let said = PiHistory.events(read.lines, folder: folder)
            var history = of(said.events, harness: harness, folder: folder)
            history.usage = history.usage ?? said.usage
            history.model = said.model
            history.effort = said.effort
            return history
        default:
            return AcpHistory.read(harness: harness, session: session, folder: folder.isEmpty ? nil : folder)
        }
    }

    /// Events added up as a run's are.
    static func of(_ events: [ChatEvent], harness: String, folder: String) -> ChatHistory {
        var transcript = ChatTranscript(session: ChatSession(harness: harness, folder: folder, model: "", permission: .ask))
        for event in events { transcript.apply(event) }
        let model = transcript.session.model
        return ChatHistory(turns: transcript.turns, model: model.isEmpty ? nil : model, usage: transcript.usage)
    }

    /// A file's lines: the newest `most` bytes of it. `cut` says that the file is longer, and its first line read is
    /// then left out, as it is likely a piece of one. With `end` the file counts as ending there.
    static func lines(of url: URL, most: Int = most, upTo end: UInt64 = .max) -> (lines: [Substring], cut: Bool)? {
        // A regular file only: a pipe or a device in its place would keep the read waiting.
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = min(UInt64(info.st_size), end), start = size > UInt64(most) ? size - UInt64(most) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.read(upToCount: Int(size - start)) else { return nil }
        var lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return (lines, start > 0)
    }
}

/// When a turn of the records began and ended, for the time under its reply: its first record's moment and its
/// newest's, as the records write them, read only as the turn ends (`Histories.moment`, or a number of seconds or
/// milliseconds since 1970).
struct ChatRecordTimes {
    private var first: Moment?, latest: Moment?

    private enum Moment {
        case text(String)
        case date(Date)
        var date: Date? {
            switch self {
            case .text(let text): Histories.moment(text)
            case .date(let date): date
            }
        }
    }

    /// A record of the open turn, at the moment it gives.
    mutating func saw(_ text: String?) {
        guard let text, !text.isEmpty else { return }
        if first == nil { first = .text(text) }
        latest = .text(text)
    }
    /// One at a number: seconds since 1970, or milliseconds where it is that large.
    mutating func saw(epoch number: Double?) {
        guard let number, number.isFinite, number > 0 else { return }
        let date = Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
        if first == nil { first = .date(date) }
        latest = .date(date)
    }
    /// The events that say the turn's times, to go before it ends, and none for the next turn.
    mutating func said() -> [ChatEvent] {
        defer { self = ChatRecordTimes() }
        return [first?.date, latest?.date].compactMap { $0 }.map(ChatEvent.time)
    }
}

// MARK: Claude Code

/// Claude Code's transcript of a conversation, `~/.claude/projects/<folder>/<id>.jsonl`, as the events the stream gives
/// (see `ClaudeStreamEngine`). A record is one block of a reply, a prompt, a tool's result, or one of Claude Code's own: a
/// title, a snapshot of files, a note. Of these only the conversation's own messages count, as for the list of earlier
/// chats (`Sessions.prompt`): helpers' turns, Claude Code's own notes and slash commands are left out, but for /compact,
/// which reads as the Chat view showed it live: the person's /compact begins a turn, with the compaction in it. The
/// transcript names its records in camelCase where the stream uses snake_case.
enum ClaudeHistory {
    /// `pictures`: where the pictures of the person's messages are kept to be shown. Without it a message shows none.
    /// `agent`: the lines are a subagent's own (`<id>/subagents/agent-<its id>.jsonl`), where all is a helper's.
    static func events(_ lines: [Substring], folder: String, cut: Bool = false, pictures: URL? = nil, agent: Bool = false) -> [ChatEvent] {
        var reader = Reader(folders: [folder], waiting: cut, pictures: pictures)
        reader.agent = agent
        // A conversation that went back to an earlier message is read as it is now.
        for line in current(lines) { reader.take(line) }
        return reader.end()
    }

    /// The mode Claude Code was last in: as the person's newest message says it ran, or else as its own records of the
    /// mode say ("permission-mode", or "mode" in older ones); and the effort of the newest reply of the conversation's
    /// own.
    static func settings(_ lines: [Substring]) -> (permission: ChatPermission?, effort: String?) {
        var asked: ChatPermission?, recorded: ChatPermission?, effort: String?
        for line in lines.reversed() where asked == nil || effort == nil {
            guard line.contains("\"permissionMode\"") || line.contains("\"type\":\"mode\"") || line.contains("\"effort\"")
                    || line.contains("\"perTurnEffort\""), let record = ClaudeStreamJSON.parse(line), let type = record["type"]?.string
            else { continue }
            func mode(_ value: ClaudeStreamJSON?) -> ChatPermission? {
                value?.string.flatMap { ChatHistory.plain($0) ? ClaudeStreamPermissionMode(rawValue: $0).permission : nil }
            }
            switch type {
            // The person's own message says the mode its turn ran in. Claude Code 2.1.353 also keeps writing a
            // permission-mode record of its own, which can say another (auto), so the message's mode counts first.
            case "user" where asked == nil && record["isSidechain"]?.bool != true:
                asked = mode(record["permissionMode"])
            case "permission-mode" where recorded == nil:
                recorded = mode(record["permissionMode"])
            case "mode" where recorded == nil:
                recorded = mode(record["mode"])
            case "assistant" where effort == nil && record["isSidechain"]?.bool != true:
                effort = (record["effort"] ?? record["perTurnEffort"])?.string.flatMap { ChatHistory.plain($0) ? $0 : nil }
            default:
                break
            }
        }
        return (asked ?? recorded, effort)
    }

    /// What the person typed or sent for a /compact, from Claude Code's record of the command
    /// (`<command-name>/compact</command-name>`, with its `<command-args>`); nil for another record.
    static func compact(_ text: String) -> String? {
        let record = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard record.hasPrefix("<command-"), record.contains("<command-name>/compact</command-name>") else { return nil }
        var words = ""
        if let start = record.range(of: "<command-args>"),
           let end = record.range(of: "</command-args>", range: start.upperBound ..< record.endIndex) {
            words = record[start.upperBound ..< end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return words.isEmpty ? "/compact" : "/compact " + words
    }

    private struct Reader {
        let folders: [String]
        /// Of a file that was cut, nothing counts before the first prompt.
        var waiting: Bool
        let pictures: URL?
        /// The file is a subagent's own.
        var agent = false
        var events: [ChatEvent] = []
        var session: String?
        var model: String?
        /// A turn is open.
        var open = false
        /// The open turn's newest record is a reply's words, so it ended as a turn does.
        var replied = false
        /// The blocks of each reply so far, which name the next block as the stream does.
        var blocks: [String: Int] = [:]
        /// The tool calls, by their ids, with their names and inputs.
        var calls: [String: (name: String, input: ClaudeStreamJSON)] = [:]
        /// The calls whose subagent or workflow worked on in the background, until the records say that it ended.
        var background: [String] = []
        /// The task list, as the task tools said it (see `ClaudeStreamTasks`), and the open turn's id, which its plan is named by.
        var tasks = ClaudeStreamTasks()
        var turn = ""
        var times = ChatRecordTimes()
        /// The open turn is a /compact's: the compaction goes in it.
        var compacting = false
        /// A compaction the person asked for, which Claude Code writes down before the /compact's own record (Claude
        /// Code 2.1.353: the boundary, the summary, its caveat, the command, what the command said). It goes in the
        /// command's turn, else where it was.
        var compacted: [ChatEvent] = []

        init(folders: [String], waiting: Bool, pictures: URL?) {
            self.folders = folders
            self.waiting = waiting
            self.pictures = pictures
        }

        mutating func take(_ line: Substring) {
            guard line.contains("\"type\":"), let record = ClaudeStreamJSON.parse(line), let type = record["type"]?.string else { return }
            if session == nil, let id = record["sessionId"]?.string { session = id }
            // A helper's turn is its own: the main conversation has its call and its result.
            guard record["isSidechain"]?.bool != true || agent else { return }
            switch type {
            case "user": user(record, line)
            case "assistant": assistant(record, line)
            case "system": system(record)
            case "attachment" where record["attachment"]?["type"]?.string == "queued_command": joined(record)
            // What the program notes beside the conversation is no part of a turn: it writes down that the next message was
            // queued before that message, minutes after the turn ended.
            default: return
            }
            if open { times.saw(record["timestamp"]?.string) }
        }

        mutating func user(_ record: ClaudeStreamJSON, _ line: Substring) {
            guard case .user(let user)? = ClaudeStreamMessage.decode(line: line) else { return }
            let results = user.toolResults
            if !results.isEmpty {
                guard !waiting else { return }
                placed()
                // What the tool did is in the record beside its result, when the record has one result alone.
                for result in results { finish(result, made: results.count == 1 ? record["toolUseResult"] : nil) }
                replied = false
                return
            }
            let text = user.text
            let origin = record["origin"]?["kind"]?.string, source = record["promptSource"]?.string, person = ClaudeSender.shows(origin: origin, source: source, text: text)
            if text.hasPrefix("<task-notification>"), !person, !background.isEmpty { told(text) }
            if ClaudeSender.stop(origin, text) {
                placed()
                close(.cancelled)
                return
            }
            if !waiting, record["isMeta"]?.bool != true, record["isCompactSummary"]?.bool != true, record["toolUseResult"] == nil,
               let asked = ClaudeHistory.compact(text) {
                close(replied ? .endTurn : .cancelled)
                let id = user.uuid ?? "compact-\(events.count)"
                turn = id
                events.append(.turnStarted(id: id))
                events.append(.user(id: id, ChatUserMessage(text: asked)))
                open = true
                compacting = true
                events += compacted
                compacted = []
                // It ends as a turn does, whether the compaction came or Claude Code said why not.
                replied = true
                return
            }
            // What the person typed in the terminal, queued there, or sent from the Chat view, which runs Claude Code as its SDK
            // does.
            guard record["isMeta"]?.bool != true, record["isCompactSummary"]?.bool != true, record["toolUseResult"] == nil, person else { return }
            let images = user.content.compactMap { if case .image(let image) = $0 { image } else { nil } }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty else { return }
            placed()
            close(replied ? .endTurn : .cancelled)
            waiting = false
            let id = user.uuid ?? "prompt-\(events.count)"
            turn = id
            events.append(.turnStarted(id: id))
            // The transcript holds each picture's bytes, and Claude Code's copy of the file is gone with its temporary folder.
            let kept = pictures.map { folder in images.compactMap { Data(base64Encoded: $0.data).flatMap { ChatAttachments.keep($0, in: folder) } } }
            events.append(.user(id: id, ChatUserMessage.restored(text, pictures: kept ?? [])))
            open = true
        }

        /// A message the person sent into the turn that ran (`ClaudeStreamEngine.steer`), which Claude Code writes down as an
        /// attachment of it and not as a message. Other things are queued the same way, such as a background task's end.
        mutating func joined(_ record: ClaudeStreamJSON) {
            guard !waiting, open, let sent = record["attachment"], sent["commandMode"]?.string == "prompt", sent["isMeta"]?.bool != true, let prompt = sent["prompt"] else { return }
            let parts = prompt.array ?? []
            let text = prompt.string ?? parts.filter { $0["type"]?.string == "text" }.compactMap { $0["text"]?.string }.joined(separator: "\n")
            let images = parts.compactMap { $0["type"]?.string == "image" ? $0["source"]?["data"]?.string : nil }
            // That it was the person's is said by its kind ("prompt"), whatever it begins with.
            guard !ClaudeSender.own(sent["origin"]?["kind"]?.string, text), !text.isEmpty || !images.isEmpty else { return }
            placed()
            let kept = pictures.map { folder in images.compactMap { Data(base64Encoded: $0).flatMap { ChatAttachments.keep($0, in: folder) } } }
            events.append(.user(id: sent["source_uuid"]?.string ?? record["uuid"]?.string ?? "joined-\(events.count)", ChatUserMessage.restored(text, pictures: kept ?? [])))
            replied = false
        }

        mutating func assistant(_ record: ClaudeStreamJSON, _ line: Substring) {
            guard !waiting, case .assistant(let message)? = ClaudeStreamMessage.decode(line: line) else { return }
            placed()
            if message.synthetic {
                // Claude Code's own record in place of a reply: the model's server refused, or could not be reached.
                let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
                if let reason = object.flatMap(TurnError.reason(of:)), open {
                    close(.error(reason))
                } else {
                    let text = message.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
                    if !text.isEmpty { events.append(.notice(id: message.uuid, ChatNote(level: .info, text: text))) }
                }
                return
            }
            if let named = message.model, !named.isEmpty, !named.hasPrefix("<") { model = named }
            let key = message.messageID.isEmpty ? (message.uuid ?? "reply-\(events.count)") : message.messageID
            for block in message.content {
                func next() -> String {
                    let count = blocks[key, default: 0]
                    blocks[key] = count + 1
                    return "\(key)#\(count)"
                }
                switch block {
                case .text(let text):
                    events.append(.text(id: next(), text))
                    replied = true
                case .thinking(let text, _): events.append(.thinking(id: next(), text: text, summary: nil))
                case .redactedThinking: events.append(.thinking(id: next(), text: "", summary: nil))
                case .toolUse(let call):
                    use(call)
                    replied = false
                case .unknown(let type, let raw): served(type, raw)
                case .toolResult, .image: break
                }
            }
            if let usage = message.usage, let prompt = usage.prompt {
                let fresh = usage.input == nil && usage.cacheWrite == nil ? nil : (usage.input ?? 0) + (usage.cacheWrite ?? 0)
                events.append(.usage(ChatUsage(input: fresh, cachedInput: usage.cacheRead, output: usage.output,
                                               context: prompt + (usage.output ?? 0))))
            }
        }

        mutating func system(_ record: ClaudeStreamJSON) {
            guard !waiting, record["subtype"]?.string == "compact_boundary" else { return }
            let meta = record["compactMetadata"]
            placed()
            var said: [ChatEvent] = [.compaction(id: record["uuid"]?.string ?? "compaction-\(events.count)",
                                                 ChatCompaction(automatic: meta?["trigger"]?.string == "auto", before: meta?["preTokens"]?.int, done: true))]
            // What the compact left, where Claude Code wrote it down; else the count waits for the next reply's.
            if let after = meta?["postTokens"]?.int, after > 0 { said.append(.usage(ChatUsage(context: after))) }
            // One the person asked for waits for the /compact's record, unless that came first.
            if meta?["trigger"]?.string == "manual", !compacting { compacted = said } else { events += said }
        }

        /// A compaction that waited for its /compact, where no /compact came: where it was.
        mutating func placed() {
            events += compacted
            compacted = []
        }


        /// A tool call, shown as the stream shows it: the plan for TodoWrite and the task tools, a question for AskUserQuestion, else a call
        /// with its title, its input and what an edit changes.
        mutating func use(_ call: ClaudeStreamToolUse) {
            guard !call.id.isEmpty, calls[call.id] == nil else { return }
            calls[call.id] = (call.name, call.input)
            switch call.name {
            case "TodoWrite":
                // The plan, once Claude Code has taken it (see `finish`).
                break
            case _ where ClaudeStreamTasks.tools.contains(call.name):
                break
            case "AskUserQuestion":
                let parts = (call.input["questions"]?.array ?? []).compactMap(ClaudeStreamQuestion.init).map(ClaudeStreamTools.part)
                if !parts.isEmpty { events.append(.question(id: call.id, ChatQuestion(parts: parts))) }
            default:
                let title = ClaudeStreamTools.title(call.name, input: call.input, within: folders)
                events.append(.toolStarted(id: call.id, name: call.name, kind: ClaudeStreamTools.kind(call.name), title: title))
                events.append(.toolInput(id: call.id, call.input.text))
                let diffs = ClaudeStreamTools.diffs(call.name, input: call.input)
                let places = ClaudeStreamTools.locations(call.name, input: call.input)
                if !diffs.isEmpty || !places.isEmpty {
                    events.append(.toolUpdated(id: call.id, ChatToolUpdate(diffs: diffs.isEmpty ? nil : diffs, locations: places.isEmpty ? nil : places)))
                }
            }
        }

        /// A tool's result. The change an edit made, as Claude Code kept it, replaces the one read from its input.
        mutating func finish(_ result: ClaudeStreamToolResult, made: ClaudeStreamJSON?) {
            let id = result.toolUseID
            guard let call = calls[id] else { return }
            switch call.name {
            case "TodoWrite":
                // A plan Claude Code did not take is none, as in the stream: 2.1.353 has no TodoWrite in -p, and a model
                // that calls it all the same is told "No such tool available".
                if !result.isError { events.append(.plan(id: id, ClaudeStreamTools.todos(call.input))) }
                return
            case _ where ClaudeStreamTasks.tools.contains(call.name):
                if !result.isError, tasks.take(call.name, input: call.input, result: made, text: result.text) {
                    events.append(.plan(id: "plan:" + turn, tasks.todos))
                }
                return
            case "AskUserQuestion":
                let answers = Self.answers(call.input, made)
                guard !result.isError, let reply = made?["response"]?.string, !reply.isEmpty else {
                    events.append(.questionResolved(id: id, result.isError ? .cancelled : .answered(answers)))
                    return
                }
                // A reply of the person's own, without what the app wrote before it of the choices they had ticked. One with
                // files is a message, which has its own record.
                let asked = (call.input["questions"]?.array ?? []).map { $0["question"]?.string ?? "" }
                let words = ChatAnswers.own(reply, with: ChatAnswers.chosen(asked, answers))
                events.append(.questionResolved(id: id, .said(with: answers)))
                if words != ClaudeStreamPermission.beside { events.append(.user(id: "answer:" + id, ChatUserMessage(text: words, answer: true))) }
                return
            default:
                break
            }
            if let made, let patch = ClaudeStreamFilePatch(made) {
                let line = patch.hunks.first.map { max($0.newStart, 1) }
                events.append(.toolUpdated(id: id, ChatToolUpdate(diffs: ClaudeStreamTools.diffs(patch, result: made),
                                                                  locations: [ChatLocation(path: patch.filePath, line: line)])))
            }
            events.append(.toolFinished(id: id, output: ClaudeStreamTools.output(result), failed: result.isError))
            if !result.isError, ClaudeStreamTools.launched(result.text) { background.append(id) }
            if result.isError, let refused = ClaudeStreamTools.refused(result.text) { events.append(.toolUpdated(id: id, refused)) }
        }

        /// What Claude Code told the model of a subagent or a workflow that ended: which call's, how, and what a subagent came
        /// back with.
        mutating func told(_ text: String) {
            func part(_ name: String) -> String? {
                guard let start = text.range(of: "<\(name)>"), let end = text.range(of: "</\(name)>", range: start.upperBound ..< text.endIndex) else { return nil }
                return String(text[start.upperBound ..< end.lowerBound])
            }
            guard let id = part("tool-use-id"), let place = background.firstIndex(of: id) else { return }
            background.remove(at: place)
            if calls[id]?.name != "Workflow", let result = part("result"), !result.isEmpty { events.append(.toolOutputDelta(id: id, result)) }
            switch part("status") {
            case "failed": events.append(.toolUpdated(id: id, ChatToolUpdate(status: .failed)))
            case "killed", "stopped": events.append(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled)))
            default: break
            }
        }

        /// The result of a tool the API runs itself, such as web search, which comes in the reply beside its call.
        mutating func served(_ type: String, _ raw: ClaudeStreamJSON) {
            guard type.hasSuffix("_tool_result"), let id = raw["tool_use_id"]?.string, calls[id] != nil else { return }
            events.append(.toolFinished(id: id, output: nil, failed: false))
        }

        /// The answers to AskUserQuestion's parts, as its result keeps them: by each part's question.
        static func answers(_ input: ClaudeStreamJSON, _ made: ClaudeStreamJSON?) -> [[String]] {
            guard let given = made?["answers"]?.object else { return [] }
            return (input["questions"]?.array ?? []).map { part in
                guard let question = part["question"]?.string, let answer = given[question]?.string else { return [] }
                return [answer]
            }
        }

        /// Ends the open turn.
        mutating func close(_ stop: ChatTurn.Stop) {
            guard open else { return }
            events += times.said()
            events.append(.turnEnded(stop, usage: nil))
            open = false
            replied = false
            compacting = false
        }

        /// The events, with what the conversation is first. A turn the file leaves open ended there: as a turn does when
        /// its reply came, and else as one that was stopped.
        mutating func end() -> [ChatEvent] {
            placed()
            // Nobody wrote down how these ended: they went with their program, as at a quit.
            for id in background { events.append(.toolUpdated(id: id, ChatToolUpdate(status: .ranOn))) }
            close(replied ? .endTurn : .cancelled)
            return [.session(id: session, model: model, permission: nil)] + events
        }
    }
}

// MARK: Codex

/// Codex's rollout of a conversation, `~/.codex/sessions/<y>/<m>/<d>/rollout-<time>-<id>.jsonl`, as the events its
/// app-server gives (see `CodexAppServerEngine`). Each line wraps one record in `type` and `payload`: the conversation's
/// start (`session_meta`), a turn's settings (`turn_context`), what went to and came from the model (`response_item`),
/// and what Codex showed the person (`event_msg`). The person's words are taken from what Codex showed, which leaves out
/// what it adds to the prompt itself; the replies, the reasoning and the tool calls from what came from the model.
enum CodexHistory {
    /// A conversation's lines, from its file and the ones that file goes on from. Going back to an earlier message
    /// (`thread/revert`) copies nothing: the conversation goes on in a new file, whose first line names the file with what
    /// was kept, and where in it that ends (`history_base`). That file may go on from another in turn, as a fork does. The
    /// newest `ChatHistory.most` bytes of them all are read.
    static func lines(of url: URL, in root: URL) -> (lines: [Substring], cut: Bool)? {
        guard var read = ChatHistory.lines(of: url) else { return nil }
        var room = ChatHistory.most - size(read.lines), seen: Set<String> = [url.path]
        var files: [String: URL]?
        while !read.cut, let base = read.lines.first.flatMap(base) {
            let known = files ?? CodexStore.files(in: root)
            files = known
            guard let file = known[base.file], seen.insert(file.path).inserted else { break }
            guard room > 0, let earlier = ChatHistory.lines(of: file, most: room, upTo: base.end) else { read.cut = room <= 0; break }
            room -= size(earlier.lines)
            read = (earlier.lines + read.lines, earlier.cut)
        }
        return read
    }
    private static func size(_ lines: [Substring]) -> Int { lines.reduce(0) { $0 + $1.utf8.count + 1 } }

    /// What a file's first line (`session_meta`) says it goes on from: the id of the file, which its name ends with, and
    /// the bytes of it that count. Codex names the id `thread_id`, from before a file had an id of its own.
    private static func base(_ line: Substring) -> (file: String, end: UInt64)? {
        guard line.contains("\"history_base\""), let record = try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8)),
              record["type"]?.string == "session_meta", let base = record["payload"]?["history_base"],
              let file = base["thread_id"]?.string, let end = base["end_byte_offset"]?.int, end > 0 else { return nil }
        return (file.lowercased(), UInt64(end))
    }

    /// `pictures`: where a picture that the rollout holds only as its bytes is kept to be shown. Codex keeps the path
    /// of a picture from a file.
    static func events(_ lines: [Substring], cut: Bool = false, pictures: URL? = nil) -> [ChatEvent] {
        var reader = Reader(waiting: cut, pictures: pictures)
        for line in lines { reader.take(line) }
        return reader.end()
    }

    /// The approval policy and sandbox of the newest turn, as the mode the app has a name for, and its effort.
    static func settings(_ lines: [Substring]) -> (permission: ChatPermission?, effort: String?) {
        for line in lines.reversed() where line.contains("\"turn_context\"") {
            guard let record = try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8)),
                  record["type"]?.string == "turn_context", let payload = record["payload"] else { continue }
            let policy = CodexAppServerEngine.policy(approval: payload["approval_policy"], sandbox: payload["sandbox_policy"])
            let effort = payload["effort"]?.string.flatMap { ChatHistory.plain($0) ? $0 : nil }
            return (policy.map { CodexAppServerEngine.permission($0) }, effort)
        }
        return (nil, nil)
    }

    /// Tools that run a command, by Codex's names for them.
    static let commands: Set<String> = ["shell", "local_shell", "container.exec", "exec_command", "shell_command", "unified_exec"]

    /// A command's output without the lines Codex puts over it for the model, and the exit code they say. Codex 0.179's
    /// commands begin "Chunk ID", "Wall time", "Process exited with code N" and "Original token count"; its older shell
    /// tool "Exit code" and "Wall time"; each block ends with a line "Output:", and a patch run as a command has two. Nil
    /// for text that does not begin so, and an output that was empty is nil. The records keep what the model was given,
    /// and the app-server gives the output alone: the Chat view shows the call's result as the app-server's does.
    static func unframed(_ text: String) -> (output: String?, exit: Int?)? {
        var rest = Substring(text), codes: [Int] = [], blocks = 0
        while let block = framing(rest) {
            rest = block.rest
            codes += block.code.map { [$0] } ?? []
            blocks += 1
        }
        guard blocks > 0 else { return nil }
        return (rest.isEmpty ? nil : String(rest), codes.first { $0 != 0 } ?? codes.last)
    }

    /// Whether what the model was given of a command says that it runs on, in the lines over its output.
    static func runsOn(_ text: String?) -> Bool {
        guard let text, let end = text.range(of: "\nOutput:") else { return false }
        return text[..<end.lowerBound].split(separator: "\n").contains { $0.wholeMatch(of: /Process running with session ID \d+/) != nil }
    }

    /// One block of Codex's lines over an output, up to its "Output:" line, and the exit code it says.
    private static func framing(_ text: Substring) -> (rest: Substring, code: Int?)? {
        var rest = text, code: Int?, lines = 0
        while !rest.isEmpty {
            let end = rest.firstIndex(of: "\n") ?? rest.endIndex
            let line = rest[..<end]
            rest = end < rest.endIndex ? rest[rest.index(after: end)...] : rest[end...]
            if line == "Output:" { return lines > 0 ? (rest, code) : nil }
            if let match = line.wholeMatch(of: /(?:Process exited with code|Exit code:) (-?\d+)/) {
                code = Int(match.1)
            } else if line.wholeMatch(of: /Chunk ID: \S+|Wall time: [0-9.]+ seconds|Original token count: \d+|Total output lines: \d+|Process running with session ID \d+/) == nil {
                return nil
            }
            lines += 1
        }
        return nil
    }

    /// The model's calls about subagents it has started, by their names in Codex's records.
    static let about: Set<String> = ["wait_agent", "close_agent", "send_input", "resume_agent", "wait", "list_agents", "send_message", "followup_task"]

    private struct Reader {
        var waiting: Bool
        var events: [ChatEvent] = []
        var session: String?
        var model: String?
        /// The open turn, by its id.
        var turn: String?
        /// The same by Codex's own word for it. Such a turn goes on until Codex writes down its end or another's beginning, whatever
        /// the person says in it.
        var named: String?
        /// The open turn has the person's words, or more than those.
        var prompted = false, busy = false
        /// The person's last words in the open turn, and whether they came as a finished item.
        var said: (text: String, item: Bool)?
        var replied = false
        var turns = 0, made = 0
        /// The turns so far, by Codex's ids.
        var begun: Set<String> = []
        /// The tool calls, by their ids, with their names.
        var calls: [String: String] = [:]
        /// The calls that Codex described as finished items, as the app-server does: what went back to the model of
        /// them says no more.
        var described: Set<String> = []
        /// The commands that the person stopped. Codex says that such a one failed, and why only in what went back to the
        /// model, before that or after it.
        var aborted: Set<String> = []
        /// The commands that ran on when the model had waited long enough. Codex writes down how each ended whenever it does,
        /// as long as its program lives.
        var outliving: Set<String> = []
        /// The call that started each subagent whose end nobody has told yet, by the subagent's thread.
        var agents: [String: String] = [:]
        /// The project's folder, for the names of the files a change makes.
        var folder = ""
        var times = ChatRecordTimes()

        let pictures: URL?

        init(waiting: Bool, pictures: URL?) {
            self.waiting = waiting
            self.pictures = pictures
        }

        mutating func take(_ line: Substring) {
            guard let record = try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8)),
                  let type = record["type"]?.string, let payload = record["payload"] else { return }
            switch type {
            case "session_meta":
                if let id = payload["id"]?.string { session = id }
                if let cwd = payload["cwd"]?.string { folder = cwd }
            case "turn_context":
                if let named = payload["model"]?.string, !named.isEmpty { model = named }
                if let cwd = payload["cwd"]?.string { folder = cwd }
            case "event_msg": event(payload)
            case "response_item": if !waiting, !told(payload), turn != nil { item(payload) }
            case "compacted":
                guard !waiting else { return }
                made += 1
                events.append(.compaction(id: "compaction-\(made)", ChatCompaction(automatic: turn != nil, done: true)))
            default: break
            }
            if turn != nil, !waiting { times.saw(record["timestamp"]?.string) }
        }

        mutating func event(_ payload: CodexAppServer.JSON) {
            switch payload["type"]?.string {
            case "task_started", "turn_started":
                // A turn that only has the person's words so far began with them.
                let id = payload["turn_id"]?.string
                if turn == nil || busy || named != nil && named != id { begin(id) }
                named = id ?? turn
            case "user_message":
                // A picture from a file as its path, one pasted as its bytes in a data URL.
                let paths = (payload["local_images"]?.array ?? []).compactMap(\.string)
                prompt(ChatUserMessage.restored(payload["message"]?.string ?? "",
                                                pictures: paths + (payload["images"]?.array ?? []).compactMap { kept($0.string) }), item: false, of: payload["turn_id"]?.string)
            case "item_completed":
                // Codex 0.179 says the person's words only as a finished item of the turn, and its commands and changes
                // as the app-server does, with what each did.
                guard let item = payload["item"] else { return }
                switch item["type"]?.string {
                case "UserMessage":
                    let content = item["content"]?.array ?? []
                    let texts = content.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }
                    let pictures = content.compactMap { part -> String? in
                        switch part["type"]?.string {
                        case "local_image", "localImage": part["path"]?.string
                        case "image": kept(part["image_url"]?.string ?? part["url"]?.string)
                        default: nil
                        }
                    }
                    prompt(ChatUserMessage.restored(texts: texts, pictures: pictures), item: true, of: payload["turn_id"]?.string)
                case "CommandExecution": if !waiting, turn != nil || item["id"]?.string.map(outliving.contains) == true { ran(item) }
                case "FileChange": if !waiting, turn != nil { changed(item) }
                case "McpToolCall": if !waiting, turn != nil { used(item) }
                default: break
                }
            case "task_complete", "turn_complete":
                // A turn that failed has its error here, and nowhere else in the records of 0.179.0.
                let words = payload["error"]?["message"]?.string
                close(CodexAppServerEngine.cut(words) ? .maxTokens : words.map { .error($0) } ?? .endTurn)
            case "turn_aborted":
                // The person's Stop ended its subagents too, of which Codex writes nothing down.
                if turn != nil, payload["reason"]?.string == "interrupted" {
                    for call in agents.values.sorted() { events.append(.toolUpdated(id: call, ChatToolUpdate(status: .cancelled))) }
                    agents = [:]
                }
                close(payload["reason"]?.string == "interrupted" ? .cancelled : .error(payload["reason"]?.string))
            case "token_count":
                guard !waiting, let info = payload["info"], let last = info["last_token_usage"] else { return }
                let input = (last["input_tokens"]?.int ?? 0).asTokens, cached = (last["cached_input_tokens"]?.int ?? 0).asTokens
                let output = (last["output_tokens"]?.int ?? 0).asTokens, total = (last["total_tokens"]?.int ?? 0).asTokens
                events.append(.usage(ChatUsage(input: max(0, input - cached), cachedInput: cached, output: output,
                                               context: total > 0 ? total : input + output, window: info["model_context_window"]?.int)))
            case "error":
                guard !waiting, let words = payload["message"]?.string, !words.isEmpty else { return }
                made += 1
                events.append(.notice(id: "error-\(made)", ChatNote(level: .error, text: words)))
            case "exec_command_end":
                guard let id = payload["call_id"]?.string, calls[id] != nil, !described.contains(id) else { return }
                let output = payload["aggregated_output"]?.string ?? payload["stdout"]?.string
                events.append(.toolFinished(id: id, output: output, failed: (payload["exit_code"]?.int ?? 0) != 0))
            case "patch_apply_end":
                guard let id = payload["call_id"]?.string, calls[id] != nil, !described.contains(id) else { return }
                events.append(.toolFinished(id: id, output: payload["stdout"]?.string, failed: payload["success"]?.bool == false))
            default:
                break
            }
        }

        /// A picture that the rollout holds as a data URL, kept as a file.
        func kept(_ url: String?) -> String? {
            guard let pictures, let url, url.hasPrefix("data:image/"), let comma = url.firstIndex(of: ","),
                  url[..<comma].hasSuffix(";base64"), let data = Data(base64Encoded: String(url[url.index(after: comma)...])) else { return nil }
            return ChatAttachments.keep(data, in: pictures)
        }

        /// The person's words, which begin a turn unless the open one has nothing yet, or took them in while it ran. A Codex that says
        /// them twice, as an event and as an item, shows them once.
        mutating func prompt(_ message: ChatUserMessage, item: Bool, of id: String?) {
            let text = message.text
            // The app's own word to the model, that the person stopped subagents.
            guard !CodexAppServerEngine.isNote(text) else { return }
            if prompted, !busy, let said, said.text == text, said.item != item { return }
            // In the turn by Codex's own word for it, or by the app's words in such a message.
            let more = prompted || busy, joins = more && (named != nil && (id == nil || id == named) || turn != nil && !waiting && ChatMidway.isOne(text))
            if turn == nil || more && !joins {
                begin(id)
                named = id
            }
            waiting = false
            events.append(.user(id: joins ? next("message") : "\(turn ?? "turn")-prompt", message))
            (prompted, busy, replied) = (true, false, false)
            said = (text, item)
        }

        mutating func item(_ payload: CodexAppServer.JSON) {
            // What went to the model in the person's name holds what Codex added to their words: their words come from
            // what Codex showed them.
            if payload["type"]?.string == "message", payload["role"]?.string != "assistant" { return }
            busy = true
            switch payload["type"]?.string {
            case "message":
                let text = (payload["content"]?.array ?? []).compactMap { $0["type"]?.string == "output_text" ? $0["text"]?.string : nil }
                    .joined(separator: "\n")
                guard !text.isEmpty else { return }
                events.append(.text(id: payload["id"]?.string ?? next("reply"), text))
                replied = true
            case "reasoning":
                let summary = (payload["summary"]?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n\n")
                let text = (payload["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n\n")
                guard !summary.isEmpty || !text.isEmpty else { return }
                events.append(.thinking(id: payload["id"]?.string ?? next("reasoning"), text: text, summary: summary.isEmpty ? nil : summary))
            case "function_call":
                let input = payload["arguments"]?.string.flatMap { try? JSONDecoder().decode(CodexAppServer.JSON.self, from: ChatJSON.mended($0)) }
                call(payload["call_id"]?.string, name: Self.name(payload), input: input ?? .object([:]))
            case "custom_tool_call":
                let name = payload["name"]?.string ?? ""
                call(payload["call_id"]?.string, name: name, input: .object(["input": payload["input"] ?? .string("")]))
            case "local_shell_call":
                let action = payload["action"] ?? .object([:])
                call(payload["call_id"]?.string ?? payload["id"]?.string, name: "local_shell", input: action)
            case "function_call_output", "custom_tool_call_output":
                guard let id = payload["call_id"]?.string, let called = calls[id] else { return }
                let (output, failed) = Self.output(payload["output"])
                if called == CodexAppServerEngine.spawning, !failed, let agent = output.flatMap(Self.object)?["agent_id"]?.string {
                    // It works from here on, and whether it still did when Codex ended is known only once its end was told.
                    agents[agent] = id
                    events.append(.toolFinished(id: id, output: nil, failed: false))
                    return events.append(.toolUpdated(id: id, ChatToolUpdate(status: .ranOn)))
                }
                if CodexHistory.about.contains(called) {
                    if case .object(let states)? = output.flatMap(Self.object)?["status"] { for (agent, state) in states { ended(agent, state) } }
                    return
                }
                if !described.contains(id) { events.append(.toolFinished(id: id, output: output, failed: failed)) }
                if !described.contains(id), CodexHistory.runsOn(payload["output"]?.string) {
                    outliving.insert(id)
                    events.append(.toolUpdated(id: id, ChatToolUpdate(status: .ranOn)))
                }
                if output?.hasSuffix("\naborted by user") == true {
                    aborted.insert(id)
                    events.append(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled)))
                }
            case "web_search_call":
                let id = payload["id"]?.string ?? next("search")
                let query = payload["action"]?["query"]?.string ?? ""
                events.append(.toolStarted(id: id, name: "webSearch", kind: .search, title: query.isEmpty ? "Web search" : query))
                events.append(.toolInput(id: id, CodexAppServerEngine.text(.object(["query": .string(query)]))))
                events.append(.toolFinished(id: id, output: nil, failed: payload["status"]?.string == "failed"))
            default:
                break
            }
            if payload["type"]?.string != "message" { replied = false }
        }

        /// Codex's word to the model that a subagent has ended, which it writes down in the person's name, also after the turn.
        /// True for one, which is no message.
        mutating func told(_ payload: CodexAppServer.JSON) -> Bool {
            guard payload["type"]?.string == "message", payload["role"]?.string == "user" else { return false }
            var found = false
            for part in payload["content"]?.array ?? [] {
                guard let text = part["text"]?.string, let start = text.range(of: "<subagent_notification>"), let end = text.range(of: "</subagent_notification>"), start.upperBound <= end.lowerBound,
                      text[..<start.lowerBound].allSatisfy(\.isWhitespace) else { continue }
                found = true
                if let said = Self.object(String(text[start.upperBound ..< end.lowerBound])), let agent = said["agent_path"]?.string ?? said["agent_id"]?.string, let state = said["status"] { ended(agent, state) }
            }
            return found
        }
        /// How a subagent ended: `{"completed": "its report"}`, `{"errored": "why"}`, or a word alone.
        mutating func ended(_ agent: String, _ state: CodexAppServer.JSON) {
            guard let call = agents[agent] else { return }
            let status: ChatToolCall.Status, words: String?
            if let said = state["completed"] { (status, words) = (.done, said.string) }
            else if let said = state["errored"] { (status, words) = (.failed, said.string) }
            else if state.string == "completed" { (status, words) = (.done, nil) }
            else if ["interrupted", "shutdown"].contains(state.string) { (status, words) = (.cancelled, nil) }
            else { return }
            agents[agent] = nil
            if let words, !words.isEmpty { events.append(.toolOutputDelta(id: call, words)) }
            events.append(.toolUpdated(id: call, ChatToolUpdate(status: status)))
        }
        private static func object(_ text: String) -> CodexAppServer.JSON? {
            guard let value = try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(text.utf8)), case .object = value else { return nil }
            return value
        }

        /// A command as Codex finished it: what it read the command as (a read, a search, a list of files, or a command
        /// to run), what it printed, and whether it ran, as the app-server's item says it live.
        mutating func ran(_ item: CodexAppServer.JSON) {
            guard let id = item["id"]?.string else { return }
            // One that ran on belongs to an earlier turn, and not to what goes on now.
            if !outliving.contains(id) { (busy, replied) = (true, false) }
            let command = Self.command(item["command"])
            // The rollout spells Codex's reading of the command in its own words; the app-server in camelCase.
            let actions = (item["parsed_cmd"]?.array ?? []).map { action -> CodexAppServer.JSON in
                guard case .object(var fields) = action, fields["type"]?.string == "list_files" else { return action }
                fields["type"] = .string("listFiles")
                return .object(fields)
            }
            let (kind, locations) = CodexAppServerEngine.sort(.array(actions))
            if calls[id] == nil { calls[id] = "exec_command" }
            described.insert(id)
            events.append(.toolStarted(id: id, name: "commandExecution", kind: kind, title: command))
            let cwd = item["cwd"]?.string.map { $0.hasPrefix("file://") ? URL(string: $0)?.path ?? $0 : $0 }
            events.append(.toolInput(id: id, CodexAppServerEngine.text(.object(["command": .string(command), "cwd": cwd.map { .string($0) } ?? .null]))))
            if !locations.isEmpty { events.append(.toolUpdated(id: id, ChatToolUpdate(locations: locations))) }
            let status = item["status"]?.string
            if status == "declined" { denied(id, kind: .execute, summary: command.isEmpty ? "Run a command" : "Run \(command)") }
            let output = item["aggregated_output"]?.string.flatMap { $0.isEmpty ? nil : $0 }
            events.append(.toolFinished(id: id, output: output, failed: status != "completed" || (item["exit_code"]?.int ?? 0) != 0))
            if aborted.contains(id) || outliving.remove(id) != nil && CodexAppServerEngine.signalled(item["exit_code"]?.int) {
                events.append(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled)))
            }
        }

        /// A change to files as Codex finished it: each file's diff, as the app-server's item has them live, and whether
        /// it was made.
        mutating func changed(_ item: CodexAppServer.JSON) {
            guard let id = item["id"]?.string else { return }
            busy = true
            replied = false
            var changes: [String: CodexAppServer.JSON] = [:]
            if case .object(let files)? = item["changes"] { changes = files }
            let updates = changes.sorted { $0.key < $1.key }.map { path, change in
                CodexAppServer.FileUpdate(path: path, kind: .init(type: change["type"]?.string ?? "update", movePath: change["move_path"]?.string),
                                          diff: change["unified_diff"]?.string ?? change["content"]?.string ?? "")
            }
            let paths = updates.map(\.path), names = title(paths)
            if calls[id] == nil { calls[id] = "apply_patch" }
            described.insert(id)
            events.append(.toolStarted(id: id, name: "fileChange", kind: .edit, title: names))
            let input: [CodexAppServer.JSON] = updates.map { .object(["path": .string($0.path), "kind": .string($0.kind.type)]) }
            events.append(.toolInput(id: id, CodexAppServerEngine.text(.object(["changes": .array(input)]))))
            events.append(.toolUpdated(id: id, ChatToolUpdate(diffs: CodexAppServerEngine.diffs(updates), locations: paths.map { ChatLocation(path: $0) })))
            let status = item["status"]?.string
            if status == "declined" { denied(id, kind: .edit, summary: paths.isEmpty ? "Change files" : "Edit \(names)") }
            events.append(.toolFinished(id: id, output: nil, failed: status != "completed"))
        }

        /// An MCP server's tool as Codex finished it, as the app-server's item says it live.
        mutating func used(_ item: CodexAppServer.JSON) {
            guard let call = try? item.decode(CodexAppServer.McpToolCall.self) else { return }
            busy = true
            replied = false
            if calls[call.id] == nil { calls[call.id] = call.tool }
            described.insert(call.id)
            events.append(.toolStarted(id: call.id, name: ChatMCPTool.name(server: call.server, tool: call.tool), kind: .other,
                                       title: "\(call.tool) (\(call.server))"))
            // Codex leaves long arguments out here: the model's own call, which came before, has them.
            if let arguments = call.arguments, arguments != .null { events.append(.toolInput(id: call.id, CodexAppServerEngine.text(arguments))) }
            let failed = call.status != .completed || call.error != nil || call.result?["isError"]?.bool == true
            events.append(.toolFinished(id: call.id, output: CodexAppServerEngine.output(of: call), failed: failed))
        }

        /// The name of the model's call. An MCP server's tool has its server as a namespace beside it, `mcp__github__`.
        static func name(_ payload: CodexAppServer.JSON) -> String {
            let name = payload["name"]?.string ?? ""
            guard var server = payload["namespace"]?.string, server.hasPrefix("mcp__"), !name.hasPrefix("mcp__") else { return name }
            if server.hasSuffix("__") { server.removeLast(2) }
            return server + "__" + name
        }

        /// The person refused the call: as the line an answered approval leaves live, "Denied: …".
        mutating func denied(_ id: String, kind: ChatToolCall.Kind, summary: String) {
            let asked = id + "-approval"
            events.append(.approval(id: asked, ChatApproval(tool: id, kind: kind, summary: summary, options: [.once, .deny])))
            events.append(.approvalResolved(id: asked, .chosen(.deny)))
        }

        /// The files of a change in a line, named from the project's folder, as the app-server's are.
        func title(_ paths: [String]) -> String {
            let base = folder.hasSuffix("/") ? folder : folder + "/"
            let names = paths.map { folder.isEmpty || !$0.hasPrefix(base) ? $0 : String($0.dropFirst(base.count)) }
            return names.count <= 3 ? names.joined(separator: ", ") : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more"
        }

        /// A tool call: a command, a patch, the plan, or another tool, as the app-server shows each.
        mutating func call(_ given: String?, name: String, input: CodexAppServer.JSON) {
            let id = given ?? next("call")
            guard calls[id] == nil else { return }
            calls[id] = name
            if name == "update_plan" {
                let todos = (input["plan"]?.array ?? []).compactMap { step -> ChatTodo? in
                    guard let text = step["step"]?.string else { return nil }
                    let status = step["status"]?.string
                    return ChatTodo(text: text, status: status == "completed" ? .done : status == "in_progress" ? .active : .pending)
                }
                events.append(.plan(id: id, todos))
                return
            }
            if name == "apply_patch" {
                let diffs = CodexHistory.patch(input["input"]?.string ?? input["patch"]?.string ?? "")
                let paths = diffs.map(\.path)
                events.append(.toolStarted(id: id, name: "fileChange", kind: .edit, title: paths.count == 1 ? paths[0] : "\(paths.count) files"))
                events.append(.toolInput(id: id, CodexAppServerEngine.text(.object(["changes": .array(paths.map { .string($0) })]))))
                if !diffs.isEmpty { events.append(.toolUpdated(id: id, ChatToolUpdate(diffs: diffs, locations: paths.map { ChatLocation(path: $0) }))) }
                return
            }
            if CodexHistory.commands.contains(name) {
                let command = Self.command(input["command"] ?? input["cmd"])
                events.append(.toolStarted(id: id, name: "commandExecution", kind: .execute, title: command))
                events.append(.toolInput(id: id, CodexAppServerEngine.text(.object(["command": .string(command), "cwd": input["workdir"] ?? .null]))))
                return
            }
            // Calls that wait for its subagents or close them are not shown, as live.
            if CodexHistory.about.contains(name) { return }
            // What a subagent was set to do, and an MCP server's tool, read as they did live.
            let title = name == CodexAppServerEngine.spawning ? CodexAppServerEngine.task(input["message"]?.string ?? input["prompt"]?.string ?? "")
                : ChatMCPTool.parts(name).map { "\($0.tool) (\($0.server))" } ?? name
            events.append(.toolStarted(id: id, name: name, kind: .other, title: title))
            events.append(.toolInput(id: id, CodexAppServerEngine.text(input)))
        }

        /// A command as one line. Codex runs most through a shell, as `bash -lc "<the command>"`: the command is shown.
        static func command(_ value: CodexAppServer.JSON?) -> String {
            if let text = value?.string { return text }
            let words = (value?.array ?? []).compactMap(\.string)
            if words.count == 3, ["bash", "zsh", "sh", "/bin/bash", "/bin/zsh", "/bin/sh"].contains(words[0]), ["-lc", "-c"].contains(words[1]) {
                return words[2]
            }
            return words.joined(separator: " ")
        }

        /// What a tool gave back, and whether it failed. Codex keeps a command's result as JSON with its exit code, or as
        /// text under lines that say it, which are left out (see `CodexHistory.unframed`). A command that could not
        /// start, as one the person refused, failed.
        static func output(_ value: CodexAppServer.JSON?) -> (String?, Bool) {
            guard let text = value?.string else { return (value.map(CodexAppServerEngine.text), false) }
            if text.hasPrefix("{"), let object = try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(text.utf8)),
               let output = object["output"]?.string {
                return (output, (object["metadata"]?["exit_code"]?.int ?? 0) != 0)
            }
            if let framed = CodexHistory.unframed(text) { return (framed.output, (framed.exit ?? 0) != 0) }
            if let match = text.prefixMatch(of: /Exit code: (-?\d+)/), let code = Int(match.1) { return (text, code != 0) }
            if let match = text.firstMatch(of: /^Process exited with code (-?\d+)$/.anchorsMatchLineEndings()), let code = Int(match.1) {
                return (text, code != 0)
            }
            return (text, text.hasPrefix("exec_command failed:"))
        }

        mutating func begin(_ id: String?) {
            close(replied ? .endTurn : .cancelled)
            turns += 1
            let id = id.flatMap { begun.insert($0).inserted ? $0 : nil } ?? "turn-\(turns)"
            turn = id
            named = nil
            prompted = false
            busy = false
            replied = false
            events.append(.turnStarted(id: id))
        }

        mutating func close(_ stop: ChatTurn.Stop) {
            guard turn != nil else { return }
            events += times.said()
            events.append(.turnEnded(stop, usage: nil))
            (turn, named) = (nil, nil)
            replied = false
        }

        mutating func next(_ kind: String) -> String {
            made += 1
            return "\(turn ?? "turn")-\(kind)-\(made)"
        }

        mutating func end() -> [ChatEvent] {
            close(replied ? .endTurn : .cancelled)
            return [.session(id: session, model: model, permission: nil)] + events
        }
    }

    /// The change a patch of Codex's `apply_patch` makes, file by file. A patch names each file by the change to it
    /// (`*** Add File:`, `*** Update File:`, `*** Delete File:`, and after an update `*** Move to:`), then gives its
    /// lines as a unified diff does, in hunks that `@@` begins, without their line numbers.
    static func patch(_ text: String) -> [DiffModel] {
        var models: [DiffModel] = []
        var current: DiffModel?, hunk: DiffModel.Hunk?
        func hunkDone() {
            if let made = hunk, !made.lines.isEmpty { current?.hunks.append(made) }
            hunk = nil
        }
        func fileDone() {
            hunkDone()
            if let current { models.append(current) }
            current = nil
        }
        for piece in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = piece.hasSuffix("\r") ? String(piece.dropLast()) : String(piece)
            if let path = Self.after("*** Add File: ", line) {
                fileDone()
                current = DiffModel(path: path, created: true)
                hunk = DiffModel.Hunk(oldStart: 0, newStart: 1, lines: [])
            } else if let path = Self.after("*** Update File: ", line) {
                fileDone()
                current = DiffModel(path: path, numbered: false)
            } else if let path = Self.after("*** Delete File: ", line) {
                fileDone()
                models.append(DiffModel(path: path, deleted: true))
            } else if let path = Self.after("*** Move to: ", line), var moved = current {
                moved.oldPath = moved.path
                moved.path = path
                current = moved
            } else if line.hasPrefix("*** ") {
                // Begin Patch, End Patch, End of File.
                if line.hasPrefix("*** End Patch") { fileDone() }
            } else if line.hasPrefix("@@") {
                guard current != nil else { continue }
                hunkDone()
                hunk = DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [])
            } else if current != nil {
                if hunk == nil { hunk = DiffModel.Hunk(oldStart: 1, newStart: 1, lines: []) }
                let kind: DiffModel.Line.Kind = line.hasPrefix("+") ? .added : line.hasPrefix("-") ? .removed : .context
                hunk?.lines.append(DiffModel.Line(kind: kind, text: line.isEmpty ? "" : String(line.dropFirst())))
            }
        }
        fileDone()
        return models
    }

    private static func after(_ prefix: String, _ line: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        let rest = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : rest
    }
}

extension CodexStore {
    /// A conversation's file, by the conversation's id: where Codex's list of threads says it is, or else the newest file
    /// in its sessions folder whose name has the id. Each time the conversation goes back to an earlier message it goes
    /// on in a new one (see `id(of:)`).
    static func rollout(of session: String, in root: URL = CodexStore.root) -> URL? {
        guard UUID(uuidString: session) != nil else { return nil }
        if let url = database(in: root) {
            let paths: [String]? = Usage.consult(url) { database in
                guard Histories.columns(of: "threads", in: database).isSuperset(of: ["id", "rollout_path"]) else { return nil }
                return Histories.rows(database, "SELECT rollout_path FROM threads WHERE id = ?1", [session]) { Histories.text($0, 0) }
            }
            if let found = paths?.first.flatMap({ rollout($0, in: root) }), fm.fileExists(atPath: found.path) { return found }
        }
        return files(in: root).values.filter { id(of: $0)?.lowercased() == session.lowercased() }
            .max { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The files of Codex's sessions folder, by the id each one's name ends with.
    static func files(in root: URL = CodexStore.root) -> [String: URL] {
        let sessions = root.appendingPathComponent("sessions", isDirectory: true)
        guard let walk = fm.enumerator(at: sessions, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [:] }
        var files: [String: URL] = [:]
        for case let url as URL in walk where url.pathExtension == "jsonl" {
            let name = url.deletingPathExtension().lastPathComponent
            guard name.hasPrefix("rollout-"), name.count > 36 else { continue }
            files[name.suffix(36).lowercased()] = url
        }
        return files
    }
}
