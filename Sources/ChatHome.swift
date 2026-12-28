import Foundation

/// Where a conversation last ran here: its engine and model, and the computer that was on when it wasn't this Mac. Its project may
/// have another engine by the time it goes on. It goes on on its own, by every way there is, and nothing of it goes to another
/// computer without the person.
struct ChatHome: Codable, Equatable, Sendable {
    var harness: String
    var session: String
    /// The engine's kind.
    var engine: String
    var model: String? = nil
    /// The endpoint's server (`EndpointSettings.origin`): another address is another engine.
    var server: String? = nil
    /// Where its model was, outside this Mac: the engine's computer, or the cloud behind it.
    var host: String? = nil
    var time: Date

    static let file = "chat-engines.json"
    /// No more of them than this are kept, the newest, and no longer file is read.
    static let most = 5_000, read = 8 << 20
    var kind: EngineKind? { EngineKind(rawValue: engine) }
    var key: String { ChatSwitches.key(harness, session) }
    /// The same engine, whichever model.
    func same(as other: ChatHome) -> Bool { engine == other.engine && server == other.server }
    /// Whether everything in it is something the app could have written.
    var sound: Bool {
        Harness.valid(harness) && KeptChat.named(session) && kind != nil
            && [model, server, host].allSatisfy { $0.map { !$0.isEmpty && printable($0) && !$0.hasPrefix("-") && $0.count <= 300 } ?? true }
    }
}
private struct ChatHomeEntry: Decodable {
    var home: ChatHome?
    init(from decoder: any Decoder) throws { home = try? ChatHome(from: decoder) }
}

extension Store {
    /// Newest first. An entry that isn't sound is passed over, and a file that can't be read has none and is put aside.
    func chatHomes() -> [ChatHome] {
        let url = file(ChatHome.file), decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard fm.fileExists(atPath: url.path) else { return [] }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= ChatHome.read, let data = try? Data(contentsOf: url),
              let list = try? decoder.decode([ChatHomeEntry].self, from: data) else {
            putAside(ChatHome.file)
            return []
        }
        return list.compactMap(\.home).filter(\.sound).sorted { $0.time > $1.time }
    }
    func record(chatHomes: [ChatHome]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(Array(chatHomes.filter(\.sound).sorted { $0.time > $1.time }.prefix(ChatHome.most)))
        try locked { try data.write(to: file(ChatHome.file), options: .atomic) }
    }
}

extension ChatHome {
    /// For the Terminal menu, which starts every chat on its project's engine: the computer that an earlier conversation would go to there
    /// without having been to it. Nil where it stays on this Mac, or goes where it ran. An empty `session` is the harness's newest in the folder.
    static func away(_ harness: String, _ session: String, folder: String, on engine: any Engine, model: String, store: Store) async -> String? {
        let listed = Histories.readable.contains(harness) ? Histories.list(harness, for: folder) : []
        let chat = session.isEmpty ? listed.first : listed.first { $0.id == session }, name = session.isEmpty ? chat?.id : session
        var host = NetEngine.outside(engine) == nil ? nil : NetEngine.of(engine)?.host
        if host == nil, engine.kind == .ollama {
            if model.hasSuffix(":cloud") || model.hasSuffix("-cloud") { host = "ollama.com" } else { host = await engine.catalog(for: harness).model(model)?.remote }
        }
        guard let host else { return nil }
        if let name, let last = store.chatHomes().first(where: { $0.harness == harness && $0.session == name }) { return last.host == host ? nil : host }
        // Nobody noted it, as for one from an earlier version. The same model may be on both computers and tells nothing.
        return host
    }
    /// The person said yes there.
    static func went(_ harness: String, _ session: String, folder: String, on engine: any Engine, model: String, host: String, store: Store) throws {
        let name = session.isEmpty ? Histories.readable.contains(harness) ? Histories.list(harness, for: folder).first?.id : nil : session
        guard let name else { return }
        let home = ChatHome(harness: harness, session: name, engine: engine.kind.rawValue, model: model, server: (engine as? EndpointEngine)?.settings.origin, host: host, time: .now)
        try store.record(chatHomes: [home] + store.chatHomes().filter { $0.key != home.key })
    }
}

extension PickerState {
    /// What a start runs on: the conversation's own engine, or the project's where there is none; the project's, whose model the person
    /// has just chosen for it; or this one.
    enum LaunchOn { case its, project, given(any Engine, Model) }

