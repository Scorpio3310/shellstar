import AppKit
import Foundation

// Pages made as applications are: a shell that stands still, and lists, panes and drawn controls in it. What an agent does there
// from end to end, against a real page of a loopback server that is never shown.
// SHELLSTAR_TEST_ONLY=browserparts runs these alone; "browser" has them too.
extension Tests {
    static func browserParts(_ temp: URL) async throws {
        try await partsPast(temp)
        try await partsScroll(temp)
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

    /// A scroll in a part of the page goes by that part's size, says what moved, and is at an end only where it is.
    static func partsScroll(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/shell", title: "Shell", partsShell())
        // A list that draws only what is in view of it, 300 points high, in the middle of a page that stands still.
        bench.server.put("/long", title: "Long", "<style>body{height:100vh;overflow:hidden}#v{height:300px;overflow:auto;width:500px;margin:250px auto}#v button{position:absolute;height:28px;width:400px}</style><div id=v><div id=s style='position:relative;height:30000px'></div></div>"
            + "<script>const v=document.getElementById('v'),s=document.getElementById('s'),draw=()=>{const from=Math.floor(v.scrollTop/30);s.innerHTML='';for(let i=from;i<Math.min(1000,from+12);i++)s.insertAdjacentHTML('beforeend','<button style=\"top:'+i*30+'px\">Row '+(i+1)+'</button>')};v.onscroll=draw;draw()</script>")
        func top(_ id: String) async -> Double {
            let tab = bench.hub.tabs[bench.chat.id]!
            return ((try? await tab.evaluate("return document.getElementById('\(id)').scrollTop", in: .page)) as? NSNumber)?.doubleValue ?? -1
        }
        let opened = await bench.open("/long")
        check(opened.contains("… this part draws only what is in view: more below") && opened.contains("For more, use browser_scroll with a direction"),
              "A list that draws only what is in view says so, with the way to the rest: \(opened)")
        var reply = await bench.send(.scroll, BrowserArguments(direction: "down")).text
        check(await top("v") == 255 && reply.hasPrefix("Scrolled a part of the page down 1 screen, not the page itself. Now about 1% of the way, and there is more below.") && reply.contains("\"Row 12\""),
              "A screen of a part is what is in view of it, so no row is jumped over, and the reply says what moved: \(reply)")
        _ = await bench.open("/shell")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 1", direction: "down")).text
        let left = await top("a"), right = await top("m")
        check(left > 400 && right == 0 && reply.contains("the part of the page that holds") && reply.contains("there is more below"),
              "With a ref and a direction the part that holds the element scrolls, and no other: \(left) \(right) \(reply)")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 1")).text
        check(await top("a") < 40 && reply.contains("into view"), "A ref alone is brought into view as before: \(reply)")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 1", direction: "up")).text
        check(reply.contains("is at its beginning already: there is nothing further up.") && !reply.contains("did not move"), "At its beginning it says so: \(reply)")
        reply = await bench.send(.scroll, BrowserArguments(ref: "Section 40", direction: "down")).text
        let far = await top("a")
        check(far > 500 && reply.contains("into view"), "An element out of view is brought into view first: \(far) \(reply)")
        for _ in 0 ..< 6 { reply = await bench.send(.scroll, BrowserArguments(direction: "down")).text }
        let end = await top("m")
        check(end > 1500 && (reply.contains("That is its end.") || reply.contains("is at its end already")), "The main part scrolls to its end, and only there is it said to be at it: \(end) \(reply)")
    }
}
