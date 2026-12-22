import Foundation
import Network
import Synchronization

/// What a try of a site said, before the person lets a chat with Block Internet reach it.
enum NetTry: Equatable, Sendable {
    case fine
    /// Through it other sites of the same provider can be reached as well.
    case shares
    /// It could not be tried, for this reason. The person may let it through all the same.
    case unreachable(String)
}

/// A site is let through by its name, which a program has to say as it begins the encrypted connection. Which site it then asks
/// for inside, nobody here sees, and with some providers that may be another one of theirs: anybody can have a site there, so
/// what is let out to the one can get to the other. So the app tries it itself, once the person has asked for the site: it asks
/// there for the site, for a name that nobody has, and for well-known sites of the large providers.
enum NetworkTry {
    /// The status with which the server at an address answers for `/` of `host`, in a connection to `site`. Nil when it says nothing.
    typealias Ask = @Sendable (_ address: String, _ site: String, _ host: String) async -> Int?
    /// One site at each: Fastly, Vercel, Netlify, GitHub Pages, Google, Akamai, Microsoft, Cloudflare and Amazon. The first four gave
    /// out another's in a try of thirty sites, and the others did not.
    static let others = ["www.fastly.com", "vercel.app", "www.netlify.com", "pages.github.com", "www.google.com", "www.akamai.com", "azure.microsoft.com", "www.cloudflare.com", "aws.amazon.com"]
    static let nobody = "nobody-has-this-name.invalid"

    static func look(_ host: String, resolve: @escaping @Sendable (String) -> [String] = ChatNetwork.lookUp, global: @Sendable (String) -> Bool = NetAddress.global, ask: @escaping Ask = status) async -> NetTry {
        guard let name = NetAllowance.name(host) else { return .unreachable("\(host) isn’t a site.") }
        let found = await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: resolve(name)) } }
        guard !found.isEmpty else { return .unreachable("\(name) could not be found. Is this Mac online?") }
        guard found.allSatisfy(global) else { return .unreachable("\(name) isn’t on the internet: it leads to this Mac’s own network.") }
        // The first that answers.
        var here: (address: String, status: Int)?
        for address in found.prefix(3) where here == nil && !Task.isCancelled { here = await ask(address, name, name).map { (address, $0) } }
        guard let here, !Task.isCancelled else { return .unreachable("\(name) didn’t answer.") }
        let site = name.hasPrefix("www.") ? String(name.dropFirst(4)) : name, asked = others.filter { $0 != name && $0 != "www." + site && $0 != site }
        let said = await withTaskGroup(of: (String, Int?).self) { group in
            for other in asked + [nobody] { group.addTask { (other, await ask(here.address, name, other)) } }
            return await group.reduce(into: [String: Int?]()) { $0[$1.0] = $1.1 }
        }
        return shares(said.filter { $0.key != nobody }.values.map { $0 }, nobody: said[nobody] ?? nil) ? .shares : .fine
    }
    /// It gives out another's site, and does not simply answer the same to whatever it is asked for.
    static func shares(_ others: [Int?], nobody: Int?) -> Bool {
        func gives(_ status: Int?) -> Bool { status.map { (200 ..< 400).contains($0) } ?? false }
        return others.contains(where: gives) && !gives(nobody)
    }

    /// One request, of which only the first line of the answer is read. The certificate has to be the site's.
    static let status: Ask = { address, site, host in
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, site)
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
        let settings = NWParameters(tls: tls)
        settings.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(address), port: 443, using: settings), queue = DispatchQueue(label: "A site's try")
        let word = Once<Int?>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<Int?, Never>) in
                word.set(done)
                @Sendable func end(_ status: Int?) { word.say(status); connection.cancel() }
                @Sendable func read(_ before: Data) {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, whole, fault in
                        let all = before + (data ?? Data()), line = String(decoding: all.prefix { $0 != 13 && $0 != 10 }, as: UTF8.self).split(separator: " ")
                        if all.contains(where: { $0 == 10 }) { return end(line.count > 1 && line[0].hasPrefix("HTTP/") ? Int(line[1]) : nil) }
                        if whole || fault != nil || all.count > 16_384 { return end(nil) }
                        read(all)
                    }
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let request = "GET / HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: \(appName)\r\nAccept: */*\r\nConnection: close\r\n\r\n"
                        connection.send(content: Data(request.utf8), completion: .contentProcessed { if $0 != nil { end(nil) } })
                        read(Data())
                    case .failed, .waiting, .cancelled: end(nil)
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 8) { end(nil) }
            }
        } onCancel: { connection.cancel() }
    }
    /// An answer that is given once, whoever is first.
    private final class Once<T: Sendable>: Sendable {
        private let waiting = Mutex<CheckedContinuation<T, Never>?>(nil)
        func set(_ done: CheckedContinuation<T, Never>) { waiting.withLock { $0 = done } }
        func say(_ word: T) { waiting.withLock { kept in defer { kept = nil }; return kept }?.resume(returning: word) }
    }
}
