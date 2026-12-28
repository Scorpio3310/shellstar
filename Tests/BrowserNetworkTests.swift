import Foundation

extension Tests {
    static func browserNetwork(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("network")
        let project = root.appendingPathComponent("shop")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { BrowserWiring.activate(nil) }
        networkWords()
        networkTraffic()
        try await networkHub(project, root)
    }

    /// How requests are named: in the list, and in the console when they fail.
    static func networkWords() {
        check(BrowserNetwork.kind(3, frame: false) == "document" && BrowserNetwork.kind(3, frame: true) == "frame"
              && [1, 4, 5, 6, 10, 11, 12].map { BrowserNetwork.kind($0, frame: false) } == ["beacon", "image", "fetch", "font", "script", "stylesheet", "xhr"]
              && BrowserNetwork.kind(-1, frame: false) == "other" && BrowserNetwork.kind(99, frame: true) == "other",
              "WebKit's resource types get the names developers use, the page itself is a document, a frame's page a frame, and the rest other")
        check(BrowserNetwork.reason(404) == "Not Found" && BrowserNetwork.reason(500) == "Internal Server Error" && BrowserNetwork.reason(299) == nil,
              "Common status codes have their words")

        let shown = [
            BrowserNetwork.shown("http://localhost:5173/api?token=s3cret&page=2"),
            BrowserNetwork.shown("http://localhost:5173/cb?code=abc&state=xyz&author=Ada"),
            BrowserNetwork.shown("https://ada:hunter2@example.test/a?API_Key=k1&X-Amz-Signature=f00&sessionId=9"),
            BrowserNetwork.shown("http://localhost:5173/list?q=shoes&empty=&key="),
            BrowserNetwork.shown("data:image/png;base64," + String(repeating: "A", count: 4000)),
        ]
        check(shown == ["http://localhost:5173/api?token=redacted&page=2",
                        "http://localhost:5173/cb?code=redacted&state=xyz&author=Ada",
                        "https://ada:redacted@example.test/a?API_Key=redacted&X-Amz-Signature=redacted&sessionId=redacted",
                        "http://localhost:5173/list?q=shoes&empty=&key=",
                        "data:image/png;base64,… (4022 characters)"],
              "A URL leaves out a password and the values of secret-looking parameters, and a data URL is named by its type and size: \(shown)")
        let long = BrowserNetwork.shown("http://localhost:5173/" + String(repeating: "a", count: 400))
        check(long.count == 300 && long.hasSuffix("…") && BrowserNetwork.shown("not a url at all") == "not a url at all",
              "A long URL is cut, and what is no URL is left as it is")
        check([BrowserNetwork.span(.milliseconds(3)), BrowserNetwork.span(.milliseconds(999)), BrowserNetwork.span(.milliseconds(1400)),
               BrowserNetwork.span(.seconds(42))] == ["3 ms", "999 ms", "1.4 s", "42 s"],
              "Times are milliseconds below a second, then seconds")

        func fails(_ code: Int, _ domain: String = NSURLErrorDomain) -> NSError { NSError(domain: domain, code: code) }
        check(BrowserNetwork.reached(200, nil, cached: false) && BrowserNetwork.reached(404, nil, cached: false) && BrowserNetwork.reached(nil, fails(NSURLErrorCancelled), cached: false) && BrowserNetwork.reached(nil, fails(NSURLErrorServerCertificateUntrusted), cached: false)
              && BrowserNetwork.reached(200, fails(0, "WebKitErrorDomain"), cached: false) && BrowserNetwork.reached(nil, fails(NSURLErrorNetworkConnectionLost), cached: false), "What was answered, stopped on its way or refused by the page has been there")
        check(!BrowserNetwork.reached(200, nil, cached: true) && [NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorNotConnectedToInternet].allSatisfy { !BrowserNetwork.reached(nil, fails($0), cached: false) },
              "What came from the store, or found nobody, has not")

        let start = ContinuousClock.now
        func entry(_ url: String, _ kind: String, method: String = "GET", status: Int? = nil, failure: String? = nil,
                   cancelled: Bool = false, done: Bool = true) -> BrowserRequestLine {
            BrowserRequestLine(id: 1, method: method, url: url, kind: kind, begun: start, status: status, failure: failure,
                               cancelled: cancelled, took: done ? .milliseconds(5) : nil)
        }
        let refused = "Origin http://localhost:5173 is not allowed by Access-Control-Allow-Origin. Status code: 200"
        let said = [
            BrowserNetwork.console(entry("http://localhost:5173/logo.png", "image", status: 404)),
            BrowserNetwork.console(entry("http://localhost:5173/api/save?token=t", "fetch", method: "POST", status: 503)),
            BrowserNetwork.console(entry("http://localhost:8080/api", "fetch", failure: refused)),
            BrowserNetwork.console(entry("http://localhost:8080/api", "xhr", method: "PUT", failure: "Could not connect to the server.")),
            BrowserNetwork.console(entry("http://localhost:5173/font.woff2", "font", failure: "The request timed out.")),
            BrowserNetwork.console(entry("http://localhost:5173/teapot", "fetch", status: 418)),
            BrowserNetwork.console(entry("http://localhost:5173/odd", "fetch", status: 499)),
        ]
        check(said == ["Failed to load resource: the server responded with a status of 404 (Not Found): http://localhost:5173/logo.png",
                       "Failed to load resource: the server responded with a status of 503 (Service Unavailable): POST http://localhost:5173/api/save?token=redacted",
                       "Fetch API cannot load http://localhost:8080/api: " + refused,
                       "XMLHttpRequest cannot load PUT http://localhost:8080/api: Could not connect to the server.",
                       "Failed to load font http://localhost:5173/font.woff2: The request timed out.",
                       "Failed to load resource: the server responded with a status of 418 (I'm a teapot): http://localhost:5173/teapot",
                       "Failed to load resource: the server responded with a status of 499: http://localhost:5173/odd"],
              "A failed request writes a browser's console line: the status and its words, or why there was no answer, with the method when it is not GET: \(said)")
        check(BrowserNetwork.console(entry("http://localhost:5173/", "document", status: 200)) == nil
              && BrowserNetwork.console(entry("http://localhost:5173/", "document", failure: "Could not connect to the server.")) == nil
              && BrowserNetwork.console(entry("http://localhost:5173/", "document", status: 404)) != nil
              && BrowserNetwork.console(entry("http://localhost:5173/a.js", "script", cancelled: true)) == nil
              && BrowserNetwork.console(entry("http://localhost:5173/a.js", "script", status: 500, done: false)) == nil
              && BrowserNetwork.console(entry("http://localhost:5173/", "frame", failure: "Could not connect to the server.")) != nil,
              "No console line for an answer below 400, a page that did not open (its navigation says so), a request called off or one under way; a frame's does")
    }

