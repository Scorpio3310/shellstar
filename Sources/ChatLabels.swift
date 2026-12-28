import Foundation
import Observation

// What the person noted on their chats: a name of their own, a pin, and that a chat is hidden. All three are Shellstar's
// own notes, in `chat-labels.json` in the settings folder. A harness's files are only read: it goes on showing its own name
// for the chat, and still has one that is hidden here.
//
// `Chat.title` and `SidebarWords.given` stay the harness's own name, and `Chat.name` and `SidebarWords.own` are what is shown.
// What the app writes down of a chat elsewhere, and what it tells a harness, goes by the first two: with the person's name in
// them, taking that name away would give it back.

/// The person's notes on one conversation.
struct ChatLabel: Equatable, Sendable {
    var harness: String
    /// The conversation, by its harness's own name for it.
    var session: String
    /// Where it ran, by which its harness's records are asked whether it is still there.
    var folder: String
    var name: String?
    var pinned = false
    var hidden = false
    /// When it was noted last.
    var time: Date

    static let longest = 300
    var key: String { harness + "/" + session }
    var isEmpty: Bool { name == nil && !pinned && !hidden }
    /// Whether everything in it is something the app could have written.
    var sound: Bool {
        !isEmpty && Harness.valid(harness) && KeptChat.named(session) && folder.hasPrefix("/") && printable(folder)
            && (name.map { printableTitle($0) && $0.count <= Self.longest } ?? true)
    }
    /// A name as it is kept: one line of plain text. Nil for one with nothing in it.
    static func tidy(_ typed: String) -> String? {
        let plain = TerminalText.plain(typed, limit: longest)
        return plain.isEmpty ? nil : plain
    }
}

extension ChatLabel: Codable {
    enum CodingKeys: String, CodingKey { case harness, session, folder, name, pinned, hidden, time }
    init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        harness = try all.decode(String.self, forKey: .harness)
        session = try all.decode(String.self, forKey: .session)
        folder = try all.decode(String.self, forKey: .folder)
        name = try all.decodeIfPresent(String.self, forKey: .name)
        pinned = try all.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        hidden = try all.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        time = try all.decode(Date.self, forKey: .time)
    }
}

/// One entry of the record as it is read: nil when it is not one the app could have written, so that the others are read all the same.
private struct ChatLabelEntry: Decodable {
    var label: ChatLabel?
    init(from decoder: any Decoder) throws { label = try? ChatLabel(from: decoder) }
}

// MARK: - The record

extension Store {
    static let chatLabels = "chat-labels.json"
    /// A record that could not be read, put aside rather than written over.
    static let chatLabelsUnread = "chat-labels-unread.json"
    /// No more of them than this are kept. One more is refused with a word, and none is dropped for it.
    static let mostChatLabels = 5_000
    /// The most bytes of the record that are read, and that are written.
    static let chatLabelsRead = 4 << 20

    enum LabelFault: Error { case full }

