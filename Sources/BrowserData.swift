import AppKit
import WebKit

// What a project's browser keeps of the sites it visited, and clearing it: from the pane, from Settings, and by
// the agent's `clear_data`. Every project folder has a website data store of its own (`BrowserHub.store(for:)`).

/// What is cleared, in three parts that mean three things: signed out, a fresh app state, fresh files.
enum WebsiteDataKind: String, CaseIterable, Sendable, Comparable {
    case cookies, storage, cache

    static func < (a: Self, b: Self) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
    static let cacheTypes: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
    /// WebKit's types of this kind.
    @MainActor var types: Set<String> {
        switch self {
        case .cookies: [WKWebsiteDataTypeCookies]
        case .cache: Self.cacheTypes
        // Everything else a site keeps, so that the three together are all there is, a later WebKit's types too.
        case .storage: WKWebsiteDataStore.allWebsiteDataTypes().subtracting([WKWebsiteDataTypeCookies]).subtracting(Self.cacheTypes)
        }
    }
    /// The checkbox's title and the line under it.
    var title: String { rawValue.capitalized }
    var line: String {
        switch self {
        case .cookies: "Signs you out."
        case .storage: "Local and session storage, IndexedDB, service workers."
        case .cache: "Copies of files, kept to load pages faster."
        }
    }
    @MainActor static func types(of kinds: Set<WebsiteDataKind>) -> Set<String> { kinds.reduce(into: Set()) { $0.formUnion($1.types) } }
    /// The kinds that WebKit's types fall in.
    static func kinds(of types: Set<String>) -> Set<WebsiteDataKind> {
        var kinds = Set<WebsiteDataKind>()
        if types.contains(WKWebsiteDataTypeCookies) { kinds.insert(.cookies) }
        if !types.isDisjoint(with: cacheTypes) { kinds.insert(.cache) }
        if !types.subtracting([WKWebsiteDataTypeCookies]).subtracting(cacheTypes).isEmpty { kinds.insert(.storage) }
        return kinds
    }
    /// The agent's `kinds`: cookies, storage, cache or all, separated by commas or blanks, in any case, and the names a
    /// model may use for them. Nil for a word it does not know. Nothing given is all three.
    static func parse(_ given: String?) -> Set<WebsiteDataKind>? {
        let words = (given ?? "").lowercased().split { $0 == "," || $0 == ";" || $0.isWhitespace }.map(String.init)
        guard !words.isEmpty else { return Set(allCases) }
        var kinds = Set<WebsiteDataKind>()
        for word in words {
            switch word {
            case "all", "everything", "and": if word != "and" { kinds.formUnion(allCases) }
            case "cookie", "cookies": kinds.insert(.cookies)
            case "cache", "caches", "cached": kinds.insert(.cache)
            case "storage", "localstorage", "sessionstorage", "indexeddb", "idb", "serviceworker", "serviceworkers", "service", "workers",
                 "local", "session", "site", "data", "websql": kinds.insert(.storage)
            default: return nil
            }
        }
        return kinds.isEmpty ? nil : kinds
    }
    /// "cookies, storage and cache", in the fixed order.
    static func words(_ kinds: [WebsiteDataKind]) -> String { BrowserSettings.listed(kinds.sorted().map(\.rawValue)) }
}

/// One site of a project's store, as WebKit files it: `localhost`, `example.com`.
struct BrowserSiteData: Identifiable, Sendable, Equatable {
    let name: String
    let kinds: Set<WebsiteDataKind>
    var id: String { name }
    /// "Cookies, Storage"
    var kept: String { kinds.sorted().map(\.title).joined(separator: ", ") }
}

/// What a clear did, for the pane, the reply and the Settings row.
struct BrowserCleared: Sendable, Equatable {
    var sites: [String] = []
    var kinds: [WebsiteDataKind] = []
    /// Tabs that reloaded.
    var reloaded = 0
    /// Stores cleared or deleted, for all projects.
    var projects = 0
    var nothing: Bool { sites.isEmpty || kinds.isEmpty }
    /// Cookies and storage hold sign-ins; the cache alone does not.
    var signsOut: Bool { kinds.contains(.cookies) || kinds.contains(.storage) }

