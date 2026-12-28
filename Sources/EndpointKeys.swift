import Foundation
import Security
import Synchronization

// The custom endpoint's key. macOS can put a dialog in front of any look into the Keychain: when it is locked, when its password
// is no longer the login's, when there is none. The one who looks waits until the person has answered. So nobody looks from the
// main thread: the Keychain is asked once for each address, on a queue of its own, and what it said is kept for this run of the
// app. Until then, and without a key, everything goes on: only a server that wants the key says what is missing.

/// What is known of an endpoint's key.
enum EndpointKeyWord: Equatable, Sendable {
    /// The Keychain has not answered yet. macOS may be asking the person.
    case asking
    case has(String)
    case none
    /// There may be one, and it can't be had: the Keychain is locked, there is none, or the person said no.
    case refused

    var key: String { if case .has(let key) = self { key } else { "" } }
    /// Why a server that wants a key gets none, in words. Nil where the app has said all it knows.
    var trouble: String? {
        switch self {
        case .asking: "macOS is asking about your keychain"
        case .refused: "The endpoint’s API key can’t be read from the Keychain"
        case .has, .none: nil
        }
    }
}

/// Where the endpoint's key is kept: the Keychain, in the app. The checks hand in a store of their own. Both calls can take as
/// long as a dialog stays open.
protocol KeyStore: Sendable {
    /// `has`, `none` or `refused`.
    func read(_ account: String) -> EndpointKeyWord
    /// Saves the key, or removes it when it is empty. False when the Keychain refused.
    func set(_ key: String, for account: String) -> Bool
}

/// The login keychain, as a generic password of the app's, one for each endpoint address. Nothing about the
/// key is ever written to the settings folder or to a log.
struct Keychain: KeyStore {
    var service = (Bundle.main.bundleIdentifier ?? appName) + ".endpoint"
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    func read(_ account: String) -> EndpointKeyWord {
        #if TESTING
        KeychainFile.never("the endpoint's key")
        #else
        var found: CFTypeRef?
        var asked = query(account)
        asked[kSecReturnData as String] = true
        asked[kSecMatchLimit as String] = kSecMatchLimitOne
        switch SecItemCopyMatching(asked as CFDictionary, &found) {
        case errSecSuccess: return (found as? Data).flatMap { String(data: $0, encoding: .utf8) }.map { $0.isEmpty ? .none : .has($0) } ?? .refused
        case errSecItemNotFound: return .none
        default: return .refused
        }
        #endif
    }
    func set(_ key: String, for account: String) -> Bool {
        #if TESTING
        KeychainFile.never("the endpoint's key")
        #else
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        if key.isEmpty { return true }
        var item = query(account)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "\(appName) custom endpoint key"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        #endif
    }
}

/// The keys of this run of the app. Nothing here waits but what is `async`.
enum EndpointKeys {
    private struct State {
        var store: any KeyStore = Keychain()
        var words: [String: EndpointKeyWord] = [:]
        var waiting: [String: [CheckedContinuation<EndpointKeyWord, Never>]] = [:]
        /// Another store, or a look asked for anew: an answer to the question before counts no more.
        var round = 0
        /// One dialog at a time, on a thread of its own: one of the concurrency pool's would be missing there while macOS asks.
        var queue = EndpointKeys.line()
    }
    private static let state = Mutex(State())
    private static func line() -> DispatchQueue { DispatchQueue(label: "Endpoint keys", qos: .userInitiated) }

    static var current: any KeyStore {
        get { state.withLock { $0.store } }
        set {
            let accounts = state.withLock { state -> [String] in
                state.store = newValue
                state.words = [:]
                state.round += 1
                state.queue = line()
                return Array(state.waiting.keys)
            }
            // Whoever waits hears from the new one.
            for account in accounts { word(account) }
        }
    }

    /// What is known now, at once. The first to ask for an address has the Keychain asked.
    @discardableResult static func word(_ account: String) -> EndpointKeyWord {
        guard !account.isEmpty else { return .none }
        return state.withLock { state in
            if let known = state.words[account] { return known }
            state.words[account] = .asking
            let (store, round) = (state.store, state.round)
            state.queue.async { settle(account, store.read(account), round) }
            return .asking
        }
    }
    private static func settle(_ account: String, _ word: EndpointKeyWord, _ round: Int) {
        let waiting = state.withLock { state -> [CheckedContinuation<EndpointKeyWord, Never>] in
            guard state.round == round else { return [] }
            state.words[account] = word
            return state.waiting.removeValue(forKey: account) ?? []
        }
        for one in waiting { one.resume(returning: word) }
    }
    /// What the Keychain says, once it has.
    static func answer(_ account: String) async -> EndpointKeyWord {
        let known = word(account)
        guard known == .asking else { return known }
        return await withCheckedContinuation { waiter in
            let known = state.withLock { state -> EndpointKeyWord? in
                if let known = state.words[account], known != .asking { return known }
                state.waiting[account, default: []].append(waiter)
                return nil
            }
            if let known { waiter.resume(returning: known) }
        }
    }
    /// The same, for no longer than that: then what is known, which is `asking`.
    static func answer(_ account: String, within limit: Duration) async -> EndpointKeyWord {
        let end = ContinuousClock.now + limit
        while word(account) == .asking, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        return word(account)
    }
    /// Saves a key, or removes it when it is empty. What the person typed counts from now on in this run, and is the answer
    /// for whoever waits, as soon as the Keychain has taken it.
    static func keep(_ key: String, for account: String) async -> Bool {
        guard !account.isEmpty else { return false }
        let (store, queue) = state.withLock { ($0.store, $0.queue) }
        return await withCheckedContinuation { done in
            queue.async {
                let kept = store.set(key, for: account)
                if kept { settle(account, key.isEmpty ? .none : .has(key), state.withLock { $0.round }) }
                done.resume(returning: kept)
            }
        }
    }
    /// The person wants the Keychain asked once more, after it refused.
    static func again(_ account: String) {
        state.withLock { if $0.words[account] == .refused { $0.words[account] = nil } }
        word(account)
    }
}
