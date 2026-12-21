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

    /// Sends a queued message now. While a turn runs it goes into that turn where the harness takes one mid-turn
    /// (`ChatEngine.steer`: Codex's `turn/steer`, Claude Code's own queue); elsewhere the turn is stopped, and the
    /// message goes as the next one, alone. The others wait for the end of the turn.
    func sendNow(_ id: UUID) async throws {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: index)
        sends += 1
        guard ChatComposerAction.of(status, draft: "") == .stop else {
            do { try await send(message.text, attachments: message.attachments) } catch {
                queued.insert(message, at: 0)
                throw error
            }
            return
        }
        if let engine = runningEngine {
            do {
                if try await engine.steer(ChatUserMessage(text: message.text, attachments: Self.seen(message.attachments, by: sight))) {
                    return
                }
            } catch {
                queued.insert(message, at: 0)
                throw error
            }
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
    /// A file, a picture, or an element of the browser's page the person pointed at (its picture's path, or none).
    struct File: Codable, Equatable, Sendable {
        var path: String
        var image = false
        var name: String? = nil
        var element: Element? = nil
    }
    struct Element: Codable, Equatable, Sendable {
        var line: String
        var label: String
        var host: String
        var ref: String? = nil
        var selector: String? = nil
        var page = ""
    }
    struct Message: Codable, Equatable, Sendable {
        var text: String
        var files: [File] = []
    }
    var draft: Message
    var queued: [Message] = []
    /// The parts of the chat's changes taken back in the Review sheet, by `ChatRevert.key`, and the files the next
    /// message tells the harness of (`ChatSessionController.reverted`, `untold`). Nil in a chat kept before there were.
    var reverted: [String]? = nil
    var untold: [String]? = nil

    static let longest = 100_000, most = 20
    /// The most bytes of words a composer keeps in all, so that the kept list stays small (`Store.chatsWritten`): the
    /// draft's first, cut where the budget ends, then each queued message that fits whole, in their order. A queued
    /// message is sent as it was written or not kept at all.
    static let budget = 256 << 10
    /// The most parts and files kept of what was taken back.
    static let mostReverted = 2_000

    /// What the conversation's composer holds, or nil when it holds nothing.
    @MainActor init?(_ conversation: ChatSessionController?) {
        guard let conversation else { return nil }
        let draft = Message(Self.prefix(conversation.draft, bytes: Self.budget), conversation.attachments)
        var room = Self.budget - draft.text.utf8.count, queued: [Message] = []
        for message in conversation.queued.prefix(Self.most) {
            let kept = Message(message.text, message.attachments)
            guard kept.text.utf8.count <= room else { continue }
            room -= kept.text.utf8.count
            queued.append(kept)
        }
        let reverted = conversation.reverted.sorted().prefix(Self.mostReverted), untold = conversation.untold.prefix(Self.mostReverted)
        guard !draft.empty || !queued.isEmpty || !reverted.isEmpty || !untold.isEmpty else { return nil }
        self.draft = draft
        self.queued = queued
        self.reverted = reverted.isEmpty ? nil : Array(reverted)
        self.untold = untold.isEmpty ? nil : Array(untold)
    }

    /// The text's first characters, in no more than `bytes` bytes of UTF-8.
    static func prefix(_ text: String, bytes: Int) -> String {
        let text = String(text.prefix(longest))
        guard text.utf8.count > bytes else { return text }
        var end = text.startIndex, used = 0
        for index in text.indices {
            let next = text.index(after: index)
            used += text.utf8.distance(from: index, to: next)
            if used > bytes { break }
            end = next
        }
        return String(text[..<end])
    }

    /// Whether everything in it is something the app could have written.
    var sound: Bool {
        queued.count <= Self.most && ([draft] + queued).allSatisfy(\.sound)
            && [reverted ?? [], untold ?? []].allSatisfy { $0.count <= Self.mostReverted && $0.allSatisfy { $0.count < 4096 } }
    }

    /// Puts it back in a composer that holds nothing, with the files that are still there.
    @MainActor func restore(into conversation: ChatSessionController) {
        // What was taken back stays taken back, and the harness is still to be told.
        conversation.reverted.formUnion(reverted ?? [])
        for path in untold ?? [] where !conversation.untold.contains(path) { conversation.untold.append(path) }
        guard conversation.draft.isEmpty, conversation.attachments.isEmpty, conversation.queued.isEmpty else { return }
        conversation.draft = draft.text
        conversation.attachments = draft.attachments
        conversation.queued = queued.filter { !$0.empty }.map { ChatQueuedMessage(text: $0.text, attachments: $0.attachments) }
    }
}

extension KeptComposer.File {
    /// Whether it is a file or element the app could have written.
    var sound: Bool {
        (path.hasPrefix("/") || path.isEmpty && element != nil) && path.count < 4096
            && (name?.count ?? 0) < 1024 && (element.map { $0.line.count < 4096 } ?? true)
    }
}

extension KeptComposer.Message {
    init(_ text: String, _ attachments: [ChatAttachment]) {
        self.text = String(text.prefix(KeptComposer.longest))
        files = attachments.prefix(50).map { file in
            KeptComposer.File(path: file.path, image: file.kind == .image, name: file.name, element: file.element.map {
                KeptComposer.Element(line: $0.line, label: $0.label, host: $0.host, ref: $0.ref, selector: $0.selector, page: $0.page)
            })
        }.filter(\.sound)
    }
    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty }
    var sound: Bool {
        text.count <= KeptComposer.longest && files.count <= 50 && files.allSatisfy(\.sound)
    }
    /// The files that are still there, and the elements pointed at (without their pictures when those are gone).
    var attachments: [ChatAttachment] {
        files.compactMap { file in
            let there = !file.path.isEmpty && FileManager.default.fileExists(atPath: file.path)
            if let element = file.element {
                return ChatAttachment(path: there ? file.path : "", kind: .element, name: file.name, element: ChatElement(
                    line: element.line, label: element.label, host: element.host, ref: element.ref, selector: element.selector,
                    page: element.page))
            }
            return there ? ChatAttachment(path: file.path, kind: file.image ? .image : .file, name: file.name) : nil
        }
    }
}