    /// The notes, and whether there was a record that could not be read, which is put aside then.
    func chatLabels() -> (list: [ChatLabel], unread: Bool) {
        let url = file(Store.chatLabels)
        guard fm.fileExists(atPath: url.path) else { return ([], false) }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? .max
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if size <= Store.chatLabelsRead, let data = try? Data(contentsOf: url), let list = try? decoder.decode([ChatLabelEntry].self, from: data) {
            return (list.compactMap { $0.label?.sound == true ? $0.label : nil }, false)
        }
        try? locked {
            guard fm.fileExists(atPath: url.path) else { return }
            try? fm.removeItem(at: file(Store.chatLabelsUnread))
            try fm.moveItem(at: url, to: file(Store.chatLabelsUnread))
        }
        return ([], true)
    }
    func record(chatLabels: [ChatLabel]) throws {
        guard chatLabels.allSatisfy(\.sound) else { throw LauncherError.invalid }
        guard chatLabels.count <= Store.mostChatLabels else { throw LabelFault.full }
        try locked {
            let url = file(Store.chatLabels)
            guard !chatLabels.isEmpty else {
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                return
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(chatLabels.sorted { $0.time != $1.time ? $0.time > $1.time : $0.key < $1.key })
            // What is written is always read back.
            guard data.count <= Store.chatLabelsRead else { throw LabelFault.full }
            try data.write(to: url, options: .atomic)
            // For this account alone, whatever mask the process has.
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}

// MARK: - In the window

/// The notes as the window has them, by `Chat.key`. Read from the record the first time one is asked for.
@MainActor @Observable final class ChatLabels {
    private(set) var of: [String: ChatLabel] = [:]
    /// Another number with every change, for what is worked out from them.
    private(set) var version = 0
    /// The record could not be read, and nobody was told yet.
    @ObservationIgnored var unsaid = false
    /// Names given to chats whose conversation has no name of its harness's yet: they are noted once it has.
    private(set) var early: [OpenChat.ID: String] = [:]
    @ObservationIgnored private let store: Store
    @ObservationIgnored private var read = false

    init(store: Store) { self.store = store }

    func begin() {
        guard !read else { return }
        read = true
        let (list, unread) = store.chatLabels()
        unsaid = unread
        guard !list.isEmpty else { return }
        of = Dictionary(list.map { ($0.key, $0) }) { first, _ in first }
        version += 1
    }
    func label(_ key: String) -> ChatLabel? { begin(); return of[key] }
    /// The chats of the list with what the person noted on them. The hidden ones are in it, and marked.
    func noted(_ chats: [Chat]) -> [Chat] {
        begin()
        return chats.map { chat in
            let label = of[chat.key]
            var chat = chat
            (chat.named, chat.pinned, chat.hidden) = (label?.name, label?.pinned ?? false, label?.hidden ?? false)
            return chat
        }
    }
    /// The conversations that are hidden, by their keys.
    var hidden: Set<String> { begin(); return Set(of.values.lazy.filter(\.hidden).map(\.key)) }
    func hides(_ harness: String, in folder: String) -> Bool { begin(); return of.values.contains { $0.hidden && $0.harness == harness && $0.folder == folder } }

    fileprivate func put(_ label: ChatLabel?, _ key: String) {
        begin()
        let next = label.flatMap { $0.isEmpty ? nil : $0 }
        guard next != of[key] else { return }
        of[key] = next
        version += 1
    }
    func waits(_ name: String?, _ chat: OpenChat.ID) { if early[chat] != name { early[chat] = name } }
}

extension Chat {
    /// What the lists call it: the person's own name for it, else its harness's.
    var name: String { named ?? title }
}

extension PickerState {
    static let labelsUnread = "The names and pins of your chats could not be read. They are in \(Store.chatLabelsUnread)."
    static let labelsFull = "Shellstar keeps names, pins and hidden marks for 5,000 chats, and that many have one. Take one away first."

    /// Changes what is noted on a conversation: at once in the window, then in the record. What can't be saved is taken back, and
    /// said. `then` hears whether it was.
    func note(_ harness: String, _ session: String, folder: String, then: @escaping @MainActor (Bool) -> Void = { _ in }, _ change: (inout ChatLabel) -> Void) {
        let key = harness + "/" + session, before = labels.label(key)
        // To the second, as the file says it.
        let moment = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        var label = before ?? ChatLabel(harness: harness, session: session, folder: folder, time: moment)
        change(&label)
        guard label != before, before != nil || !label.isEmpty else { return then(true) }
        label.time = moment
        guard label.isEmpty || label.sound else { notice = LauncherError.invalid.rawValue; return then(false) }
        guard before != nil || labels.of.count < Store.mostChatLabels else { notice = Self.labelsFull; return then(false) }
        labels.put(label, key)
        relabel()
        let asked = labels.of[key]
        enqueue { [self] in
            let list = Array(labels.of.values)
            do { try await save { try $0.record(chatLabels: list) }; then(true) } catch {
                // One that was changed again since is that change's to save.
                if labels.of[key] == asked { labels.put(before, key); relabel() }
                notice = error is Store.LabelFault ? Self.labelsFull : error as? LauncherError == .locked ? LauncherError.locked.rawValue : "Could not save this for the chat."
                then(false)
            }
        }
    }
    /// The project's list again as the notes are now: with the person's names, and without what is hidden.
    func relabel() {
        let shown = labels.noted(chatsListed).filter { !$0.hidden }
        if shown != chats { chats = shown }
        inside.relabelled()
    }

    /// The chat that Claude Code deletes first (`ClaudeKeeping`), by the person's name for it. Also one that is hidden: hiding is no
    /// wish to lose it.
    func named(_ going: ClaudeKeeping.Going) -> ClaudeKeeping.Going {
        var going = going
        if let name = labels.label("claude/" + going.file.deletingPathExtension().lastPathComponent)?.name { going.title = name }
        return going
    }

    // MARK: An open chat

    /// The person's own name for the conversation that an open chat is on.
    func called(_ chat: OpenChat) -> String? {
        if let early = labels.early[chat.id] { return early }
        return chat.conversationID.flatMap { labels.label(chat.tool + "/" + $0)?.name }
    }
    func pinned(_ chat: OpenChat) -> Bool { chat.conversationID.flatMap { labels.label(chat.tool + "/" + $0)?.pinned } ?? false }
    /// Rename Chat… and `/rename`. Claude Code, Codex and Pi keep the name themselves, and Shellstar's own one for the chat goes,
    /// so that there is one. In the others it is Shellstar's, and stays with the conversation once the chat is closed.
    func rename(_ chat: OpenChat, to words: String) async throws {
        guard let conversation = chat.conversation, let name = ChatLabel.tidy(words) else { return }
        if ChatSessionController.keepsNames.contains(chat.tool) {
            try await conversation.rename(words)
            if let session = chat.conversationID { note(chat.tool, session, folder: chat.folder) { $0.name = nil } }
        } else if let session = chat.conversationID, KeptChat.named(session) {
            note(chat.tool, session, folder: chat.folder) { $0.name = name }
        } else { labels.waits(name, chat.id) }
    }
    /// Notes the names that were given before their harness had named the conversation.
    func noteEarlyNames() {
        for (id, name) in labels.early {
            guard let chat = terminals.chats.first(where: { $0.id == id }) else { labels.waits(nil, id); continue }
            guard let session = chat.conversationID, KeptChat.named(session) else { continue }
            note(chat.tool, session, folder: chat.folder) { $0.name = name }
            labels.waits(nil, id)
        }
    }
    /// The harness goes on with the same conversation under another name of its own: what was noted on it goes along, as its
    /// switches do. A conversation that begins anew, as after `/clear`, isn't the same one, and has none of it.
    func movedOn(_ chat: OpenChat, from old: String, to new: String) {
        guard old != new, let label = labels.label(chat.tool + "/" + old), labels.label(chat.tool + "/" + new) == nil else { return }
        note(chat.tool, new, folder: chat.folder) { ($0.name, $0.pinned, $0.hidden) = (label.name, label.pinned, label.hidden) }
    }

    // MARK: What is gone

    /// Takes the notes away on conversations that their harness's records say are gone. Never where that can't be told: a disk
    /// that is away, a database that is being written or a harness's new format is no end of a conversation.
    func forgetLabels(_ looked: [(ChatLabel, ViewChatPresence)]) {
        for (label, presence) in looked where presence == .gone && !terminals.chats.contains(where: { $0.tool == label.harness && $0.conversationID == label.session }) {
            note(label.harness, label.session, folder: label.folder) { ($0.name, $0.pinned, $0.hidden) = (nil, false, false) }
        }
    }
    /// The notes on a folder's conversations that no list has, to be looked for one by one.
    func unlisted(_ folder: String, besides listed: [Chat]) -> [ChatLabel] {
        labels.begin()
        let there = Set(listed.map(\.key))
        return labels.of.values.filter { $0.folder == folder && !there.contains($0.key) }
    }
}