    func home(of engine: any Engine, model: String, harness: String, session: String) -> ChatHome {
        ChatHome(harness: harness, session: session, engine: engine.kind.rawValue, model: model.isEmpty ? nil : model,
                 server: (engine as? EndpointEngine).map(\.settings.origin).flatMap { $0.isEmpty ? nil : $0 }, host: outsideHost(of: engine, model: model),
                 time: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
    }
    func homes() -> [String: ChatHome] {
        if let chatHomes { return chatHomes }
        let read = Dictionary(store.chatHomes().map { ($0.key, $0) }) { first, _ in first }
        chatHomes = read
        return read
    }
    /// The engine a chat goes on on: its own, or its project's where it has none yet.
    func runs(_ chat: OpenChat) -> any Engine { chat.engine ?? (chat.folder == path ? engine : engine(for: chat.folder)) }
    /// Notes where each open conversation runs, as soon as it has a name, and writes that down where it changed. Only where a program of it
    /// ran counts: a start that was refused, or waits for the person's word, went nowhere.
    func noteHomes() {
        var all = homes(), changed = false
        for chat in terminals.chats where !chat.dormant && chat.mode != .update {
            guard chat.running, let ran = chat.ran, let session = chat.conversationID, KeptChat.named(session) else { continue }
            var now = home(of: ran.engine, model: ran.model, harness: chat.tool, session: session)
            if let before = all[now.key] { now.time = before.time; if before == now { continue }; now.time = .now }
            all[now.key] = now
            changed = true
        }
        if changed { write(homes: all) }
    }
    /// The person said that a chat goes on there.
    func note(home: ChatHome) {
        guard home.sound else { return }
        var all = homes()
        all[home.key] = home
        write(homes: all)
    }
    private func write(homes all: [String: ChatHome]) {
        chatHomes = all
        enqueue { [self] in try? await save { try $0.record(chatHomes: Array(all.values)) } }
    }
    /// Where the conversation that is to go on ran last. An open row says it for its own conversation, the record for any. Nil for one
    /// nobody knows it of, as from an earlier version.
    func lastHome(_ session: String?, _ harness: String, replacing: OpenChat?) -> ChatHome? {
        let own = replacing?.conversationID ?? replacing?.session
        if let replacing, session == nil || session == own, let runs = replacing.engine {
            return home(of: runs, model: replacing.conversation?.model ?? replacing.model, harness: harness, session: own ?? "")
        }
        return (session ?? own).flatMap { homes()[ChatSwitches.key(harness, $0)] }
    }
    /// Whether going on at `host` is nothing new for a conversation: its program ran there in this row, or the record says so. One that nobody
    /// noted, as from an earlier version, is asked about once: that the engine has its model tells nothing, as both computers may have it.
    func went(to host: String, session: String?, harness: String, row: OpenChat?) -> Bool {
        let own = row?.conversationID
        if let ran = row?.ran, session == nil || session == own, outsideHost(of: ran.engine, model: ran.model) == host { return true }
        if let name = session ?? own { return homes()[ChatSwitches.key(harness, name)]?.host == host }
        // The harness's own list: which one is chosen there nobody hears.
        return row == nil && !chats.contains { $0.harness == harness && homes()[ChatSwitches.key(harness, $0.id)].map { $0.host != host } == true }
    }
    /// The kind that a row of a chat from last time goes on on, where that isn't its project's.
    func otherKind(of last: ChatHome?, in folder: String) -> String? {
        guard let last, let kind = last.kind, kind != engineChoices[folder] ?? defaultEngine else { return nil }
        return last.same(as: home(of: engines(kind, store), model: "", harness: last.harness, session: last.session)) ? kind.rawValue : nil
    }
    /// The engine of a row from last time that isn't its project's: one it had gone on on, or the one where it ran before its project got
    /// another while the app was closed.
    func restsOn(_ item: KeptChat) -> (any Engine)? {
        (item.engine ?? item.session.flatMap { otherKind(of: homes()[ChatSwitches.key(item.harness, $0)], in: item.folder) })
            .flatMap(EngineKind.init(rawValue:)).map { engines($0, store) }
    }
    /// Asks before a conversation goes to a computer that it hasn't been to. `next` starts it, `no` undoes what was asked for it.
    func askGoesOn(_ session: String?, at host: String, next: @escaping @MainActor () -> Void, no: @escaping @MainActor () -> Void = {}) {
        outsideRequest = OutsideRequest(what: .goesOn(session ?? ""), host: host)
        (outsideNext, outsideNo) = (next, no)
    }
}
