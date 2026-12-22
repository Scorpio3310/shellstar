import Foundation

// MARK: Your Sites

/// A site of the person's own, in a project's list or in a chat's. On, it may be reached; off, it may not, and neither may
/// a name under it. Block Internet decides about every other.
struct OwnSite: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var on = false
    var id: String { name }
}

/// A chat's list: what its project gave it as it began, and what the person changed in it since. What is off holds the
/// chat's programs (`NetRules.sites`). What is on is in the list alone: a site the person had blocked, and may again.
struct ChatSites: Equatable, Sendable {
    var off: Set<String> = []
    var on: Set<String> = []
    /// Of these, the ones that stand as the project has them.
    var given: Set<String> = []

    /// By name, so that no row moves when it is switched.
    var all: [OwnSite] { (off.map { OwnSite(name: $0) } + on.map { OwnSite(name: $0, on: true) }).sorted { $0.name < $1.name } }
    var isEmpty: Bool { off.isEmpty && on.isEmpty }
    mutating func set(_ name: String, on isOn: Bool, given isGiven: Bool = false) {
        if isOn { off.remove(name); on.insert(name) } else { on.remove(name); off.insert(name) }
        if isGiven { given.insert(name) } else { given.remove(name) }
    }
    mutating func remove(_ name: String) {
        off.remove(name)
        on.remove(name)
        given.remove(name)
    }
    /// The site that is off and has this one under it.
    func above(_ name: String) -> String? { off.filter { name.hasSuffix("." + $0) }.max { $0.count < $1.count } }
}

extension NetSite {
    /// What was typed or pasted as a site.
    enum Typed: Equatable {
        case empty
        case site(String)
        /// Not a whole address yet, which is nothing to complain about while one types.
        case unfinished(String)
        case no(String)
    }
    /// Takes an address as a browser has it, too: of `https://www.youtube.com/watch` it is youtube.com that is meant.
    static func typed(_ text: String) -> Typed {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        text = String(text.prefix { !"/?#".contains($0) })
        if let name = text.lastIndex(of: "@") { text = String(text[text.index(after: name)...]) }
        guard !text.isEmpty else { return .empty }
        let plain = "This isn’t an address. Write it like youtube.com."
        if text.hasPrefix("[") || text.filter({ $0 == ":" }).count > 1 { return .no(numbered) }
        if let port = text.firstIndex(of: ":") {
            guard text[text.index(after: port)...].allSatisfy(\.isNumber) else { return .no(plain) }
            text = String(text[..<port])
        }
        while text.hasSuffix(".") { text.removeLast() }
        for before in ["*.", "."] where text.hasPrefix(before) { text.removeFirst(before.count) }
        // Letters that a name on the wire does not have go there as an xn-- name.
        if !text.allSatisfy(\.isASCII) {
            guard text.allSatisfy({ $0.isLetter || $0.isNumber || ".-".contains($0) }), let wire = URL(string: "https://" + text)?.host(percentEncoded: false), wire.allSatisfy(\.isASCII) else { return .no(plain) }
            text = wire
        }
        if text == "localhost" || text.hasSuffix(".localhost") || ChatNetwork.loopback(text) { return .no("This Mac is always reached: the chat’s model is on it.") }
        switch host(text) {
        case .address: return .no(numbered)
        case .odd: return .no(text.isEmpty || text.allSatisfy { $0.isNumber || $0 == "." } ? numbered : plain)
        case .name(var name):
            guard name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") && $0.count <= 63 }) else { return .no(plain) }
            if name.hasPrefix("www."), name.dropFirst(4).contains(".") { name.removeFirst(4) }
            guard name.contains(".") else { return .unfinished("Enter the whole address, such as youtube.com.") }
            guard let why = shared(name) else { return self.name(name).map(Typed.site) ?? .no(plain) }
            return .no(why)
        }
    }
    private static let numbered = "Enter a site by its name, such as youtube.com, not by a number."
    /// A site that a list may have: a whole name, and not one that many people's sites are under.
    static func listed(_ text: String) -> String? { name(text).flatMap { shared($0) == nil ? $0 : nil } }

    /// Why a name is none for a list: anybody can have a site under it, so it stands for no one's. Nil for any other.
    ///
    /// The whole list of such names is thousands long and changes every week. This has the ones a person would type.
    static func shared(_ name: String) -> String? {
        if hosting.contains(name) { return "\(name) holds many people’s sites. Enter one, such as name.\(name)." }
        let parts = name.split(separator: ".")
        // co.uk, com.au, gov.si: a country's own division, where names begin one further.
        guard parts.count == 2, parts[1].count == 2, divisions.contains(String(parts[0])) else { return nil }
        return "\(name) is only an ending. Enter a whole address, such as example.\(name)."
    }
    private static let divisions: Set<String> = ["co", "com", "net", "org", "gov", "gob", "gouv", "edu", "ac", "or", "ne", "go", "mil", "sch", "nhs"]
    private static let hosting: Set<String> = [
        "github.io", "githubusercontent.com", "gitlab.io", "codeberg.page", "pages.dev", "workers.dev", "r2.dev", "trycloudflare.com", "vercel.app", "now.sh",
        "netlify.app", "web.app", "firebaseapp.com", "appspot.com", "run.app", "cloudfunctions.net", "herokuapp.com", "onrender.com", "fly.dev", "railway.app", "deno.dev",
        "surge.sh", "glitch.me", "repl.co", "replit.app", "replit.dev", "hf.space", "streamlit.app", "gradio.live", "lovable.app", "framer.app", "webflow.io",
        "azurewebsites.net", "azurestaticapps.net", "cloudapp.net", "windows.net", "cloudfront.net", "amazonaws.com", "elasticbeanstalk.com", "amplifyapp.com",
        "digitaloceanspaces.com", "ondigitalocean.app", "b-cdn.net", "fastly.net", "akamaized.net", "edgekey.net", "blogspot.com", "myshopify.com",
        "readthedocs.io", "neocities.org", "ngrok.io", "ngrok.app", "ngrok-free.app", "loca.lt", "ts.net", "duckdns.org", "supabase.co", "translate.goog",
    ]
}

extension NetworkHub {
    /// A chat's own list.
    func list(_ chat: UUID) -> ChatSites {
        var list = listed[chat] ?? ChatSites()
        list.off = rules[chat]?.sites ?? []
        list.on.subtract(list.off)
        list.given.formIntersection(list.off.union(list.on))
        return list
    }
    /// The one place where the person's sites get to a chat's rules. What is no site of a list is left out, whoever says it.
    func arrange(_ chat: UUID, _ change: (inout ChatSites) -> Void) {
        guard ruleable(chat) else { return }
        let before = list(chat)
        var made = before
        change(&made)
        made.off = Set(made.off.compactMap(NetSite.listed))
        made.on = Set(made.on.compactMap(NetSite.listed)).subtracting(made.off)
        guard made != before else { return }
        listed[chat] = made.on.isEmpty && made.given.isEmpty ? nil : ChatSites(on: made.on, given: made.given)
        if made.off == before.off { ruled?(chat) } else { rule(chat) { $0.sites = made.off } }
    }
    /// What a new chat has from its project's list, beside the rules it started with.
    func give(_ chat: UUID, _ sites: [OwnSite]) {
        let off = rules[chat]?.sites ?? [], on = Set(sites.filter(\.on).map(\.name)).subtracting(off)
        let made = ChatSites(on: on, given: Set(sites.map(\.name)).intersection(off.union(on)))
        listed[chat] = made.on.isEmpty && made.given.isEmpty ? nil : made
    }
}
