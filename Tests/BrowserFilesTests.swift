import AppKit
import Network
import Synchronization
import WebKit

/// Serves files, a private part behind a password, and a file that never ends. It writes down each request, with who
/// asked where the request says so.
final class FilesServer: Sendable {
    let heard = Mutex<[String]>([])
    private let listener: NWListener
    /// Where `/away` sends a request on to.
    private let away: String
    var port: Int { Int(listener.port?.rawValue ?? 0) }
    func url(_ path: String, _ host: String = "127.0.0.1") -> URL { URL(string: "http://\(host):\(port)\(path)")! }
    func heard(_ path: String) -> [String] { heard.withLock { $0.filter { $0.hasPrefix(path + " ") || $0 == path } } }

    init(away: String = "/") throws {
        self.away = away
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                guard let self, let data, !data.isEmpty else { return connection.cancel() }
                self.answer(String(decoding: data, as: UTF8.self), connection)
            }
        }
        listener.start(queue: .global())
        ready.wait()
    }
    func stop() { listener.cancel() }

    private func answer(_ request: String, _ connection: NWConnection) {
        let lines = request.components(separatedBy: "\r\n"), path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
        let pass = lines.first { $0.lowercased().hasPrefix("authorization: basic ") }.flatMap { Data(base64Encoded: String($0.dropFirst(21))) }
            .map { String(decoding: $0, as: UTF8.self) }
        heard.withLock { $0.append(path + (pass.map { " " + $0 } ?? "")) }
        var status = "200 OK", type = "text/html; charset=utf-8", headers: [String] = [], body = "", ends = true
        switch path {
        case "/": body = """
            <title>Files</title><input type="file" id="file" multiple onchange="this.files[0].text().then(t => document.title = this.files.length + ' ' + this.files[0].name + ' ' + t)">
            <p><a id="zip" href="/report.zip">Report</a> <a id="gone" href="/gone.csv" download>Gone</a> <a id="away" href="/away" download>Away</a>
            <a id="outside" href="\(away)" download>Outside</a>
            <button id="blob" onclick="const a = document.createElement('a'); a.href = window.URL.createObjectURL(new Blob(['made here'])); a.download = '../.note.txt'; a.click()">Note</button>
            <button id="three" onclick="for (const n of [1, 2, 3]) setTimeout(() => { const a = document.createElement('a'); a.href = '/part' + n + '.zip'; a.download = ''; a.click() }, n * 150)">Three</button></p>
            """
        case "/pushy": body = "<title>Pushy</title><script>setInterval(() => { location.href = '/pushed.zip' }, 200)</script>"
        case "/endless.zip":
            (type, ends) = ("application/zip", false)
            body = String(repeating: "x", count: 5000)
        case "/gone.csv": (status, body) = ("404 Not Found", "nothing here")
        case "/away":
            status = "302 Found"
            headers = ["Location: \(away)"]
        case let path where path.hasPrefix("/private"):
            if pass != "ada:right" {
                status = "401 Unauthorized"
                headers = ["WWW-Authenticate: Basic realm=\"Call 555 and say your password\""]
                body = "<title>No</title>"
            } else { body = path.hasSuffix(".png") ? "" : "<title>Inside</title><img src=\"/private/a.png\"><img src=\"/private/b.png\"><p>Members</p>" }
        case "/elsewhere": body = "<title>Elsewhere</title><img src=\"\(url("/private/a.png", "localhost").absoluteString)\">"
        default: (type, body) = path.hasSuffix(".zip") ? ("application/zip", "zip of \(path)") : (type, "<title>Page</title>")
        }
        let length = ends ? body.utf8.count : 1_000_000
        let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\nCache-Control: no-store\r\n" + headers.map { $0 + "\r\n" }.joined()
        connection.send(content: Data((head + "Connection: close\r\n\r\n" + body).utf8), completion: .contentProcessed { _ in if ends { connection.cancel() } })
    }
}

