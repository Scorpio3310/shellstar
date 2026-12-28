import Foundation

/// Why a chat stopped by itself, in words for its row and a notification. A chat that the person ends
/// (Close, End Chat, Quit, Ctrl+C in its terminal) is not one of these: the app ends those by taking the
/// terminal down first, so their end never reaches `OpenChat.processTerminated`, and the keyboard's own
/// signals are told apart by the status the launcher script ends with.
enum ChatStop {
    /// Ctrl+C and Ctrl+\ typed in the chat. The launcher script ends with 128 and the number of the signal
    /// that ended the harness, and only the terminal's keyboard sends these two to it.
    static let typed: Set<Int32> = [128 + SIGINT, 128 + SIGQUIT]
    /// Signals that a program gets when it fails by itself, rather than being told to go.
    private static let crashes: Set<Int32> = [SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGBUS, SIGSEGV]

    /// What to tell the person about a run that has ended. Nil when nothing went wrong: the status 0, or
    /// a key the person pressed. `failure` is why nothing could be started, when nothing could.
    static func call(code: Int32?, failure: String = "", harness: String, update: Bool = false) -> ChatCall? {
        if !failure.isEmpty {
            // A Chat view's program that could not start for want of a sign-in says so, with its words under it.
            if ChatProblem.signsIn(failure) { return ChatCall.signIn(failure).said(of: harness) }
            return ChatCall(headline: failure, stopped: true)
        }
        if let code, code == 0 || typed.contains(code) { return nil }
        let what = update ? "The \(harness) update" : harness
        let headline = switch code {
        // The launcher script started nothing, and says why in the terminal.
        case OpenChat.unstarted? where !update: "\(harness) could not be started"
        // The shell found nothing to run, or was not allowed to run it.
        case let code? where [126, 127].contains(code): "\(what) could not be started (code \(code))"
        case let code? where code > 128 && code < 160:
            crashes.contains(code - 128) ? "\(what) crashed (\(name(code - 128)))" : "\(what) stopped (\(name(code - 128)))"
        case let code?: "\(what) stopped (exit code \(code))"
        // The launcher script itself was ended, so its status says nothing about the harness.
        case nil: "\(what) stopped (ended by a signal)"
        }
        return ChatCall(headline: headline, stopped: true)
    }
    /// How a Chat view's program ended in an error, in the same words as a terminal's run: "Codex stopped (exit code
    /// 1).", "Pi crashed (SIGSEGV).". `status` is a shell's: 128 and a signal's number for a program a signal ended.
    static func ended(_ status: Int32, harness: String) -> String {
        (call(code: status, harness: harness)?.headline ?? "\(harness) stopped") + "."
    }

    /// A signal's name as `kill -l` gives it, which is what people search for.
    static func name(_ signal: Int32) -> String {
        let names: [Int32: String] = [SIGHUP: "SIGHUP", SIGINT: "SIGINT", SIGQUIT: "SIGQUIT", SIGILL: "SIGILL", SIGTRAP: "SIGTRAP",
                                      SIGABRT: "SIGABRT", SIGFPE: "SIGFPE", SIGKILL: "SIGKILL", SIGBUS: "SIGBUS", SIGSEGV: "SIGSEGV",
                                      SIGPIPE: "SIGPIPE", SIGALRM: "SIGALRM", SIGTERM: "SIGTERM", SIGXCPU: "SIGXCPU", SIGUSR1: "SIGUSR1",
                                      SIGUSR2: "SIGUSR2"]
        return names[signal] ?? "signal \(signal)"
    }
}

/// How Claude Code's newest turn ended, as far as its transcript says.
enum TurnEnd: Equatable, Sendable {
    /// With a reply.
    case replied
    /// In an error of the model's server, said in a short line.
    case failed(String)
    /// The transcript says nothing yet: its newest record is the prompt, or it cannot be found or read.
    case unknown
}

