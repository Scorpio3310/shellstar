import Foundation
import Security
import Synchronization

// MARK: What a project gives its new chats of the network

/// A project's own word on the network for its new chats: Block Internet, the local network, Skip Statistics and Updates,
/// and its list of sites. What it doesn't say is as Settings has it. A chat takes it as it begins and keeps it.
struct ProjectNetwork: Codable, Equatable, Sendable {
    var blocked: Bool? = nil
    var quiet: Bool? = nil
    /// The local network beside Block Internet.
    var lan: Bool? = nil
    var sites: [OwnSite]? = nil

    var list: [OwnSite] { sites ?? [] }
    var off: Set<String> { Set(list.filter { !$0.on }.map(\.name)) }
    var isEmpty: Bool { blocked == nil && quiet == nil && lan != true && list.isEmpty }
    /// As it is kept: by name, each once, and only what can stand in a list. Of a site said twice, off counts.
    var sound: ProjectNetwork {
        var made = self, seen: [String: OwnSite] = [:]
        for site in list {
            guard let name = NetSite.listed(site.name) else { continue }
            let other = seen[name], on = site.on && other?.on ?? true
            let pass = on && NetAllowance.name(name) != nil ? site.pass?.joined(other?.pass) ?? other?.pass : nil
            seen[name] = OwnSite(name: name, on: on, pass: pass?.isEmpty == true ? nil : pass)
        }
        made.sites = seen.isEmpty ? nil : seen.values.sorted { $0.name < $1.name }
        if made.lan != true { made.lan = nil }
        return made
    }
    /// What of it only closes: all that counts of one that another program may have written.
    var closing: ProjectNetwork {
        let off = list.filter { !$0.on }
        return ProjectNetwork(blocked: blocked == true ? true : nil, quiet: quiet == true ? true : nil, sites: off.isEmpty ? nil : off)
    }
    /// As a file may have it: without what is let through beside Block Internet. Any program of a chat can write in the settings
    /// folder, so nothing of that is read there, and nothing written.
    var filed: ProjectNetwork {
        var made = self
        made.sites = sites?.map { OwnSite(name: $0.name, on: $0.on) }
        return made
    }
    /// What is let through beside Block Internet.
    var passes: [String: SitePass] { Dictionary(list.compactMap { site in site.on ? site.pass.map { (site.name, $0) } : nil }) { first, _ in first } }
    mutating func set(_ name: String, on: Bool) {
        let pass = on ? list.first { $0.name == name }?.pass : nil
        sites = list.filter { $0.name != name } + [OwnSite(name: name, on: on, pass: pass)]
    }
    mutating func allow(_ name: String, _ pass: SitePass) {
        let pass = pass.joined(list.first { $0.name == name }?.pass)
        sites = list.filter { $0.name != name } + [OwnSite(name: name, on: true, pass: pass)]
    }
    mutating func remove(_ name: String) { sites = list.filter { $0.name != name } }
}

/// What the app keeps for itself of the projects' lists, where the programs of a chat don't write: any of them can write in
/// the settings folder, also with Block Internet, which holds only the network.
protocol NetworkVault: Sendable {
    func read() -> NetworkVaultWord
    /// Nil takes it away. False when it was refused.
    func write(_ data: Data?) -> Bool
}
enum NetworkVaultWord: Equatable, Sendable {
    case holds(Data)
    case empty
    /// Something is there and can't be read: the Keychain is locked, or the person said no.
    case refused
    /// Another program has put its own in the app's place. Nothing of it is read.
    case replaced
}

/// One item in the login keychain, which the app alone may read without asking. Nothing of it is ever written to a log.
///
/// Any program can take it away and put another in its place, one in a chat's sandbox too: tried on macOS 27.3. But macOS notes
/// with each item which program wrote it last, and that nobody can write for another. So one that another program wrote is never
/// read, and macOS never asks the person whether the app may: what it says is not theirs.
struct NetworkKeychain: NetworkVault {
    var service = (Bundle.main.bundleIdentifier ?? appName) + ".network"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "projects"]
    }
    func read() -> NetworkVaultWord {
        let writer = KeychainWriter.of(query)
        guard writer != .other else { return .replaced }
        var asked = query, found: CFTypeRef?
        asked[kSecReturnData as String] = true
        asked[kSecMatchLimit as String] = kSecMatchLimitOne
        switch SecItemCopyMatching(asked as CFDictionary, &found) {
        // Where nobody can say who wrote it, it may close, and opens nothing.
        case errSecSuccess: return (found as? Data).flatMap { writer == .app ? $0 : NetworkBook.withoutPasses($0) }.map(NetworkVaultWord.holds) ?? .refused
        case errSecItemNotFound: return .empty
        default: return .refused
        }
    }
    func write(_ data: Data?) -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        guard let data else { return true }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "\(appName) network settings of projects"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// Who wrote an item of the keychain last, as macOS has noted it beside the item (its partition list): the team that signed the