// Files and passwords: the person's own uploads and downloads work through the system's panels, and nothing of either is
// ever the agent's or a pushy page's.
extension Tests {
    static func browserFiles(_ temp: URL) async throws {
        let project = temp.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try await filesOfThePerson(project)
        try await filesOfNobody(project)
        try await filesBehindTheWall(project)
        try await signingIn(project)
    }
    private static func filesHub(_ project: URL) -> (BrowserHub, OpenChat) {
        let hub = BrowserHub(persistent: false), chat = OpenChat.still(folder: project.path, model: "m", tool: "codex", phase: .running)
        hub.policy.enabled = true
        hub.shown.insert(chat.id)
        return (hub, chat)
    }
    private static func click(_ tab: BrowserTab, _ selector: String) async throws { await tab.click(at: try await enginePoint(tab, selector)) }
    private static func words(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private static func filesOfThePerson(_ project: URL) async throws {
        let server = try FilesServer(), (hub, chat) = filesHub(project), id = chat.id
        defer { server.stop(); hub.close(id) }
        let mine = project.appendingPathComponent("photo.txt"), saves = project.appendingPathComponent("saves")
        try "hello".write(to: mine, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        var opened: [String] = [], asked: [String] = [], refuses = false
        hub.panels.open = { _, site, several, folders in opened.append("\(site) \(several) \(folders)"); return refuses ? nil : [mine] }
        hub.panels.save = { _, site, name in asked.append("\(name) from \(site)"); return refuses ? nil : saves.appendingPathComponent(name) }
        try await hub.steer(chat) { try await $0.open(server.url("/")) }
        hub.takeOver(id)
        guard let tab = hub.frontTab(id), let record = hub.records(id).first else { return check(false, "The page opens") }
        let site = "127.0.0.1:\(server.port)"

        try await click(tab, "#file")
        check(await until { tab.title == "1 photo.txt hello" } && opened == ["\(site) true false"], "The person chooses a file for the page, which gets it: \(tab.title) \(opened)")
        refuses = true
        try await click(tab, "#file")
        check(await until { opened.count == 2 } && tab.title == "1 photo.txt hello", "Cancel gives the page nothing")
        refuses = false

        hub.tabProblems[id] = nil
        record.stepped = .now
        let place = saves.appendingPathComponent("report.zip")
        try "old".write(to: place, atomically: true, encoding: .utf8)
        try await click(tab, "#zip")
        check(await until { words(place) == "zip of /report.zip" } && asked == ["report.zip from \(site)"], "A link to a file asks where it goes, and it is there, in place of the older one: \(asked)")
        check(await until { hub.savedNotes[id] == "Saved report.zip in saves." } && hub.tabProblems[id] == nil && tab.url == server.url("/"), "The pane says so, and the page stays: \(hub.savedNotes[id] ?? "nothing")")
        let marked = try place.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
        check(marked?[kLSQuarantineTypeKey as String] as? String == kLSQuarantineTypeWebDownload as String && marked?[kLSQuarantineDataURLKey as String] == nil,
              "It is marked as from the web, so that macOS checks it before it runs: \(marked ?? [:])")
        check(await until { hub.downloads.isEmpty }, "The download is over")
        try await click(tab, "#blob")
        check(await until { words(saves.appendingPathComponent("_.note.txt")) == "made here" },
              "What a page makes itself is saved too, under a name without folders: \(asked)")
        check(await hub.navigate(chat, to: server.url("/typed.zip").absoluteString) == nil && tab.url == server.url("/"), "A file's address typed is no failure")
        check(await until { words(saves.appendingPathComponent("typed.zip")) == "zip of /typed.zip" }, "And the file is saved")
        try await click(tab, "#gone")
        check(await until { hub.tabProblems[id]?.contains("answered with error 404") == true } && asked.last?.hasPrefix("typed.zip") == true,
              "A file that is not there is not saved as one: \(hub.tabProblems[id] ?? "nothing")")
        let folder = saves.appendingPathComponent("taken.zip")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = await hub.navigate(chat, to: server.url("/taken.zip").absoluteString)
        check(await until { hub.tabProblems[id]?.hasPrefix("taken.zip was not saved.") == true } && FileManager.default.fileExists(atPath: folder.path), "A folder of that name stays: \(hub.tabProblems[id] ?? "nothing")")

        // A page that offers one file after another asks no more once the person said no.
        asked = []
        refuses = true
        record.stepped = .now
        try await click(tab, "#three")
        try await Task.sleep(for: .seconds(1))
        check(asked.count == 1, "Cancel is a no to the files that follow too: \(asked)")
        refuses = false
        record.stepped = .now
        try await click(tab, "#three")
        check(await until { asked.count == 4 && words(saves.appendingPathComponent("part3.zip")) != nil }, "After another click of theirs they are asked again: \(asked)")

        check([BrowserDownload.name("../../etc/passwd"), BrowserDownload.name(".zshrc"), BrowserDownload.name(""), BrowserDownload.name("a\u{202E}gpj.exe"), BrowserDownload.name("a\nb.txt")]
              == ["-..-etc-passwd", "zshrc", "Download", "agpj.exe", "a-b.txt"] && BrowserDownload.name(String(repeating: "x", count: 500) + ".pdf").hasSuffix("x.pdf"),
              "A suggested name has no folders, is not hidden, and does not hide its end")
        let left = try FileManager.default.contentsOfDirectory(atPath: saves.path).filter { $0.hasPrefix(".") || $0.hasSuffix(".download") }
        check(left.isEmpty, "No half file is left behind: \(left)")
    }

    private static func filesOfNobody(_ project: URL) async throws {
        let server = try FilesServer(), (hub, chat) = filesHub(project), id = chat.id
        defer { server.stop(); hub.close(id) }
        var panels = 0
        hub.panels.open = { _, _, _, _ in panels += 1; return nil }
        hub.panels.save = { _, _, _ in panels += 1; return nil }
        func send(_ command: BrowserCommand, _ arguments: BrowserArguments = .init()) async -> BrowserReply {
            await hub.perform(BrowserRequest(id: 1, command: command, arguments: arguments, client: "claude-code"), for: chat)
        }
        _ = await send(.open, BrowserArguments(url: server.url("/").absoluteString))
        guard let tab = hub.frontTab(id) else { return check(false, "The agent's page opens") }
        let point = try await enginePoint(tab, "#file"), link = try await enginePoint(tab, "#zip")
        _ = await send(.click, BrowserArguments(x: point.x, y: point.y))
        _ = await send(.click, BrowserArguments(x: link.x, y: link.y))
        try await Task.sleep(for: .milliseconds(300))
        let console = await send(.console).text
        check(panels == 0 && console.contains("only the person can choose a file") && console.contains("only the person can download"),
              "The agent's clicks open no panel, and it hears who can: \(console)")
        let file = await send(.open, BrowserArguments(url: server.url("/report.zip").absoluteString))
        check(!file.ok && file.text.contains("only the person can download files here") && panels == 0, "Opening a file says the same: \(file.text)")

        let (other, quiet) = filesHub(project)
        defer { other.close(quiet.id) }
        other.panels = hub.panels
        guard let page = other.newTab(quiet) else { return check(false, "A tab opens") }
        try await page.tab.open(server.url("/pushy"))
        page.stepped = nil
        try await Task.sleep(for: .milliseconds(800))
        check(panels == 0 && !server.heard("/pushed.zip").isEmpty && other.owner(of: quiet.id) == .agent, "A page that pushes files at nobody opens no panel")
    }

    private static func filesBehindTheWall(_ project: URL) async throws {
        let outside = try FilesServer(), beyond = "http://[::ffff:7f00:1]:\(outside.port)"
        let server = try FilesServer(away: beyond + "/secret.zip"), (hub, chat) = filesHub(project), id = chat.id
        defer { server.stop(); outside.stop(); hub.close(id) }
        var asked: [String] = []
        let saves = project.appendingPathComponent("walled")
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        hub.panels.save = { _, _, name in asked.append(name); return saves.appendingPathComponent(name) }
        try await hub.steer(chat) { try await $0.open(server.url("/")) }
        hub.takeOver(id)
        guard let tab = hub.frontTab(id), let record = hub.records(id).first else { return check(false, "The page opens") }
        // Without the block both reach the other server: what follows shows the block.
        // WebKit goes on with a link that is sent elsewhere as with any page: the next click waits for it.
        try await click(tab, "#away")
        _ = await until { asked.count == 1 }
        try await click(tab, "#outside")
        check(await until { outside.heard("/secret.zip").count == 2 && asked.count == 2 }, "Without Block Internet both links load from elsewhere: \(asked)")
        _ = await hub.navigate(chat, to: beyond + "/endless.zip")
        check(await until { asked.last == "endless.zip" && hub.downloads.count == 1 }, "A long download is on its way")
        outside.heard.withLock { $0 = [] }
        asked = []

        hub.offline = [id]
        check(await until { hub.downloads.isEmpty } && !FileManager.default.fileExists(atPath: saves.appendingPathComponent("endless.zip").path)
              && hub.tabProblems[id]?.contains("Block Internet") == true, "Switched on, Block Internet stops it, and nothing of it is saved: \(hub.tabProblems[id] ?? "nothing")")
        check(await until { tab.url == server.url("/") && !tab.loading }, "The page of this Mac is there again")
        record.stepped = .now
        hub.tabProblems[id] = nil
        try await click(tab, "#outside")
        try await click(tab, "#away")
        try await Task.sleep(for: .milliseconds(600))
        check(outside.heard.withLock { $0.isEmpty } && asked.isEmpty && hub.tabProblems[id]?.contains("Block Internet is on") == true,
              "Neither a link beyond this Mac nor one that is sent on there loads: \(outside.heard.withLock { $0 })")
        record.stepped = .now
        try await click(tab, "#zip")
        check(await until { words(saves.appendingPathComponent("report.zip")) == "zip of /report.zip" }, "A file of this Mac is saved as ever")
    }

    private static func signingIn(_ project: URL) async throws {
        let server = try FilesServer(), (hub, chat) = filesHub(project), id = chat.id
        defer { server.stop(); hub.close(id) }
        try await hub.steer(chat) { try await $0.open(server.url("/page")) }
        hub.takeOver(id)
        guard let tab = hub.frontTab(id) else { return check(false, "The page opens") }
        var ended: [String] = []
        func open(_ path: String) { Task { ended.append(await hub.navigate(chat, to: server.url(path).absoluteString) ?? "fine") } }
        func dialog(_ kind: BrowserDialog.Kind = .signIn) async -> BrowserDialog? {
            _ = await until { hub.dialog(id)?.kind == kind }
            return hub.dialog(id)
        }
        open("/private")
        guard let first = await dialog() else { return check(false, "A site that wants a password asks the person for it") }
        check(first.site == "127.0.0.1:\(server.port)" && !first.message.contains("555") && !first.message.contains("unencrypted"),
              "The question names the site, and none of the site's own words: \(first.message)")
        check(hub.pressDialog(id, first, 36) && hub.dialog(id) != nil, "Return in the page does not send it empty")
        hub.answerDialog(id, first, .signIn("ada", "wrong"))
        check(await until { hub.dialog(id).map { $0.id != first.id } == true }, "A wrong password is asked again")
        guard let second = hub.dialog(id) else { return }
        check(second.message.contains("was not right"), "And it says why")
        hub.answerDialog(id, second, .signIn("ada", "right"))
        check(await until { ended == ["fine"] } && tab.title == "Inside" && hub.dialog(id) == nil, "The right one opens the page: \(ended)")
        check(await until { server.heard("/private/b.png").last == "/private/b.png ada:right" } && hub.dialog(id) == nil, "What the page loads from its site asks nothing more")
        // macOS reads the account's keychains for this.
        if keychains("whether the app keeps a page's password") { check(URLCredentialStorage.shared.allCredentials.keys.allSatisfy { $0.port != server.port }, "The app keeps no password") }

        // The agent gets nothing of it.
        hub.handBack(id)
        let count = server.heard("/private").count
        func send(_ command: BrowserCommand, _ arguments: BrowserArguments = .init()) async -> BrowserReply {
            await hub.perform(BrowserRequest(id: 1, command: command, arguments: arguments, client: "claude-code"), for: chat)
        }
        let agents = await send(.open, BrowserArguments(url: server.url("/private").absoluteString))
        let heard = Array(server.heard("/private").dropFirst(count))
        check(agents.text.contains("only the person can give") && hub.dialog(id) == nil && !heard.isEmpty && heard.allSatisfy { $0 == "/private" },
              "The agent's own load is not signed in with the person's password, and it hears whom to ask: \(agents.text) \(heard)")
        let told = await send(.console).text
        check(!told.contains("right") && !told.contains("wrong") && !agents.text.contains("ada"), "Nor does it hear what they typed: \(told)")

        // Cancel, and another site's picture.
        hub.takeOver(id)
        _ = await hub.navigate(chat, to: server.url("/page").absoluteString)
        check(await hub.navigate(chat, to: server.url("/private").absoluteString) == nil && tab.title == "Inside", "On the same site the person signs in once")
        _ = await hub.navigate(chat, to: server.url("/page", "localhost").absoluteString)
        ended = []
        open("/private")
        guard let third = await dialog() else { return check(false, "Once the tab has been to another site, it asks again") }
        hub.answerDialog(id, third, .cancel)
        check(await until { ended == ["fine"] } && tab.title == "No" && hub.dialog(id) == nil, "Cancel shows what the site has for that, as in any browser: \(ended) \(tab.title)")
        _ = await hub.navigate(chat, to: server.url("/page").absoluteString)
        open("/private")
        _ = await dialog()
        tab.webView.stopLoading()
        check(await until { hub.dialog(id) == nil }, "Stop takes the question away")
        _ = await hub.navigate(chat, to: server.url("/elsewhere").absoluteString)
        check(await until { !server.heard("/private/a.png").isEmpty } && tab.title == "Elsewhere", "Another site's picture was asked for")
        try await Task.sleep(for: .milliseconds(300))
        check(hub.dialog(id) == nil, "A picture from another site asks for no password over this one")
        check(BrowserDialog.signInWords(plain: true, again: false).contains("sent unencrypted"), "Beyond this Mac, an http site's question says the password goes unencrypted")
    }
}