/// Whether Claude Code's newest turn ended in an error of the model's server, and which, from the conversation's
/// own transcript. A turn that oMLX refused (its memory guard, a server error) or that lost its connection, as when
/// the Mac slept, ends with a record that Claude Code writes in place of a reply, and Claude Code then reports that
/// it is done, like any turn.
///
/// Of a transcript only the newest record of the conversation is looked at, and of that only an error's type and
/// message. Nothing else of what was said is read, kept or written anywhere, and nothing goes to a log.
enum TurnError {
    /// How far from the end the newest record is looked for, and how many records after it (titles, notes,
    /// snapshots) are passed over on the way.
    private static let window = 4 << 20
    private static let records = 64
    /// How long a reason may be: a line in a notification and in a row.
    static let limit = 120
    /// The app's own words for the errors it knows. Anything else is the server's own line.
    static let memoryAborted = "The Mac ran short of memory while the model read the prompt"
    static let memoryExceeded = "The prompt is too long for this Mac's memory"
    static let connection = "The connection to the model server failed"
    static let timedOut = "The model server did not answer in time"

    /// What a stop's reason says went wrong, for what is offered under it.
    enum Cause: Equatable {
        /// oMLX's memory guard refused the prompt: less memory in use, or a shorter conversation, can help.
        case memory
        /// The request got no answer: the server is not running, or the Mac slept.
        case connection
        /// Another error of the server, or one that did not say which.
        case server
    }
    static func cause(of reason: String) -> Cause {
        switch reason {
        case memoryAborted, memoryExceeded: .memory
        case connection: .connection
        default: reason.hasSuffix(unanswered) ? .connection : .server
        }
    }
    private static let unanswered = " did not answer", server = "The model server"

    /// The reason with the chat's engine by its name, as the chat's card, its row, its bar and its notification all say
    /// it: "oMLX did not answer", "Ollama had an error (502)". The server's own words, and the memory's, stay as they are.
    static func named(_ reason: String, engine: String?) -> String {
        guard let engine, !engine.isEmpty else { return reason }
        if reason == connection { return engine + unanswered }
        return reason.hasPrefix(server + " ") ? engine + reason.dropFirst(server.count) : reason
    }

    /// How the newest turn of a chat's conversation ended. A running chat's conversation is the one Claude Code lists
    /// for the chat's processes, else the one last known to run in it, `session`, in its folder.
    static func end(of leader: ProcessEntry?, folder: String, session: String?,
                    registry: URL = LiveSession.registry, root: URL = Sessions.root) -> TurnEnd {
        if let leader {
            let table = ProcessTree.table()
            if table.contains(leader), let entry = LiveSession.entry(for: ProcessTree.members(of: leader.pid, in: table), in: registry) {
                return LiveSession.transcript(entry, in: root).map(end(in:)) ?? .unknown
            }
        }
        guard let session, UUID(uuidString: session) != nil, folder.hasPrefix("/") else { return .unknown }
        return LiveSession.transcript(LiveSession.Entry(id: session, folder: folder), in: root).map(end(in:)) ?? .unknown
    }

    /// How the newest turn in a transcript ended, from the newest record of the conversation.
    static func end(in url: URL) -> TurnEnd {
        // A regular file only: a pipe or a device in its place would keep the read waiting.
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return .unknown }
        let floor = max(data.startIndex, data.endIndex - window)
        let assistant = Data(#""type":"assistant""#.utf8), user = Data(#""type":"user""#.utf8)
        var end = data.endIndex, looked = 0
        while end > floor, looked < records {
            let start = data[floor ..< end].lastIndex(of: 0x0A).map { $0 + 1 } ?? floor
            let line = data[start ..< end]
            end = max(floor, start - 1)
            guard !line.isEmpty, start > floor || floor == data.startIndex else { continue }
            looked += 1
            // Most records at the end are not part of the conversation: titles, the last prompt, file snapshots.
            // Only a line that can be a reply or a prompt is read.
            guard line.range(of: assistant) != nil || line.range(of: user) != nil,
                  let record = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            let type = record["type"] as? String
            // Helpers' turns and notes that Claude Code adds by itself are not the conversation's own.
            guard type == "assistant" || type == "user", record["isSidechain"] as? Bool != true, record["isMeta"] as? Bool != true,
                  // One that is only written down, and which no reply comes to: that an agent went with the program.
                  record["queueTranscriptOnly"] as? Bool != true
                else { continue }
            // A prompt or a tool's result: the reply to it is still to come.
            guard type == "assistant" else { return .unknown }
            return reason(of: record).map(TurnEnd.failed) ?? .replied
        }
        return .unknown
    }