    /// `Removed cookies and storage for localhost.`, `Removed cookies, storage and cache for 3 sites.`
    func sentence(site: String?) -> String {
        guard !nothing else { return site.map { "There was nothing to remove for \($0)." } ?? "This project's browser keeps no website data." }
        return "Removed \(WebsiteDataKind.words(kinds)) for \(sites.count == 1 ? sites[0] : "\(sites.count) sites")."
    }
    /// For Clear Website Data for All Projects.
    var allProjects: String {
        projects == 0 ? "No project's browser kept website data." : "Removed the website data of \(projects) project\(projects == 1 ? "" : "s")."
    }
}

/// A question to the person before the agent clears the data of a site beyond this Mac.
struct BrowserClearQuestion: Identifiable, Sendable, Equatable {
    let id = UUID()
    let sites: [String]
    let kinds: [WebsiteDataKind]
}

/// Where the projects' stores come from. The app's are WebKit's persistent stores by identifier. The checks' keep
/// nothing on disk and list only the stores they made.
@MainActor protocol BrowserStores: AnyObject {
    func store(_ id: UUID) -> WKWebsiteDataStore
    func identifiers() async -> [UUID]
    /// Deletes a store nothing uses any more. Throws while it is in use.
    func delete(_ id: UUID) async throws
}

@MainActor final class WebKitStores: BrowserStores {
    func store(_ id: UUID) -> WKWebsiteDataStore { WKWebsiteDataStore(forIdentifier: id) }
    func identifiers() async -> [UUID] { await WKWebsiteDataStore.allDataStoreIdentifiers }
    func delete(_ id: UUID) async throws { try await WKWebsiteDataStore.remove(forIdentifier: id) }
}

@MainActor final class MemoryStores: BrowserStores {
    private(set) var made: [UUID: WKWebsiteDataStore] = [:]
    /// Whether a tab uses a store, as WebKit knows: it refuses to delete one that is in use.
    var inUse: (UUID) -> Bool = { _ in false }
    func store(_ id: UUID) -> WKWebsiteDataStore {
        if let store = made[id] { return store }
        let store = WKWebsiteDataStore.nonPersistent()
        made[id] = store
        return store
    }
    func identifiers() async -> [UUID] { Array(made.keys) }
    func delete(_ id: UUID) async throws {
        if inUse(id) { throw CocoaError(.fileWriteNoPermission) }
        made[id] = nil
    }
}

/// `browser/stores.json`: the folder of each store, so that a store can be named after its project once the
/// folder is gone. Written whole, mode 0600.
struct BrowserStoreMap: Codable, Equatable {
    var version = 1
    var stores: [String: String] = [:]

    static let file = "stores.json"
    static func load(from folder: URL) -> BrowserStoreMap {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(file)),
              let map = try? JSONDecoder().decode(BrowserStoreMap.self, from: data) else { return BrowserStoreMap() }
        return map
    }
    func save(to folder: URL) throws {
        try BrowserHub.guarded(folder)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try BrowserPolicy.write(encoder.encode(self) + Data("\n".utf8), to: folder.appendingPathComponent(Self.file))
    }
}

/// One store in Settings › Browser for Agents › Website Data.
struct BrowserStoreEntry: Identifiable, Sendable, Equatable {
    enum Place: Sendable, Equatable { case project, notListed, gone, unknown }
    let id: UUID
    /// The project's folder, when it is known.
    let folder: String?
    let place: Place
    var sites: [BrowserSiteData]

    var name: String {
        guard let folder else { return "Unknown project" }
        return URL(fileURLWithPath: folder).lastPathComponent
    }
    /// What the row says after the name.
    var note: String {
        switch place {
        case .project: (folder as NSString?)?.abbreviatingWithTildeInPath ?? ""
        case .notListed: ((folder as NSString?)?.abbreviatingWithTildeInPath ?? "") + " · Not in your projects"
        case .gone: ((folder as NSString?)?.abbreviatingWithTildeInPath ?? "") + " · Folder is gone"
        case .unknown: String(id.uuidString.prefix(8))
        }
    }
}

