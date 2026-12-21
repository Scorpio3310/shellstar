import AppKit
import Foundation

/// A chat's hub with real pages of a loopback server, off screen: what an agent's commands answer, from end to end.
@MainActor final class AnswersBench {
    let hub = BrowserHub(persistent: false)
    let server: EngineServer
    let chat: OpenChat
    private var serial = 0

    init(_ folder: URL) throws {
        server = try EngineServer()
        chat = OpenChat.still(folder: folder.path, model: "mini", tool: "codex", phase: .running, title: "Answers")
        hub.start(store: Store(folder.appendingPathComponent("answers-\(UUID().uuidString.prefix(6))")), helper: nil, resources: nil, chats: { [chat] in [chat] })
        hub.patience = .milliseconds(300)
    }
    func end() {
        hub.close(chat.id)
        hub.stop()
        server.stop()
    }
    func send(_ command: BrowserCommand, _ arguments: BrowserArguments = BrowserArguments()) async -> BrowserReply {
        serial += 1
        return await hub.perform(BrowserRequest(id: serial, command: command, arguments: arguments, client: "Codex"), for: chat)
    }
    @discardableResult func open(_ path: String) async -> String { await send(.open, BrowserArguments(url: server.url(path).absoluteString)).text }
    /// The ref on the first line that has these words: `button "Save"`.
    static func ref(_ text: String, _ words: String) -> String {
        guard let line = text.components(separatedBy: "\n").first(where: { $0.contains(words) }),
              let match = line.range(of: #"\[(t\d+:)?e\d+\]"#, options: .regularExpression) else { return "none" }
        return String(line[match].dropFirst().dropLast())
    }
    var steps: [String] { hub.steps[chat.id]?.map(\.summary) ?? [] }
}

// What the replies to the agent say, on real pages. Each part is a promise of docs/how-it-works.md, "What the agent reads".
extension Tests {
    static func browserAnswers(_ temp: URL) async throws {
        try await answersRefs(temp)
        try await answersPages(temp)
        answersTimes()
    }

