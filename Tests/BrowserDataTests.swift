import AppKit
import WebKit

// Clearing what a project's browser keeps: the words, the stores and their records, the agent's clear_data,
// a real page's storage, the pane's popover and the menu. Every store here is non-persistent: nothing is
// written to the person's website data.
extension Tests {
    static func browserData(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("data")
        let shop = root.appendingPathComponent("shop"), blog = root.appendingPathComponent("blog")
        for folder in [shop, blog] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        dataWords()
        try await dataStores(root, shop: shop, blog: blog)
        try await dataCommand(shop, blog: blog)
        try await dataLive(root)
        dataPane(shop)
    }

    /// A cookie for a site in a store, as a page of it would set one.
    static func seed(_ store: WKWebsiteDataStore, _ domain: String, _ name: String = "sid") async {
        let cookie = HTTPCookie(properties: [.domain: domain, .path: "/", .name: name, .value: "1", .expires: Date().addingTimeInterval(3600)])!
        await store.httpCookieStore.setCookie(cookie)
    }
    static func cookies(_ store: WKWebsiteDataStore) async -> [String] {
        await store.httpCookieStore.allCookies().map { $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.sorted()
    }

    /// The words, the tool's table entry, the settings rows.
    static func dataWords() {
        let all = WKWebsiteDataStore.allWebsiteDataTypes()
        let parts = WebsiteDataKind.allCases.map(\.types)
        check(parts.reduce(Set(), { $0.union($1) }) == all && parts[0].isDisjoint(with: parts[1]) && parts[1].isDisjoint(with: parts[2])
              && parts[0].isDisjoint(with: parts[2]),
              "Cookies, Storage and Cache are apart, and together they are every kind of data WebKit keeps")
        check(WebsiteDataKind.storage.types.isSuperset(of: [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeSessionStorage,
                                                             WKWebsiteDataTypeIndexedDBDatabases, WKWebsiteDataTypeServiceWorkerRegistrations,
                                                             WKWebsiteDataTypeFetchCache]),
              "Storage holds local and session storage, IndexedDB, service workers and the Cache API")
        check(WebsiteDataKind.kinds(of: [WKWebsiteDataTypeCookies, WKWebsiteDataTypeLocalStorage]) == [.cookies, .storage]
              && WebsiteDataKind.kinds(of: [WKWebsiteDataTypeDiskCache]) == [.cache],
              "WebKit's types fall in the three kinds")
        check(WebsiteDataKind.parse(nil) == Set(WebsiteDataKind.allCases) && WebsiteDataKind.parse("Cookies, storage") == [.cookies, .storage]
              && WebsiteDataKind.parse("localStorage") == [.storage] && WebsiteDataKind.parse("caches all") == Set(WebsiteDataKind.allCases)
              && WebsiteDataKind.parse("cookie;indexedDB") == [.cookies, .storage],
              "kinds reads commas or blanks, any case, the names a model may use, and all")
        check(WebsiteDataKind.parse("cash") == nil, "An unknown kind is refused")
        let names = ["localhost", "127.0.0.1", "example.com", "app.test"]
        check(BrowserHub.record(for: "localhost", among: names) == "localhost" && BrowserHub.record(for: "foo.localhost", among: names) == "localhost"
              && BrowserHub.record(for: "auth.example.com", among: names) == "example.com" && BrowserHub.record(for: "notexample.com", among: names) == nil
              && BrowserHub.record(for: "127.0.0.1", among: names) == "127.0.0.1",
              "A host's data is found under the record it ends in after a dot, and never under one it merely ends with")
        check(BrowserHub.host(of: "localhost:5173") == "localhost" && BrowserHub.host(of: "http://localhost:3000/login") == "localhost"
              && BrowserHub.host(of: "Example.COM") == "example.com" && BrowserHub.host(of: " ") == nil,
              "A site is read from a host, a host and port, or a whole address")
        check(BrowserCleared(sites: ["a", "b", "c"], kinds: [.cookies, .storage]).sentence(site: nil) == "Removed cookies and storage for 3 sites."
              && BrowserCleared(sites: ["localhost"], kinds: [.cookies, .storage, .cache]).sentence(site: "localhost") == "Removed cookies, storage and cache for localhost."
              && BrowserCleared().sentence(site: "localhost") == "There was nothing to remove for localhost."
              && BrowserCleared().sentence(site: nil) == "This project's browser keeps no website data.",
              "What was removed is said in one sentence, the kinds in a fixed order")
        check(BrowserCleared(projects: 6).allProjects == "Removed the website data of 6 projects."
              && BrowserCleared().allProjects == "No project's browser kept website data.",
              "Clearing every project says how many had any")

        let tools = BrowserTool.all.map(\.command)
        let tool = BrowserTool.all.first { $0.command == .clearData }
        check(tools.firstIndex(of: .clearData) == tools.firstIndex(of: .eval).map { $0 + 1 } && tool?.positional == ["site"]
              && tool?.parameters.map(\.name) == ["site", "kinds", "all", "tab"] && tool?.command.toolName == "browser_clear_data",
              "browser_clear_data follows eval, takes a site first, and kinds, all and tab")
        check(BrowserHub.changing.contains(.clearData), "Clearing waits while the person has the browser")
        check(BrowserStepRow.symbol(.clearData) == "eraser", "A clear's step has an eraser")

        let row = SettingsCatalog.rows.first { $0.id == "website-data" }
        check(row?.pane == .browser && row?.section == "Sites" && row?.title == "Website Data" && row?.help == WebsiteDataControl.help,
              "Settings › Browser for Agents has Website Data, under the allowed sites")
        for words in ["cookies", "IndexedDB", "clear cache", "Clear Website Data"] {
            check(SettingsCatalog.search(words).flatMap(\.rows).contains { $0.id == "website-data" },
                  "Searching Settings for \(words) finds the website data")
        }
        check(ResetControl.message.contains("website data"), "Reset to Defaults says the website data stays")
        check(WebsiteDataSheet.question == "Clear Website Data for All Projects?" && WebsiteDataSheet.message.contains("Safari"),
              "Clearing every project asks first, and says the person's own browsers keep theirs")
    }

    /// Real non-persistent stores, no pages.
    static func dataStores(_ root: URL, shop: URL, blog: URL) async throws {
        let config = Store(root.appendingPathComponent("config"))
        let hub = BrowserHub(persistent: false)
        hub.start(store: config, helper: nil, resources: nil, chats: { [] })
        defer { hub.stop() }
        let shopStore = hub.store(for: shop.path), blogStore = hub.store(for: blog.path)
        let memory = hub.backing as? MemoryStores
        let shopID = BrowserHub.identifier(for: shop.path), blogID = BrowserHub.identifier(for: blog.path)
        check(!shopStore.isPersistent && memory?.made[shopID] === shopStore && hub.store(for: shop.path + "/") === shopStore,
              "The checks' stores keep nothing on disk, and each folder has one")
        let map = BrowserStoreMap.load(from: BrowserHub.files(in: config))
        let mode = (try? FileManager.default.attributesOfItem(atPath: BrowserHub.files(in: config).appendingPathComponent(BrowserStoreMap.file).path))?[.posixPermissions] as? Int
        check(map.stores[shopID.uuidString] == BrowserHub.standard(shop.path) && map.stores[blogID.uuidString] == BrowserHub.standard(blog.path)
              && mode == 0o600,
              "browser/stores.json names the folder of each store, readable by the person alone")

        await seed(shopStore, "localhost")
        await seed(shopStore, ".example.com")
        await seed(shopStore, "github.com")
        await seed(blogStore, "localhost")
        let sites = await hub.websiteData(of: shop.path)
        check(sites.map(\.name) == ["example.com", "github.com", "localhost"] && sites.allSatisfy { $0.kinds == [.cookies] },
              "A project's browser lists its sites and what it keeps of each: \(sites.map(\.name))")

        // One site of one project, with no tab open: a blank web view holds the store's session meanwhile.
        var cleared = await hub.clearData(of: shop.path, .site("localhost"), kinds: [.cookies], by: .person)
        check(cleared.sites == ["localhost"] && cleared.kinds == [.cookies] && cleared.reloaded == 0, "The clear says what it removed")
        var shopJar = await cookies(shopStore), blogJar = await cookies(blogStore)
        check(shopJar == ["example.com", "github.com"] && blogJar == ["localhost"],
              "Clearing one site of one project leaves its other sites and every other project's store as they were")
        cleared = await hub.clearData(of: shop.path, .site("localhost"), kinds: [.cookies], by: .person)
        check(cleared.nothing, "A site with nothing left has nothing to clear")
        cleared = await hub.clearData(of: shop.path, .all, kinds: Set(WebsiteDataKind.allCases), by: .person)
        shopJar = await cookies(shopStore)
        blogJar = await cookies(blogStore)
        check(cleared.sites.count == 2 && cleared.projects == 0 && shopJar.isEmpty && blogJar == ["localhost"],
              "All sites empties the project's store and no other")

        // Naming the stores.
        let gone = root.appendingPathComponent("gone")
        let goneStore = hub.store(for: gone.path)
        await seed(goneStore, "localhost")
        let stray = memory?.store(UUID()) ?? WKWebsiteDataStore.nonPersistent()
        await seed(stray, "localhost")
        let hashed = root.appendingPathComponent("hashed")
        try FileManager.default.createDirectory(at: hashed, withIntermediateDirectories: true)
        await seed(memory!.store(BrowserHub.identifier(for: hashed.path)), "localhost")
        let entries = await hub.storeEntries(known: [blog.path, hashed.path])
        check(entries.first { $0.id == BrowserHub.identifier(for: gone.path) }?.place == .gone,
              "A store whose folder is gone says so")
        check(entries.contains { $0.place == .unknown && $0.name == "Unknown project" && $0.folder == nil },
              "A store no folder is known for is an unknown project")
        check(entries.first { $0.id == BrowserHub.identifier(for: hashed.path) }.map { $0.place == .project && $0.name == "hashed" } == true,
              "A store not in the map is named after the known folder it was made for")
        check(entries.first { $0.id == blogID }?.sites.map(\.name) == ["localhost"] && !entries.contains { $0.id == shopID },
              "A project's store with data is listed with its sites, and an empty one is not")

        // A whole store.
        let held = await hub.removeStore(BrowserHub.identifier(for: gone.path))
        check(held, "Removing a store says it held something")
        let left = await memory!.identifiers()
        check(!left.contains(BrowserHub.identifier(for: gone.path))
              && BrowserStoreMap.load(from: BrowserHub.files(in: config)).stores[BrowserHub.identifier(for: gone.path).uuidString] == nil,
              "A removed store is gone, from the map too")
        let fresh = await cookies(hub.store(for: gone.path))
        check(fresh.isEmpty, "The next store of that folder is new and empty")

        // A store a tab uses cannot be deleted: it is emptied instead.
        memory?.inUse = { $0 == blogID }
        let emptied = await hub.removeStore(blogID)
        blogJar = await cookies(blogStore)
        check(emptied && blogJar.isEmpty && memory?.made[blogID] === blogStore,
              "A store in use is emptied instead of deleted")
        memory?.inUse = { _ in false }

        // Every project.
        await seed(shopStore, "localhost")
        let every = await hub.clearAllProjects()
        let remaining = await memory!.identifiers()
        shopJar = await cookies(hub.store(for: shop.path))
        check(every.projects >= 2 && shopJar.isEmpty, "Clearing every project removes every store's data: \(every.projects)")
        check(remaining.isEmpty, "and deletes the stores no tab uses")
    }

    /// The agent's clear_data, through the hub with stand-in pages.
    static func dataCommand(_ shop: URL, blog: URL) async throws {
        let bench = HubBench(shop)
        let hub = bench.hub, id = bench.chat.id
        bench.verdicts["github.com"] = .allow
        bench.sites["https://github.com"] = "GitHub"
        bench.sites["http://localhost:3000"] = "Other"
        var reply = await bench.send(.clearData)
        check(reply.error == .failed && reply.text.contains("Name a site") && reply.text.contains("all"),
              "Without a page or a site, the agent is told to name one: \(reply.text)")
        check(!bench.steps.contains { $0.hasPrefix("Cleared") }, "and nothing is cleared")
        await bench.shop()
        let store = hub.store(for: shop.path)
        await seed(store, "localhost")
        let generation = bench.page.generation
        reply = await bench.send(.clearData)
        check(reply.ok && reply.text.hasPrefix("Removed cookies for localhost from this project's browser. Every port of localhost shares them.")
              && reply.text.contains("The page reloaded: take a new snapshot."),
              "The page's site is cleared and the agent is told to look again: \(reply.text)")
        var jar = await cookies(store)
        check(jar.isEmpty && bench.page.generation == generation + 1, "Its cookie is gone and the page reloaded")
        check(bench.steps.last == "Cleared cookies for localhost", "The step says what went: \(bench.steps.last ?? "")")
        reply = await bench.send(.clearData)
        check(reply.ok && reply.text.contains("keeps no") && reply.text.contains("Nothing was removed") && bench.page.generation == generation + 1,
              "Nothing there: nothing reloads: \(reply.text)")
        await seed(store, "localhost")
        reply = await bench.send(.clearData, BrowserArguments(site: "http://localhost:3000/login", kinds: "cookies"))
        jar = await cookies(store)
        check(reply.ok && reply.text.contains("for localhost") && jar.isEmpty, "A whole address on another port clears localhost")
        reply = await bench.send(.clearData, BrowserArguments(kinds: "cash"))
        check(reply.error == .badRequest && reply.text == "kinds takes cookies, storage, cache or all, such as cookies,storage.",
              "An unknown kind is refused with the words it takes")

        // The person has the browser, or it is off.
        await seed(store, "localhost")
        hub.takeOver(id)
        reply = await bench.send(.clearData)
        jar = await cookies(store)
        check(reply.error == .userControl && jar == ["localhost"], "Nothing is cleared while the person has the browser")
        hub.handBack(id)

        // A site beyond this Mac asks the person.
        await seed(store, "github.com")
        var asking = Task { await bench.send(.clearData, BrowserArguments(site: "github.com")) }
        check(await until { hub.clearQuestions[id] != nil }, "Clearing github.com asks the person")
        check(hub.clearQuestions[id]?.sites == ["github.com"] && hub.clearQuestions[id]?.kinds == [.cookies] && hub.shown.contains(id),
              "The question names the site and what it keeps, in the pane that shows")
        hub.decideClear(id, true)
        reply = await asking.value
        jar = await cookies(store)
        check(reply.ok && jar == ["localhost"] && hub.clearQuestions[id] == nil, "Clear lets it go on")
        // The person takes the browser over while the question waits: the question goes, and nothing is cleared, as the reply says.
        await seed(store, "github.com")
        asking = Task { await bench.send(.clearData, BrowserArguments(site: "github.com")) }
        check(await until { hub.clearQuestions[id] != nil }, "The question waits again")
        hub.takeOver(id)
        reply = await asking.value
        jar = await cookies(store)
        check(reply.error == .userControl && reply.text.contains("took over the browser while this ran") && hub.clearQuestions[id] == nil
              && jar == ["github.com", "localhost"], "Taking the browser over withdraws the question and clears nothing: \(reply.text)")
        hub.handBack(id)
        await seed(store, "github.com")
        asking = Task { await bench.send(.clearData, BrowserArguments(all: true)) }
        check(await until { hub.clearQuestions[id] != nil }, "Every site asks once when one is beyond this Mac")
        hub.decideClear(id, false)
        reply = await asking.value
        jar = await cookies(store)
        check(reply.error == .blocked && reply.text.hasPrefix("The person did not allow clearing the data of github.com.")
              && jar == ["github.com", "localhost"],
              "Don't Clear removes nothing, the sites on this Mac included: \(reply.text)")
        check(bench.steps.last == "Not allowed to clear github.com", "The step says it was not allowed")
        hub.patience = .milliseconds(50)
        reply = await bench.send(.clearData, BrowserArguments(site: "github.com"))
        check(reply.error == .blocked && hub.clearQuestions[id] == nil, "No answer is no")
        hub.patience = .seconds(120)
        reply = await bench.send(.clearData, BrowserArguments(site: "localhost", kinds: "cookies"))
        jar = await cookies(store)
        check(reply.ok && jar == ["github.com"] && hub.clearQuestions[id] == nil, "A site on this Mac clears without asking")

        // Another chat of the project, and one of another project.
        let other = OpenChat.still(folder: shop.path, model: "mini", tool: "claude", phase: .running)
        let elsewhere = OpenChat.still(folder: blog.path, model: "mini", tool: "claude", phase: .running)
        _ = await bench.send(.open, BrowserArguments(url: "localhost:5173"), for: other)
        _ = await bench.send(.open, BrowserArguments(url: "localhost:5173"), for: elsewhere)
        let otherPage = bench.pages[bench.pages.count - 2], elsewherePage = bench.page
        let otherGeneration = otherPage.generation, elsewhereGeneration = elsewherePage.generation
        await seed(store, "localhost")
        reply = await bench.send(.clearData)
        check(reply.ok && otherPage.generation == otherGeneration, "An agent's clear does not reload another chat's page")
        check(hub.steps[other.id]?.last?.summary == "Website data of localhost cleared from another chat", "That chat has a step about it")
        reply = await bench.send(.status, for: other)
        check(reply.text.hasSuffix("Meanwhile another chat of this project cleared the cookies of localhost: sign-ins there are gone. Reload the page if it still looks signed in."),
              "and its agent hears of it in its next reply: \(reply.text)")
        reply = await bench.send(.status, for: other)
        check(!reply.text.contains("Meanwhile"), "once")
        check(hub.steps[elsewhere.id]?.contains { $0.summary.contains("cleared") } != true && elsewherePage.generation == elsewhereGeneration,
              "A chat of another project hears nothing")
        await seed(store, "localhost")
        let mine = bench.page("t1")!.generation
        let person = await hub.clearData(of: shop.path, .site("localhost"), kinds: Set(WebsiteDataKind.allCases), by: .person)
        check(person.reloaded == 2 && bench.page("t1")!.generation == mine + 1 && otherPage.generation == otherGeneration + 1,
              "The person's clear reloads every chat's page of the site")
        reply = await bench.send(.status)
        check(reply.text.contains("Meanwhile the person cleared this project's cookies for localhost") && reply.text.hasSuffix("The page reloaded: take a new snapshot."),
              "and each agent hears of it: \(reply.text)")
        check(BrowserCleared(sites: ["localhost"], kinds: [.cookies]).signsOut && BrowserCleared(sites: ["localhost"], kinds: [.storage, .cache]).signsOut
              && !BrowserCleared(sites: ["localhost"], kinds: [.cache]).signsOut,
              "Cookies and storage hold sign-ins: a clear that found only the cache does not tell the agent its sign-ins are gone")

        // Closing the chat, and the browser going off, answer a waiting question with no.
        await seed(store, "github.com")
        asking = Task { await bench.send(.clearData, BrowserArguments(site: "github.com")) }
        check(await until { hub.clearQuestions[id] != nil }, "The question waits")
        hub.close(id)
        reply = await asking.value
        check(reply.error == .blocked && hub.clearQuestions[id] == nil && hub.notes[id] == nil, "Closing the chat is no, and leaves nothing behind")
        asking = Task { await bench.send(.clearData, BrowserArguments(site: "github.com"), for: other) }
        check(await until { hub.clearQuestions[other.id] != nil }, "Another question waits")
        var off = hub.policy
        off.enabled = false
        hub.update(off)
        reply = await asking.value
        jar = await cookies(store)
        check(reply.error == .blocked && hub.clearQuestions[other.id] == nil && jar == ["github.com"],
              "Switching the browser off is no")
        hub.close(other.id)
        hub.close(elsewhere.id)
    }

    /// A real page on a real non-persistent store, offscreen.
    static func dataLive(_ root: URL) async throws {
        let server = try EngineServer()
        server.put("/set", EngineServer.Page(body: """
            <!doctype html><title>Data</title><body>Data</body><script>
            document.cookie = "sid=1; path=/; max-age=3600";
            localStorage.setItem("kept", "yes");
            </script>
            """))
        server.put("/", EngineServer.Page(body: "<!doctype html><title>Data</title><body>Data</body>"))
        server.put("/worker", EngineServer.Page(body: "<!doctype html><title>Worker</title><body>Worker</body><script>navigator.serviceWorker.register('/sw.js')</script>"))
        server.put("/sw.js", EngineServer.Page(type: "text/javascript", body: "self.addEventListener('fetch', () => {});"))
        defer { server.stop() }
        let project = root.appendingPathComponent("live")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: project.path, model: "mini", tool: "codex", phase: .running)
        let tab = BrowserTab(chat: chat.id, project: project.path, store: hub.store(for: project.path), name: "t1")
        _ = hub.adopt(chat.id, tab, page: BrowserHub.TabPage(tab))
        defer { hub.close(chat.id) }
        try await tab.open(URL(string: "http://localhost:\(server.port)/set")!, timeout: .seconds(20))
        func read(_ script: String) async -> String? { try? await tab.evaluate("return String(\(script))", in: PageScripts.world) as? String }
        var set = false
        for _ in 0 ..< 100 where !set {
            set = await read("document.cookie") == "sid=1"
            if !set { try await Task.sleep(for: .milliseconds(100)) }
        }
        check(set, "The page keeps a cookie and storage")
        try await tab.open(URL(string: "http://localhost:\(server.port)/")!, timeout: .seconds(20))
        let sites = await hub.websiteData(of: project.path)
        check(sites.first { $0.name == "localhost" }.map { $0.kinds.isSuperset(of: [.cookies, .storage]) } == true,
              "What a page keeps on localhost is filed under localhost, whatever its port: \(sites.map { "\($0.name) \($0.kept)" })")
        let cookie = await hub.clearData(of: project.path, .site("localhost"), kinds: [.cookies], by: .person)
        let jar = await read("document.cookie"), kept = await read("localStorage.getItem('kept')")
        check(cookie.reloaded == 1 && jar == "" && kept == "yes",
              "Cookies alone go, the page reloads, and its storage stays")
        let removed = await hub.clearData(of: project.path, .site("localhost"), kinds: [.storage], by: .person)
        let gone = await read("localStorage.getItem('kept')")
        check(removed.kinds == [.storage] && removed.reloaded == 1 && gone == "null",
              "Storage goes from the open page too")

        // A service worker outlives the removal of its data unless it is unregistered first.
        try await tab.open(URL(string: "http://localhost:\(server.port)/worker")!, timeout: .seconds(20))
        let workers = "(await navigator.serviceWorker.getRegistrations()).length"
        var registered = false
        for _ in 0 ..< 100 where !registered {
            registered = await read(workers) == "1"
            if !registered { try await Task.sleep(for: .milliseconds(100)) }
        }
        check(registered, "The page registers a service worker")
        _ = await hub.clearData(of: project.path, .site("localhost"), kinds: [.storage], by: .person)
        // The reloaded page registers it again, after the check has looked.
        let after = await read(workers + " + ' ' + !!navigator.serviceWorker.controller")
        check(after?.hasSuffix(" false") == true, "After the clear and the reload no service worker controls the page: \(after ?? "nothing")")
    }

