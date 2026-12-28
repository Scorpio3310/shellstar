import Foundation
import WebKit

/// One request a page made, as WebKit's network side saw it: the page's own document, its frames, scripts, styles,
/// pictures, fonts, fetches and XHRs alike.
struct BrowserRequestLine: Sendable, Equatable {
    /// WebKit's number for the load, unique in the web view.
    var id: UInt64
    var method: String
    var url: String
    /// `document` (the page itself), `frame`, `script`, `stylesheet`, `image`, `font`, `fetch`, `xhr`, `beacon` or `other`.
    var kind: String
    var begun: ContinuousClock.Instant
    /// Where a redirection took it, when it moved.
    var moved: String?
    var status: Int?
    var mime: String?
    var cached = false
    /// What went wrong, in WebKit's words: no connection, a timeout, a cross-origin request refused.
    var failure: String?
    /// Stopped before it finished: the page went on, or the request was called off.
    var cancelled = false
    /// How long it took. Nil while it is under way.
    var took: Duration?

    var done: Bool { took != nil }
    /// Did not get what it asked for: no answer, or an answer of 400 and up.
    var failed: Bool { failure != nil || (status ?? 0) >= 400 }
    /// What a page is made of, and it came as it should: a script, a style sheet, a picture or a font.
    var plain: Bool { ["script", "stylesheet", "image", "font"].contains(kind) && done && !failed && !cancelled && moved == nil }
    /// The document of a page that came in: from its request on, the requests are that page's.
    var opened: Bool { kind == "document" && done && !cancelled && failure == nil && status.map { $0 != 204 && $0 != 205 } ?? false }
}

/// The requests of one tab: those under way, and those done since the hub last took them.
struct BrowserTraffic: Sendable {
    /// What a take gives: the requests that are done (handed over once) and those under way (kept until done).
    struct Taken: Sendable, Equatable {
        var done: [BrowserRequestLine] = []
        var pending: [BrowserRequestLine] = []
        /// Requests let go since the last take, because more than the limit came in.
        var dropped = 0
        /// False where WebKit does not report requests, so there is nothing to list.
        var watching = true
    }
    static let limit = 500
    /// The answers that came in last, so that a resource the page could not use is told apart from one that failed.
    static let remembered = 100

    private(set) var entries: [BrowserRequestLine] = []
    private(set) var dropped = 0
    private var recent: [(url: String, status: Int?, mime: String?, failed: Bool)] = []

    mutating func sent(_ id: UInt64, method: String, url: String, kind: String, at time: ContinuousClock.Instant) {
        guard index(id) == nil else { return }
        entries.append(BrowserRequestLine(id: id, method: method, url: url, kind: kind, begun: time))
        trim()
    }
    mutating func redirected(_ id: UInt64, to url: String) {
        guard let at = index(id) else { return }
        entries[at].moved = url == entries[at].url ? nil : url
    }
    /// The answer, or the failure, of a request. Returns it as it is now done.
    @discardableResult
    mutating func completed(_ id: UInt64, method: String, url: String, kind: String, status: Int?, mime: String?, cached: Bool,
                            error: NSError?, at time: ContinuousClock.Instant) -> BrowserRequestLine {
        if index(id) == nil { sent(id, method: method, url: url, kind: kind, at: time) }
        guard let at = index(id) else {
            // Trimmed away at once: only possible with a limit below one.
            return BrowserRequestLine(id: id, method: method, url: url, kind: kind, begun: time, took: .zero)
        }
        var entry = entries[at]
        // Ended early by `navigationFailed` or `leftBehind`, and done after all: what WebKit says now counts.
        entry.cancelled = false
        entry.failure = nil
        entry.status = status
        entry.mime = mime
        entry.cached = cached
        if let error {
            if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled {
                entry.cancelled = true
            } else {
                let words = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                entry.failure = words.isEmpty ? "the request failed (\(error.domain) \(error.code))" : words
            }
        }
        entry.took = max(.zero, time - entry.begun)
        entries[at] = entry
        if !entry.cancelled {
            recent.append((entry.url, entry.status, entry.mime, entry.failed))
            if recent.count > Self.remembered { recent.removeFirst(recent.count - Self.remembered) }
        }
        return entry
    }
    /// Every request still under way ends as cancelled: its web process has gone.
    mutating func abandon(at time: ContinuousClock.Instant) {
        end(at: time) { _ in true }
    }
    /// The page's own document did not open. WebKit does not end its request when a navigation is refused or stopped,
    /// so it ends here: with the reason, or called off. `keepNewest`: another navigation is under way, whose document
    /// is the newest one and goes on.
    mutating func navigationFailed(_ words: String?, keepNewest: Bool, at time: ContinuousClock.Instant) {
        let documents = entries.indices.filter { !entries[$0].done && entries[$0].kind == "document" }
        for at in keepNewest ? Array(documents.dropLast()) : documents {
            if let words { entries[at].failure = words } else { entries[at].cancelled = true }
            entries[at].took = max(.zero, time - entries[at].begun)
        }
    }
    /// A new document came in: what had started before its navigation, and is still under way, was the old one's.
    /// The newest document under way is the one coming in, whenever WebKit said that its request went out.
    mutating func leftBehind(before start: ContinuousClock.Instant, at time: ContinuousClock.Instant) {
        let coming = entries.last { !$0.done && $0.kind == "document" }?.id
        end(at: time) { $0.begun < start && $0.id != coming }
    }
    private mutating func end(at time: ContinuousClock.Instant, _ which: (BrowserRequestLine) -> Bool) {
        for at in entries.indices where !entries[at].done && which(entries[at]) {
            entries[at].cancelled = true
            entries[at].took = max(.zero, time - entries[at].begun)
        }
    }
    /// Hands over the requests that are done, and shows those under way, which stay.
    mutating func take() -> Taken {
        let taken = Taken(done: entries.filter(\.done), pending: entries.filter { !$0.done }, dropped: dropped)
        entries.removeAll(where: \.done)
        dropped = 0
        return taken
    }
    mutating func clear() {
        entries.removeAll()
        recent.removeAll()
        dropped = 0
    }
    /// The latest answer for this URL among the last ones, if it has come.
    func answer(for url: String) -> (status: Int?, mime: String?, failed: Bool)? {
        recent.last { $0.url == url }.map { ($0.status, $0.mime, $0.failed) }
    }

