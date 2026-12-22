import Foundation
import Security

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
        var made = self, seen: [String: Bool] = [:]
        for site in list { if let name = NetSite.listed(site.name) { seen[name] = (seen[name] ?? true) && site.on } }
        made.sites = seen.isEmpty ? nil : seen.map { OwnSite(name: $0.key, on: $0.value) }.sorted { $0.name < $1.name }
        if made.lan != true { made.lan = nil }
        return made
    }
    /// What of it only closes: all that counts of one that another program may have written.
    var closing: ProjectNetwork {
        let off = list.filter { !$0.on }
        return ProjectNetwork(blocked: blocked == true ? true : nil, quiet: quiet == true ? true : nil, sites: off.isEmpty ? nil : off)
    }
    mutating func set(_ name: String, on: Bool) { sites = list.filter { $0.name != name } + [OwnSite(name: name, on: on)] }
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
}

/// One item in the login keychain, which the app alone may read without asking. Nothing of it is ever written to a log.
struct NetworkKeychain: NetworkVault {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: (Bundle.main.bundleIdentifier ?? appName) + ".network", kSecAttrAccount as String: "projects"]
    }
    func read() -> NetworkVaultWord {
        var asked = query, found: CFTypeRef?
        asked[kSecReturnData as String] = true
        asked[kSecMatchLimit as String] = kSecMatchLimitOne
        switch SecItemCopyMatching(asked as CFDictionary, &found) {
        case errSecSuccess: return (found as? Data).map(NetworkVaultWord.holds) ?? .refused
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

/// The projects' network settings. The vault's are the person's; the file beside them, in the settings folder, is a copy for
/// when the vault can't be read, and is never believed: only what it closes counts then, and the person is asked.
///
/// The vault is read once in a run, off the main thread, and not again by itself: a Keychain that asks would ask each time.
@MainActor @Observable final class NetworkBook {
    nonisolated static let file = "network-sites.json"
    /// Set by the app as it starts. Without one the vault is empty: no check gets to the person's Keychain by mistake.
    static var vault: (any NetworkVault)?

    enum Reading: Equatable { case reading, read, refused }
    /// Whether what was said of a project is in the vault: it is, it is on its way there (macOS may be asking the person), or the
    /// vault did not take it and it counts until the app quits.
    enum Keeping: Equatable { case kept, waiting, unkept }
    private(set) var reading = Reading.reading
    private var sure: [String: ProjectNetwork] = [:]
    private var copy: [String: ProjectNetwork] = [:]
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
        let (pending, early) = (pending, early)
        (self.pending, self.early) = ([], [:])
        switch word {
        case .empty: reading = .read
        case .refused: reading = .refused
        case .holds(let data):
            guard let found = Self.decode(data) else { reading = .refused; return }
            stored = found
            sure = found.merging(early) { there, _ in there }
            reading = .read
            // What the person said meanwhile is said of what was there.
            for (owner, change) in pending {
                guard found[owner] != nil, var made = sure[owner] else { continue }
                change(&made)
                made = made.sound
                sure[owner] = made
                copy[owner] = made.isEmpty ? nil : made
            }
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
    /// The whole of a doubted one, to be looked at: nothing goes by it.
    func doubted(_ folder: String) -> ProjectNetwork? {
        guard reading != .reading else { return nil }
        for path in [folder, ProjectInstructions.owner(folder)] {
            if sure[path] != nil { return nil }
            if let copy = copy[path], !copy.isEmpty { return copy }
        }
        return nil
    }

    /// Whether a folder's project closes anything, as the copy says: for the Terminal menu, which leaves the vault alone.
    nonisolated static func closes(_ folder: String, store: Store) -> Bool {
        let copy = read(store.file(file))
        guard !copy.isEmpty, let found = copy[folder] ?? copy[ProjectInstructions.owner(folder)] else { return false }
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
        if reading == .reading { pending.append((owner, change)); early[owner] = made }
        sure[owner] = made
        copy[owner] = made.isEmpty ? nil : made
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
    /// Until everything is written.
    func settled() async { await writing?.value }

    private func write() {
        let vault = vault, store = store, before = writing, first = first
        writing = Task { [weak self, queue] in
            await before?.value
            // The other projects' in the vault are to stay in it, so they are read first.
            await first?.value
            guard let (sure, copy, refused) = self.map({ ($0.sure, $0.copy, $0.refuses) }) else { return }
            let (kept, filed) = await Self.away(queue) {
                // The copy first: when the app quits while the vault still waits for the person, what it closes isn't lost.
                let filed = (try? store.keep(networkSites: copy.isEmpty ? nil : Self.encode(copy))) != nil
                return (refused || (vault.map { $0.write(sure.isEmpty ? nil : Self.encode(sure)) } ?? true), filed)
            }
            if kept, !refused { self?.stored = sure }
            if !kept {
                self?.refuses = true
                self?.trouble("The Keychain did not take this project’s network settings. They count until \(appName) quits.")
            }
            else if !filed { self?.trouble("This project’s network settings could not be written to the settings folder.") }
        }
    }
    private nonisolated static func encode(_ all: [String: ProjectNetwork]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(all)
    }
    private nonisolated static func decode(_ data: Data) -> [String: ProjectNetwork]? {
        (try? JSONDecoder().decode([String: ProjectNetwork].self, from: data)).map { $0.filter { $0.key.hasPrefix("/") && printable($0.key) }.mapValues(\.sound) }
    }
    private nonisolated static func read(_ place: URL) -> [String: ProjectNetwork] {
        guard let size = try? place.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4 << 20, let data = try? Data(contentsOf: place) else { return [:] }
        return decode(data) ?? [:]
    }
}
