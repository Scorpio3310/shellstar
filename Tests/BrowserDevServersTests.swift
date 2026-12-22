import Foundation
import AppKit
import SwiftUI
import SwiftTerm

/// Stands behind a terminal's gate in place of the terminal, and writes down what the gate let through, so that a
/// link the gate does not take opens nothing on this Mac.
@MainActor private final class GateRecorder: TerminalViewDelegate {
    var links: [String] = []
    var ranges: [(Int, Int)] = []
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func send(source: TerminalView, data: ArraySlice<UInt8>) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) { links.append(request.link) }
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) { links.append("old:" + link) }
    func bell(source: TerminalView) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) { ranges.append((startY, endY)) }
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) {}
}

/// SwiftTerm's older way of asking for a link, which it still uses, without the warning that it is old.
@MainActor private protocol OldLinks {
    func requestOpenLink(source: TerminalView, link: String, params: [String: String])
}
extension TerminalGate: OldLinks {}

/// A view in the page that takes the keyboard, as a web view does.
private final class KeyTaker: NSView {
    override var acceptsFirstResponder: Bool { true }
}

extension Tests {
    static func browserDevServers(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("devservers")
        let project = root.appendingPathComponent("site")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { BrowserWiring.activate(nil) }
        devServerAddresses()
        devServerAnnouncements()
        devServerMemory()
        try await devServerScreen()
        try await devServerGate(project)
        try await devServerDecisions(project)
        try await devServerKeyboard(project)
        try await devServerPrograms(project)
        try await devServerBar(project, root)
        try await devServerEngine(project)
    }

    /// The address finder on the lines dev servers print, and on what is not a page on this Mac.
    static func devServerAddresses() {
        func found(_ line: String) -> [String] { DevServerWatch.addresses(in: line).map(\.absoluteString) }
        LocalNames.standIn(resolvers: ["test": "nameserver 127.0.0.1"])
        defer { LocalNames.stand.withLock { $0 = nil } }
        let table: [(String, [String], String)] = [
            ("  ➜  Local:   http://localhost:5173/", ["http://localhost:5173/"], "Vite"),
            ("  ➜  Network: use --host to expose", [], "Vite's line without an address"),
            ("   - Local:        http://localhost:3000", ["http://localhost:3000"], "Next.js"),
            ("   - Network:      http://192.168.1.20:3000", [], "Next.js on the local network"),
            ("Starting development server at http://127.0.0.1:8000/", ["http://127.0.0.1:8000/"], "Django"),
            ("* Listening on http://127.0.0.1:3000", ["http://127.0.0.1:3000"], "Rails on IPv4"),
            ("* Listening on http://[::1]:3000", ["http://[::1]:3000"], "Rails on IPv6"),
            ("Serving HTTP on :: port 8000 (http://[::]:8000/) ...", ["http://[::1]:8000/"], "Python's http.server on every address"),
            ("Serving HTTP on 0.0.0.0 port 8000 (http://0.0.0.0:8000/) ...", ["http://127.0.0.1:8000/"], "Python's http.server on IPv4"),
            ("Your site is at https://app.test.", ["https://app.test"], "a .test site"),
            ("Admin: http://shop.localhost:4321/admin, shop: http://shop.localhost:4321/", ["http://shop.localhost:4321/admin", "http://shop.localhost:4321/"],
             "two addresses under localhost"),
            ("  ┃ Local    http://localhost:4321/", ["http://localhost:4321/"], "Astro, with a box line"),
            ("│http://localhost:6006/│", ["http://localhost:6006/"], "an address between box lines"),
            ("Open \"http://localhost:3000/login?next=%2F\" now", ["http://localhost:3000/login?next=%2F"], "quotes"),
            ("(see http://localhost:8080/docs).", ["http://localhost:8080/docs"], "brackets and a full stop"),
            ("[http://[::1]:3000]", ["http://[::1]:3000"], "square brackets around an IPv6 address"),
            ("<http://localhost:9000/>", ["http://localhost:9000/"], "angle brackets"),
            ("'http://localhost:4000', **http://localhost:5000**", ["http://localhost:4000", "http://localhost:5000"], "single quotes and bold"),
            ("“http://localhost:7070/”", ["http://localhost:7070/"], "curly quotes"),
            ("http://localhost:8000/wiki/Foo_(bar)", ["http://localhost:8000/wiki/Foo_(bar)"], "a bracket that belongs to the path"),
            ("HTTP://LOCALHOST:3000/", ["HTTP://LOCALHOST:3000/"], "capitals"),
            ("\u{1B}[32m➜\u{1B}[39m  \u{1B}[1mLocal\u{1B}[22m:   \u{1B}[36mhttp://localhost:\u{1B}[1m5173\u{1B}[22m/\u{1B}[39m",
             ["http://localhost:5173/"], "colours in the middle of the address"),
            ("\u{1B}]8;;http://localhost:3000\u{07}docs\u{1B}]8;;\u{07} http://localhost:3001", ["http://localhost:3001"],
             "a hyperlink escape, whose hidden target is not printed"),
            ("\u{1B}(B\u{1B}[mhttp://localhost:7000\r", ["http://localhost:7000"], "a character set escape and a carriage return"),
            ("Docs: https://vitejs.dev/guide/", [], "a site on the web"),
            ("http://localhost.evil.com:3000 http://127.0.0.1.nip.io:8080 http://10.0.0.5:8080", [], "names that only look local"),
            ("ftp://localhost/ file:///tmp/a.html ws://localhost:24678", [], "other schemes"),
            ("xhttp://localhost:3000 http:// https:///", [], "a longer word, and no host"),
            ("http://localhost:99999/", [], "a port that cannot be"),
            ("· Use the browser beside this chat. Open http://127.0.0.1:528\u{2026}", [], "an address cut short with an ellipsis, as Codex's status line cuts the prompt"),
            ("Open http://127.0.0.1:5281/reset\u{2026} and http://localhost:3000/", ["http://localhost:3000/"], "the whole address after one cut short"),
        ]
        for (line, expected, what) in table {
            let got = found(line)
            check(got == expected, "The address finder reads \(what)" + (got == expected ? "" : ": \(got)"))
        }
        let many = String(repeating: "http://localhost:3000/ ", count: 20)
        check(DevServerWatch.addresses(in: many).count == DevServerWatch.mostPerLine, "A line gives a few addresses at most")
        check(found(String(repeating: "x", count: 3000) + " http://localhost:3000/").count == 1 && found("plain words").isEmpty,
              "A long line is read, and a line without :// is not looked at")

        let key = { (text: String) in DevServerWatch.key(URL(string: text)!) }
        check(key("http://localhost:5173/") == key("http://localhost:5173") && key("HTTP://LOCALHOST:5173") == key("http://localhost:5173")
              && key("http://localhost:5173/cart/") == key("http://localhost:5173/cart") && key("http://localhost:80/") == key("http://localhost"),
              "An address with or without a trailing /, in capitals or with the scheme's own port, is the same address")
        check(key("http://localhost:5173/a") != key("http://localhost:5173/b") && key("http://localhost:5173/?x=1") != key("http://localhost:5173/")
              && key("http://localhost:5173") != key("https://localhost:5173"), "Another path, query or scheme is another address")
        let server = { (text: String) in DevServerWatch.server(URL(string: text)!) }
        check(server("http://localhost:3000/a") == server("http://127.0.0.1:3000/b") && server("http://[::1]:3000") == server("http://localhost:3000")
              && server("http://localhost:3000") != server("http://localhost:3001") && server("http://app.test") != server("http://localhost")
              && server("http://localhost") == server("http://localhost:80"),
              "localhost, 127.0.0.1 and [::1] on one port are one server; another port or name is another")
        check(DevServerWatch.page(URL(string: "http://0.0.0.0:3000/x?y#z")!)?.absoluteString == "http://127.0.0.1:3000/x?y#z"
              && DevServerWatch.page(URL(string: "https://[::]/")!)?.absoluteString == "https://[::1]/"
              && DevServerWatch.page(URL(string: "http://localhost:3000")!)?.absoluteString == "http://localhost:3000"
              && DevServerWatch.page(URL(string: "https://example.com")!) == nil && DevServerWatch.page(URL(string: "file:///tmp/a.html")!) == nil,
              "A server on every address opens at the Mac's own loopback address; other sites and files are no dev server")
        check(TerminalGate.web("http://localhost:5173/") != nil && TerminalGate.web(" https://example.com ") != nil
              && TerminalGate.web("/Users/someone/file.txt") == nil && TerminalGate.web("mailto:a@b.c") == nil && TerminalGate.web("http://") == nil,
              "The gate passes on web links only")
    }

