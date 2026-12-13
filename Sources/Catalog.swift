import Foundation

struct LocalSettings {
    var base = homeURL.appendingPathComponent(".omlx")
    var host = "127.0.0.1"
    var port = 8000
    var token = ""
    var roles: [(String,String)] = []
    var address: String { "http://\(host == "::1" ? "[::1]" : host):\(port)" }

    static func load() throws -> LocalSettings {
        var settings = LocalSettings()
        let bootstrap = homeURL.appendingPathComponent("Library/Application Support/oMLX/base-path")
        let path = env["OMLX_BASE_PATH"] ?? (try? String(contentsOf: bootstrap, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !path.isEmpty { settings.base = URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }
        let url = env["OCL_OMLX_SETTINGS"].map { URL(fileURLWithPath: $0) }
            ?? settings.base.appendingPathComponent("settings.json")
        guard fm.fileExists(atPath: url.path) else { return settings }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String:Any]
        let server = json?["server"] as? [String:Any]
        let tls = (json?["tls"] as? [String:Any])?["enabled"] as? Bool ?? false
        let first = (server?["host"] as? String ?? "").components(separatedBy: ",")[0]
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !tls && !["","0.0.0.0","::","[::]"].contains(first) { settings.host = first }
        settings.port = server?["port"] as? Int ?? 8000
        settings.token = (json?["auth"] as? [String:Any])?["api_key"] as? String ?? ""
        let tiers = json?["claude_code"] as? [String:Any]
        for role in ["Opus", "Sonnet", "Haiku"] {
            if let id = tiers?[role.lowercased() + "_model"] as? String, printable(id) {
                settings.roles.append((role, id))
            }
        }
        return settings
    }
}

struct Model: Identifiable {
    var id: String
    var alias: String
    var loaded: Bool
    var loading: Bool
    var favorite: Bool
    var limit: Int?
    var reason: String
    var blocked: Bool
    var estimated: Bool
    var context: String { limit.map(Catalog.size) ?? "Unknown" }
    var availability: String { loading ? "Loading" : loaded ? "Loaded" : "On disk" }
    var note: String {
        if blocked { return reason }
        var result: [String] = []
        if estimated { result.append("estimated") }
        if !reason.isEmpty { result.append(reason) }
        return result.joined(separator: " · ")
    }
}

private struct Entry: Decodable {
    let id: String
    let model_alias, model_type: String?
    let max_context_window: Int?
    let is_loading, loaded, is_favorite, is_hidden, is_helper: Bool?
}
private struct Status: Decodable { let models: [Entry] }
private struct Health: Decodable { let status: String; let default_model: String? }
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct Catalog {
    enum State: String { case ready, loading, offline, timeout, auth, invalid, empty, localOnly, checking }
    /// The context window Claude Code needs from every model it uses.
    static let minimum = 48 * 1024
    var state: State
    var models: [Model] = []
    var defaultID = ""
    /// Why no model can be used, when one tier model is the cause.
    var issue = ""
    var message: String {
        switch state {
        case .ready: return "Online"
        case .loading: return "Loading models"
        case .offline: return "oMLX offline"
        case .timeout: return "oMLX is not responding"
        case .auth: return "Check the oMLX API key"
        case .invalid: return "Check oMLX settings and server response"
        case .empty: return "No visible chat models"
        case .localOnly: return "Use a local oMLX server"
        case .checking: return "Checking oMLX"
        }
    }
    func model(_ id: String) -> Model? {
        guard !id.isEmpty else { return nil }
        return models.first { $0.id == id } ?? models.first { $0.alias == id }
    }
    static func size(_ n: Int) -> String {
        if n % 1048576 == 0 { return "\(n / 1048576)M" }
        if n % 1024 == 0 { return "\(n / 1024)K" }
        return n.formatted(.number.locale(Locale(identifier: "en_US")))
    }
    /// A refused connection means nothing is listening. A timeout means something is, and is busy.
    static func failure(_ error: Error) -> State {
        (error as? URLError)?.code == .timedOut ? .timeout : .offline
    }

    static func healthState(code: Int, data: Data) -> Catalog {
        if [401,403].contains(code) { return Catalog(state: .auth) }
        guard let health = try? JSONDecoder().decode(Health.self, from: data) else { return Catalog(state: .invalid) }
        if [200,503].contains(code) && health.status == "loading" { return Catalog(state: .loading) }
        guard code == 200, health.status == "healthy" else { return Catalog(state: .invalid) }
        return Catalog(state: .ready, defaultID: health.default_model ?? "")
    }

    // Mirror oMLX's process-wide minimum. The CLI remains responsible for setting Claude's environment.
    static func parse(_ data: Data, tool: String, settings: LocalSettings, defaultID: String) throws -> Catalog {
        let entries = try JSONDecoder().decode(Status.self, from: data).models
        var byID: [String:Entry] = [:]
        for entry in entries {
            if let alias = entry.model_alias, printable(alias) { byID[alias] = entry }
            byID[entry.id] = entry
        }
        var items: [Model] = []
        var ids = Set<String>()
        for entry in entries where ["llm","vlm"].contains(entry.model_type ?? "llm")
            && entry.is_helper != true && entry.is_hidden != true {
            guard printable(entry.id), !entry.id.hasPrefix("-"), ids.insert(entry.id).inserted else { continue }
            var window = entry.max_context_window.flatMap { $0 > 0 ? $0 : nil }
            var reason = "", blocked = false, estimated = entry.loaded != true
            if tool == "claude" {
                for (role, id) in settings.roles {
                    guard let tier = byID[id], let limit = tier.max_context_window, limit > 0 else {
                        estimated = true
                        continue
                    }
                    if tier.loaded != true { estimated = true }
                    if limit < (window ?? Int.max) {
                        window = limit
                        reason = "\(role) limit"
                    }
                }
                if let limit = window, limit < minimum {
                    blocked = true
                    reason = (reason.isEmpty ? "" : reason + " · ") + "Requires 48K"
                }
            }
            items.append(Model(id: entry.id, alias: entry.model_alias.flatMap { printable($0) ? $0 : nil } ?? "",
                loaded: entry.loaded == true, loading: entry.is_loading == true, favorite: entry.is_favorite == true,
                limit: window, reason: reason, blocked: blocked, estimated: estimated))
        }
        func priority(_ model: Model) -> Int {
            (model.blocked ? 0 : 8) + (model.loaded ? 4 : 0) + (model.favorite ? 2 : 0)
                + (model.id == defaultID ? 1 : 0)
        }
        items.sort { priority($0) > priority($1) }
        var catalog = Catalog(state: items.isEmpty ? .empty : .ready, models: items, defaultID: defaultID)
        // A tier model below the minimum blocks every model at once, so name it and say where to change it.
        if tool == "claude" {
            for (role, id) in settings.roles {
                guard let limit = byID[id]?.max_context_window, (1 ..< minimum).contains(limit) else { continue }
                catalog.issue = "The \(role) model set in oMLX, \(id), has a \(size(limit)) context window, and Claude Code needs "
                    + "\(size(minimum)). In oMLX settings, choose another \(role) model or raise that model's context window."
                break
            }
        }
        return catalog
    }

    static func fetch(_ tool: String, settings: LocalSettings? = try? LocalSettings.load()) async -> Catalog {
        guard let settings else { return Catalog(state: .invalid) }
        guard ["127.0.0.1","localhost","::1"].contains(settings.host), (1...65535).contains(settings.port)
            else { return Catalog(state: .localOnly) }
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 4
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        func request(_ endpoint: String, authenticated: Bool = false) async throws -> (Int, Data) {
            guard let url = URL(string: settings.address + endpoint) else { throw URLError(.badURL) }
            var request = URLRequest(url: url)
            if authenticated && !settings.token.isEmpty {
                request.setValue("Bearer " + settings.token, forHTTPHeaderField: "Authorization")
            }
            let (body, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
        }
        do {
            let (code, body) = try await request("/health")
            let health = healthState(code: code, data: body)
            guard health.state == .ready else { return health }
            let (status, data) = try await request("/v1/models/status", authenticated: true)
            if [401,403].contains(status) { return Catalog(state: .auth) }
            if status == 503 { return Catalog(state: .loading) }
            guard status == 200 else { return Catalog(state: .invalid) }
            return try parse(data, tool: tool, settings: settings, defaultID: health.defaultID)
        } catch is DecodingError {
            return Catalog(state: .invalid)
        } catch { return Catalog(state: failure(error)) }
    }
}
