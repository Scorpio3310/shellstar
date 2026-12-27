import Foundation

/// What a Mistral Vibe that is gone left at work in a conversation. Vibe goes on with it by itself as soon as a program opens the
/// conversation again: the turn that was open when its program ended, the main conversation's and each subagent's, asks the model
/// again, and a new message waits behind it. For Vibe a chat that was closed, stopped with its subagents or cut off by a power cut
/// is all the same. Over ACP nothing keeps it from that: `session/cancel` comes after the first request to the model, and no
/// subagent hears of it. But Vibe has a second program, `vibe-app-server`, which its own terminal speaks with, and that one ends
/// such turns where they stand (`session/resume` with `interruptLeftTurn`: "nothing is sent, run or asked again"). So the app has
/// it do that before it opens a conversation in which something was left. Seen with Mistral Vibe 3.2.4.
struct VibeLeft: Equatable, Sendable {
    struct Agent: Equatable, Sendable {
        let id: String, task: String
        let began: Date
    }
    /// The subagents that were at work.
    var agents: [Agent] = []

    /// The word that starts Vibe's other program in the place of its agent (see `EngineRecipes` and `stand_in` in the launcher).
    static let words = ["app-server"]
    static let patience = Duration.seconds(20)

    /// What the chat says where Vibe could not be told.
    static let goesOn = "Mistral Vibe may go on with what was at work when this chat ended. The app couldn't tell it not to."
    static let stays = "The agents are stopped. Mistral Vibe would go on with them as soon as it starts, and the app couldn't tell it not to, so it starts again only with your next message."

    // MARK: What was left

    /// What the records say was left in the conversation, or nil where all of it is at rest, as after every turn that came to its
    /// end. Vibe keeps a short listing beside each journal, which says how the session is and which journal, of what length, it
    /// goes by. One that is missing, or is older than its journal, proves nothing: that counts as something left, of which no more
    /// is known. It waits for the disk.
    static func look(_ session: String, in root: URL) -> VibeLeft? {
        guard VibeCrew.named(session) else { return nil }
        // Vibe has no such records of a conversation in which nothing was said, or an older one's. Then there is nothing it goes on with.
        guard let main = Listing(session, in: root) else { return nil }
        var left = VibeLeft(), rest = main.rests
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names.sorted() where name.hasPrefix("child-") {
            guard let child = Listing(name, in: root) else { continue }
            // One of another conversation's.
            if let family = child.family, family != session { continue }
            guard !child.rests else { continue }
            rest = false
            if child.works { left.agents.append(Agent(id: name, task: child.preview, began: child.began ?? Date())) }
        }
        return rest ? nil : left
    }

    /// The listing of one session.
    private struct Listing {
        private(set) var family: String?, preview = "", began: Date?
        private(set) var works = false, rests = false

        /// Nil where the session has no journal.
        init?(_ session: String, in root: URL) {
            guard let journal = VibeCrew.newest(session, in: root) else { return nil }
            guard let data = Self.read(root.path + "/" + session + "/listing-summary.json"),
                  let entry = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["entry"] as? [String: Any],
                  let said = entry["session"] as? [String: Any], said["id"] as? String == session else { return }
            family = said["rootSessionId"] as? String
            preview = (said["preview"] as? String ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            began = (said["createdAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1_000) }
            let status = (said["status"] as? [String: Any])?["type"] as? String, key = entry["key"] as? [String: Any]
            works = status == "running" || status == "blocked"
            rests = ["idle", "failed", "archived"].contains(status) && key?["journal_path"] as? String == "journal/" + journal.name && key?["journal_size"] as? Int == journal.size
        }

        /// A plain file, and a short one: no link is followed, and a pipe keeps nobody waiting.
        private static func read(_ path: String) -> Data? {
            let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { return nil }
            defer { close(file) }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_size < 1 << 20 else { return nil }
            return try? FileHandle(fileDescriptor: file, closeOnDealloc: false).read(upToCount: Int(info.st_size))
        }
    }

    // MARK: Its end

    /// Has Vibe's other program, on `connection`, end what was left in the conversation, and ends the program. False where it
    /// didn't say that it has: the program is not there, is of a Vibe that can't, or didn't answer in time.
    static func end(_ session: String, folder: String, version: String, over connection: AcpEngine.Connection, patience: Duration = patience) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await ask(session, folder: folder, version: version, over: connection) }
            group.addTask { try? await Task.sleep(for: patience); return false }
            let ended = await group.next() ?? false
            group.cancelAll()
            // What it has said it ended is in the records already.
            await connection.stop()
            return ended
        }
    }
    private static func ask(_ session: String, folder: String, version: String, over connection: AcpEngine.Connection) async -> Bool {
        guard (try? await connection.ready()) != nil,
              connection.send(Acp.request(1, "initialize", .object(["clientInfo": .object(["name": .string(AcpEngine.client), "version": .string(version)])]))) else { return false }
        var greeted = false
        for await piece in connection.output {
            switch piece {
            case .line(let data):
                guard let said = try? JSONDecoder().decode(AcpJSON.self, from: data), said["method"] == nil, let id = said["id"]?.int else { continue }
                guard said["error"] == nil, let result = said["result"], result != .null else { return false }
                if greeted { if id == 2 { return true } else { continue } }
                greeted = true
                guard connection.send(Acp.notification("initialized", .object([:]))),
                      connection.send(Acp.request(2, "session/resume", .object(["sessionId": .string(session), "interruptLeftTurn": .bool(true), "historyLimit": .number(1),
                                                                                "agentConfig": .object(["cwd": .string(folder)])]))) else { return false }
            // Only the answer with the conversation's last words can be this long. A refusal isn't.
            case .overlong: if greeted { return true }
            case .errorLine: break
            case .ended: return false
            }
        }
        return false
    }
}
