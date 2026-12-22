import Foundation
import Synchronization

/// A Keychain as macOS can make it behave: it answers late, refuses, or waits for a person who never answers. It notes who asks.
final class AskingKeys: KeyStore, Sendable {
    struct Said { var reads: [String] = [], sets: [String] = [], main = false }
    private let said = Mutex(Said())
    private let words: Mutex<[String: EndpointKeyWord]>, takes: Bool
    /// How long a call waits, unless `answer` comes before.
    private let wait: Double, answered = DispatchSemaphore(value: 0)

    init(_ words: [String: EndpointKeyWord] = [:], wait: Double = 0, takes: Bool = true) {
        self.words = Mutex(words)
        self.wait = wait
        self.takes = takes
    }
    var now: Said { said.withLock { $0 } }
    /// The person answers the dialog that is open.
    func answer() { answered.signal() }
    private func dialog(_ note: (inout Said) -> Void) {
        said.withLock { if Thread.isMainThread { $0.main = true }; note(&$0) }
        if wait > 0 { _ = answered.wait(timeout: .now() + wait) }
    }
    func read(_ account: String) -> EndpointKeyWord {
        dialog { $0.reads.append(account) }
        return words.withLock { $0[account] ?? .none }
    }
    func set(_ key: String, for account: String) -> Bool {
        dialog { $0.sets.append(account) }
        if takes { words.withLock { $0[account] = key.isEmpty ? EndpointKeyWord.none : .has(key) } }
        return takes
    }
}

extension Tests {
    /// macOS can ask the person before it lets the app into the Keychain, for as long as they like. The app goes on meanwhile.
    static func keychain(_ temp: URL) async throws {
        defer { EndpointKeys.current = MemoryKeys() }
        try await keychainWords()
        try await keychainWindow(temp)
        try await keychainRefuses(temp)
        try await keychainSites(temp)
    }

    @MainActor private static func until(_ what: String, _ done: @MainActor () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(20)
        while !done() {
            guard ContinuousClock.now < end else { return check(false, "In time: \(what)") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private static let keychainEngines: @Sendable (EngineKind, Store) -> any Engine = { kind, store in
        if kind == .endpoint { return EndpointEngine.make(store: store) }
        return FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline) })
    }

    private static func keychainWords() async throws {
        let slow = AskingKeys(["a": .has("sk-a"), "b": .refused], wait: 20)
        EndpointKeys.current = slow
        check(EndpointKeys.word("a") == .asking && EndpointKeys.word("a") == .asking && EndpointKeys.word("") == .none, "Asked, the Keychain keeps nobody waiting")
        async let first = EndpointKeys.answer("a")
        async let second = EndpointKeys.answer("a")
        let early = await EndpointKeys.answer("a", within: .milliseconds(30))
        check(early == .asking && early.key.isEmpty && early.trouble == "macOS is asking about your keychain", "and what is waited for is said")
        slow.answer()
        let heard = await [first, second]
        check(heard == [.has("sk-a"), .has("sk-a")] && EndpointKeys.word("a") == .has("sk-a") && slow.now.reads == ["a"], "One look answers everybody: \(slow.now.reads)")
        slow.answer()
        let no = await EndpointKeys.answer("b"), still = await EndpointKeys.answer("b")
        check(no == .refused && still == .refused && slow.now.reads == ["a", "b"] && no.trouble?.contains("can’t be read") == true, "After a no it isn't asked again by itself: \(slow.now.reads)")
        EndpointKeys.again("a")
        check(EndpointKeys.word("a") == .has("sk-a"), "nor for a key that is there")
        slow.answer()
        EndpointKeys.again("b")
        _ = await EndpointKeys.answer("b")
        check(slow.now.reads == ["a", "b", "b"], "but when the person says so")
        slow.answer()
        let kept = await EndpointKeys.keep("sk-new", for: "b")
        check(kept && EndpointKeys.word("b") == .has("sk-new") && slow.now.reads.count == 3 && !slow.now.main, "A key that was typed is the key, without another look, and nothing of it was on the main thread")
        // Another store meanwhile: whoever waits isn't left waiting, and the old one's late answer counts no more.
        let stuck = AskingKeys(["c": .has("sk-old")], wait: 20)
        EndpointKeys.current = stuck
        async let waiting = EndpointKeys.answer("c")
        try await until("the look begins") { !stuck.now.reads.isEmpty }
        try? await Task.sleep(for: .milliseconds(20))
        EndpointKeys.current = AskingKeys(["c": .has("sk-c")])
        let other = await waiting
        stuck.answer()
        try? await Task.sleep(for: .milliseconds(50))
        check(other == .has("sk-c") && EndpointKeys.word("c") == .has("sk-c"), "Another Keychain's answer is not this one's")
    }

