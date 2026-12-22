import Foundation

// STAND-IN. The Network page draws what is here, and the rules behind it are built on plan/b-network. This file goes when
// that branch is merged: it promises nothing that the app doesn't hold, as nothing can be allowed while `NetworkHub.lets` is false.

/// What the person said of one site, and what is known of it: a row of Your Sites.
struct SiteStand: Equatable, Identifiable {
    enum Word: Equatable { case allowed(Set<NetAllowance>), blocked, unsaid }
    var name: String
    var word: Word
    /// The project's word, and not this chat's alone.
    var always = false
    var keeping = NetworkBook.Keeping.kept
    /// A name of this Mac, which every chat reaches.
    var here = false
    /// Tried, and the provider can't be held to this one site.
    var shares = false
    var id: String { name }
}

/// What a try of a site said, before it is allowed.
enum NetTry: Equatable, Sendable { case fine, shares, unreachable(String) }

extension NetAllowance {
    /// For commands and for the harness itself. Empty for a name that can't be allowed.
    @MainActor static func both(_ host: String) -> Set<NetAllowance> {
        NetworkHub.lets ? Set([true, false].compactMap { NetAllowance(host: host, commands: $0) }) : []
    }
}

extension NetworkHub {
    /// Why nothing of a stopped connection can be let through, in a sentence.
    func unoffered(_ flow: NetFlow) -> String? {
        #if TESTING
        return NetStandIn.unoffered[flow.name]
        #else
        return nil
        #endif
    }
}

enum LocalNames {
    /// Whether a name is this Mac's.
    static func here(_ name: String) -> Bool {
        #if TESTING
        return stood.contains(name)
        #else
        return false
        #endif
    }
    #if TESTING
    nonisolated(unsafe) static var stood: Set<String> = []
    #endif
}

#if TESTING
/// What the rules will know, as the checks and the pictures say it.
@MainActor enum NetStandIn {
    static var always: Set<String> = [], shares: Set<String> = []
    static var unoffered: [String: String] = [:]
    static var tries: (@MainActor (String) async -> NetTry)?
}
#endif

extension PickerState {
    func stands(_ chat: OpenChat, on hub: NetworkHub) -> [SiteStand] {
        let list = hub.list(chat.id), allowed = Dictionary(grouping: hub.allowed[chat.id] ?? [], by: \.host)
        var made: [SiteStand] = allowed.map { SiteStand(name: $0.key, word: .allowed(Set($0.value))) }
        made += list.all.filter { allowed[$0.name] == nil }.map {
            SiteStand(name: $0.name, word: $0.on ? .unsaid : .blocked, always: list.given.contains($0.name), keeping: networks.keeping($0.name, in: chat.folder))
        }
        #if TESTING
        for index in made.indices {
            let name = made[index].name
            made[index].here = made[index].word != .blocked && LocalNames.here(name)
            made[index].shares = NetStandIn.shares.contains(name)
            if NetStandIn.always.contains(name) { made[index].always = true }
        }
        #endif
        return made.sorted { $0.name < $1.name }
    }
    func stands(project path: String) -> [SiteStand] {
        (networks.doubted(path) ?? networks.of(path).network).list.map { SiteStand(name: $0.name, word: $0.on ? .unsaid : .blocked, always: true) }
    }
    /// Why no site can be allowed in this chat. Nil when one can.
    func allowRefused(_ chat: OpenChat, on hub: NetworkHub) -> String? {
        if NetworkGateway.harnesses.contains(chat.tool) {
            return "Single sites can’t be allowed for \(chat.harness.name): one program runs the tools of all its chats, and the app can’t tell them apart. Block Internet works, for all of them."
        }
        return hub.unwatched.contains(chat.id) ? "Single sites can’t be allowed in a chat that isn’t watched." : nil
    }
    func allow(_ allowances: Set<NetAllowance>, in chat: OpenChat, always: Bool, shares: Bool, on hub: NetworkHub) {
        guard NetworkHub.lets, let host = allowances.first?.host else { return }
        hub.arrange(chat.id) { $0.remove(host) }
        for each in allowances { hub.allow(chat.id, each) }
        #if TESTING
        if always { NetStandIn.always.insert(host) }
        if shares { NetStandIn.shares.insert(host) }
        #endif
    }
    func takeBack(_ name: String, in chat: OpenChat, on hub: NetworkHub) {
        for each in hub.allowed[chat.id] ?? [] where each.host == name { hub.disallow(chat.id, each) }
        hub.arrange(chat.id) { $0.remove(name) }
    }
    /// For a project's new chats.
    func allow(_ allowances: Set<NetAllowance>, project path: String, shares: Bool) {}
    func takeBack(_ name: String, project path: String) { networks.save(path) { $0.remove(name) } }
    func tryOut(_ host: String) async -> NetTry {
        #if TESTING
        if let tries = NetStandIn.tries { return await tries(host) }
        #endif
        return .unreachable("This version of \(appName) can’t try a site yet.")
    }
}
