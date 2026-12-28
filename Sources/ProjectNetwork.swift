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
        let old = list.first { $0.name == name }
        var pass = pass.joined(old?.pass)
        if old?.on == false { pass.shut = true }
        sites = list.filter { $0.name != name } + [OwnSite(name: name, on: true, pass: pass)]
    }
    /// As `ChatSites.takeBack`.
    mutating func takeBack(_ name: String) {
        guard let pass = list.first(where: { $0.name == name })?.pass else { return }
        sites = list.filter { $0.name != name } + [OwnSite(name: name, on: !pass.shut)]
    }
    mutating func remove(_ name: String) { sites = list.filter { $0.name != name } }
}

/// What the app keeps for itself of the projects' lists, where the programs of a chat don't write: any of them can write in
/// the settings folder, also with Block Internet, which holds only the network.
protocol NetworkVault: Sendable {
    func read() -> NetworkVaultWord
    /// Nil takes it away. False when it was refused, or is locked now (`open`).
    func write(_ data: Data?) -> Bool
    /// Whether it can be read and written now, as far as it is known without asking for anything.
    var open: Bool { get }
}
extension NetworkVault { var open: Bool { true } }
enum NetworkVaultWord: Equatable, Sendable {
    case holds(Data)
    case empty
    /// Something is there and can't be read: the Keychain is locked, or the person said no.
    case refused
    /// Another program has put its own in the app's place. Nothing of it is read.
    case replaced
    /// Nobody can read there now, as while the screen is locked. That says nothing of what is there.
    case locked
    /// Something is there that another build of the app wrote. macOS would ask the person whether this one may read it, and this program has
    /// it ask nothing.
    case sealed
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
    /// The vault is locked: it is read, or written, as soon as it is open (`opened`). What was read before still counts, and of what
    /// was not nobody knows.
    private(set) var locked = false
    /// Something was said that isn't written yet.
    private var unwritten = false
    @ObservationIgnored private var watching: Task<Void, Never>?
    /// How often it is looked whether the vault is open, while something waits for that.
    @ObservationIgnored var patience = Duration.seconds(10)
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
        defer { if word != .locked { answered() } }
        locked = word == .locked
        switch word {
        // As before: what was read stays, and what was not is still waited for.
        case .locked:
            (self.pending, self.early, self.chatsSaid, self.newSaid) = (pending, early, chatsSaid, newSaid)
            waitForOpen()
        case .empty: reading = .read
        case .refused, .replaced, .sealed:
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
    var keepingChats: Keeping { refuses || reading == .refused ? .unkept : unwritten ? .waiting : .kept }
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
        while reading == .reading, !locked, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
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
                if again == .locked { self.locked = true } else if again != .refused, again != .replaced { self.heard(again) } else {
                    (self.refuses, self.replaced) = (true, again == .replaced)
                    self.trouble(self.replaced ? Self.replacedWords : Self.untaken(said))
                }
            }
            guard let (sure, chats, blocks, copy, refused) = self.map({ ($0.sure, $0.chats, $0.newBlocked, $0.copy, $0.refuses) }) else { return }
            let waits = vault != nil && (self?.reading == .reading || self?.locked == true)
            let (kept, filed, open) = await Self.away(queue) { Self.put((sure, chats, blocks), copy: copy, in: vault, store, refused: refused, waits: waits) }
            guard open else {
                guard let self else { return }
                (self.locked, self.unwritten) = (true, true)
                self.waitForOpen()
                if !filed { self.trouble(Self.unfiled) }
                return
            }
            self?.unwritten = false
            if kept, !refused { self?.stored = sure }
            if !kept {
                self?.refuses = true
                self?.trouble(Self.untaken(said))
            }
            else if !filed { self?.trouble(Self.unfiled) }
        }
    }
    /// `kept`: the vault has it. `filed`: so has the file. `open`: the vault was there to be asked.
    private nonisolated static func put(_ all: (sure: [String: ProjectNetwork], chats: [String: HeldChat], newBlocked: Bool), copy: [String: ProjectNetwork], in vault: (any NetworkVault)?, _ store: Store,
                                        refused: Bool, waits: Bool) -> (kept: Bool, filed: Bool, open: Bool) {
        // The copy first: when the app quits while the vault still waits for the person, what it closes isn't lost.
        let filed = (try? store.keep(networkSites: copy.isEmpty ? nil : encode(copy))) != nil
        guard let vault else { return (true, filed, true) }
        if refused { return (true, filed, true) }
        guard !waits, vault.open else { return (false, filed, false) }
        let nothing = all.sure.isEmpty && all.chats.isEmpty && !all.newBlocked
        let kept = vault.write(nothing ? nil : encode(all.sure, all.chats, all.newBlocked))
        // It may have been locked in the meantime.
        return (kept, filed, kept || vault.open)
    }
    /// Reads what could not be read, and writes what was said meanwhile, once the vault is open. Nobody is asked to open it.
    private func waitForOpen() {
        guard watching == nil, let vault else { return }
        watching = Task { [weak self, queue] in
            while !Task.isCancelled {
                guard let patience = self?.patience else { return }
                try? await Task.sleep(for: patience)
                guard await Self.away(queue, { vault.open }) else { continue }
                await self?.opened()
                guard let self, self.locked else { return }
            }
        }
    }
    private func opened() async {
        guard let vault else { return }
        if reading == .reading {
            let word = await Self.away(queue) { vault.read() }
            guard word != .locked else { return }
            watching = nil
            heard(word)
        } else { (watching, locked) = (nil, false) }
        if unwritten { write() }
    }
    private static let unfiled = "This project’s network settings could not be written to the settings folder."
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
    @concurrent nonisolated static func holds(_ tool: String, _ session: String, folder: String, vault: any NetworkVault = NetworkBook.menu, within limit: Duration = .seconds(3)) async -> Bool? {
        switch await answer(vault, within: limit) {
        case .empty: return false
        case .holds(let data):
            guard let chats = decode(data)?.chats else { return nil }
            return session.isEmpty ? chats.contains { $0.key.hasPrefix(ChatSwitches.key(tool, "")) && $0.value.folder == folder } : chats[ChatSwitches.key(tool, session)] != nil
        case .refused, .replaced, .locked, .sealed, nil: return nil
        }
    }
    /// The same of a new chat in a folder, for which its project may close something.
    @concurrent nonisolated static func holdsNew(in folder: String, vault: any NetworkVault = NetworkBook.menu, within limit: Duration = .seconds(3)) async -> Bool? {
        switch await answer(vault, within: limit) {
        case .empty: false
        case .holds(let data): decode(data).map { closes(folder, in: $0.projects) }
        case .refused, .replaced, .locked, .sealed, nil: nil
        }
    }
    /// And whether new chats are to begin blocked, wherever they are.
    @concurrent nonisolated static func holdsNewChats(vault: any NetworkVault = NetworkBook.menu, within limit: Duration = .seconds(3)) async -> Bool? {
        switch await answer(vault, within: limit) {
        case .empty: false
        case .holds(let data): decode(data)?.newBlocked
        case .refused, .replaced, .locked, .sealed, nil: nil
        }
    }
    /// Whether something is there that this program may not read. The menu says so then.
    @concurrent nonisolated static func unread(vault: any NetworkVault = NetworkBook.menu, within limit: Duration = .seconds(3)) async -> Bool {
        [.sealed, .replaced].contains(await answer(vault, within: limit))
    }
    /// What these four ask when nothing else is said. A check has a stand-in with nothing in it: none gets to a person's Keychain.
    #if TESTING
    nonisolated static var menu: any NetworkVault { Nothing() }
    private struct Nothing: NetworkVault {
        func read() -> NetworkVaultWord { .empty }
        func write(_ data: Data?) -> Bool { false }
    }
    #else
    nonisolated static var menu: any NetworkVault { NetworkKeychain() }
    #endif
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