    private func index(_ id: UInt64) -> Int? { entries.lastIndex { $0.id == id } }
    /// More than the limit: the oldest requests that are done go first, then the oldest under way.
    private mutating func trim() {
        while entries.count > Self.limit {
            let at = entries.firstIndex(where: \.done) ?? 0
            entries.remove(at: at)
            dropped += 1
        }
    }
}

/// Words for requests: in the network list, and as the console lines a browser writes when one fails.
enum BrowserNetwork {
    /// Whether a load that is done has been anywhere: not one from WebKit's own store, nor one for which no connection was made. What a
    /// page stopped may have sent something before.
    static func reached(_ status: Int?, _ error: NSError?, cached: Bool) -> Bool {
        if cached { return false }
        guard status == nil, let error, error.domain == NSURLErrorDomain else { return true }
        return ![NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorNotConnectedToInternet, NSURLErrorUnsupportedURL, NSURLErrorBadURL,
                 NSURLErrorAppTransportSecurityRequiresSecureConnection, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff].contains(error.code)
    }

    /// WebKit's resource types, as far as they were seen on macOS 27 (26 is not known to differ). Any other is `other`.
    static func kind(_ type: Int, frame: Bool) -> String {
        switch type {
        case 1: "beacon"
        case 3: frame ? "frame" : "document"
        case 4: "image"
        case 5: "fetch"
        case 6: "font"
        case 10: "script"
        case 11: "stylesheet"
        case 12: "xhr"
        default: "other"
        }
    }

    /// The words of common status codes, as browsers write them.
    static func reason(_ status: Int) -> String? {
        switch status {
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 402: "Payment Required"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 406: "Not Acceptable"
        case 408: "Request Timeout"
        case 409: "Conflict"
        case 410: "Gone"
        case 413: "Content Too Large"
        case 415: "Unsupported Media Type"
        case 418: "I'm a teapot"
        case 422: "Unprocessable Content"
        case 425: "Too Early"
        case 429: "Too Many Requests"
        case 500: "Internal Server Error"
        case 501: "Not Implemented"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        case 504: "Gateway Timeout"
        default: nil
        }
    }

    /// A query parameter whose value is likely a secret: a token, a key, a password, a signature.
    static func secret(_ name: String) -> Bool {
        let name = name.lowercased().filter { $0.isLetter || $0.isNumber }
        if ["key", "sig", "sid", "code", "auth", "authorization", "jwt", "pass", "pwd", "otp"].contains(name) { return true }
        return ["token", "secret", "password", "passwd", "apikey", "signature", "credential", "session", "privatekey"].contains { name.contains($0) }
    }

    /// A URL as the model gets it: a password in it and the values of secret-looking query parameters are left out,
    /// a `data:` URL is named by its type and size, and a long one is cut short.
    static func shown(_ url: String, most: Int = 300) -> String {
        let text: String
        if url.lowercased().hasPrefix("data:") {
            let head = url.dropFirst(5).prefix { $0 != "," }.prefix(60)
            text = "data:\(head),… (\(url.count) characters)"
        } else if var parts = URLComponents(string: url, encodingInvalidCharacters: false) {
            // Only what has to go is changed: the rest of the URL stays as the page wrote it.
            var changed = false
            if parts.percentEncodedPassword?.isEmpty == false {
                parts.percentEncodedPassword = "redacted"
                changed = true
            }
            func hidden(_ item: URLQueryItem) -> Bool { secret(item.name.removingPercentEncoding ?? item.name) && item.value?.isEmpty == false }
            if let items = parts.percentEncodedQueryItems, items.contains(where: hidden) {
                parts.percentEncodedQueryItems = items.map { hidden($0) ? URLQueryItem(name: $0.name, value: "redacted") : $0 }
                changed = true
            }
            text = changed ? parts.string ?? url : url
        } else {
            text = url
        }
        return text.count > most ? String(text.prefix(most - 1)) + "…" : text
    }

