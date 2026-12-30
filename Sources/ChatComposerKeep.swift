import Foundation

// What waits in a chat's composer: the messages queued for a turn's end, which the person can edit, send at once or
// put in another order, and the words not sent yet, which are kept with the chat across a quit.

extension ChatSessionController {
    /// What of the composer is to be kept when the conversation is left: what it holds. While an earlier message is
    /// written again that is a message of the conversation, so it is what the composer held before, and after that the
    /// new words, if they are any.
    var unsent: (text: String, files: [ChatAttachment]) {
        // Words in a field that is open on a line are the draft's too: a quit keeps them.
        let attachments = noted
        guard let edit = editing else { return (draft, attachments) }
        let was = ChatUndo.parted(edit.text), changed = draft != was.text || attachments.compactMap(\.note).map(\.words) != was.onLines.map(\.words)
        return ([edit.held, changed ? draft : ""].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                edit.heldFiles + (changed ? attachments.filter { file in !edit.heldFiles.contains { $0.id == file.id } } : []))
    }

    /// What waited as the app went may have reached the model by then: the harness had it, or the turn ended meanwhile. The conversation's
    /// records tell, and what stands in them isn't offered again. One that the harness had says so where nothing tells what became of it.
    /// `read`: the turns are those of the records.
    func sift(read: Bool) {
        guard queued.contains(where: { $0.left != nil }) else { return }
        let turns = turns, began = turns.map { $0.began ?? seen[$0.id] }
        func times(_ words: String, _ turns: ArraySlice<ChatTurn>) -> Int { ChatMidway.times(words, in: turns) }
        var found: [String: Int] = [:]
        queued.removeAll { message in
            guard let left = message.left else { return false }
            if let among = left.among, among > 0, !began.contains(where: { $0 != nil }) { return times(message.asked, turns[...]) >= among }
            // One for the turn that ran stands in that, which had begun before it was written, and another in one that began later.
            let first = left.step ? began.lastIndex { $0.map { $0 <= left.written.addingTimeInterval(1) } ?? false } ?? began.firstIndex { $0 != nil }
                : began.firstIndex { $0.map { $0 >= left.written.addingTimeInterval(-1) } ?? false }
            guard let first else { return false }
            let words = message.asked, count = times(words, turns[first...]) - (left.step ? left.said : 0) - found[words, default: 0]
            guard count > 0 else { return false }
            found[words, default: 0] += 1
            return true
        }
        for place in queued.indices {
            guard let left = queued[place].left else { continue }
            // Records without times can't tell this one from the same words before it.
            let undated = !began.contains { $0 != nil } && times(queued[place].asked, turns.suffix(1)) > 0
            queued[place].doubted = undated || !read && left.given
        }
    }

    /// Takes a queued message back into the composer, before what it holds, to be changed and sent again.
    func editQueued(_ id: UUID) {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: index)
        if message.returned { checker?.withdrawn() }
        draft = [ChatMidway.plain(message.text), draft.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = message.attachments + attachments.filter { file in !message.attachments.contains { $0.id == file.id } }
    }

    /// Puts a queued message at `place` among them.
    func moveQueued(_ id: UUID, to place: Int) {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let message = queued.remove(at: index)
        queued.insert(message, at: min(max(place, 0), queued.count))
    }