    /// The pane's popover and the menu, with no window.
    @MainActor static func dataPane(_ shop: URL) {
        let sites = [BrowserSiteData(name: "localhost", kinds: [.cookies, .storage]), BrowserSiteData(name: "github.com", kinds: [.cookies]),
                     BrowserSiteData(name: "example.com", kinds: [.cache]), BrowserSiteData(name: "app.test", kinds: [.storage])]
        let model = BrowserClearPopover.Model(site: BrowserClearPopover.Model.site(of: URL(string: "http://auth.localhost:5173/login")),
                                              sites: sites, project: shop.path)
        check(model.record == "localhost" && model.siteEnabled && model.siteKept == "Cookies, Storage"
              && model.allKept == "localhost, github.com and 2 more",
              "The popover offers the page's site and every site, with what each keeps")
        check(model.footnote(everySite: false) == "Every chat of shop shares this data. Its pages of localhost reload."
              && model.footnote(everySite: true) == "Every chat of shop shares this data. Its open pages reload.",
              "It says the project's chats share the data, and which pages reload")
        check(model.canClear(everySite: false, kinds: [.cookies]) && !model.canClear(everySite: false, kinds: [.cache])
              && !model.canClear(everySite: true, kinds: []) && model.canClear(everySite: true, kinds: [.cache]),
              "Clear is enabled only when there is something of the chosen kinds")
        check(BrowserClearPopover.Model.site(of: URL(fileURLWithPath: "/tmp/a.html")) == nil
              && BrowserClearPopover.Model.site(of: URL(string: "about:blank")) == nil,
              "A file or a blank page has no site of its own")
        check(!BrowserClearPopover.Model.startsWithEverySite(page: URL(string: "http://127.0.0.1:5199/help.html"),
                                                             sites: [BrowserSiteData(name: "127.0.0.1", kinds: [.cookies])], project: shop.path)
              && BrowserClearPopover.Model.startsWithEverySite(page: URL(string: "http://example.org/"), sites: sites, project: shop.path)
              && BrowserClearPopover.Model.startsWithEverySite(page: nil, sites: sites, project: shop.path),
              "The popover opens on the page's site when it keeps something, else on every site")
        let empty = BrowserClearPopover.Model(site: "localhost", sites: [], project: shop.path)
        check(empty.record == nil && !empty.canClear(everySite: true, kinds: Set(WebsiteDataKind.allCases)), "With no data, nothing can be cleared")
        check(BrowserSiteButton.help(URL(string: "http://localhost:5173")) == "What this project's browser keeps for localhost, and Clear Website Data…"
              && BrowserSiteButton.help(nil) == "What this project's browser keeps for this project, and Clear Website Data…",
              "The site button says what it is for")
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                             characters: code == 53 ? "\u{1b}" : "a", charactersIgnoringModifiers: code == 53 ? "\u{1b}" : "a",
                             isARepeat: false, keyCode: code)!
        }
        check(BrowserPopoverEscape.Watcher.escape(key(53)) && BrowserPopoverEscape.Watcher.escape(key(53, .capsLock))
              && !BrowserPopoverEscape.Watcher.escape(key(53, .command)) && !BrowserPopoverEscape.Watcher.escape(key(53, .option))
              && !BrowserPopoverEscape.Watcher.escape(key(0)),
              "Escape alone closes the popover; with a modifier, or another key, it does not")
        let question = BrowserClearQuestionView(question: BrowserClearQuestion(sites: ["github.com"], kinds: [.cookies, .storage]),
                                                harness: "Codex") { _ in }
        check(question.line == "Codex wants to clear the cookies and storage of github.com in this project."
              && question.consequence == "You would have to sign in to github.com again here.",
              "The question names the harness, what goes and what that means")
        let cacheOnly = BrowserClearQuestionView(question: BrowserClearQuestion(sites: ["github.com"], kinds: [.cache]), harness: "Codex") { _ in }
        check(cacheOnly.line == "Codex wants to clear the cache of github.com in this project."
              && cacheOnly.consequence == "Sign-ins stay. Its pages load their files anew.",
              "Only the cache to clear: the question does not say the person must sign in again")
        let rows = WebsiteDataSheet.rows([BrowserStoreEntry(id: UUID(), folder: shop.path, place: .project, sites: sites)], search: "git")
        check(rows.count == 1 && rows[0].children?.map(\.name) == ["github.com"] && rows[0].kept == "Cookies, Storage, Cache",
              "The sheet's search finds a project by its sites")
        let lost = WebsiteDataSheet.rows([BrowserStoreEntry(id: UUID(), folder: nil, place: .unknown, sites: sites)], search: "")
        check(lost.count == 1 && lost[0].children == nil && lost[0].kept == "Cookies, Storage, Cache",
              "A project whose folder is not known is one row, which Remove takes whole: its sites cannot be cleared alone")

        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let menus = MainMenu.make(target: target, action: #selector(Target.run(_:)), browser: { nil })
        let view = menus.bar.items.first { $0.title == "View" }?.submenu
        let titles = view?.items.map(\.title) ?? []
        let item = view?.items.first { $0.title == BrowserDataMenu.title }
        check(titles.firstIndex(of: BrowserDataMenu.title) == titles.firstIndex(of: BrowserPickMenu.title).map { $0 + 1 }
              && item?.keyEquivalent == "" && item?.target is BrowserDataMenu && item?.representedObject as AnyObject? === item?.target as AnyObject?,
              "View has Clear Website Data… after Point at Element, with no key, and keeps its target")
        check((item?.target as? NSMenuItemValidation)?.validateMenuItem(item!) == false, "With no chat shown it is off")
    }
}