    /// `12 ms`, `1.4 s`.
    static func span(_ duration: Duration) -> String {
        let milliseconds = Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        if milliseconds < 1000 { return "\(Int(milliseconds.rounded())) ms" }
        let seconds = milliseconds / 1000
        return seconds < 10 ? String(format: "%.1f s", seconds) : "\(Int(seconds.rounded())) s"
    }

    /// One request on one line: `GET 404 Not Found image http://localhost:5173/logo.png 3 ms`.
    static func line(_ entry: BrowserRequestLine, now: ContinuousClock.Instant) -> String {
        var words = [entry.method]
        if !entry.done {
            words.append("pending")
        } else if entry.cancelled {
            words.append("cancelled")
        } else if entry.failure != nil {
            words.append("failed")
        } else if let status = entry.status {
            words.append(String(status))
            if status >= 400, let reason = reason(status) { words.append(reason) }
        } else {
            words.append("done")
        }
        words.append(entry.kind)
        words.append(shown(entry.url))
        if let moved = entry.moved { words += ["→", shown(moved)] }
        if let took = entry.took {
            if !entry.cancelled { words.append(entry.cached ? "(cache)" : span(took)) }
        } else {
            words.append("(\(span(max(.zero, now - entry.begun))) so far)")
        }
        var text = words.joined(separator: " ")
        if let failure = entry.failure { text += ": " + failure }
        return text
    }

    /// The console line a browser writes for a request that failed, if it writes one. A page that does not open at
    /// all says so through its navigation, and one called off is no error.
    static func console(_ entry: BrowserRequestLine) -> String? {
        guard entry.done, !entry.cancelled else { return nil }
        let url = shown(entry.moved ?? entry.url)
        let method = entry.method == "GET" ? "" : entry.method + " "
        if let failure = entry.failure {
            if entry.kind == "document" { return nil }
            switch entry.kind {
            case "fetch": return "Fetch API cannot load \(method)\(url): \(failure)"
            case "xhr": return "XMLHttpRequest cannot load \(method)\(url): \(failure)"
            default: return "Failed to load \(entry.kind) \(method)\(url): \(failure)"
            }
        }
        guard let status = entry.status, status >= 400 else { return nil }
        let reason = reason(status).map { " (\($0))" } ?? ""
        return "Failed to load resource: the server responded with a status of \(status)\(reason): \(method)\(url)"
    }
}

/// WebKit's own record of every request a page makes. WebKit keeps it to itself (`_setResourceLoadDelegate:` and the
/// calls of `_WKResourceLoadDelegate`), so it is asked for by name: a WebKit without it lists no requests, and
/// nothing else changes. Every value of a load is read only after asking whether it is there.
@MainActor final class BrowserLoadWatch: NSObject {
    weak var tab: BrowserTab?
    private static let setter = NSSelectorFromString("_setResourceLoadDelegate:")

    /// Puts the watch on the web view, or takes it off with nil. False where WebKit has no such thing.
    @discardableResult
    static func attach(_ watch: BrowserLoadWatch?, to webView: WKWebView) -> Bool {
        guard webView.responds(to: setter) else { return false }
        webView.perform(setter, with: watch)
        return true
    }

    struct Load {
        let id: UInt64
        let method: String
        let url: String
        let kind: String
        let cached: Bool
    }
    static func load(_ info: NSObject) -> Load? {
        func value(_ key: String) -> Any? { info.responds(to: NSSelectorFromString(key)) ? info.value(forKey: key) : nil }
        guard let id = (value("resourceLoadID") as? NSNumber)?.uint64Value, let url = value("originalURL") as? URL else { return nil }
        let type = (value("resourceType") as? NSNumber)?.intValue ?? -1
        return Load(id: id, method: (value("originalHTTPMethod") as? String)?.uppercased() ?? "GET", url: url.absoluteString,
                    kind: BrowserNetwork.kind(type, frame: value("parentFrame") != nil),
                    cached: (value("loadedFromCache") as? NSNumber)?.boolValue ?? false)
    }

    @objc(webView:resourceLoad:didSendRequest:)
    func sent(_ webView: WKWebView, _ info: NSObject, _ request: URLRequest) {
        guard let load = Self.load(info) else { return }
        tab?.requestSent(load)
    }
    @objc(webView:resourceLoad:didPerformHTTPRedirection:newRequest:)
    func redirected(_ webView: WKWebView, _ info: NSObject, _ response: URLResponse, _ request: URLRequest) {
        guard let load = Self.load(info), let url = request.url else { return }
        tab?.requestMoved(load, to: url.absoluteString)
    }
    @objc(webView:resourceLoad:didCompleteWithError:response:)
    func completed(_ webView: WKWebView, _ info: NSObject, _ error: NSError?, _ response: URLResponse?) {
        guard let load = Self.load(info) else { return }
        let status = (response as? HTTPURLResponse)?.statusCode
        tab?.requestCompleted(load, status: status, mime: response?.mimeType, error: error)
    }
}