    /// Sends a queued message now. While a turn runs it goes into that turn where the harness takes one mid-turn
    /// (`ChatEngine.steer`: Codex's `turn/steer`, Claude Code's own queue); elsewhere the turn is stopped, and the
    /// message goes as the next one, alone. The others wait for the end of the turn. One that waits for the engine no
    /// longer does. While a card waits for the person the message answers it, as Return in the composer does: put into the
    /// turn, it would wait behind the card, and nothing would happen. A command is never such an answer, nor words for the
    /// model: the turn is stopped for it.
    func sendNow(_ id: UUID) async throws {
        guard let index = queued.firstIndex(where: { $0.id == id }) else { return }
        let waits = held != nil
        let message = queued.remove(at: index), own = command(in: message)
        sends += 1
        guard ChatComposerAction.of(status, draft: "") == .stop, own.map({ self.waits($0.command) }) ?? true else {
            // Now, whoever has the engine: the person sees for whom it waits.
            if waits { line?.pass() }
            do { try await carryOut(message) } catch {
                // One that stands in the conversation, over a card that says why, is there already.
                if way?.failed == nil || way?.one.text != message.text { queued.insert(message, at: 0) }
                throw error
            }
            return
        }
        if own == nil, let engine = runningEngine {
            between = message
            defer { between = nil }
            do {
                // What the project's check sends back is no answer of the person's.
                if !message.returned, try await reply(message) { return }
                let one = await outgoing(message.text, message.attachments)
                if try await engine.steer(ChatUserMessage(text: one.text, attachments: Self.seen(try await brought(one.files), by: sight))) {
                    wrote(message.text)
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

    /// Sends a message of the app's own that the person asked for with a button, before what waits: into the turn that runs, to be read
    /// after its step, or as Send Now does. Only what the harness has and keeps is read before it, and stands over it. The composer keeps what it holds. One that could not be sent waits over the composer, where
    /// the person sees it.
    func sendAtOnce(_ text: String) async {
        var message = ChatQueuedMessage(text: text)
        if adds {
            // Nobody is about to change it.
            (message.when, message.written) = (.step, .now - Self.graceful)
            queued.insert(message, at: 0)
            return await place(message.id, at: 0)
        }
        queued.insert(message, at: 0)
        do { try await sendNow(message.id) } catch { note("The question could not be sent now, and waits for the end of the turn.") }
    }

    /// The turn that a Send Now stopped has ended: its message goes, and the rest of the queue waits. False when no
    /// message is waiting to go now.
    func sendJumping() -> Bool {
        guard let message = jumping else { return false }
        jumping = nil
        line?.pass()
        booked = true
        Task {
            booked = false
            do { try await carryOut(message) } catch {
                queued.insert(message, at: 0)
                unqueue()
            }
        }
        return true
    }
}

/// What a chat's composer held when the app quit: the words not sent yet, the files with them, and the messages that
/// waited for a turn's end. Kept with the chat (`KeptChat.composer`) and put back when it opens again. The words also of
/// a question's card that waited.
struct KeptComposer: Codable, Equatable, Sendable {
    /// A file, a picture, or an element of the browser's page the person pointed at (its picture's path, or none).
    struct File: Codable, Equatable, Sendable {
        var path: String
        var image = false
        var name: String? = nil
        var element: Element? = nil
        /// A copy of a project's file for a task of Run Later, for when its worktree has none (`ChatCopies.keep`).
        var copy: String? = nil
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
        /// Of one that waited. Nil in a chat kept before there was any.
        var left: Left? = nil

        /// What the next start needs to find it in the conversation's records, should the model have had it by then
        /// (`ChatSessionController.sift`).
        struct Left: Codable, Equatable, Sendable {
            var written: Date
            /// It was to be read in the turn that ran.
            var step: Bool
            /// The harness had it, or was about to.
            var given: Bool
            /// How often the turn that ran had the same words already.
            var said = 0
            /// How often the whole conversation has them once this one is in it. An agent that says its turns again gives them no times: where it
            /// has said them that often, this one is among them. Nil in a chat kept before there was any.
            var among: Int? = nil
        }
        /// The notes on lines in Review. A list of their own, which an app from before there were any reads past.
        var notes: [ChatLineNote]? = nil
        /// Why its harness did not start for it: it stands in the conversation with that (ChatWay.swift). Nil for every other.
        var failed: String? = nil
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

    /// What the conversation's composer holds, or nil when it holds nothing. `sent`: with the message that the harness has and hasn't said a word to.
    @MainActor init?(_ conversation: ChatSessionController?, sent whole: Bool = true) {
        guard let conversation else { return nil }
        // A question that waits ends with the app: what the person wrote on its card goes on in the composer.
        let held = conversation.unsent, text = ([held.text] + conversation.answerWords).filter { !$0.isEmpty }.joined(separator: "\n\n")
        var draft = Message(Self.prefix(text, bytes: Self.budget), held.files), room = Self.budget - draft.text.utf8.count, queued: [Message] = []
        // A failure that the project's check was to send back goes with the check, which a quit ends, and with it whatever else was the
        // app's own: nobody is told to go on after a quit.
        var waiting = conversation.queued.filter { !$0.own }
        // What the model has read in the turn that runs is in the records, unless its harness never wrote it down.
        waiting.insert(contentsOf: conversation.readNow.values.filter { !$0.own }.sorted { $0.at < $1.at }.map { read in
            var read = read
            read.left = Message.Left(written: read.at, step: true, given: true, said: max(0, ChatMidway.times(read.asked, in: conversation.transcript.turns.suffix(1)) - 1))
            return read
        }, at: 0)
        // Nor is one on its way out of the field or the queue. The harness may have it in that moment.
        if var next = conversation.between, !next.own {
            (next.when, next.given) = (.step, "")
            waiting.insert(next, at: 0)
        }
        // One that is on its way as the next message is neither in the queue nor in the records yet.
        if let next = conversation.jumping, !next.own { waiting.insert(next, at: 0) }
        if let sent = conversation.underway, !AwayWords.isOne(sent.text) {
            // Its notes are in its words by now, or still beside them.
            let own = ChatLineNote.parted(sent.text)
            var sent = ChatQueuedMessage(text: own.text, attachments: sent.attachments + own.notes.map { ChatAttachment($0) })
            // One that it hasn't been given yet has surely not been read.
            sent.left = Message.Left(written: conversation.underwayAt, step: false, given: conversation.way?.handed ?? true,
                                     among: ChatMidway.times(sent.asked, in: conversation.turns[...]) + 1)
            waiting.insert(sent, at: 0)
        } else if whole, let asked = conversation.wordless {
            // The harness has it, and nothing came of it yet: whether it wrote it down its records tell as the chat comes back (`sift`).
            var sent = ChatQueuedMessage(text: asked.text, attachments: asked.attachments)
            sent.left = Message.Left(written: conversation.underwayAt, step: false, given: true, among: ChatMidway.times(sent.asked, in: conversation.turns[...]))
            waiting.insert(sent, at: 0)
        }
        draft.fit(&room, others: waiting.prefix(Self.most).reduce(0) { $0 + $1.text.utf8.count + $1.attachments.compactMap(\.note).reduce(0) { $0 + $1.short.size } })
        for message in waiting.prefix(Self.most) {
            var kept = Message(message.text, message.attachments)
            kept.left = message.left ?? .init(message, in: conversation.transcript.turns.suffix(1))
            if message.id == conversation.way?.one.id { kept.failed = conversation.way?.why.map { String($0.prefix(ChatWay.longest)) } }
            guard kept.text.utf8.count + (kept.notes ?? []).reduce(0, { $0 + $1.short.size }) <= room else { continue }
            room -= kept.text.utf8.count
            kept.fit(&room)
            queued.append(kept)
        }
        let reverted = conversation.reverted.sorted().prefix(Self.mostReverted), untold = conversation.untold.prefix(Self.mostReverted)
        guard !draft.empty || !queued.isEmpty || !reverted.isEmpty || !untold.isEmpty else { return nil }
        self.draft = draft
        self.queued = queued
        self.reverted = reverted.isEmpty ? nil : Array(reverted)
        self.untold = untold.isEmpty ? nil : Array(untold)
    }

    /// Whether all its files are there: `restore` brings back only those.
    var whole: Bool { ([draft] + queued).allSatisfy { $0.files.allSatisfy { $0.path.isEmpty || fm.fileExists(atPath: $0.path) } } }

    /// For the terminal, where the harness starts anew: what stood over a card waits for its Send once the chat is back.
    var forTerminal: KeptComposer? {
        guard var words else { return nil }
        for place in words.queued.indices { words.queued[place].failed = nil }
        return words
    }
    /// What the person wrote and added, without what they took back in the Review sheet, which belongs to a conversation
    /// (`ChatLeft`). Nil when there is nothing.
    var words: KeptComposer? {
        guard !draft.empty || !queued.isEmpty else { return nil }
        var words = self
        words.reverted = nil
        words.untold = nil
        return words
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

    /// Without what the app could not have written, and only that: a note, a file or a message that isn't sound takes nothing of the rest
    /// with it. Words that are too long are cut, as the draft's are.
    var mended: KeptComposer {
        var whole = self
        whole.draft = draft.mended
        whole.queued = Array(queued.map(\.mended).filter { !$0.empty }.prefix(Self.most))
        func paths(_ all: [String]?) -> [String]? { all.map { Array($0.filter { $0.count < 4096 }.prefix(Self.mostReverted)) } }
        (whole.reverted, whole.untold) = (paths(reverted), paths(untold))
        return whole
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
        conversation.queued = queued.filter { !$0.empty }.map { ChatQueuedMessage(text: $0.text, attachments: $0.attachments, kept: true, left: $0.left, doubted: $0.left?.given == true) }
        // The one whose harness did not start stands in the conversation again, with why, and is not sent by itself.
        if let place = queued.filter({ !$0.empty }).firstIndex(where: { $0.failed != nil }), conversation.queued.indices.contains(place) {
            let one = conversation.queued[place]
            conversation.stand(one, fresh: true, sent: one.left?.written ?? Date(), failed: queued.filter { !$0.empty }[place].failed)
        }
        // The records may have been read before.
        if conversation.loaded { conversation.sift(read: !conversation.unread) }
    }
}

/// One of a list as it is read, nil where it isn't what the app writes: the others are read all the same.
struct KeptPart<Part: Decodable>: Decodable {
    var part: Part?
    init(from decoder: any Decoder) throws { part = try? Part(from: decoder) }
}
extension KeyedDecodingContainer {
    fileprivate func parts<Part: Decodable>(_ key: Key) -> [Part] { ((try? decode([KeptPart<Part>].self, forKey: key)) ?? []).compactMap(\.part) }
}
/// Read part by part: a chat is not lost for its composer, nor the composer for one thing in it, whichever version wrote them.
extension KeptComposer {
    init(from decoder: any Decoder) throws {
        draft = Message(text: "")
        guard let all = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        if let draft = try? all.decode(Message.self, forKey: .draft) { self.draft = draft }
        queued = all.parts(.queued)
        reverted = try? all.decode([String].self, forKey: .reverted)
        untold = try? all.decode([String].self, forKey: .untold)
    }
}
extension KeptComposer.Message {
    init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self), own: [ChatLineNote] = all.parts(.notes)
        self.init(text: (try? all.decode(String.self, forKey: .text)) ?? "", files: all.parts(.files), left: try? all.decode(Left.self, forKey: .left), notes: own.isEmpty ? nil : own,
                  failed: try? all.decode(String.self, forKey: .failed))
    }
}

extension KeptComposer.File {
    /// Whether it is a file or element the app could have written.
    var sound: Bool {
        (path.hasPrefix("/") || path.isEmpty && element != nil) && path.count < 4096
            && (name?.count ?? 0) < 1024 && (element.map { $0.line.count < 4096 } ?? true)
    }
}

extension KeptComposer.Message.Left {
    /// Of a message that waits, beside the turn that ran.
    init(_ message: ChatQueuedMessage, in turn: ArraySlice<ChatTurn>) {
        self.init(written: message.at, step: message.when == .step, given: message.given != nil || message.why != nil || message.doubted, said: ChatMidway.times(message.asked, in: turn))
    }
}

extension KeptComposer.Message {
    init(_ text: String, _ attachments: [ChatAttachment]) {
        self.text = String(text.prefix(KeptComposer.longest))
        // One more than a message takes: the words in a field that is open.
        let own = attachments.compactMap(\.note).prefix(ChatLineNote.most + 1).map { ChatLineNote.lacks("whole") ? $0 : $0.mended }
        notes = own.isEmpty ? nil : own
        files = attachments.filter { $0.kind != .note }.prefix(50).map { file in
            KeptComposer.File(path: file.path, image: file.kind == .image, name: file.name, element: file.element.map {
                KeptComposer.Element(line: $0.line, label: $0.label, host: $0.host, ref: $0.ref, selector: $0.selector, page: $0.page)
            })
        }.filter(\.sound)
    }
    var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && files.isEmpty && (notes ?? []).isEmpty }
    var sound: Bool {
        (failed?.count ?? 0) <= ChatWay.longest && text.count <= KeptComposer.longest && files.count <= 50 && files.allSatisfy(\.sound) && (left?.said ?? 0) >= 0 && (notes ?? []).count <= ChatLineNote.most + 1 && (notes ?? []).allSatisfy(\.sound)
    }
    var mended: Self {
        var whole = self
        whole.text = String(text.prefix(KeptComposer.longest))
        whole.files = Array(files.filter(\.sound).prefix(50))
        whole.failed = failed.map { String($0.prefix(ChatWay.longest)) }
        let own = (notes ?? []).map(\.mended).filter(\.sound).prefix(ChatLineNote.most + 1)
        whole.notes = own.isEmpty ? nil : Array(own)
        if let left, left.said < 0 { whole.left?.said = 0 }
        return whole
    }
    /// The notes in the room that is left: each whole, or without the lines that only find its place again where those are too much, and the
    /// last with as many of its words as there is room for. `others`: what the messages that wait take, which stay.
    fileprivate mutating func fit(_ room: inout Int, others: Int = 0) {
        guard let all = notes else { return }
        var kept: [ChatLineNote] = []
        for note in all {
            guard let one = [note, note.short].first(where: { $0.size <= room }) ?? note.short.cut(to: max(room - others, room / 2)) else { continue }
            room -= one.size
            kept.append(one)
        }
        notes = kept.isEmpty ? nil : kept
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
        } + (notes ?? []).map { ChatAttachment($0) }
    }
}

/// What the column showed of a turn that ended other than whole, which the harness's records may not keep: a reply the
/// person stopped part way (Codex and Copilot write down only the whole one), how it ended, with an error's words (Qwen
/// keeps no error), and when. Kept with a chat in the Chat view (`KeptChat.turns`), the last few such turns, and put
/// over the turns the records or the harness say when it opens again (`ChatSessionController.marks`), as a title is
/// kept with the chat. The turn is found again by the person's message that began it.
struct KeptTurn: Codable, Equatable, Sendable {
    /// The person's message, as the records have it.
    var prompt: String
    /// The reply as far as it came, for a turn the person stopped.
    var reply: String?
    /// How it ended: "cancelled", "maxTokens", "refusal" or "error".
    var stop: String
    /// The error's words, where it gave any.
    var error: String?
    var began: Date?
    var ended: Date?
    /// The calls that never ran, as the question about them was still open when their turn ended, or is now that the app goes. A record
    /// has such a call as one that ran, or that the person said no to.
    var unrun: [Call]? = nil
    struct Call: Codable, Equatable, Sendable {
        var id: String
        var kind: String
        var title: String
    }

    /// No more turns of a chat than this are kept, the newest.
    static let most = 6
    /// The longest message a kept turn is found by, and the most of a reply and of an error kept.
    static let longestPrompt = 2000
    static let longestReply = 8000
    static let longestError = 2000
    /// The most calls of a turn kept, and the longest name and title of one.
    static let mostCalls = 20
    static let longestCall = 500

    /// The turns of `turns` that ended other than whole, the newest `most`, with the times the app saw (`seen`, `took`)
    /// where the turn has none of its own. One begun by a longer message than `longestPrompt` is not kept.
    static func of(_ turns: [ChatTurn], seen: [String: Date] = [:], took: [String: TimeInterval] = [:]) -> [KeptTurn] {
        let kept = turns.compactMap { turn -> KeptTurn? in
            let unrun = Self.unrun(turn)
            guard let stop = turn.stop ?? (unrun == nil ? nil : .cancelled), stop != .endTurn,
                  let asked = turn.items.first(where: { if $0.parent == nil, case .user = $0.content { true } else { false } }),
                  case .user(let message) = asked.content else { return nil }
            let prompt = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty, prompt.count <= longestPrompt else { return nil }
            let began = turn.began ?? seen[turn.id] ?? seen[asked.id]
            let ended = turn.ended ?? began.flatMap { start in took[turn.id].map { start.addingTimeInterval($0) } }
            switch stop {
            case .cancelled:
                return KeptTurn(prompt: prompt, reply: ChatCopy.reply(turn).map { String($0.prefix(longestReply)) }, stop: "cancelled",
                                began: began, ended: ended, unrun: unrun)
            case .maxTokens: return KeptTurn(prompt: prompt, stop: "maxTokens", began: began, ended: ended, unrun: unrun)
            case .refusal: return KeptTurn(prompt: prompt, stop: "refusal", began: began, ended: ended, unrun: unrun)
            case .error(let words):
                return KeptTurn(prompt: prompt, stop: "error", error: words.map { String($0.prefix(longestError)) }, began: began, ended: ended, unrun: unrun)
            case .endTurn: return nil
            }
        }
        return Array(kept.suffix(most))
    }

    private static func unrun(_ turn: ChatTurn) -> [Call]? {
        let open = Set(turn.items.compactMap { item in if case .approval(let approval) = item.content, approval.pending, !approval.runs { approval.tool } else { nil } })
        let calls = turn.items.compactMap { item -> Call? in
            guard case .tool(let call) = item.content, call.unanswered || open.contains(item.id) && call.status == .pending, item.id.count <= longestCall else { return nil }
            return Call(id: item.id, kind: call.kind.rawValue, title: String(call.title.prefix(longestCall)))
        }
        return calls.isEmpty ? nil : Array(calls.suffix(mostCalls))
    }

    /// The turns to put over what the records say: the person's message, the reply as far as it came, how it ended.
    static func turns(_ kept: [KeptTurn]) -> [ChatTurn] {
        kept.filter(\.sound).enumerated().map { index, kept in
            var items = [ChatItem(id: "kept-\(index)-user", content: .user(ChatUserMessage(text: kept.prompt)))]
            if let reply = kept.reply, !reply.isEmpty {
                items.append(ChatItem(id: "kept-\(index)-reply", content: .assistant(ChatText(text: reply, streaming: false))))
            }
            for call in kept.unrun ?? [] {
                var made = ChatToolCall(name: "", kind: ChatToolCall.Kind(rawValue: call.kind) ?? .other, title: call.title, inputState: .whole, status: .cancelled)
                made.unanswered = true
                items.append(ChatItem(id: call.id, content: .tool(made)))
            }
            let stop: ChatTurn.Stop = switch kept.stop {
            case "maxTokens": .maxTokens
            case "refusal": .refusal
            case "error": .error(kept.error)
            default: .cancelled
            }
            return ChatTurn(id: "kept-\(index)", items: items, stop: stop, began: kept.began, ended: kept.ended)
        }
    }

    /// Whether it is something the app could have written.
    var sound: Bool {
        !prompt.isEmpty && prompt.count <= Self.longestPrompt && (reply?.count ?? 0) <= Self.longestReply
            && (error?.count ?? 0) <= Self.longestError && ["cancelled", "maxTokens", "refusal", "error"].contains(stop)
            && (unrun?.count ?? 0) <= Self.mostCalls && (unrun ?? []).allSatisfy { !$0.id.isEmpty && $0.id.count <= Self.longestCall && $0.title.count <= Self.longestCall }
    }
}

extension ChatSessionController {
    /// What a quit keeps of the column's turns that the records may not (see `KeptTurn`): read from the turns shown, or,
    /// before the harness has said them, the ones kept last time.
    var lasting: [KeptTurn] {
        let shown = turns
        return KeptTurn.of(shown.isEmpty ? marks : shown, seen: seen, took: took)
    }
}