    /// Why a record says the turn stopped. Nil for any record that is not an error of the model's server.
    static func reason(of record: [String: Any]) -> String? {
        guard record["type"] as? String == "assistant" else { return nil }
        let message = record["message"] as? [String: Any]
        let text = first(message?["content"])
        // Claude Code marks such a record. One from before it did has a model of its own making and the words it starts with.
        let marked = record["isApiErrorMessage"] as? Bool == true
            || message?["model"] as? String == "<synthetic>" && text?.hasPrefix("API Error") == true
        guard marked else { return nil }
        let status = (record["apiErrorStatus"] as? NSNumber)?.intValue
        return describe(text ?? "", status: status) ?? "The model server answered with an error"
    }
    /// The first text of a message: the whole of it when it is one string, else its first text part.
    private static func first(_ content: Any?) -> String? {
        if let text = content as? String { return text }
        return (content as? [[String: Any]])?.lazy.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.first
    }

    /// An error's words, short and plain. Claude Code writes them as `API Error: <status> <the server's body>`, and
    /// the body is JSON when the server sent it. What oMLX's memory guard and a lost connection say is put in words
    /// of the app's; anything else is the server's own first line.
    static func describe(_ said: String, status known: Int? = nil) -> String? {
        let raw = String(said.prefix(16_384)).trimmingCharacters(in: .whitespacesAndNewlines)
        var rest = Substring(raw), status = known
        if rest.hasPrefix("API Error") {
            rest = rest.dropFirst("API Error".count).drop { $0 == ":" || $0 == " " }
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            if digits.count == 3, let code = Int(digits) {
                status = status ?? code
                rest = rest.dropFirst(3).drop { $0 == " " }
            }
        }
        var message = String(rest), code = ""
        if rest.hasPrefix("{"), let object = try? JSONSerialization.jsonObject(with: Data(rest.utf8)) as? [String: Any] {
            let error = object["error"] as? [String: Any] ?? object
            message = error["message"] as? String ?? object["detail"] as? String ?? ""
            code = error["omlx_code"] as? String ?? error["code"] as? String ?? object["omlx_code"] as? String ?? ""
        }
        // oMLX names its memory guard's refusals in a code of their own, and says so in its words. Either is enough,
        // also when the body was cut short and does not read as JSON.
        let all = (raw + " " + code).lowercased()
        if all.contains("prefill_memory_aborted") || all.contains("memory guard aborted") {
            return memoryAborted
        }
        if all.contains("prefill_memory_exceeded") || all.contains("prefill memory guard") {
            return memoryExceeded
        }
        let line = TerminalText.plain(message.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", limit: limit)
        // What Claude Code writes when the request got no answer at all: the server is not running, or the connection
        // went while the Mac slept.
        // One that goes in the middle of a reply: llama-server says so as it ends, and Node.js says "terminated" for it.
        if line.lowercased().hasPrefix("connection error") || ["terminated", "socket hang up", "server is shutting down"].contains(line.lowercased())
            || ["econnrefused", "econnreset", "other side closed", "connection refused", "model's server did not answer",
                // The app's own way to the engine, for a chat with Block Internet, while that is away.
                "does not answer at ", "closed the connection without an answer"].contains(where: all.contains) {
            return connection
        }
        if line.lowercased().hasPrefix("request timed out") { return timedOut }
        guard !line.isEmpty else {
            return status.map { $0 >= 500 ? "The model server had an error (\($0))" : "The model server refused the request (\($0))" }
        }
        // A server error is told by its status as well. A refusal's words say enough.
        if let status, status >= 500, !line.contains(String(status)) { return TerminalText.plain(line + " (\(status))", limit: limit + 6) }
        return line
    }
}