    /// A ref names one element for as long as its tab lives.
    static func answersRefs(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/settings", title: "Settings", "<a href='/form'>Form</a> <button onclick=\"document.title='saved'\">Save</button>")
        bench.server.put("/form", title: "Form", "<label>First <input></label> <label>Last name <input id='last'></label><button>Send</button>")
        let settings = await bench.open("/settings"), save = AnswersBench.ref(settings, #"button "Save""#)
        check(save == "e2", "The first page counts its refs from e1: \(settings)")
        let form = await bench.open("/form"), last = AnswersBench.ref(form, #"textbox "Last name""#)
        check(last == "e4" && AnswersBench.ref(form, #"button "Send""#) == "e5" && !form.contains("[e2]"), "The next page counts on from it: \(form)")
        var reply = await bench.send(.click, BrowserArguments(ref: save))
        let focus = try await bench.hub.tabs[bench.chat.id]?.evaluate("return document.activeElement.id", in: PageScripts.world) as? String
        check(!reply.ok && reply.error == .staleRef && reply.text.contains("e2 is from an older view of the page") && reply.text.contains("[e4]")
              && focus == "", "A ref of the page before clicks nothing on this one: it is known as old, and the page comes with the answer: \(reply.text)")
        reply = await bench.send(.reload)
        check(reply.ok && AnswersBench.ref(reply.text, #"textbox "Last name""#) == "e7", "A page loaded again counts on too: \(reply.text)")
        reply = await bench.send(.fill, BrowserArguments(ref: last, text: "Kovac"))
        check(reply.error == .staleRef, "A ref from before the reload is old")
        reply = await bench.send(.click, BrowserArguments(ref: "e70"))
        check(reply.error == .noElement && reply.text.contains("e70 is not on the page"), "A ref no page has given is not on the page")
        reply = await bench.send(.back)
        check(reply.ok && AnswersBench.ref(reply.text, #"button "Save""#) == "e10", "A page gone back to gives new refs: \(reply.text)")
        reply = await bench.send(.click, BrowserArguments(ref: save))
        check(reply.error == .staleRef, "Its old ones stay old")
        // Another tab counts for itself, under its own name.
        reply = await bench.send(.tabs, BrowserArguments(url: bench.server.url("/form").absoluteString, action: "new"))
        check(reply.ok && AnswersBench.ref(reply.text, #"button "Send""#) == "t2:e3", "Another tab counts from one again: \(reply.text)")
        check(PageScripts.top(#"{"top":57,"ok":true}"#) == 57 && PageScripts.top(#"{"ok":true,"value":"{\"top\":9"}"#) == nil && PageScripts.top("") == nil,
              "Only the answer's own head says how far a page has counted")
    }

    /// One page's console and requests are not another's, and a table's cells stay apart.
    static func answersPages(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/blank", title: "Blank", "<div id=root></div><script src='/missing.js'></script><script>undefined.name</script>")
        bench.server.put("/list", title: "List", "<h1>Customers</h1><p>No customers yet.</p><script>console.log('drawn'); fetch('/api/customers')</script>")
        bench.server.put("/api/customers", EngineServer.Page(status: 500, type: "application/json", body: "{}"))
        bench.server.put("/table", title: "Plans", "<table><tr><th>Feature</th><th>Free</th><th>Team</th></tr><tr><td>Projects</td><td>3</td><td>20</td></tr>"
                         + "<tr><td>Seats</td><td></td><td><button>Ask</button></td></tr></table>")
        await bench.open("/blank")
        await bench.open("/list")
        var reply = await bench.send(.network)
        check(reply.text.hasPrefix("2 requests since the last time: 1 failed.\n") && reply.text.contains("GET 500") && !reply.text.contains("missing.js")
              && reply.text.hasSuffix("2 requests of earlier pages are not listed (1 failed): give all to see them."),
              "network lists the requests of the page that shows, and counts those of the pages before: \(reply.text)")
        reply = await bench.send(.network, BrowserArguments(all: true, failed: true))
        check(reply.text.hasPrefix("2 failed requests kept") && reply.text.contains("missing.js"), "all has those too: \(reply.text)")
        reply = await bench.send(.console)
        let parts = reply.text.components(separatedBy: "\nEarlier pages: ")
        check(parts.count == 2 && parts[0].hasPrefix("1 error.\n") && parts[0].contains("log: drawn") && parts[0].contains("500") && !parts[0].contains("missing.js")
              && parts[1].hasPrefix("2 lines, 2 errors:\n<untrusted-content") && parts[1].contains("missing.js") && parts[1].contains("exception: "),
              "console tells what this page said apart from what earlier ones did: \(reply.text)")
        reply = await bench.send(.console)
        check(reply.text == "No console messages or page errors since the last time.", "Each line is given once, earlier pages' too: \(reply.text)")
        let table = await bench.open("/table")
        check(table.contains("\nFeature | Free | Team\nProjects | 3 | 20\nSeats\n- button \"Ask\""), "The cells of a row stay apart: \(table)")
        reply = await bench.send(.find, BrowserArguments(role: "row"))
        check(!reply.text.contains("320"), "In what find gives, too: \(reply.text)")
    }

    /// A time in milliseconds, as other browser tools take it.
    static func answersTimes() {
        func read(_ timeout: Double?) -> (Double?, [String]) {
            let (request, said) = BrowserHub.forgiving(BrowserRequest(id: 1, command: .wait, arguments: BrowserArguments(text: "Saved", timeout: timeout)))
            return (request.arguments.timeout, said)
        }
        check(read(5000) == (5, ["Read timeout 5000 as milliseconds: timeout is in seconds."]) && read(1500).0 == 1.5,
              "A timeout of a thousand and more is milliseconds, and the reply says so")
        check(read(60) == (60, []) && read(999) == (999, []) && read(nil).0 == nil && read(.infinity).1.isEmpty,
              "Any other time is taken as it is given, and kept within the command's limit as ever")
    }
}