/// program, the program itself where no team did, or that it was one of macOS's own, such as `security`.
enum KeychainWriter: Equatable, Sendable {
    case app, other
    /// There is no item, or macOS does not say. A copy of the app that no team signed is a new program with each build: that it is
    /// the same one, only the person can say, whom macOS asks.
    case unknown

    /// `team` and `code`: of the app, as its signature has them.
    static func of(_ partitions: [String]?, team: String?, code: String?) -> KeychainWriter {
        guard let partitions, !partitions.isEmpty else { return .unknown }
        if let team { return partitions.contains("teamid:" + team) ? .app : .other }
        if let code, partitions.contains("cdhash:" + code) { return .app }
        return partitions.allSatisfy { $0.hasPrefix("cdhash:") } ? .unknown : .other
    }
    static func of(_ query: [String: Any]) -> KeychainWriter {
        var asked = query, found: CFTypeRef?
        asked[kSecReturnRef as String] = true
        asked[kSecMatchLimit as String] = kSecMatchLimitOne
        guard SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess, let found, CFGetTypeID(found) == reader.itemType() else { return .unknown }
        return of(reader.partitions(of: found), team: mine.team, code: mine.code)
    }
    /// The app's own signature.
    private static let mine: (team: String?, code: String?) = {
        var running: SecCode?, still: SecStaticCode?, found: CFDictionary?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running, SecCodeCopyStaticCode(running, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &found) == errSecSuccess, let values = found as? [String: Any] else { return (nil, nil) }
        return (values[kSecCodeInfoTeamIdentifier as String] as? String, (values[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined())
    }()
    /// macOS has these calls for the login keychain alone, and no newer ones for it. Asked by way of a protocol, so that they are named
    /// as outdated in one place.
    private static let reader: any Reader = OldReader()
    private protocol Reader: Sendable {
        func itemType() -> CFTypeID
        func partitions(of item: CFTypeRef) -> [String]?
    }
    private struct OldReader: Reader {
        @available(macOS, deprecated: 10.10) func itemType() -> CFTypeID { SecKeychainItemGetTypeID() }
        @available(macOS, deprecated: 10.10) func partitions(of item: CFTypeRef) -> [String]? {
            var access: SecAccess?, list: CFArray?
            guard SecKeychainItemCopyAccess(item as! SecKeychainItem, &access) == errSecSuccess, let access, SecAccessCopyACLList(access, &list) == errSecSuccess else { return nil }
            for rule in list as? [SecACL] ?? [] where (SecACLCopyAuthorizations(rule) as? [String] ?? []).contains(where: { $0.hasSuffix("PartitionID") }) {
                var programs: CFArray?, words: CFString?, prompt = SecKeychainPromptSelector()
                guard SecACLCopyContents(rule, &programs, &words, &prompt) == errSecSuccess, let bytes = words.flatMap({ KeychainWriter.bytes($0 as String) }) else { continue }
                return ((try? PropertyListSerialization.propertyList(from: bytes, format: nil)) as? [String: Any])?["Partitions"] as? [String]
            }
            return nil
        }
    }
    /// The list is a property list, written as hexadecimal digits.
    static func bytes(_ digits: String) -> Data? {
        let all = Array(digits.utf8)
        guard all.count % 2 == 0 else { return nil }
        var made = Data(capacity: all.count / 2)
        for index in stride(from: 0, to: all.count, by: 2) {
            guard let byte = UInt8(String(decoding: all[index ... index + 1], as: UTF8.self), radix: 16) else { return nil }
            made.append(byte)
        }
        return made
    }
}

/// What the vault has of one conversation: what the person closed for it, and whether they opened the local network beside that.
struct HeldChat: Equatable, Sendable {
    var folder: String
    var network: ProjectNetwork
}

/// The projects' network settings. The vault's are the person's; the file beside them, in the settings folder, is a copy for
/// when the vault can't be read, and is never believed: only what it closes counts then, and the person is asked.
///
/// The vault is read once in a run, off the main thread, and not again by itself: a Keychain that asks would ask each time.
///
/// It has the conversations' switches as well, in the same item. Their file (`Store.chatSwitches`) and the window's rows are
/// written where the programs of every chat can write, a blocked one's too, so a chat could take its own block off there. What
/// the vault says is closed is closed, whatever stands there. So it is with Block Internet in New Chats (`newChats`).
@MainActor @Observable final class NetworkBook {
    nonisolated static let file = "network-sites.json"
    /// Set by the app as it starts. Without one the vault is empty: no check gets to the person's Keychain by mistake.
    static var vault: (any NetworkVault)?

    enum Reading: Equatable { case reading, read, refused }
    /// Whether what was said of a project is in the vault: it is, it is on its way there (macOS may be asking the person), or the
    /// vault did not take it and it counts until the app quits.
    enum Keeping: Equatable { case kept, waiting, unkept }
    /// What the vault says of a conversation: this, nothing, or that nobody knows, as it has not answered or can't be read.
    enum ChatWord: Equatable { case said(ProjectNetwork), nothing, unknown }
    private(set) var reading = Reading.reading
    /// It could not be read because another program wrote it.
    private(set) var replaced = false
    private var sure: [String: ProjectNetwork] = [:]
    private var copy: [String: ProjectNetwork] = [:]
    /// The conversations, by `ChatSwitches.key`.
    @ObservationIgnored private var chats: [String: HeldChat] = [:]
    /// Of those, what was said while the vault had not answered, or could not be read. Nil: there is nothing any more.
    @ObservationIgnored private var chatsSaid: [String: HeldChat?] = [:]
    /// Whether new chats are to begin blocked, as the person set it in Settings, and what they said before the vault could be asked.
    @ObservationIgnored private var newBlocked = false
    @ObservationIgnored private var newSaid: Bool?
    /// Told once the vault has answered.
    @ObservationIgnored var answered: () -> Void = {}
    @ObservationIgnored private let vault: (any NetworkVault)?
    @ObservationIgnored private let store: Store
    /// Told what to say when something could not be kept.
    @ObservationIgnored var trouble: (String) -> Void = { _ in }
    @ObservationIgnored private var first: Task<Void, Never>?
    /// What was said before the vault had answered, and what came of it without the vault.
    @ObservationIgnored private var pending: [(String, (inout ProjectNetwork) -> Void)] = []
    @ObservationIgnored private var early: [String: ProjectNetwork] = [:]
    /// The vault refused to take a list. macOS may have asked the person, and would at each change, so it isn't tried again.
    private var refuses = false
    /// What the vault is known to hold.
    private var stored: [String: ProjectNetwork] = [:]
    /// The vault's calls wait as long as a dialog of macOS's stays open: not on the main thread, and not on one that other work
    /// is short of meanwhile.
    @ObservationIgnored private let queue = DispatchQueue(label: "Projects' network vault", qos: .userInitiated)
    private nonisolated static func away<T: Sendable>(_ queue: DispatchQueue, _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }
    @ObservationIgnored private var writing: Task<Void, Never>?

    init(_ store: Store, vault: (any NetworkVault)? = NetworkBook.vault) {
        self.store = store
        self.vault = vault
        copy = Self.read(store.file(Self.file))
        guard let vault else { reading = .read; return }
        first = Task { [weak self, queue] in
            let word = await Self.away(queue) { vault.read() }
            self?.heard(word)
        }
    }
    private func heard(_ word: NetworkVaultWord) {
        let (pending, early, chatsSaid, newSaid) = (pending, early, chatsSaid, newSaid)
        (self.pending, self.early, self.chatsSaid, self.newSaid) = ([], [:], [:], nil)
        defer { answered() }
        switch word {
        case .empty: reading = .read
        case .refused, .replaced:
            (reading, replaced) = (.refused, word == .replaced)
            (self.pending, self.early, self.chatsSaid, self.newSaid) = (pending, early, chatsSaid, newSaid)
        case .holds(let data):
            guard let (found, talks, blocks) = Self.decode(data) else { reading = .refused; return }
            stored = found
            chats = talks
            newBlocked = newSaid ?? blocks
            for (key, said) in chatsSaid { chats[key] = said }
            sure = found.merging(early) { there, _ in there }
            reading = .read
            // What the person said meanwhile is said of what was there.
            for (owner, change) in pending {
                guard found[owner] != nil, var made = sure[owner] else { continue }
                change(&made)
                made = made.sound
                sure[owner] = made
                copy[owner] = made.isEmpty ? nil : made.filed
            }
            mendCopy()
        }
    }
    /// The file is for whoever can't ask the vault. One that says something else, as another program has written it, is put right.
    /// What it has of projects that the vault has nothing of stays, for the person to say whether it is theirs.
    private func mendCopy() {
        let right = copy.filter { sure[$0.key] == nil }.merging(sure.filter { !$0.value.isEmpty }.mapValues(\.filed)) { _, mine in mine }
        guard copy != right else { return }
        copy = right
        let store = store, before = writing
        writing = Task { [queue] in
            await before?.value
            _ = await Self.away(queue) { try? store.keep(networkSites: right.isEmpty ? nil : Self.encode(right)) }
        }
    }

    /// A folder's own, and whether the person is to say if it is theirs: the file has one that the vault does not.
    func of(_ folder: String) -> (network: ProjectNetwork, doubted: Bool) {
        guard folder.hasPrefix("/") else { return (ProjectNetwork(), false) }
        guard !(sure.isEmpty && copy.isEmpty) else { return (ProjectNetwork(), false) }
        if let known = known(folder) { return known }
        let owner = ProjectInstructions.owner(folder)
        return owner == folder ? (ProjectNetwork(), false) : known(owner) ?? (ProjectNetwork(), false)
    }
    private func known(_ path: String) -> (ProjectNetwork, Bool)? {
        if let sure = sure[path] { return (sure, false) }
        guard let copy = copy[path], !copy.isEmpty else { return nil }
        return (copy.closing, reading != .reading)
    }
    /// Whether what counts for a site in a folder's project is stored.
    func keeping(_ site: String, in folder: String) -> Keeping {
        let path = sure[folder] == nil ? ProjectInstructions.owner(folder) : folder
        func word(_ all: [String: ProjectNetwork]) -> OwnSite? { all[path]?.list.first { $0.name == site } }
        guard let said = word(sure), said != word(stored) else { return .kept }
        return refuses ? .unkept : .waiting
    }
    /// Whether what is said of a conversation is stored, or counts only until the app quits.
    var keepingChats: Keeping { refuses || reading == .refused ? .unkept : .kept }
    /// The whole of a doubted one, to be looked at: nothing goes by it.
    func doubted(_ folder: String) -> ProjectNetwork? {
        guard reading != .reading else { return nil }
        for path in [folder, ProjectInstructions.owner(folder)] {
            if sure[path] != nil { return nil }
            if let copy = copy[path], !copy.isEmpty { return copy }
        }
        return nil
    }

    /// Whether a folder's project closes anything for its new chats, as the copy says. For the Terminal menu, which asks the vault
    /// too (`holdsNew`).
    nonisolated static func closes(_ folder: String, store: Store) -> Bool { closes(folder, in: read(store.file(file))) }
    private nonisolated static func closes(_ folder: String, in projects: [String: ProjectNetwork]) -> Bool {
        guard !projects.isEmpty, let found = projects[folder] ?? projects[ProjectInstructions.owner(folder)] else { return false }
        return found.blocked == true || !found.off.isEmpty
    }

    /// Waits for the first look at the vault, but not for a person who is asked about it: a chat starts with what is closed.
    func ready(within limit: Duration = .seconds(2)) async {
        let end = ContinuousClock.now + limit
        while reading == .reading, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// The person's word on a project, which is theirs from now on.
    func save(_ folder: String, _ change: @escaping (inout ProjectNetwork) -> Void) {
        let owner = ProjectInstructions.owner(folder)
        guard owner.hasPrefix("/"), printable(owner) else { return }
        var made = of(folder).network
        change(&made)
        made = made.sound
        // One that says nothing any more stays in the vault, so that an older copy can't come back in its place.
        guard sure[owner] != made else { return }
        if reading != .read { pending.append((owner, change)); early[owner] = made }
        sure[owner] = made
        copy[owner] = made.isEmpty ? nil : made.filed
        write()
    }
    /// The answer to a doubted one: it is taken as it stands, or with all its sites off.
    func settle(_ folder: String, trust: Bool) {
        guard let doubted = doubted(folder) else { return }
        save(folder) { made in
            made = doubted
            if !trust { made.sites = doubted.list.map { OwnSite(name: $0.name) }; made.lan = nil; if doubted.blocked == false { made.blocked = nil } }
        }
    }

    // MARK: The conversations

    func word(_ tool: String, _ session: String) -> ChatWord {
        let key = ChatSwitches.key(tool, session)
        if let held = chats[key] { return .said(held.network) }
        return reading == .read ? .nothing : .unknown
    }
    /// Whether a conversation of a harness in a folder is blocked, or may be.
    func blocks(_ tool: String, in folder: String) -> Bool {
        reading != .read || chats.contains { $0.key.hasPrefix(ChatSwitches.key(tool, "")) && $0.value.folder == folder && $0.value.network.blocked == true }
    }
    /// All that it has of conversations.
    var conversations: [(tool: String, session: String, held: HeldChat)] {
        chats.compactMap { key, held in
            let parts = key.split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1], held) : nil
        }
    }
    /// What the person switched for conversations, or what they ran with. An empty one is none.
    func hold(_ said: [(tool: String, session: String, held: HeldChat)]) {
        var changed = false
        for one in said where one.held.folder.hasPrefix("/") && printable(one.held.folder) {
            let key = ChatSwitches.key(one.tool, one.session), made = HeldChat(folder: one.held.folder, network: one.held.network.sound), kept = made.network.isEmpty ? nil : made
            guard chats[key] != kept || reading != .read && kept == nil && chatsSaid[key] == nil else { continue }
            chats[key] = kept
            if reading != .read { chatsSaid.updateValue(kept, forKey: key) }
            changed = true
        }
        if changed, vault != nil { write(.chat) }
    }
    /// Whether the vault says that new chats begin blocked. Nil when nobody can say.
    var newChats: Bool? { newBlocked ? true : newSaid ?? (reading == .read ? false : nil) }
    /// The person's word on it, or what an older version's file has.
    func holdNewChats(_ blocked: Bool) {
        guard newBlocked != blocked || reading != .read && newSaid != blocked else { return }
        newBlocked = blocked
        if reading != .read { newSaid = blocked }
        if vault != nil { write(.newChats) }
    }

    /// Until everything is written.
    func settled() async { await writing?.value }

    /// What was changed, for the words when the vault does not take it.
    private enum Said { case project, chat, newChats }
    private func write(_ said: Said = .project) {
        let vault = vault, store = store, before = writing, first = first
        writing = Task { [weak self, queue] in
            await before?.value
            // The other projects' in the vault are to stay in it, so they are read first.
            await first?.value
            // One that could not be read is not written over: what other chats are held by is in it. It is asked once more, as the
            // person has just changed something, and no more after that.
            if let self, let vault, self.reading == .refused, !self.refuses {
                let again = await Self.away(queue) { vault.read() }
                if again != .refused, again != .replaced { self.heard(again) } else {
                    (self.refuses, self.replaced) = (true, again == .replaced)
                    self.trouble(self.replaced ? Self.replacedWords : Self.untaken(said))
                }
            }
            guard let (sure, chats, blocks, copy, refused) = self.map({ ($0.sure, $0.chats, $0.newBlocked, $0.copy, $0.refuses) }) else { return }
            let (kept, filed) = await Self.away(queue) {
                // The copy first: when the app quits while the vault still waits for the person, what it closes isn't lost.
                let filed = (try? store.keep(networkSites: copy.isEmpty ? nil : Self.encode(copy))) != nil
                return (refused || (vault.map { $0.write(sure.isEmpty && chats.isEmpty && !blocks ? nil : Self.encode(sure, chats, blocks)) } ?? true), filed)
            }
            if kept, !refused { self?.stored = sure }
            if !kept {
                self?.refuses = true
                self?.trouble(Self.untaken(said))
            }
            else if !filed { self?.trouble("This project’s network settings could not be written to the settings folder.") }
        }
    }
    /// Keychain Access lists it by its service.
    static let replacedWords = "Another program has put an item of its own in place of \(appName)’s in the Keychain. Until you delete it, chats begin blocked and what you switch counts until \(appName) quits. "
        + "In Keychain Access, delete “\(NetworkKeychain().service)”, then start \(appName) again."
    private static func untaken(_ said: Said) -> String {
        switch said {
        case .project: "The Keychain did not take this project’s network settings. They count until \(appName) quits."
        case .chat: "The Keychain did not take what you switched for this chat. After \(appName) quits, only what is blocked in its settings folder still counts."
        case .newChats: "The Keychain did not take Block Internet in New Chats. It is in \(appName)’s settings folder alone, where another program could change it."
        }
    }
    /// The conversations stand beside the projects, whose names are folders: `chat`, the harness, the conversation and its folder.
    private nonisolated static let chatMark = "chat\u{0}", newMark = "new chats"
    private nonisolated static func encode(_ projects: [String: ProjectNetwork], _ chats: [String: HeldChat] = [:], _ newBlocked: Bool = false) -> Data? {
        var all = projects.merging(chats.map { (chatMark + $0.key + "\u{0}" + $0.value.folder, $0.value.network) }) { mine, _ in mine }
        if newBlocked { all[newMark] = ProjectNetwork(blocked: true) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(all)
    }
    private nonisolated static func decode(_ data: Data) -> (projects: [String: ProjectNetwork], chats: [String: HeldChat], newBlocked: Bool)? {
        guard let all = try? JSONDecoder().decode([String: ProjectNetwork].self, from: data) else { return nil }
        var chats: [String: HeldChat] = [:]
        for (key, network) in all where key.hasPrefix(chatMark) {
            let parts = key.dropFirst(chatMark.count).split(separator: "\u{0}", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, parts[2].hasPrefix("/"), !network.sound.isEmpty else { continue }
            chats[ChatSwitches.key(parts[0], parts[1])] = HeldChat(folder: parts[2], network: network.sound)
        }
        return (all.filter { $0.key.hasPrefix("/") && printable($0.key) }.mapValues(\.sound), chats, all[newMark]?.blocked == true)
    }
    /// The same record with nothing in it that is let through.
    nonisolated static func withoutPasses(_ data: Data) -> Data? {
        guard let (projects, chats, newBlocked) = decode(data) else { return nil }
        return encode(projects.mapValues(\.filed), chats.mapValues { HeldChat(folder: $0.folder, network: $0.network.filed) }, newBlocked)
    }
    /// For the Terminal menu, whose chats can't be kept off anything: whether the vault says that a conversation is, or without a
    /// name one of the harness in a folder. It has a program of its own, which waits for the answer but not for the person: nil
    /// when there is none in time, or the vault can't be read.
    @concurrent nonisolated static func holds(_ tool: String, _ session: String, folder: String, vault: any NetworkVault = NetworkKeychain(), within limit: Duration = .seconds(3)) async -> Bool? {
        switch await answer(vault, within: limit) {
        case .empty: return false
        case .holds(let data):
            guard let chats = decode(data)?.chats else { return nil }
            return session.isEmpty ? chats.contains { $0.key.hasPrefix(ChatSwitches.key(tool, "")) && $0.value.folder == folder } : chats[ChatSwitches.key(tool, session)] != nil
        case .refused, .replaced, nil: return nil
        }
    }
    /// The same of a new chat in a folder, for which its project may close something.
    @concurrent nonisolated static func holdsNew(in folder: String, vault: any NetworkVault = NetworkKeychain(), within limit: Duration = .seconds(3)) async -> Bool? {
        switch await answer(vault, within: limit) {
        case .empty: false
        case .holds(let data): decode(data).map { closes(folder, in: $0.projects) }
        case .refused, .replaced, nil: nil
        }
    }
    /// And whether new chats are to begin blocked, wherever they are.
    @concurrent nonisolated static func holdsNewChats(vault: any NetworkVault = NetworkKeychain(), within limit: Duration = .seconds(3)) async -> Bool? {
        switch await answer(vault, within: limit) {
        case .empty: false
        case .holds(let data): decode(data)?.newBlocked
        case .refused, .replaced, nil: nil
        }
    }
    private nonisolated static func answer(_ vault: any NetworkVault, within limit: Duration) async -> NetworkVaultWord? {
        let word = Mutex<NetworkVaultWord?>(nil)
        DispatchQueue(label: "Network vault").async { let said = vault.read(); word.withLock { $0 = said } }
        let end = ContinuousClock.now + limit
        while word.withLock({ $0 }) == nil, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(10)) }
        return word.withLock { $0 }
    }
    private nonisolated static func read(_ place: URL) -> [String: ProjectNetwork] {
        guard let size = try? place.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4 << 20, let data = try? Data(contentsOf: place) else { return [:] }
        return decode(data)?.projects.mapValues(\.filed) ?? [:]
    }
}