extension BrowserHub {
    enum DataScope: Equatable, Sendable { case site(String), all }
    /// Who clears: the person reloads every tab of the project on those sites; an agent only its own chat's.
    enum Clearer: Equatable, Sendable { case person, agent(UUID) }

    /// The record a host's data is filed under: the one it is, or the longest it ends in after a dot.
    /// `foo.localhost` is `localhost`'s; `notexample.com` is not `example.com`'s.
    nonisolated static func record(for host: String, among names: [String]) -> String? {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        return names.filter { name in
            let name = name.lowercased()
            return host == name || host.hasSuffix("." + name)
        }.max { $0.count < $1.count }
    }
    /// The host of a site or address the agent gives: `localhost`, `localhost:5173`, `http://localhost:5173/login`.
    nonisolated static func host(of given: String) -> String? {
        let text = given.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let url = text.contains("://") ? URL(string: text) : URL(string: "http://" + text)
        guard let host = url?.host(percentEncoded: false), !host.isEmpty else { return nil }
        return host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }

    /// Every open tab of a project, in every chat.
    func tabs(ofProject project: String) -> [Record] {
        let key = Self.standard(project)
        return groups.values.flatMap(\.order).filter { Self.standard($0.tab.project) == key }
    }
    /// The sites a store keeps data of, by name.
    func websiteData(in store: WKWebsiteDataStore, project: String?) async -> [BrowserSiteData] {
        let session = sessionView(store, project: project)
        defer { withExtendedLifetime(session) {} }
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        return records.map { BrowserSiteData(name: $0.displayName, kinds: WebsiteDataKind.kinds(of: $0.dataTypes)) }
            .filter { !$0.kinds.isEmpty }.sorted { $0.name < $1.name }
    }
    /// The sites a project's browser keeps data of.
    func websiteData(of project: String) async -> [BrowserSiteData] {
        await websiteData(in: store(for: project), project: project)
    }
    /// A blank web view on a store that no tab uses: WebKit removes a site's data only while a view holds the
    /// store's session. It loads nothing and is never in a window.
    private func sessionView(_ store: WKWebsiteDataStore, project: String?) -> WKWebView? {
        if let project, !tabs(ofProject: project).isEmpty { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        return WKWebView(frame: .zero, configuration: configuration)
    }

    /// Clears one project's data, one clear of a project at a time: unregisters the service workers of its open pages
    /// of those sites, removes, then reloads by who asked, and leaves notes for the chats that did not.
    func clearData(of project: String, _ scope: DataScope, kinds: Set<WebsiteDataKind>, by clearer: Clearer) async -> BrowserCleared {
        let key = Self.standard(project)
        let previous = clearing[key]
        let work = Task { @MainActor [weak self] () -> BrowserCleared in
            _ = await previous?.value
            guard let self else { return BrowserCleared() }
            return await self.clearNow(key, scope, kinds, clearer)
        }
        clearing[key] = Task { _ = await work.value }
        return await work.value
    }

    private func clearNow(_ project: String, _ scope: DataScope, _ kinds: Set<WebsiteDataKind>, _ clearer: Clearer) async -> BrowserCleared {
        let store = store(for: project)
        let session = sessionView(store, project: project)
        defer { withExtendedLifetime(session) {} }
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let chosen = switch scope {
        case .site(let name): records.filter { $0.displayName.lowercased() == name.lowercased() }
        case .all: records
        }
        let present = chosen.reduce(into: Set<WebsiteDataKind>()) { $0.formUnion(WebsiteDataKind.kinds(of: $1.dataTypes)) }.intersection(kinds)
        var cleared = BrowserCleared(sites: chosen.map(\.displayName).sorted(), kinds: present.sorted())
        guard !cleared.nothing else { return BrowserCleared() }
        let names = cleared.sites
        let affected = tabs(ofProject: project).filter { record in
            guard let url = record.page.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
            return scope == .all || Self.record(for: url.host(percentEncoded: false) ?? "", among: names) != nil
        }
        // A service worker outlives the removal of its registration's data, and would serve the old pages again.
        if kinds.contains(.storage) {
            for record in affected { await unregister(record) }
        }
        let types = WebsiteDataKind.types(of: kinds)
        switch scope {
        case .site: await store.removeData(ofTypes: types, for: chosen)
        case .all: await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        }
        let what = WebsiteDataKind.words(cleared.kinds), whom = names.count == 1 ? names[0] : "\(names.count) sites"
        var reloaded: [UUID: Int] = [:]
        for record in affected {
            let mine: Bool = switch clearer {
            case .person: true
            case .agent(let chat): record.chat == chat
            }
            guard mine, isOpen(record) else { continue }
            if clearer == .person { record.personal += 1 }
            try? await record.page.reload(timeout: .seconds(20))
            if clearer == .person { record.personal = max(0, record.personal - 1) }
            reloaded[record.chat, default: 0] += 1
        }
        cleared.reloaded = reloaded.values.reduce(0, +)
        // The chats that did not ask hear of it in their next reply.
        let others = Set(affected.map(\.chat))
        for chat in others {
            switch clearer {
            case .person:
                let count = reloaded[chat] ?? 0
                note(chat, "Meanwhile the person cleared this project's \(what) for \(whom)" + (cleared.signsOut ? ": sign-ins there are gone. " : ". ")
                     + (count > 1 ? "\(count) tabs reloaded: take a new snapshot in each before you act there." : "The page reloaded: take a new snapshot."))
            case .agent(let asker) where asker != chat:
                step(chat, .clearData, "Website data of \(whom) cleared from another chat", ok: true)
                note(chat, "Meanwhile another chat of this project cleared the \(what) of \(whom)"
                     + (cleared.signsOut ? ": sign-ins there are gone. Reload the page if it still looks signed in." : "."))
            case .agent: break
            }
        }
        revision += 1
        return cleared
    }
    /// A line the chat's agent reads at the end of its next reply, at most three waiting.
    func note(_ chat: UUID, _ line: String) {
        var list = notes[chat] ?? []
        list.append(line)
        notes[chat] = Array(list.suffix(3))
    }
    /// Unregisters the page's service workers, in the scripts' own world. A page that does not answer in two seconds
    /// does not hold the clear up.
    private func unregister(_ record: Record) async {
        let page = record.page
        let script = Task { @MainActor in
            _ = try? await page.evaluate(Self.unregistering, arguments: [:], in: PageScripts.world)
        }
        let timer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            script.cancel()
        }
        await script.value
        timer.cancel()
    }
    nonisolated static let unregistering = """
        if (!navigator.serviceWorker) return 0;
        const all = await navigator.serviceWorker.getRegistrations();
        await Promise.all(all.map(r => r.unregister()));
        return all.length;
        """

