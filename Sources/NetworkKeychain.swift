import Foundation
import Security

/// One item in the login keychain, which the app alone may read without asking. Nothing of it is ever written to a log.
///
/// The app takes its record only from where it keeps it: from the login keychain, opened by its place in the account's home folder,
/// and not from whichever keychain of the person's list has such an item first. Another program may have made one of those. It
/// reads, writes and deletes there alone. An item of that name anywhere else is not the app's: beside the app's own it is
/// passed over, and where the app's own is missing it counts as another program's.
///
/// While the screen is locked the login keychain often is too. Then nothing in it can be read or written, which says nothing about
/// what is there (`NetworkVaultWord.locked`), and macOS would put a question on the screen for each try: so the app doesn't try, and
/// a change is written over the old one and never in place of one deleted first, which was lost when the second half failed.
///
/// In the login keychain any program can take the item away and put another in its place. But macOS notes with each item which
/// program wrote it last (`KeychainWriter`). One that another program wrote is never read, and macOS never asks the person
/// whether the app may: what it says is not theirs.
struct NetworkKeychain: NetworkVault {
    var service = (Bundle.main.bundleIdentifier ?? appName) + ".network"
    /// The account's home folder, as macOS has it and not as the environment says.
    var home = Self.account
    /// Only what this app wrote for certain is read, and macOS never asks the person about anything else: it counts as another program's,
    /// and gives way when the app writes.
    var strict = false
    var label = "\(appName) network settings of projects"
    /// Where the custom endpoint may be (`EndpointYes`).
    static var endpoint: NetworkKeychain {
        NetworkKeychain(service: (Bundle.main.bundleIdentifier ?? appName) + ".endpoint", strict: true, label: "\(appName) where the custom endpoint may be")
    }
    private static let item = "projects"
    static let account: String = {
        guard let entry = getpwuid(getuid()), let folder = entry.pointee.pw_dir else { return NSHomeDirectory() }
        return String(cString: folder)
    }()
    private var login: any KeychainPlace { KeychainFile(path: home + "/Library/Keychains/login.keychain-db") }

    var open: Bool { login.unlocked == true }
    func read() -> NetworkVaultWord {
        let login = login
        guard let unlocked = login.unlocked else { return .refused }
        guard unlocked else { return .locked }
        switch login.find(service, Self.item) {
        case .none: return login.elsewhere(service, Self.item) ? .replaced : .empty
        case .unknown: return .refused
        case .item(let item):
            let writer = login.writer(of: item)
            guard writer != .other, !strict || writer == .app else { return .replaced }
            // macOS asks the person only about an item of which nobody knows whether the app wrote it.
            guard let data = login.data(of: item, asking: writer == .unknown) else {
                return login.unlocked == false ? .locked : writer == .unknown && !login.asks ? .sealed : .refused
            }
            // Nor one that was changed while it was read.
            guard login.writer(of: item) == writer else { return .replaced }
            // Where nobody can say who wrote it, it may close, and opens nothing.
            return (writer == .app ? data : NetworkBook.withoutPasses(data)).map(NetworkVaultWord.holds) ?? .refused
        }
    }
    func write(_ data: Data?) -> Bool {
        let login = login
        guard login.unlocked == true else { return false }
        switch login.find(service, Self.item) {
        case .unknown: return false
        case .item(let item) where strict && login.writer(of: item) != .app:
            guard login.delete(item) else { return false }
        case .item(let item):
            guard login.writer(of: item) != .other else { return false }
            guard let data else { return login.delete(item) }
            return login.change(item, to: data) && login.writer(of: item) != .other
        case .none: break
        }
        guard let data else { return true }
        guard login.add(data, service, Self.item, label: label), case .item(let made) = login.find(service, Self.item) else { return false }
        return login.writer(of: made) != .other
    }
}

/// Who wrote an item of the keychain last, as macOS has noted it beside the item (its partition list): the team that signed the
/// program, the program itself where no team did, or that it was one of macOS's own, such as `security`. In a keychain whose password
/// a program knows it can write that note itself, so it says something only of the login keychain's.
enum KeychainWriter: Equatable, Sendable {
    case app, other
    /// macOS does not say. A copy of the app that no team signed is a new program with each build: that it is the same one, only the
    /// person can say, whom macOS asks.
    case unknown