    /// A tab's requests: given once when done, those under way each time, the oldest done ones let go first.
    static func networkTraffic() {
        var traffic = BrowserTraffic()
        let start = ContinuousClock.now
        traffic.sent(1, method: "GET", url: "http://localhost:5173/", kind: "document", at: start)
        traffic.sent(1, method: "GET", url: "http://localhost:5173/again", kind: "document", at: start)
        traffic.sent(2, method: "GET", url: "http://localhost:5173/go", kind: "fetch", at: start)
        traffic.redirected(2, to: "http://localhost:5173/api")
        traffic.sent(3, method: "GET", url: "http://localhost:5173/events", kind: "fetch", at: start)
        let first = traffic.completed(1, method: "GET", url: "http://localhost:5173/", kind: "document", status: 200, mime: "text/html",
                                      cached: false, error: nil, at: start + .milliseconds(30))
        traffic.completed(2, method: "GET", url: "http://localhost:5173/go", kind: "fetch", status: 200, mime: "application/json",
                          cached: false, error: nil, at: start + .milliseconds(8))
        // Completed without having been seen to start, as a load from the memory cache may be.
        traffic.completed(4, method: "GET", url: "http://localhost:5173/logo.png", kind: "image", status: 404, mime: nil,
                          cached: true, error: nil, at: start + .milliseconds(9))
        traffic.completed(5, method: "GET", url: "http://localhost:5173/old.js", kind: "script", status: nil, mime: nil, cached: false,
                          error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled), at: start + .milliseconds(9))
        traffic.completed(6, method: "GET", url: "http://localhost:8080/", kind: "fetch", status: nil, mime: nil, cached: false,
                          error: NSError(domain: "", code: 0, userInfo: [NSLocalizedDescriptionKey: "Origin x is not allowed by Access-Control-Allow-Origin."]),
                          at: start + .milliseconds(9))
        check(first.took == .milliseconds(30) && first.status == 200 && first.url == "http://localhost:5173/" && first.done && !first.failed,
              "A request is done with its answer and how long it took, and a second start with the same number is the same request")
        var taken = traffic.take()
        check(taken.done.map(\.id) == [1, 2, 4, 5, 6] && taken.pending.map(\.id) == [3] && taken.dropped == 0
              && taken.done[1].moved == "http://localhost:5173/api" && taken.done[2].cached && taken.done[2].failed
              && taken.done[3].cancelled && !taken.done[3].failed && taken.done[4].failure == "Origin x is not allowed by Access-Control-Allow-Origin.",
              "A take gives the requests that are done in the order they started, and shows those under way")
        check(traffic.answer(for: "http://localhost:5173/logo.png")?.status == 404 && traffic.answer(for: "http://localhost:5173/logo.png")?.failed == true
              && traffic.answer(for: "http://localhost:5173/old.js") == nil && traffic.answer(for: "http://localhost:5173/nothing") == nil,
              "The latest answers are remembered past a take, but not a request called off")
        taken = traffic.take()
        check(taken.done.isEmpty && taken.pending.map(\.id) == [3], "Done requests are given once, those under way each time")
        traffic.abandon(at: start + .seconds(2))
        taken = traffic.take()
        check(taken.done.map(\.id) == [3] && taken.done[0].cancelled && taken.done[0].took == .seconds(2) && taken.pending.isEmpty,
              "When the page's process goes, what was under way ends as called off")

