import Foundation

/// The harnesses whose installed version the Chat view could not follow. While neither that version nor this app's has
/// changed, their new chats begin in the terminal; another version of either, or Try Chat Again, lets them begin in the
/// Chat view again.
@MainActor @Observable
final class HarnessUnread {
    /// The button that forgets one.
    nonisolated static let tryAgain = "Try Chat Again"
    nonisolated static let file = "harness-unread.json"

    struct Entry: Codable, Equatable, Sendable {
        /// The harness's version, nil when its program did not say one.
        var version: String?
        var app: String

        var sound: Bool { version.map(HarnessVersion.plain) ?? true && !app.isEmpty && app.count <= 40 && printable(app) }
    }
    private(set) var entries: [String: Entry]
    /// The chats in which a harness may have been lost, where one alone does not say it was (`ChatUnread.Loss.certain`), with
    /// the version it had. Not kept: a doubt from last week is none.
    @ObservationIgnored private var doubts: [String: (version: String?, chats: Set<UUID>)] = [:]
    @ObservationIgnored private let url: URL
    @ObservationIgnored private let app: String

    init(store: Store, app: String = version) {
        url = store.file(Self.file)
        self.app = app
        entries = Self.read(url)
    }

    /// Whether the harness's new chats begin in the terminal: the version that is installed is the one that was lost. Until
    /// its program has said which it is, it is taken to be.
    func holds(_ harness: String, installed: String?) -> Bool {
        guard let entry = entries[harness], entry.app == app else { return false }
        return installed == nil || entry.version == nil || entry.version == installed
    }

    /// The Chat view lost the harness in `chat`. One odd turn moves nobody to the terminal: a loss that is not certain
    /// counts once it came in two chats of the same version.
    func lost(_ harness: String, installed: String?, loss: ChatUnread.Loss, chat: UUID) {
        guard Harness.valid(harness), !holds(harness, installed: installed) else { return }
        if !loss.certain {
            var doubt = doubts[harness].flatMap { $0.version == installed ? $0 : nil } ?? (version: installed, chats: [])
            doubt.chats.insert(chat)
            doubts[harness] = doubt
            guard doubt.chats.count >= 2 else { return }
        }
        doubts[harness] = nil
        entries[harness] = Entry(version: installed.flatMap { HarnessVersion.plain($0) ? $0 : nil }, app: app)
        write()
    }

    /// Try Chat Again: the next chat begins in the Chat view.
    func tryAgain(_ harness: String) {
        doubts[harness] = nil
        guard entries.removeValue(forKey: harness) != nil else { return }
        write()
    }

    /// What was lost by another version of the app is over, and goes as the file is written. A file that can't be written
    /// costs the memory of it: the harness is tried again at the next start.
    private func write() {
        entries = entries.filter { $0.value.app == app }
        guard !entries.isEmpty else { try? fm.removeItem(at: url); return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? encoder.encode(entries).write(to: url, options: .atomic)
    }
    /// The entries the app could have written. A file it could not have is none.
    private static func read(_ url: URL) -> [String: Entry] {
        guard let data = try? Data(contentsOf: url), data.count <= 64 << 10,
              let entries = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return entries.filter { Harness.valid($0.key) && $0.value.sound }
    }
}