    /// `team` and `code`: of the app, as its signature has them.
    static func of(_ partitions: [String]?, team: String?, code: String?) -> KeychainWriter {
        guard let partitions, !partitions.isEmpty else { return .unknown }
        if let team { return partitions.contains("teamid:" + team) ? .app : .other }
        if let code, partitions.contains("cdhash:" + code) { return .app }
        return partitions.allSatisfy { $0.hasPrefix("cdhash:") } ? .unknown : .other
    }
    static func of(_ partitions: [String]?) -> KeychainWriter { of(partitions, team: mine.team, code: mine.code) }
    #if TESTING
    /// What macOS notes of the app itself, for the checks to forge.
    static var note: String { mine.team.map { "teamid:" + $0 } ?? "cdhash:" + (mine.code ?? "") }
    #endif
    /// The app's own signature.
    private static let mine: (team: String?, code: String?) = {
        var running: SecCode?, still: SecStaticCode?, found: CFDictionary?
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running, SecCodeCopyStaticCode(running, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &found) == errSecSuccess, let values = found as? [String: Any] else { return (nil, nil) }
        return (values[kSecCodeInfoTeamIdentifier as String] as? String, (values[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined())
    }()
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

/// One keychain, and nothing of any other. macOS has the calls for it only among those it calls outdated, and no newer ones: they are
/// asked by way of this protocol, so that they are named as that in one place.
protocol KeychainPlace {
    /// Whether what is in it can be read and written now. Nil when there is no such keychain.
    var unlocked: Bool? { get }
    func find(_ service: String, _ account: String) -> KeychainFind
    /// Whether another keychain of the person's list has an item of that name. The list is as this program first saw it.
    func elsewhere(_ service: String, _ account: String) -> Bool
    func writer(of item: CFTypeRef) -> KeychainWriter
    /// `asking`: macOS may ask the person for it.
    func data(of item: CFTypeRef, asking: Bool) -> Data?
    func change(_ item: CFTypeRef, to data: Data) -> Bool
    func delete(_ item: CFTypeRef) -> Bool
    func add(_ data: Data, _ service: String, _ account: String, label: String) -> Bool
    /// Whether macOS may ask the person anything for this program.
    var asks: Bool { get }
    /// From here on it asks nothing for this program: what would need a question can't be read. For the helper, which runs at each start of
    /// a chat and is gone before anybody could answer: its questions stayed on the screen, one for each start.
    func silence()
}
enum KeychainFind {
    case item(CFTypeRef), none
    /// The keychain is not there, or can't be asked.
    case unknown
}
struct KeychainFile: KeychainPlace {
    let path: String

    #if TESTING
    /// No check gets to the login keychain of the account it runs in, whatever its environment says: macOS has all keychains of a Mac in the
    /// hands of one program, and asks the person about an item that another build wrote. The program ends before it could.
    static func never(_ what: String) -> Never {
        print("FAILED: A check got to this account's own Keychain (\(what)). No check may, on any Mac: hand it a stand-in.")
        fflush(stdout)
        exit(1)
    }
    #endif
    @available(macOS, deprecated: 10.10) var asks: Bool {
        var asks: DarwinBoolean = true
        return SecKeychainGetUserInteractionAllowed(&asks) != errSecSuccess || asks.boolValue
    }
    @available(macOS, deprecated: 10.10) func silence() { SecKeychainSetUserInteractionAllowed(false) }
    @available(macOS, deprecated: 10.10) private var keychain: SecKeychain? {
        #if TESTING
        let folder = NetworkKeychain.account + "/Library/Keychains"
        if [path, Self.real(path)].contains(where: { $0.hasPrefix(folder) || $0.hasPrefix(Self.real(folder)) }) { Self.never(path) }
        #endif
        var opened: SecKeychain?, status = SecKeychainStatus()
        guard SecKeychainOpen(path, &opened) == errSecSuccess, let opened, SecKeychainGetStatus(opened, &status) == errSecSuccess else { return nil }
        return opened
    }
    @available(macOS, deprecated: 10.10) var unlocked: Bool? {
        var status = SecKeychainStatus()
        guard let keychain, SecKeychainGetStatus(keychain, &status) == errSecSuccess else { return nil }
        return status & SecKeychainStatus(kSecUnlockStateStatus) != 0
    }
    /// Does it without any question of macOS's: it may have been locked since the look at it. That is a switch of the whole program's,
    /// back again a moment later.
    private static let turn = NSLock()
    @available(macOS, deprecated: 10.10) private func quietly<T>(_ work: () -> T) -> T {
        Self.turn.lock()
        defer { Self.turn.unlock() }
        var asked: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&asked)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(asked.boolValue) }
        return work()
    }
    @available(macOS, deprecated: 10.10) private func place(of item: SecKeychainItem) -> String? {
        var keychain: SecKeychain?, length = UInt32(PATH_MAX), text = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        guard SecKeychainItemCopyKeychain(item, &keychain) == errSecSuccess, let keychain, SecKeychainGetPath(keychain, &length, &text) == errSecSuccess else { return nil }
        return String(decoding: text.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    private static func real(_ path: String) -> String {
        guard let found = realpath(path, nil) else { return path }
        defer { free(found) }
        return String(cString: found)
    }
    @available(macOS, deprecated: 10.10) func find(_ service: String, _ account: String) -> KeychainFind {
        guard let keychain else { return .unknown }
        var item: SecKeychainItem?
        switch SecKeychainFindGenericPassword(keychain, UInt32(service.utf8.count), service, UInt32(account.utf8.count), account, nil, nil, &item) {
        // The same file, by whatever way there: a home folder may be a link.
        case errSecSuccess: return item.flatMap { place(of: $0).map(Self.real) == Self.real(path) ? .item($0) : nil } ?? .unknown
        case errSecItemNotFound: return .none
        default: return .unknown
        }
    }
    @available(macOS, deprecated: 10.10) func elsewhere(_ service: String, _ account: String) -> Bool {
        var item: SecKeychainItem?
        return SecKeychainFindGenericPassword(nil, UInt32(service.utf8.count), service, UInt32(account.utf8.count), account, nil, nil, &item) == errSecSuccess
    }
    @available(macOS, deprecated: 10.10) func writer(of item: CFTypeRef) -> KeychainWriter {
        var access: SecAccess?, list: CFArray?
        guard SecKeychainItemCopyAccess(item as! SecKeychainItem, &access) == errSecSuccess, let access, SecAccessCopyACLList(access, &list) == errSecSuccess else { return .unknown }
        for rule in list as? [SecACL] ?? [] where (SecACLCopyAuthorizations(rule) as? [String] ?? []).contains(where: { $0.hasSuffix("PartitionID") }) {
            var programs: CFArray?, words: CFString?, prompt = SecKeychainPromptSelector()
            guard SecACLCopyContents(rule, &programs, &words, &prompt) == errSecSuccess, let bytes = words.flatMap({ KeychainWriter.bytes($0 as String) }) else { continue }
            return KeychainWriter.of(((try? PropertyListSerialization.propertyList(from: bytes, format: nil)) as? [String: Any])?["Partitions"] as? [String])
        }
        return .unknown
    }
    @available(macOS, deprecated: 10.10) func data(of item: CFTypeRef, asking: Bool) -> Data? {
        var length: UInt32 = 0, bytes: UnsafeMutableRawPointer?
        let read = { SecKeychainItemCopyContent(item as! SecKeychainItem, nil, nil, &length, &bytes) }
        guard (asking ? read() : quietly(read)) == errSecSuccess, let bytes else { return nil }
        defer { SecKeychainItemFreeContent(nil, bytes) }
        return Data(bytes: bytes, count: Int(length))
    }
    @available(macOS, deprecated: 10.10) func change(_ item: CFTypeRef, to data: Data) -> Bool {
        quietly { data.withUnsafeBytes { SecKeychainItemModifyAttributesAndData(item as! SecKeychainItem, nil, UInt32(data.count), $0.baseAddress) } } == errSecSuccess
    }
    @available(macOS, deprecated: 10.10) func delete(_ item: CFTypeRef) -> Bool { quietly { SecKeychainItemDelete(item as! SecKeychainItem) } == errSecSuccess }
    @available(macOS, deprecated: 10.10) func add(_ data: Data, _ service: String, _ account: String, label: String) -> Bool {
        guard let keychain else { return false }
        return quietly { SecItemAdd([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account, kSecAttrLabel as String: label,
                           kSecValueData as String: data, kSecUseKeychain as String: keychain] as CFDictionary, nil) } == errSecSuccess
    }
}