    /// Each address once per chat, and a limit on how many are remembered.
    static func devServerMemory() {
        let watch = DevServerWatch()
        let urls = ["http://localhost:5173/", "http://localhost:5173", "http://127.0.0.1:5173/", "http://localhost:3000"].map { URL(string: $0)! }
        check(watch.fresh(urls).map(\.absoluteString) == ["http://localhost:5173/", "http://127.0.0.1:5173/", "http://localhost:3000"],
              "Each address is given once, with or without its trailing /")
        check(watch.fresh(urls).isEmpty && DevServerWatch().fresh(urls).count == 3, "An address shown before is not given again; another chat has its own")
        let flood = (0 ..< DevServerWatch.mostRemembered).map { URL(string: "http://localhost:\(10_000 + $0)/")! }
        check(watch.fresh(flood).count == flood.count && watch.fresh([urls[0]]).count == 1 && watch.fresh([flood.last!]).isEmpty,
              "Past its limit the watch lets go of the oldest addresses first")
    }

    /// The watch reads the changed rows of a real terminal: wrapped lines joined, the cursor's line held back.
    static func devServerScreen() async throws {
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 240), font: TerminalFont.font(TerminalFont.standard),
                                            options: TerminalOptions(cols: 40, rows: 12, scrollback: 200))
        let watch = DevServerWatch()
        watch.watching = { true }
        func feed(_ text: String, _ mark: String) async -> Bool {
            view.feed(text: text)
            return await until { String(decoding: view.getBufferAsData(), as: UTF8.self).contains(mark) }
        }
        let size = view.terminalDimensions
        check(size.cols >= 20 && size.rows >= 4, "A terminal of known size for the checks (\(size.cols)×\(size.rows))")
        let all = { (watch: DevServerWatch) in watch.fresh(in: view, from: 0, to: size.rows - 1).map(\.absoluteString) }

        check(await feed("\u{1B}[2J\u{1B}[H\r\n  \u{1B}[32mVITE\u{1B}[0m v6.0.0  ready in 312 ms\r\n\r\n  ➜  Local:   \u{1B}[36mhttp://localhost:\u{1B}[1m5173\u{1B}[22m/\u{1B}[39m\r\n  ➜  Network: use --host to expose\r\n", "expose"),
              "Vite's banner is on the screen")
        check(all(watch) == ["http://localhost:5173/"], "The watch finds Vite's address in the screen's rows, without its colours")
        check(all(watch).isEmpty, "The same address on the screen is not given again")
        watch.watching = { false }
        check(await feed("http://localhost:3000/\r\n", "3000"), "Another address is printed")
        check(all(watch).isEmpty, "While the browser or its dev-server setting is off, nothing is read")
        watch.watching = { true }

        let long = "http://localhost:4321/" + String(repeating: "deep/", count: size.cols / 5 + 2) + "end"
        check(await feed("\u{1B}[2J\u{1B}[HLocal: " + long + "\r\nnext\r\n", "next"), "A long address wraps onto the next row")
        check(all(watch) == [long], "A row that wraps is joined to the next, and the whole address is found")
        // The row that wraps on is the one that changed, and its start is above it.
        check(await feed("\u{1B}[2J\u{1B}[HLocal: " + long.replacingOccurrences(of: "end", with: "two") + "\r\n", "two"), "Another long address")
        let second = watch.fresh(in: view, from: 1, to: 1).map(\.absoluteString)
        check(second == [long.replacingOccurrences(of: "end", with: "two")], "A changed row that continues a line is read with the row it continues")

        check(await feed("\u{1B}[2J\u{1B}[Hfirst http://localhost:7001/\r\n\r\n\r\nlast http://localhost:7002/\r\n", "7002"), "Two addresses, rows apart")
        check(watch.fresh(in: view, from: 3, to: 3).map(\.absoluteString) == ["http://localhost:7002/"],
              "Only the rows that changed are read")
        check(watch.fresh(in: view, from: 0, to: 0).map(\.absoluteString) == ["http://localhost:7001/"], "And the others when they change")
        check(watch.fresh(in: view, from: size.rows + 40, to: size.rows + 50).isEmpty && watch.fresh(in: view, from: 5, to: 2).isEmpty
              && watch.fresh(in: view, from: -10, to: -1).isEmpty, "Rows that are not on the screen give nothing")

        // Typed at a prompt: the cursor is on it, and the address may not be finished yet.
        check(await feed("\u{1B}[2J\u{1B}[H$ curl http://localhost:80", ":80"), "An address is being typed at a prompt")
        check(all(watch).isEmpty, "An address on the cursor's line waits: it may still be typed")
        check(await feed("81/api\r\n{\"ok\":true}\r\n", "ok"), "The line is finished")
        check(watch.fresh(in: view, from: 1, to: 1).map(\.absoluteString) == ["http://localhost:8081/api"],
              "Once the cursor has left the line it is read, whole, though its row did not change")
    }

    /// The gate hands web links to the browser first, and tells of changed rows.
    static func devServerGate(_ project: URL) async throws {
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 240), font: TerminalFont.font(TerminalFont.standard),
                                            options: TerminalOptions(cols: 40, rows: 12, scrollback: 200))
        let recorder = GateRecorder()
        let gate = TerminalGate(view, passingOn: recorder)
        check(view.notifyUpdateChanges, "The gate asks the terminal to tell which rows changed")
        var asked: [URL] = []
        var answer = true
        gate.opensLink = { asked.append($0); return answer }
        gate.requestOpenLink(source: view, request: TerminalLinkRequest(link: "http://localhost:5173/cart", params: [:], isExplicit: false))
        check(asked.map(\.absoluteString) == ["http://localhost:5173/cart"] && recorder.links.isEmpty,
              "A web link the browser takes is not opened by the terminal as well")
        answer = false
        gate.requestOpenLink(source: view, request: TerminalLinkRequest(link: "https://example.com/", params: [:], isExplicit: true))
        check(asked.count == 2 && recorder.links == ["https://example.com/"], "A link the browser does not take goes on to the terminal")
        gate.requestOpenLink(source: view, request: TerminalLinkRequest(link: "/tmp/notes.txt", params: [:], isExplicit: false))
        gate.requestOpenLink(source: view, request: TerminalLinkRequest(link: "mailto:someone@example.com", params: [:], isExplicit: false))
        check(asked.count == 2 && recorder.links.suffix(2) == ["/tmp/notes.txt", "mailto:someone@example.com"],
              "A path or another kind of link is not offered to the browser at all")
        answer = true
        (gate as OldLinks).requestOpenLink(source: view, link: "http://localhost:3000", params: [:])
        check(asked.last?.absoluteString == "http://localhost:3000" && !recorder.links.contains("old:http://localhost:3000"),
              "SwiftTerm's older way of asking goes through the browser too")

        var rows: [(Int, Int)] = []
        gate.printed = { source, start, end in if source === view { rows.append((start, end)) } }
        gate.rangeChanged(source: view, startY: 2, endY: 5)
        let other = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 240), font: TerminalFont.font(TerminalFont.standard),
                                             options: TerminalOptions(cols: 40, rows: 12, scrollback: 200))
        gate.rangeChanged(source: other, startY: 0, endY: 1)
        check(rows.count == 1 && rows[0] == (2, 5) && recorder.ranges.count == 2, "Changed rows of its own terminal go to the watch, and on to the terminal")

        // A chat as the window makes it: the gate, the watch and the chat's callback in place.
        let chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        guard let chatGate = chat.view.terminalDelegate as? TerminalGate else { fatalError("FAILED: a chat's terminal has its gate") }
        var reached: [(String, DevServerSource)] = []
        // Always true: nothing may go on to the terminal, which would open the person's own browser.
        chat.devServer = { _, url, source in reached.append((url.absoluteString, source)); return true }
        chat.servers.watching = { true }
        chatGate.requestOpenLink(source: chat.view, request: TerminalLinkRequest(link: "http://localhost:5173/", params: [:], isExplicit: false))
        check(reached.count == 1 && reached[0] == ("http://localhost:5173/", .link), "A link clicked in a chat's terminal reaches the chat's browser")
        chat.view.feed(text: "  ➜  Local:   http://localhost:5174/\r\n")
        check(await until { String(decoding: chat.view.getBufferAsData(), as: UTF8.self).contains("5174") }, "A chat's program prints its address")
        let size = chat.view.terminalDimensions
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        check(reached.count == 1, "A printed address waits a moment, in case it is still being drawn")
        check(await until { reached.count == 2 } && reached[1] == ("http://localhost:5174/", .printed),
              "Then an address a server announces reaches the chat's browser")
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        try await Task.sleep(for: DevServerWatch.settle * 2)
        check(reached.count == 2, "Once: shown again, it is not given again")

        // A program that draws its own caret, as Claude Code's input does: the address changes while it is typed.
        chat.view.feed(text: "\u{1B}[2J\u{1B}[H> see http://localhost\r\n\r\n")
        check(await until { String(decoding: chat.view.getBufferAsData(), as: UTF8.self).contains("> see") }, "An address is being typed")
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        chat.view.feed(text: "\u{1B}[H> see http://localhost:6006/about\r\n")
        check(await until { String(decoding: chat.view.getBufferAsData(), as: UTF8.self).contains("about") }, "It is typed on")
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        check(await until { reached.count == 3 } && reached.count == 3 && reached[2] == ("http://localhost:6006/about", .mentioned),
              "Only the address that stayed reaches the browser, not each piece of it; in a line that announces no server, only to be offered")
        try await Task.sleep(for: DevServerWatch.settle * 2)
        check(reached.count == 3, "The piece that was typed over never does")

        // What the person asks the agent, with "open" beside an address: the address is theirs, not a server's.
        chat.servers.typed("open http://localhost:6007/cart and check the sum\r")
        chat.view.feed(text: "\u{1B}[2J\u{1B}[H> open http://localhost:6007/cart and check the sum\r\n\r\n> \r\n")
        check(await until { String(decoding: chat.view.getBufferAsData(), as: UTF8.self).contains("6007") }, "The person's request is shown")
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        try await Task.sleep(for: DevServerWatch.settle * 2)
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        try await Task.sleep(for: DevServerWatch.settle * 2)
        check(reached.count == 3, "An address the person typed is neither opened nor offered, though \"open\" is beside it")
        // A typo put right with Delete counts as what it became; a program's address beside it is still found.
        chat.servers.typed("see http://localhost:6007\u{7F}8 too")
        chat.view.feed(text: "  Local: http://localhost:6008/ and http://localhost:6009/\r\n")
        check(await until { String(decoding: chat.view.getBufferAsData(), as: UTF8.self).contains("6009") }, "A server prints two addresses")
        chatGate.rangeChanged(source: chat.view, startY: 0, endY: size.rows - 1)
        check(await until { reached.count == 4 } && reached.count == 4 && reached[3] == ("http://localhost:6009/", .printed),
              "Only the one the person did not type reaches the browser: \(reached.map(\.0))")
    }

    /// Which lines announce a server, beside their address.
    static func devServerAnnouncements() {
        for line in ["  ➜  Local:   http://localhost:5173/", "- Local:        http://localhost:3000", "* Listening on http://127.0.0.1:3000",
                     "Starting development server at http://127.0.0.1:8000/", " * Running on http://127.0.0.1:5000", "Server running at http://localhost:1234",
                     "Serving HTTP on :: port 8000 (http://[::]:8000/) ...", "Web Server is available at http://localhost:1313/ (bind address 127.0.0.1)",
                     "Ready on http://localhost:8787", "<i> [webpack-dev-server] Loopback: http://localhost:8080/", "open your browser on http://localhost:4200/"] {
            check(DevServerWatch.announces(line), "A server announces itself: \(line)")
        }
        for line in ["$ curl http://localhost:3000/api", "docs at http://localhost:5183/", "fetch('http://localhost:3000/dev/reset?all=1')",
                     "http://localhost:4000/", "> see http://localhost:6006/about", "See http://local.example/serve"] {
            check(!DevServerWatch.announces(line), "Not an announcement, the words in the address aside: \(line)")
        }
    }

    /// What the hub does with each page on this Mac, with stand-in pages.
    static func devServerDecisions(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, chat = bench.chat, id = chat.id
        bench.verdicts["localhost:3000"] = .allow
        bench.verdicts["localhost:4000"] = .allow
        bench.sites["http://localhost:5173/"] = "Shop"
        bench.sites["http://localhost:3000/"] = "API"
        bench.sites["http://localhost:4000"] = "Docs"
        bench.sites["http://localhost:5173/cart"] = "Cart"
        let url = { (text: String) in URL(string: text)! }

        hub.policy.enabled = false
        check(!hub.devServer(chat, url: url("http://localhost:5173/"), source: .printed) && !hub.devServer(chat, url: url("http://localhost:5173/"), source: .link)
              && bench.pages.isEmpty && hub.shown.isEmpty, "With the browser off, the terminal keeps its links and addresses")
        hub.policy.enabled = true
        hub.policy.devServers = false
        check(!hub.devServer(chat, url: url("http://localhost:5173/"), source: .printed) && !hub.devServer(chat, url: url("http://localhost:5173/"), source: .link)
              && bench.pages.isEmpty && hub.offers.isEmpty, "With Open Dev Servers Beside the Chat off, the same")
        hub.policy.devServers = true
        check(!hub.devServer(chat, url: url("https://example.com/"), source: .link) && !hub.devServer(chat, url: url("http://192.168.1.20:3000"), source: .printed)
              && bench.pages.isEmpty, "A page that is not on this Mac is not the browser's: it opens as it always did")
        // Claude Code's banner says "API Base URL: http://127.0.0.1:8000" for the model server it talks to.
        hub.modelPort = { 8000 }
        check(!hub.devServer(chat, url: url("http://127.0.0.1:8000"), source: .printed) && !hub.devServer(chat, url: url("http://localhost:8000/v1"), source: .printed)
              && bench.pages.isEmpty && hub.shown.isEmpty && hub.offers.isEmpty,
              "The model server's address in a harness's banner is no dev server: nothing opens, and nothing is offered")
        hub.modelPort = { nil }
        check(hub.devServer(chat, url: url("http://localhost:5173/"), source: .mentioned) && bench.pages.isEmpty
              && hub.offered(id)?.absoluteString == "http://localhost:5173/", "An address in other text is only offered, even in a chat without a page")
        hub.dismissOffer(id)

        check(hub.devServer(chat, url: url("http://localhost:5173/"), source: .printed) && hub.shown.contains(id),
              "A dev server's address in a chat without a page opens beside the chat, and the browser shows")
        let page = bench.page
        check(await until { page.url?.absoluteString == "http://localhost:5173/" }, "The page opens in the chat's tab")
        check(bench.steps.isEmpty && hub.owner(of: id) == .agent && hub.offers[id] == nil, "It is not one of the agent's steps, and it is not offered too")
        check(hub.devServer(chat, url: url("http://127.0.0.1:5173/cart"), source: .printed) && page.opened.count == 1 && hub.offered(id) == nil,
              "Another address of the server that is open changes nothing")
        check(hub.devServer(chat, url: url("http://localhost:3000/"), source: .printed) && page.opened.count == 1
              && hub.offered(id)?.absoluteString == "http://localhost:3000/", "Another server's page is offered while a page is open")
        check(hub.devServer(chat, url: url("http://localhost:4000"), source: .printed) && hub.offered(id)?.absoluteString == "http://localhost:4000",
              "A newer address takes the offer's place")
        check(hub.offerOpensTab(id), "With a page in the front tab, the offer opens a new tab")
        hub.openOffer(chat)
        check(hub.offers[id] == nil, "Open takes the offer away")
        check(await until { bench.page("t2")?.url?.absoluteString == "http://localhost:4000" } && hub.groups[id]?.front == "t2"
              && page.url?.absoluteString == "http://localhost:5173/" && bench.steps.isEmpty,
              "Open opens the offered page in a new tab at the front, which is no step of the agent's")
        _ = hub.devServer(chat, url: url("http://localhost:3000/"), source: .printed)
        hub.dismissOffer(id)
        check(hub.offers[id] == nil && hub.records(id).count == 2, "The close button takes the offer away and opens nothing")

        _ = hub.devServer(chat, url: url("http://localhost:3000/"), source: .printed)
        _ = await bench.send(.open, BrowserArguments(url: "http://localhost:3000/"))
        check(hub.offered(id) == nil && page.url?.absoluteString == "http://localhost:3000/", "An offer is not shown once its page is open anyway, in the agent's tab")
        hub.withdraw(id)
        check(hub.offers[id] == nil, "And it goes")

        hub.takeOver(id)
        check(hub.devServer(chat, url: url("http://localhost:5173/"), source: .printed) && hub.offered(id)?.absoluteString == "http://localhost:5173/"
              && page.url?.absoluteString == "http://localhost:3000/", "While the person has the browser, a printed page is offered, not opened")
        check(hub.devServer(chat, url: url("http://localhost:5173/cart"), source: .link) && hub.owner(of: id) == .user,
              "A link the person clicks opens while they have the browser: it is their own step")
        check(await until { bench.page("t3")?.url?.absoluteString == "http://localhost:5173/cart" && hub.offers[id] == nil } && hub.groups[id]?.front == "t3",
              "In a new tab at the front, since the front tab has a page, and the offer of that server goes")
        check(hub.devServer(chat, url: url("http://localhost:5173/cart"), source: .link) && hub.records(id).count == 3,
              "A link to an address a tab has brings that tab to the front")
        hub.handBack(id)
        _ = hub.devServer(chat, url: url("http://localhost:4000"), source: .printed)
        hub.close(id)
        check(hub.offers[id] == nil, "Closing the chat's tab takes its offer too")

        // What a page goes on to: a link is the person's step, a printed page is asked about as the agent's are.
        let other = HubBench(project)
        other.sites["http://localhost:5173/"] = "Shop"
        other.sites["https://elsewhere.example/"] = "Elsewhere"
        other.redirects["http://localhost:5173/away"] = url("https://elsewhere.example/")
        let away = other.hub
        check(away.devServer(other.chat, url: url("http://localhost:5173/"), source: .link), "A link opens")
        check(await until { other.page.url?.absoluteString == "http://localhost:5173/" } && away.approvals[other.chat.id] == nil,
              "Clicked, it opens without a question")
        _ = away.devServer(other.chat, url: url("http://localhost:5173/away"), source: .link)
        check(await until { other.page("t2")?.url?.absoluteString == "https://elsewhere.example/" } && away.approvals[other.chat.id] == nil,
              "A clicked link goes where its server sends it, as an address the person types does")
        let third = HubBench(project)
        third.sites["https://elsewhere.example/"] = "Elsewhere"
        let printed = third.hub
        _ = printed.devServer(third.chat, url: url("http://localhost:5173/away"), source: .printed)
        third.page.redirects["http://localhost:5173/away"] = url("https://elsewhere.example/")
        check(await until { printed.approvals[third.chat.id] != nil } && printed.approvals[third.chat.id]?.site == "elsewhere.example",
              "A printed page that goes on to another site asks the person first, as the agent's pages do")
        check(printed.devServer(third.chat, url: url("http://localhost:3000/"), source: .printed) && printed.offered(third.chat.id) != nil,
              "While the person is asked about a site, a printed page is offered, not opened")
        printed.decide(third.chat.id, .deny)
        check(await until { printed.approvals[third.chat.id] == nil } && third.page.url?.host() != "elsewhere.example", "Not allowed, it does not go there")
    }

    /// Opening a printed page does not take the keyboard from the terminal; a person's choice of where it goes stays.
    static func devServerKeyboard(_ project: URL) async throws {
        let bench = HubBench(project)
        bench.sites["http://localhost:5173/"] = "Shop"
        let chat = bench.chat, hub = bench.hub
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        let content = NSView(frame: window.contentLayoutRect)
        window.contentView = content
        chat.view.frame = NSRect(x: 0, y: 0, width: 450, height: 500)
        content.addSubview(chat.view)
        let container = BrowserPageContainer(frame: NSRect(x: 450, y: 0, width: 450, height: 500))
        let inPage = KeyTaker(frame: container.bounds)
        container.addSubview(inPage)
        content.addSubview(container)
        check(window.makeFirstResponder(chat.view) && window.firstResponder === chat.view, "The terminal has the keyboard")
        check(hub.devServer(chat, url: URL(string: "http://localhost:5173/")!, source: .printed), "A printed page opens")
        // A page view that takes the keyboard on its way in.
        window.makeFirstResponder(inPage)
        check(await until { window.firstResponder === chat.view } && bench.page.url != nil, "The keyboard goes back to the terminal")
        // The pane is in by now: a person who clicks into it later keeps the keyboard there.
        try await Task.sleep(for: .milliseconds(300))
        window.makeFirstResponder(inPage)
        try await Task.sleep(for: .milliseconds(300))
        check(window.firstResponder === inPage, "Once the page is in, a click into it is the person's, and the keyboard stays there")

        let second = HubBench(project)
        second.sites["http://localhost:5173/"] = "Shop"
        window.makeFirstResponder(inPage)
        second.chat.view.frame = chat.view.frame
        content.addSubview(second.chat.view)
        check(second.hub.devServer(second.chat, url: URL(string: "http://localhost:5173/")!, source: .printed), "A printed page opens for another chat")
        check(await until { second.page.url != nil }, "It is open")
        try await Task.sleep(for: .milliseconds(300))
        check(window.firstResponder === inPage, "The keyboard was not the terminal's when it opened, and stays where the person put it")
    }

    /// A program in the chat opens its page the way it opens a web browser.
    static func devServerPrograms(_ project: URL) async throws {
        let bench = HubBench(project)
        let hub = bench.hub, id = bench.chat.id
        bench.verdicts["localhost:3000"] = .allow
        bench.verdicts["127.0.0.1:5173"] = .allow
        bench.verdicts["localhost:9999"] = .allow
        bench.sites["http://localhost:5173/"] = "Shop"
        bench.sites["http://localhost:3000/"] = "API"
        bench.sites["http://127.0.0.1:5173/"] = "Shop"
        bench.sites["http://localhost:5173/cart"] = "Cart"
        bench.sites["http://127.0.0.1:3000/"] = "API"
        bench.verdicts["127.0.0.1:3000"] = .allow
        func program(_ address: String?) async -> BrowserReply {
            await bench.send(.open, BrowserArguments(url: address), client: BrowserWire.openerClient)
        }
        hub.shown = []
        var reply = await program("http://localhost:9999/")
        check(!reply.ok && reply.error == .failed && reply.text.contains("Could not open localhost:9999 beside the chat")
              && reply.text.contains("Could not connect") && !hub.shown.contains(id),
              "A program's page that does not come fails, so the helper hands it on, and the pane is hidden again")
        reply = await program("http://localhost:5173/")
        check(reply.ok && reply.text == "Opened localhost:5173 beside the chat." && bench.page.url?.absoluteString == "http://localhost:5173/"
              && hub.shown.contains(id), "A program's page on this Mac opens beside the chat, and the browser shows")
        reply = await program("http://localhost:5173")
        check(reply.ok && reply.text == "localhost:5173 is open beside the chat already." && bench.page.opened.count == 2,
              "The page that is open is not opened again")
        reply = await program("http://localhost:5173/cart")
        check(reply.ok && bench.page.url?.absoluteString == "http://localhost:5173/cart", "Another page of the server opens")
        check(hub.records(id).map(\.name) == ["t1", "t2"] && bench.page("t1")?.url?.absoluteString == "http://localhost:5173/"
              && hub.groups[id]?.agent == "t1" && hub.groups[id]?.front == "t2", "In a new tab, not over the agent's page, and the agent keeps its tab")
        reply = await program("http://127.0.0.1:5173/")
        check(reply.ok && reply.text.hasSuffix("is open beside the chat already.") && bench.page("t2")?.url?.absoluteString == "http://localhost:5173/cart"
              && bench.page("t1")?.opened.count == 2 && hub.records(id).count == 2,
              "A dev server that opens its first page again, as on a restart, takes no tab back to it and opens none")
        reply = await program("http://localhost:5173/")
        check(reply.ok && hub.groups[id]?.front == "t1" && hub.records(id).count == 2, "A page that is open in a tab brings that tab to the front")
        hub.takeOver(id)
        reply = await program("http://localhost:3000/")
        check(reply.ok && reply.text.contains("offered beside the chat") && bench.page.url?.absoluteString == "http://localhost:5173/cart"
              && hub.offered(id)?.absoluteString == "http://localhost:3000/" && hub.owner(of: id) == .user,
              "While the person has the browser, a program's page does not go over theirs: it is offered, and the helper is done")
        hub.dismissOffer(id)
        hub.handBack(id)
        reply = await program("http://0.0.0.0:3000/")
        check(reply.ok && bench.page.url?.absoluteString == "http://127.0.0.1:3000/", "A server on every address opens at the Mac's own address")
        let opened = bench.page.opened.count
        reply = await program("https://example.com/")
        check(!reply.ok && reply.error == .blocked && reply.text.contains("not a page on this Mac") && bench.page.opened.count == opened,
              "Any other site is refused, so that it goes to the person's own browser")
        reply = await program("")
        check(!reply.ok && reply.error == .badRequest, "A program that gives no address is told so")
        hub.policy.devServers = false
        reply = await program("http://localhost:5173/")
        check(!reply.ok && reply.error == .blocked && reply.text.contains("off in Shellstar's Settings") && bench.page.opened.count == opened,
              "With the setting off, a program's page goes to the person's own browser")
        hub.policy.devServers = true
        hub.policy.enabled = false
        reply = await program("http://localhost:5173/")
        check(!reply.ok && reply.error == .off, "With the browser off, the same")
        hub.policy.enabled = true
        check(bench.steps.isEmpty, "None of it is in the agent's step list")
        reply = await bench.send(.open, BrowserArguments(url: "http://localhost:5173/"))
        check(reply.ok && reply.text.hasPrefix("Tab t1.\n") && reply.text.contains("A program in the chat opened localhost:5173/cart in t2.")
              && reply.text.contains("\nOpened localhost:5173.") && bench.steps == ["t1 · Opened localhost:5173"],
              "The agent's own open goes to its tab, and its reply tells what the programs opened: \(reply.text)")
    }

    /// The offer under the toolbar, and its two buttons.
    static func devServerBar(_ project: URL, _ root: URL) async throws {
        let enhanced = "AXEnhancedUserInterface"
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: enhanced)
        defer { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: false), with: enhanced) }

        var pressed: [String] = []
        let offer = BrowserDevServerOffer(url: URL(string: "http://localhost:5173/")!, open: { pressed.append("open") }, dismiss: { pressed.append("close") })
        check(offer.line == "localhost:5173 is ready.", "The offer names the page as the address field does")
        for width in [320.0, 560.0] {
            let height = NSHostingView(rootView: offer.frame(width: width)).fittingSize.height
            let window = offscreenDevServer(offer, CGSize(width: width, height: height))
            try await settleDevServer(window)
            let found = devServerElements(window), buttons = found.filter { $0.role == "AXButton" }
            check(found.contains { $0.text == "localhost:5173 is ready." } && buttons.map(\.text) == ["Open", "Close"]
                  && height > 16 && height < 60, "The offer says the page is ready, with Open and Close, \(Int(width)) points wide")
            pressed = []
            check(buttons.allSatisfy { $0.press() } && pressed == ["open", "close"], "Each button does its part · \(Int(width)) points")
            window.contentView = nil
            window.close()
        }

        let config = Store(root.appendingPathComponent("settings"))
        let state = PickerState(store: config, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let bench = HubBench(project)
        bench.sites["http://localhost:5173/"] = "Shop"
        bench.sites["http://localhost:3000/"] = "API"
        bench.verdicts["localhost:3000"] = .allow
        let bar = BrowserDevServerBar(state: state, chat: bench.chat).environment(\.browserHub, bench.hub)
        check(NSHostingView(rootView: bar.frame(width: 400)).fittingSize.height == 0, "Without an offer there is no bar")
        _ = bench.hub.devServer(bench.chat, url: URL(string: "http://localhost:5173/")!, source: .printed)
        check(await until { bench.page.url != nil }, "A page is open")
        _ = bench.hub.devServer(bench.chat, url: URL(string: "http://localhost:3000/")!, source: .printed)
        let height = NSHostingView(rootView: bar.frame(width: 400)).fittingSize.height
        check(height > 16, "With an offer the bar shows, with its divider")
        let window = offscreenDevServer(bar, CGSize(width: 400, height: height))
        defer { window.contentView = nil; window.close() }
        try await settleDevServer(window)
        let found = devServerElements(window)
        check(found.contains { $0.text == "localhost:3000 is ready." }, "The bar names the offered page")
        check(found.first { $0.role == "AXButton" && $0.text == "Open in New Tab" }?.press() == true, "Open in New Tab can be pressed")
        check(await until { bench.page("t2")?.url?.absoluteString == "http://localhost:3000/" } && bench.hub.offers[bench.chat.id] == nil,
              "Open in the bar opens the offered page in a new tab and takes the offer away")
        _ = bench.hub.devServer(bench.chat, url: URL(string: "http://localhost:4000/")!, source: .printed)
        try await settleDevServer(window)
        check(devServerElements(window).first { $0.role == "AXButton" && $0.text == "Close" }?.press() == true
              && bench.hub.offers[bench.chat.id] == nil && bench.hub.records(bench.chat.id).count == 2,
              "Close in the bar takes the offer away")
    }

    /// The real engine: a printed address of a loopback server opens in a real tab, and a program's page too.
    static func devServerEngine(_ project: URL) async throws {
        let server = try EngineServer()
        // WebKit opens spare connections and closes them later, and the server answers each one as it goes, so it
        // stays until the checks end.
        keptServers.append(server)
        defer { server.stop() }
        server.put("/", title: "Dev Server", "<h1>Running</h1>")
        server.put("/other", title: "Other Page", "<h1>Other</h1>")
        let hub = BrowserHub(persistent: false)
        let chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        defer { hub.close(chat.id) }
        check(hub.devServer(chat, url: server.url("/"), source: .printed), "A loopback server's address is taken")
        check(await until { hub.tabs[chat.id]?.title == "Dev Server" } && hub.approvals[chat.id] == nil && hub.shown.contains(chat.id),
              "It opens in a real tab under the browser's own policy, without a question")
        let reply = await hub.perform(BrowserRequest(version: BrowserWire.version, id: 1, command: .open,
                                                     arguments: BrowserArguments(url: server.url("/other").absoluteString),
                                                     client: BrowserWire.openerClient), for: chat)
        check(reply.ok && reply.text == "Opened 127.0.0.1:\(server.port)/other beside the chat." && hub.frontTab(chat.id)?.title == "Other Page"
              && (hub.steps[chat.id] ?? []).isEmpty, "A program's page opens in the real tab, and the reply says so")
    }

    /// Servers of these checks that must outlive them.
    private static var keptServers: [EngineServer] = []

    // MARK: Helpers for the views

    /// One element of the accessibility tree that SwiftUI builds for a hosting view.
    private struct DevServerElement {
        let object: NSObject
        let role: String
        let text: String
        @MainActor func press() -> Bool {
            object.responds(to: #selector(DevServerAccessibility.accessibilityPerformPress))
                && unsafeBitCast(object, to: DevServerAccessibility.self).accessibilityPerformPress?() == true
        }
    }
    private static func devServerElements(_ window: NSWindow) -> [DevServerElement] {
        var found: [DevServerElement] = []
        func walk(_ item: Any, _ depth: Int) {
            guard depth < 60, let object = item as? NSObject else { return }
            let node = unsafeBitCast(object, to: DevServerAccessibility.self)
            func string(_ selector: Selector, _ read: () -> Any?) -> String {
                guard object.responds(to: selector), let value = read() else { return "" }
                return "\(value)"
            }
            let label = string(#selector(DevServerAccessibility.accessibilityLabel)) { node.accessibilityLabel?() ?? nil }
            let value = string(#selector(DevServerAccessibility.accessibilityValue)) { node.accessibilityValue?() ?? nil }
            found.append(DevServerElement(object: object, role: string(#selector(DevServerAccessibility.accessibilityRole)) { node.accessibilityRole?() ?? nil },
                                          text: label.isEmpty ? value : label))
            guard object.responds(to: #selector(DevServerAccessibility.accessibilityChildren)) else { return }
            for child in node.accessibilityChildren?() ?? [] { walk(child, depth + 1) }
        }
        walk(window, 0)
        return found
    }
    /// A window that is never shown, holding the view at a size.
    private static func offscreenDevServer<Content: View>(_ view: Content, _ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }
    private static func settleDevServer(_ window: NSWindow) async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        window.contentView?.layoutSubtreeIfNeeded()
    }
}

/// The accessibility methods that SwiftUI's elements answer, called by name.
@objc private protocol DevServerAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityRole() -> String?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityPerformPress() -> Bool
}