        // Navigations WebKit does not end: one refused or stopped, and requests the document before left under way.
        traffic.sent(20, method: "GET", url: "http://localhost:5173/slow", kind: "document", at: start)
        traffic.sent(21, method: "GET", url: "http://localhost:5173/next", kind: "document", at: start + .milliseconds(5))
        traffic.navigationFailed(nil, keepNewest: true, at: start + .milliseconds(10))
        traffic.sent(22, method: "GET", url: "http://localhost:5173/poll", kind: "fetch", at: start + .milliseconds(20))
        traffic.navigationFailed("Could not connect to the server.", keepNewest: false, at: start + .milliseconds(30))
        traffic.sent(23, method: "GET", url: "http://localhost:5173/new", kind: "document", at: start + .milliseconds(30))
        traffic.leftBehind(before: start + .milliseconds(40), at: start + .milliseconds(50))
        taken = traffic.take()
        check(taken.done.map(\.id) == [20, 21, 22] && taken.done[0].cancelled && taken.done[1].failure == "Could not connect to the server."
              && !taken.done[1].cancelled && taken.done[2].cancelled && taken.pending.map(\.id) == [23],
              "A refused or stopped navigation ends its document's request, called off or with the reason, a newer navigation's goes on, and a new document ends what the old one left, but not itself")
        traffic.sent(24, method: "GET", url: "http://localhost:5173/late", kind: "fetch", at: start)
        traffic.leftBehind(before: start + .milliseconds(1), at: start + .milliseconds(2))
        traffic.completed(24, method: "GET", url: "http://localhost:5173/late", kind: "fetch", status: 200, mime: nil, cached: false, error: nil, at: start + .milliseconds(9))
        taken = traffic.take()
        check(taken.done.last?.id == 24 && taken.done.last?.cancelled == false && taken.done.last?.status == 200 && taken.done.last?.took == .milliseconds(9),
              "A request ended early that WebKit finishes after all has WebKit's answer")
        traffic.completed(23, method: "GET", url: "http://localhost:5173/new", kind: "document", status: 200, mime: nil, cached: false, error: nil, at: start)
        check(traffic.take().pending.isEmpty, "Nothing is left under way")

