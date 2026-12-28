import AppKit
import Foundation

// Pages made as applications are: a shell that stands still, and lists, panes and drawn controls in it. What an agent does there
// from end to end, against a real page of a loopback server that is never shown.
// SHELLSTAR_TEST_ONLY=browserparts runs these alone; "browser" has them too.
extension Tests {
    static func browserParts(_ temp: URL) async throws {
        try await partsPast(temp)
    }

    /// A shell with a list at the left and a main part, each of which scrolls by itself.
    private static func partsShell(_ rows: Int = 40) -> String {
        "<style>body{display:grid;grid-template-columns:200px 1fr;height:100vh;overflow:hidden}aside,main{overflow:auto}aside a{display:block;padding:10px}.row{height:60px}</style>"
            + "<aside id=a>" + (1 ... rows).map { "<a href='#s\($0)'>Section \($0)</a>" }.joined() + "</aside>"
            + "<main id=m><h1>Invoices</h1><button onclick=\"o.textContent='made a new one'\">New invoice</button><p id=o role=status></p>"
            + (1 ... rows).map { "<div class=row>Invoice \($0) <button onclick=\"o.textContent='opened \($0)'\">Open</button></div>" }.joined()
            + "<button onclick=\"o.textContent='loaded more'\">Load more</button><div style='position:absolute;left:-9999px'><button>For readers</button></div><div style='position:fixed;top:-80px;left:300px'><button>Hidden bar</button></div></main>"
    }

    /// What a part of the page has scrolled past is there still, for the list, for names and for what is looked for.
    static func partsPast(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/shell", title: "Shell", partsShell())
        let opened = await bench.open("/shell")
        check(opened.contains("… this part scrolls by itself: more below") && !opened.contains("draws only") && !opened.contains("For readers"),
              "The list says of a part that scrolls by itself that it has more, and leaves out what stands beside the page for good: \(opened.suffix(500))")
        // The last button is brought into view, and all before it goes above the part's edge.
        var reply = await bench.send(.click, BrowserArguments(ref: "Load more")).text
        check(reply.contains("loaded more") && !reply.contains("Gone:"), "A click far down in a part of the page takes nothing away from the page: \(reply)")
        reply = await bench.send(.click, BrowserArguments(ref: "New invoice")).text
        check(reply.contains("made a new one"), "What was scrolled past answers to its name: \(reply)")
        _ = await bench.send(.click, BrowserArguments(ref: "Load more"))
        reply = await bench.send(.click, BrowserArguments(ref: "Open Invoice 3")).text
        check(reply.contains("opened 3"), "And by what stands beside it: \(reply)")
        _ = await bench.send(.click, BrowserArguments(ref: "Load more"))
        reply = await bench.send(.find, BrowserArguments(text: "New invoice")).text
        check(reply.contains("button \"New invoice\"") && !reply.contains("text \""), "It is found as the button it is: \(reply)")
        let list = await bench.send(.snapshot).text
        check(list.contains("New invoice") && list.contains("Section 1\"") && list.contains("… this part scrolls by itself: more above") && !list.contains("For readers") && !list.contains("Hidden bar"),
              "And listed, with what the part has above now: \(list.suffix(400))")
    }
}