    /// Clear Website Data for All Projects: a store a tab uses is cleared and its tabs reload; any other is deleted whole.
    func clearAllProjects() async -> BrowserCleared {
        var result = BrowserCleared()
        for id in await allStores() {
            let folder = storeFolder(id)
            if let folder, !tabs(ofProject: folder).isEmpty {
                let cleared = await clearData(of: folder, .all, kinds: Set(WebsiteDataKind.allCases), by: .person)
                if !cleared.nothing { result.projects += 1 }
                result.reloaded += cleared.reloaded
            } else if await removeStore(id) {
                result.projects += 1
            }
        }
        revision += 1
        return result
    }
    /// The identifiers of every store: WebKit's, and those this hub made.
    func allStores() async -> [UUID] {
        let made = stores.keys.map { Self.identifier(for: $0) }
        var all = await backing.identifiers()
        for id in made where !all.contains(id) { all.append(id) }
        return all
    }
    /// A store's project folder: from the stores this hub made, else from `stores.json`.
    func storeFolder(_ id: UUID, known: [String] = []) -> String? {
        if let key = stores.keys.first(where: { Self.identifier(for: $0) == id }) { return key }
        if let folder = savedStores().stores[id.uuidString] { return folder }
        return known.map(Self.standard).first { Self.identifier(for: $0) == id }
    }
    /// Deletes a whole store, with what the per-site path cannot reach. A store a tab uses is emptied instead.
    /// True when it held anything.
    @discardableResult
    func removeStore(_ id: UUID) async -> Bool {
        let folder = storeFolder(id)
        if let folder, !tabs(ofProject: folder).isEmpty {
            return await !clearData(of: folder, .all, kinds: Set(WebsiteDataKind.allCases), by: .person).nothing
        }
        // What it holds, read before it goes, and the store let go of: WebKit deletes only a store nobody holds.
        let held = await held(id)
        if let folder { stores[Self.standard(folder)] = nil }
        do {
            try await backing.delete(id)
        } catch {
            // A chat that started meanwhile uses it: it is emptied instead.
            let store = backing.store(id)
            let session = sessionView(store, project: folder)
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            withExtendedLifetime(session) {}
        }
        if var map = filesFolder.map({ _ in savedStores() }), map.stores[id.uuidString] != nil, let folder = filesFolder {
            map.stores[id.uuidString] = nil
            storeMap = map
            try? map.save(to: folder)
        }
        revision += 1
        return held
    }
    /// Whether a store holds anything. Read without a web view, so that nothing holds the store when it goes.
    private func held(_ id: UUID) async -> Bool {
        await !backing.store(id).dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()).isEmpty
    }
    /// Every store, for Settings › Browser for Agents › Website Data: its folder, whether that is one of the person's
    /// projects or gone, and its sites. `known` are the folders the app knows, for stores `stores.json` does not name.
    func storeEntries(known: [String]) async -> [BrowserStoreEntry] {
        let projects = Set(known.map(Self.standard))
        var entries: [BrowserStoreEntry] = []
        for id in await allStores() {
            let folder = storeFolder(id, known: known)
            let place: BrowserStoreEntry.Place = if let folder {
                !FileManager.default.fileExists(atPath: folder) ? .gone : projects.contains(Self.standard(folder)) ? .project : .notListed
            } else {
                .unknown
            }
            let store = folder.map { store(for: $0) } ?? backing.store(id)
            let sites = await websiteData(in: store, project: folder)
            // An empty store is worth a row only when its folder is gone or unknown: it is still on disk.
            guard !sites.isEmpty || [.gone, .unknown].contains(place) else { continue }
            entries.append(BrowserStoreEntry(id: id, folder: folder, place: place, sites: sites))
        }
        let order: [BrowserStoreEntry.Place] = [.project, .notListed, .gone, .unknown]
        return entries.sorted {
            ($0.place == $1.place) ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                : order.firstIndex(of: $0.place)! < order.firstIndex(of: $1.place)!
        }
    }
    /// `stores.json`, read once the hub has started.
    func savedStores() -> BrowserStoreMap {
        if let storeMap { return storeMap }
        guard let files = filesFolder else { return BrowserStoreMap() }
        let map = BrowserStoreMap.load(from: files)
        storeMap = map
        return map
    }
    /// Notes the store of a folder in `stores.json`, once, when the hub has started.
    func remember(store folder: String) {
        guard let files = filesFolder else { return }
        var map = savedStores()
        let id = Self.identifier(for: folder).uuidString
        guard map.stores[id] != folder else { return }
        map.stores[id] = folder
        storeMap = map
        try? map.save(to: files)
    }

    // MARK: The agent's clear_data

    /// `clear_data`: this project's cookies, storage and cache for a site, or every site. A site beyond this Mac is
    /// asked about first. It never reaches another project's store: the project is the chat's.
    func clearDataCommand(_ arguments: BrowserArguments, _ chat: OpenChat, _ tab: Record?, _ say: Speech) async throws -> Outcome {
        guard let kinds = WebsiteDataKind.parse(arguments.kinds) else {
            throw Stop(.badRequest, "kinds takes cookies, storage, cache or all, such as cookies,storage.")
        }
        let project = chat.folder
        let names = await websiteData(of: project)
        let scope: DataScope, shown: String
        if arguments.all == true {
            scope = .all
            shown = "every site"
        } else {
            let given = Self.word(arguments.site)
            guard let host = given.flatMap(Self.host(of:)) ?? tab?.page.url.flatMap({ $0.host(percentEncoded: false) }) else {
                if let given { throw Stop(.badRequest, "\(Self.quoted(given, 60)) is not a site. Give one like localhost or example.com.") }
                throw Stop(.failed, "No page is open. Name a site, such as site localhost, or use all for every site of this project.")
            }
            guard let name = Self.record(for: host, among: names.map(\.name)) else {
                return Outcome("This project's browser keeps no cookies, storage or cache for \(host). Nothing was removed.",
                               step: "Nothing to clear for \(Self.clip(host, 60))")
            }
            scope = .site(name)
            shown = name
        }
        let chosen = names.filter { scope == .all || scope == .site($0.name) }
        guard !chosen.isEmpty, !chosen.allSatisfy({ $0.kinds.isDisjoint(with: kinds) }) else {
            return Outcome(scope == .all ? "This project's browser keeps no website data. Nothing was removed."
                                         : "This project's browser keeps no \(WebsiteDataKind.words(Array(kinds))) for \(shown). Nothing was removed.",
                           step: "Nothing to clear for \(Self.clip(shown, 60))")
        }
        // Sites beyond this Mac: the person says whether, all or nothing.
        let remote = chosen.map(\.name).filter { name in
            URL(string: "http://\(name.contains(":") ? "[\(name)]" : name)/").map { !BrowserPolicy.local($0, project: project) } ?? true
        }
        if !remote.isEmpty {
            let present = chosen.reduce(into: Set<WebsiteDataKind>()) { $0.formUnion($1.kinds) }.intersection(kinds)
            let allowed = await askClear(chat, BrowserClearQuestion(sites: remote, kinds: present.sorted()))
            // The person took the browser over while it asked: nothing is cleared, and the reply says they have it.
            if Task.isCancelled, owner(of: chat.id) == .user { throw CancellationError() }
            guard allowed else {
                let sites = BrowserSettings.listed(remote)
                step(chat.id, .clearData, "Not allowed to clear \(Self.clip(sites, 60))", ok: false, tab: tab?.name ?? "")
                throw Stop(.blocked, "The person did not allow clearing the data of \(sites). Do not clear it another way; ask the person if you need it.",
                           logged: true)
            }
        }
        let cleared = await clearData(of: project, scope, kinds: kinds, by: .agent(chat.id))
        guard !cleared.nothing else {
            return Outcome("This project's browser keeps no website data for \(shown). Nothing was removed.", step: "Nothing to clear for \(Self.clip(shown, 60))")
        }
        var lines = [String(cleared.sentence(site: nil).dropLast()) + " from this project's browser."]
        if case .site(let name) = scope { lines[0] += " Every port of \(name) shares them." }
        switch cleared.reloaded {
        case 0: break
        case 1: lines.append("The page reloaded: take a new snapshot.")
        default: lines.append("\(cleared.reloaded) tabs reloaded: take a new snapshot in each before you act there.")
        }
        let summary = scope == .all ? "Cleared all website data of this project (\(cleared.sites.count) site\(cleared.sites.count == 1 ? "" : "s"))"
            : "Cleared \(WebsiteDataKind.words(cleared.kinds)) for \(Self.clip(shown, 60))"
        return Outcome(lines.joined(separator: "\n"), step: summary)
    }

    /// Asks the person in the pane, which shows. Two minutes without an answer is no.
    private func askClear(_ chat: OpenChat, _ question: BrowserClearQuestion) async -> Bool {
        concludeClear(chat.id, false)
        clearQuestions[chat.id] = question
        shown.insert(chat.id)
        let patience = patience, id = question.id
        clearExpiry[chat.id] = Task { [weak self] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let self, self.clearQuestions[chat.id]?.id == id else { return }
            self.concludeClear(chat.id, false)
        }
        // Taking the browser over stops the command that asks: the question goes with it.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { clearWaiters[chat.id, default: []].append($0) }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, self.clearQuestions[chat.id]?.id == id else { return }
                self.concludeClear(chat.id, false)
            }
        }
    }
    /// The person's Clear or Don't Clear, or no once the chat closes or the browser goes off.
    func decideClear(_ chat: UUID, _ clear: Bool) { concludeClear(chat, clear) }
    func concludeClear(_ chat: UUID, _ clear: Bool) {
        clearExpiry.removeValue(forKey: chat)?.cancel()
        clearQuestions[chat] = nil
        for waiter in clearWaiters.removeValue(forKey: chat) ?? [] { waiter.resume(returning: clear) }
    }
}