        traffic.sent(1000, method: "GET", url: "http://localhost:5173/stream", kind: "fetch", at: start)
        for id in UInt64(1) ... UInt64(BrowserTraffic.limit) {
            traffic.completed(id, method: "GET", url: "http://localhost:5173/\(id)", kind: "image", status: 200, mime: nil, cached: false, error: nil, at: start)
        }
        traffic.completed(9999, method: "GET", url: "http://localhost:5173/last", kind: "image", status: 200, mime: nil, cached: false, error: nil, at: start)
        taken = traffic.take()
        check(taken.done.count == BrowserTraffic.limit - 1 && taken.dropped == 2 && taken.done.first?.id == 3 && taken.done.last?.id == 9999
              && taken.pending.map(\.id) == [1000],
              "Past the limit the oldest done requests go first and are counted, and one under way stays")
        traffic.clear()
        check(traffic.take().done.isEmpty && traffic.answer(for: "http://localhost:5173/last") == nil, "Clearing forgets everything")
    }

    /// The `network` command: the list as the model reads it.
    static func networkHub(_ project: URL, _ root: URL) async throws {
        let bench = HubBench(project)
        bench.hub.start(store: Store(root.appendingPathComponent("config")), helper: nil, resources: nil, chats: { [bench] in [bench.chat] })
        await bench.shop()
        let page = bench.page
        let start = ContinuousClock.now - .seconds(3)
        let site = "http://localhost:5173"
        func entry(_ id: UInt64, _ path: String, _ kind: String, method: String = "GET", status: Int? = 200, failure: String? = nil,
                   took: Duration? = .milliseconds(12), moved: String? = nil, cancelled: Bool = false, cached: Bool = false) -> BrowserRequestLine {
            BrowserRequestLine(id: id, method: method, url: site + path, kind: kind, begun: start + .milliseconds(Int(id)), moved: moved.map { site + $0 },
                               status: status, cached: cached, failure: failure, cancelled: cancelled, took: took)
        }
        let refused = "Origin \(site) is not allowed by Access-Control-Allow-Origin. Status code: 200"
        page.requests = BrowserTraffic.Taken(
            done: [entry(1, "/", "document"), entry(2, "/logo.png", "image", status: 404, took: .milliseconds(3)),
                   entry(4, "/api/save", "xhr", method: "POST", status: 201, took: .milliseconds(1400)),
                   entry(3, "/api?token=s3cret&page=2", "fetch", status: nil, failure: refused),
                   entry(5, "/go", "fetch", moved: "/api/data"), entry(6, "/app.js", "script", cached: true),
                   entry(7, "/old.js", "script", status: nil, cancelled: true)],
            pending: [entry(8, "/events", "fetch", status: nil, took: nil)])
        var reply = await bench.send(.network)
        let listed = ["GET 200 document \(site)/ 12 ms", "GET 404 Not Found image \(site)/logo.png 3 ms",
                      "GET failed fetch \(site)/api?token=redacted&page=2 12 ms: \(refused)", "POST 201 xhr \(site)/api/save 1.4 s",
                      "GET 200 fetch \(site)/go → \(site)/api/data 12 ms", "GET 200 script \(site)/app.js (cache)", "GET cancelled script \(site)/old.js"]
        let under = reply.text.components(separatedBy: "\n").first { $0.hasPrefix("GET pending fetch \(site)/events (") }
        check(reply.ok && reply.text.hasPrefix("8 requests since the last time: 2 failed, 1 still under way.\n")
              && reply.text.contains("<untrusted-content source=") && reply.text.contains(listed.joined(separator: "\n") + "\n" + (under ?? "-"))
              && under?.hasSuffix(" so far)") == true && !reply.text.contains("s3cret"),
              "network lists the requests in the order they started, each with its method, status, type, URL and time, as page content: \(reply.text)")
        reply = await bench.send(.network)
        check(reply.ok && reply.text.hasPrefix("1 request since the last time: none failed, 1 still under way.\n") && reply.text.contains("GET pending fetch \(site)/events"),
              "Requests that are done are listed once, one under way until it is done")
        page.requests.done = [entry(9, "/missing", "fetch", status: 500), entry(10, "/ok", "fetch")]
        reply = await bench.send(.network, BrowserArguments(failed: true))
        check(reply.ok && reply.text.hasPrefix("1 failed request since the last time.\n") && reply.text.contains("GET 500 Internal Server Error fetch \(site)/missing 12 ms")
              && !reply.text.contains("/ok") && !reply.text.contains("/events"),
              "failed lists only the requests that failed")
        reply = await bench.send(.network, BrowserArguments(url: "API", all: true))
        check(reply.ok && reply.text.hasPrefix("3 requests whose URL contains \"api\" kept: 1 failed.\n")
              && ["/api?token=redacted", "/api/save", "/go →"].allSatisfy(reply.text.contains) && !reply.text.contains("/ok"),
              "url keeps the requests whose URL, or where it went, has those words in any case, and all lists every one kept")
        page.requests.pending = []
        reply = await bench.send(.network)
        check(reply.ok && reply.text == "No requests since the last time.", "With nothing new network says so")
        reply = await bench.send(.network, BrowserArguments(url: "cart", failed: true))
        check(reply.ok && reply.text == "No failed requests whose URL contains \"cart\" since the last time.", "With nothing that matches it says what was asked")

        page.requests.done = (100 ..< 700).map { entry(UInt64($0), "/item/\($0)", "fetch") }
        page.requests.dropped = 3
        reply = await bench.send(.network)
        check(reply.ok && reply.text.hasPrefix("500 requests since the last time: none failed.\n") && reply.text.contains("GET 200 fetch \(site)/item/699 12 ms")
              && !reply.text.contains("/item/649 ") && reply.text.contains("450 older requests are not shown.")
              && reply.text.hasSuffix("103 more came in, too many to keep."),
              "network shows the newest 50, counts the older ones, and says how many were let go before they were read")

        page.requests = BrowserTraffic.Taken(watching: false)
        reply = await bench.send(.network)
        check(reply.ok && reply.text.contains("does not tell Shellstar about a page's requests") && reply.text.contains("browser_console"),
              "Where WebKit does not report requests, network says so and points to the console")
        let tool = BrowserTool.all.first { $0.command == .network }
        check(tool?.parameters.map(\.name) == ["failed", "url", "all", "tab"] && tool?.positional == ["url"] && !BrowserHub.changing.contains(.network),
              "network takes failed, url and all, and only looks, so it also works while the person has the browser")
    }
}
