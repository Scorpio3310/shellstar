import Foundation

// What waits in a chat's composer: the messages queued for a turn's end, which the person can edit, send at once or
// put in another order, and the words not sent yet, which are kept with the chat across a quit.

extension ChatSessionController {
    /// Takes a queued message back into the composer, before what it holds, to be changed and sent again.
    func editQueued(_ id: UUID) {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: index)
        draft = [message.text, draft.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = message.attachments + attachments.filter { file in !message.attachments.contains { $0.path == file.path } }
    }

    /// Puts a queued message at `place` among them.
    func moveQueued(_ id: UUID, to place: Int) {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: index)
        queued.insert(message, at: min(max(place, 0), queued.count))
    }

    /// Sends a queued message now: the turn that runs is stopped, and the message goes as the next one, alone. The
    /// others wait for the end of its turn.
    func sendNow(_ id: UUID) async throws {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: index)
        guard ChatComposerAction.of(status, draft: "") == .stop else {
            do { try await send(message.text, attachments: message.attachments) } catch {
                queued.insert(message, at: 0)
                throw error
            }
            return
        }
        jumping = message
        await stop()
    }

    /// The turn that a Send Now stopped has ended: its message goes, and the rest of the queue waits. False when no
    /// message is waiting to go now.
    func sendJumping() -> Bool {
        guard let message = jumping else { return false }
        jumping = nil
        Task {
            do { try await send(message.text, attachments: message.attachments) } catch {
                queued.insert(message, at: 0)
                unqueue()
            }
        }
        return true
    }
}

/// What a chat's composer held when the app quit: the words not sent yet, the files with them, and the messages that
/// waited for a turn's end. Kept with the chat (`KeptChat.composer`) and put back when it opens again.
struct KeptComposer: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        var path: String
        var image = false
    }
    struct Message: Codable, Equatable, Sendable {
        var text: String
        var files: [File] = []
    }
    var draft: Message
    var queued: [Message] = []

    static let longest = 100_000, most = 20

    /// What the conversation's composer holds, or nil when it holds nothing.
    @MainActor init?(_ conversation: ChatSessionController?) {
        guard let conversation else { return nil }
        let draft = Message(conversation.draft, conversation.attachments)
        let queued = conversation.queued.prefix(Self.most).map { Message($0.text, $0.attachments) }
        guard !draft.empty || !queued.isEmpty else { return nil }
        self.draft = draft
        self.queued = Array(queued)
    }

    /// Whether everything in it is something the app could have written.
    var sound: Bool { queued.count <= Self.most && ([draft] + queued).allSatisfy(\.sound) }

    /// Puts it back in a composer that holds nothing, with the files that are still there.
    @MainActor func restore(into conversation: ChatSessionController) {
        guard conversation.draft.isEmpty, conversation.attachments.isEmpty, conversation.queued.isEmpty else { return }
        conversation.draft = draft.text
        conversation.attachments = draft.attachments
        conversation.queued = queued.filter { !$0.empty }.map { ChatQueuedMessage(text: $0.text, attachments: $0.attachments) }
    }
}

extension KeptComposer.Message {
    init(_ text: String, _ attachments: [ChatAttachment]) {
        self.text = String(text.prefix(KeptComposer.longest))
        files = attachments.prefix(50).map { KeptComposer.File(path: $0.path, image: $0.kind == .image) }
    }
    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty }
    var sound: Bool { text.count <= KeptComposer.longest && files.count <= 50 && files.allSatisfy { $0.path.hasPrefix("/") && $0.path.count < 4096 } }
    /// The files that are still there.
    var attachments: [ChatAttachment] {
        files.filter { FileManager.default.fileExists(atPath: $0.path) }.map { ChatAttachment(path: $0.path, kind: $0.image ? .image : .file) }
    }
}