    /// A window that starts while macOS asks: with the old code its main thread stood still in the first look.
    @MainActor private static func keychainWindow(_ temp: URL) async throws {
        let store = Store(temp.appendingPathComponent("keychain-window")), stub = try StubServer(), secret = "sk-\(UUID().uuidString)"
        defer { stub.stop() }
        stub.answers.withLock { $0["GET /v1/models"] = (401, "{}"); $0["POST /v1/chat/completions"] = (401, "{}") }
        let settings = EndpointSettings(url: "127.0.0.1:\(stub.port)", wires: ["chat"])
        try store.saveEndpoint(settings)
        try store.setEngine(.endpoint)
        let keys = AskingKeys([settings.account: .has(secret)], wait: 30)
        EndpointKeys.current = keys
        let clock = ContinuousClock(), began = clock.now
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: inert, engines: keychainEngines)
        window.reload()
        let took = clock.now - began
        check(!keys.now.main && window.endpointKey == .asking && !window.endpointKeyed && window.engine.kind == .endpoint, "The window starts while macOS asks, and its main thread never waits for the Keychain")
        check(took < .seconds(15), "It is there before the person has answered: \(took)")
        await window.refresh()
        check(window.catalog.state == .auth && window.catalog.message == "macOS is asking about your keychain" && window.catalog.models.isEmpty, "A server that wants the key: the window says what it waits for: \(window.catalog.message)")
        window.reload()
        window.reload()
        check(keys.now.reads == [settings.account], "However often the app comes forward, macOS asks once: \(keys.now.reads.count)")
        stub.answers.withLock { $0["GET /v1/models"] = (200, #"{"data":[{"id":"served-model"}]}"#) }
        await window.refresh()
        check(window.catalog.models.map(\.id) == ["served-model"] && window.endpointKey == .asking, "One that needs none serves its models meanwhile")
        // The person says yes.
        stub.asked.withLock { $0 = [] }
        keys.answer()
        try await until("the key is there") { window.endpointKeyed && (window.engine as? EndpointEngine)?.key == secret }
        await window.settled()
        await window.refresh()
        check(stub.asked.withLock { $0 }.last?.hasSuffix("Authorization: Bearer \(secret)") == true && keys.now.reads.count == 1 && !keys.now.main, "With the yes the server is asked with the key, and nothing is started again")

        // A key typed while the Keychain takes its time.
        window.setEndpointKey("sk-typed")
        check(window.endpointKey == .asking && !keys.now.main, "Saving one keeps nobody waiting either")
        keys.answer()
        await window.settled()
        check(window.endpointKeyed && (window.engine as? EndpointEngine)?.key == "sk-typed" && !keys.now.main && keys.now.sets.count == 1, "and it is the key once it is saved")
    }

    /// The Keychain is locked, or there is none, or the person said no.
    @MainActor private static func keychainRefuses(_ temp: URL) async throws {
        let store = Store(temp.appendingPathComponent("keychain-refused")), stub = try StubServer()
        defer { stub.stop() }
        stub.answers.withLock { $0["GET /v1/models"] = (401, "{}"); $0["POST /v1/chat/completions"] = (401, "{}") }
        let settings = EndpointSettings(url: "127.0.0.1:\(stub.port)", wires: ["chat"])
        try store.saveEndpoint(settings)
        try store.setEngine(.endpoint)
        let keys = AskingKeys([settings.account: .refused], takes: false)
        EndpointKeys.current = keys
        let window = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, services: inert, engines: keychainEngines)
        window.reload()
        await window.settled()
        await window.refresh()
        check(window.endpointKey == .refused && window.catalog.message == "The endpoint’s API key can’t be read from the Keychain", "Refused, the app goes on, and says where the key is needed why there is none: \(window.catalog.message)")
        check(EndpointKeyControl.said(window.endpointKey, long: true) == "The Keychain can’t be read" && EndpointKeyControl.said(.asking, long: true) == "macOS is asking about your keychain"
              && EndpointKeyControl.said(.asking, long: false) == nil && EndpointKeyControl.said(.none, long: true) == "None", "and so does its row in Settings, but not for the moment an open Keychain takes")
        let row = Checks.engine(.auth, name: "Custom Endpoint", place: Checks.place(local: true, port: 1, host: nil), elapsed: .zero, version: nil, keyless: (window.engine as? EndpointEngine)?.trouble)
        check(row.title == "Custom Endpoint wants a key" && row.detail == "The endpoint’s API key can’t be read from the Keychain.", "and Check Setup: \(row.detail)")
        for _ in 0 ..< 3 { window.reload(); await window.refresh() }
        check(keys.now.reads.count == 1 && !keys.now.main, "It isn't asked again and again: \(keys.now.reads.count)")
        window.askForEndpointKey()
        await window.settled()
        check(keys.now.reads.count == 2 && window.endpointKey == .refused, "but by Try Again, once")
        // A key it doesn't take: the address isn't lost with it.
        stub.answers.withLock { $0["GET /v1/models"] = (200, #"{"data":[{"id":"served-model"}]}"#) }
        check(window.setEndpoint(address: "http://localhost:\(stub.port)", key: "sk-lost"), "An address with a key")
        try await until("the key is refused") { window.settingsNotice == "The Keychain did not take the key." }
        await window.settled()
        check(EndpointSettings.read(store)?.url == "http://localhost:\(stub.port)" && !window.endpointKeyed && window.settingsNotice == "The Keychain did not take the key.", "is kept without it, and Settings says so: \(window.settingsNotice)")
    }

    /// A site blocked for the project always: its row names the project only once that is stored.
    @MainActor private static func keychainSites(_ temp: URL) async throws {
        /// A vault that waits for the person at each write, or refuses it.
        final class Vault: NetworkVault {
            let state: Mutex<(takes: Bool, main: Bool, writes: Int)>, answered = DispatchSemaphore(value: 0)
            init(takes: Bool) { state = Mutex((takes, false, 0)) }
            func read() -> NetworkVaultWord { state.withLock { if Thread.isMainThread { $0.main = true } }; return .empty }
            func write(_ data: Data?) -> Bool {
                state.withLock { if Thread.isMainThread { $0.main = true }; $0.writes += 1 }
                _ = answered.wait(timeout: .now() + 30)
                return state.withLock { $0.takes }
            }
        }
        let base = temp.appendingPathComponent("keychain-sites"), store = Store(base), folder = "/projects/coffee-store"
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        func line(_ book: NetworkBook, _ site: String) -> String { NetworkWords.from("coffee-store", book.keeping(site, in: folder)) }
        let vault = Vault(takes: true), book = NetworkBook(store, vault: vault)
        await book.ready()
        book.save(folder) { $0.set("youtube.com", on: false) }
        check(book.of(folder).network.off == ["youtube.com"] && line(book, "youtube.com") == "this chat, storing it for coffee-store…", "Blocked at once, and the row doesn't say it is the project's yet: \(line(book, "youtube.com"))")
        try await until("the vault is asked") { vault.state.withLock { $0.writes } == 1 }
        check(NetworkBook.closes(folder, store: store) && line(book, "youtube.com") == "this chat, storing it for coffee-store…", "While macOS asks, the copy in the settings folder has it already, so that a quit doesn't lose it")
        vault.answered.signal()
        await book.settled()
        check(line(book, "youtube.com") == "coffee-store" && NetworkWords.from(nil, .kept) == "this chat", "Stored, it does")
        book.save(folder) { $0.set("example.com", on: false) }
        check(line(book, "youtube.com") == "coffee-store" && line(book, "example.com").hasPrefix("this chat"), "The next one's wait is not the first one's")
        vault.answered.signal()
        await book.settled()
        check(line(book, "example.com") == "coffee-store" && !vault.state.withLock { $0.main }, "and none of it was on the main thread")

        let refusing = Vault(takes: false), other = NetworkBook(store, vault: refusing)
        var trouble: [String] = []
        other.trouble = { trouble.append($0) }
        await other.ready()
        other.save(folder) { $0.set("a.example", on: false) }
        refusing.answered.signal()
        await other.settled()
        check(line(other, "a.example") == "coffee-store, only until \(appName) quits" && trouble.count == 1, "What the Keychain doesn't take, the row says too: \(line(other, "a.example"))")
        other.save(folder) { $0.set("b.example", on: false) }
        await other.settled()
        check(line(other, "b.example") == "coffee-store, only until \(appName) quits" && refusing.state.withLock { $0.writes } == 1, "and it isn't asked again in this run")
    }
}
